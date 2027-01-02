#!/usr/bin/env python3
"""Automated Terminal Compatibility Matrix Probe for Witty Terminal (M2.3).

Executes real local tools and PTY sessions (terminfo/tic/infocmp, bash, zsh,
optional fish/elvish/nu, tmux -C, nvim, vim, less, optional htop) without
mocking or fabricating results. Any uninstalled optional tool is explicitly
classified as SKIPPED.
"""

from __future__ import annotations

import errno
import fcntl
import json
import os
import pty
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import List, Optional


REPO_ROOT = Path(__file__).resolve().parent.parent


@dataclass
class ProbeResult:
    category: str
    name: str
    status: str  # PASS | FAIL | SKIPPED
    detail: str
    duration_ms: float


def run_cmd(cmd: List[str], env: Optional[dict] = None, timeout: float = 10.0, cwd: Optional[Path] = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd,
        cwd=str(cwd or REPO_ROOT),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )


def run_pty(
    cmd: List[str],
    env: dict,
    input_events: List[tuple[float, bytes]],
    timeout: float = 6.0,
    cwd: Optional[Path] = None,
) -> tuple[int, bytes]:
    """Spawn cmd attached to a real Linux PTY, send scripted bytes, return (rc, output)."""
    master_fd, slave_fd = pty.openpty()
    fcntl.ioctl(slave_fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
    proc = subprocess.Popen(
        cmd,
        cwd=str(cwd or REPO_ROOT),
        env=env,
        stdin=slave_fd,
        stdout=slave_fd,
        stderr=slave_fd,
        start_new_session=True,
        close_fds=True,
    )
    os.close(slave_fd)

    output = bytearray()
    start = time.monotonic()
    next_idx = 0

    try:
        while True:
            now = time.monotonic()
            elapsed = now - start
            while next_idx < len(input_events) and elapsed >= input_events[next_idx][0]:
                try:
                    os.write(master_fd, input_events[next_idx][1])
                except OSError:
                    break
                next_idx += 1

            if elapsed >= timeout:
                proc.kill()
                break

            wait_for = 0.05
            if next_idx < len(input_events):
                wait_for = max(0.01, min(0.1, input_events[next_idx][0] - elapsed))

            rlist, _, _ = select.select([master_fd], [], [], wait_for)
            if master_fd in rlist:
                try:
                    chunk = os.read(master_fd, 65536)
                    if not chunk:
                        break
                    output.extend(chunk)
                except OSError as exc:
                    if exc.errno == errno.EIO:
                        break
                    raise

            if proc.poll() is not None:
                # Drain trailing PTY output after process exits.
                while True:
                    rlist, _, _ = select.select([master_fd], [], [], 0.02)
                    if master_fd not in rlist:
                        break
                    try:
                        chunk = os.read(master_fd, 65536)
                        if not chunk:
                            break
                        output.extend(chunk)
                    except OSError:
                        break
                break
    finally:
        try:
            os.close(master_fd)
        except OSError:
            pass

    rc = proc.wait(timeout=2.0)
    return rc, bytes(output)


def probe_terminfo(tmp_dir: Path) -> tuple[List[ProbeResult], Optional[Path]]:
    results: List[ProbeResult] = []
    t0 = time.monotonic()
    ti_dir = tmp_dir / "terminfo"
    ti_dir.mkdir(parents=True, exist_ok=True)
    ti_src = tmp_dir / "witty.ti"
    emit_v = tmp_dir / "emit_terminfo.v"
    emit_v.write_text("import terminfo\nfn main() {\n\tprint(terminfo.witty.encode())\n}\n")

    v_bin = shutil.which("v")
    tic_bin = shutil.which("tic")
    infocmp_bin = shutil.which("infocmp")
    if not v_bin or not tic_bin or not infocmp_bin:
        results.append(
            ProbeResult(
                category="terminfo",
                name="xterm-witty tic/infocmp",
                status="SKIPPED",
                detail=f"missing tool(s): v={v_bin} tic={tic_bin} infocmp={infocmp_bin}",
                duration_ms=(time.monotonic() - t0) * 1000.0,
            )
        )
        return results, None

    emit_res = run_cmd([v_bin, "-b", "c", "-cc", "clang", "-path", f"@vlib|{REPO_ROOT}|@vmodules", "run", str(emit_v)], timeout=20.0)
    if emit_res.returncode != 0 or not emit_res.stdout.startswith("xterm-witty|witty|Witty,"):
        results.append(
            ProbeResult(
                category="terminfo",
                name="xterm-witty encode",
                status="FAIL",
                detail=f"rc={emit_res.returncode} stderr={emit_res.stderr[:240]}",
                duration_ms=(time.monotonic() - t0) * 1000.0,
            )
        )
        return results, None

    ti_src.write_text(emit_res.stdout)
    tic_check = run_cmd([tic_bin, "-c", "-x", str(ti_src)])
    tic_compile = run_cmd([tic_bin, "-x", "-o", str(ti_dir), str(ti_src)])
    env = os.environ.copy()
    env["TERMINFO"] = str(ti_dir)
    info_res = run_cmd([infocmp_bin, "-x", "xterm-witty"], env=env)
    required_caps = ["Tc", "Su", "fullkbd", "Sync=", "Smulx=", "Setulc=", "Ms=", "BE=", "BD=", "smcup=", "rmcup=", "XM=", "xm="]
    missing = [cap for cap in required_caps if cap not in info_res.stdout]

    ok = tic_check.returncode == 0 and tic_compile.returncode == 0 and info_res.returncode == 0 and not missing
    results.append(
        ProbeResult(
            category="terminfo",
            name="xterm-witty tic/infocmp",
            status="PASS" if ok else "FAIL",
            detail="compiled & verified Tc/Su/fullkbd/Sync/Smulx/Setulc/Ms/BE/BD/smcup/rmcup/XM/xm"
            if ok
            else f"check={tic_check.returncode} compile={tic_compile.returncode} infocmp={info_res.returncode} missing={missing}",
            duration_ms=(time.monotonic() - t0) * 1000.0,
        )
    )
    return results, (ti_dir if ok else None)


def probe_bash(tmp_dir: Path) -> List[ProbeResult]:
    results: List[ProbeResult] = []
    bash_bin = shutil.which("bash")
    if not bash_bin:
        return [ProbeResult("shell", "bash integration", "SKIPPED", "bash not installed", 0.0)]

    t0 = time.monotonic()
    syntax = run_cmd(
        [
            bash_bin,
            "-n",
            str(REPO_ROOT / "shell-integration/bash/witty.bash"),
            str(REPO_ROOT / "shell-integration/bash/bash-preexec.sh"),
        ]
    )
    results.append(
        ProbeResult(
            category="shell",
            name="bash -n syntax",
            status="PASS" if syntax.returncode == 0 else "FAIL",
            detail="witty.bash + bash-preexec.sh" if syntax.returncode == 0 else syntax.stderr[:240],
            duration_ms=(time.monotonic() - t0) * 1000.0,
        )
    )

    for var_name in ("WITTY_RESOURCES_DIR", "GHOSTTY_RESOURCES_DIR"):
        t1 = time.monotonic()
        home_dir = tmp_dir / f"bash_home_{var_name}"
        home_dir.mkdir(parents=True, exist_ok=True)
        rcfile = home_dir / ".bashrc"
        rcfile.write_text(
            f'export PS1="$ "\n'
            f'if [ -n "${{{var_name}:-}}" ]; then\n'
            f'  builtin source "${{{var_name}}}/shell-integration/bash/witty.bash"\n'
            f'fi\n'
        )
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "HOME": str(home_dir),
            "TERM": "xterm-256color",
            var_name: str(REPO_ROOT),
            "WITTY_SHELL_FEATURES": "cursor,title" if var_name == "WITTY_RESOURCES_DIR" else "",
            "GHOSTTY_SHELL_FEATURES": "cursor,title" if var_name == "GHOSTTY_RESOURCES_DIR" else "",
        }
        rc, out = run_pty(
            [bash_bin, "--rcfile", str(rcfile), "-i"],
            env=env,
            input_events=[
                (0.25, b"echo WITTY_BASH_PROBE_OK\n"),
                (0.65, b"exit 0\n"),
            ],
            timeout=4.0,
            cwd=home_dir,
        )
        has_a = b"\x1b]133;A;" in out
        has_b = b"\x1b]133;B\x07" in out
        has_c = b"\x1b]133;C;\x07" in out
        has_d = b"\x1b]133;D;0;" in out
        has_osc7 = b"\x1b]7;kitty-shell-cwd://" in out
        has_echo = b"WITTY_BASH_PROBE_OK" in out
        ok = rc == 0 and has_a and has_b and has_c and has_d and has_osc7 and has_echo
        results.append(
            ProbeResult(
                category="shell",
                name=f"bash PTY ({var_name})",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} A={has_a} B={has_b} C={has_c} D={has_d} OSC7={has_osc7}",
                duration_ms=(time.monotonic() - t1) * 1000.0,
            )
        )
    return results


