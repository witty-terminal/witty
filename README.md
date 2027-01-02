# Witty Terminal

[![Release](https://img.shields.io/github/v/release/witty-terminal/witty?style=flat-square)](https://github.com/witty-terminal/witty/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/witty-terminal/witty/total?style=flat-square)](https://github.com/witty-terminal/witty/releases)
[![AUR](https://img.shields.io/aur/version/witty?style=flat-square)](https://aur.archlinux.org/packages/witty-bin)
[![Scoop](https://img.shields.io/scoop/v/witty?bucket=https%3A%2F%2Fgithub.com%2Fwitty-terminal%2Fscoop-bucket&style=flat-square)](https://github.com/witty-terminal/scoop-bucket)
[![Release Pipeline](https://img.shields.io/github/actions/workflow/status/witty-terminal/witty/release.yml?label=release&style=flat-square)](https://github.com/witty-terminal/witty/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/github/license/witty-terminal/witty?style=flat-square)](https://github.com/witty-terminal/witty/blob/master/LICENSE)
[![Signed: Cosign + SLSA](https://img.shields.io/badge/signed-Cosign%20%2B%20SLSA-2ea44f?style=flat-square)](https://github.com/witty-terminal/witty/releases/latest)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-witty-terminal-witty-4ac474df/badge.svg)](https://www.tensorblock.co/mcp/servers/github-witty-terminal-witty-4ac474df)

**Built for humans and AI agents.**

An independent, fast, native, cross-platform terminal emulator and embeddable engine written in [V](https://vlang.io/). On the desktop, it targets Metal (macOS), OpenGL 4.3 (Linux and Windows), and native Wayland `wl_shm` software rendering, with FastC incremental builds, SIMD-accelerated VT parsing, optional Ghostty config compatibility, and signed multi-platform releases. For autonomous agents and automation, it ships `--headless`, `--agent`, structured session/screen diff APIs, display-free screenshots, and an opt-in local stdio MCP server.

Website and documentation: [https://witty-terminal.github.io/](https://witty-terminal.github.io/) | [Install](https://witty-terminal.github.io/install/) | [Benchmarks](https://witty-terminal.github.io/benchmarks/) | [Docs](https://witty-terminal.github.io/docs/) | [Roadmap](ROADMAP.md) ([Project Board](https://github.com/orgs/witty-terminal/projects/1))

<img width="749" height="491" alt="Witty showing its build configuration and recent commits" src="https://witty-terminal.github.io/images/witty.png" />

## radare2 graph scrolling

On an Apple M5 Max running macOS 27.2, Witty replied in a median of **161 µs** while scrolling a live radare2 6.2.6 `VV` graph. Witty had a lower median and higher burst rate than Ghostty in this run. Ghostty had a lower P95 and used less CPU.

| Terminal | Median reply | P95 reply | CPU per update | Live burst |
| --- | ---: | ---: | ---: | ---: |
| Witty [b75b35fb](https://github.com/witty-terminal/witty/commit/b75b35fb5a98fe3f414f13787e6434f044bd949b) | 161 µs | 236 µs | 1.25 ms | 3,022 updates/s |
| Ghostty 1.4.0 | 169 µs | 219 µs | 1.04 ms | 2,914 updates/s |

Four rounds at 214 × 55 cells used matching graph output. Reply timing starts after r2 generates an update and ends when the terminal reports the cursor position. Burst rates include r2's work. Neither measurement tracks visible FPS. Each terminal had the lower median in two of the four rounds. The small overall lead varied with system load.

[Six-app comparison](https://witty-terminal.github.io/benchmarks/#r2-performance) · [Method, scripts and timings](tools/bench/interactive/README.md)

## Building on Linux

Witty uses V UI for its Linux desktop interface. Install `make` and the Linux dependencies from CI, and build V from an upstream source checkout. [V compiler setup](.github/scripts/install-v.sh) · [Linux dependencies](.github/workflows/ci.yml)

Use the latest upstream V. CI builds the current default branch and lets V fetch its bootstrap compiler. From the Witty repository root, run

```sh
v run make.vsh
```

Set `V=/path/to/v/v` to select a V checkout outside your `PATH`. `make` forwards every target to `make.vsh` for compatibility.

The repository uses a clean `cmd/` + `modules/` layout:

- `cmd/witty/`: main desktop, CLI, headless, and embedded C-API executable sources (`module main`)
- `cmd/libwitty_vt/`: `libwitty-vt` shared/static/WASM library sources
- `cmd/witty_wasm/`: WASM-only `module main` helpers
- `modules/`: all internal and bundled V modules (loaded via `-path "$PWD/modules|@vlib|@vmodules"`)
- `tools/`, `build_assets/`, `include/`, `thirdparty/`, `nix/`, `po/`, `images/`, `shell-integration/`: tooling, assets, headers, vendored native libs, and packaging

The build fetches a pinned upstream V UI revision and builds its native libraries before compiling Witty. It includes the bundled glslang shader compiler. The `libslang-devel` package provides the separate S-Lang library.

For a source-only check, run `v run make.vsh check` (or `make check`). To call the build driver directly, run the following command.

```sh
VFLAGS='-cc clang' v -b c -path "$PWD/modules|@vlib|@vmodules" run tools/build install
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

## Quick Terminal

On Linux, bind the following command to a desktop shortcut. It works while another application has focus and requires a Wayland build and a compositor supporting `zwlr_layer_shell_v1` version 4 or newer.

```sh
witty +toggle-quick-terminal
```

The first invocation starts a dedicated dropdown. Later invocations use a private Unix socket to recall or dismiss it without restarting the shell. With the default on-demand keyboard mode, some compositors require a click inside the dropdown before typing. Check focus before entering commands. To target a separate dropdown, use the same `--class=NAME` or `--socket=PATH` on each invocation.

On Windows, configure a global shortcut such as `keybind = global:ctrl+backquote=toggle_quick_terminal`. The dropdown runs in a separate window so the launcher keeps its decorations, position, and stacking order. Both platforms support `quick-terminal-position`, `quick-terminal-size`, and `quick-terminal-autohide`.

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

The [render comparison probes](modules/build_support/reference_probes/render_parity/README.md) replay common workloads and compare Witty’s screenshots with freshly captured Ghostty windows on Linux and recorded Ghostty reference hashes on macOS.

## Headless, Agent, and MCP Mode

Witty runs without a display server or GPU window for automated testing and AI coding agents:

- **Headless and JSON modes:** `--headless` skips X11, Wayland, and OpenGL initialization; `--agent` emits machine-readable JSON output with quiet logging.
- **Session management:** `witty session <verb>` manages local headless sessions (`create`, `wait`, `inspect`, `events`, `screenshot`, `close`).
- **Structured screen reads:** `witty screen` returns plain text, JSON snapshots, or incremental diffs.
- **Display-free screenshots:** `witty screenshot --output=<path.png> [--session=<id>]` (or `--renderer=software` with `--screenshot=<path>`) renders PNG captures headlessly.
- **Opt-in local MCP server:** `witty mcp [--session=<id>] [--allow-input]` exposes the local session over stdio (published in the Official MCP Registry as `io.github.witty-terminal/witty-mcp`, with `.mcpb` bundles attached to each release). PTY input is disabled unless `--allow-input` is passed.

```sh
witty --headless --agent -e /bin/sh -c 'echo ready'
witty mcp --session=<id>
```

## Installing Prebuilt Releases

- **Homebrew (macOS and Linux):** `brew tap witty-terminal/tap && brew install witty`
- **Arch Linux (AUR):** `yay -S witty-bin` (or `witty` from source)
- **Windows (WinGet):** `winget install WittyTerminal.Witty` (`0.0.15` live; `0.0.16` upgrade pending in `microsoft/winget-pkgs#524989`). If a newly published version is not found yet, run `winget source update` first.
- **Windows (Scoop):** `scoop bucket add witty https://github.com/witty-terminal/scoop-bucket && scoop install witty`
- **MCP Registry:** `io.github.witty-terminal/witty-mcp` (see [`server.json`](server.json))
- **GitHub Releases:** [witty-terminal/witty/releases](https://github.com/witty-terminal/witty/releases)

## License and Attribution

MIT License. Witty is an independent terminal emulator written in V with its own architecture and roadmap, and includes early MIT-licensed origins from [Ghostty](https://ghostty.org/) (`Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors`).
