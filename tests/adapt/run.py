"""The adapters in x64sc: free mode with variable-length runs, WF_CHARCOL into two screens by
turns (wf_dest), WF_RUNS (changed only) and a fixed-length WF_LINEAR job. Every byte of every frame
is checked against a model of tests/adapt/ak.s. Then frames of two jobs, by wf_service and by
wf_poll from a timer interrupt while the main program spins.

    . .tools/env.sh
    python3 tests/adapt/run.py [--types 1581] [--nodes 4] [--frames 3] [--big] [--timeout]

--big: 1581s on the free mode core with the kernel spread over the big window (WF_KS_BIG81), and a
lockstep job refused after it.
"""

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import FEATURES, bigkset, build, nonlinear_regions, tass
from harness import cluster, differ, finished, pcs, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'adapt'
RESIDENT, SETUP = 0x7000, 0x6000


def charcol(f):
    scr = bytearray(1000)
    for u in range(40):
        n = (7 * u + f) % 26
        for r in range(25):
            scr[40 * r + u] = 0xC0 + r if r < n else (3 * u + r + f) & 0x7F
    return bytes(scr)


def runs(frames):
    mem = bytearray(800)
    out = []
    for f in range(1, frames + 1):
        for u in range(40):
            for j in range((u + f) % 3):
                n = 1 + ((u + j) & 3)
                off = 20 * u + 6 * j
                for i in range(n):
                    mem[off + i] = (u + j + i + f) & 255
        out.append(bytes(mem))
    return out


def linear(f):
    return bytes(b for u in range(200) for b in (u, u ^ f))


def program(a, drives):
    # host.s banks BASIC out
    features = FEATURES + (('timeout',) if a.timeout else ())
    parts = build(OUT, RESIDENT, SETUP, features=features, allow_rom=True)
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'FRAMES': a.frames,
        'FREEPKG': f'"{parts["free"]}"',
    }
    for name, wf_type in (('KERN41BIN', 1), ('KERN81BIN', 4)):
        kernel = tass(HERE / 'ak.s', OUT / f'ak{wf_type}.bin', [('WF_TYPE', wf_type)])
        defines[name] = f'"{kernel}"'
    if a.big:
        assert set(drives.values()) == {'1581'}, 'the big window is for clusters of 1581s'
        big = [('WF_TYPE', 4), ('BIG', 1)]
        kernel = tass(HERE / 'ak.s', OUT / 'akbig.bin', big, nonlinear=True)
        records = OUT / 'kset-big.inc'
        print('big kernel:', bigkset(nonlinear_regions(kernel), records), 'records')
        defines.update(BIG=1, KSETINC=f'"{records}"')
    return tass(HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True)


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument(
        '--types', default='1581', help='drive types for devices 8 on: one, or a comma list'
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument('--frames', type=int, default=3)
    ap.add_argument('--big', action='store_true', help='1581s: the free mode core and a big kernel')
    ap.add_argument(
        '--timeout', action='store_true', help='also build the resumable free-mode reader'
    )
    a = ap.parse_args()
    drives = cluster(a.types, a.nodes)
    OUT.mkdir(parents=True, exist_ok=True)
    m = Mon(drives=drives, autostart=str(program(a, drives)), inject=True)
    try:
        res = m.wait_for(0xC000, 16, finished)
        if res[0] != 0xAA:
            print(
                f'STOPPED: phase {res[7]}, error {res[9]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}'
            )
            sys.exit(1)
        n = a.frames
        checks = []  # what, address, the bytes
        for f in range(1, n + 1):
            screen = 0 if f & 1 else 1
            checks += [
                (f'WF_CHARCOL frame {f} (screen {screen})', 0x5000 + 1000 * (f - 1), charcol(f)),
                (f'WF_RUNS frame {f}', 0xC100 + 800 * (f - 1), runs(n)[f - 1]),
                (f'WF_LINEAR frame {f}', 0xCB00 + 400 * (f - 1), linear(f)),
            ]
        checks += [
            ('two jobs, last frame: WF_CHARCOL', 0x4000, charcol(n + 100)),
            ('two jobs, last frame: WF_LINEAR', 0x5C00, linear(n)),
            ('two jobs by wf_poll, last frame: WF_CHARCOL', 0x4400, charcol(n + 110)),
            ('two jobs by wf_poll, last frame: WF_LINEAR', 0x4C00, linear(n + 50)),
        ]
        ok = True
        for what, address, want in checks:
            bad = differ(m.mem(address, len(want)), want)
            print(f'{what}: {bad} wrong bytes of {len(want)}')
            ok &= bad == 0
        interrupts = word(res, 10)
        print(f'wf_poll was called by {interrupts} timer interrupts')
        print(f'{a.nodes} nodes ({a.types}){", big window" if a.big else ""}')
        verdict(ok and interrupts > 0)
    finally:
        m.close()


if __name__ == '__main__':
    main()
