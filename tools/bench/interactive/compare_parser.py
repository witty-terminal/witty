"""Compare two Witty parser builds on identical private PTY captures."""
import argparse
import hashlib
import json
from pathlib import Path
import statistics
import subprocess


APPS = ('r2', 'nvim', 'vim', 'less', 'htop', 'btop')


def compare(traces, before, after, rounds):
    if rounds < 2 or rounds % 2:
        raise ValueError('Use an even number of rounds to balance launch order')
    rows = {}
    for name in APPS:
        files = ['start', *(f'{i:02}' for i in range(16))]
        data = b''.join((traces / name / file).read_bytes() for file in files)
        rows[name] = dict(sha256=hashlib.sha256(data).hexdigest(),
                          samples_us={'before': [], 'after': []})
    builds = [('before', before), ('after', after)]
    for i in range(rounds):
        for label, binary in builds:
            output = subprocess.check_output([binary.resolve(), traces, *APPS], text=True)
            lines = [line.split() for line in output.splitlines()]
            if [line[0] for line in lines] != list(APPS):
                raise ValueError(f'Unexpected workloads from {binary}')
            for name, micros, digest in lines:
                row = rows[name]
                if row.setdefault('state_sha256', digest) != digest:
                    raise ValueError(f'{name} screen or cursor mismatch in round {i + 1}')
                row['samples_us'][label].append(float(micros))
        builds.reverse()
    for row in rows.values():
        row['median_us'] = {label: statistics.median(times)
                            for label, times in row['samples_us'].items()}
    return dict(rounds=rounds, workloads=rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('traces', 'before', 'after'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--rounds', type=int, default=12)
    args = parser.parse_args()
    print(json.dumps(compare(**vars(args)), indent=2))
