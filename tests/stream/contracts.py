"""Stream limits and the pipeline's lifecycle in x64sc, through run.py.

. .tools/env.sh
python3 tests/stream/contracts.py
"""

import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / 'build' / 'stream' / 'contracts'
CASES = """
one-node            --types 1581 FRAMES=3
lifecycle           FRAMES=6 REPRIME=1 GUARDS=1 PARAMSTEP=17 RX_LIMIT=1 AUTODRAIN=1
multiple-units      JOBUNITS=7 BYTES=25 FRAMES=4 PARAMSTEP=17 UNINSTALL=1
full-run            --types 1581 JOBUNITS=3 BYTES=85 FRAMES=4 UNINSTALL=1
two-nodes           --types 1581,1581 FRAMES=4 BYTES=255 PARAMSTEP=17 UNINSTALL=1
three-nodes         --types 1581,1581,1581 FRAMES=4 BYTES=255 PARAMSTEP=17 UNINSTALL=1
varlen              VARLEN=1 FRAMES=12 BYTES=64 PARAMSTEP=17
varlen-page         VARLEN=1 FRAMES=6 BYTES=255 UNINSTALL=1
varlen-lifecycle    VARLEN=1 FRAMES=6 REPRIME=1 GUARDS=1 PARAMSTEP=17 RX_LIMIT=1 AUTODRAIN=1
varlen-two-nodes    --types 1581,1581 VARLEN=1 FRAMES=6 BYTES=100 UNINSTALL=1
eor                 TEOR=1 TRACE=0 FRAMES=12 BYTES=64
eor-varlen          TEOR=1 TRACE=0 VARLEN=1 FRAMES=12 BYTES=255 PARAMSTEP=17
eor-bkey            TEOR=1 BKEY=1 TRACE=0 VARLEN=1 FRAMES=12 BYTES=255 PARAMSTEP=17
refuse-mixed        --types 1541,1581,1571,1570 EXPECTJOB=1
refuse-columns      EXPECTJOB=1 JOBLAYOUT=1
refuse-interleaved  EXPECTJOB=1 JOBASSIGN=1
refuse-timing       EXPECTJOB=1 JOBFLAGS=2
refuse-empty        EXPECTJOB=1 JOBUNITS=3
refuse-two-blocks   EXPECTJOB=1 JOBUNITS=8 JOBBYTES=128
"""


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cases = CASES.split('\n')[1:-1]
    for case in cases:
        name, *args = case.split()
        r = subprocess.run(
            [sys.executable, HERE / 'run.py', *args, 'MODE=2'], capture_output=True, text=True
        )
        (OUT / f'{name}.log').write_text(r.stdout + r.stderr)
        print(f'{name}: {r.stdout}{r.stderr}', end='', flush=True)
        if r.returncode:
            sys.exit(r.returncode)
    print(f'PASS {len(cases)} stream contract cases')


if __name__ == '__main__':
    main()
