# Witty Terminal Roadmap

This document tracks Witty Terminal's positioning, shipped releases, active engineering priorities, and path from `0.0.17` through `0.1.0` and `1.0.0`. For day-to-day issue triage and status columns, see the [Witty Roadmap project board](https://github.com/orgs/witty-terminal/projects/1) and [open issues](https://github.com/witty-terminal/witty/issues).

## Positioning and Audience

Witty is an independent, native, cross-platform terminal emulator and embeddable engine written in [V](https://vlang.io/).

- **For humans (Kitty, Ghostty, and Foot power users):** Fast startup, low memory footprint, keyboard- and config-first workflows, native rendering (Metal on macOS, OpenGL 4.3 on Linux and Windows, optional Vulkan foundation on Linux, and native Wayland `wl_shm`), and rich protocol support (Kitty graphics, Sixel, BiDi, smooth scrolling, hints, Vi copy-mode, Quick Terminal).
- **For AI coding agents and automation:** First-class headless execution (`--headless`, `--agent`), multi-session daemon pooling, structured screen diffs, display-free screenshots, asciinema recording, an opt-in local stdio MCP server published to the Official MCP Registry (`io.github.witty-terminal/witty-mcp`), and the embeddable `libwitty-vt` C ABI and WASM module.
- **Lineage and license:** MIT licensed. Witty maintains its own architecture and roadmap in V and preserves attribution for early MIT-licensed origins from [Ghostty](https://ghostty.org/).

## Shipped Milestones

### `0.0.16` (2027-01-01)

[Release notes](https://github.com/witty-terminal/witty/releases/tag/0.0.16)

- **Rendering, platforms, and memory:**
  - Dynamic Vulkan GPU backend foundation with OpenGL 4.3 and `wl_shm` fallback ([#170](https://github.com/witty-terminal/witty/issues/170), [PR #184](https://github.com/witty-terminal/witty/pull/184)).
  - Win32 on-demand frame presentation ([#185](https://github.com/witty-terminal/witty/pull/185)) and enlarged, coalesced ConPTY pipes ([#177](https://github.com/witty-terminal/witty/pull/177)).
  - Native Wayland `sw_wayland` idle RSS reduced from 32.2 to 23.0 MiB with child-exit hang fix ([#138](https://github.com/witty-terminal/witty/issues/138), [PR #173](https://github.com/witty-terminal/witty/pull/173)), multithreaded SIMD software rasterizer with zero-copy `memfd` scroll ([PR #152](https://github.com/witty-terminal/witty/pull/152)), and `wl_compositor` opaque region sync ([PR #123](https://github.com/witty-terminal/witty/pull/123)).
  - Native Wayland protocol suite: primary selection, DnD, activation, blur, tearing, presentation, and color ([PR #178](https://github.com/witty-terminal/witty/pull/178)), plus fractional display scale and desktop `text-scaling-factor` support ([#144](https://github.com/witty-terminal/witty/issues/144), [PR #179](https://github.com/witty-terminal/witty/pull/179)).
  - sRGB `ATLAS_COLOR` decoding, error-aware `simdutf` UTF-8 decoding, and FD/env/UNC security hardening ([PR #172](https://github.com/witty-terminal/witty/pull/172)).
  - Live system color-scheme detection (`xdg-desktop-portal` and Win32) with DEC mode 2031 ([PR #181](https://github.com/witty-terminal/witty/pull/181)).
- **Terminal protocols and graphics:**
  - UAX #9 BiDi/RTL text layout with zero-cost LTR fast path ([PR #189](https://github.com/witty-terminal/witty/pull/189)).
  - OSC 2254 smooth scrolling and fractional scrollback ([PR #190](https://github.com/witty-terminal/witty/pull/190)).
  - Verified Kitty graphics media (`t=F/T/S`), `harden-graphics-protocol`, and Zstd (`o=s/p`) ([PR #176](https://github.com/witty-terminal/witty/pull/176)).
  - Kitty Drag-and-Drop protocol (OSC 72) ([#165](https://github.com/witty-terminal/witty/issues/165), [PR #182](https://github.com/witty-terminal/witty/pull/182)).
  - Kitty Text Sizing (OSC 66), pre-decode storage limits, and anonymous image GC ([PR #197](https://github.com/witty-terminal/witty/pull/197)).
  - Bounded Sixel graphics (`DCS q`) alongside Kitty graphics ([PR #199](https://github.com/witty-terminal/witty/pull/199)).
  - Extended `DECDSR`/`XTQMODKEYS`/1049 parity and `oklch()`/`lab()` colors ([#163](https://github.com/witty-terminal/witty/issues/163), [#171](https://github.com/witty-terminal/witty/issues/171), [PR #174](https://github.com/witty-terminal/witty/pull/174)).
- **UX, shell, and workflow:**
  - `window-save-state` persistence and Linux `Ctrl++` font zoom ([PR #188](https://github.com/witty-terminal/witty/pull/188)).
  - Cross-platform Quick Terminal dropdown (Wayland and Windows) and split broadcast input ([PR #192](https://github.com/witty-terminal/witty/pull/192)).
  - Keyboard-driven hints mode and Vi copy-mode scrollback navigation ([PR #193](https://github.com/witty-terminal/witty/pull/193)).
  - Multi-key shortcut continuation hints ([PR #191](https://github.com/witty-terminal/witty/pull/191)).
  - PowerShell (`pwsh`) shell integration and `tmux -CC` control-mode native tab/split sync ([PR #195](https://github.com/witty-terminal/witty/pull/195)).
  - `sw_wayland` paste/OSC 52 confirmation and untrusted-session OSC 52 read policy ([PR #196](https://github.com/witty-terminal/witty/pull/196)).
- **Agents, accessibility, CLI, and packaging:**
  - Official MCP Registry `server.json` (`io.github.witty-terminal/witty-mcp`), `.mcpb` release packaging, and `glama.json` ([PR #180](https://github.com/witty-terminal/witty/pull/180)).
  - Event-driven MCP/IPC diff streaming, screenshot/key/block tools, and asciinema v2/v3 recording ([PR #194](https://github.com/witty-terminal/witty/pull/194)), plus multi-session headless PTY daemon pooling ([PR #127](https://github.com/witty-terminal/witty/pull/127)).
  - Accessibility snapshot engine, AT-SPI2 bridge, and UIA text model ([PR #147](https://github.com/witty-terminal/witty/pull/147)).
  - Reproducible Nix Flake and overlay ([PR #146](https://github.com/witty-terminal/witty/pull/146)), `witty +ssh` and `+show-config` filtering ([PR #175](https://github.com/witty-terminal/witty/pull/175)), `witty +init-config` ([PR #156](https://github.com/witty-terminal/witty/pull/156)), and `xterm-witty` terminfo tmux capabilities ([#148](https://github.com/witty-terminal/witty/issues/148), [PR #151](https://github.com/witty-terminal/witty/pull/151)).

### `0.0.15` (2026-12-30)

[Release notes](https://github.com/witty-terminal/witty/releases/tag/0.0.15)

- DirectWrite font backend with ClearType and DPI helpers on Windows ([PR #132](https://github.com/witty-terminal/witty/pull/132)).
- Unicode grapheme throughput improvements and matching-size page recycling ([PR #133](https://github.com/witty-terminal/witty/pull/133)).
- `RenderState` image placement snapshots and sRGB/Display-P3 premultiplication ([PR #134](https://github.com/witty-terminal/witty/pull/134)).
- Winget/Scoop manifest templates and Windows Explorer context menu ([PR #136](https://github.com/witty-terminal/witty/pull/136)).
- Native Wayland packaging, `wittyclient`, systemd units, license files, and `+show-config` flags ([PR #139](https://github.com/witty-terminal/witty/pull/139)).
- CoreText BMP `u16` fast path and monotonic `SharedGrid.id` invalidation on macOS ([PR #143](https://github.com/witty-terminal/witty/pull/143)).
- KDE Klipper DBus clipboard fallback and shared Windows `IocpAsync` waiter ([PR #142](https://github.com/witty-terminal/witty/pull/142)).

### `0.0.14` (2026-12-30)

[Release notes](https://github.com/witty-terminal/witty/releases/tag/0.0.14)

- Out-of-band memory pool free list (`UntouchedPool`) ([PR #103](https://github.com/witty-terminal/witty/pull/103)).
- GCC `-O3`, `-flto=auto`, and PGO build support alongside Clang PGO ([PR #104](https://github.com/witty-terminal/witty/pull/104)).
- ConPTY VT passthrough negotiation and DWM Mica/Acrylic backdrop on Windows ([PR #124](https://github.com/witty-terminal/witty/pull/124)).
- Linux single-instance multi-window GUI daemon ([PR #126](https://github.com/witty-terminal/witty/pull/126)).
- macOS Metal postprocess pipeline fix ([PR #125](https://github.com/witty-terminal/witty/pull/125)) and `macos-26` arm64 CI runner migration ([PR #131](https://github.com/witty-terminal/witty/pull/131)).

## Active and Next Milestones (`0.0.17` -> `0.1.0` -> `1.0.0`)

Work is organized into five engineering pillars. Milestone assignments reflect current priorities and may shift as issues land.

Already landed on `master` for `0.0.17` (unreleased):
- Regex and case-sensitive scrollback search, scrollbar ticks, and pager file helper ([PR #198](https://github.com/witty-terminal/witty/pull/198)).
- Kitty Notifications (OSC 99), Kitty Clipboard (OSC 5522), Program Status (OSC 7501), `DECRQCRA`/`XTCHECKSUM`, and `scrollback-limit-lines` ([#116](https://github.com/witty-terminal/witty/issues/116), [PR #201](https://github.com/witty-terminal/witty/pull/201)).

### 1. AI Agent Control Plane and Embeddable `libwitty-vt`

- **Target `0.1.0`:** [#203](https://github.com/witty-terminal/witty/issues/203) First-class AI agent control plane (OSC 133 structured execution, TUI snapshots, policy guardrails, sandboxing).
- **Target `0.1.0`:** [#210](https://github.com/witty-terminal/witty/issues/210) Multi-agent activity indicator and jump-to-approval bar for supervising parallel AI agents.
- **Target `0.1.0` -> `1.0.0`:** [#118](https://github.com/witty-terminal/witty/issues/118) Expand `libwitty-vt` C ABI (search, selection, tracked pins, Kitty graphics, `begin`/`end_update`) and publish WASM/Rust/Python/Node bindings.
- **Target `0.1.0` -> `1.0.0`:** [#211](https://github.com/witty-terminal/witty/issues/211) Implement runtime exports for expanded C11 ABI and publish WASM, Rust, Python, and Node SDKs.

### 2. Rendering and Wayland/GPU Supremacy

- **Target `0.0.17` -> `0.1.0`:** [#170](https://github.com/witty-terminal/witty/issues/170) Complete optional Linux Vulkan GPU backend with dynamic OpenGL 4.3 and `wl_shm` fallback (foundation shipped in `0.0.16`).
- **Target `0.1.0`:** [#204](https://github.com/witty-terminal/witty/issues/204) Dual-source LCD subpixel blending, linear gamma compositing, and crisp vector glyphs at fractional scales.
- **Target `0.1.0`:** [#205](https://github.com/witty-terminal/witty/issues/205) Zero-copy DMABUF presentation and `linux-drm-syncobj-v1` explicit sync on Wayland.
- **Target `1.0.0`:** [#215](https://github.com/witty-terminal/witty/issues/215) End-to-end wide-gamut Display-P3 and HDR 10-bit color pipeline.

### 3. Ultra-Low Memory, Startup, and SIMD Throughput

- **Target `0.0.17`:** [#120](https://github.com/witty-terminal/witty/issues/120) Stash scrollback during interactive drag resize to eliminate reflow stutter.
- **Target `0.1.0`:** [#206](https://github.com/witty-terminal/witty/issues/206) Drive idle RSS below 15 MiB and cold first-frame startup below 25 ms across all platforms.
- **Target `0.1.0` -> `1.0.0`:** [#216](https://github.com/witty-terminal/witty/issues/216) Unify AVX2 / AVX-512 / NEON SIMD fast paths across VT parsing, UTF-8 decoding, and grapheme width.

### 4. Power-User UX, Multiplexing, and Protocols

- **Landed on `master` (for `0.0.17`):** [#116](https://github.com/witty-terminal/witty/issues/116) Kitty Notifications (OSC 99), Kitty Clipboard (OSC 5522), Program Status (OSC 7501), `DECRQCRA`, and `scrollback-limit-lines` (closed by [PR #201](https://github.com/witty-terminal/witty/pull/201)).
- **Target `0.0.17` -> `0.1.0`:** [#208](https://github.com/witty-terminal/witty/issues/208) OSC 133 semantic command blocks, prompt jump, output copy/rerun, and clickable compiler errors.
- **Target `0.1.0`:** [#209](https://github.com/witty-terminal/witty/issues/209) Fuzzy Command Palette with live theme/font preview and declarative workspace layout profiles.
- **Target `0.1.0`:** [#214](https://github.com/witty-terminal/witty/issues/214) Stable scriptable remote control CLI (`witty @ ...`) for window, tab, split, theme, and session orchestration.
- **Target `0.1.0` -> `1.0.0`:** [#207](https://github.com/witty-terminal/witty/issues/207) Built-in session persistence, detach/reattach workspaces, and remote SSH multiplexing (`witty +mux`).
- **Target `1.0.0`:** [#217](https://github.com/witty-terminal/witty/issues/217) Complete native IME composition, dead-keys, and multi-script shaping across Wayland, X11, Windows, and macOS.

### 5. Security, Official Distro Packaging, and Ecosystem Adoption

- **Target `0.0.17` -> `0.1.0`:** [#212](https://github.com/witty-terminal/witty/issues/212) OpenSSF Scorecard >= 8.5, continuous VT/graphics fuzzing, and strict SSH/container trust zones.
- **Target `0.1.0` -> `1.0.0`:** [#213](https://github.com/witty-terminal/witty/issues/213) Graduate Witty into official Linux distro repositories and universal registries (Arch `[extra]`, `nixpkgs`, COPR, OBS, APT, Flathub, Homebrew Core).
- **Ongoing:** [#202](https://github.com/witty-terminal/witty/issues/202) Ecosystem adoption and upstream integrations tracker.

## How to Contribute

1. Browse the [Witty Roadmap project board](https://github.com/orgs/witty-terminal/projects/1) or pick an open issue above.
2. Read the [organization contributing guide](https://github.com/witty-terminal/.github/blob/main/CONTRIBUTING.md) and [engineering standards](https://github.com/witty-terminal/.github/blob/main/ENGINEERING_STANDARDS.md).
3. Comment on the issue before starting large architectural changes so work stays coordinated.
4. Keep PRs focused, include targeted tests or reproducible benchmark/render evidence, and note platform coverage honestly.

For security reports, see [SECURITY.md](https://github.com/witty-terminal/.github/blob/main/SECURITY.md).
