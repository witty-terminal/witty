"""Capture one PTY trace per workload. Keep traces private (process listings)."""
import fcntl
import os
from pathlib import Path
import pty
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
DOWN, UP = b'\x1b[B', b'\x1b[A'
SOURCE = str(ROOT / 'terminal' / 'terminal.v')


def read_update(fd, first=False):
    chunks = []
    while select.select([fd], [], [], (0.45 if first else 0.05) if chunks else 4)[0]:
        data = os.read(fd, 65536)
        if not data:
            raise RuntimeError('PTY closed early')
        chunks.append(data)
    if not chunks:
        raise RuntimeError('no redraw')
    return b''.join(chunks)


def capture(path, command, down, up):
    path.mkdir(mode=0o700)
    with tempfile.TemporaryDirectory() as home:
        pid, fd = pty.fork()
        if pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', 55, 214, 0, 0))
            os.environ.update(TERM='xterm-256color', COLORTERM='truecolor',
                              LC_ALL='en_US.UTF-8', HOME=home, XDG_CONFIG_HOME=home)
            for key in ('TERM_PROGRAM', 'TERM_PROGRAM_VERSION', 'VIMINIT', 'LESS', 'LESSOPEN'):
                os.environ.pop(key, None)
            os.execvp(command[0], command)
        try:
            (path / 'start').write_bytes(read_update(fd, True))
            frames = []
            for i, key in enumerate([down] * 8 + [up] * 8):
                os.write(fd, key)
                frame = read_update(fd)
                frames.append(frame)
                (path / f'{i:02}').write_bytes(frame)
            print(path.name, len(set(frames)), 'distinct frames, bytes:', *map(len, frames))
            if len(set(frames)) < 2:
                raise RuntimeError('no frame variation')
        finally:
            os.close(fd)
            os.kill(pid, signal.SIGTERM)
            os.waitpid(pid, 0)


if __name__ == '__main__':
    out = Path(sys.argv[1]).resolve()
    out.mkdir(mode=0o700, exist_ok=True)
    subprocess.run(['cc', '-O0', str(HERE / 'demo.c'), '-o', str(out / 'demo')], check=True)
    for app, (cmd, down, up) in {
        'r2': (['r2', '-N', '-e', 'scr.color=3', '-c', 's main;af;VV', str(out / 'demo')],
               b'\x1b[<65;72;23M', b'\x1b[<64;72;23M'),
        'nvim': (['nvim', '--clean', '-n', '-i', 'NONE', '-R', SOURCE], b'\x06', b'\x02'),
        'vim': (['vim', '-Nu', 'NONE', '-n', '-i', 'NONE', '-R', '-c', 'syntax on', SOURCE],
                b'\x06', b'\x02'),
        'less': (['less', '-N', SOURCE], b' ', b'b'),
        'htop': (['htop', '--readonly', '-d', '100'], b'\x1bOB', b'\x1bOA'),
        'btop': (['btop', '-u', '10000'], DOWN, UP),
    }.items():
        if len(sys.argv) == 2 or app in sys.argv[2:]:
            capture(out / app, cmd, down, up)
