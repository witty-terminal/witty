# Interactive terminal replay on macOS

This benchmark isolates how quickly a terminal processes output from full-screen applications. It records each app once in a pseudo-terminal, then replays the same bytes in Witty and Ghostty. The clock starts immediately before writing an update and stops on receipt of the cursor position report requested after it. This includes PTY transfer, parsing, reply handling and scheduling. The reply can arrive before a frame reaches the display.

## Reproduce

Use a local macOS desktop with Python 3, a C compiler, radare2, Neovim, Vim, less, htop and btop on PATH. Build the Witty release app and close other instances of the two terminals. Run from the Witty repository root. The replay opens and closes its own terminal windows. Avoid typing into them.

```sh
bench=tools/bench/interactive
work=$(mktemp -d)
python3 "$bench/capture.py" "$work/traces"
python3 "$bench/replay.py" "$work/traces" "$work/runs" 4 \
  v-out/Witty.app/Contents/MacOS/witty /Applications/Ghostty.app/Contents/MacOS/ghostty
python3 "$bench/summarize.py" "$work/runs"
```

For an r2-only run, append `r2` to the capture command and set `WORKLOADS=r2` for replay. Use a new output directory for each experiment. Keep the captures private because process lists can contain local paths and command arguments. Only replay data you collected and trust.

For a live run, keep radare2 6.2.6 on PATH inside each terminal. This mode uses the demo compiled during capture and listens for that version's end-of-redraw escape sequence. It runs a fresh r2 instance in every terminal.

```sh
WORKLOADS=live-r2 python3 "$bench/replay.py" "$work/traces" "$work/live" 4 \
  v-out/Witty.app/Contents/MacOS/witty /Applications/Ghostty.app/Contents/MacOS/ghostty
python3 "$bench/summarize.py" "$work/live"
```

Each cycle contains eight forward steps and eight reverse steps at 214 columns by 55 rows.

| App | Navigation |
| --- | --- |
| radare2 6.2.6 | Scroll the `VV` graph of `main` in [demo.c](demo.c) with SGR mouse wheel events |
| Neovim 0.12.6, Vim 9.1 | Page through `terminal/terminal.v` with Ctrl-F and Ctrl-B |
| less 668 | Page through the same file with line numbers using Space and b |
| htop 3.5.3, btop 1.4.8 | Move through the process list with Down and Up |

Every round launches a fresh process for each terminal with default configuration files and shell integration disabled, using a 10 pt font. The launch order rotates each round. After startup and a warm-up cycle each workload has three phases.

* **Response time** uses 96 updates at 60 per second with a cursor query after each update. The summary pools the samples and reports the median and nearest-rank 95th percentile in microseconds.
* **CPU time** uses 192 updates at 60 per second with a single final query. Process CPU time comes from `ps -o time=` for the terminal process, with 10 ms resolution. Divide by 192 and take the median across rounds. This excludes child processes and GPU time.
* **Burst throughput** sends 1,024 updates without pacing and waits for one final reply. The median rate counts processed updates per second. A renderer may combine updates into a single frame.

The summarizer checks matching input digests and cursor replies. Workload sizes and system load vary between captures, particularly for process monitors. Compare terminals within the same capture. Cursor checks cannot establish pixel equality or visible frame rate.

## Measured results

