"""Offline mixed-refresh frame-timing analysis of PresentMon CSV captures.

Input is one PresentMon v2.6.1 console CSV per display (default metrics,
``--write_display_metadata --qpc_time_ms``, display/input/GPU tracking left
at their defaults) plus a private operator manifest naming that one display
and its fixed refresh rate. See windows/docs/perf/MIXED-REFRESH.md for the
pinned 31-column header and the upstream sources it was checked against.
PresentMon itself traces ETW (D3D11/DXGI/DWM/Win32k); this program never
captures, queries the OS or opens windows. It only reads the two files
named on the command line.

It reports, per capture, application present cadence separately from
displayed-frame cadence against the refresh budget. Present-to-displayed
time is not input delay and not geometry acknowledgement. Quantiles are
descriptive statistics of this single capture only: frames inside one
capture are correlated, duplicate or repeated rows are not independent
evidence, so no confidence interval is reported. An ``NA`` in
``MsUntilDisplayed`` is ambiguous (not displayed, or a displayed delta
computed as exactly zero) and is counted separately, never as a confirmed
drop. Output contains no process names, PIDs, swap-chain addresses, window
titles or manifest text: display labels, counts, hashes and timings only.
"""
import argparse
import csv
import hashlib
import json
import math
import re
import sys
from pathlib import Path

REPORT_SCHEMA = "caelestia-frame-report-v1"
MANIFEST_SCHEMA = "caelestia-frame-capture-v1"
PRESENT_MODES = {
    "Hardware: Legacy Flip",
    "Hardware: Legacy Copy to front buffer",
    "Hardware: Independent Flip",
    "Composed: Flip",
    "Hardware Composed: Independent Flip",
    "Composed: Copy with GPU GDI",
    "Composed: Copy with CPU GDI",
}
# Exact header of the pinned capture: PresentMon v2.6.1, default metrics
# (neither --v1_metrics nor --v2_metrics), --write_display_metadata,
# --qpc_time_ms, tracking defaults on, no optional track/output flags.
# Verified against CsvOutput.cpp WriteCsvHeader<pmon::util::metrics::FrameMetrics>.
PINNED_HEADER = (
    "Application", "ProcessID", "SwapChainAddress", "PresentRuntime",
    "SyncInterval", "PresentFlags", "VidPnSourceId", "LayerIndex",
    "AllowsTearing", "PresentMode", "TimeInSeconds",
    "MsBetweenSimulationStart", "MsBetweenPresents",
    "MsBetweenDisplayChange", "MsInPresentAPI", "MsRenderPresentLatency",
    "MsUntilDisplayed", "CPUStartQPCTimeInMs", "MsBetweenAppStart",
    "MsCPUBusy", "MsCPUWait", "MsGPULatency", "MsGPUTime", "MsGPUBusy",
    "MsGPUWait", "MsAnimationError", "AnimationTime", "MsFlipDelay",
    "MsAllInputToPhotonLatency", "MsClickToPhotonLatency", "PresentId",
)
PINNED_SET = frozenset(PINNED_HEADER)
INPUT_COLUMNS = ("MsAllInputToPhotonLatency", "MsClickToPhotonLatency")
MAX_ROWS = 5_000_000
ON_CADENCE_RATIO = 1.25
JANK_RATIO = 1.5
SEVERE_RATIO = 2.5
DEFAULT_MIN_DISPLAYED = 200
LABEL_RE = re.compile(r"^[A-Za-z0-9_-]{1,16}$")
TOOL_VERSION_RE = re.compile(r"^[A-Za-z0-9._-]{1,32}$")
SWAP_RE = re.compile(r"^0[xX][0-9A-Fa-f]{1,16}$")
NOTES = (
    "descriptive sample quantiles of this single capture only; frames within a capture are correlated, so no confidence interval is reported",
    "rows are counted as emitted; duplicate or repeated rows are not independent evidence",
    "MsUntilDisplayed NA is ambiguous (not displayed, or a displayed delta computed as exactly zero); NA rows are counted separately as untilDisplayedNA, not as confirmed drops",
    "presentToDisplayedMs is Present-to-displayed time, not end-to-end input delay",
    "geometry acknowledgement is the separate QS_TRANSITION_TRACE QPC record, not derived here",
    "one CSV is one display: the manual manifest mapping is authoritative; VidPnSourceId is cross-checked on displayed rows only",
)


class Invalid(Exception):
    """Evidence is malformed or mixed. The message is a fixed reason code."""


