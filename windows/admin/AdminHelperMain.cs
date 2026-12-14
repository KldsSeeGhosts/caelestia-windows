// Entry point for caelestia-admin-helper.exe (elevated per-user helper).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace Caelestia.Admin {
    internal sealed class WinFormsPrompter : IApprovalPrompter {
        readonly Control uiDispatcher;
        readonly SessionLockChecker lockChecker;
        readonly string schemePath;

        public WinFormsPrompter(Control uiDispatcher, SessionLockChecker lockChecker, string schemePath) {
            this.uiDispatcher = uiDispatcher;
            this.lockChecker = lockChecker;
            this.schemePath = schemePath;
        }

        public ApprovalDecision Prompt(ExecRequest request, RequesterIdentity requester, int timeoutSeconds) {
            ApprovalDecision result = ApprovalDecision.Denied;
            uiDispatcher.Invoke((MethodInvoker)delegate {
                var palette = CaelestiaPalette.LoadFromScheme(schemePath);
                using (var form = new ApprovalCardForm(request, requester, palette, lockChecker, timeoutSeconds)) {
                    form.ShowDialog();
                    result = form.Decision;
                }
            });
            return result;
        }

        public void ShowGrantNotice(ExecRequest request, RequesterIdentity requester) {
            try {
                uiDispatcher.BeginInvoke((MethodInvoker)delegate {
                    var palette = CaelestiaPalette.LoadFromScheme(schemePath);
                    var notice = new GrantNoticeForm(
                        requester != null ? requester.Name : "App",
                        request != null ? request.Command : "",
                        palette);
                    notice.FormClosed += delegate { notice.Dispose(); };
                    notice.Show();
                });
            } catch {}
        }
    }

    internal static class AdminHelperProgram {
        [DllImport("user32.dll")]
        static extern IntPtr SetProcessDpiAwarenessContext(IntPtr value);

        static volatile bool stopping;

        [STAThread]
        static int Main(string[] args) {
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch {}
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string ownerSid = AdminConstants.GetCurrentUserSid();
            string auditPath = AdminConstants.GetDefaultAuditLogPath();
            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string verifyError;
            if (!ProtectedDirectoryVerifier.VerifyDirectory(exeDir, out verifyError)) {
                try { Console.Error.WriteLine("caelestia-admin-helper: " + verifyError); } catch {}
                try {
                    new AuditLogger(auditPath).Append(new AuditRecord {
                        TimeUtc = DateTime.UtcNow,
                        Requester = new RequesterIdentity { Name = "caelestia-admin-helper.exe", ImagePath = exeDir, Pid = (uint)Process.GetCurrentProcess().Id },
                        ClientPid = (uint)Process.GetCurrentProcess().Id,
                        ClientPath = exeDir,
                        Command = "startup-verify",
                        WorkingDirectory = exeDir,
                        Decision = "denied",
                        ExitCode = 1,
                        DurationMs = 0
                    });
                } catch {}
                return 1;
            }
            bool createdNew;
            using (var singleInstance = new Mutex(true, @"Local\Caelestia-AdminHelper-" + ownerSid, out createdNew)) {
                if (!createdNew) return 0;

                string pipeName = AdminConstants.GetPipeName(ownerSid);
                string lockMarkerPath = AdminConstants.GetDefaultLockMarkerPath();
                string schemePath = AdminConstants.GetDefaultSchemePath();

                var inspector = new Win32ProcessInspector();
                var resolver = new RequesterResolver(inspector);
                var grantStore = new GrantStore(
                    delegate { return DateTime.UtcNow; },
                    delegate(RequesterIdentity id) { return inspector.IsProcessAliveMatching(id); });
                var lockChecker = new SessionLockChecker(lockMarkerPath);
                var auditLogger = new AuditLogger(auditPath);
                var runner = new Pwsh7CommandRunner();

                var dispatcher = new Form {
                    ShowInTaskbar = false,
                    FormBorderStyle = FormBorderStyle.None,
                    Opacity = 0,
                    Size = new System.Drawing.Size(1, 1),
                    StartPosition = FormStartPosition.Manual,
                    Location = new System.Drawing.Point(-32000, -32000)
                };
                IntPtr forceHandle = dispatcher.Handle;
                if (forceHandle == IntPtr.Zero) return 1;

                var prompter = new WinFormsPrompter(dispatcher, lockChecker, schemePath);
                var processor = new AdminRequestProcessor(
                    grantStore, lockChecker, auditLogger, prompter, runner,
                    delegate { return DateTime.UtcNow; },
                    AdminConstants.DefaultPromptTimeoutSeconds,
                    TimeSpan.FromMinutes(AdminConstants.DefaultGrantMinutes));

                // Periodically evict grants whose requester process exited or expired.
                var sweepTimer = new System.Windows.Forms.Timer { Interval = 2000 };
                sweepTimer.Tick += delegate { grantStore.ListActive(); };
                sweepTimer.Start();

                var serverThread = new Thread(delegate() {
                    RunPipeServer(pipeName, ownerSid, resolver, grantStore, processor);
                });
                serverThread.IsBackground = true;
                serverThread.Start();

                Application.Run(new ApplicationContext());
                stopping = true;
                sweepTimer.Stop();
                return 0;
            }
        }

        static void RunPipeServer(string pipeName, string ownerSid, RequesterResolver resolver,
            GrantStore grantStore, AdminRequestProcessor processor) {
            bool first = true;
            while (!stopping) {
                NamedPipeServerStream server = null;
                try {
                    var handle = PipeSecurityBuilder.CreateSecurePipeHandle(pipeName, ownerSid, first);
                    first = false;
                    server = new NamedPipeServerStream(PipeDirection.InOut, true, false, handle);
                    server.WaitForConnection();
                    var clientStream = server;
                    server = null;
                    ThreadPool.QueueUserWorkItem(delegate {
                        HandleClient(clientStream, resolver, grantStore, processor);
                    });
                } catch {
                    if (server != null) {
                        try { server.Dispose(); } catch {}
                    }
                    if (!stopping) Thread.Sleep(250);
                }
            }
        }

        static void HandleClient(NamedPipeServerStream stream, RequesterResolver resolver,
            GrantStore grantStore, AdminRequestProcessor processor) {
            using (stream) {
                var writeLock = new object();
                using (var writer = new StreamWriter(stream, new UTF8Encoding(false), 4096, true)) {
                    writer.AutoFlush = true;
                    Action<object> send = delegate(object payload) {
                        lock (writeLock) {
                            try { writer.WriteLine(PipeJson.Serialize(payload)); }
                            catch {}
                        }
                    };
                    try {
                        uint clientPid = PipeSecurityBuilder.GetClientProcessId(stream.SafePipeHandle);
                        string line = PipeJson.ReadLineBounded(stream, PipeJson.MaxRequestBytes);
                        if (string.IsNullOrEmpty(line)) return;
                        var msg = PipeJson.ParseObject(line);
                        if (msg == null) return;
                        string type = PipeJson.GetString(msg, "type");

                        if (string.Equals(type, "status", StringComparison.OrdinalIgnoreCase)) {
                            var active = grantStore.ListActive();
                            var list = new List<object>();
                            DateTime now = DateTime.UtcNow;
                            for (int i = 0; i < active.Count; i++) {
                                var g = active[i];
                                int rem = Math.Max(0, (int)Math.Ceiling((g.ExpiresAtUtc - now).TotalSeconds));
                                list.Add(new Dictionary<string, object> {
                                    { "key", g.Requester.Key },
                                    { "name", g.Requester.Name ?? "" },
                                    { "path", g.Requester.ImagePath ?? "" },
                                    { "pid", g.Requester.Pid },
                                    { "grantedAtUtc", g.GrantedAtUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture) },
                                    { "expiresAtUtc", g.ExpiresAtUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture) },
                                    { "remainingSeconds", rem }
                                });
                            }
                            send(new Dictionary<string, object> {
                                { "type", "status" },
                                { "running", true },
                                { "pid", Process.GetCurrentProcess().Id },
                                { "grants", list }
                            });
                            return;
                        }

                        if (string.Equals(type, "revoke", StringComparison.OrdinalIgnoreCase)) {
                            string targetKey = PipeJson.GetString(msg, "requesterKey");
                            bool revoked;
                            int count = 0;
                            if (string.Equals(targetKey, "*", StringComparison.Ordinal)) {
                                count = grantStore.RevokeAll();
                                revoked = count > 0;
                            } else if (!string.IsNullOrEmpty(targetKey)) {
                                revoked = grantStore.Revoke(targetKey);
                                count = revoked ? 1 : 0;
                            } else {
                                var req = resolver.Resolve(clientPid);
                                revoked = grantStore.Revoke(req.Key);
                                count = revoked ? 1 : 0;
                            }
                            send(new Dictionary<string, object> {
                                { "type", "revoke" },
                                { "revoked", revoked },
                                { "count", count }
                            });
                            return;
                        }

                        if (string.Equals(type, "exec", StringComparison.OrdinalIgnoreCase)) {
                            var requester = resolver.Resolve(clientPid);
                            var req = new ExecRequest {
                                Command = PipeJson.GetString(msg, "command"),
                                WorkingDirectory = PipeJson.GetString(msg, "cwd"),
                                TimeoutSeconds = PipeJson.GetInt(msg, "timeoutSeconds", 0)
                            };
                            var outcome = processor.HandleExec(req, requester,
                                delegate(string chunk) {
                                    send(new Dictionary<string, object> { { "type", "stdout" }, { "data", chunk } });
                                },
                                delegate(string chunk) {
                                    send(new Dictionary<string, object> { { "type", "stderr" }, { "data", chunk } });
                                });
                            send(new Dictionary<string, object> {
                                { "type", "exit" },
                                { "code", outcome.ExitCode },
                                { "decision", outcome.Decision },
                                { "error", outcome.Error }
                            });
                            return;
                        }

                        send(new Dictionary<string, object> {
                            { "type", "exit" },
                            { "code", 2 },
                            { "decision", "denied" },
                            { "error", "Unknown request type: " + type }
                        });
                    } catch (Exception ex) {
                        send(new Dictionary<string, object> {
                            { "type", "exit" },
                            { "code", 1 },
                            { "decision", "denied" },
                            { "error", ex.Message }
                        });
                    }
                }
            }
        }
    }
}
