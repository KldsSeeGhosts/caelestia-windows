// Deterministic unit tests for Caelestia.Admin (AdminCore.cs).
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using Caelestia.Admin;

namespace Caelestia.Admin.Tests {
    sealed class FakeInspector : IProcessInspector {
        public Dictionary<uint, uint> Parents = new Dictionary<uint, uint>();
        public Dictionary<uint, ProcessNode> Nodes = new Dictionary<uint, ProcessNode>();
        public HashSet<string> AliveKeys = new HashSet<string>(StringComparer.Ordinal);

        public void Add(uint pid, uint parentPid, long ticks, string path, bool alive) {
            var node = new ProcessNode {
                Pid = pid,
                ParentPid = parentPid,
                CreationTimeUtcTicks = ticks,
                ImagePath = path,
                Name = Path.GetFileName(path)
            };
            Nodes[pid] = node;
            Parents[pid] = parentPid;
            if (alive) {
                var id = new RequesterIdentity { Pid = pid, CreationTimeUtcTicks = ticks, ImagePath = path };
                AliveKeys.Add(id.Key);
            }
        }

        public Dictionary<uint, uint> GetParentMap() { return new Dictionary<uint, uint>(Parents); }
        public ProcessNode GetProcessInfo(uint pid) {
            ProcessNode n;
            return Nodes.TryGetValue(pid, out n) ? n : null;
        }
        public bool IsProcessAliveMatching(RequesterIdentity identity) {
            return identity != null && AliveKeys.Contains(identity.Key);
        }
    }

    sealed class FakePrompter : IApprovalPrompter {
        public ApprovalDecision NextDecision = ApprovalDecision.Denied;
        public int PromptCount;
        public int NoticeCount;

        public ApprovalDecision Prompt(ExecRequest request, RequesterIdentity requester, int timeoutSeconds) {
            PromptCount++;
            return NextDecision;
        }
        public void ShowGrantNotice(ExecRequest request, RequesterIdentity requester) {
            NoticeCount++;
        }
    }

    sealed class FakeRunner : ICommandRunner {
        public int RunCount;
        public int NextExitCode = 0;
        public string StdoutToEmit = "SECRET_STDOUT_VALUE\n";
        public string StderrToEmit = "SECRET_STDERR_VALUE\n";

        public int Run(string command, string workingDirectory, int timeoutSeconds, Action<string> onStdout, Action<string> onStderr) {
            RunCount++;
            if (onStdout != null && !string.IsNullOrEmpty(StdoutToEmit)) onStdout(StdoutToEmit);
            if (onStderr != null && !string.IsNullOrEmpty(StderrToEmit)) onStderr(StderrToEmit);
            return NextExitCode;
        }
    }

    static class Program {
        static int assertions;

        [DllImport("advapi32.dll", SetLastError = true)]
        static extern uint GetSecurityInfo(
            Microsoft.Win32.SafeHandles.SafePipeHandle handle,
            int objectType, uint securityInfo,
            out IntPtr ppsidOwner, out IntPtr ppsidGroup,
            out IntPtr ppDacl, out IntPtr ppSacl, out IntPtr ppSecurityDescriptor);

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool ConvertSecurityDescriptorToStringSecurityDescriptorW(
            IntPtr SecurityDescriptor, uint RequestedStringSDRevision, uint SecurityInformation,
            out IntPtr StringSecurityDescriptor, IntPtr StringSecurityDescriptorLen);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr LocalFree(IntPtr hMem);

        static void Assert(bool cond, string msg) {
            assertions++;
            if (!cond) throw new Exception("ASSERTION FAILED: " + msg);
        }

        static int Main() {
            TestRequesterResolutionAndPidReuse();
            TestGrantExpiryAndEarlyExit();
            TestTimeoutDeny();
            TestLockedSessionDeny();
            TestMissingWorkingDirectoryDeny();
            TestPipeAclConstructionAndLivePipe();
            TestBoundedPipeRead();
            TestCommandDisplayFormatter();
            TestProtectedDirectoryVerifierAndAuditPath();
            TestResolvePwsh7MachineWideOnly();
            TestAuditLogFormatAndNoOutput();
            TestSchemeLoading();
            Console.Out.WriteLine("PASS AdminHelper C# unit tests (" + assertions + " assertions).");
            return 0;
        }