def _num(text, code="malformed-csv"):
    try:
        value = float(text)
    except (TypeError, ValueError):
        raise Invalid(code) from None
    if not math.isfinite(value):
        raise Invalid(code)
    return value


def _integer(text, code="malformed-csv"):
    value = _num(text, code)
    if value != int(value):
        raise Invalid(code)
    return int(value)


def _round(value, digits=3):
    return None if value is None else round(value, digits)


def percentile(sorted_values, q):
    """Linear-interpolation (type 7) quantile of pre-sorted values."""
    n = len(sorted_values)
    if n == 0:
        return None
    if n == 1:
        return sorted_values[0]
    rank = (n - 1) * q
    low = int(math.floor(rank))
    high = min(low + 1, n - 1)
    frac = rank - low
    return sorted_values[low] * (1.0 - frac) + sorted_values[high] * frac


def series_stats(values):
    """Descriptive p50/p95 (p99 at 1000+ observations, per BENCHMARKS.md minima).

    No confidence interval: observations from one capture are correlated, so
    an independent-frame interval would overstate the evidence.
    """
    vals = sorted(values)
    stats = {
        "n": len(vals),
        "p50Ms": _round(percentile(vals, 0.50)),
        "p95Ms": _round(percentile(vals, 0.95)),
        "minMs": _round(vals[0]) if vals else None,
        "maxMs": _round(vals[-1]) if vals else None,
        "p99Ms": _round(percentile(vals, 0.99)) if len(vals) >= 1000 else None,
    }
    return stats


def load_manifest(raw):
    """Validate the private capture manifest. Returns (display, tool version).

    Exactly one display per manifest: one CSV is one isolated capture on one
    fixed-mode display, mapped manually by the operator. ``vidPnSourceId``
    may be null when scouting showed the id is not assigned reliably (for
    example identical on every display); the analyzer then records the
    observed displayed-row id without requiring it to match. Only
    allowlisted fields are validated; everything else is ignored and never
    echoed.
    """
    code = "invalid-manifest"
    if not isinstance(raw, dict) or raw.get("schema") != MANIFEST_SCHEMA:
        raise Invalid(code)
    entries = raw.get("displays")
    if not isinstance(entries, list) or len(entries) != 1:
        raise Invalid(code)
    entry = entries[0]
    if not isinstance(entry, dict):
        raise Invalid(code)
    label = entry.get("label")
    vid = entry.get("vidPnSourceId")
    hz = entry.get("refreshHz")
    width = entry.get("widthPx")
    height = entry.get("heightPx")
    scale = entry.get("scalePercent")
    if (not isinstance(label, str) or not LABEL_RE.match(label)
            or not (vid is None or (isinstance(vid, int)
                                    and not isinstance(vid, bool) and vid >= 0))
            or not isinstance(hz, (int, float)) or isinstance(hz, bool)
            or not math.isfinite(hz) or not 0 < hz <= 1000
            or not isinstance(width, int) or isinstance(width, bool) or width <= 0
            or not isinstance(height, int) or isinstance(height, bool) or height <= 0
            or not isinstance(scale, (int, float)) or isinstance(scale, bool)
            or not math.isfinite(scale) or not 0 < scale <= 1000):
        raise Invalid(code)
    display = {
        "label": label, "vidPnSourceId": vid, "refreshHz": hz,
        "widthPx": width, "heightPx": height, "scalePercent": scale,
    }
    version = None
    tool = raw.get("tool")
    if isinstance(tool, dict) and tool.get("name") == "PresentMon":
        candidate = tool.get("version")
        if isinstance(candidate, str) and TOOL_VERSION_RE.match(candidate):
            version = candidate
    return display, version


def _is_literal_na(text):
    return text is not None and str(text).strip() == "NA"


def _is_blank(text):
    return text is None or str(text).strip() == ""


