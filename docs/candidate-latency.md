# Candidate latency on macOS

Run the benchmark in release mode using the same language packs for both revisions.
It types every prefix in a corpus of 23 words and phrases, for 196 keystrokes per
pass. The corpus includes one-letter completions, typo variants, Chinese and
Japanese sentences, and Arabizi digits. Pack languages are all enabled so the
results also cover combinations beyond the default language settings.

The benchmark measures from `Composer.handle` through `PanelContentView.update`.
The optimized panel mode uses the same background spell-check scheduler as the
input controller. Deferred replies are measured separately from the first
candidate list. InputMethodKit IPC and the WindowServer are outside these timings.

## Reproduce the comparison

Build the release products in both checkouts. Use absolute paths for
`benchmark_source` (the script in the fixed checkout) and `packs` (the shared
`build/packs`), and choose a distinct absolute `binary` path for each revision.
Run the following from the checkout being measured.

```sh
swift build -c release --product TatakikunEngine
swiftc -O -I .build/release -L .build/release -lTatakikunEngine \
  -Xlinker -rpath -Xlinker "$PWD/.build/release" \
  Sources/Tatakikun/CandidatePanel.swift "$benchmark_source" -o "$binary"
"$binary" "$packs" 2 panel --app-qos
```

In the fixed checkout, add `-D DEFER_CORRECTIONS` and
`Sources/Tatakikun/EnglishCorrections.swift` to the `swiftc` command. The first
corpus pass warms the caches. Each printed line contains the typed prefix,
composition nanoseconds, and panel-layout nanoseconds. Calculate total latency
by adding the composition and panel-layout columns for each keystroke. Run the
binaries in the order baseline, fixed, fixed, baseline to limit drift.
`--app-qos` uses the user-interactive scheduling class of an app's main thread.
In panel mode, `--thread-cpu` appends a fourth column with the CPU time consumed
by that thread. [Apple's Quality of Service guide](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/PrioritizeWorkAtTheTaskLevel.html)

Repeat the sequence with twice as many busy workers as logical CPUs. This shell
block exits the workers when the comparison finishes:

```sh
(
  pids=()
  trap 'kill "${pids[@]}" 2>/dev/null; wait' EXIT
  for ((i = 0; i < 2 * $(sysctl -n hw.logicalcpu); i++)); do
    yes >/dev/null &
    pids+=("$!")
  done
  sleep 1
  for binary in "$baseline" "$fixed" "$fixed" "$baseline"; do
    "$binary" "$packs" 2 panel --app-qos
  done
)
```

For candidate parity, run both binaries as `"$binary" "$packs" 1 parity` and
diff their output. This includes the entire first row and expanded list with
costs, order and flags, using synchronous spell-check results for both revisions.

## Results for A02-acre960

Apple silicon Mac with eight logical CPUs, macOS 27.2.1. Baseline source at
`7cc6b53`. Each version produced 784 measured keystrokes in each condition.
Times are for composition plus panel layout.

| Condition | Version | P50 | P95 | P99 | Maximum |
| --- | --- | ---: | ---: | ---: | ---: |
| No added load | Baseline | 9.30 ms | 19.48 ms | 25.55 ms | 47.62 ms |
| No added load | Fixed | 1.02 ms | 2.91 ms | 5.19 ms | 7.06 ms |
| 16 busy workers | Baseline | 14.99 ms | 34.66 ms | 97.62 ms | 196.43 ms |
| 16 busy workers | Fixed | 1.18 ms | 20.33 ms | 49.72 ms | 468.42 ms |

The 468 ms maximum was an outlier. In a separate 980-key run under the same
pressure, the slowest key took 134 ms of elapsed time and 4.6 ms of main-thread
CPU time. The second slowest took 105 ms elapsed and 7.8 ms of CPU time. Elapsed
time under contention includes waiting or time when the thread is off CPU.
The measurements show a faster typical key, with visible pauses still possible
at saturation.

A sample of the original CLI under background load found at least 956 of 1,731
main-thread samples inside the synchronous system spelling-suggestion call.
Tatakikun now defers that call on macOS when the English pack is active. Local
completions, other languages and candidate selection can proceed immediately.
In the stressed live-speller check, the English-only composition displayed its
initial candidates and added and selected `receive` about 33 ms after typing
`recieve`. The test ran the production scheduler and real macOS spelling service.

The other hot paths were repeated dictionary searches while segmenting typo
variants, decoding matches beyond what the callers use, and repeated text
measurement in the panel. The full ordered candidate lists, including costs
and flags, were identical for all 196 input prefixes with synchronous spelling.
`swift test` passed all 130 tests with the packs installed for the test checkout.

## Manual check (about 3 minutes)

1. Build and start the demo with
   `TATAKIKUN_PACKS=build/packs .build/release/Tatakikun --demo`.
2. **Check rapid typing under CPU load.** Type `chongqizhiqian` and
   `arigatougozaimasu`. Confirm the candidate bar follows the current input,
   then use Down and the number keys to expand and choose a result.
3. With the English pack enabled, type `recieve`, pause for the system spell
   checker, and look for `receive` in the expanded list. Repeat and immediately
   backspace or start another word. The old suggestions should stay out of the
   new list.
4. Quit the demo and stop the load workers. To check InputMethodKit integration,
   repeat the same steps in TextEdit with this build installed as the input method.

## Capture an intermittent stall on this Mac

The optional diagnostics build includes **Latency Diagnostics** in the input
menu. The menu also shows the application version and diagnostics build number.
Enable diagnostics before testing. A key callback over 50 ms saves a snapshot
with the prior 30 seconds and the next two seconds, at most once per 30 seconds
automatically. A callback over 500 ms captures its row and the preceding
history as soon as the callback completes, with a separate 30-second cooldown
for stalls. It replaces any ordinary slow-key capture waiting for follow-up
events, restarts the ordinary cooldown, and queues the CSV behind any write
already in progress. **Save Last 30 Seconds** saves the history on demand and reports
the local file path, an empty history, an in-progress capture, or a write error. The reports are CSV files under
`~/Library/Application Support/Tatakikun/Latency Diagnostics`. Once written,
they stay there until replaced by newer snapshots. The five newest are kept,
with at most 256 KiB in each. The in-memory history holds at most 4,096 events
from the most recent 30 seconds.

Reports include numeric timings and flags for whether the panel opened, moved
or was expanded. Format 3 keeps every format 2 column, in the same order and
meaning, and appends the compose-stage probes last: process CPU nanoseconds
across the compose call (all threads, System time included), page-ins and
disk-read bytes over the same window, main-thread scheduler samples (runnable,
waiting, total), and the stage's verdict. Runnable and waiting come from Mach
thread states sampled from a background timer every 10 ms while compose runs;
Mach's RUNNING covers executing and runnable alike, so CPU time separates the
two. Verdicts: `cpu` means the stage's CPU time reached 70% of its wall time,
on the main thread or across the process - it was computing; `cpu_wait` means
the main thread looked runnable in most samples yet spent almost no CPU - it
waited for a CPU; `paging` means it looked asleep while the process took
page-ins or disk reads - paging is likely, not proven, since those counters are
process-wide and other threads and the System page too; when CPU time and the
thread states disagree the verdict is `contradiction`, when there were no
samples it is `insufficient`, and any other wait is `unknown`. A row whose
compose stage was never measured (a hand-made check sample) keeps the pending
`-`. Read any format with the format-agnostic reader below. Format 2 retains
the original CSV columns and adds wall and thread CPU times for layout,
positioning, scrolling and visibility calls.
The header records the trigger sequence number, time coverage, row count,
ring and file truncation, and peak latency by stage. In format 2, subtract
`age_ns` from `window_end_unix_ms`, after converting units, for approximate key
start time. Use matching `session` IDs to compare cumulative key and slow-key
counts between snapshots, including keys recorded during the automatic cooldown.
Timing ends at the end of the input method callback. Events delayed before the
callback and final WindowServer rendering are outside this capture.

The official installer builds without the diagnostics compiler flag. For an
optimized diagnostic executable on a development machine, use a separate
scratch path:

```sh
swift build -c release --scratch-path build/diagnostic-build \
  -Xswiftc -DTATAKIKUN_DIAGNOSTICS --product Tatakikun
```

Run the snapshot checks locally (the CSV reader check runs when
`TATAKIKUN_LATENCY_CSV` points at a built reader; without it the check says so):

```sh
swiftc -DTATAKIKUN_DIAGNOSTICS Sources/Tatakikun/LatencyDiagnostics.swift \
  Sources/Tatakikun/LatencyProcessProbe.swift \
  scripts/check-latency-diagnostics.swift -o build/check-latency-diagnostics
swiftc -parse-as-library -O scripts/latency-csv.swift -o build/latency-csv
TATAKIKUN_LATENCY_CSV=build/latency-csv build/check-latency-diagnostics
```

Read a saved snapshot (any format) with the standalone reader, e.g. a slow
key's split by stage and its compose verdict:

```sh
build/latency-csv "$HOME/Library/Application Support/Tatakikun/Latency Diagnostics"/*.csv
build/latency-csv <snapshot.csv> --column compose_class
```