        static void TestRequesterResolutionAndPidReuse() {
            var insp = new FakeInspector();
            insp.Add(100, 4, 1000, @"C:\Apps\Codex\codex.exe", true);
            insp.Add(200, 100, 2000, @"C:\Windows\System32\conhost.exe", true);
            insp.Add(300, 200, 3000, @"C:\Program Files\PowerShell\7\pwsh.exe", true);
            insp.Add(400, 300, 4000, @"C:\Program Files\Git\usr\bin\bash.exe", true);
            insp.Add(500, 400, 5000, @"C:\Users\tester\AppData\Local\Programs\caelestia-windows\caelestia-admin.exe", true);

            var resolver = new RequesterResolver(insp);
            var req = resolver.Resolve(500);
            Assert(req.Pid == 100, "Expected requester PID 100, got " + req.Pid);
            Assert(req.Name == "codex.exe", "Expected codex.exe, got " + req.Name);
            Assert(req.ClientPid == 500, "Expected clientPid 500");
            Assert(req.Chain.Count == 5, "Expected 5-node chain, got " + req.Chain.Count);
            Assert(req.FormatChain().StartsWith("codex.exe (100) ->", StringComparison.Ordinal), "Chain must start with requester");
            Assert(req.FormatChain().EndsWith("-> caelestia-admin.exe (500)", StringComparison.Ordinal), "Chain must end with CLI");

            // PID reuse: same PID (100), newer creation time -> different Key.
            var reusedTime = new RequesterIdentity { Pid = 100, CreationTimeUtcTicks = 9999, ImagePath = @"C:\Apps\Codex\codex.exe" };
            Assert(req.Key != reusedTime.Key, "Reused PID with different creation time must not match.");

            // PID reuse: same PID (100), same time, different image path -> different Key.
            var reusedPath = new RequesterIdentity { Pid = 100, CreationTimeUtcTicks = 1000, ImagePath = @"C:\Apps\Other\other.exe" };
            Assert(req.Key != reusedPath.Key, "Reused PID with different image path must not match.");

            // Recycled parent PID younger than child must stop walk instead of misattributing.
            var inspRecycled = new FakeInspector();
            inspRecycled.Add(900, 4, 8000, @"C:\Apps\Innocent\app.exe", true); // younger than child!
            inspRecycled.Add(901, 900, 5000, @"C:\Program Files\PowerShell\7\pwsh.exe", true);
            inspRecycled.Add(902, 901, 6000, @"C:\caelestia-admin.exe", true);
            var recycledReq = new RequesterResolver(inspRecycled).Resolve(902);
            Assert(recycledReq.Pid == 901, "Must not follow parent younger than child; got PID " + recycledReq.Pid);
        }

        static void TestGrantExpiryAndEarlyExit() {
            DateTime now = new DateTime(2026, 12, 13, 12, 0, 0, DateTimeKind.Utc);
            var reqA = new RequesterIdentity { Pid = 1001, CreationTimeUtcTicks = 500, ImagePath = @"C:\Apps\Claude\claude.exe", Name = "claude.exe" };
            var reqB = new RequesterIdentity { Pid = 1002, CreationTimeUtcTicks = 600, ImagePath = @"C:\Apps\Other\other.exe", Name = "other.exe" };
            var reqAReused = new RequesterIdentity { Pid = 1001, CreationTimeUtcTicks = 777, ImagePath = @"C:\Apps\Claude\claude.exe", Name = "claude.exe" };

            bool reqAAlive = true;
            var store = new GrantStore(
                delegate { return now; },
                delegate(RequesterIdentity id) { return id.Key == reqA.Key ? reqAAlive : true; });

            store.AddGrant(reqA, TimeSpan.FromMinutes(15));
            Assert(store.HasActiveGrant(reqA), "Grant should be active immediately.");
            Assert(!store.HasActiveGrant(reqB), "Different requester must not inherit grant.");
            Assert(!store.HasActiveGrant(reqAReused), "Reused PID must not inherit grant.");

            now = now.AddMinutes(14).AddSeconds(59);
            Assert(store.HasActiveGrant(reqA), "Grant should still be active at 14m59s.");

            // Early termination when requester exits.
            reqAAlive = false;
            Assert(!store.HasActiveGrant(reqA), "Grant must end immediately when requester exits.");
            Assert(store.ListActive().Count == 0, "Exited grant must be purged from active list.");

            // Re-add and test exact 15m expiry.
            reqAAlive = true;
            store.AddGrant(reqA, TimeSpan.FromMinutes(15));
            now = now.AddMinutes(15);
            Assert(!store.HasActiveGrant(reqA), "Grant must expire at 15m00s.");
        }

