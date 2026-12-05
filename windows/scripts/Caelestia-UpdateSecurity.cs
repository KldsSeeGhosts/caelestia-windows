// Windows PowerShell 5.1 / .NET Framework 4.8. No third-party runtime.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace Caelestia.Update {
    public static class Transport {
        private const int CopyBufferSize = 262144;

        public static void ValidateUri(Uri uri, string[] hosts) {
            if (!uri.IsAbsoluteUri || uri.Scheme != "https" || uri.Port != 443 ||
                uri.UserInfo.Length != 0 || uri.Fragment.Length != 0 || uri.IsUnc ||
                Array.IndexOf(hosts, uri.Host) < 0) throw new FormatException("Unsafe update URI.");
        }

        // One cancellation deadline covers DNS/connect, every redirect and body.
        // No global TLS, certificate validation or OS security settings changed.
        public static byte[] Fetch(string address, string[] hosts, int redirects, long cap,
                                  long expectedSize, string hash, string destination, int milliseconds) {
            return Fetch(address, hosts, redirects, cap, expectedSize, hash, destination, milliseconds, null);
        }

        public static byte[] Fetch(string address, string[] hosts, int redirects, long cap,
                                  long expectedSize, string hash, string destination, int milliseconds,
                                  Action<long, long> progress) {
            ValidateTransportBounds(cap, milliseconds);
            using (var cancel = new CancellationTokenSource(milliseconds))
            using (var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false,
                UseDefaultCredentials = false, AutomaticDecompression = DecompressionMethods.None })
            using (var client = new HttpClient(handler)) {
                client.Timeout = Timeout.InfiniteTimeSpan;
                Uri uri = new Uri(address, UriKind.Absolute);
                if (!string.IsNullOrEmpty(destination) && expectedSize >= 4194304 && expectedSize <= cap) {
                    FetchRanged(client, uri, hosts, redirects, cap, expectedSize, hash, destination,
                        cancel.Token, progress);
                    return null;
                }
                return FetchSingle(client, uri, hosts, redirects, cap, expectedSize, hash, destination,
                    cancel.Token, progress);
            }
        }

        public static byte[][] FetchPair(string firstAddress, string secondAddress, string[] hosts,
                                        int redirects, long cap, int milliseconds) {
            ValidateTransportBounds(cap, milliseconds);
            using (var cancel = new CancellationTokenSource(milliseconds))
            using (var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false,
                UseDefaultCredentials = false, AutomaticDecompression = DecompressionMethods.None })
            using (var client = new HttpClient(handler)) {
                client.Timeout = Timeout.InfiniteTimeSpan;
                Uri first = new Uri(firstAddress, UriKind.Absolute);
                Uri second = new Uri(secondAddress, UriKind.Absolute);
                using (var pairCancel = CancellationTokenSource.CreateLinkedTokenSource(cancel.Token)) {
                    Task<byte[]> firstTask = Task.Run(delegate {
                        try {
                            return FetchSingle(client, first, hosts, redirects, cap, -1, null, null, pairCancel.Token, null);
                        } catch {
                            try { pairCancel.Cancel(); } catch { }
                            throw;
                        }
                    });
                    Task<byte[]> secondTask = Task.Run(delegate {
                        try {
                            return FetchSingle(client, second, hosts, redirects, cap, -1, null, null, pairCancel.Token, null);
                        } catch {
                            try { pairCancel.Cancel(); } catch { }
                            throw;
                        }
                    });
                    try {
                        Task.WhenAll(firstTask, secondTask).GetAwaiter().GetResult();
                    } finally {
                        try { Task.WaitAll(new Task[] { firstTask, secondTask }); } catch (AggregateException) { }
                    }
                    return new byte[][] { firstTask.Result, secondTask.Result };
                }
            }
        }

        private static void ValidateTransportBounds(long cap, int milliseconds) {
            if (cap < 1 || cap > 1073741824 || milliseconds < 1 || milliseconds > 1800000)
                throw new FormatException("Invalid transport bounds.");
        }

        private static byte[] FetchSingle(HttpClient client, Uri initial, string[] hosts, int redirects,
                                         long cap, long expectedSize, string hash, string destination,
                                         CancellationToken token, Action<long, long> progress) {
            Uri uri = initial;
            for (int hop = 0; ; hop++) {
                ValidateUri(uri, hosts);
                using (var request = new HttpRequestMessage(HttpMethod.Get, uri))
                using (var response = client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead,
                                                      token).GetAwaiter().GetResult()) {
                    int status = (int)response.StatusCode;
                    if (status >= 300 && status < 400) {
                        if (hop >= redirects || response.Headers.Location == null)
                            throw new IOException("Update redirect refused.");
                        uri = new Uri(uri, response.Headers.Location); continue;
                    }
                    if (status != 200) throw new IOException("Update HTTP failure.");
                    HttpResponseMessage activeResponse = response;
                    using (token.Register(delegate { try { activeResponse.Dispose(); } catch { } }))
                    using (var input = response.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                    using (Stream output = string.IsNullOrEmpty(destination) ? (Stream)new MemoryStream() :
                        new FileStream(destination, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None)) {
                        CopyBounded(input, output, cap, expectedSize, hash, token, progress);
                        if (string.IsNullOrEmpty(destination)) return ((MemoryStream)output).ToArray();
                        return null;
                    }
                }
            }
        }

        private static void FetchRanged(HttpClient client, Uri initial, string[] hosts, int redirects,
                                       long cap, long expectedSize, string hash, string destination,
                                       CancellationToken token, Action<long, long> progress) {
            long chunkSize = (expectedSize + 5) / 6;
            long firstEnd = chunkSize - 1;
            Uri finalUri;
            using (var firstResponse = OpenFirstRange(client, initial, hosts, redirects, firstEnd, token, out finalUri)) {
                int status = (int)firstResponse.StatusCode;
                if (status == 200) {
                    HttpResponseMessage activeFirst = firstResponse;
                    using (token.Register(delegate { try { activeFirst.Dispose(); } catch { } }))
                    using (var input = firstResponse.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                    using (var output = new FileStream(destination, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None)) {
                        CopyBounded(input, output, cap, expectedSize, hash, token, progress);
                    }
                    return;
                }
                if (status != 206 || !ValidContentRange(firstResponse, 0, firstEnd, expectedSize))
                    throw new IOException("Update HTTP failure.");

                EnableParallelConnections(finalUri);

                using (var groupCancel = CancellationTokenSource.CreateLinkedTokenSource(token))
                using (var file = new FileStream(destination, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None)) {
                    file.SetLength(expectedSize);
                    var state = new RangedCopyState(file, expectedSize, progress);
                    Task[] tasks = new Task[6];
                    for (int index = 0; index < 6; index++) {
                        int chunk = index;
                        long start = chunk * chunkSize;
                        long end = Math.Min(start + chunkSize - 1, expectedSize - 1);
                        if (chunk == 0) {
                            HttpResponseMessage activeFirst = firstResponse;
                            tasks[chunk] = Task.Run(delegate {
                                try {
                                    using (groupCancel.Token.Register(delegate { try { activeFirst.Dispose(); } catch { } }))
                                    using (var input = activeFirst.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                                        state.CopyChunk(input, start, end, groupCancel.Token);
                                } catch {
                                    try { groupCancel.Cancel(); } catch { }
                                    throw;
                                }
                            });
                        } else {
                            tasks[chunk] = Task.Run(delegate {
                                try {
                                    using (var response = OpenChunk(client, finalUri, start, end, expectedSize, groupCancel.Token)) {
                                        HttpResponseMessage activeResponse = response;
                                        using (groupCancel.Token.Register(delegate { try { activeResponse.Dispose(); } catch { } }))
                                        using (var input = response.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
                                            state.CopyChunk(input, start, end, groupCancel.Token);
                                    }
                                } catch {
                                    try { groupCancel.Cancel(); } catch { }
                                    throw;
                                }
                            });
                        }
                    }
                    WaitAllReporting(tasks, state.Report, groupCancel);
                    if (Interlocked.Read(ref state.TotalBytes) != expectedSize)
                        throw new IOException("Update body size mismatch.");
                    if (!string.IsNullOrEmpty(hash)) VerifyFileHash(file, expectedSize, hash, token);
                    state.Finish();
                }
            }
        }

        private static HttpResponseMessage OpenFirstRange(HttpClient client, Uri initial, string[] hosts,
                                                         int redirects, long firstEnd, CancellationToken token,
                                                         out Uri finalUri) {
            Uri uri = initial;
            for (int hop = 0; ; hop++) {
                ValidateUri(uri, hosts);
                HttpResponseMessage response = null;
                using (var request = new HttpRequestMessage(HttpMethod.Get, uri)) {
                    request.Headers.Range = new RangeHeaderValue(0, firstEnd);
                    response = client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead,
                        token).GetAwaiter().GetResult();
                }
                int status = (int)response.StatusCode;
                if (status >= 300 && status < 400) {
                    if (hop >= redirects || response.Headers.Location == null) {
                        response.Dispose();
                        throw new IOException("Update redirect refused.");
                    }
                    Uri next = new Uri(uri, response.Headers.Location);
                    response.Dispose();
                    uri = next;
                    continue;
                }
                if (status != 200 && status != 206) {
                    response.Dispose();
                    throw new IOException("Update HTTP failure.");
                }
                finalUri = uri;
                return response;
            }
        }

        private static HttpResponseMessage OpenChunk(HttpClient client, Uri uri, long start, long end,
                                                    long totalSize, CancellationToken token) {
            HttpResponseMessage response;
            using (var request = new HttpRequestMessage(HttpMethod.Get, uri)) {
                request.Headers.Range = new RangeHeaderValue(start, end);
                response = client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead,
                    token).GetAwaiter().GetResult();
            }
            if ((int)response.StatusCode != 206 || !ValidContentRange(response, start, end, totalSize)) {
                response.Dispose();
                throw new IOException("Update HTTP failure.");
            }
            return response;
        }

        private static bool ValidContentRange(HttpResponseMessage response, long start, long end, long totalSize) {
            ContentRangeHeaderValue range = response.Content.Headers.ContentRange;
            return range != null && range.HasLength && range.Length == totalSize &&
                range.From == start && range.To == end &&
                string.Equals(range.Unit, "bytes", StringComparison.OrdinalIgnoreCase);
        }

        // .NET Framework defaults each ServicePoint to two connections. Tune only
        // the final URI's ServicePoint; modern .NET ignores this legacy object.
#pragma warning disable
        private static void EnableParallelConnections(Uri uri) {
            try {
                ServicePoint point = ServicePointManager.FindServicePoint(uri);
                point.ConnectionLimit = Math.Max(point.ConnectionLimit, 8);
            } catch (NotSupportedException) {
            }
        }
#pragma warning restore

        private static void VerifyFileHash(FileStream file, long expectedSize, string expectedHash,
                                          CancellationToken token) {
            file.Flush();
            file.Seek(0, SeekOrigin.Begin);
            using (var sha = SHA256.Create()) {
                byte[] buffer = new byte[CopyBufferSize];
                long total = 0;
                while (true) {
                    int count = file.ReadAsync(buffer, 0, buffer.Length, token).GetAwaiter().GetResult();
                    if (count == 0) break;
                    total = checked(total + count);
                    sha.TransformBlock(buffer, 0, count, null, 0);
                }
                token.ThrowIfCancellationRequested();
                sha.TransformFinalBlock(new byte[0], 0, 0);
                if (total != expectedSize) throw new IOException("Update body size mismatch.");
                string actual = BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant();
                if (actual != expectedHash) throw new IOException("Update body hash mismatch.");
            }
        }

        private static void WaitAllReporting(Task[] tasks, Action report, CancellationTokenSource cancel) {
            Exception reportError = null;
            try {
                while (!Task.WaitAll(tasks, 50)) {
                    try {
                        report();
                    } catch (Exception ex) {
                        reportError = ex;
                        if (cancel != null) { try { cancel.Cancel(); } catch { } }
                        break;
                    }
                }
            } catch (AggregateException) {
                // Task.WhenAll below rethrows the original first failure instead
                // of the aggregate wrapper.
            }
            try {
                Task.WaitAll(tasks);
            } catch (AggregateException) {
            }
            if (reportError != null) {
                System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(reportError).Throw();
            }
            Task.WhenAll(tasks).GetAwaiter().GetResult();
        }

        private sealed class RangedCopyState {
            private readonly FileStream file;
            private readonly long expectedSize;
            private readonly Action<long, long> progress;
            private readonly object fileLock = new object();
            private readonly object progressLock = new object();
            private readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
            public long TotalBytes;

            public RangedCopyState(FileStream output, long size, Action<long, long> report) {
                file = output; expectedSize = size; progress = report;
                if (progress != null) progress(0, expectedSize);
            }

            public void CopyChunk(Stream input, long start, long end, CancellationToken token) {
                long length = end - start + 1;
                long received = 0;
                long offset = start;
                byte[] buffer = new byte[CopyBufferSize];
                while (true) {
                    long remaining = length - received;
                    int wanted = (int)Math.Min((long)buffer.Length, remaining + 1);
                    int count = input.ReadAsync(buffer, 0, wanted, token).GetAwaiter().GetResult();
                    if (count == 0) break;
                    received = checked(received + count);
                    if (received > length) throw new IOException("Update body size mismatch.");
                    lock (fileLock) {
                        file.Seek(offset, SeekOrigin.Begin);
                        file.Write(buffer, 0, count);
                    }
                    offset += count;
                    Interlocked.Add(ref TotalBytes, count);
                }
                token.ThrowIfCancellationRequested();
                if (received != length) throw new IOException("Update body size mismatch.");
            }

            public void Report() {
                if (progress == null) return;
                lock (progressLock) {
                    if (clock.ElapsedMilliseconds >= 250) {
                        progress(Interlocked.Read(ref TotalBytes), expectedSize);
                        clock.Restart();
                    }
                }
            }

            public void Finish() {
                if (progress == null) return;
                lock (progressLock) progress(Interlocked.Read(ref TotalBytes), expectedSize);
            }
        }

        public static void CopyBounded(Stream input, Stream output, long cap, long expectedSize,
                                       string expectedHash, CancellationToken token) {
            CopyBounded(input, output, cap, expectedSize, expectedHash, token, null);
        }

        public static void CopyBounded(Stream input, Stream output, long cap, long expectedSize,
                                       string expectedHash, CancellationToken token, Action<long, long> progress) {
            SHA256 sha = string.IsNullOrEmpty(expectedHash) ? null : SHA256.Create();
            try {
                byte[] buffer = new byte[CopyBufferSize]; long total = 0;
                var clock = System.Diagnostics.Stopwatch.StartNew();
                if (progress != null) progress(0, expectedSize);
                while (true) {
                    int count = input.ReadAsync(buffer, 0, buffer.Length, token).GetAwaiter().GetResult();
                    if (count == 0) break;
                    total = checked(total + count);
                    if (total > cap) throw new IOException("Update body exceeds bound.");
                    if (sha != null) sha.TransformBlock(buffer, 0, count, null, 0);
                    output.Write(buffer, 0, count);
                    // Report on the caller's thread, at most four times per
                    // second. The final size/hash/cancellation gates stay below.
                    if (progress != null && clock.ElapsedMilliseconds >= 250) {
                        progress(total, expectedSize); clock.Restart();
                    }
                }
                token.ThrowIfCancellationRequested();
                if (sha != null) {
                    sha.TransformFinalBlock(new byte[0], 0, 0);
                    if (expectedSize >= 0 && total != expectedSize) throw new IOException("Update body size mismatch.");
                    string hash = BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant();
                    if (hash != expectedHash) throw new IOException("Update body hash mismatch.");
                } else if (expectedSize >= 0 && total != expectedSize) {
                    throw new IOException("Update body size mismatch.");
                }
                if (progress != null) progress(total, expectedSize);
            } finally {
                if (sha != null) sha.Dispose();
            }
        }

        public static void CreateZip(string directory, string zipPath) {
            AssertUpdatePath(directory);
            AssertUpdatePath(zipPath);
            AssertNoReparsePoints(directory);
            string canonicalDirectory = Path.GetFullPath(directory).TrimEnd('\\');
            string root = Path.GetFileName(canonicalDirectory);
            AssertZipComponent(root);
            string[] files = Directory.GetFiles(canonicalDirectory, "*", SearchOption.AllDirectories);
            Array.Sort(files, StringComparer.Ordinal);
            using (var output = new FileStream(zipPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            using (var archive = new ZipArchive(output, ZipArchiveMode.Create)) {
                foreach (string file in files) {
                    string fullFile = Path.GetFullPath(file);
                    if (!fullFile.StartsWith(canonicalDirectory + "\\", StringComparison.OrdinalIgnoreCase))
                        throw new IOException("Unsafe ZIP inventory.");
                    string relative = fullFile.Substring(canonicalDirectory.Length + 1).Replace('\\', '/');
                    foreach (string part in relative.Split('/')) AssertZipComponent(part);
                    var entry = archive.CreateEntry(root + "/" + relative, CompressionLevel.Optimal);
                    entry.LastWriteTime = new DateTimeOffset(1980, 1, 1, 0, 0, 0, TimeSpan.Zero);
                    using (var input = new FileStream(fullFile, FileMode.Open, FileAccess.Read, FileShare.Read))
                    using (var entryStream = entry.Open())
                        input.CopyTo(entryStream);
                }
            }
        }

        public static void ExtractZip(string zipPath, string destination, string root,
                                     long expectedEntries, long expectedUnpackedSize,
                                     Action<long, long> progress) {
            AssertZipComponent(root);
            AssertUpdatePath(zipPath);
            AssertUpdatePath(destination);
            if (Directory.Exists(destination) || File.Exists(destination))
                throw new IOException("Extraction requires a fresh directory.");
            if (expectedEntries < 1 || expectedEntries > 50000 ||
                expectedUnpackedSize < 1 || expectedUnpackedSize > 4294967296)
                throw new FormatException("Invalid ZIP bounds.");

            ZipEntryPlan[] plans;
            var directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            // Hold a FileShare.Read handle open from preflight through worker
            // completion so the archive cannot be modified, replaced, or deleted
            // between inventory validation and extraction.
            using (var zipPin = new FileStream(zipPath, FileMode.Open, FileAccess.Read, FileShare.Read)) {
                using (var archive = new ZipArchive(zipPin, ZipArchiveMode.Read, true)) {
                    if (archive.Entries.Count != expectedEntries) throw new IOException("ZIP entry count mismatch.");
                    plans = new ZipEntryPlan[archive.Entries.Count];
                    var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    var files = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    long total = 0;
                    for (int index = 0; index < archive.Entries.Count; index++) {
                        ZipArchiveEntry entry = archive.Entries[index];
                        string name = entry.FullName;
                        bool isDirectory = name.EndsWith("/", StringComparison.Ordinal);
                        string relative = isDirectory ? name.Substring(0, name.Length - 1) : name;
                        string[] parts = relative.Split('/');
                        foreach (string part in parts) AssertZipComponent(part);
                        if (!string.Equals(parts[0], root, StringComparison.Ordinal) ||
                            (parts.Length == 1 && !isDirectory) || !seen.Add(relative) ||
                            (isDirectory && entry.Length != 0) || entry.Length < 0 ||
                            entry.Length > expectedUnpackedSize) throw new IOException("Unsafe ZIP inventory.");
                        uint attributes = unchecked((uint)entry.ExternalAttributes);
                        uint unixType = (attributes >> 16) & 61440;
                        if ((unixType != 0 && unixType != 16384 && unixType != 32768) ||
                            (attributes & 1088) != 0 || (unixType == 16384 && !isDirectory) ||
                            (unixType == 32768 && isDirectory))
                            throw new IOException("ZIP link/device refused.");
                        if (entry.Length > expectedUnpackedSize - total)
                            throw new IOException("ZIP exceeds signed unpacked size.");
                        total += entry.Length;
                        if (!isDirectory) files.Add(relative);
                        string target = destination.TrimEnd('\\') + "\\" + relative.Replace('/', '\\');
                        plans[index] = new ZipEntryPlan(index, relative, target, isDirectory, entry.Length);
                    }
                    if (total != expectedUnpackedSize) throw new IOException("ZIP unpacked size mismatch.");
                    foreach (string name in seen) {
                        string parent = name;
                        int slash;
                        while ((slash = parent.LastIndexOf('/')) >= 0) {
                            parent = parent.Substring(0, slash);
                            if (files.Contains(parent)) throw new IOException("ZIP file/directory collision.");
                        }
                    }
                    foreach (ZipEntryPlan plan in plans) {
                        string directoryRelative;
                        if (plan.IsDirectory) directoryRelative = plan.Relative;
                        else {
                            int slash = plan.Relative.LastIndexOf('/');
                            directoryRelative = slash < 0 ? "" : plan.Relative.Substring(0, slash);
                        }
                        AddDirectoryChain(directories, destination, directoryRelative);
                    }
                }

                // No arbitrary compression ratio cap: real source/QML archives may be
                // extremely compressible. Authenticated absolute size/count caps and
                // counting every byte bound disk use without rejecting legitimate zeros.
                bool created = false;
                try {
                    AssertUpdatePath(destination);
                    Directory.CreateDirectory(destination);
                    created = true;
                    if ((File.GetAttributes(destination) & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("Linked update path refused.");
                    var orderedDirectories = new List<string>(directories);
                    orderedDirectories.Sort(delegate(string a, string b) { return a.Length.CompareTo(b.Length); });
                    foreach (string directory in orderedDirectories) {
                        AssertUpdatePath(directory);
                        Directory.CreateDirectory(directory);
                        if ((File.GetAttributes(directory) & FileAttributes.ReparsePoint) != 0)
                            throw new IOException("Linked update path refused.");
                    }

                    int workerCount = Math.Min(Math.Min(Environment.ProcessorCount, 8), plans.Length);
                    var state = new ZipProgress(progress, expectedEntries);
                    state.Start();
                    using (var extractCancel = new CancellationTokenSource()) {
                        Task[] workers = new Task[workerCount];
                        for (int index = 0; index < workerCount; index++) {
                            int worker = index;
                            workers[index] = Task.Run(delegate {
                                try {
                                    ExtractZipWorker(zipPath, plans, worker, workerCount, state, extractCancel.Token);
                                } catch {
                                    try { extractCancel.Cancel(); } catch { }
                                    throw;
                                }
                            });
                        }
                        WaitAllReporting(workers, state.Report, extractCancel);
                    }
                    state.Finish();
                } catch {
                    if (created) {
                        AssertUpdatePath(destination);
                        AssertNoReparsePoints(destination);
                        Directory.Delete(destination, true);
                    }
                    throw;
                }
            }
        }

        private sealed class ZipEntryPlan {
            public readonly int Index;
            public readonly string Relative;
            public readonly string Target;
            public readonly bool IsDirectory;
            public readonly long Length;
            public ZipEntryPlan(int index, string relative, string target, bool directory, long length) {
                Index = index; Relative = relative; Target = target; IsDirectory = directory; Length = length;
            }
        }

        private sealed class ZipProgress {
            private readonly Action<long, long> progress;
            private readonly long expectedEntries;
            private readonly object progressLock = new object();
            private readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
            private long completed;

            public ZipProgress(Action<long, long> report, long entries) {
                progress = report; expectedEntries = entries;
            }
            public void Start() {
                if (progress != null) progress(0, expectedEntries);
            }
            public void EntryComplete() {
                Interlocked.Increment(ref completed);
            }
            public void Report() {
                if (progress == null) return;
                lock (progressLock) {
                    if (clock.ElapsedMilliseconds >= 250) {
                        progress(Interlocked.Read(ref completed), expectedEntries);
                        clock.Restart();
                    }
                }
            }
            public void Finish() {
                if (progress == null) return;
                lock (progressLock) progress(Interlocked.Read(ref completed), expectedEntries);
            }
        }

        private static void ExtractZipWorker(string zipPath, ZipEntryPlan[] plans, int worker,
                                            int workerCount, ZipProgress state, CancellationToken token) {
            using (var file = new FileStream(zipPath, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var archive = new ZipArchive(file, ZipArchiveMode.Read)) {
                byte[] buffer = new byte[65536];
                int share = plans.Length / workerCount;
                int remainder = plans.Length % workerCount;
                int first = worker * share + Math.Min(worker, remainder);
                int last = first + share + (worker < remainder ? 1 : 0);
                for (int index = first; index < last; index++) {
                    token.ThrowIfCancellationRequested();
                    ZipEntryPlan plan = plans[index];
                    if (!plan.IsDirectory) {
                        AssertUpdatePath(plan.Target);
                        ZipArchiveEntry entry = archive.Entries[plan.Index];
                        using (var input = entry.Open())
                        using (var output = new FileStream(plan.Target, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                            long total = 0;
                            while (true) {
                                token.ThrowIfCancellationRequested();
                                int count = input.Read(buffer, 0, buffer.Length);
                                if (count == 0) break;
                                total = checked(total + count);
                                if (total > plan.Length) throw new IOException("ZIP entry size mismatch.");
                                output.Write(buffer, 0, count);
                            }
                            if (total != plan.Length) throw new IOException("ZIP entry size mismatch.");
                        }
                    }
                    state.EntryComplete();
                }
            }
        }

        private static void AddDirectoryChain(HashSet<string> directories, string destination, string relative) {
            if (relative.Length == 0) return;
            string current = destination.TrimEnd('\\');
            foreach (string part in relative.Split('/')) {
                current += "\\" + part;
                directories.Add(current);
            }
        }

        private static readonly char[] InvalidComponentChars = new char[] {
            '\\', '/', ':', '*', '?', '"', '<', '>', '|'
        };

        private static void AssertZipComponent(string part) {
            if (string.IsNullOrEmpty(part) || part.Length > 255 || part == "." || part == "..")
                throw new FormatException("Unsafe ZIP component.");
            for (int index = 0; index < part.Length; index++) {
                char c = part[index];
                if (c < 32 || c == 127 || Array.IndexOf(InvalidComponentChars, c) >= 0)
                    throw new FormatException("Unsafe ZIP component.");
            }
            char last = part[part.Length - 1];
            if (last == '.' || last == ' ' || IsReservedComponent(part))
                throw new FormatException("Unsafe ZIP component.");
        }

        private static bool IsReservedComponent(string part) {
            string name = part;
            int dot = name.IndexOf('.');
            if (dot >= 0) name = name.Substring(0, dot);
            string upper = name.ToUpperInvariant();
            if (upper == "CON" || upper == "PRN" || upper == "AUX" || upper == "NUL" ||
                upper == "CONIN$" || upper == "CONOUT$" || upper == "CLOCK$") return true;
            if (upper.Length == 4 && (upper.StartsWith("COM", StringComparison.Ordinal) ||
                upper.StartsWith("LPT", StringComparison.Ordinal))) {
                char digit = upper[3];
                return (digit >= '0' && digit <= '9') || digit == '\u00b9' || digit == '\u00b2' || digit == '\u00b3';
            }
            return false;
        }

        private static void AssertUpdatePath(string path) {
            ValidatePathSyntax(path);
            for (string ancestor = path; !string.IsNullOrEmpty(ancestor); ancestor = Path.GetDirectoryName(ancestor)) {
                try {
                    if ((File.GetAttributes(ancestor) & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("Linked update path refused.");
                } catch (FileNotFoundException) {
                } catch (DirectoryNotFoundException) {
                }
            }
        }

        private static void ValidatePathSyntax(string path) {
            bool invalid = string.IsNullOrEmpty(path) || path.Length < 3 ||
                !((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) ||
                path[1] != ':' || path[2] != '\\' || path.IndexOf('/') >= 0;
            if (!invalid) {
                string full = Path.GetFullPath(path);
                string trimmed = path.TrimEnd('\\');
                invalid = !string.Equals(full.TrimEnd('\\'), trimmed, StringComparison.Ordinal) ||
                    string.Equals(trimmed, Path.GetPathRoot(path).TrimEnd('\\'), StringComparison.Ordinal);
            }
            if (invalid) throw new FormatException("Unsafe update path.");
            foreach (string part in path.Substring(3).TrimEnd('\\').Split(new char[] { '\\' }))
                AssertZipComponent(part);
        }

        private static void AssertNoReparsePoints(string root) {
            var pending = new Stack<string>();
            pending.Push(root);
            while (pending.Count != 0) {
                foreach (string item in Directory.GetFileSystemEntries(pending.Pop())) {
                    FileAttributes attributes = File.GetAttributes(item);
                    if ((attributes & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("Refusing to remove a tree containing a reparse point: " + item);
                    if ((attributes & FileAttributes.Directory) != 0) pending.Push(item);
                }
            }
        }
    }

    public static class Security {
        public static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        public static string Hash(byte[] value) {
            using (var sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(value)).Replace("-", "").ToLowerInvariant();
        }
        public static byte[] Pae(string type, byte[] payload) {
            byte[] t = Utf8.GetBytes(type);
            byte[] a = Encoding.ASCII.GetBytes("DSSEv1 " + t.Length.ToString(CultureInfo.InvariantCulture) + " ");
            byte[] b = Encoding.ASCII.GetBytes(" " + payload.Length.ToString(CultureInfo.InvariantCulture) + " ");
            using (var stream = new MemoryStream()) {
                stream.Write(a, 0, a.Length); stream.Write(t, 0, t.Length);
                stream.Write(b, 0, b.Length); stream.Write(payload, 0, payload.Length);
                return stream.ToArray();
            }
        }
        public static byte[] Base64(string value) {
            // Convert.FromBase64String alone accepts whitespace.
            byte[] result = Convert.FromBase64String(value);
            if (Convert.ToBase64String(result) != value) throw new FormatException("Noncanonical base64.");
            return result;
        }
        public static string KeyId(byte[] x, byte[] y) {
            if (x.Length != 32 || y.Length != 32) throw new FormatException("Invalid P256 coordinates.");
            using (var stream = new MemoryStream()) {
                byte[] prefix = Encoding.ASCII.GetBytes("caelestia-ecdsa-p256:");
                stream.Write(prefix, 0, prefix.Length); stream.Write(x, 0, 32); stream.Write(y, 0, 32);
                return Hash(stream.ToArray());
            }
        }
        public static bool Verify(byte[] data, byte[] signature, byte[] x, byte[] y) {
            if (signature.Length != 64 || x.Length != 32 || y.Length != 32) return false;
            // BCRYPT_ECCPUBLIC_BLOB, ECDSA public P256 magic ECS1, cbKey=32.
            // CNG avoids modern-only ECParameters/ImportSubjectPublicKeyInfo APIs.
            byte[] blob = new byte[72];
            blob[0] = 0x45; blob[1] = 0x43; blob[2] = 0x53; blob[3] = 0x31; blob[4] = 32;
            Buffer.BlockCopy(x, 0, blob, 8, 32); Buffer.BlockCopy(y, 0, blob, 40, 32);
            using (CngKey key = CngKey.Import(blob, CngKeyBlobFormat.EccPublicBlob))
            using (var ecdsa = new ECDsaCng(key))
                return ecdsa.VerifyData(data, signature, HashAlgorithmName.SHA256);
        }
        public static byte[] Sign(byte[] data, byte[] pkcs8) {
            using (CngKey key = CngKey.Import(pkcs8, CngKeyBlobFormat.Pkcs8PrivateBlob))
            using (var ecdsa = new ECDsaCng(key)) {
                if (ecdsa.KeySize != 256) throw new FormatException("Only P256 is supported.");
                byte[] signature = ecdsa.SignData(data, HashAlgorithmName.SHA256);
                if (signature.Length != 64) throw new FormatException("Expected P1363 signature.");
                return signature;
            }
        }
        public static byte[] PublicFromPrivate(byte[] pkcs8) {
            using (CngKey key = CngKey.Import(pkcs8, CngKeyBlobFormat.Pkcs8PrivateBlob))
            using (var ecdsa = new ECDsaCng(key)) {
                if (ecdsa.KeySize != 256) throw new FormatException("Only P256 is supported.");
                byte[] blob = key.Export(CngKeyBlobFormat.EccPublicBlob);
                if (blob.Length != 72 || blob[0] != 0x45 || blob[1] != 0x43 ||
                    blob[2] != 0x53 || blob[3] != 0x31 || blob[4] != 32)
                    throw new FormatException("Only CNG ECDSA P256 is supported.");
                return blob;
            }
        }
        public static object Json(byte[] bytes) {
            return Json(bytes, 65536);
        }
        public static object Json(byte[] bytes, int maxBytes) {
            if (maxBytes < 1 || maxBytes > 16777216 || bytes.Length > maxBytes)
                throw new FormatException("JSON exceeds byte bound.");
            return new StrictJson(Utf8.GetString(bytes)).Read();
        }
        public static object JsonFile(string path, int maxBytes) {
            return JsonFile(path, maxBytes, false);
        }
        public static object JsonFile(string path, int maxBytes, bool allowUtf8Bom) {
            if (maxBytes < 1 || maxBytes > 16777216) throw new FormatException("Invalid JSON bound.");
            using (var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var output = new MemoryStream()) {
                if (input.Length < 1 || input.Length > maxBytes) throw new FormatException("JSON exceeds byte bound.");
                Transport.CopyBounded(input, output, maxBytes, input.Length, null, CancellationToken.None);
                byte[] bytes = output.ToArray();
                // Existing release.json uses PowerShell 5.1 Set-Content UTF8
                // (BOM). Its *original bytes* were already hashed. Network
                // DSSE/keys/channel documents never use this compatibility path.
                if (allowUtf8Bom && bytes.Length >= 3 &&
                    bytes[0] == 239 && bytes[1] == 187 && bytes[2] == 191) {
                    byte[] withoutBom = new byte[bytes.Length - 3];
                    Buffer.BlockCopy(bytes, 3, withoutBom, 0, withoutBom.Length);
                    bytes = withoutBom;
                }
                return Json(bytes, maxBytes);
            }
        }
    }

    // Security documents need more than ConvertFrom-Json: duplicate and
    // case-conflicting names, invalid UTF8, unpaired surrogates, trailing input,
    // exponent/float coercion and excessive depth are all rejected.
    internal sealed class StrictJson {
        private readonly string text;
        private int position;
        public StrictJson(string value) { text = value; }
        private void White() {
            while (position < text.Length && (text[position] == ' ' || text[position] == '\r' ||
                   text[position] == '\n' || text[position] == '\t')) position++;
        }
        private char Take() {
            if (position >= text.Length) throw new FormatException("Unexpected JSON end.");
            return text[position++];
        }
        private void Expect(char expected) {
            White(); if (Take() != expected) throw new FormatException("Invalid JSON punctuation.");
        }
        public object Read() {
            object result = Value(0); White();
            if (position != text.Length) throw new FormatException("Trailing JSON input.");
            return result;
        }
        private bool MatchWord(string word) {
            return position + word.Length <= text.Length &&
                string.CompareOrdinal(text, position, word, 0, word.Length) == 0;
        }
        private object Value(int depth) {
            if (depth > 24) throw new FormatException("JSON nesting limit.");
            White();
            if (position >= text.Length) throw new FormatException("Missing JSON value.");
            char c = text[position];
            if (c == '"') return String();
            if (c == '{') {
                position++;
                var result = new Dictionary<string, object>(StringComparer.Ordinal);
                var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                White(); if (position < text.Length && text[position] == '}') { position++; return result; }
                while (true) {
                    White(); string name = String();
                    if (!names.Add(name)) throw new FormatException("Ambiguous JSON field.");
                    Expect(':'); result.Add(name, Value(depth + 1)); White();
                    char next = Take(); if (next == '}') return result;
                    if (next != ',') throw new FormatException("Invalid JSON object.");
                }
            }
            if (c == '[') {
                position++; var result = new List<object>();
                White(); if (position < text.Length && text[position] == ']') { position++; return result.ToArray(); }
                while (true) {
                    result.Add(Value(depth + 1)); White();
                    char next = Take(); if (next == ']') return result.ToArray();
                    if (next != ',') throw new FormatException("Invalid JSON array.");
                }
            }
            if (c == 't' && MatchWord("true")) { position += 4; return true; }
            if (c == 'f' && MatchWord("false")) { position += 5; return false; }
            if (c == 'n' && MatchWord("null")) { position += 4; return null; }
            int start = position;
            if (c == '-') position++;
            if (position >= text.Length) throw new FormatException("Invalid JSON number.");
            if (text[position] == '0') position++;
            else {
                if (text[position] < '1' || text[position] > '9') throw new FormatException("Invalid JSON number.");
                while (position < text.Length && text[position] >= '0' && text[position] <= '9') position++;
            }
            long number;
            if (!long.TryParse(text.Substring(start, position - start), NumberStyles.AllowLeadingSign,
                    CultureInfo.InvariantCulture, out number)) throw new FormatException("JSON integer overflow.");
            return number;
        }
        private string String() {
            if (Take() != '"') throw new FormatException("Expected JSON string.");
            StringBuilder result = null;
            int segmentStart = position;
            while (true) {
                int scan = position;
                while (scan < text.Length) {
                    char c = text[scan];
                    if (c == '"' || c == '\\' || c < 32) break;
                    scan++;
                }
                if (scan >= text.Length) throw new FormatException("Unexpected JSON end.");
                position = scan;
                char next = text[position];
                if (next == '"') {
                    string value;
                    if (result == null) value = text.Substring(segmentStart, position - segmentStart);
                    else {
                        if (position > segmentStart) result.Append(text, segmentStart, position - segmentStart);
                        value = result.ToString();
                    }
                    position++;
                    // Throw on invalid UTF16, including escaped unpaired surrogates.
                    Security.Utf8.GetByteCount(value);
                    return value;
                }
                if (next < 32) throw new FormatException("JSON control character.");
                if (result == null) result = new StringBuilder();
                if (position > segmentStart) result.Append(text, segmentStart, position - segmentStart);
                position++;
                if (position >= text.Length) throw new FormatException("Unexpected JSON end.");
                next = text[position++];
                switch (next) {
                    case '"': case '\\': case '/': result.Append(next); break;
                    case 'b': result.Append('\b'); break; case 'f': result.Append('\f'); break;
                    case 'n': result.Append('\n'); break; case 'r': result.Append('\r'); break;
                    case 't': result.Append('\t'); break;
                    case 'u':
                        if (position + 4 > text.Length) throw new FormatException("Truncated JSON escape.");
                        result.Append((char)ushort.Parse(text.Substring(position, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture));
                        position += 4; break;
                    default: throw new FormatException("Invalid JSON escape.");
                }
                segmentStart = position;
            }
        }
    }
}
