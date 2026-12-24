// Caelestia opt-in admin helper core: pipe ACL, requester identity resolution,
// scoped 15-minute grants, lock-state detection, audit logging, and request engine.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

namespace Caelestia.Admin {
    public static class AdminConstants {
        public const string PipePrefix = "caelestia-admin-helper-";
        public const int DefaultGrantMinutes = 15;
        public const int DefaultPromptTimeoutSeconds = 60;
        public const int ClickGuardMilliseconds = 500;
        public const int ExitDenied = 126;
        public const int ExitTimeout = 124;
        public const int ExitUnavailable = 125;

        public static string GetCurrentUserSid() {
            using (var identity = WindowsIdentity.GetCurrent()) {
                if (identity == null || identity.User == null)
                    throw new InvalidOperationException("Cannot resolve current Windows user SID.");
                return identity.User.Value;
            }
        }

        public static string GetPipeName(string ownerSid) {
            PipeSecurityBuilder.ValidateSid(ownerSid);
            return PipePrefix + ownerSid;
        }

        public static string GetDefaultProfileRoot() {
            string env = Environment.GetEnvironmentVariable("CAELESTIA_PROFILE_ROOT");
            if (!string.IsNullOrEmpty(env)) return env;
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "caelestia-windows");
        }

        public static string GetDefaultAuditLogPath() {
            string programData = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
            if (string.IsNullOrEmpty(programData)) programData = Environment.GetEnvironmentVariable("ProgramData");
            if (string.IsNullOrEmpty(programData)) throw new InvalidOperationException("ProgramData directory could not be resolved.");
            return Path.Combine(programData, @"Caelestia\admin-helper\logs\admin-helper.jsonl");
        }

        public static string GetDefaultLockMarkerPath() {
            string runtimeDir = Environment.GetEnvironmentVariable("CAELESTIA_RUNTIME_DIR");
            if (!string.IsNullOrEmpty(runtimeDir))
                return Path.Combine(runtimeDir.TrimEnd('\\', '/'), "caelestia-lock-recovery.json");
            return Path.Combine(GetDefaultProfileRoot(), "runtime", "caelestia-lock-recovery.json");
        }