        static void TestTimeoutDeny() {
            string tmpLog = Path.Combine(Path.GetTempPath(), "caelestia-admin-timeout-" + Guid.NewGuid().ToString("N") + ".jsonl");
            try {
                DateTime now = new DateTime(2026, 12, 13, 13, 0, 0, DateTimeKind.Utc);
                var store = new GrantStore(delegate { return now; }, delegate { return true; });
                var locker = new SessionLockChecker(delegate { return false; }, delegate { return false; }, delegate { return false; });
                var logger = new AuditLogger(tmpLog);
                var prompter = new FakePrompter { NextDecision = ApprovalDecision.Timeout };
                var runner = new FakeRunner();
                var proc = new AdminRequestProcessor(store, locker, logger, prompter, runner,
                    delegate { return now; }, 60, TimeSpan.FromMinutes(15));

                var req = new RequesterIdentity { Pid = 42, CreationTimeUtcTicks = 123, ImagePath = @"C:\app.exe", Name = "app.exe", ClientPid = 43, ClientPath = @"C:\caelestia-admin.exe" };
                var outcome = proc.HandleExec(new ExecRequest { Command = "whoami", WorkingDirectory = @"C:\" }, req, null, null);
                Assert(outcome.Decision == "timeout", "Expected timeout decision.");
                Assert(outcome.ExitCode == AdminConstants.ExitTimeout, "Expected exit code 124 on timeout.");
                Assert(runner.RunCount == 0, "Timed-out command must never execute.");
                string line = File.ReadAllText(tmpLog).Trim();
                Assert(line.Contains("\"decision\":\"timeout\""), "Audit log must record timeout.");
                Assert(line.Contains("\"exitCode\":null"), "Timed-out audit log must have null exitCode.");
            } finally {
                if (File.Exists(tmpLog)) File.Delete(tmpLog);
            }
        }

        static void TestLockedSessionDeny() {
            string tmpDir = Path.Combine(Path.GetTempPath(), "caelestia-admin-lock-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tmpDir);
            string marker = Path.Combine(tmpDir, "caelestia-lock-recovery.json");
            string logPath = Path.Combine(tmpDir, "admin-helper.jsonl");
            try {
                var req = new RequesterIdentity { Pid = 50, CreationTimeUtcTicks = 100, ImagePath = @"C:\app.exe", Name = "app.exe", ClientPid = 51, ClientPath = @"C:\caelestia-admin.exe" };
                var store = new GrantStore(delegate { return DateTime.UtcNow; }, delegate { return true; });
                // Even an active grant must be denied while locked!
                store.AddGrant(req, TimeSpan.FromMinutes(15));

                // 1. Caelestia lock marker file present
                File.WriteAllText(marker, "{\"locked\":true}");
                var caelestiaLock = new SessionLockChecker(delegate { return File.Exists(marker); }, delegate { return false; }, delegate { return false; });
                var prompter = new FakePrompter { NextDecision = ApprovalDecision.Once };
                var runner = new FakeRunner();
                var proc1 = new AdminRequestProcessor(store, caelestiaLock, new AuditLogger(logPath), prompter, runner,
                    delegate { return DateTime.UtcNow; }, 60, TimeSpan.FromMinutes(15));
                var out1 = proc1.HandleExec(new ExecRequest { Command = "Get-Date", WorkingDirectory = @"C:\" }, req, null, null);
                Assert(out1.Decision == "locked", "Caelestia lock must deny with decision=locked.");
                Assert(prompter.PromptCount == 0 && runner.RunCount == 0, "Locked session must neither prompt nor run.");

                // 2. Windows lock active
                var winLock = new SessionLockChecker(delegate { return false; }, delegate { return true; }, delegate { return false; });
                var proc2 = new AdminRequestProcessor(store, winLock, new AuditLogger(logPath), prompter, runner,
                    delegate { return DateTime.UtcNow; }, 60, TimeSpan.FromMinutes(15));
                var out2 = proc2.HandleExec(new ExecRequest { Command = "Get-Date", WorkingDirectory = @"C:\" }, req, null, null);
                Assert(out2.Decision == "locked", "Windows lock must deny with decision=locked.");

                // 3. Secure desktop active
                var secDesk = new SessionLockChecker(delegate { return false; }, delegate { return false; }, delegate { return true; });
                var proc3 = new AdminRequestProcessor(store, secDesk, new AuditLogger(logPath), prompter, runner,
                    delegate { return DateTime.UtcNow; }, 60, TimeSpan.FromMinutes(15));
                var out3 = proc3.HandleExec(new ExecRequest { Command = "Get-Date", WorkingDirectory = @"C:\" }, req, null, null);
                Assert(out3.Decision == "locked", "Secure desktop must deny with decision=locked.");
                Assert(prompter.PromptCount == 0 && runner.RunCount == 0, "No prompts or runs allowed while locked.");
            } finally {
                if (Directory.Exists(tmpDir)) Directory.Delete(tmpDir, true);
            }
        }

        static void TestMissingWorkingDirectoryDeny() {
            string tmpLog = Path.Combine(Path.GetTempPath(), "caelestia-admin-cwd-" + Guid.NewGuid().ToString("N") + ".jsonl");
            string missingDir = Path.Combine(Path.GetTempPath(), "caelestia-missing-cwd-" + Guid.NewGuid().ToString("N"));
            try {
                DateTime now = new DateTime(2026, 12, 13, 15, 0, 0, DateTimeKind.Utc);
                var store = new GrantStore(delegate { return now; }, delegate { return true; });
                var locker = new SessionLockChecker(delegate { return false; }, delegate { return false; }, delegate { return false; });
                var logger = new AuditLogger(tmpLog);
                var prompter = new FakePrompter { NextDecision = ApprovalDecision.Once };
                var runner = new FakeRunner();
                var proc = new AdminRequestProcessor(store, locker, logger, prompter, runner,
                    delegate { return now; }, 60, TimeSpan.FromMinutes(15));

                var req = new RequesterIdentity { Pid = 88, CreationTimeUtcTicks = 200, ImagePath = @"C:\app.exe", Name = "app.exe", ClientPid = 89, ClientPath = @"C:\caelestia-admin.exe" };
                var outcome = proc.HandleExec(new ExecRequest { Command = "Get-Date", WorkingDirectory = missingDir }, req, null, null);
                Assert(outcome.Decision == "denied" && outcome.ExitCode == AdminConstants.ExitDenied,
                    "Missing cwd must be denied before prompt.");
                Assert(prompter.PromptCount == 0 && runner.RunCount == 0,
                    "Missing cwd must neither prompt nor run.");

                // Pwsh7CommandRunner itself must also refuse missing cwd (never fall back to %USERPROFILE%).
                bool threw = false;
                try { new Pwsh7CommandRunner().Run("Get-Date", missingDir, 5, null, null); }
                catch (DirectoryNotFoundException) { threw = true; }
                Assert(threw, "Pwsh7CommandRunner must throw DirectoryNotFoundException on missing cwd.");
            } finally {
                if (File.Exists(tmpLog)) File.Delete(tmpLog);
            }
        }

        static void TestBoundedPipeRead() {
            byte[] small = Encoding.UTF8.GetBytes("{\"type\":\"status\"}\n");
            using (var ms = new MemoryStream(small)) {
                string line = PipeJson.ReadLineBounded(ms, 64);
                Assert(line == "{\"type\":\"status\"}", "Bounded read failed on valid line.");
            }
            byte[] big = Encoding.UTF8.GetBytes(new string('A', 200) + "\n");
            bool threw = false;
            using (var ms = new MemoryStream(big)) {
                try { PipeJson.ReadLineBounded(ms, 64); }
                catch (InvalidDataException) { threw = true; }
            }
            Assert(threw, "Oversized IPC line must throw InvalidDataException.");
        }

        static void TestCommandDisplayFormatter() {
            int lines;
            string input = "echo hi\u0007\u200b\u202erev\nsecond line\r\nthird\u001b[31m";
            string formatted = CommandDisplayFormatter.FormatForCard(input, out lines);
            Assert(lines == 3, "Expected 3 lines, got " + lines);
            Assert(formatted.Contains("\\u0007"), "Control char BEL must be escaped.");
            Assert(formatted.Contains("\\u200b"), "Zero-width space must be escaped.");
            Assert(formatted.Contains("\\u202e"), "Bidi RLO must be escaped.");
            Assert(formatted.Contains("\\u001b"), "ESC control char must be escaped.");
        }

        static void TestProtectedDirectoryVerifierAndAuditPath() {
            // 1. User-writable temp directory must fail ProtectedDirectoryVerifier.
            string tmpDir = Path.Combine(Path.GetTempPath(), "caelestia-unprotected-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tmpDir);
            try {
                string err;
                bool ok = ProtectedDirectoryVerifier.VerifyDirectory(tmpDir, out err);
                Assert(!ok && !string.IsNullOrEmpty(err),
                    "User-writable temp directory must fail startup ProtectedDirectoryVerifier.");
            } finally {
                if (Directory.Exists(tmpDir)) Directory.Delete(tmpDir, true);
            }

            // 2. GetDefaultAuditLogPath must ignore CAELESTIA_ADMIN_AUDIT_LOG env var.
            string prev = Environment.GetEnvironmentVariable("CAELESTIA_ADMIN_AUDIT_LOG");
            try {
                Environment.SetEnvironmentVariable("CAELESTIA_ADMIN_AUDIT_LOG", @"C:\Temp\evil.jsonl");
                string actual = AdminConstants.GetDefaultAuditLogPath();
                Assert(actual.EndsWith(@"Caelestia\admin-helper\logs\admin-helper.jsonl", StringComparison.OrdinalIgnoreCase),
                    "GetDefaultAuditLogPath must ignore CAELESTIA_ADMIN_AUDIT_LOG, got: " + actual);
            } finally {
                Environment.SetEnvironmentVariable("CAELESTIA_ADMIN_AUDIT_LOG", prev);
            }
        }

        static void TestResolvePwsh7MachineWideOnly() {
            string emptyProgFiles = Path.Combine(Path.GetTempPath(), "caelestia-no-pwsh-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(emptyProgFiles);
            try {
                bool threw = false;
                string msg = "";
                try { Pwsh7CommandRunner.ResolvePwsh7(emptyProgFiles); }
                catch (FileNotFoundException ex) { threw = true; msg = ex.Message; }
                Assert(threw, "Missing Program Files pwsh.exe must throw FileNotFoundException (no LocalAppData fallback).");
                Assert(msg.IndexOf("machine-wide", StringComparison.OrdinalIgnoreCase) >= 0,
                    "Error must instruct installing PowerShell 7 machine-wide: " + msg);

                // When Program Files\PowerShell\7\pwsh.exe exists, it resolves cleanly.
                string fakeDir = Path.Combine(emptyProgFiles, @"PowerShell\7");
                Directory.CreateDirectory(fakeDir);
                string fakeExe = Path.Combine(fakeDir, "pwsh.exe");
                File.WriteAllText(fakeExe, "");
                string resolved = Pwsh7CommandRunner.ResolvePwsh7(emptyProgFiles);
                Assert(string.Equals(resolved, fakeExe, StringComparison.OrdinalIgnoreCase),
                    "Expected machine-wide pwsh.exe path, got: " + resolved);
            } finally {
                if (Directory.Exists(emptyProgFiles)) Directory.Delete(emptyProgFiles, true);
            }
        }

        static void TestPipeAclConstructionAndLivePipe() {
            string sid = AdminConstants.GetCurrentUserSid();
            string sddl = PipeSecurityBuilder.BuildSddl(sid);
            Assert(sddl == "O:" + sid + "G:" + sid + "D:P(A;;GA;;;SY)(A;;0x12019b;;;" + sid + ")", "Unexpected SDDL: " + sddl);
            Assert((PipeSecurityBuilder.GetPipeModeFlags() & PipeSecurityBuilder.PIPE_REJECT_REMOTE_CLIENTS) != 0,
                "PIPE_REJECT_REMOTE_CLIENTS must be set.");

            bool threw = false;
            try { PipeSecurityBuilder.BuildSddl("not-a-sid"); }
            catch (ArgumentException) { threw = true; }
            Assert(threw, "Invalid SID must be rejected.");

            string testPipe = "caelestia-admin-unit-" + Guid.NewGuid().ToString("N");
            using (var handle = PipeSecurityBuilder.CreateSecurePipeHandle(testPipe, sid, true)) {
                Assert(!handle.IsInvalid, "Secure pipe handle must be valid.");
                IntPtr owner, group, dacl, sacl, sd;
                uint rc = GetSecurityInfo(handle, 1 /* SE_KERNEL_OBJECT */, 4 /* DACL_SECURITY_INFORMATION */,
                    out owner, out group, out dacl, out sacl, out sd);
                Assert(rc == 0, "GetSecurityInfo failed with " + rc);
                try {
                    IntPtr strPtr;
                    Assert(ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, 4, out strPtr, IntPtr.Zero),
                        "ConvertSecurityDescriptorToStringSecurityDescriptorW failed.");
                    try {
                        string actualDacl = Marshal.PtrToStringUni(strPtr);
                        var parsed = new RawSecurityDescriptor(actualDacl);
                        Assert(parsed.DiscretionaryAcl != null && parsed.DiscretionaryAcl.Count == 2,
                            "Expected exactly 2 ACEs in live pipe DACL: " + actualDacl);
                        var systemSid = new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null);
                        SecurityIdentifier ownerSid = WindowsIdentity.GetCurrent().User;
                        bool hasSystem = false;
                        bool hasOwner = false;
                        foreach (GenericAce genericAce in parsed.DiscretionaryAcl) {
                            var ace = genericAce as CommonAce;
                            Assert(ace != null && ace.AceQualifier == AceQualifier.AccessAllowed,
                                "Unexpected ACE type in live pipe DACL: " + actualDacl);
                            if (ace.SecurityIdentifier.Equals(systemSid)) {
                                hasSystem = true;
                            } else if (ace.SecurityIdentifier.Equals(ownerSid)) {
                                hasOwner = true;
                                Assert((uint)ace.AccessMask == PipeSecurityBuilder.OwnerPipeAccessMask,
                                    "Owner pipe ACE must be 0x12019b, got 0x" + ace.AccessMask.ToString("x"));
                            } else {
                                Assert(false, "Unexpected trustee SID in live pipe DACL: " + ace.SecurityIdentifier.Value);
                            }
                        }
                        Assert(hasSystem, "Live pipe DACL missing SYSTEM ACE: " + actualDacl);
                        Assert(hasOwner, "Live pipe DACL missing owner SID ACE: " + actualDacl);
                    } finally {
                        LocalFree(strPtr);
                    }
                } finally {
                    LocalFree(sd);
                }
            }
        }

        static void TestAuditLogFormatAndNoOutput() {
            string tmpLog = Path.Combine(Path.GetTempPath(), "caelestia-admin-audit-" + Guid.NewGuid().ToString("N") + ".jsonl");
            try {
                DateTime now = new DateTime(2026, 12, 13, 14, 30, 0, DateTimeKind.Utc);
                var store = new GrantStore(delegate { return now; }, delegate { return true; });
                var locker = new SessionLockChecker(delegate { return false; }, delegate { return false; }, delegate { return false; });
                var logger = new AuditLogger(tmpLog);
                var prompter = new FakePrompter { NextDecision = ApprovalDecision.Grant };
                var runner = new FakeRunner { NextExitCode = 7, StdoutToEmit = "TOP_SECRET_OUT\n", StderrToEmit = "TOP_SECRET_ERR\n" };
                var proc = new AdminRequestProcessor(store, locker, logger, prompter, runner,
                    delegate { return now; }, 60, TimeSpan.FromMinutes(15));

                var req = new RequesterIdentity { Pid = 777, CreationTimeUtcTicks = 638000000000000000L, ImagePath = @"C:\Agents\codex.exe", Name = "codex.exe", ClientPid = 778, ClientPath = @"C:\caelestia-admin.exe" };
                var stdoutBuf = new StringBuilder();
                var stderrBuf = new StringBuilder();
                string existingCwd = Path.GetTempPath();
                var res1 = proc.HandleExec(new ExecRequest { Command = "Get-Service", WorkingDirectory = existingCwd }, req,
                    delegate(string s) { stdoutBuf.Append(s); },
                    delegate(string s) { stderrBuf.Append(s); });
                Assert(res1.Decision == "grant" && res1.ExitCode == 7, "First request should grant and return exit code 7.");
                Assert(stdoutBuf.ToString().Contains("TOP_SECRET_OUT"), "Stdout must stream to client.");
                Assert(stderrBuf.ToString().Contains("TOP_SECRET_ERR"), "Stderr must stream to client.");

                // Second request during active grant runs without prompting and shows notice.
                var res2 = proc.HandleExec(new ExecRequest { Command = "Get-Process", WorkingDirectory = existingCwd }, req, null, null);
                Assert(res2.Decision == "grant" && prompter.PromptCount == 1 && prompter.NoticeCount == 1,
                    "Granted run must skip prompt and show non-blocking notice.");

                string[] lines = File.ReadAllLines(tmpLog);
                Assert(lines.Length == 2, "Expected 2 audit log lines, got " + lines.Length);
                Assert(!lines[0].Contains("TOP_SECRET_OUT") && !lines[0].Contains("TOP_SECRET_ERR"),
                    "Audit log must NEVER contain command output.");
                var parsed = PipeJson.ParseObject(lines[0]);
                Assert(PipeJson.GetString(parsed, "decision") == "grant", "Parsed decision mismatch.");
                Assert(PipeJson.GetInt(parsed, "exitCode", -1) == 7, "Parsed exitCode mismatch.");
                Assert(PipeJson.GetInt(parsed, "clientPid", 0) == 778, "Parsed clientPid mismatch.");
                Assert(PipeJson.GetString(parsed, "command") == "Get-Service", "Parsed command mismatch.");
                Assert(parsed.ContainsKey("time") && parsed.ContainsKey("requester") && parsed.ContainsKey("durationMs"),
                    "Audit JSON missing required keys.");
            } finally {
                if (File.Exists(tmpLog)) File.Delete(tmpLog);
            }
        }

        static void TestSchemeLoading() {
            string tmpScheme = Path.Combine(Path.GetTempPath(), "caelestia-scheme-" + Guid.NewGuid().ToString("N") + ".json");
            try {
                File.WriteAllText(tmpScheme, "{\"mode\":\"dark\",\"colours\":{\"surfaceContainer\":\"112233\",\"primary\":\"aabbcc\"}}");
                var p = CaelestiaPalette.LoadFromScheme(tmpScheme);
                Assert(p.SurfaceContainer == "#112233", "Scheme surfaceContainer mismatch: " + p.SurfaceContainer);
                Assert(p.Primary == "#aabbcc", "Scheme primary mismatch: " + p.Primary);
                var fallback = CaelestiaPalette.LoadFromScheme(tmpScheme + ".missing");
                Assert(fallback.Primary == "#ffb0ca", "Fallback palette mismatch.");
            } finally {
                if (File.Exists(tmpScheme)) File.Delete(tmpScheme);
            }
        }
    }
}