On 28 December 2026 we tested [Witty b75b35fb](https://github.com/witty-terminal/witty/commit/b75b35fb5a98fe3f414f13787e6434f044bd949b) and Ghostty 1.4.0 on an Apple M5 Max with 128 GB of RAM and macOS 27.2. Both Witty builds used V 0.5.3 (c77c1d7), Clang, ReleaseFast, CoreText and Metal. The local builds reused existing native libraries and bundle resources. Identify the builds by their source commits because the binaries share a version label. The machine was in use during the tests. Each live terminal was in front at all four focus checks per round. Focus was uncontrolled during the separate captured replays.

### Live radare2 scrolling

We ran four rounds with rotating launch order. Each terminal hosted a fresh r2 process via a PTY relay. After 16 warm-up steps, the relay timed 64 cursor queries, a separate 192-step paced pass and 480 unpaced steps. The query timer started after the relay read a complete graph update from r2. The unpaced rate includes r2 generating the next screen. All three builds received identical output within each phase, with nine distinct views. [Live timings](live-r2.json)

Witty had the lower median reply time in two rounds and Ghostty in two. A separate one-round check of the packaged live runner later measured 242 µs for Witty and 165 µs for Ghostty. The four-round table reports the original three-build comparison. The small lead in that comparison did not hold under every condition.

| Terminal | Median (µs) | P95 (µs) | CPU (ms/update) | Live burst (updates/s) |
| --- | ---: | ---: | ---: | ---: |
| Witty 92885d59 | 207.9 | 263.2 | 2.552 | 2394 |
| Witty b75b35fb | 161.0 | 235.7 | 1.25 | 3022 |
| Ghostty 1.4.0 | 169.2 | 218.6 | 1.042 | 2914 |

### Captured output

Each cell shows **Witty** / Ghostty. This pass replays captured bytes from memory, so its burst rates exclude application work. Both terminals slowed in later rounds. For example, Witty’s median r2 reply ranged from 205 to 476 µs and Ghostty’s from 234 to 539 µs. The machine was on battery during the replay. We retained every round. [Summary and input digests](replay.json) · [Per-round timings](runs/)

| Application | Median (µs) | P95 (µs) | CPU (ms/update) | Replay burst (updates/s) |
| --- | ---: | ---: | ---: | ---: |
| radare2 VV | **284.7** / 337.9 | **627.0** / 635.3 | **2.422** / 2.161 | **11602** / 12611 |
| Neovim | **155.0** / 199.7 | **390.8** / 413.0 | **5.625** / 1.849 | **29339** / 32073 |
| Vim | **138.4** / 165.4 | **294.2** / 322.1 | **4.297** / 1.51 | **55645** / 57993 |
| less | **232.2** / 223.2 | **609.2** / 475.3 | **4.427** / 1.849 | **6784** / 28382 |
| htop | **169.6** / 135.7 | **248.2** / 263.8 | **2.5** / 1.016 | **242974** / 268194 |
| btop | **380.8** / 301.4 | **746.5** / 588.7 | **7.188** / 1.823 | **9906** / 13415 |

## Parser CPU time

[parser.v](parser.v) replays the captures directly through Witty's VT parser and terminal screen. It measures process CPU time with `clock()` while applying 64 cycles of 16 updates. Startup, file reads, the warm-up cycle and output checks are outside the timer. This test excludes the PTY, rendering and application execution. Use the full-app replay above to measure cursor replies.

To compare revisions, use the same V compiler, native libraries and harness for both. After building Witty's native libraries on macOS, run the following from each revision's root. Copy `parser.v` into the same path in the older source tree if it predates the harness. Set `output` to a different absolute executable path for each build.

```sh
v -cc clang -prod -path "$PWD|@vlib|@vmodules" -d managed_native \
  -ldflags "-Xlinker $PWD/.witty-build/native/libwitty-simd.a" \
  -ldflags "-Xlinker $PWD/.witty-build/native/libsimdutf.a" \
  -ldflags "-Xlinker $PWD/.witty-build/native/libhighway.a" \
  -o "$output" tools/bench/interactive/parser.v
```

Run the comparison from the newer source tree with the capture folder from the first step and the paths to both executables.

```sh
python3 tools/bench/interactive/compare_parser.py "$work/traces" "$before" "$after" > parser-results.json
```

The driver alternates launch order for 12 rounds. It checks a digest of the screen text, cursor coordinates and pending wrap state after every warm-up update and at the end of each timed pass. A mismatch stops the comparison. The JSON includes each run's mean microseconds per update, the median of those means and digests of the inputs and checked states. Captures stay local.
