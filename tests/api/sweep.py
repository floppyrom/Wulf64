"""API regression: every case of cases.txt through run.py, three frames each unless it says more.

    . .tools/env.sh
    python3 tests/api/sweep.py [filter] [--part I/N]

run.py checks every byte and that every node is back in DOS after wf_uninstall. A negative control
must complete its run and show the expected byte or timing failure; a build or monitor failure
always fails. --part 1/3, 2/3 and 3/3 together run every case, each in a build directory of its own:
side by side.
"""

import argparse
import os
import re
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE), str(ROOT / 'tests'), str(ROOT / 'tools')]


def read_cases(path=HERE / 'cases.txt'):
    """[(name, {setting: value}, units, bytes, must pass)]"""
    cases = []
    for line in path.read_text().splitlines():
        if line and line[0] != '#':
            size, name, settings = (part.strip() for part in line.split('|'))
            units, nbytes = map(int, re.findall(r'\d+', size))
            env = dict(s.split('=') for s in settings.split())
            cases.append((name, env, units, nbytes, line[0] != '!'))
    return cases


def case_passed(env, must_pass, status):
    """Negative controls need a completed run with the intended fault."""
    if must_pass:
        return status == 0
    from run import BAD_BYTES, BAD_TIMING

    return status == (BAD_TIMING if 'TMIN' in env or 'BALANCE' in env else BAD_BYTES)


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('filter', nargs='?', default='', help='only cases with this in their name')
    ap.add_argument('--part', default='1/1', metavar='I/N', help='every Nth case from the Ith on')
    a = ap.parse_args()
    part, parts = map(int, a.part.split('/'))
    cases = [case for case in read_cases() if a.filter in case[0]][part - 1 :: parts]
    if not cases:
        sys.exit(f'no API cases match {a.filter!r}')
    if parts > 1:
        os.environ['API_OUT'] = str(ROOT / 'build' / f'api-{part}')
    ntsc = os.environ.get('MON_MODEL') in ('ntsc', 'oldntsc')
    from mon import vice_version

    print(vice_version(), flush=True)
    ok, start = True, time.time()
    for name, env, units, nbytes, must_pass in cases:
        # on NTSC wf_wake takes the safe timing, which has the margin for followers 4 cycles late
        must_pass |= ntsc and env == {'SLOWF': '4'}
        r = subprocess.run(
            [sys.executable, HERE / 'run.py', str(units), str(nbytes)],
            env={**os.environ, **env},
            capture_output=True,
            text=True,
        )
        good = case_passed(env, must_pass, r.returncode)
        ok &= good
        if not good and r.stderr:
            print(r.stderr.rstrip(), file=sys.stderr, flush=True)
        last = (r.stdout.strip().splitlines() or [r.stderr.strip()[-200:]])[-1]
        print(f'{"PASS" if good else "FAIL"} {name:50s} {last}', flush=True)
    print(f'{len(cases)} cases, {time.time() - start:.0f} s')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