def probe_zsh(tmp_dir: Path) -> List[ProbeResult]:
    results: List[ProbeResult] = []
    zsh_bin = shutil.which("zsh")
    if not zsh_bin:
        return [ProbeResult("shell", "zsh integration", "SKIPPED", "zsh not installed", 0.0)]

    t0 = time.monotonic()
    syntax = run_cmd(
        [
            zsh_bin,
            "-n",
            str(REPO_ROOT / "shell-integration/zsh/witty-integration"),
            str(REPO_ROOT / "shell-integration/zsh/.zshenv"),
        ]
    )
    results.append(
        ProbeResult(
            category="shell",
            name="zsh -n syntax",
            status="PASS" if syntax.returncode == 0 else "FAIL",
            detail="witty-integration + .zshenv" if syntax.returncode == 0 else syntax.stderr[:240],
            duration_ms=(time.monotonic() - t0) * 1000.0,
        )
    )

    for zdot_var in ("WITTY_ZSH_ZDOTDIR", "GHOSTTY_ZSH_ZDOTDIR"):
        t1 = time.monotonic()
        user_zdot = tmp_dir / f"zsh_user_{zdot_var}"
        user_zdot.mkdir(parents=True, exist_ok=True)
        (user_zdot / ".zshrc").write_text('PS1="%# "\n')
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "HOME": str(user_zdot),
            "TERM": "xterm-256color",
            "ZDOTDIR": str(REPO_ROOT / "shell-integration/zsh"),
            zdot_var: str(user_zdot),
            "WITTY_SHELL_FEATURES": "cursor,title" if zdot_var == "WITTY_ZSH_ZDOTDIR" else "",
            "GHOSTTY_SHELL_FEATURES": "cursor,title" if zdot_var == "GHOSTTY_ZSH_ZDOTDIR" else "",
        }
        rc, out = run_pty(
            [zsh_bin, "-i"],
            env=env,
            input_events=[
                (0.25, b"echo WITTY_ZSH_ZDOT=$ZDOTDIR\n"),
                (0.65, b"exit 0\n"),
            ],
            timeout=4.0,
            cwd=user_zdot,
        )
        has_a = b"\x1b]133;A;" in out
        has_b = b"\x1b]133;B\x07" in out
        has_c = b"\x1b]133;C\x07" in out
        has_d = b"\x1b]133;D;0\x07" in out
        has_osc7 = b"\x1b]7;kitty-shell-cwd://" in out
        has_zdot = f"WITTY_ZSH_ZDOT={user_zdot}".encode() in out
        ok = rc == 0 and has_a and has_b and has_c and has_d and has_osc7 and has_zdot
        results.append(
            ProbeResult(
                category="shell",
                name=f"zsh PTY ({zdot_var})",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} A={has_a} B={has_b} C={has_c} D={has_d} OSC7={has_osc7} zdot={has_zdot}",
                duration_ms=(time.monotonic() - t1) * 1000.0,
            )
        )
    return results


