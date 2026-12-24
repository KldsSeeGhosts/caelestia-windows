"""Offline regressions for frame_analyzer. No capture, no windows, no OS queries.

Fixtures reproduce the one supported capture format: PresentMon v2.6.1
default metrics with --write_display_metadata --qpc_time_ms (pinned
31-column header, CsvOutput.cpp WriteCsvHeader<pmon::util::metrics::FrameMetrics>).
Rows mimic the writer: MsUntilDisplayed is the literal NA exactly when
the computed value is 0.0 (not displayed, or a displayed delta computed as
exactly zero, so NA there is ambiguous and never a confirmed drop),
MsBetweenDisplayChange is NA for the first displayed instance of a swap
chain, MsBetweenPresents is numeric 0 on the first present, and the
input-latency columns are NA unless the frame was displayed. Blank timing
fields are not NA and must reject. Application names, PIDs and swap-chain
addresses are invented and must never appear in analyzer output.
"""
import csv
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "frame_analyzer", Path(__file__).with_name("frame_analyzer.py"))
fa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fa)

SECRET_TITLE = "SECRET-TITLE-9f3.exe"
SECRET_PID = 987654
SECRET_SWAP = "0xDEADBEEF42"
SECRET_NOTE = "operator-home-jdoe-secret"
# Literal pinned header. The analyzer must require exactly this set.
HEADER = [
    "Application", "ProcessID", "SwapChainAddress", "PresentRuntime",
    "SyncInterval", "PresentFlags", "VidPnSourceId", "LayerIndex",
    "AllowsTearing", "PresentMode", "TimeInSeconds",
    "MsBetweenSimulationStart", "MsBetweenPresents",
    "MsBetweenDisplayChange", "MsInPresentAPI", "MsRenderPresentLatency",
    "MsUntilDisplayed", "CPUStartQPCTimeInMs", "MsBetweenAppStart",
    "MsCPUBusy", "MsCPUWait", "MsGPULatency", "MsGPUTime", "MsGPUBusy",
    "MsGPUWait", "MsAnimationError", "AnimationTime", "MsFlipDelay",
    "MsAllInputToPhotonLatency", "MsClickToPhotonLatency", "PresentId",
]
# Independent literal of the exact upstream v2.6.1 default-metrics header
# (CsvOutput.cpp default writer, line 621 CPUStartQPCTimeInMs). Written as
# one literal line, not derived from the analyzer constant.
REAL_HEADER_LINE = (
    "Application,ProcessID,SwapChainAddress,PresentRuntime,SyncInterval,"
    "PresentFlags,VidPnSourceId,LayerIndex,AllowsTearing,PresentMode,"
    "TimeInSeconds,MsBetweenSimulationStart,MsBetweenPresents,"
    "MsBetweenDisplayChange,MsInPresentAPI,MsRenderPresentLatency,"
    "MsUntilDisplayed,CPUStartQPCTimeInMs,MsBetweenAppStart,MsCPUBusy,"
    "MsCPUWait,MsGPULatency,MsGPUTime,MsGPUBusy,MsGPUWait,"
    "MsAnimationError,AnimationTime,MsFlipDelay,"
    "MsAllInputToPhotonLatency,MsClickToPhotonLatency,PresentId"
)
REAL_HEADER = REAL_HEADER_LINE.split(",")
# The legacy spelling alone (CPUStartQPCTime, the --v2_metrics header) must
# fail against the default-metrics capture even with every other column right.
WRONG_SPELLING_HEADER = [
    "CPUStartQPCTime" if h == "CPUStartQPCTimeInMs" else h for h in REAL_HEADER
]
# The previously invented combined header (default + v2 columns merged).
# No PresentMon invocation emits it; the analyzer must reject it.
LEGACY_HEADER = [
    "Application", "ProcessID", "SwapChainAddress", "SyncInterval",
    "AllowsTearing", "PresentMode", "CPUStartQPCTime",
    "MsBetweenPresents", "MsBetweenDisplayChange", "MsUntilDisplayed",
    "DisplayedTime", "VidPnSourceId",
]


