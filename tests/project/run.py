"""A project from tools/new_project.py in x64sc: made in a fresh directory whose name has a space,
built, its kernel tested, its screen checked on several clusters; then loaded from its disk images
as a user does, and without any drive switched on (it must say so and return to BASIC).

    . .tools/env.sh && python3 tests/project/run.py
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import easy
from mon import Frames, Mon
from new_project import create


def main():
    with tempfile.TemporaryDirectory() as tmp:
        project = Path(tmp) / 'my plasma'
        create(project, 'My Plasma')
        env = {k: v for k, v in os.environ.items() if k != 'WULF64'}

        def python(*args):
            r = subprocess.run(
                [sys.executable, *args], cwd=project, env=env, capture_output=True, text=True
            )
            print(' '.join(args) + ':', (r.stdout + r.stderr).strip().splitlines()[-1])
            if r.returncode:
                sys.exit(f'FAIL {args}\n{r.stdout}{r.stderr}')

        python('build.py')
        python('test.py')
        for types in ('1541', '1581,1581,1581,1581', '1541,1570,1571,1581'):
            python('run.py', '--types', types)
        prg = project / 'build' / 'my-plasma.prg'
        labels = easy.labels(prg)
        for image, drive in (
            ('my-plasma.d64', '1541'),
            ('my-plasma.d64', '1571'),
            ('my-plasma.d81', '1581'),
        ):
            m = Mon(
                drives={8: drive},
                disks={8: str(project / 'build' / image)},
                autostart=str(project / 'build' / image),
            )
            try:
                for _ in range(80):
                    m.run(1)
                    low, high = m.mem(labels['wulf_number'], 2)
                    if 3 < low | high << 8 < 1000:  # (before the program is there: $0000 or $ffff)
                        break
                else:
                    sys.exit(f'FAIL {image} on a {drive}: no frames, C64 pc ${m.pc():04x}')
                print(f'LOAD and RUN from {image} on a {drive}: {low | high << 8} frames so far')
            finally:
                m.close()
        m = Frames(prg, [], labels)
        try:
            m.run(4)
            s = m.text()
            if 'SWITCH ON A 1541' not in s or s.count('READY.') < 1:
                sys.exit(f'FAIL without drives: {s}')
            print('without a drive: the message, then BASIC')
        finally:
            m.close()
    print('PASS')


if __name__ == '__main__':
    main()
