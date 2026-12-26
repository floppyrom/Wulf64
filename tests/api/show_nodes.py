"""Stop the API test at a phase and print every node's state, for debugging.

    . .tools/env.sh
    python3 tests/api/show_nodes.py PHASE [units] [bytes]

PHASE: 1 after wf_install, 2 after wf_kernel, 3 after wf_job, 4 after the frames (before
wf_uninstall). The same environment knobs as run.py (FIRST, NINST, TYPES, LAYOUT, ...). Prints the
C64's result block and, per node, its program counter, the core's zero page variables, the plan,
the first queue page and the start of the kernel. Addresses follow src/drive/core1541.inc and
core1581.inc.
"""

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
import run as api
from mon import Mon

# per type: where qptr, qoff, qlen, qkleft and mybl start, and the kernel
QVARS = {'1541': 0x07, '1541-II': 0x07, '1570': 0x07, '1571': 0x07, '1581': 0x04}
KERNEL = {'1541': 0x0400, '1541-II': 0x0400, '1570': 0x0400, '1571': 0x0400, '1581': 0x0C00}


def main():
    phase = int(sys.argv[1])
    units = int(sys.argv[2]) if len(sys.argv) > 2 else 4
    nbytes = int(sys.argv[3]) if len(sys.argv) > 3 else 64
    prg = api.prepare(units, nbytes, api.ENV, phase, 'host_inspect.prg')
    present = api.drives(api.ENV)
    m = Mon(drives=present, autostart=prg, inject=True)
    try:
        m.wait_for(0xC000, 16, lambda r: r[7] >= phase or r[0] in (0xAA, 0xEE), timeout=60)
        m.run(1)
        res = m.mem(0xC000, 16)
        print('C64 results', res.hex(' '), ' pc $%04x' % m.pc())
        print('destination', m.mem(0x4000, 32).hex(' '))
        for d, t in present.items():
            z = m.mem(0, 0x40, dev=d)
            q = QVARS[t]
            print(
                f'drive {d} ({t}): pc ${m.pc(dev=d):04x}  devno {z[0]}  cnt/pidx/sendpg {z[1:4].hex(" ")}'
                f'  qptr/qoff/qlen/qkleft/mybl {z[q : q + 6].hex(" ")}'
            )
            print(
                '   frame/first/count/index/bytes/layout',
                z[0x30:0x37].hex(' '),
                ' slot nb full last k nparam nplan',
                z[0x37:0x3E].hex(' '),
            )
            print(
                '   plan lengths',
                m.mem(0x220, 8, dev=d).hex(' '),
                ' flags',
                m.mem(0x240, 8, dev=d).hex(' '),
            )
            print(
                '   $0300',
                m.mem(0x300, 16, dev=d).hex(' '),
                f' ${KERNEL[t]:04x}',
                m.mem(KERNEL[t], 16, dev=d).hex(' '),
            )
    finally:
        m.close()


if __name__ == '__main__':
    main()
