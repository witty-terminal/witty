"""Exercise the Windows desktop and libwitty-vt builds outside the checkout on an x64 CI runner."""

import ctypes
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import zipfile


def verify_vt_package(vt_root: Path) -> None:
    """Verify libwitty-vt headers, pkg-config metadata, and exported C-ABI symbols."""
    header = vt_root / "include/witty/vt.h"
    pc_file = vt_root / "share/pkgconfig/libwitty-vt.pc"
    vt_dll = vt_root / "lib/libwitty-vt.dll"
    for required in (header, pc_file, vt_dll):
        if not required.is_file():
            raise RuntimeError(f"Missing packaged libwitty-vt artifact: {required}")

    if os.name != "nt":
        return
    lib = ctypes.WinDLL(str(vt_dll))
    abi_fn = lib.witty_vt_abi_version
    abi_fn.restype = ctypes.c_uint32
    if abi_fn() != 0x00010000:
        raise RuntimeError(f"Unexpected witty_vt_abi_version(): {abi_fn():#x}")

    ver_fn = lib.witty_vt_version_string
    ver_fn.restype = ctypes.c_char_p
    if not ver_fn():
        raise RuntimeError("witty_vt_version_string() returned empty string")

    paste_fn = lib.witty_paste_is_safe
    paste_fn.argtypes = [ctypes.c_char_p, ctypes.c_size_t]
    paste_fn.restype = ctypes.c_bool
    if not paste_fn(b"echo ok", 7) or paste_fn(b"echo\nbad", 8):
        raise RuntimeError("witty_paste_is_safe() failed sanity check")


with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as temp:
    root = Path(temp)
    install = root.parent / "witty"
    if os.environ.get("RELEASE_TAG"):
        with zipfile.ZipFile(root.parent / "witty-windows-x86_64.zip") as archive:
            archive.extractall(root)
        vt_extract = root / "vt-pkg"
        vt_extract.mkdir()
        with zipfile.ZipFile(root.parent / "witty-vt-windows-x86_64.zip") as vt_archive:
            vt_archive.extractall(vt_extract)
        verify_vt_package(vt_extract)
    else:
        shutil.copytree(install, root / "witty")
    verify_vt_package(root / "witty")
    exe = root / "witty/bin/witty.exe"
    # The hosted runner lacks hardware OpenGL. Keep Mesa out of the release.
    for dll in ("opengl32.dll", "libgallium_wgl.dll"):
        shutil.copy(root.parent / "witty-mesa/x64" / dll, exe.parent)
    env = dict(os.environ, GALLIUM_DRIVER="llvmpipe")
    env.pop("SHELL", None)
    ver_result = subprocess.run(
        [exe, "--version"], cwd=root, env=env, capture_output=True, text=True, timeout=30
    )
    if ver_result.returncode != 0 or "app runtime" not in ver_result.stdout:
        raise RuntimeError(
            f"witty.exe --version failed outside checkout ({ver_result.returncode}): "
            f"{ver_result.stdout}\n{ver_result.stderr}"
        )
    work = root / "shell directory"
    work.mkdir()
    (work / "probe.cmd").write_text("@echo ready>started.txt\n", encoding="ascii")
    image = root / "terminal.png"
    result = subprocess.run(
        [exe, f"--screenshot={image}", f"--working-directory={work}",
         "-e", env["COMSPEC"], "/d", "/k", "probe.cmd"],
        cwd=root, env=env, capture_output=True, timeout=45,
    )
    if result.returncode:
        print(result.stderr.decode(errors="replace"))
        result.check_returncode()
    if (work / "started.txt").read_bytes().strip() != b"ready":
        raise RuntimeError("Shell did not start in the requested working directory")
    if not image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
        raise RuntimeError("Witty did not render a terminal screenshot")

    # Typed input reaches the shell through the same ConPTY write path as
    # keystrokes. The \r is a config string escape that presses Enter.
    typed = work / "typed.txt"
    log = root / "input.log"
    with open(log, "wb") as stderr, subprocess.Popen(
        [exe, f"--working-directory={work}", "--input=raw:echo typed>typed.txt\\r",
         "-e", env["COMSPEC"], "/d", "/q"],
        cwd=root, env=env, stdout=stderr, stderr=stderr,
    ) as app:
        try:
            for _ in range(60):
                if typed.exists() and typed.read_bytes().strip() == b"typed":
                    break
                if app.poll() is not None:
                    break
                time.sleep(0.5)
        finally:
            subprocess.run(["taskkill", "/PID", str(app.pid), "/T", "/F"],
                           capture_output=True, timeout=15)
    if not typed.exists() or typed.read_bytes().strip() != b"typed":
        print(log.read_text(errors="replace"))
        raise RuntimeError("Typed input did not reach the shell")

    # Explorer starts the GUI without arguments or an attached console.
    with subprocess.Popen([exe], cwd=exe.parent, env=env,
                          creationflags=subprocess.DETACHED_PROCESS) as app:
        try:
            status = app.wait(timeout=5)
        except subprocess.TimeoutExpired:
            # The child shell can keep the extracted bin directory open.
            subprocess.run(["taskkill", "/PID", str(app.pid), "/T", "/F"],
                           check=True, timeout=15)
        else:
            raise RuntimeError(f"Default terminal closed during startup ({status})")