def probe_optional_shells() -> List[ProbeResult]:
    results: List[ProbeResult] = []
    optional = [
        ("fish", REPO_ROOT / "shell-integration/fish/vendor_conf.d/witty-shell-integration.fish", ["--no-execute"]),
        ("elvish", REPO_ROOT / "shell-integration/elvish/lib/witty-integration.elv", ["-compileonly"]),
        ("nu", REPO_ROOT / "shell-integration/nushell/vendor/autoload/witty.nu", ["--ide-check", "10"]),
    ]
    for exe, script_path, check_args in optional:
        t0 = time.monotonic()
        bin_path = shutil.which(exe)
        if not bin_path:
            results.append(
                ProbeResult(
                    category="shell",
                    name=f"{exe} integration",
                    status="SKIPPED",
                    detail=f"{exe} binary not installed on host",
                    duration_ms=(time.monotonic() - t0) * 1000.0,
                )
            )
            continue
        res = run_cmd([bin_path, *check_args, str(script_path)])
        results.append(
            ProbeResult(
                category="shell",
                name=f"{exe} syntax",
                status="PASS" if res.returncode == 0 else "FAIL",
                detail=str(script_path.relative_to(REPO_ROOT)) if res.returncode == 0 else res.stderr[:240],
                duration_ms=(time.monotonic() - t0) * 1000.0,
            )
        )
    return results


