// Entry point for caelestia-admin.exe (normal-integrity CLI client).
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Text;

namespace Caelestia.Admin {
    internal static class AdminCliProgram {
        static int Main(string[] args) {
            Console.OutputEncoding = new UTF8Encoding(false);
            if (args.Length == 0) {
                PrintUsage();
                return 2;
            }

            bool statusMode = false;
            bool jsonMode = false;
            bool revokeMode = false;
            string revokeKey = "";
            int timeoutSeconds = 0;
            var cmdParts = new List<string>();
            bool afterDashDash = false;

            for (int i = 0; i < args.Length; i++) {
                string a = args[i];
                if (!afterDashDash) {
                    if (a == "--") {
                        afterDashDash = true;
                        continue;
                    }
                    if (a == "-h" || a == "--help") {
                        PrintUsage();
                        return 0;
                    }
                    if (a == "--status") {
                        statusMode = true;
                        continue;
                    }
                    if (a == "--json") {
                        jsonMode = true;
                        continue;
                    }
                    if (a == "--revoke") {
                        revokeMode = true;
                        if (i + 1 < args.Length && !args[i + 1].StartsWith("-", StringComparison.Ordinal)) {
                            revokeKey = args[++i];
                        }
                        continue;
                    }
                    if (a == "--timeout") {
                        if (i + 1 >= args.Length || !int.TryParse(args[i + 1], NumberStyles.Integer, CultureInfo.InvariantCulture, out timeoutSeconds) || timeoutSeconds < 1) {
                            Console.Error.WriteLine("caelestia-admin: --timeout requires a positive integer (seconds).");
                            return 2;
                        }
                        i++;
                        continue;
                    }
                }
                cmdParts.Add(a);
            }

            string ownerSid = AdminConstants.GetCurrentUserSid();
            string pipeName = AdminConstants.GetPipeName(ownerSid);

            if (statusMode) {
                return RunStatus(pipeName, jsonMode);
            }
            if (revokeMode) {
                return RunRevoke(pipeName, revokeKey, jsonMode);
            }
            if (cmdParts.Count == 0) {
                Console.Error.WriteLine("caelestia-admin: missing command.");
                PrintUsage();
                return 2;
            }
            string command = string.Join(" ", cmdParts.ToArray());
            return RunExec(pipeName, command, Environment.CurrentDirectory, timeoutSeconds);
        }

        static NamedPipeClientStream Connect(string pipeName) {
            var client = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.None);
            client.Connect(2000);
            return client;
        }

        static int RunStatus(string pipeName, bool jsonMode) {
            try {
                using (var client = Connect(pipeName))
                using (var reader = new StreamReader(client, new UTF8Encoding(false), false, 4096, true))
                using (var writer = new StreamWriter(client, new UTF8Encoding(false), 4096, true)) {
                    writer.AutoFlush = true;
                    writer.WriteLine(PipeJson.Serialize(new Dictionary<string, object> { { "type", "status" } }));
                    string line = reader.ReadLine();
                    if (string.IsNullOrEmpty(line)) {
                        Console.Error.WriteLine("caelestia-admin: empty response from helper.");
                        return AdminConstants.ExitUnavailable;
                    }
                    if (jsonMode) {
                        Console.Out.WriteLine(line);
                        return 0;
                    }
                    var resp = PipeJson.ParseObject(line);
                    Console.Out.WriteLine("Helper: running (PID " + PipeJson.GetInt(resp, "pid", 0) + ")");
                    object grantsObj;
                    var grants = (resp != null && resp.TryGetValue("grants", out grantsObj)) ? grantsObj as ArrayList : null;
                    if (grants == null || grants.Count == 0) {
                        Console.Out.WriteLine("Active grants: none");
                    } else {
                        Console.Out.WriteLine("Active grants (" + grants.Count + "):");
                        for (int i = 0; i < grants.Count; i++) {
                            var g = grants[i] as Dictionary<string, object>;
                            if (g == null) continue;
                            int rem = PipeJson.GetInt(g, "remainingSeconds", 0);
                            Console.Out.WriteLine(string.Format(CultureInfo.InvariantCulture,
                                "  - {0} (PID {1}) expires {2} ({3}m {4}s left)",
                                PipeJson.GetString(g, "name"),
                                PipeJson.GetInt(g, "pid", 0),
                                PipeJson.GetString(g, "expiresAtUtc"),
                                rem / 60, rem % 60));
                        }
                    }
                    return 0;
                }
            } catch (TimeoutException) {
                if (jsonMode) {
                    Console.Out.WriteLine("{\"type\":\"status\",\"running\":false,\"pid\":0,\"grants\":[]}");
                    return 0;
                }
                Console.Out.WriteLine("Helper: not running");
                return AdminConstants.ExitUnavailable;
            } catch (IOException) {
                if (jsonMode) {
                    Console.Out.WriteLine("{\"type\":\"status\",\"running\":false,\"pid\":0,\"grants\":[]}");
                    return 0;
                }
                Console.Out.WriteLine("Helper: not running");
                return AdminConstants.ExitUnavailable;
            }
        }

