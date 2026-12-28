"""Validate balanced replay rounds, then report pooled latency and median CPU/rate."""
import json
from math import ceil
from pathlib import Path
from statistics import median
import sys


def summarize(folder):
    results = {}
    for path in sorted(folder.glob('*.json')):
        i, name = path.stem.split('-', 1)
        results.setdefault(name, {})[int(i)] = json.loads(path.read_text())
    if not results:
        raise ValueError('No results')
    first = next(iter(results.values()))
    workloads = first[0].keys()
    summary = {}
    for name, rounds in results.items():
        if set(rounds) != set(range(len(first))) or any(r.keys() != workloads for r in rounds.values()):
            raise ValueError(f'Incomplete run for {name}')
    for app in workloads:
        ref = first[0][app]
        table = {}
        for name, rounds in results.items():
            rows = [r[app] for r in rounds.values()]
            for row in rows:
                for key in ('sha256', 'bytes_per_cycle', 'cursors'):
                    if row[key] != ref[key]:
                        raise ValueError(f'{app} {name} differs in {key}')
                expected = 64 if app == 'live-r2' else 96
                if len(row['samples_us']) != expected or len(row['cursors']) != expected:
                    raise ValueError(f'{app} {name} missing samples')
            times = sorted(t for row in rows for t in row['samples_us'])
            table[name] = dict(
                p50_us=round(median(times), 1),
                p95_us=round(times[ceil(.95 * len(times)) - 1], 1),
                cpu_ms=round(median(row['cpu_ms'] for row in rows), 3),
                burst_hz=round(median(row['burst_hz'] for row in rows)),
            )
        summary[app] = dict(bytes_per_cycle=ref['bytes_per_cycle'], sha256=ref['sha256'],
                            terminals=table)
    return dict(rounds=len(first), workloads=summary)


if __name__ == '__main__':
    print(json.dumps(summarize(Path(sys.argv[1])), indent=2))