def probe_tmux() -> ProbeResult:
    t0 = time.monotonic()
    tmux_bin = shutil.which("tmux")
    if not tmux_bin:
        return ProbeResult("tui", "tmux control mode (-C)", "SKIPPED", "tmux not installed", 0.0)

    sock_name = f"witty_compat_{os.getpid()}"
    env = os.environ.copy()
    env["TERM"] = "xterm-256color"
    rc, out = run_pty(
        [tmux_bin, "-L", sock_name, "-f", "/dev/null", "-C", "new-session", "cat"],
        env=env,
        input_events=[
            (0.25, b"list-windows\n"),
            (0.55, b"kill-server\n"),
        ],
        timeout=5.0,
    )
    run_cmd([tmux_bin, "-L", sock_name, "kill-server"])
    has_begin = b"%begin " in out
    has_end = b"%end " in out
    ok = has_begin and has_end
    return ProbeResult(
        category="tui",
        name="tmux control mode (-C)",
        status="PASS" if ok else "FAIL",
        detail=f"rc={rc} begin={has_begin} end={has_end}",
        duration_ms=(time.monotonic() - t0) * 1000.0,
    )


def probe_tui_apps(ti_dir: Optional[Path]) -> List[ProbeResult]:
    results: List[ProbeResult] = []
    base_env = os.environ.copy()
    base_env["TERM"] = "xterm-witty" if ti_dir else "xterm-256color"
    if ti_dir:
        base_env["TERMINFO"] = str(ti_dir)

    # Neovim PTY alt-screen + bracketed paste check
    t0 = time.monotonic()
    nvim_bin = shutil.which("nvim")
    if not nvim_bin:
        results.append(ProbeResult("tui", "nvim (TERM=xterm-witty)", "SKIPPED", "nvim not installed", 0.0))
    else:
        rc, out = run_pty(
            [nvim_bin, "--clean", "-u", "NONE"],
            env=base_env,
            input_events=[(0.35, b":qa!\r")],
            timeout=5.0,
        )
        has_smcup = b"\x1b[?1049h" in out
        has_rmcup = b"\x1b[?1049l" in out
        has_paste = b"\x1b[?2004h" in out
        ok = rc == 0 and has_smcup and has_rmcup
        results.append(
            ProbeResult(
                category="tui",
                name="nvim (TERM=xterm-witty)",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} smcup={has_smcup} rmcup={has_rmcup} paste={has_paste}",
                duration_ms=(time.monotonic() - t0) * 1000.0,
            )
        )

    # Vim PTY alt-screen check
    t1 = time.monotonic()
    vim_bin = shutil.which("vim")
    if not vim_bin:
        results.append(ProbeResult("tui", "vim (TERM=xterm-witty)", "SKIPPED", "vim not installed", 0.0))
    else:
        rc, out = run_pty(
            [vim_bin, "--clean", "-u", "NONE", "-N"],
            env=base_env,
            input_events=[(0.35, b":qa!\r")],
            timeout=5.0,
        )
        has_smcup = b"\x1b[?1049h" in out
        has_rmcup = b"\x1b[?1049l" in out
        ok = rc == 0 and has_smcup and has_rmcup
        results.append(
            ProbeResult(
                category="tui",
                name="vim (TERM=xterm-witty)",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} smcup={has_smcup} rmcup={has_rmcup}",
                duration_ms=(time.monotonic() - t1) * 1000.0,
            )
        )

    # less PTY alt-screen check
    t2 = time.monotonic()
    less_bin = shutil.which("less")
    if not less_bin:
        results.append(ProbeResult("tui", "less (TERM=xterm-witty)", "SKIPPED", "less not installed", 0.0))
    else:
        rc, out = run_pty(
            [less_bin, str(REPO_ROOT / "shell-integration/README.md")],
            env=base_env,
            input_events=[(0.25, b"q")],
            timeout=4.0,
        )
        has_smcup = b"\x1b[?1049h" in out
        has_rmcup = b"\x1b[?1049l" in out
        ok = rc == 0 and has_smcup and has_rmcup
        results.append(
            ProbeResult(
                category="tui",
                name="less (TERM=xterm-witty)",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} smcup={has_smcup} rmcup={has_rmcup}",
                duration_ms=(time.monotonic() - t2) * 1000.0,
            )
        )

    # htop PTY alt-screen check
    t3 = time.monotonic()
    htop_bin = shutil.which("htop")
    if not htop_bin:
        results.append(ProbeResult("tui", "htop (TERM=xterm-witty)", "SKIPPED", "htop not installed", 0.0))
    else:
        rc, out = run_pty(
            [htop_bin],
            env=base_env,
            input_events=[(0.4, b"q")],
            timeout=4.0,
        )
        has_smcup = b"\x1b[?1049h" in out
        has_rmcup = b"\x1b[?1049l" in out
        ok = rc == 0 and has_smcup and has_rmcup
        results.append(
            ProbeResult(
                category="tui",
                name="htop (TERM=xterm-witty)",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} smcup={has_smcup} rmcup={has_rmcup}",
                duration_ms=(time.monotonic() - t3) * 1000.0,
            )
        )

    # btop PTY alt-screen check
    t4 = time.monotonic()
    btop_bin = shutil.which("btop")
    if not btop_bin:
        results.append(ProbeResult("tui", "btop (TERM=xterm-witty)", "SKIPPED", "btop not installed", 0.0))
    else:
        btop_env = dict(base_env)
        btop_env.setdefault("LC_ALL", "C.UTF-8")
        rc, out = run_pty(
            [btop_bin],
            env=btop_env,
            input_events=[(0.6, b"q")],
            timeout=5.0,
        )
        has_smcup = b"\x1b[?1049h" in out
        has_rmcup = b"\x1b[?1049l" in out
        ok = rc == 0 and has_smcup and has_rmcup
        results.append(
            ProbeResult(
                category="tui",
                name="btop (TERM=xterm-witty)",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} smcup={has_smcup} rmcup={has_rmcup}",
                duration_ms=(time.monotonic() - t4) * 1000.0,
            )
        )

    # git paged output PTY check (uses less pager + ANSI color under TERM=xterm-witty)
    t5 = time.monotonic()
    git_bin = shutil.which("git")
    if not git_bin:
        results.append(ProbeResult("cli", "git pager PTY", "SKIPPED", "git not installed", 0.0))
    else:
        git_env = dict(base_env)
        git_env["GIT_PAGER"] = "less -FRX"
        rc, out = run_pty(
            [git_bin, "-c", "color.ui=always", "log", "-n", "1", "--oneline"],
            env=git_env,
            input_events=[(0.25, b"q")],
            timeout=4.0,
        )
        has_ansi = b"\x1b[" in out and len(out.strip()) > 0
        ok = rc == 0 and has_ansi
        results.append(
            ProbeResult(
                category="cli",
                name="git pager PTY",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} ansi={has_ansi} bytes={len(out)}",
                duration_ms=(time.monotonic() - t5) * 1000.0,
            )
        )

    # python3 interactive REPL PTY check
    t6 = time.monotonic()
    py_bin = shutil.which("python3")
    if not py_bin:
        results.append(ProbeResult("cli", "python3 REPL PTY", "SKIPPED", "python3 not installed", 0.0))
    else:
        rc, out = run_pty(
            [py_bin, "-q", "-i"],
            env=base_env,
            input_events=[
                (0.25, b"print('WITTY_PY_REPL_OK')\n"),
                (0.55, b"exit(0)\n"),
            ],
            timeout=4.0,
        )
        has_marker = b"WITTY_PY_REPL_OK" in out
        ok = rc == 0 and has_marker
        results.append(
            ProbeResult(
                category="cli",
                name="python3 REPL PTY",
                status="PASS" if ok else "FAIL",
                detail=f"rc={rc} marker={has_marker}",
                duration_ms=(time.monotonic() - t6) * 1000.0,
            )
        )

    return results


def main() -> int:
    results: List[ProbeResult] = []
    with tempfile.TemporaryDirectory(prefix="witty-compat-matrix-") as td:
        tmp_dir = Path(td)
        ti_results, ti_dir = probe_terminfo(tmp_dir)
        results.extend(ti_results)
        results.extend(probe_bash(tmp_dir))
        results.extend(probe_zsh(tmp_dir))
        results.extend(probe_optional_shells())
        results.append(probe_tmux())
        results.extend(probe_tui_apps(ti_dir))

    if "--json" in sys.argv:
        print(json.dumps([asdict(r) for r in results], indent=2))
    else:
        print("| Category | Check | Status | Duration (ms) | Detail |")
        print("|---|---|---|---|---|")
        for r in results:
            print(f"| {r.category} | {r.name} | {r.status} | {r.duration_ms:.1f} | {r.detail} |")

    failures = [r for r in results if r.status == "FAIL"]
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