def _parse_rows(text):
    """Parse pinned-header PresentMon rows into typed dicts.

    Raises Invalid on any defect. Displayed for statistics means
    ``MsUntilDisplayed`` is a positive number: the v2.6.1 writer prints
    ``NA`` there exactly when the computed value is 0.0, which covers both
    not-displayed presents and a displayed delta computed as exactly zero,
    so a literal ``NA`` is ambiguous and is never counted as a confirmed
    drop. A blank or missing timing field is not ``NA`` and rejects the
    file. ``MsBetweenDisplayChange`` is ``NA`` for the first displayed
    instance of a swap chain, so it never decides displayedness on its own.
    """
    try:
        reader = csv.DictReader(text.splitlines())
        fields = reader.fieldnames
        if not fields:
            raise Invalid("missing-columns")
        header = {}
        for name in fields:
            if name is None:
                continue
            key = name.strip()
            if key in header:
                raise Invalid("missing-columns")
            header[key] = name
        if set(header) != PINNED_SET:
            raise Invalid("missing-columns")
    except Invalid:
        raise
    except csv.Error:
        raise Invalid("malformed-csv") from None
    rows = []
    try:
        for index, raw in enumerate(reader):
            if index >= MAX_ROWS:
                raise Invalid("too-many-rows")
            if raw is None or all(v is None or str(v).strip() == ""
                                   for v in raw.values()):
                continue
            if None in raw or any(v is None for v in raw.values()):
                raise Invalid("malformed-csv")

            def get(column, raw=raw):
                return raw.get(header[column])

            pid = _integer(get("ProcessID"))
            swap = str(get("SwapChainAddress") or "").strip()
            if pid <= 0 or not SWAP_RE.match(swap):
                raise Invalid("malformed-csv")
            runtime = str(get("PresentRuntime") or "").strip()
            if runtime not in ("DXGI", "D3D9"):
                raise Invalid("unsupported-runtime")
            mode = str(get("PresentMode") or "").strip()
            if mode not in PRESENT_MODES:
                raise Invalid("unknown-present-mode")
            tearing_text = str(get("AllowsTearing") or "").strip()
            if tearing_text not in ("0", "1"):
                raise Invalid("malformed-csv")
            start = _num(get("CPUStartQPCTimeInMs"))
            vid = _integer(get("VidPnSourceId"))
            _integer(get("LayerIndex"))
            sync = _integer(get("SyncInterval"))
            _integer(get("PresentFlags"))
            _integer(get("PresentId"))
            between_presents = _num(get("MsBetweenPresents"))
            if (start < 0 or vid < 0 or sync < 0 or between_presents < 0):
                raise Invalid("malformed-csv")
            until_text = get("MsUntilDisplayed")
            change_text = get("MsBetweenDisplayChange")
            if _is_blank(until_text) or _is_blank(change_text):
                raise Invalid("malformed-csv")
            if _is_literal_na(until_text):
                # Ambiguous: not displayed, or displayed with an exactly
                # zero delta. Counted separately, never as a drop. A
                # numeric display change may still be present (the
                # exactly-zero case); it is recorded but excluded from
                # displayed intervals by the bucket logic below.
                displayed = False
                until_displayed = None
                if _is_literal_na(change_text):
                    display_change = None
                else:
                    display_change = _num(change_text)
                    if display_change <= 0:
                        raise Invalid("malformed-csv")
            else:
                displayed = True
                until_displayed = _num(until_text)
                if until_displayed <= 0:
                    raise Invalid("malformed-csv")
                if _is_literal_na(change_text):
                    display_change = None
                else:
                    display_change = _num(change_text)
                    if display_change <= 0:
                        raise Invalid("malformed-csv")
            inputs = {}
            for column in INPUT_COLUMNS:
                value = get(column)
                if _is_blank(value):
                    raise Invalid("malformed-csv")
                if _is_literal_na(value):
                    inputs[column] = None
                else:
                    inputs[column] = _num(value)
                    if inputs[column] < 0:
                        raise Invalid("malformed-csv")
            rows.append({
                "pid": pid, "swap": swap.lower(), "tearing": tearing_text == "1",
                "sync": sync, "vid": vid, "start": start,
                "betweenPresents": between_presents, "displayed": displayed,
                "displayChange": display_change,
                "untilDisplayed": until_displayed, "inputs": inputs,
                "order": index,
            })
    except Invalid:
        raise
    except csv.Error:
        raise Invalid("malformed-csv") from None
    return rows


def _empty_bucket():
    return {"rows": 0, "naUntilDisplayed": 0, "tearing": 0,
            "sync": [], "betweenPresents": [], "untilDisplayed": [],
            "displayChange": [], "zeroPresent": 0, "naDisplayChange": 0,
            "naUntilWithChange": 0,
            "inputs": {c: [] for c in INPUT_COLUMNS}, "inputNulls": 0}