        static int RunRevoke(string pipeName, string requesterKey, bool jsonMode) {
            try {
                using (var client = Connect(pipeName))
                using (var reader = new StreamReader(client, new UTF8Encoding(false), false, 4096, true))
                using (var writer = new StreamWriter(client, new UTF8Encoding(false), 4096, true)) {
                    writer.AutoFlush = true;
                    writer.WriteLine(PipeJson.Serialize(new Dictionary<string, object> {
                        { "type", "revoke" },
                        { "requesterKey", requesterKey ?? "" }
                    }));
                    string line = reader.ReadLine();
                    if (jsonMode) {
                        Console.Out.WriteLine(line ?? "{\"type\":\"revoke\",\"revoked\":false,\"count\":0}");
                        return 0;
                    }
                    var resp = PipeJson.ParseObject(line);
                    int count = PipeJson.GetInt(resp, "count", 0);
                    Console.Out.WriteLine(count > 0 ? ("Revoked " + count + " grant(s).") : "No active grant to revoke.");
                    return 0;
                }
            } catch (Exception ex) {
                Console.Error.WriteLine("caelestia-admin: helper unavailable (" + ex.Message + ")");
                return AdminConstants.ExitUnavailable;
            }
        }

        static int RunExec(string pipeName, string command, string cwd, int timeoutSeconds) {
            try {
                using (var client = Connect(pipeName))
                using (var reader = new StreamReader(client, new UTF8Encoding(false), false, 4096, true))
                using (var writer = new StreamWriter(client, new UTF8Encoding(false), 4096, true)) {
                    writer.AutoFlush = true;
                    writer.WriteLine(PipeJson.Serialize(new Dictionary<string, object> {
                        { "type", "exec" },
                        { "command", command },
                        { "cwd", cwd ?? "" },
                        { "timeoutSeconds", timeoutSeconds }
                    }));
                    string line;
                    while ((line = reader.ReadLine()) != null) {
                        var frame = PipeJson.ParseObject(line);
                        if (frame == null) continue;
                        string type = PipeJson.GetString(frame, "type");
                        if (type == "stdout") {
                            Console.Out.Write(PipeJson.GetString(frame, "data"));
                            Console.Out.Flush();
                        } else if (type == "stderr") {
                            Console.Error.Write(PipeJson.GetString(frame, "data"));
                            Console.Error.Flush();
                        } else if (type == "exit") {
                            string err = PipeJson.GetString(frame, "error");
                            if (!string.IsNullOrEmpty(err)) {
                                Console.Error.WriteLine("caelestia-admin: " + err);
                            }
                            return PipeJson.GetInt(frame, "code", 1);
                        }
                    }
                    Console.Error.WriteLine("caelestia-admin: connection closed before exit status.");
                    return 1;
                }
            } catch (TimeoutException) {
                Console.Error.WriteLine("caelestia-admin: helper is not running. Enable Admin helper in Nexus > Services.");
                return AdminConstants.ExitUnavailable;
            } catch (IOException ex) {
                Console.Error.WriteLine("caelestia-admin: helper unavailable (" + ex.Message + ").");
                return AdminConstants.ExitUnavailable;
            }
        }

        static void PrintUsage() {
            Console.Out.WriteLine("Usage:");
            Console.Out.WriteLine("  caelestia-admin [--timeout <seconds>] [--] <PowerShell 7 command>");
            Console.Out.WriteLine("  caelestia-admin --status [--json]");
            Console.Out.WriteLine("  caelestia-admin --revoke [requesterKey]");
        }
    }
}
