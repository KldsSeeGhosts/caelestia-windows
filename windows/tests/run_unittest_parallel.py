"""Run a unittest discovery suite in bounded parallel worker processes."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

DISCOVER = r"""
import json, sys, unittest
sys.path.insert(0, sys.argv[1])
suite = unittest.TestLoader().discover(sys.argv[1], sys.argv[2])
def flat(items):
    for item in items:
        if isinstance(item, unittest.TestSuite):
            yield from flat(item)
        else:
            yield item
print(json.dumps([test.id() for test in flat(suite)]))
"""

WORKER = r"""
import sys, unittest
sys.path.insert(0, sys.argv[1])
loader = unittest.TestLoader()
suite = unittest.TestSuite()
for name in sys.argv[2:]:
    suite.addTests(loader.loadTestsFromName(name))
result = unittest.TextTestRunner(verbosity=2).run(suite)
sys.exit(0 if result.wasSuccessful() else 1)
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--start-dir", required=True, type=Path)
    parser.add_argument("--pattern", default="test_*.py")
    parser.add_argument("--workers", type=int, default=min(4, os.cpu_count() or 2))
    args = parser.parse_args()
    start = str(args.start_dir.resolve())
    workers = max(1, args.workers)
    base_env = os.environ.copy()
    discovery = subprocess.run(
        [sys.executable, "-I", "-B", "-c", DISCOVER, start, args.pattern],
        capture_output=True, text=True, encoding="utf-8", errors="replace", env=base_env)
    if discovery.returncode:
        print(discovery.stdout + discovery.stderr, end="")
        print("Parallel unittest discovery failed.")
        return 1
    ids = json.loads(discovery.stdout)
    if not ids:
        print("Ran 0 tests in 0.000s")
        print("Parallel unittest discovery found no tests.")
        return 1

    workers = min(workers, len(ids))
    partitions = [ids[index::workers] for index in range(workers)]
    # Deep validation-output paths can push fixture git checkouts beyond the
    # legacy Windows path limit. Worker roots stay short but remain unique.
    run_root = Path(tempfile.mkdtemp(prefix="up")).resolve()
    clock = time.monotonic()
    running = []
    for index, partition in enumerate(partitions):
        isolated = run_root / ("w" + str(index))
        temporary = isolated / "temp"
        temporary.mkdir(parents=True)
        env = base_env.copy()
        env["CAELESTIA_TEST_OUTPUT_ROOT"] = str(isolated)
        env["TEMP"] = env["TMP"] = env["TMPDIR"] = str(temporary)
        command = [sys.executable, "-I", "-B", "-c", WORKER, start] + partition
        running.append(subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                        text=True, encoding="utf-8", errors="replace", env=env))

    completed = []
    for process in running:
        stdout, stderr = process.communicate()
        completed.append((process.returncode, stdout, stderr))
    elapsed = time.monotonic() - clock
    total = 0
    for index, (code, stdout, stderr) in enumerate(completed):
        print("--- unittest worker {0}/{1} ---".format(index + 1, workers))
        print(stdout + stderr, end="")
        counts = re.findall(r"(?m)^Ran ([0-9]+) tests?\b", stderr)
        if not counts:
            print("Worker {0} reported no unittest summary.".format(index))
            code = code or 1
            completed[index] = (code, stdout, stderr)
        else:
            total += int(counts[-1])
    print("Ran {0} tests in {1:.3f}s".format(total, elapsed))
    failed = total != len(ids) or any(code for code, _, _ in completed)
    if failed:
        print("FAILED parallel unittest aggregation (expected {0} tests)".format(len(ids)))
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