def analyze(csv_bytes, manifest_bytes, min_displayed=DEFAULT_MIN_DISPLAYED):
    """Build the report dict. Data defects become status/reasons, not raises."""
    reasons = []
    report = {
        "schema": REPORT_SCHEMA, "status": "invalid", "reasons": reasons,
        "tool": {"presentMonVersion": None},
        "inputs": {
            "framesCsvSha256": hashlib.sha256(csv_bytes).hexdigest(),
            "manifestSha256": hashlib.sha256(manifest_bytes).hexdigest(),
        },
        "method": {
            "percentile": "linear interpolation (type 7)",
            "quantiles": "descriptive sample quantiles of this capture; no confidence interval",
            "presentMonCsv": "v2.6.1 default metrics, --write_display_metadata --qpc_time_ms, pinned 31-column header",
            "minDisplayedFrames": min_displayed,
            "startColumn": "CPUStartQPCTimeInMs",
        },
        "displays": [], "notes": list(NOTES),
    }
    try:
        manifest = json.loads(manifest_bytes.decode("utf-8-sig"))
        display, version = load_manifest(manifest)
    except Invalid as exc:
        reasons.append(str(exc))
        return report
    except (UnicodeDecodeError, json.JSONDecodeError):
        reasons.append("invalid-manifest")
        return report
    try:
        text = csv_bytes.decode("utf-8-sig")
        rows = _parse_rows(text)
    except Invalid as exc:
        reasons.append(str(exc))
        return report
    except UnicodeDecodeError:
        reasons.append("malformed-csv")
        return report
    report["tool"]["presentMonVersion"] = version
    keys = {(row["pid"], row["swap"]) for row in rows}
    if len(keys) > 1:
        reasons.append("multiple-swapchains")
        return report
    bucket = _empty_bucket()
    displayed_vids = set()
    for row in rows:
        bucket["rows"] += 1
        if not row["displayed"]:
            bucket["naUntilDisplayed"] += 1
            if row["displayChange"] is not None:
                bucket["naUntilWithChange"] += 1
        else:
            displayed_vids.add(row["vid"])
            bucket["untilDisplayed"].append(row["untilDisplayed"])
            if row["displayChange"] is None:
                bucket["naDisplayChange"] += 1
            else:
                bucket["displayChange"].append(row["displayChange"])
        if row["tearing"]:
            bucket["tearing"] += 1
        bucket["sync"].append(row["sync"])
        if row["betweenPresents"] > 0:
            bucket["betweenPresents"].append(row["betweenPresents"])
        else:
            bucket["zeroPresent"] += 1
        if row["displayed"]:
            for column in INPUT_COLUMNS:
                value = row["inputs"].get(column)
                if value is None:
                    bucket["inputNulls"] += 1
                else:
                    bucket["inputs"][column].append(value)
    if len(displayed_vids) > 1:
        reasons.append("swapchain-crosses-displays")
        return report
    observed_vid = next(iter(displayed_vids)) if displayed_vids else None
    if (display["vidPnSourceId"] is not None and observed_vid is not None
            and observed_vid != display["vidPnSourceId"]):
        reasons.append("vidpn-mismatch")
        return report
    budget = 1000.0 / float(display["refreshHz"])
    shown = len(bucket["untilDisplayed"])
    intervals = bucket["displayChange"]
    entry = {
        "label": display["label"], "refreshHz": display["refreshHz"],
        "widthPx": display["widthPx"], "heightPx": display["heightPx"],
        "scalePercent": display["scalePercent"],
        "vidPnSourceId": display["vidPnSourceId"],
        "observedVidPnSourceId": observed_vid,
        "budgetMs": _round(budget),
        "presents": {
            "rows": bucket["rows"], "swapChains": len(keys),
            "untilDisplayedNA": bucket["naUntilDisplayed"],
            "untilDisplayedNARate": _round(bucket["naUntilDisplayed"] / bucket["rows"], 4)
            if bucket["rows"] else None,
            "tearingAllowed": bucket["tearing"],
            "syncIntervalMedian": _round(percentile(sorted(bucket["sync"]), 0.5), 1)
            if bucket["sync"] else None,
            "betweenPresentsMs": series_stats(bucket["betweenPresents"]),
        },
        "displayed": {
            "frames": shown, "intervals": len(intervals),
            "presentToDisplayedMs": series_stats(bucket["untilDisplayed"]),
            "displayIntervalMs": series_stats(intervals),
            "budgetRatioMedian": None, "cadence": None,
            "etwClickToPhotonMs": None, "etwAllInputToPhotonMs": None,
        },
        "exclusions": {
            "zeroPresentIntervalRows": bucket["zeroPresent"],
            "naDisplayChangeRows": bucket["naDisplayChange"],
            "naUntilDisplayedWithDisplayChangeRows": bucket["naUntilWithChange"],
            "inputNullValues": bucket["inputNulls"],
        },
    }
    if intervals:
        on = sum(1 for v in intervals if v <= budget * ON_CADENCE_RATIO)
        jank = sum(1 for v in intervals if v > budget * JANK_RATIO)
        severe = sum(1 for v in intervals if v > budget * SEVERE_RATIO)
        entry["displayed"]["cadence"] = {
            "onCadence": on, "jank": jank, "severeJank": severe,
            "onCadenceRate": _round(on / len(intervals), 4),
            "jankRate": _round(jank / len(intervals), 4),
            "maxIntervalBudgets": _round(max(intervals) / budget, 2),
        }
        entry["displayed"]["budgetRatioMedian"] = _round(
            percentile(sorted(intervals), 0.5) / budget, 4)
    for column, field in (("MsClickToPhotonLatency", "etwClickToPhotonMs"),
                          ("MsAllInputToPhotonLatency", "etwAllInputToPhotonMs")):
        if len(bucket["inputs"][column]) >= min_displayed:
            entry["displayed"][field] = series_stats(bucket["inputs"][column])
    report["displays"].append(entry)
    if shown < min_displayed or len(intervals) < min_displayed:
        reasons.append("insufficient-displayed-frames")
        report["status"] = "insufficient"
        entry["presents"]["betweenPresentsMs"] = {"n": entry["presents"]["betweenPresentsMs"]["n"]}
        entry["displayed"]["presentToDisplayedMs"] = {"n": shown}
        entry["displayed"]["displayIntervalMs"] = {"n": len(intervals)}
        entry["displayed"]["budgetRatioMedian"] = None
        entry["displayed"]["cadence"] = None
        entry["displayed"]["etwClickToPhotonMs"] = None
        entry["displayed"]["etwAllInputToPhotonMs"] = None
        return report
    report["status"] = "ok"
    return report


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        print(json.dumps({"schema": REPORT_SCHEMA, "status": "error",
                          "reasons": ["usage"]}), file=sys.stderr)
        raise SystemExit(1)