        public static string GetDefaultSchemePath() {
            string stateDir = Environment.GetEnvironmentVariable("CAELESTIA_STATE_DIR");
            if (!string.IsNullOrEmpty(stateDir))
                return Path.Combine(stateDir.TrimEnd('\\', '/'), "caelestia", "scheme.json");
            return Path.Combine(GetDefaultProfileRoot(), "state", "caelestia", "scheme.json");
        }
    }

    public sealed class ProcessNode {
        public uint Pid;
        public uint ParentPid;
        public long CreationTimeUtcTicks;
        public string ImagePath;
        public string Name;
    }

    public sealed class RequesterIdentity {
        public uint Pid;
        public long CreationTimeUtcTicks;
        public string ImagePath;
        public string Name;
        public uint ClientPid;
        public string ClientPath;
        public List<ProcessNode> Chain = new List<ProcessNode>();

        public string Key {
            get {
                string norm = NormalizePath(ImagePath);
                return string.Format(CultureInfo.InvariantCulture, "{0}|{1}|{2}", Pid, CreationTimeUtcTicks, norm);
            }
        }

        public string CreationTimeIso {
            get {
                if (CreationTimeUtcTicks <= 0) return "";
                return new DateTime(CreationTimeUtcTicks, DateTimeKind.Utc).ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
            }
        }

        public string FormatChain() {
            if (Chain == null || Chain.Count == 0)
                return string.Format(CultureInfo.InvariantCulture, "{0} ({1})", Name ?? "unknown", Pid);
            var parts = new List<string>();
            for (int i = 0; i < Chain.Count; i++) {
                var n = Chain[i];
                parts.Add(string.Format(CultureInfo.InvariantCulture, "{0} ({1})", n.Name ?? "unknown", n.Pid));
            }
            return string.Join(" -> ", parts.ToArray());
        }

        public static string NormalizePath(string path) {
            if (string.IsNullOrEmpty(path)) return "";
            return path.Trim().Replace('/', '\\').ToLowerInvariant();
        }
    }

    public interface IProcessInspector {
        Dictionary<uint, uint> GetParentMap();
        ProcessNode GetProcessInfo(uint pid);
        bool IsProcessAliveMatching(RequesterIdentity identity);
    }

    public sealed class Win32ProcessInspector : IProcessInspector {
        const uint TH32CS_SNAPPROCESS = 0x00000002;
        const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        const uint STILL_ACTIVE = 259;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct PROCESSENTRY32W {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct FILETIME {
            public uint dwLowDateTime;
            public uint dwHighDateTime;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool Process32FirstW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool Process32NextW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetProcessTimes(IntPtr hProcess, out FILETIME lpCreationTime, out FILETIME lpExitTime, out FILETIME lpKernelTime, out FILETIME lpUserTime);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName, ref uint lpdwSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetExitCodeProcess(IntPtr hProcess, out uint lpExitCode);

        static long FileTimeToUtcTicks(FILETIME ft) {
            long raw = ((long)ft.dwHighDateTime << 32) | (uint)ft.dwLowDateTime;
            if (raw <= 0) return 0;
            return DateTime.FromFileTimeUtc(raw).Ticks;
        }

        public Dictionary<uint, uint> GetParentMap() {
            var map = new Dictionary<uint, uint>();
            IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if (snap == IntPtr.Zero || snap == new IntPtr(-1)) return map;
            try {
                var entry = new PROCESSENTRY32W();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                if (Process32FirstW(snap, ref entry)) {
                    do {
                        map[entry.th32ProcessID] = entry.th32ParentProcessID;
                    } while (Process32NextW(snap, ref entry));
                }
            } finally {
                CloseHandle(snap);
            }
            return map;
        }

        public ProcessNode GetProcessInfo(uint pid) {
            if (pid == 0) return null;
            IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (h == IntPtr.Zero) return null;
            try {
                uint exitCode;
                if (!GetExitCodeProcess(h, out exitCode) || exitCode != STILL_ACTIVE)
                    return null;
                FILETIME ct, et, kt, ut;
                if (!GetProcessTimes(h, out ct, out et, out kt, out ut))
                    return null;
                var sb = new StringBuilder(1024);
                uint len = (uint)sb.Capacity;
                if (!QueryFullProcessImageNameW(h, 0, sb, ref len))
                    return null;
                string path = sb.ToString(0, (int)len);
                return new ProcessNode {
                    Pid = pid,
                    CreationTimeUtcTicks = FileTimeToUtcTicks(ct),
                    ImagePath = path,
                    Name = Path.GetFileName(path)
                };
            } finally {
                CloseHandle(h);
            }
        }

        public bool IsProcessAliveMatching(RequesterIdentity identity) {
            if (identity == null || identity.Pid == 0) return false;
            var info = GetProcessInfo(identity.Pid);
            if (info == null) return false;
            if (info.CreationTimeUtcTicks != identity.CreationTimeUtcTicks) return false;
            return string.Equals(
                RequesterIdentity.NormalizePath(info.ImagePath),
                RequesterIdentity.NormalizePath(identity.ImagePath),
                StringComparison.Ordinal);
        }
    }

    public sealed class RequesterResolver {
        static readonly HashSet<string> SkippedExecutables = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "pwsh", "powershell", "cmd", "bash", "sh", "zsh", "fish", "wsl",
            "conhost", "openconsole", "caelestia-admin"
        };

        readonly IProcessInspector inspector;

        public RequesterResolver(IProcessInspector inspector) {
            this.inspector = inspector ?? new Win32ProcessInspector();
        }

        public static bool IsSkippedExecutable(string imagePathOrName) {
            if (string.IsNullOrEmpty(imagePathOrName)) return false;
            string leaf = Path.GetFileNameWithoutExtension(imagePathOrName);
            return !string.IsNullOrEmpty(leaf) && SkippedExecutables.Contains(leaf);
        }

        public RequesterIdentity Resolve(uint clientPid) {
            var parentMap = inspector.GetParentMap();
            var clientInfo = inspector.GetProcessInfo(clientPid);
            if (clientInfo == null) {
                throw new InvalidOperationException("Cannot inspect pipe client process " + clientPid + ".");
            }

            var reverseChain = new List<ProcessNode>();
            var visited = new HashSet<uint>();
            ProcessNode current = clientInfo;
            ProcessNode chosen = null;

            while (current != null && visited.Add(current.Pid) && reverseChain.Count < 32) {
                reverseChain.Add(current);
                if (!IsSkippedExecutable(current.ImagePath)) {
                    chosen = current;
                    break;
                }
                uint parentPid;
                if (!parentMap.TryGetValue(current.Pid, out parentPid) || parentPid == 0 || parentPid == current.Pid)
                    break;
                var parentInfo = inspector.GetProcessInfo(parentPid);
                if (parentInfo == null)
                    break;
                // Guard against reused parent PID: a real parent cannot be younger than its child.
                if (parentInfo.CreationTimeUtcTicks > current.CreationTimeUtcTicks)
                    break;
                current.ParentPid = parentPid;
                current = parentInfo;
            }

            if (chosen == null) {
                chosen = reverseChain[reverseChain.Count - 1];
            }

            reverseChain.Reverse();
            return new RequesterIdentity {
                Pid = chosen.Pid,
                CreationTimeUtcTicks = chosen.CreationTimeUtcTicks,
                ImagePath = chosen.ImagePath,
                Name = chosen.Name,
                ClientPid = clientInfo.Pid,
                ClientPath = clientInfo.ImagePath,
                Chain = reverseChain
            };
        }
    }

    public sealed class GrantEntry {
        public RequesterIdentity Requester;
        public DateTime GrantedAtUtc;
        public DateTime ExpiresAtUtc;
    }

    public sealed class GrantStore {
        readonly object gate = new object();
        readonly Dictionary<string, GrantEntry> grants = new Dictionary<string, GrantEntry>(StringComparer.Ordinal);
        readonly Func<DateTime> utcNow;
        readonly Func<RequesterIdentity, bool> isAlive;

        public GrantStore(Func<DateTime> utcNow, Func<RequesterIdentity, bool> isAlive) {
            this.utcNow = utcNow ?? delegate { return DateTime.UtcNow; };
            this.isAlive = isAlive ?? delegate { return true; };
        }

        public GrantEntry AddGrant(RequesterIdentity requester, TimeSpan duration) {
            if (requester == null) throw new ArgumentNullException("requester");
            if (duration <= TimeSpan.Zero) throw new ArgumentOutOfRangeException("duration");
            DateTime now = utcNow();
            var entry = new GrantEntry {
                Requester = requester,
                GrantedAtUtc = now,
                ExpiresAtUtc = now.Add(duration)
            };
            lock (gate) {
                grants[requester.Key] = entry;
            }
            return entry;
        }

        public bool HasActiveGrant(RequesterIdentity requester) {
            if (requester == null) return false;
            lock (gate) {
                GrantEntry entry;
                if (!grants.TryGetValue(requester.Key, out entry)) return false;
                if (utcNow() >= entry.ExpiresAtUtc || !isAlive(entry.Requester)) {
                    grants.Remove(requester.Key);
                    return false;
                }
                return true;
            }
        }

        public bool Revoke(string requesterKey) {
            if (string.IsNullOrEmpty(requesterKey)) return false;
            lock (gate) {
                return grants.Remove(requesterKey);
            }
        }

        public int RevokeAll() {
            lock (gate) {
                int count = grants.Count;
                grants.Clear();
                return count;
            }
        }

        public List<GrantEntry> ListActive() {
            DateTime now = utcNow();
            var result = new List<GrantEntry>();
            var expired = new List<string>();
            lock (gate) {
                foreach (var kv in grants) {
                    if (now >= kv.Value.ExpiresAtUtc || !isAlive(kv.Value.Requester)) {
                        expired.Add(kv.Key);
                    } else {
                        result.Add(kv.Value);
                    }
                }
                for (int i = 0; i < expired.Count; i++) {
                    grants.Remove(expired[i]);
                }
            }
            return result;
        }
    }

    public sealed class SessionLockChecker {
        const uint DESKTOP_READOBJECTS = 0x0001;
        const int UOI_NAME = 2;
        const int WTS_CURRENT_SESSION = -1;
        const int WTS_INFO_CLASS_SESSION_INFO_EX = 25;
        // On Windows 8 / 10 / 11, WTS_SESSIONSTATE_LOCK is 0 and WTS_SESSIONSTATE_UNLOCK is 1.
        const int WTS_SESSIONSTATE_LOCK = 0;

        [DllImport("user32.dll", SetLastError = true)]
        static extern IntPtr OpenInputDesktop(uint dwFlags, bool fInherit, uint dwDesiredAccess);

        [DllImport("user32.dll", SetLastError = true)]
        static extern bool CloseDesktop(IntPtr hDesktop);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool GetUserObjectInformationW(IntPtr hObj, int nIndex, byte[] pvInfo, uint nLength, out uint lpnLengthNeeded);

        [DllImport("wtsapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool WTSQuerySessionInformationW(IntPtr hServer, int sessionId, int wtsInfoClass, out IntPtr ppBuffer, out uint pBytesReturned);

        [DllImport("wtsapi32.dll")]
        static extern void WTSFreeMemory(IntPtr pMemory);

        readonly Func<bool> checkCaelestiaLock;
        readonly Func<bool> checkWindowsLock;
        readonly Func<bool> checkSecureDesktop;

        public SessionLockChecker(string lockMarkerPath) {
            string marker = string.IsNullOrEmpty(lockMarkerPath) ? AdminConstants.GetDefaultLockMarkerPath() : lockMarkerPath;
            this.checkCaelestiaLock = delegate { return File.Exists(marker); };
            this.checkWindowsLock = DefaultWindowsLockProbe;
            this.checkSecureDesktop = DefaultSecureDesktopProbe;
        }

        public SessionLockChecker(Func<bool> caelestiaLock, Func<bool> windowsLock, Func<bool> secureDesktop) {
            this.checkCaelestiaLock = caelestiaLock ?? delegate { return false; };
            this.checkWindowsLock = windowsLock ?? delegate { return false; };
            this.checkSecureDesktop = secureDesktop ?? delegate { return false; };
        }

        public bool IsLocked(out string reason) {
            if (SafeProbe(checkCaelestiaLock)) {
                reason = "caelestia-lock";
                return true;
            }
            if (SafeProbe(checkSecureDesktop)) {
                reason = "secure-desktop";
                return true;
            }
            if (SafeProbe(checkWindowsLock)) {
                reason = "windows-lock";
                return true;
            }
            reason = "";
            return false;
        }

        static bool SafeProbe(Func<bool> probe) {
            try { return probe(); }
            catch { return true; } // fail closed
        }

        public static bool DefaultSecureDesktopProbe() {
            IntPtr hDesk = OpenInputDesktop(0, false, DESKTOP_READOBJECTS);
            if (hDesk == IntPtr.Zero) return true; // access denied on Winlogon / secure desktop
            try {
                byte[] buf = new byte[512];
                uint needed;
                if (!GetUserObjectInformationW(hDesk, UOI_NAME, buf, (uint)buf.Length, out needed))
                    return true;
                int charLen = Math.Max(0, (int)needed - 2);
                string name = Encoding.Unicode.GetString(buf, 0, charLen).TrimEnd('\0');
                return !string.Equals(name, "Default", StringComparison.OrdinalIgnoreCase);
            } finally {
                CloseDesktop(hDesk);
            }
        }

        public static bool DefaultWindowsLockProbe() {
            IntPtr buf = IntPtr.Zero;
            uint bytes = 0;
            if (!WTSQuerySessionInformationW(IntPtr.Zero, WTS_CURRENT_SESSION, WTS_INFO_CLASS_SESSION_INFO_EX, out buf, out bytes))
                return false;
            try {
                // WTSINFOEXW has DWORD Level followed by WTSINFOEX_LEVEL1_W (8-byte aligned on x64
                // because it contains LARGE_INTEGER fields):
                // x64: Level@0, pad@4, SessionId@8, SessionState@12, SessionFlags@16
                // x86: Level@0, SessionId@4, SessionState@8, SessionFlags@12
                int flagsOffset = IntPtr.Size == 8 ? 16 : 12;
                if (buf == IntPtr.Zero || bytes < flagsOffset + 4) return false;
                int level = Marshal.ReadInt32(buf, 0);
                if (level != 1) return false;
                int sessionFlags = Marshal.ReadInt32(buf, flagsOffset);
                return sessionFlags == WTS_SESSIONSTATE_LOCK;
            } finally {
                if (buf != IntPtr.Zero) WTSFreeMemory(buf);
            }
        }
    }

    public static class PipeSecurityBuilder {
        static readonly Regex SidRegex = new Regex("^S-1-[0-9-]+$", RegexOptions.CultureInvariant);

        public const uint PIPE_ACCESS_DUPLEX = 0x00000003;
        public const uint FILE_FLAG_OVERLAPPED = 0x40000000;
        public const uint FILE_FLAG_FIRST_PIPE_INSTANCE = 0x00080000;
        public const uint PIPE_TYPE_BYTE = 0x00000000;
        public const uint PIPE_READMODE_BYTE = 0x00000000;
        public const uint PIPE_WAIT = 0x00000000;
        public const uint PIPE_REJECT_REMOTE_CLIENTS = 0x00000008;
        public const uint PIPE_UNLIMITED_INSTANCES = 255;
        const uint SDDL_REVISION_1 = 1;

        [StructLayout(LayoutKind.Sequential)]
        struct SECURITY_ATTRIBUTES {
            public int nLength;
            public IntPtr lpSecurityDescriptor;
            public bool bInheritHandle;
        }

        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(
            string StringSecurityDescriptor, uint StringSDRevision, out IntPtr SecurityDescriptor, IntPtr SecurityDescriptorSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr LocalFree(IntPtr hMem);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern SafePipeHandle CreateNamedPipeW(
            string lpName, uint dwOpenMode, uint dwPipeMode, uint nMaxInstances,
            uint nOutBufferSize, uint nInBufferSize, uint nDefaultTimeOut, ref SECURITY_ATTRIBUTES lpSecurityAttributes);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetNamedPipeClientProcessId(SafePipeHandle Pipe, out uint ClientProcessId);

        public static void ValidateSid(string ownerSid) {
            if (string.IsNullOrEmpty(ownerSid) || !SidRegex.IsMatch(ownerSid))
                throw new ArgumentException("Invalid Windows SID: " + ownerSid, "ownerSid");
        }

        public const uint OwnerPipeAccessMask = 0x0012019b;

        public static string BuildSddl(string ownerSid) {
            ValidateSid(ownerSid);
            // Protected DACL: SYSTEM gets full access; owner gets read/write only (0x12019b).
            return string.Format(CultureInfo.InvariantCulture,
                "O:{0}G:{0}D:P(A;;GA;;;SY)(A;;0x12019b;;;{0})", ownerSid);
        }

        public static uint GetPipeModeFlags() {
            return PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS;
        }

        public static SafePipeHandle CreateSecurePipeHandle(string pipeName, string ownerSid, bool firstInstance) {
            if (string.IsNullOrEmpty(pipeName)) throw new ArgumentNullException("pipeName");
            string sddl = BuildSddl(ownerSid);
            IntPtr pSd;
            if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, SDDL_REVISION_1, out pSd, IntPtr.Zero)) {
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "Failed to build pipe security descriptor.");
            }
            try {
                var sa = new SECURITY_ATTRIBUTES {
                    nLength = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES)),
                    lpSecurityDescriptor = pSd,
                    bInheritHandle = false
                };
                uint openMode = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED;
                if (firstInstance) openMode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
                string fullName = pipeName.StartsWith(@"\\.\pipe\", StringComparison.OrdinalIgnoreCase)
                    ? pipeName : @"\\.\pipe\" + pipeName;
                var handle = CreateNamedPipeW(
                    fullName, openMode, GetPipeModeFlags(), PIPE_UNLIMITED_INSTANCES,
                    65536, 65536, 0, ref sa);
                if (handle.IsInvalid) {
                    throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "CreateNamedPipeW failed for " + fullName);
                }
                return handle;
            } finally {
                LocalFree(pSd);
            }
        }

        public static uint GetClientProcessId(SafePipeHandle pipeHandle) {
            uint pid;
            if (!GetNamedPipeClientProcessId(pipeHandle, out pid)) {
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "GetNamedPipeClientProcessId failed.");
            }
            return pid;
        }
    }

    public sealed class AuditRecord {
        public DateTime TimeUtc;
        public RequesterIdentity Requester;
        public uint ClientPid;
        public string ClientPath;
        public string Command;
        public string WorkingDirectory;
        public string Decision; // once, grant, denied, timeout, locked
        public int? ExitCode;
        public long DurationMs;
    }

    public sealed class AuditLogger {
        readonly string path;
        readonly object gate = new object();

        public AuditLogger(string path) {
            this.path = string.IsNullOrEmpty(path) ? AdminConstants.GetDefaultAuditLogPath() : path;
        }

        public string LogPath { get { return path; } }

        public static string FormatJsonLine(AuditRecord record) {
            if (record == null) throw new ArgumentNullException("record");
            var req = record.Requester ?? new RequesterIdentity();
            var sb = new StringBuilder(256);
            sb.Append("{\"time\":");
            AppendJsonString(sb, record.TimeUtc.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture));
            sb.Append(",\"requester\":{\"name\":");
            AppendJsonString(sb, req.Name ?? "");
            sb.Append(",\"path\":");
            AppendJsonString(sb, req.ImagePath ?? "");
            sb.Append(",\"pid\":");
            sb.Append(req.Pid.ToString(CultureInfo.InvariantCulture));
            sb.Append(",\"creationTimeUtc\":");
            AppendJsonString(sb, req.CreationTimeIso);
            sb.Append(",\"key\":");
            AppendJsonString(sb, req.Key);
            sb.Append("},\"clientPid\":");
            sb.Append(record.ClientPid.ToString(CultureInfo.InvariantCulture));
            sb.Append(",\"clientPath\":");
            AppendJsonString(sb, record.ClientPath ?? "");
            sb.Append(",\"command\":");
            AppendJsonString(sb, record.Command ?? "");
            sb.Append(",\"cwd\":");
            AppendJsonString(sb, record.WorkingDirectory ?? "");
            sb.Append(",\"decision\":");
            AppendJsonString(sb, record.Decision ?? "denied");
            sb.Append(",\"exitCode\":");
            sb.Append(record.ExitCode.HasValue ? record.ExitCode.Value.ToString(CultureInfo.InvariantCulture) : "null");
            sb.Append(",\"durationMs\":");
            sb.Append(record.DurationMs.ToString(CultureInfo.InvariantCulture));
            sb.Append("}");
            return sb.ToString();
        }

        public void Append(AuditRecord record) {
            string line = FormatJsonLine(record);
            lock (gate) {
                string dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) {
                    Directory.CreateDirectory(dir);
                }
                using (var sw = new StreamWriter(path, true, new UTF8Encoding(false))) {
                    sw.WriteLine(line);
                }
            }
        }

        public static void AppendJsonString(StringBuilder sb, string value) {
            sb.Append('"');
            if (!string.IsNullOrEmpty(value)) {
                for (int i = 0; i < value.Length; i++) {
                    char c = value[i];
                    switch (c) {
                        case '"': sb.Append("\\\""); break;
                        case '\\': sb.Append("\\\\"); break;
                        case '\b': sb.Append("\\b"); break;
                        case '\f': sb.Append("\\f"); break;
                        case '\n': sb.Append("\\n"); break;
                        case '\r': sb.Append("\\r"); break;
                        case '\t': sb.Append("\\t"); break;
                        default:
                            if (c < 0x20) {
                                sb.AppendFormat(CultureInfo.InvariantCulture, "\\u{0:x4}", (int)c);
                            } else {
                                sb.Append(c);
                            }
                            break;
                    }
                }
            }
            sb.Append('"');
        }
    }

    public sealed class ExecRequest {
        public string Command;
        public string WorkingDirectory;
        public int TimeoutSeconds;
    }

    public enum ApprovalDecision {
        Denied,
        Once,
        Grant,
        Timeout,
        Locked
    }

    public sealed class ExecOutcome {
        public string Decision;
        public int ExitCode;
        public string Error;
    }

    public interface IApprovalPrompter {
        ApprovalDecision Prompt(ExecRequest request, RequesterIdentity requester, int timeoutSeconds);
        void ShowGrantNotice(ExecRequest request, RequesterIdentity requester);
    }

    public interface ICommandRunner {
        int Run(string command, string workingDirectory, int timeoutSeconds, Action<string> onStdout, Action<string> onStderr);
    }

    public static class CommandDisplayFormatter {
        public static string FormatForCard(string command, out int lineCount) {
            if (string.IsNullOrEmpty(command)) {
                lineCount = 0;
                return "";
            }
            int lines = 1;
            var sb = new StringBuilder(command.Length + 16);
            for (int i = 0; i < command.Length; i++) {
                char c = command[i];
                if (c == '\r') {
                    lines++;
                    sb.Append("\r\n");
                    if (i + 1 < command.Length && command[i + 1] == '\n') i++;
                    continue;
                }
                if (c == '\n') {
                    lines++;
                    sb.Append("\r\n");
                    continue;
                }
                if (c == '\t') {
                    sb.Append('\t');
                    continue;
                }
                if (NeedsEscape(c)) {
                    sb.AppendFormat(CultureInfo.InvariantCulture, "\\u{0:x4}", (int)c);
                } else {
                    sb.Append(c);
                }
            }
            lineCount = lines;
            return sb.ToString();
        }

        static bool NeedsEscape(char c) {
            int code = (int)c;
            if (code < 0x20 || code == 0x7F || (code >= 0x80 && code <= 0x9F)) return true;
            // Zero-width and invisible formatting characters
            if ((code >= 0x200B && code <= 0x200D) || code == 0x2060 || code == 0xFEFF) return true;
            // Bidirectional control characters
            if (code == 0x061C || (code >= 0x200E && code <= 0x200F) ||
                (code >= 0x202A && code <= 0x202E) || (code >= 0x2066 && code <= 0x2069)) return true;
            return false;
        }
    }

    public static class ProtectedDirectoryVerifier {
        static readonly HashSet<string> AdminOwnerSids = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "S-1-5-18",
            "S-1-5-32-544",
            "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"
        };

        const FileSystemRights ForbiddenUserRights =
            FileSystemRights.Write |
            FileSystemRights.Delete |
            FileSystemRights.DeleteSubdirectoriesAndFiles |
            FileSystemRights.ChangePermissions |
            FileSystemRights.TakeOwnership;

        public static bool VerifyDirectory(string directoryPath, out string error) {
            error = "";
            if (string.IsNullOrEmpty(directoryPath)) {
                error = "Helper executable directory path is empty.";
                return false;
            }
            string full = Path.GetFullPath(directoryPath).TrimEnd('\\');
            if (!Directory.Exists(full)) {
                error = "Helper executable directory does not exist: " + full;
                return false;
            }
            var info = new DirectoryInfo(full);
            if ((info.Attributes & FileAttributes.ReparsePoint) != 0) {
                error = "Helper executable directory must not be a reparse point: " + full;
                return false;
            }
            DirectorySecurity acl = info.GetAccessControl(AccessControlSections.Owner | AccessControlSections.Access);
            var owner = acl.GetOwner(typeof(SecurityIdentifier)) as SecurityIdentifier;
            if (owner == null || !AdminOwnerSids.Contains(owner.Value)) {
                error = "Helper executable directory is not owned by SYSTEM or Administrators: " + full;
                return false;
            }
            AuthorizationRuleCollection rules = acl.GetAccessRules(true, true, typeof(SecurityIdentifier));
            foreach (FileSystemAccessRule rule in rules) {
                if (rule.AccessControlType != AccessControlType.Allow) continue;
                if ((rule.PropagationFlags & PropagationFlags.InheritOnly) != 0) continue;
                var sid = rule.IdentityReference as SecurityIdentifier;
                if (sid != null && AdminOwnerSids.Contains(sid.Value)) continue;
                if ((rule.FileSystemRights & ForbiddenUserRights) != 0) {
                    error = "Helper executable directory grants write/modify access to " +
                        (sid != null ? sid.Value : rule.IdentityReference.Value) + ": " + full;
                    return false;
                }
            }
            return true;
        }
    }

    public sealed class Pwsh7CommandRunner : ICommandRunner {
        public static string ResolvePwsh7() {
            return ResolvePwsh7(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
        }

        public static string ResolvePwsh7(string programFilesRoot) {
            if (string.IsNullOrEmpty(programFilesRoot)) {
                throw new FileNotFoundException(
                    "PowerShell 7 was not found because the Program Files directory could not be resolved. Install PowerShell 7 machine-wide in Program Files to use the Caelestia admin helper.");
            }
            string systemCopy = Path.Combine(programFilesRoot, @"PowerShell\7\pwsh.exe");
            if (File.Exists(systemCopy)) {
                return Path.GetFullPath(systemCopy);
            }
            throw new FileNotFoundException(
                "PowerShell 7 was not found at " + systemCopy + ". Install PowerShell 7 machine-wide in Program Files to use the Caelestia admin helper.");
        }

        public int Run(string command, string workingDirectory, int timeoutSeconds, Action<string> onStdout, Action<string> onStderr) {
            if (string.IsNullOrEmpty(workingDirectory) || !Path.IsPathRooted(workingDirectory) || !Directory.Exists(workingDirectory)) {
                throw new DirectoryNotFoundException("Working directory does not exist: " + (workingDirectory ?? ""));
            }
            string pwsh = ResolvePwsh7();
            string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(command ?? ""));
            var psi = new ProcessStartInfo {
                FileName = pwsh,
                Arguments = "-NoProfile -NonInteractive -EncodedCommand " + encoded,
                WorkingDirectory = workingDirectory,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };
            // Reset PSModulePath to system-owned module roots for the elevated child.
            string pwshDir = Path.GetDirectoryName(pwsh) ?? "";
            string progFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            psi.EnvironmentVariables["PSModulePath"] = string.Join(";", new[] {
                Path.Combine(pwshDir, "Modules"),
                Path.Combine(progFiles, @"PowerShell\Modules"),
                Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\Modules")
            });
            using (var proc = new Process()) {
                proc.StartInfo = psi;
                var stdoutDone = new ManualResetEventSlim(false);
                var stderrDone = new ManualResetEventSlim(false);
                proc.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e) {
                    if (e.Data == null) stdoutDone.Set();
                    else if (onStdout != null) onStdout(e.Data + "\n");
                };
                proc.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) {
                    if (e.Data == null) stderrDone.Set();
                    else if (onStderr != null) onStderr(e.Data + "\n");
                };
                proc.Start();
                proc.BeginOutputReadLine();
                proc.BeginErrorReadLine();
                bool exited;
                if (timeoutSeconds > 0) {
                    exited = proc.WaitForExit(timeoutSeconds * 1000);
                } else {
                    proc.WaitForExit();
                    exited = true;
                }
                if (!exited) {
                    try { proc.Kill(); } catch {}
                    if (onStderr != null) onStderr("Command timed out after " + timeoutSeconds + "s.\n");
                    return AdminConstants.ExitTimeout;
                }
                stdoutDone.Wait(2000);
                stderrDone.Wait(2000);
                return proc.ExitCode;
            }
        }
    }

    public sealed class AdminRequestProcessor {
        readonly GrantStore grantStore;
        readonly SessionLockChecker lockChecker;
        readonly AuditLogger auditLogger;
        readonly IApprovalPrompter prompter;
        readonly ICommandRunner runner;
        readonly Func<DateTime> utcNow;
        readonly int promptTimeoutSeconds;
        readonly TimeSpan grantDuration;
        readonly object promptGate = new object();

        public AdminRequestProcessor(
            GrantStore grantStore,
            SessionLockChecker lockChecker,
            AuditLogger auditLogger,
            IApprovalPrompter prompter,
            ICommandRunner runner,
            Func<DateTime> utcNow,
            int promptTimeoutSeconds,
            TimeSpan grantDuration) {
            this.grantStore = grantStore;
            this.lockChecker = lockChecker;
            this.auditLogger = auditLogger;
            this.prompter = prompter;
            this.runner = runner;
            this.utcNow = utcNow ?? delegate { return DateTime.UtcNow; };
            this.promptTimeoutSeconds = promptTimeoutSeconds > 0 ? promptTimeoutSeconds : AdminConstants.DefaultPromptTimeoutSeconds;
            this.grantDuration = grantDuration > TimeSpan.Zero ? grantDuration : TimeSpan.FromMinutes(AdminConstants.DefaultGrantMinutes);
        }

        public static bool IsValidWorkingDirectory(string cwd) {
            if (string.IsNullOrEmpty(cwd)) return false;
            try {
                return Path.IsPathRooted(cwd) && Directory.Exists(cwd);
            } catch {
                return false;
            }
        }

        public ExecOutcome HandleExec(ExecRequest request, RequesterIdentity requester, Action<string> onStdout, Action<string> onStderr) {
            var clock = Stopwatch.StartNew();
            DateTime startUtc = utcNow();
            string lockReason;
            if (lockChecker.IsLocked(out lockReason)) {
                return Finish(startUtc, clock, request, requester, "locked", null, AdminConstants.ExitDenied,
                    "Session is locked (" + lockReason + "); request denied.");
            }
            if (request == null || !IsValidWorkingDirectory(request.WorkingDirectory)) {
                return Finish(startUtc, clock, request, requester, "denied", null, AdminConstants.ExitDenied,
                    "Working directory does not exist: " + (request != null ? (request.WorkingDirectory ?? "") : ""));
            }

            string decision;
            if (grantStore.HasActiveGrant(requester)) {
                decision = "grant";
                try { prompter.ShowGrantNotice(request, requester); } catch {}
            } else {
                ApprovalDecision answer;
                lock (promptGate) {
                    if (lockChecker.IsLocked(out lockReason)) {
                        return Finish(startUtc, clock, request, requester, "locked", null, AdminConstants.ExitDenied,
                            "Session is locked (" + lockReason + "); request denied.");
                    }
                    if (!IsValidWorkingDirectory(request.WorkingDirectory)) {
                        return Finish(startUtc, clock, request, requester, "denied", null, AdminConstants.ExitDenied,
                            "Working directory does not exist: " + (request.WorkingDirectory ?? ""));
                    }
                    if (grantStore.HasActiveGrant(requester)) {
                        answer = ApprovalDecision.Grant;
                    } else {
                        answer = prompter.Prompt(request, requester, promptTimeoutSeconds);
                    }
                }
                if (answer == ApprovalDecision.Locked) {
                    return Finish(startUtc, clock, request, requester, "locked", null, AdminConstants.ExitDenied,
                        "Session locked during approval; request denied.");
                }
                if (answer == ApprovalDecision.Timeout) {
                    return Finish(startUtc, clock, request, requester, "timeout", null, AdminConstants.ExitTimeout,
                        "Approval request timed out after " + promptTimeoutSeconds + "s.");
                }
                if (answer == ApprovalDecision.Denied) {
                    return Finish(startUtc, clock, request, requester, "denied", null, AdminConstants.ExitDenied,
                        "Request denied by user.");
                }
                if (lockChecker.IsLocked(out lockReason)) {
                    return Finish(startUtc, clock, request, requester, "locked", null, AdminConstants.ExitDenied,
                        "Session locked before execution; request denied.");
                }
                if (answer == ApprovalDecision.Grant) {
                    grantStore.AddGrant(requester, grantDuration);
                    decision = "grant";
                } else {
                    decision = "once";
                }
            }

            if (!IsValidWorkingDirectory(request.WorkingDirectory)) {
                return Finish(startUtc, clock, request, requester, "denied", null, AdminConstants.ExitDenied,
                    "Working directory no longer exists: " + (request.WorkingDirectory ?? ""));
            }

            int exitCode;
            try {
                exitCode = runner.Run(request.Command, request.WorkingDirectory, request.TimeoutSeconds, onStdout, onStderr);
            } catch (Exception ex) {
                if (onStderr != null) onStderr(ex.Message + "\n");
                return Finish(startUtc, clock, request, requester, decision, 1, 1, ex.Message);
            }
            return Finish(startUtc, clock, request, requester, decision, exitCode, exitCode, "");
        }

        ExecOutcome Finish(DateTime startUtc, Stopwatch clock, ExecRequest request, RequesterIdentity requester,
            string decision, int? loggedExitCode, int returnCode, string error) {
            clock.Stop();
            auditLogger.Append(new AuditRecord {
                TimeUtc = startUtc,
                Requester = requester,
                ClientPid = requester != null ? requester.ClientPid : 0,
                ClientPath = requester != null ? requester.ClientPath : "",
                Command = request != null ? request.Command : "",
                WorkingDirectory = request != null ? request.WorkingDirectory : "",
                Decision = decision,
                ExitCode = loggedExitCode,
                DurationMs = clock.ElapsedMilliseconds
            });
            return new ExecOutcome {
                Decision = decision,
                ExitCode = returnCode,
                Error = error ?? ""
            };
        }
    }

    public static class PipeJson {
        public const int MaxRequestBytes = 4 * 1024 * 1024;
        static readonly JavaScriptSerializer Serializer = new JavaScriptSerializer { MaxJsonLength = MaxRequestBytes };

        public static string ReadLineBounded(Stream stream, int maxBytes) {
            if (stream == null) return null;
            int cap = maxBytes > 0 ? maxBytes : MaxRequestBytes;
            using (var ms = new MemoryStream()) {
                while (true) {
                    int b = stream.ReadByte();
                    if (b < 0) break;
                    if (b == '\n') break;
                    if (b == '\r') continue;
                    if (ms.Length >= cap) {
                        throw new InvalidDataException("IPC request exceeded " + cap + " byte limit.");
                    }
                    ms.WriteByte((byte)b);
                }
                if (ms.Length == 0) return null;
                return Encoding.UTF8.GetString(ms.ToArray());
            }
        }

        public static Dictionary<string, object> ParseObject(string json) {
            if (string.IsNullOrEmpty(json)) return null;
            return Serializer.Deserialize<Dictionary<string, object>>(json);
        }

        public static string Serialize(object obj) {
            return Serializer.Serialize(obj);
        }

        public static string GetString(Dictionary<string, object> dict, string key) {
            object val;
            if (dict == null || !dict.TryGetValue(key, out val) || val == null) return "";
            return Convert.ToString(val, CultureInfo.InvariantCulture);
        }

        public static int GetInt(Dictionary<string, object> dict, string key, int fallback) {
            object val;
            if (dict == null || !dict.TryGetValue(key, out val) || val == null) return fallback;
            try { return Convert.ToInt32(val, CultureInfo.InvariantCulture); }
            catch { return fallback; }
        }
    }

    public sealed class CaelestiaPalette {
        public bool IsLight;
        public string SurfaceContainer = "#261d20";
        public string SurfaceContainerLowest = "#130c0e";
        public string SurfaceContainerHigh = "#31282a";
        public string OnSurface = "#efdfe2";
        public string OnSurfaceVariant = "#d5c2c6";
        public string Primary = "#ffb0ca";
        public string OnPrimary = "#541d34";
        public string SecondaryContainer = "#5a3f48";
        public string OnSecondaryContainer = "#ffd9e3";
        public string Error = "#ffb4ab";
        public string ErrorContainer = "#93000a";
        public string OnErrorContainer = "#ffdad6";
        public string OutlineVariant = "#514347";

        public static CaelestiaPalette LoadFromScheme(string schemePath) {
            var palette = new CaelestiaPalette();
            string path = string.IsNullOrEmpty(schemePath) ? AdminConstants.GetDefaultSchemePath() : schemePath;
            if (!File.Exists(path)) return palette;
            try {
                var root = PipeJson.ParseObject(File.ReadAllText(path, Encoding.UTF8));
                if (root == null) return palette;
                palette.IsLight = string.Equals(PipeJson.GetString(root, "mode"), "light", StringComparison.OrdinalIgnoreCase);
                object coloursObj;
                if (!root.TryGetValue("colours", out coloursObj)) return palette;
                var colours = coloursObj as Dictionary<string, object>;
                if (colours == null) return palette;
                Dictionary<string, object> overrides = null;
                object ovObj;
                if (root.TryGetValue("windowsFaithful", out ovObj)) overrides = ovObj as Dictionary<string, object>;
                if (overrides == null && root.TryGetValue("windowsSurfaceTint", out ovObj)) overrides = ovObj as Dictionary<string, object>;

                palette.SurfaceContainer = Pick(colours, overrides, "surfaceContainer", palette.SurfaceContainer);
                palette.SurfaceContainerLowest = Pick(colours, overrides, "surfaceContainerLowest", palette.SurfaceContainerLowest);
                palette.SurfaceContainerHigh = Pick(colours, overrides, "surfaceContainerHigh", palette.SurfaceContainerHigh);
                palette.OnSurface = Pick(colours, overrides, "onSurface", palette.OnSurface);
                palette.OnSurfaceVariant = Pick(colours, overrides, "onSurfaceVariant", palette.OnSurfaceVariant);
                palette.Primary = Pick(colours, overrides, "primary", palette.Primary);
                palette.OnPrimary = Pick(colours, overrides, "onPrimary", palette.OnPrimary);
                palette.SecondaryContainer = Pick(colours, overrides, "secondaryContainer", palette.SecondaryContainer);
                palette.OnSecondaryContainer = Pick(colours, overrides, "onSecondaryContainer", palette.OnSecondaryContainer);
                palette.Error = Pick(colours, overrides, "error", palette.Error);
                palette.ErrorContainer = Pick(colours, overrides, "errorContainer", palette.ErrorContainer);
                palette.OnErrorContainer = Pick(colours, overrides, "onErrorContainer", palette.OnErrorContainer);
                palette.OutlineVariant = Pick(colours, overrides, "outlineVariant", palette.OutlineVariant);
            } catch {}
            return palette;
        }

        static string Pick(Dictionary<string, object> colours, Dictionary<string, object> overrides, string key, string fallback) {
            string v = overrides != null ? PipeJson.GetString(overrides, key) : "";
            if (string.IsNullOrEmpty(v)) v = PipeJson.GetString(colours, key);
            if (string.IsNullOrEmpty(v)) return fallback;
            return v.StartsWith("#", StringComparison.Ordinal) ? v : ("#" + v);
        }
    }
}