def make_row(vid=0, displayed=True, interval=16.667, until=8.0, between=None,
             start=1000.0, pid=SECRET_PID, swap=SECRET_SWAP,
             mode="Composed: Flip", runtime="DXGI", sync=1, tearing=0,
             click="NA", allinput="NA", first=False):
    row = {
        "Application": SECRET_TITLE, "ProcessID": pid,
        "SwapChainAddress": swap, "PresentRuntime": runtime,
        "SyncInterval": sync, "PresentFlags": 0,
        "VidPnSourceId": vid, "LayerIndex": 0,
        "AllowsTearing": tearing, "PresentMode": mode,
        "TimeInSeconds": f"{start:.4f}",
        "MsBetweenSimulationStart": "NA" if first else f"{interval:.4f}",
        "MsBetweenPresents": "0.000000000000000" if between is None
        else f"{between:.6f}",
        "MsBetweenDisplayChange": f"{interval:.6f}"
        if displayed and not first else "NA",
        "MsInPresentAPI": "0.1200", "MsRenderPresentLatency": "1.5000",
        "MsUntilDisplayed": f"{until:.4f}" if displayed else "NA",
        "CPUStartQPCTimeInMs": f"{start:.4f}",
        "MsBetweenAppStart": "0.0000", "MsCPUBusy": "0.0000",
        "MsCPUWait": "0.0000", "MsGPULatency": "0.0000",
        "MsGPUTime": "0.0000", "MsGPUBusy": "0.0000", "MsGPUWait": "0.0000",
        "MsAnimationError": "NA", "AnimationTime": "NA", "MsFlipDelay": "NA",
        "MsAllInputToPhotonLatency": allinput,
        "MsClickToPhotonLatency": click,
        "PresentId": 4242,
    }
    return row


def series_rows(vid, intervals, until=8.0, start=1000.0, **kw):
    """First displayed row carries the sentinels the writer emits per chain:
    MsBetweenPresents 0 and MsBetweenDisplayChange NA (no previous frame)."""
    rows, clock = [], start
    for i, interval in enumerate(intervals):
        rows.append(make_row(
            vid=vid, interval=interval, until=until,
            between=0.0 if i == 0 else interval, start=clock,
            first=(i == 0), **kw))
        clock += interval
    return rows


def to_csv(rows, header=None, **overrides):
    fields = list(header or HEADER)
    out = io.StringIO()
    writer = csv.DictWriter(out, fieldnames=fields, extrasaction="ignore")
    writer.writeheader()
    for row in rows:
        merged = dict(row)
        merged.update(overrides)
        writer.writerow({k: merged.get(k, "") for k in fields})
    return out.getvalue().encode()


def manifest_bytes(display=None, **extra):
    doc = {
        "schema": fa.MANIFEST_SCHEMA,
        "tool": {"name": "PresentMon", "version": "2.6.1"},
        "displays": [display if display is not None else {
            "label": "D1", "vidPnSourceId": 0, "refreshHz": 60,
            "widthPx": 1920, "heightPx": 1080, "scalePercent": 150}],
        "operatorNote": SECRET_NOTE,
    }
    doc.update(extra)
    return json.dumps(doc).encode()


def one_display_manifest(hz=60, vid=0, label="D1"):
    return manifest_bytes({"label": label, "vidPnSourceId": vid,
                           "refreshHz": hz, "widthPx": 1920, "heightPx": 1080,
                           "scalePercent": 100})


