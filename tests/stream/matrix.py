"""Run the streaming matrix (36 cases) serially. Stop on any failed byte or trace check."""

import itertools
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
STREAM = HERE.parents[1] / 'build' / 'stream'  # run.py's reports
OUT = STREAM / 'matrix'


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    reports = []
    for size, delay, pace, mode in itertools.product((16, 32, 48), (31, 47, 63), (0, 2), (0, 2)):
        knobs = dict(MODE=mode, BYTES=size, DELAY=delay, MAINW=8, IRQW=2, PACE=pace)
        settings = [f'{k}={v}' for k, v in knobs.items()]
        r = subprocess.run(
            [sys.executable, HERE / 'run.py', *settings], capture_output=True, text=True
        )
        (OUT / ('-'.join(settings) + '.log')).write_text(r.stdout + r.stderr)
        print(r.stdout, end='', flush=True)
        if r.returncode:
            sys.exit(r.stderr or r.returncode)
        newest = max(STREAM.glob('*.json'), key=lambda path: path.stat().st_mtime_ns)
        report = json.loads(newest.read_text())
        assert knobs.items() <= report['knobs'].items(), (settings, newest)
        reports.append(report)
    (OUT / 'results.json').write_text(json.dumps(reports, indent=2) + '\n')
    print(f'PASS {len(reports)} matrix cases')


if __name__ == '__main__':
    main()