def main(argv=None):
    parser = _Parser(description="Analyze a PresentMon mixed-refresh capture offline.")
    sub = parser.add_subparsers(dest="command", required=True)
    analyze_parser = sub.add_parser("analyze", help="analyze frames CSV with capture manifest")
    analyze_parser.add_argument("frames_csv")
    analyze_parser.add_argument("--manifest", required=True)
    analyze_parser.add_argument("--output")
    analyze_parser.add_argument("--min-displayed-frames", type=int,
                                default=DEFAULT_MIN_DISPLAYED)
    args = parser.parse_args(argv)
    if args.min_displayed_frames < 1:
        parser.error("--min-displayed-frames must be positive")
    try:
        csv_bytes = Path(args.frames_csv).read_bytes()
        manifest_bytes = Path(args.manifest).read_bytes()
    except OSError:
        print(json.dumps({"schema": REPORT_SCHEMA, "status": "error",
                          "reasons": ["input-unreadable"]}), file=sys.stderr)
        return 1
    report = analyze(csv_bytes, manifest_bytes, args.min_displayed_frames)
    text = json.dumps(report, indent=2, allow_nan=False) + "\n"
    if args.output:
        # Never overwrite an input or any existing file. Refusals carry a
        # fixed reason code only; no path or exception text is printed.
        output_path = Path(args.output)
        try:
            resolved_output = output_path.resolve()
            resolved_inputs = {Path(args.frames_csv).resolve(),
                               Path(args.manifest).resolve()}
        except OSError:
            resolved_output, resolved_inputs = None, set()
        if resolved_output is None or resolved_output in resolved_inputs:
            print(json.dumps({"schema": REPORT_SCHEMA, "status": "error",
                              "reasons": ["output-refused"]}), file=sys.stderr)
            return 1
        try:
            with output_path.open("x", encoding="utf-8") as handle:
                handle.write(text)
        except OSError:
            print(json.dumps({"schema": REPORT_SCHEMA, "status": "error",
                              "reasons": ["output-refused"]}), file=sys.stderr)
            return 1
    sys.stdout.write(text)
    return 0 if report["status"] == "ok" else 2


if __name__ == "__main__":
    raise SystemExit(main())
