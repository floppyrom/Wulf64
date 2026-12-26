"""The loader's small build (src/c64/ldr.s, LDR_MINI = 1: 256 bytes, ld_load and ld_dos) in x64sc:
drive 8 a 1581 alone in its DOS, src/c64/ldboot.s starts src/drive/ldr81.s; two loads from tracks
61-80 (as tests/loader/run.py), every byte checked, the first timed; then drive 8 back in its DOS.

    . .tools/env.sh && python3 tests/loader/mini.py [--irq]
"""

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, tass
from harness import finished, in_dos, pcs, verdict
from mon import Mon
from run import check_loads, print_rate, raw_disk

OUT = ROOT / 'build' / 'loader-mini'


def main():
    irq = '--irq' in sys.argv
    OUT.mkdir(parents=True, exist_ok=True)
    parts = build(OUT, 0x6000, 0x5000, features=('park',))
    ldr81 = tass(
        ROOT / 'src' / 'drive' / 'ldr81.s',
        OUT / 'ldr81.bin',
        [('BOOT81BIN', f'"{parts["boot81"]}"')],
    )
    c64 = ROOT / 'src' / 'c64'
    ldr = tass(c64 / 'ldr.s', OUT / 'ldr.prg', [('LDR_MINI', 1), ('LDR_AT', '$8100')], prg=True)
    prg = tass(
        HERE / 'mini.s',
        OUT / 'mini.prg',
        [('IRQ', int(irq)), ('LDR81BIN', f'"{ldr81}"'), ('LDRBIN', f'"{ldr}"')],
        prg=True,
        include_dirs=(c64,),
    )
    disk, path = raw_disk(), OUT / 'raw.d81'
    path.write_bytes(disk)
    drives = {8: '1581'}
    m = Mon(drives=drives, disks={8: str(path)}, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(0xC000, 8, finished, timeout=150)
        if res[0] != 0xAA:
            sys.exit(f'STOPPED: C64 pc ${m.pc():04x}, drive {pcs(m, drives)}')
        m.c('bank ram', 0.3)
        ok = check_loads(m, [(61, 0, 12000, 0x1000), (63, 17, 9000, 0x4000)], disk)
        print_rate(res, irq)
        m.run(3)
        print(f'drive {pcs(m, drives)} (its DOS: $8000 on)')
        verdict(ok and in_dos(m, drives))
    finally:
        m.close()


if __name__ == '__main__':
    main()