class Percentile(unittest.TestCase):
    def test_pinned_header_matches_analyzer(self):
        self.assertEqual(HEADER, list(fa.PINNED_HEADER))
        self.assertEqual(HEADER, REAL_HEADER)
        self.assertEqual(31, len(HEADER))
        self.assertIn("CPUStartQPCTimeInMs", HEADER)
        self.assertNotIn("CPUStartQPCTime", HEADER)
        self.assertEqual("CPUStartQPCTimeInMs", fa.PINNED_HEADER[17])

    def test_known_answers_without_intervals(self):
        stats = fa.series_stats([float(i) for i in range(1, 101)])
        self.assertEqual(50.5, stats["p50Ms"])
        self.assertEqual(95.05, stats["p95Ms"])
        self.assertIsNone(stats["p99Ms"])
        for key in stats:
            self.assertNotIn("Ci95", key)
        stats = fa.series_stats([float(i) for i in range(1, 1001)])
        self.assertEqual(990.01, stats["p99Ms"])

    def test_empty_and_single(self):
        self.assertIsNone(fa.percentile([], 0.5))
        self.assertEqual(7.0, fa.percentile([7.0], 0.95))


class Analyze(unittest.TestCase):
    def test_pinned_60hz_ok_and_private(self):
        rows = series_rows(0, [16.667] * 300)
        report = fa.analyze(to_csv(rows), one_display_manifest(hz=60, vid=0))
        self.assertEqual("ok", report["status"], report["reasons"])
        self.assertEqual([], report["reasons"])
        (d1,) = report["displays"]
        self.assertEqual(16.667, d1["budgetMs"])
        self.assertEqual(299, d1["displayed"]["intervals"])
        self.assertEqual(16.667, d1["displayed"]["displayIntervalMs"]["p50Ms"])
        self.assertEqual(8.0, d1["displayed"]["presentToDisplayedMs"]["p95Ms"])
        self.assertEqual(1.0, d1["displayed"]["cadence"]["onCadenceRate"])
        self.assertEqual(0, d1["displayed"]["cadence"]["jank"])
        self.assertEqual(1.0, d1["displayed"]["budgetRatioMedian"])
        self.assertEqual(0, d1["vidPnSourceId"])
        self.assertEqual(0, d1["observedVidPnSourceId"])
        # First-of-chain sentinels: zero present interval, NA display change.
        self.assertEqual(1, d1["exclusions"]["zeroPresentIntervalRows"])
        self.assertEqual(1, d1["exclusions"]["naDisplayChangeRows"])
        blob = json.dumps(report)
        for secret in (SECRET_TITLE, str(SECRET_PID), "DEADBEEF42",
                       "deadbeef42", SECRET_NOTE):
            self.assertNotIn(secret, blob)
        joined_notes = " ".join(report["notes"])
        self.assertIn("not end-to-end input delay", joined_notes)
        self.assertIn("geometry acknowledgement", joined_notes)
        self.assertIn("no confidence interval", joined_notes)
        self.assertIn("not independent evidence", joined_notes)
        self.assertIn("ambiguous", joined_notes)
        self.assertEqual("CPUStartQPCTimeInMs", report["method"]["startColumn"])
        self.assertNotIn("Ci95", blob)

    def test_pinned_144hz_ok_separate_capture(self):
        rows = series_rows(1, [6.944] * 300, start=5000.0)
        report = fa.analyze(to_csv(rows),
                            one_display_manifest(hz=144, vid=1, label="D2"))
        self.assertEqual("ok", report["status"], report["reasons"])
        (d2,) = report["displays"]
        self.assertEqual(6.944, d2["budgetMs"])
        self.assertEqual(6.944, d2["displayed"]["displayIntervalMs"]["p50Ms"])
        self.assertEqual(1, d2["observedVidPnSourceId"])

    def test_jank_counts_against_budget(self):
        budget = 1000.0 / 60
        intervals = ([budget] * 250 + [budget * 1.6] * 30
                     + [budget * 3.0] * 20)
        report = fa.analyze(to_csv(series_rows(0, intervals)),
                            one_display_manifest())
        self.assertEqual("ok", report["status"], report["reasons"])
        cadence = report["displays"][0]["displayed"]["cadence"]
        # First interval is the per-swap-chain NA sentinel, excluded.
        self.assertEqual(249, cadence["onCadence"])
        self.assertEqual(50, cadence["jank"])
        self.assertEqual(20, cadence["severeJank"])
        self.assertEqual(3.0, cadence["maxIntervalBudgets"])

    def test_na_until_rows_are_ambiguous_and_vid_ignored(self):
        rows = series_rows(1, [6.944] * 250)
        # MsUntilDisplayed NA rows may carry VidPnSourceId 0; only rows
        # with a positive numeric delta are cross-checked, so these must
        # not fail or misgroup the capture. They are ambiguous NA
        # (not displayed, or exactly zero), never confirmed drops.
        rows += [make_row(vid=0, displayed=False, between=6.944,
                          start=9000.0 + i) for i in range(20)]
        report = fa.analyze(to_csv(rows, header=REAL_HEADER),
                            one_display_manifest(hz=144, vid=1))
        self.assertEqual("ok", report["status"], report["reasons"])
        present = report["displays"][0]["presents"]
        self.assertEqual(270, present["rows"])
        self.assertEqual(20, present["untilDisplayedNA"])
        self.assertEqual(round(20 / 270, 4), present["untilDisplayedNARate"])
        self.assertEqual(250, report["displays"][0]["displayed"]["frames"])
        blob = json.dumps(report)
        self.assertNotIn("notDisplayed", blob)
        self.assertNotIn('"dropped"', blob)

    def test_literal_real_header_205_rows_ok(self):
        # Independent literal real header with exactly 205 good rows:
        # 205 displayed frames and 204 intervals clear the minima.
        rows = series_rows(0, [16.667] * 205)
        report = fa.analyze(to_csv(rows, header=REAL_HEADER),
                            one_display_manifest(hz=60, vid=0))
        self.assertEqual("ok", report["status"], report["reasons"])
        entry = report["displays"][0]
        self.assertEqual(205, entry["displayed"]["frames"])
        self.assertEqual(204, entry["displayed"]["intervals"])
        self.assertEqual(0, entry["presents"]["untilDisplayedNA"])

    def test_legacy_spelling_alone_rejected(self):
        rows = series_rows(0, [16.667] * 205)
        wrong = []
        for row in rows:
            changed = dict(row)
            changed["CPUStartQPCTime"] = changed.pop("CPUStartQPCTimeInMs")
            wrong.append(changed)
        report = fa.analyze(to_csv(wrong, header=WRONG_SPELLING_HEADER),
                            one_display_manifest())
        self.assertEqual("invalid", report["status"])
        self.assertIn("missing-columns", report["reasons"])
        self.assertEqual([], report["displays"])
        self.assertEqual("CPUStartQPCTimeInMs",
                         report["method"]["startColumn"])

    def test_na_until_with_change_and_inputs_excluded_not_malformed(self):
        rows = series_rows(0, [16.667] * 250)
        # Exactly-zero displayed case shape: NA until, numeric change and
        # numeric input latency. Excluded from displayed stats, counted
        # in exclusions, and does not reject the capture.
        extra = make_row(displayed=False, between=16.667, start=9000.0,
                         click="12.5000")
        extra["MsBetweenDisplayChange"] = "16.667000"
        rows.append(extra)
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("ok", report["status"], report["reasons"])
        entry = report["displays"][0]
        self.assertEqual(1, entry["presents"]["untilDisplayedNA"])
        self.assertEqual(250, entry["displayed"]["frames"])
        self.assertEqual(249, entry["displayed"]["intervals"])
        self.assertEqual(
            1, entry["exclusions"]["naUntilDisplayedWithDisplayChangeRows"])

    def test_blank_timings_rejected_literal_na_accepted(self):
        good = series_rows(0, [16.667] * 250)
        cases = [
            to_csv(good, MsUntilDisplayed=""),
            to_csv(good, MsBetweenDisplayChange=""),
            to_csv(good, MsClickToPhotonLatency=""),
            to_csv(good, MsAllInputToPhotonLatency=""),
            to_csv(good, MsBetweenPresents=""),
            to_csv(good, CPUStartQPCTimeInMs=""),
        ]
        for data in cases:
            with self.subTest(case=data.splitlines()[1][:40]):
                report = fa.analyze(data, one_display_manifest())
                self.assertEqual("invalid", report["status"])
                self.assertIn("malformed-csv", report["reasons"])
                self.assertEqual([], report["displays"])
        # The literal NA token itself is accepted (ambiguous, counted).
        rows = series_rows(0, [16.667] * 250)
        rows.append(make_row(displayed=False, between=16.667, start=9000.0))
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("ok", report["status"], report["reasons"])
        self.assertEqual(1, report["displays"][0]["presents"]["untilDisplayedNA"])

    def test_insufficient_withholds_quantiles(self):
        rows = series_rows(0, [16.667] * 100)
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("insufficient", report["status"])
        self.assertIn("insufficient-displayed-frames", report["reasons"])
        shown = report["displays"][0]["displayed"]["presentToDisplayedMs"]
        self.assertEqual({"n": 100}, shown)
        self.assertIsNone(report["displays"][0]["displayed"]["cadence"])
        self.assertIsNone(report["displays"][0]["displayed"]["budgetRatioMedian"])
        self.assertNotIn("Ci95", json.dumps(report))

    def test_slow_capture_described_not_rejected(self):
        budget = 1000.0 / 60
        rows = series_rows(0, [budget * 3.0] * 300)
        report = fa.analyze(to_csv(rows), one_display_manifest(hz=60))
        self.assertEqual("ok", report["status"], report["reasons"])
        entry = report["displays"][0]
        self.assertEqual(3.0, entry["displayed"]["budgetRatioMedian"])
        self.assertEqual(299, entry["displayed"]["cadence"]["severeJank"])

    def test_display_switch_rejected(self):
        rows = series_rows(0, [16.667] * 250)
        for row in rows[125:]:
            row["VidPnSourceId"] = 1
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("invalid", report["status"])
        self.assertIn("swapchain-crosses-displays", report["reasons"])

    def test_vidpn_mismatch_rejected(self):
        rows = series_rows(0, [16.667] * 250)
        report = fa.analyze(to_csv(rows), one_display_manifest(vid=1))
        self.assertEqual("invalid", report["status"])
        self.assertIn("vidpn-mismatch", report["reasons"])
        self.assertEqual([], report["displays"])

    def test_null_vidpn_records_observed(self):
        rows = series_rows(7, [16.667] * 250)
        report = fa.analyze(to_csv(rows), one_display_manifest(vid=None))
        self.assertEqual("ok", report["status"], report["reasons"])
        entry = report["displays"][0]
        self.assertIsNone(entry["vidPnSourceId"])
        self.assertEqual(7, entry["observedVidPnSourceId"])

    def test_multiple_swapchains_rejected(self):
        rows = series_rows(0, [16.667] * 250)
        for row in rows[125:]:
            row["SwapChainAddress"] = "0x0000CAFEBABE99"
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("invalid", report["status"])
        self.assertIn("multiple-swapchains", report["reasons"])

    def test_legacy_and_variant_headers_rejected(self):
        rows = series_rows(0, [16.667] * 250)
        legacy_rows = []
        for row in rows:
            legacy = {k: row.get(k, "") for k in LEGACY_HEADER}
            legacy["Application"] = SECRET_TITLE
            legacy["ProcessID"] = SECRET_PID
            legacy["SwapChainAddress"] = SECRET_SWAP
            legacy["CPUStartQPCTime"] = row["CPUStartQPCTimeInMs"]
            legacy["DisplayedTime"] = ("16.000"
                                       if row["MsUntilDisplayed"] != "NA"
                                       else "NA")
            legacy_rows.append(legacy)
        cases = [
            to_csv(legacy_rows, header=LEGACY_HEADER),
            to_csv(rows, header=[h for h in HEADER if h != "PresentId"]),
            to_csv(rows, header=HEADER + ["FrameId"]),
            to_csv(rows, header=HEADER + ["PresentId"]),
        ]
        for data in cases:
            with self.subTest(header=data.splitlines()[0][:60]):
                report = fa.analyze(data, one_display_manifest())
                self.assertEqual("invalid", report["status"])
                self.assertIn("missing-columns", report["reasons"])
                self.assertEqual([], report["displays"])

    def test_malformed_inputs_rejected(self):
        good = series_rows(0, [16.667] * 250)
        cases = []

        def add(data, reason):
            cases.append((data, reason))

        add(to_csv(good, MsBetweenPresents="oops"), "malformed-csv")
        add(to_csv(good, MsBetweenPresents="-1.5"), "malformed-csv")
        add(to_csv(good, MsBetweenPresents="NaN"), "malformed-csv")
        add(to_csv(good, MsUntilDisplayed="0.0000"), "malformed-csv")
        add(to_csv(good, AllowsTearing="2"), "malformed-csv")
        add(to_csv(good, PresentMode="Other"), "unknown-present-mode")
        add(to_csv(good, PresentRuntime="Other"), "unsupported-runtime")
        add(b"\xff\xfe\x00bad", "malformed-csv")
        # A numeric delta of exactly zero is rejected where numeric: the
        # writer prints NA for a computed 0.0 instead.
        add(to_csv(good, MsBetweenDisplayChange="0.000000"), "malformed-csv")
        # Short row: fewer fields than the header.
        lines = to_csv(good).decode().splitlines()
        add(("\n".join([lines[0], lines[1][:40]])).encode(), "malformed-csv")
        for data, reason in cases:
            with self.subTest(reason=reason):
                report = fa.analyze(data, one_display_manifest())
                self.assertEqual("invalid", report["status"])
                self.assertIn(reason, report["reasons"])
                self.assertEqual([], report["displays"])

    def test_invalid_manifests_rejected(self):
        rows = to_csv(series_rows(0, [16.667] * 250))
        two = [dict(label="D1", vidPnSourceId=0, refreshHz=60, widthPx=1920,
                    heightPx=1080, scalePercent=100),
               dict(label="D2", vidPnSourceId=1, refreshHz=144, widthPx=1920,
                    heightPx=1080, scalePercent=100)]
        bad_manifests = [
            manifest_bytes(schema="other-v9"),
            manifest_bytes([]),
            json.dumps({"schema": fa.MANIFEST_SCHEMA, "displays": two}).encode(),
            manifest_bytes({"label": "bad/name", "vidPnSourceId": 0,
                            "refreshHz": 60, "widthPx": 1920, "heightPx": 1080,
                            "scalePercent": 100}),
            manifest_bytes({"label": "D1", "vidPnSourceId": 0, "refreshHz": 0,
                            "widthPx": 1920, "heightPx": 1080,
                            "scalePercent": 100}),
            manifest_bytes({"label": "D1", "vidPnSourceId": -1, "refreshHz": 60,
                            "widthPx": 1920, "heightPx": 1080,
                            "scalePercent": 100}),
            manifest_bytes({"label": "D1", "vidPnSourceId": True, "refreshHz": 60,
                            "widthPx": 1920, "heightPx": 1080,
                            "scalePercent": 100}),
            manifest_bytes({"label": "D1", "vidPnSourceId": "0", "refreshHz": 60,
                            "widthPx": 1920, "heightPx": 1080,
                            "scalePercent": 100}),
            b"{broken json",
        ]
        for manifest in bad_manifests:
            with self.subTest(manifest=manifest[:40]):
                report = fa.analyze(rows, manifest)
                self.assertEqual("invalid", report["status"])
                self.assertTrue(report["reasons"])

    def test_etw_input_blocks_separate_and_optional(self):
        rows = series_rows(0, [16.667] * 250, click="12.5000",
                           allinput="20.0000")
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertEqual("ok", report["status"], report["reasons"])
        block = report["displays"][0]["displayed"]["etwClickToPhotonMs"]
        self.assertEqual(12.5, block["p50Ms"])
        block = report["displays"][0]["displayed"]["etwAllInputToPhotonMs"]
        self.assertEqual(20.0, block["p50Ms"])
        rows = series_rows(0, [16.667] * 250)
        report = fa.analyze(to_csv(rows), one_display_manifest())
        self.assertIsNone(report["displays"][0]["displayed"]["etwClickToPhotonMs"])
        # Both input columns NA on all 250 displayed rows.
        self.assertEqual(500, report["displays"][0]["exclusions"]["inputNullValues"])


