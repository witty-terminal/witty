# Witty Terminal

An independent, fast, GPU-accelerated cross-platform terminal emulator written in [V](https://vlang.io/), featuring Metal (macOS) and OpenGL 4.3 (Linux and Windows) rendering, FastC incremental builds, SIMD-accelerated VT parsing, optional Ghostty config compatibility, and signed multi-platform releases.

Website and documentation: [https://witty-terminal.github.io/](https://witty-terminal.github.io/) | [Install](https://witty-terminal.github.io/install/) | [Benchmarks](https://witty-terminal.github.io/benchmarks/) | [Docs](https://witty-terminal.github.io/docs/) | [Roadmap](https://github.com/orgs/witty-terminal/projects/1)

<img width="749" height="491" alt="Witty showing its build configuration and recent commits" src="https://witty-terminal.github.io/images/witty.png" />

## radare2 graph scrolling

On an Apple M5 Max running macOS 27.2, Witty cut median terminal response time by **23%** and CPU time per update by **51%** while scrolling a live radare2 6.2.6 `VV` graph. Witty had a lower median and higher burst rate than Ghostty in this run. Ghostty had a lower P95 and used less CPU.

| Terminal | Median reply | P95 reply | CPU per update | Live burst |
| --- | ---: | ---: | ---: | ---: |
| Witty [92885d59](https://github.com/witty-terminal/witty/commit/92885d5919972df3dff8a0c387c809a02541ce2c) | 208 µs | 263 µs | 2.55 ms | 2,394 updates/s |
| Witty [b75b35fb](https://github.com/witty-terminal/witty/commit/b75b35fb5a98fe3f414f13787e6434f044bd949b) | 161 µs | 236 µs | 1.25 ms | 3,022 updates/s |
| Ghostty 1.4.0 | 169 µs | 219 µs | 1.04 ms | 2,914 updates/s |

Four rounds at 214 × 55 cells used matching graph output. Reply timing starts after r2 generates an update and ends when the terminal reports the cursor position. Burst rates include r2's work. Neither measurement tracks visible FPS. Each terminal had the lower median in two of the four rounds. The small overall lead varied with system load.

[Six-app comparison](https://witty-terminal.github.io/benchmarks/#r2-performance) · [Method, scripts and timings](tools/bench/interactive/README.md)

## Building on Linux

Witty uses V UI for its Linux desktop interface. Install `make` and the Linux dependencies from CI, and build V from an upstream source checkout. [V compiler setup](.github/scripts/install-v.sh) · [Linux dependencies](.github/workflows/ci.yml)

Use the latest upstream V. CI builds the current default branch and lets V fetch its bootstrap compiler. From the Witty repository root, run

```sh
make
```

Set `V=/path/to/v/v` to select a V checkout outside your `PATH`.

The build fetches a pinned upstream V UI revision and builds its native libraries before compiling Witty. It includes the bundled glslang shader compiler. The `libslang-devel` package provides the separate S-Lang library.

For a source-only check, run `make check`. To call the build driver directly, run the following command.

```sh
VFLAGS='-cc clang' v -b c -path "$PWD|@vlib|@vmodules" run tools/build install
```

Run the installed application with `./v-out/bin/witty`.

## Building on macOS and Windows

The desktop app uses V UI on macOS, Windows, and Linux. Run `make` with the latest upstream V compiler and the build dependencies from the corresponding job. On Windows, use Git Bash with the MinGW toolchain and Clang on `PATH`. Use `make` instead of `v -prod -cc clang .` so the build driver selects the C backend and links the native dependencies.

To run the Windows download, extract the entire ZIP and open `witty\bin\witty.exe`. The terminal requires an OpenGL 4.3 driver.

The macOS bundle installs to `v-out/Witty.app`. The Windows desktop executable installs to `v-out/bin/witty.exe`. The Windows release also provides a separate `libwitty-vt.dll` archive for embedders.

## FastC builds

The build driver selects V's FastC backend for supported targets. Native macOS debug builds and Linux debug and release builds of the desktop app use it: debug builds compile with TinyCC (Clang on arm64 Linux) and release builds with Clang. Tests, generators, checks and other targets use the C backend, and `WITTY_BACKEND=c` selects it for the app too.

CI builds FastC from the same checkout as V. The build driver falls back to the C backend if FastC lacks support for `@[noalloc]`. To build a compiler with all backends enabled, run `./v -all-backends -o vfast cmd/v` in your V checkout. Then pass its path to Witty.

```sh
make FASTC=/path/to/vfast
make fastc FASTC=/path/to/vfast   # standalone macOS debug executable with compiler timings
```

Builds are incremental: the build tool, native libraries, generators and host tools are rebuilt only when their sources, flags or compiler change, so the first build takes longest. FastC also keeps the generated C of each source file and, on macOS, the TinyCC object of each of the twelve translation units, so after an edit inside a function only that file's C and its unit are compiled again. `make fastc` prints compiler timings and statistics, and reuses the native libraries of its previous build without checking them; set `WITTY_REFRESH_NATIVE=1` to rebuild them after changing native sources, shaders or toolchains. If the Metal compiler is unavailable, `WITTY_USE_PREBUILT_METALLIB=1` explicitly reuses an existing matching `.witty-build/native/witty.metallib`.

## Building for Vinix

Set `WITTY_VINIX_SOURCE` to a Vinix checkout, or place that checkout at `../vinix`. Point `WITTY_VINIX_CC` and `WITTY_VINIX_CXX` at Clang compiler wrappers for the target's musl sysroot. Use `WITTY_VINIX_AR`, `WITTY_VINIX_STRIP` and `READELF` to select target-compatible tools when cross-compiling.

```sh
make check-vinix
make vinix
```

The default target is `aarch64-vinix`. Use `VINIX_TARGET=x86_64-vinix` with the matching toolchain for x86-64. Vinix defaults to `ReleaseSmall` so the executable embeds its fonts and Unicode tables. The build verifies that it is a static ELF and installs it at `v-out/<target>/bin/witty`.

Vinix hosts the UI window and reads software-rendered terminal panes from shared memory. Register the executable with the compositor as a standalone hosted UI client with keyboard, pointer and polling enabled. The compositor passes `VINIX_REQUEST_FD` and `VINIX_RESPONSE_FD` to the process. Clipboard text stays within each Witty process. Custom shaders and terminal images require a GPU renderer.

## Capturing the terminal

Witty saves the rendered terminal viewport at backing-pixel resolution and exits.
On macOS, the desktop app opens a window and writes a Display P3 PNG without requesting Screen Recording permission.

```sh
./Witty.app/Contents/MacOS/witty --screenshot=/tmp/witty.png -e /bin/ls -G
```

On Linux, capture reads the terminal surface at the configured grid size. Run it on a desktop or use Xvfb for automation.

```sh
xvfb-run -a ./v-out/bin/witty --screenshot=/tmp/witty.png -e /bin/ls --color=always
```

Set `SCREENSHOT_SETTLE_SECONDS` to change the default two-second wait before capture.

The [render comparison probes](build_support/reference_probes/render_parity/README.md) replay common workloads and compare Witty’s screenshots with freshly captured Ghostty windows on Linux and recorded Ghostty reference hashes on macOS.

## License and Attribution

MIT License. Witty is an independent terminal emulator written in V with its own architecture and roadmap, and includes early MIT-licensed origins from [Ghostty](https://ghostty.org/) (`Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors`).
