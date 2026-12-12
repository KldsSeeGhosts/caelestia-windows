# Mixed-refresh frame timing protocol

This is an opt-in, owner-run protocol for measuring Caelestia tiling and drag
responsiveness on a mixed-refresh desktop (for example 60 Hz beside 144 Hz).
It pairs a real Windows presentation trace with the offline analyzer
`windows/bench/frame_analyzer.py`. Nothing here runs in CI, starts the
installed shell, or captures automatically. Real desktop trials need the
permissions and preparation below and a separate owner authorization.

Three different timings stay separate in every report:

* Application presents (`MsBetweenPresents`): when the process called
  Present. This says nothing about the screen.
* Displayed frames: frames the compositor actually showed, with
  `MsBetweenDisplayChange` (how long the previous frame stayed up) and
  `MsUntilDisplayed` (Present call to shown). Cadence and jank below use
  these, per capture, against that display's refresh budget.
* Geometry acknowledgement and end-to-end input delay are **not** in this
  data. Acknowledgement is the QPC record in the existing
  `QS_TRANSITION_TRACE` live captures (see Workflow 1 in
  [BENCHMARKS.md](../BENCHMARKS.md)); this analyzer never merges or relabels
  traces. PresentMon's click-to-photon columns are ETW-attributed estimates,
  reported under `etwClickToPhotonMs` / `etwAllInputToPhotonMs` when present.
  They are not measured photon latency. True end-to-end delay needs a camera
  or photodiode rig and is out of scope.

## Input format: one pinned PresentMon CSV per display

The pinned tool is the PresentMon console application **v2.6.1**, default
metrics, traced live. That version is required because older 2.3.x releases
have no `--write_display_metadata` option and cannot emit `VidPnSourceId` at
all (their command line offers only `--write_display_time`). Every heading
and `NA` rule below was checked against the v2.6.1 sources:

* Header and row writer for the metrics type the output thread actually
  uses: [CsvOutput.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CsvOutput.cpp#L531-L672)
  (header) and [CsvOutput.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CsvOutput.cpp#L1121-L1351)
  (rows). The legacy `FrameMetrics1` writer in the same file never writes
  display ids, and `--v1_metrics` also forces `--write_display_metadata`
  off ([CommandLine.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CommandLine.cpp#L598-L601)).
* Which writer runs: with `--v1_metrics` the output thread converts to
  `FrameMetrics1`; otherwise it writes `pmon::util::metrics::FrameMetrics`
  ([OutputThread.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/OutputThread.cpp#L488-L550)).
  Only the latter emits `VidPnSourceId,LayerIndex` (and trailing `PresentId`)
  when `--write_display_metadata` is set.
* Flag defaults and spellings: display, input and GPU tracking default on;
  `--v1_metrics` and `--v2_metrics` default off; `--qpc_time_ms` selects
  `CPUStartQPCTimeInMs` in milliseconds
  ([CommandLine.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CommandLine.cpp#L392-L416),
  [CommandLine.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CommandLine.cpp#L445-L451),
  [CommandLine.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CommandLine.cpp#L633-L636)).
  Default metrics emit both the `MsBetweenPresents` /
  `MsUntilDisplayed` / `MsBetweenDisplayChange` block and the
  `CPUStartQPCTimeInMs` block
  ([CsvOutput.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CsvOutput.cpp#L617-L624)).
  The spelling without `InMs`, `CPUStartQPCTime`, appears only in the
  `--v2_metrics` header
  ([CsvOutput.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CsvOutput.cpp#L585)),
  which is off here, so a default capture never carries it and the
  analyzer rejects that spelling. `--v2_metrics` instead emits `FrameTime`,
  `DisplayLatency` and `DisplayedTime` and drops the `Ms*` display columns,
  so default and v2 headers are mutually exclusive and only the default
  header is pinned here.
* `NA` meanings: the writer prints `NA` for `MsUntilDisplayed` and
  `MsBetweenDisplayChange` exactly when the computed value is 0.0
  (CsvOutput.cpp row writer above), and the calculator produces 0.0 for
  not-displayed presents, for a first displayed frame with no previous
  screen time, and for a displayed frame whose present-to-displayed delta
  computes to exactly zero
  ([MetricsCalculatorDisplay.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/IntelPresentMon/CommonUtilities/mc/MetricsCalculatorDisplay.cpp#L14-L35),
  [Qpc.h](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/IntelPresentMon/CommonUtilities/Qpc.h#L48-L56)).
  A positive numeric `MsUntilDisplayed` therefore proves a displayed row;
  its `MsBetweenDisplayChange` is `NA` only on the first displayed
  instance of a swap chain. A literal `NA` in `MsUntilDisplayed` is
  ambiguous between not displayed and exactly zero, so the analyzer
  reports it separately as `untilDisplayedNA` and never calls it a
  confirmed drop. A blank or missing timing field is not `NA`: the
  analyzer rejects the file. The input-latency columns are numeric only
  on displayed application frames, else the literal `NA`.
* Display id source: `VidPnSourceId` is the high 32 bits of the present's
  VidPn layer id, copied onto every row including not-displayed ones
  ([MetricsCalculatorDisplay.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/IntelPresentMon/CommonUtilities/mc/MetricsCalculatorDisplay.cpp#L90-L95),
  [MetricsCalculatorDisplay.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/IntelPresentMon/CommonUtilities/mc/MetricsCalculatorDisplay.cpp#L193-L213)).
  A present that was not displayed may carry id 0 regardless of where its
  window sits, so the id is only trusted on rows with a positive numeric
  `MsUntilDisplayed` (see scouting).
* Present-mode spellings are the seven strings in `PresentModeToString`
  ([CsvOutput.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/PresentMon/CsvOutput.cpp#L25-L40));
  anything else, including `Other`, rejects the file.

The analyzer requires exactly this 31-column header (any missing, extra or
duplicated column rejects the file):

```text
Application,ProcessID,SwapChainAddress,PresentRuntime,SyncInterval,PresentFlags,VidPnSourceId,LayerIndex,AllowsTearing,PresentMode,TimeInSeconds,MsBetweenSimulationStart,MsBetweenPresents,MsBetweenDisplayChange,MsInPresentAPI,MsRenderPresentLatency,MsUntilDisplayed,CPUStartQPCTimeInMs,MsBetweenAppStart,MsCPUBusy,MsCPUWait,MsGPULatency,MsGPUTime,MsGPUBusy,MsGPUWait,MsAnimationError,AnimationTime,MsFlipDelay,MsAllInputToPhotonLatency,MsClickToPhotonLatency,PresentId
```

Sanitized example rows (first displayed, steady, `MsUntilDisplayed` NA):

```text
OwnedTest.exe,1234,0x1A2B3C4D,DXGI,1,0,0,0,0,Composed: Flip,12.5000,NA,0.000000000000000,NA,0.1200,1.5000,8.2500,12.5000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,NA,NA,NA,NA,NA,1001
OwnedTest.exe,1234,0x1A2B3C4D,DXGI,1,0,0,0,0,Composed: Flip,29.1670,16.6670,16.667000,16.666000,0.1200,1.5000,8.2500,29.1670,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,NA,NA,NA,NA,NA,1002
OwnedTest.exe,1234,0x1A2B3C4D,DXGI,1,0,0,0,0,Composed: Flip,45.8340,16.6670,16.667000,NA,0.1200,1.5000,NA,45.8340,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,0.0000,NA,NA,NA,NA,NA,1003
```

Column use: with `--qpc_time_ms`, the writer computes
`CPUStartQPCTimeInMs` as `TimestampDeltaToMilliSeconds(cpuStartQpc)`. This
protocol does not claim that value is relative to the trace session start,
and no ordering or join in this protocol depends on its origin.
`ProcessID`, `SwapChainAddress` and `Application`
only key the single owned swap chain internally and are never printed. One
CSV must contain exactly one process/swap-chain pair; the analyzer rejects
pooled streams instead of guessing which frames belong together.

## Prerequisites and permissions

* Windows 11 x64, one operator present at the desktop, no other capture tool
  running.
* Administrator elevation for the capture commands only. PresentMon traces
  ETW sessions, which need elevation. Nothing else is elevated, installed or
  changed. `--restart_as_admin` is the supported way to relaunch elevated.
* PresentMon v2.6.1 console executable from the official Intel/GitHub
  release. Record its SHA256 in the private trial notes. The analyzer only
  needs Python 3.12 standard library.
* Fixed display modes for the whole trial: one display at 60 Hz, one at
  144 Hz (or the pair under test), variable refresh off, no resolution or
  topology change during a capture. Record mode, resolution, scale, GPU,
  driver and Windows build in the private manifest notes.
* An owned test program with one window on the display under test. Never
  capture the installed shell or personal windows. Filter PresentMon by
  PID (`--process_id`), never by process name and never by enumerating
  activity. Resolve the PID from the owned process you started (record it
  when you launch the test program) and verify it still names that owned
  program before the scout and before every timed capture. If the PID
  cannot be verified, do not capture.
* A new unique private output directory and a new unique session name per
  capture. Never reuse a directory, output file or session name, and
  never stop an existing session. CSVs contain process names, PIDs and
  swap-chain addresses, so they stay local evidence like other raw
  receipts.

## Scouting each display and writing the manifest

One CSV is one isolated capture on one display. The operator mapping in the
manifest is authoritative; `VidPnSourceId` is only a cross-check on rows
with a positive numeric `MsUntilDisplayed`, because ambiguous NA rows can
carry id 0 (above). Scout privately before the real captures, with the
pinned flags, the verified owned PID (`--process_id`, same check as the
timed captures) and a short timed window (for example `--delay 1
--timed 3`), using a fresh unique session name, a new unique private
directory and a new output file for each scout:

1. Put the owned window on the first display only, settle, scout. In the
   private CSV, look at rows with positive numeric `MsUntilDisplayed`:
   note the unique `VidPnSourceId` and confirm a single `ProcessID` /
   `SwapChainAddress` pair.
2. Repeat with the window on the second display.
3. If the displayed ids differ, write each id into its capture manifest; the
   analyzer then requires displayed rows to carry that id. If they are the
   same (for example 0 on both), the id does not distinguish displays on
   this setup: write `"vidPnSourceId": null` in both manifests and rely on
   the one-capture-per-display isolation plus the manual label mapping. The
   analyzer still rejects a capture whose displayed rows carry more than
   one id, and records the single observed id in the report.
4. Write one manifest per capture. Neutral labels only; no machine, user or
   window names in anything that leaves the machine.

```json
{
  "schema": "caelestia-frame-capture-v1",
  "tool": {"name": "PresentMon", "version": "2.6.1"},
  "displays": [
    {"label": "D1", "vidPnSourceId": 0, "refreshHz": 60,
     "widthPx": 1920, "heightPx": 1080, "scalePercent": 150}
  ]
}
```

The analyzer validates label shape, refresh range and the exactly-one
display rule, and ignores every other manifest field.

## Capture commands

Run one capture per display under test, from an elevated PowerShell. Move
the owned window to the target display and let it settle before each timed
run. Never move a window, change a mode or unplug a display while recording.

```powershell
$pm = "C:\Tools\PresentMon-2.6.1-x64.exe"   # operator-supplied; record SHA256
$ownedPid = 1234   # PID recorded from the owned test program you started.
                   # Verify it still names that program before capturing.
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
$cap = Join-Path $env:LOCALAPPDATA "Temp\caelestia-mixed-refresh-$stamp-$runId"
New-Item -ItemType Directory $cap | Out-Null   # fails if the path exists
$session = "CaelestiaMixed-$stamp-$runId"

# One display under test, owned window already there:
& $pm --process_id $ownedPid --session_name $session `
    --delay 5 --timed 30 `
    --write_display_metadata --qpc_time_ms `
    --output_file "$cap\d1-frames.csv"
```

Create a fresh unique directory, session name and output file for every
scout and every timed capture (new `$stamp`/`$runId` each time; never
reuse one from an earlier capture). If a session name is already in use,
stop and choose a new unique name; never stop an existing session and do
not use `--stop_existing_session`, which would kill a session this
protocol does not own. Do not add any of these:
`--v1_metrics` or `--v2_metrics` (different headers, see above),
`--no_track_display` / `--no_track_input` / `--no_track_gpu` (defaults are
on and are part of the pinned header), `--exclude_dropped` (ambiguous NA
rows are evidence and must stay visible), `--multi_csv`, or any optional
tracking flag
(`--track_frame_type`, `--track_pc_latency`, `--track_hybrid_present`,
`--track_gpu_video`, `--track_app_timing`, `--track_etw_status`,
`--write_display_time`, `--write_frame_id`), each of which adds columns the
analyzer rejects. There is no ETL/WPR path in this protocol; capture live
with the session flags above.

During the 30-second timed window, at the desktop, run this fixed workload
with the owned window only and keep a private timestamped interaction log
beside the CSV:

1. Seconds 0-5: settle; window presenting idle content.
2. Seconds 5-15: drag the owned window in slow loops inside the display
   (the tiling drag path when capturing a disposable candidate shell).
3. Seconds 15-25: repeated retile and resize steps for the owned windows.
4. Seconds 25-30: settle idle again.

When the timed window ends, recording stops. If the console is still open,
press Ctrl+C once and let PresentMon flush. Repeat-interleaved sessions
(A/B/A/B on both displays) are required before any comparison claim, as in
BENCHMARKS.md Workflow 2. Analyze each capture separately; never pool CSVs
from different displays, sessions or modes.

Geometry acknowledgement: enable the existing `QS_TRANSITION_TRACE` on the
disposable candidate process during the same timed window and keep its
private log with the interaction log. Frame rows carry
`CPUStartQPCTimeInMs`, computed by the writer as
`TimestampDeltaToMilliSeconds(cpuStartQpc)`, so a future adapter can join
the records only if it establishes a common origin itself; this protocol
does not claim the value is relative to session start. Version 1 of the
analyzer does not join them and makes no acknowledgement claim.

## Offline analysis

```powershell
python -B windows/bench/frame_analyzer.py analyze `
    <private>\d1-frames.csv --manifest <private>\manifest-d1.json `
    --output <private>\report-d1.json
python -B windows/bench/test_frame_analyzer.py -v
```

Exit 0 means sufficient evidence and a full report. Exit 2 means the JSON
report was still printed but evidence was insufficient or invalid; treat it
as no result. Exit 1 means unreadable input, a refused `--output`, or a
usage error. `--output` must name a new file: the analyzer creates it
exclusively and refuses to overwrite any existing file, including either
input. Refusals print a fixed reason code and no path or error detail.

| Reason | Meaning | Operator action |
| --- | --- | --- |
| `missing-columns` | Header is not the pinned 31-column default-metrics header | Recapture with the flags above on PresentMon v2.6.1. |
| `malformed-csv` | Non-numeric, negative or non-finite timing values, a blank or missing timing field (blank is not the literal `NA`), or a short/extra-field row | Discard the file; recapture. |
| `output-refused` | `--output` already exists or names the frames CSV or manifest | Choose a new output path; inputs are never overwritten. |
| `unknown-present-mode` | Mode spelling outside the seven documented values (including `Other`) | Pin a documented version or extend the enum deliberately. |
| `unsupported-runtime` | `PresentRuntime` is neither `DXGI` nor `D3D9` | Recapture the owned DXGI/D3D9 workload. |
| `invalid-manifest` | Bad schema, label, refresh, display count (must be exactly one) or id type | Fix the manifest; ids come from the scout step. |
| `multiple-swapchains` | More than one process/swap-chain pair in one CSV | Recapture one owned window per file. |
| `swapchain-crosses-displays` | Displayed rows carry more than one `VidPnSourceId` | Recapture; never move windows while recording. |
| `vidpn-mismatch` | Displayed id differs from the non-null manifest id | Fix the manifest from scouting or recapture. |
| `insufficient-displayed-frames` | Under 200 displayed frames or intervals in this capture | Lengthen the timed window. Percentiles are withheld. |

## Statistics

Per capture, never pooled across displays, sessions or modes:

* Presents: row count, swap-chain count (always 1 in a valid report),
  ambiguous `MsUntilDisplayed` NA count and rate (`untilDisplayedNA`,
  with its rate), tearing count, median sync interval, and p50/p95 of
  `MsBetweenPresents`. The NA count is neutral: the analyzer does not
  call those rows confirmed drops, because an exactly zero displayed
  delta is also printed as `NA`.
* Displayed: frame and interval counts, p50/p95 of `MsUntilDisplayed`
  (present-to-displayed) and of `MsBetweenDisplayChange`, the median
  interval as a multiple of the refresh budget (`budgetRatioMedian`), plus
  optional ETW input blocks. A median off budget is reported, not censored:
  slow or fast captures are results, and the cadence counts show how far
  they sit from budget.
* Cadence against budget `B = 1000 / refreshHz`: on cadence at most
  `1.25B`, jank over `1.5B`, severe jank over `2.5B`, with the maximum
  interval expressed in budgets.
* Quantiles interpolate between order statistics (type 7): rank
  `(n - 1) q` between adjacent sorted values. They are **descriptive sample
  quantiles of this single capture**. No confidence interval is reported:
  frames inside one capture are correlated and duplicate or repeated rows
  in a sequence are not independent evidence, so an independent-frame
  interval would invent precision. Cross-session uncertainty needs repeated
  sessions compared at session level (session/block resampling, as
  BENCHMARKS.md Workflow 2 requires) and is not claimed here.
* Minima follow BENCHMARKS.md: p95 needs at least 200 displayed frames and
  200 displayed intervals (rows as emitted) in the capture; p99 is reported
  only at 1000 or more. If the capture is insufficient, all quantiles are
  withheld and only counts are reported.
* Exclusions are counted, never silent: zero `MsBetweenPresents` rows
  (first present of the chain), displayed rows with `NA`
  `MsBetweenDisplayChange` (first displayed instance, no interval exists
  yet), ambiguous NA rows carrying a numeric `MsBetweenDisplayChange`
  (excluded from displayed intervals), and `NA` ETW input values on
  displayed rows. The report carries
  SHA256 of both inputs so a reviewer can bind it to the private evidence
  without seeing it.

## Privacy and limits

Only the analyzer JSON (or a reviewed equivalent) may leave the machine. It
contains neutral labels, topology numbers (including the observed
`VidPnSourceId`), counts, hashes and timings: no process names, PIDs,
swap-chain addresses, titles or manifest text. Keep CSVs, manifests and
interaction logs private; never commit them.

What a passing report supports: within this capture, on this display mode,
the owned process presented at the reported cadence and its displayed
frames met or missed the refresh budget at the reported rates. It does not
support input-delay, geometry-acknowledgement, cross-machine, or
candidate-versus-baseline claims. Those need the separate QPC transition
record, repeated interleaved sessions on identical modes (at least three
independent sessions before a campaign claim), and, for true end-to-end
delay, optical measurement. Further limits of the pinned format: the last
displayed instance of a capture can still be buffered inside PresentMon
when recording stops, because an instance is only emitted once the next
displayed present arrives
([MetricsCalculator.cpp](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/IntelPresentMon/CommonUtilities/mc/MetricsCalculator.cpp#L163-L172));
without `--track_frame_type` (not pinned here) rows cannot be split into
application versus repeated instances, so the analyzer counts rows as
emitted and a sequence of duplicate or repeated rows is not independent
evidence; and a present whose present-to-screen delta computes to exactly
0.0 is printed as `NA` and counted in the ambiguous `untilDisplayedNA`
total, separately from rows with a positive numeric delta, never as a
confirmed drop. Variable-
refresh displays, untracked graphics APIs and driver-generated frames are
outside this protocol; fix the mode and keep the workload on the owned
tracked process.
