"""Replay captured PTY updates in macOS GUI terminals and record cursor replies."""
import hashlib
import json
import os
from pathlib import Path
import re
import select
import statistics
import subprocess
import sys
import termios
import time
import tty

CLOCK = time.perf_counter_ns
QUERY = b'\x1b[6n'
APPS = 'r2 nvim vim less htop btop'.split()


def cpu(pid):
    stamp = subprocess.check_output(['ps', '-p', pid, '-o', 'time='], text=True)
    minutes, seconds = stamp.split(':')
    return 60 * int(minutes) + float(seconds)


def write(data):
    while data:
        data = data[os.write(1, data):]


def reply():
    data = b''
    while not re.search(rb'\x1b\[\d+;\d+R$', data):
        if not select.select([0], [], [], 4)[0]:
            raise TimeoutError('Missing cursor position')
        part = os.read(0, 4096)
        if not part:
            raise EOFError('Terminal closed before cursor reply')
        data += part
    return data.rsplit(b'\x1b[', 1)[1].decode()


def sleep_until(ns):
    remaining = (ns - CLOCK()) / 1e9
    if remaining > 0:
        time.sleep(remaining)


def measure(trace, pid):
    frames = [(trace / f'{i:02}').read_bytes() for i in range(16)]
    startup = (trace / 'start').read_bytes()
    write(startup)
    time.sleep(.35)
    termios.tcflush(0, termios.TCIFLUSH)
    for frame in frames:
        write(frame + QUERY)
        reply()
        time.sleep(.016)
    queries = [frame + QUERY for frame in frames]
    samples, cursors = [], []
    t0 = CLOCK()
    for i in range(96):
        sleep_until(t0 + i * 10**9 // 60)
        start = CLOCK()
        write(queries[i % 16])
        cursors.append(reply())
        samples.append((CLOCK() - start) / 1000)
    time.sleep(.1)
    cpu0 = cpu(pid)
    t0 = CLOCK()
    for i in range(192):
        sleep_until(t0 + i * 10**9 // 60)
        write(frames[i % 16])
    write(QUERY)
    if reply() != cursors[-1]:
        raise ValueError('Paced replay ended at a different cursor position')
    sleep_until(t0 + 3200000000)
    paced = (CLOCK() - t0) / 1e9
    cpu_ms = (cpu(pid) - cpu0) * 1000 / 192
    t0 = CLOCK()
    for i in range(1024):
        write(frames[i % 16])
    write(QUERY)
    if reply() != cursors[-1]:
        raise ValueError('Burst replay ended at a different cursor position')
    burst = 1024 * 1e9 / (CLOCK() - t0)
    return dict(samples_us=samples, cpu_ms=cpu_ms, paced_s=paced, burst_hz=burst,
                cursors=cursors, sha256=hashlib.sha256(startup + b''.join(frames)).hexdigest(),
                bytes_per_cycle=sum(map(len, frames)))


def child(out, traces, workloads):
    old = termios.tcgetattr(0)
    try:
        tty.setraw(0)
        time.sleep(.7)
        if os.get_terminal_size() != (214, 55):
            raise ValueError(f'Unexpected terminal size {os.get_terminal_size()}')
        pid = out.with_suffix('.pid').read_text().strip()
        data = {}
        for app in workloads:
            write(b'\x1b[?1049l\x1bc')
            if app == 'live-r2':
                from live_r2 import measure_live
                data[app] = measure_live(traces / 'demo', pid)
            else:
                data[app] = measure(traces / app, pid)
        out.with_suffix('.tmp').write_text(json.dumps(data))
        out.with_suffix('.tmp').replace(out)
    except Exception:
        import traceback
        out.with_suffix('.error').write_text(traceback.format_exc())
        raise
    finally:
        termios.tcsetattr(0, termios.TCSANOW, old)


def main(traces, folder, rounds, terminals):
    labels = [Path(t).resolve().parents[2].stem for t in terminals]
    if not labels or len(labels) != len(set(labels)) or rounds < 1:
        raise ValueError('Use distinct app bundle names and at least one round')
    folder.mkdir(parents=True)
    workloads = os.getenv('WORKLOADS', ' '.join(APPS)).split()
    for i in range(rounds):
        for terminal in terminals:
            exe = Path(terminal).resolve()
            out = folder / f'{i}-{exe.parents[2].stem}.json'
            args = [str(exe), '--config-default-files=false', '--shell-integration=none',
                    '--window-width=214', '--window-height=55', '--font-size=10']
            if exe.name == 'ghostty':
                args.extend(['--quit-after-last-window-closed=true', '--window-save-state=never'])
            args.extend(['-e', sys.executable, str(Path(__file__).resolve()), 'child',
                         str(out), str(traces), *workloads])
            with out.with_suffix('.log').open('w') as log:
                proc = subprocess.Popen(args, stdout=log, stderr=log)
                out.with_suffix('.pid').write_text(str(proc.pid))
                try:
                    deadline = time.monotonic() + 60 + len(workloads) * 20
                    while not out.exists():
                        if out.with_suffix('.error').exists():
                            raise RuntimeError(out.with_suffix('.error').read_text())
                        if proc.poll() is not None or time.monotonic() > deadline:
                            raise RuntimeError(out)
                        time.sleep(.05)
                    for app, entry in json.loads(out.read_text()).items():
                        print(out.stem, app, round(statistics.median(entry['samples_us']), 1),
                              round(entry['cpu_ms'], 3), round(entry['burst_hz']), flush=True)
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                    proc.wait(timeout=10)
            time.sleep(.4)
        terminals = terminals[1:] + terminals[:1]


if __name__ == '__main__':
    if sys.argv[1] == 'child':
        child(Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4:])
    else:
        main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), int(sys.argv[3]), sys.argv[4:])
