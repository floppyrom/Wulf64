"""Every test of Wulf64 with one command.

    python3 tests/run_all.py                    # what needs no emulator (about a minute)
    . .tools/env.sh
    python3 tests/run_all.py --x64sc            # that, then every suite in x64sc (about 20 minutes)
    python3 tests/run_all.py --x64sc --ntsc     # the x64sc suites on an NTSC C64
    python3 tests/run_all.py --x64sc --only disk,loader
    python3 tests/run_all.py --list

GitHub runs the first of these. --jobs N: so many x64sc at once (default 1: a busy machine can make
the monitor time out). The checks without an emulator run up to four at a time.

Each suite's output goes to build/test-logs. A suite fails when its exit status is not the expected
one (a few are negative controls that must fail). One whose monitor did not answer is run once more,
and the summary says so.
"""

import argparse
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / 'build' / 'test-logs'

# without an emulator: Python, py65, 64tass. In order: later ones use build/wulf64
QUICK = """
tools/build.py --map
tools/build.py build/quick/stats --features plan,free,stream,eor,cols,stats
tools/build.py build/quick/timeout --features plan,free,stream,eor,cols,timeout
tools/build.py build/quick/disk --features plan,free,stream,eor,cols,disk
tools/build.py build/quick/diskonly --features diskonly
tools/build.py build/quick/diskfast --features diskonly,diskprio,diskxor,park81
tools/build.py build/quick/none --features none
tools/gen_api.py --check
tools/check_docs.py
-m unittest discover -s tests/tools
tests/api/busy.py build/wulf64
tests/api/guards.py build/wulf64
tests/api/misuse.py
tests/api/fuzz.py --cases 4000
tests/api/fuzz.py --free --cases 1000
tests/api/eor_page.py
tests/api/xloop_room.py
tests/api/timeouts.py
tests/stream/repeat.py build/wulf64
examples/hello/build.py
examples/hello/test_kernel.py
tests/short/offline.py
tests/short/offline.py --kickass
tests/ready/offline.py points3d balls3d
tests/ready/offline.py rotozoom particles
tests/ready/offline.py fractal
examples/screens/build.py
examples/screens/test_kernel.py
examples/fractal/build.py --mode 0
examples/fractal/build.py --mode 1
examples/fractal/build.py --mode 2
examples/fractal/test_kernel.py
examples/streams/build.py
"""

# in x64sc: "!" must fail (a negative control)
X64SC = """
  tests/detect/run.py
  tests/detect/run.py --detector
  tests/guards/run.py
  tests/project/run.py
  examples/hello/run.py
  examples/hello/run.py --types 1541
  examples/hello/run.py --types 1541,1570,1571,1581
  tests/short/run.py
  tests/short/run.py --types 1541
  tests/short/run.py --types 1541,1570,1571,1581
  tests/short/run.py page
  tests/short/run.py linear
  tests/short/run.py table --types 1541,1581
  tests/short/run.py columns --types 1571
  tests/short/run.py errors
  tests/short/run.py --kickass
  tests/short/run.py columns --kickass --types 1541,1581
  tests/ready/run.py points3d
  tests/ready/run.py points3d --types 1541
  tests/ready/run.py balls3d --types 1541,1570,1571,1581
  tests/ready/run.py rotozoom
  tests/ready/run.py rotozoom --types 1541,1541
  tests/ready/run.py fractal --frames 5
  tests/ready/run.py particles --types 1541,1581
  tests/ready/run.py points3d --kickass --types 1541,1581
  tests/ready/run.py balls3d --kickass --types 1541,1581
  tests/ready/run.py rotozoom --kickass --types 1541,1581
  tests/ready/run.py fractal --kickass --frames 4
  tests/ready/run.py particles --kickass
  examples/screens/run.py
  examples/fractal/run.py
  examples/chain/run.py
  examples/streams/run.py
  tests/api/timeouts.py --x64sc
  tests/api/eor_page.py --x64sc
  tests/api/service.py
  tests/api/sweep.py --part 1/3
  tests/api/sweep.py --part 2/3
  tests/api/sweep.py --part 3/3
  tests/adapt/run.py
  tests/adapt/run.py --types 1541
  tests/adapt/run.py --timeout
  tests/adapt/run.py --big
  tests/plan/run.py
  tests/state/run.py
  tests/state/run.py --types 1541
  tests/state/run.py --peer
  tests/state/run.py --broadcast-tail 80
  tests/state/run.py --slots 1
  tests/peer/run.py
  tests/peer/run.py --irq 1
  tests/xchg/run.py --compare
  tests/xchg/run.py --types 1541
  tests/xchg/run.py --types 1571,1581,1541,1570
  tests/xchg/run.py --bits 2
  tests/xchg/run.py --bits 2 --zero
  tests/raster/run.py
  tests/stream/run.py
  tests/stream/matrix.py
  tests/stream/contracts.py
  tests/loader/run.py
  tests/loader/run.py --irq
  tests/loader/run.py --boot
  tests/loader/run.py --hook
  tests/loader/run.py --pass
  tests/loader/run.py --pass --wake
  tests/loader/run.py --diskonly --irq --pass --wake
  tests/loader/mini.py
  tests/loader/mini.py --irq
  tests/coexist/run.py
  tests/krill/run.py
  tests/krill/run.py --irq
  tests/krill/run.py --type 1571
  tests/disk/run.py --nodes 1
  tests/disk/run.py --nodes 4
! tests/disk/run.py --corrupt
  tests/disk/api.py --nodes 4
  tests/disk/api.py --throttle 8
  tests/disk/api.py --error
  tests/disk/api.py --irq
  tests/disk/api.py --poll 1
  tests/disk/api.py --nmi 126
  tests/disk/api.py --fast --idle
  tests/disk/api.py --diskonly --xor --prio --fast
  tests/disk/api.py --diskonly --park --cancel start
  tests/disk/api.py --combined --cancel full
  tests/disk/api.py --map --xor
  tools/diagnose.py --types 1541,1581 --types 1581,1581
  tools/hwkit.py --check 1541,1581
"""


