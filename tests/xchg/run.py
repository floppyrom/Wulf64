"""The in-frame exchange (src/drive/xchg81.inc) in x64sc: each node fills its bytes, exchanges, and
sends back the whole buffer as it holds it; every byte of every node's copy is checked for every
frame.

    . .tools/env.sh
    python3 tests/xchg/run.py [--nodes 4] [--len 24] [--lens 32,32,2,2] [--frames 40]
                              [--types 1581|1541|1571,1581,...] [--compare] [--bits 2 [--nodeb]]

--compare   also the same run without the exchange, for its cost in C64 time
--lens      bytes by slot (xchg with A = 0, xc_lens), each slot's after the ones below it; their sum
            must be a multiple of the nodes
--bits 2    the 2-bit variant (XCHG_2BIT, 1581s only; the host sets wf_xdeb). With --nodeb without
            wf_xdeb, a negative control: the C64 starts the gather inside the exchange

XWAIT in the environment: emulated seconds to wait for the run (300). VICE before 3.11 fails: its
drives do not run in step.
"""

import argparse
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, label, tass, xchg, xchg2
from harness import PAL_FRAME, cluster, differ, finished, pcs, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'xchg'
RESIDENT, SETUP = 0x5000, 0xC000
RESULT, RECORDS = 0x0340, 0x8000


def value(f, slot, j):
    """byte j of a slot in frame f (xk.s)"""
    return (f * 7 + slot * 37 + j * 13 + 5) & 255


def options():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument('--len', type=int, default=24)
    ap.add_argument('--frames', type=int, default=40)
    ap.add_argument('--compare', action='store_true')
    ap.add_argument(
        '--types', default='1581', help='drive types by node, comma separated (one: all)'
    )
    ap.add_argument('--lens', help='bytes by slot (xchg A = 0)')
    ap.add_argument(
        '--bits', type=int, default=1, help='2: the 2-bit variant (1581s only, wf_xdeb)'
    )
    ap.add_argument(
        '--nodeb', action='store_true', help='with --bits 2: without wf_xdeb (a negative control)'
    )
    ap.add_argument(
        '--xdmin',
        type=int,
        help="tests: wf_xdeb's least timer byte (0: no time limit, a negative control)",
    )
    ap.add_argument(
        '--zero',
        action='store_true',
        help='every byte 0: DATA released through every byte (the worst case for wf_xdeb)',
    )
    ap.add_argument(
        '--tirq',
        type=int,
        default=0,
        help='n: also a CIA 1 timer interrupt every n cycles (dense stress)',
    )
    ap.add_argument(
        '--irq',
        type=int,
        default=0,
        help='n: a raster interrupt on five lines a frame, 5 n cycles each, eight sprites on',
    )
    a = ap.parse_args()
    lens = [a.len] * a.nodes
    if a.lens:
        lens = ([int(v) for v in a.lens.split(',')] + [0] * 4)[:4]
        assert sum(lens) % a.nodes == 0, 'the lengths must add up to a multiple of the nodes'
        a.len = sum(lens) // a.nodes
    a.slots = lens
    a.frames = min(a.frames, (0x4000 - 1024) // (a.nodes * a.nodes * a.len))  # the room at RECORDS
    return a


def kernel(a, family, wf_type, exchange):
    """xk.s for one drive family; exchange 0: without it"""
    talk, listen = xchg(OUT, 32, family)
    defines = {
        'NODES': a.nodes,
        'LEN': a.len,
        'USEX': exchange,
        'WF_TYPE': wf_type,
        'XCHG_TALK': f'"{talk}"',
        'XCHG_LIST': f'"{listen}"',
    }
    if family == '81' and a.bits == 2:
        talk, listen = xchg2(OUT, 32)
        defines.update(XCHG_2BIT=1, XCHG_TALK2=f'"{talk}"', XCHG_LIST2=f'"{listen}"')
    elif family == '81':  # and the 1581's code for a cluster with a 1541
        talk, listen = xchg(OUT, 32, family, slow=True)
        defines.update(XCHG_TALKS=f'"{talk}"', XCHG_LISTS=f'"{listen}"')
    if a.lens:
        defines.update(VLEN=1, **{f'L{s}': n for s, n in enumerate(a.slots)})
    if a.zero:
        defines['ZERO'] = 1
    out = OUT / f'xk{family}-{a.nodes}-{a.len}-{exchange}.bin'
    drive = ROOT / 'src' / 'drive'
    listing = out.with_suffix('.lst')
    return tass(HERE / 'xk.s', out, defines.items(), listing=listing, include_dirs=(drive,))


def run(a, exchange=1):
    """one run of host.s: (every frame's bytes from every node, the PAL frames it took)"""
    kernel81 = kernel(a, '81', 4, exchange)
    # the 1541's also serves the 1570 and 1571; the 2-bit variant is for 1581s alone
    kernel41 = kernel(a, '41', 1, exchange) if a.bits == 1 else kernel81
    parts = build(
        OUT, RESIDENT, SETUP, defines=[('XD_MIN', a.xdmin)] if a.xdmin is not None else ()
    )
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'KERNBIN': f'"{kernel81}"',
        'KERN41BIN': f'"{kernel41}"',
        'FRAMES': a.frames,
        'NODES': a.nodes,
        'LEN': a.len,
        'XDEB': int(a.bits == 2 and not a.nodeb),
        'IRQ': a.irq,
        'TIRQ': a.tirq,
    }
    prg = tass(HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True)
    drives = cluster(a.types, a.nodes)
    m = Mon(drives=drives, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(RESULT, 16, finished, timeout=float(os.environ.get('XWAIT', 300)))
        if res[0] != 0xAA:
            print(
                f'STOPPED: phase {res[1]}, error {res[13]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}'
            )
            sys.exit(1)
        if a.bits == 2:  # wf_xdeb's check: the timer at its last full read
            print(f'xd_v ${m.mem(label(OUT / "resident.lbl", "xd_v"), 1)[0]:02x}')
        return m.mem(RECORDS, a.nodes * a.nodes * a.len * a.frames), word(res, 2)
    finally:
        m.close()


def main():
    a = options()
    OUT.mkdir(parents=True, exist_ok=True)
    got, pal_frames = run(a)
    want = b''.join(
        bytes(
            0 if a.zero else value(f, slot, j) for slot, n in enumerate(a.slots) for j in range(n)
        )
        * a.nodes
        for f in range(1, a.frames + 1)
    )
    bad = differ(got, want)
    size = len(want) // a.frames
    for f in range(a.frames):
        g, w = got[size * f :][:size], want[size * f :][:size]
        if g != w:
            print(f'frame {f + 1}:\n  got  {g.hex()}\n  want {w.hex()}')
            break
    print(
        f'exchange{" (2-bit)" if a.bits == 2 else ""}, {a.nodes} nodes ({a.types}), bytes by slot '
        f'{a.slots}, {a.frames} frames: {bad} wrong bytes; {pal_frames} PAL frames '
        f'({pal_frames * PAL_FRAME / a.frames:.0f} C64 cycles a frame)'
    )
    if a.compare:
        _, pal_frames = run(a, exchange=0)
        cycles = pal_frames * PAL_FRAME / a.frames
        print(f'without the exchange {pal_frames} PAL frames ({cycles:.0f} C64 cycles a frame)')
    verdict(not bad)


if __name__ == '__main__':
    main()