class Cli(unittest.TestCase):
    def _run(self, *args):
        analyzer = Path(__file__).with_name("frame_analyzer.py")
        return subprocess.run([sys.executable, "-B", str(analyzer), *args],
                              capture_output=True, text=True, timeout=60)

    def test_exit_codes_and_output_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            frames = root / "frames60.csv"
            manifest = root / "manifest60.json"
            out = root / "report.json"
            frames.write_bytes(to_csv(series_rows(0, [16.667] * 300)))
            manifest.write_bytes(one_display_manifest(hz=60, vid=0))
            done = self._run("analyze", str(frames), "--manifest", str(manifest),
                             "--output", str(out))
            self.assertEqual(0, done.returncode, done.stderr)
            self.assertEqual("ok", json.loads(done.stdout)["status"])
            self.assertEqual(json.loads(done.stdout), json.loads(out.read_text()))
            # The 144 Hz display is a separate capture and manifest.
            frames144 = root / "frames144.csv"
            manifest144 = root / "manifest144.json"
            frames144.write_bytes(to_csv(series_rows(1, [6.944] * 300,
                                                     start=5000.0)))
            manifest144.write_bytes(one_display_manifest(hz=144, vid=1,
                                                         label="D2"))
            done = self._run("analyze", str(frames144),
                             "--manifest", str(manifest144))
            self.assertEqual(0, done.returncode, done.stderr)
            self.assertEqual("ok", json.loads(done.stdout)["status"])
            frames.write_bytes(to_csv(series_rows(0, [16.667] * 10)))
            done = self._run("analyze", str(frames), "--manifest", str(manifest))
            self.assertEqual(2, done.returncode)
            self.assertEqual("insufficient", json.loads(done.stdout)["status"])
            done = self._run("analyze", str(root / "missing.csv"),
                             "--manifest", str(manifest))
            self.assertEqual(1, done.returncode)
            self.assertIn("input-unreadable", done.stderr)

    def test_cli_real_header_205_rows_and_overwrite_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            frames = root / "frames-real.csv"
            manifest = root / "manifest-real.json"
            frames.write_bytes(to_csv(series_rows(0, [16.667] * 205),
                                      header=REAL_HEADER))
            manifest.write_bytes(one_display_manifest(hz=60, vid=0))
            frames_before = frames.read_bytes()
            manifest_before = manifest.read_bytes()
            # The corrected CLI accepts the exact upstream default header.
            done = self._run("analyze", str(frames), "--manifest",
                             str(manifest))
            self.assertEqual(0, done.returncode, done.stderr)
            payload = json.loads(done.stdout)
            self.assertEqual("ok", payload["status"])
            self.assertEqual("CPUStartQPCTimeInMs",
                             payload["method"]["startColumn"])
            # Refuses to overwrite an existing output file.
            existing = root / "report.json"
            existing.write_text("sentinel\n", encoding="utf-8")
            done = self._run("analyze", str(frames), "--manifest",
                             str(manifest), "--output", str(existing))
            self.assertEqual(1, done.returncode)
            self.assertIn("output-refused", done.stderr)
            self.assertEqual("sentinel\n", existing.read_text(encoding="utf-8"))
            self.assertEqual("", done.stdout)
            # Refuses to overwrite either input, including via a ./ path.
            for target in (frames, root / "." / "frames-real.csv", manifest):
                done = self._run("analyze", str(frames), "--manifest",
                                 str(manifest), "--output", str(target))
                self.assertEqual(1, done.returncode, str(target))
                self.assertIn("output-refused", done.stderr)
            self.assertEqual(frames_before, frames.read_bytes())
            self.assertEqual(manifest_before, manifest.read_bytes())
            # Sanitized errors leak no filesystem path.
            self.assertNotIn(str(root), done.stderr)


if __name__ == "__main__":
    unittest.main()