def suites(text, only):
    out = []
    for line in text.strip('\n').splitlines():
        mark, command = (line[0], line[2:]) if text is X64SC else (' ', line)
        if not only or any(o in command for o in only):
            out.append((mark, command))
    return out


def run(command, env):
    """(exit status, seconds, note)"""
    log = LOGS / (re.sub(r'[^A-Za-z0-9]+', '_', command).strip('_')[:80] + '.log')
    start, note = time.time(), ''
    for attempt in (1, 2):
        with open(log, 'w') as f:
            status = subprocess.run(
                [sys.executable, *command.split()],
                cwd=ROOT,
                env=env,
                stdin=subprocess.DEVNULL,
                stdout=f,
                stderr=subprocess.STDOUT,
            ).returncode
        if (
            not status
            or attempt == 2
            or not re.search(
                r'TimeoutError: (no complete|monitor)', log.read_text(errors='replace')
            )
        ):
            break
        note = ' (again: the monitor had timed out)'
    return status, time.time() - start, note, log


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--x64sc', action='store_true', help='the emulator suites too')
    ap.add_argument('--ntsc', action='store_true', help='with --x64sc: only those, on an NTSC C64')
    ap.add_argument(
        '--only',
        default='',
        help='only suites whose command contains one of these (comma-separated)',
    )
    ap.add_argument(
        '--jobs', type=int, default=1, help='x64sc suites at once (of different directories)'
    )
    ap.add_argument('--list', action='store_true')
    a = ap.parse_args()
    only = [o for o in a.only.split(',') if o]
    quick = [] if a.ntsc else suites(QUICK, only)
    if quick and quick[0] != suites(QUICK, '')[0]:  # build/wulf64, which others read
        quick = suites(QUICK, '')[:1] + quick
    slow = suites(X64SC, only) if a.x64sc or a.ntsc or a.list else []
    if a.list:
        print(
            '\n'.join(c for _, c in suites(QUICK, only))
            + '\n\nin x64sc:\n'
            + '\n'.join(f'{m} {c}' for m, c in slow)
        )
        return
    if slow and not os.environ.get('X64SC'):
        sys.exit('X64SC is not set: . .tools/env.sh (sh tools/setup.sh builds it)')
    if not quick and not slow:
        sys.exit(f'no suite matches {a.only!r}')
    LOGS.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, MON_MODEL='ntsc') if a.ntsc else dict(os.environ)
    failed, begin = [], time.time()

    def one(item):
        mark, command = item
        status, seconds, note, log = run(command, env)
        right = bool(status) == (mark == '!')
        print(
            f'{"ok  " if right else "FAIL"} {seconds:5.0f} s  {command}{" (must fail)" if mark == "!" else ""}{note}'
            + ('' if right else f'\n     {log.relative_to(ROOT)}'),
            flush=True,
        )
        if not right:
            failed.append(command)

    def together(items, key, jobs):  # items with the same key share a build directory: in turn
        groups = {}
        for item in items:
            groups.setdefault(key(item[1]), []).append(item)
        with ThreadPoolExecutor(max(1, jobs)) as pool:
            list(pool.map(lambda g: [one(i) for i in g], groups.values()))

    for item in quick[:1]:
        one(item)
    together(
        quick[1:],
        lambda c: (
            c.split('/')[1]
            if c.startswith('examples/')
            else c
            if '--' in c and 'fuzz' not in c
            else c.split()[0] + c.partition('discover')[2]
        ),
        min(4, os.cpu_count() or 1),
    )
    together(slow, lambda c: c.split()[0].rsplit('/', 1)[0] + c.partition('--part')[2], a.jobs)
    total = len(quick) + len(slow)
    print(
        f'{"PASS" if not failed else "FAIL"} {total - len(failed)} of {total} in {time.time() - begin:.0f} s'
        + (' (x64sc, NTSC)' if a.ntsc else '')
    )
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
