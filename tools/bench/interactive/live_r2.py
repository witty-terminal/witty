"""Relay complete radare2 6.2.6 graph updates for the optional live test."""
import fcntl
import hashlib
import os
import pty
import select
import struct
import termios
import time

from replay import CLOCK, QUERY, cpu, reply, sleep_until, write

# In this version VV redraws end by enabling mouse input and hiding the cursor.
END = b'\x1b[?1000;1002;1006h\x1b[?25l'


def redraw(fd):
    output = bytearray()
    while not output.endswith(END):
        if not select.select([fd], [], [], 4)[0]:
            raise TimeoutError('No complete VV redraw. Check the r2 version and mouse support.')
        part = os.read(fd, 65536)
        if not part:
            raise EOFError('r2 exited before finishing the redraw')
        output.extend(part)
    return bytes(output)


def measure_live(demo, pid):
    child, fd = pty.fork()
    if child == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', 55, 214, 0, 0))
        os.environ.update(TERM='xterm-256color', COLORTERM='truecolor', LC_ALL='en_US.UTF-8')
        for name in ('TERM_PROGRAM', 'TERM_PROGRAM_VERSION'):
            os.environ.pop(name, None)
        os.execlp('r2', 'r2', '-N', '-e', 'scr.color=3', '-c', 's main;af;VV', str(demo))

    digest = hashlib.sha256()
    cycle = []
    cursors = []

    def phase(count, paced, probe=False):
        samples = []
        start = CLOCK()
        for i in range(count):
            if paced:
                sleep_until(start + i * 10**9 // 60)
            os.write(fd, b'\x1b[<65;72;23M' if i % 16 < 8 else b'\x1b[<64;72;23M')
            frame = redraw(fd)
            sync = probe or i == count - 1
            t0 = CLOCK()
            write(frame + QUERY if sync else frame)
            if sync:
                cursor = reply()
                if probe:
                    cursors.append(cursor)
            samples.append((CLOCK() - t0) / 1000)
            digest.update(frame)
            if len(cycle) < 16:
                cycle.append(frame)
        if paced:
            sleep_until(start + count * 10**9 // 60)
        return samples, (CLOCK() - start) / 1e9

    try:
        write(redraw(fd))
        time.sleep(.4)
        termios.tcflush(0, termios.TCIFLUSH)
        phase(16, True)
        if len(set(cycle)) < 2:
            raise ValueError('Graph did not scroll')
        samples, _ = phase(64, True, True)
        cpu0 = cpu(pid)
        _, paced = phase(192, True)
        cpu_ms = (cpu(pid) - cpu0) * 1000 / 192
        _, burst = phase(480, False)
        return dict(samples_us=samples, cpu_ms=cpu_ms, paced_s=paced, burst_hz=480 / burst,
                    cursors=cursors, sha256=digest.hexdigest(), bytes_per_cycle=sum(map(len, cycle)))
    finally:
        os.close(fd)
        os.waitpid(child, 0)
