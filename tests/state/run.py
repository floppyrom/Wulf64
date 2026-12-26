"""Versioned state (wf_state, wf_data) in x64sc: a pipeline in which frame f reads versions f and
f + 1, each version sent once, one frame ahead (tests/state/host.s, sk.s); every byte of every
frame checked.

    . .tools/env.sh && python3 tests/state/run.py [--types 1581] [--nodes 4] [--slots 2] [--peer]

Use --broadcast-tail 80 to hold the last payload before the sender releases CLK.
This exercises the broadcast-to-command boundary, including a receiver that finishes early.
With --slots 1 the even units must read a wrong version (version f + 1 has overwritten version f;
the check expects that), which shows the second slot is what makes the pipeline work.
"""

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, peer, tass
from harness import cluster, elapsed, finished, in_dos, pcs, placed, verdict
from mon import Mon

OUT = ROOT / 'build' / 'state'
RESIDENT, SETUP = 0x8000, 0x6000
UNITS, BYTES = 8, 16
STATE = {1: 0x0600, 4: 0x1800}  # the state's address in a drive, by WF_TYPE


def state(version):
    """the state's first bytes in this version (host.s)"""
    return [(r * 7 + version * 13 + 5) & 255 for r in range(BYTES)]


def options():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument(
        '--types', default='1581', help='drive types for devices 8 on: one, or a comma list'
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument('--slots', type=int, default=2)
    ap.add_argument('--frames', type=int, default=6)
    ap.add_argument(
        '--peer',
        action='store_true',
        help='1581s: from version 3 on, the first node passes '
        'each version on to the others in a peer window (256-byte slots)',
    )
    ap.add_argument(
        '--step',
        type=float,
        default=0.5,
        help='wall seconds between monitor stops; 15 diagnoses stop-sensitive runs',
    )
    ap.add_argument(
        '--broadcast-tail',
        type=int,
        default=0,
        help='test only: loop count holding the final broadcast payload (0..255)',
    )
    ap.add_argument(
        '--timeout',
        type=float,
        default=300,
        help='maximum emulator run time in wall seconds, excluding monitor reads',
    )
    a = ap.parse_args()
    if not 0 <= a.broadcast_tail <= 255:
        ap.error('--broadcast-tail must be 0..255')
    if not 0 < a.timeout <= 600:
        ap.error('--timeout must be greater than zero and at most 600')
    if not 0 < a.step <= 60:
        ap.error('--step must be greater than zero and at most 60')
    return a


def program(a, size):
    parts = build(OUT, RESIDENT, SETUP, defines=(('BC_END_HOLD', a.broadcast_tail),))
    library, _ = peer(OUT, 0x1E00)
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'FRAMES': a.frames,
        'SLOTS': a.slots,
        'SIZE': size,
        'ST41': f'${STATE[1]:04x}',
        'ST81': f'${STATE[4]:04x}',
        'PEER': int(a.peer),
        'PEERBIN': f'"{library}"',
    }
    for name, wf_type in (('KERN41BIN', 1), ('KERN81BIN', 4)):
        options = {
            'WF_TYPE': wf_type,
            'STBASE': f'${STATE[wf_type]:04x}',
            'SIZE': size,
            'SLOTS': a.slots,
        }
        kernel = tass(HERE / 'sk.s', OUT / f'sk{wf_type}.bin', options.items())
        defines[name] = f'"{kernel}"'
    return tass(HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True)


def main():
    a = options()
    size = 256 if a.peer else 48
    drives = cluster(a.types, a.nodes)
    OUT.mkdir(parents=True, exist_ok=True)
    m = Mon(drives=drives, autostart=str(program(a, size)), inject=True)
    try:
        res = m.wait_for(0xC000, 32, finished, timeout=a.timeout, step=a.step)
        if res[0] != 0xAA:
            print(
                f'STOPPED: phase {res[7]}, error {res[9]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}'
            )
            sys.exit(1)
        log = m.mem(0xC100, UNITS * BYTES * a.frames)
        wrong = [0, 0]  # even units read version f, odd ones version f + 1
        for f in range(1, a.frames + 1):
            for u in range(UNITS):
                at = (UNITS * (f - 1) + u) * BYTES
                wrong[u & 1] += log[at : at + BYTES] != bytes(b ^ u for b in state(f + (u & 1)))
        sends, windows = res[20], res[21]
        back = in_dos(m, drives)
        print(
            f'{a.nodes} nodes ({a.types}), {a.slots} slots, {a.frames} frames: units with a wrong '
            f'result: {wrong[0]} even (version f), {wrong[1]} odd (version f + 1), of '
            f'{UNITS * a.frames}; {sends} versions sent ({a.frames + 2}, each once; {windows} '
            f'passed on in peer windows), {elapsed(res, 16) // max(sends, 1)} C64 cycles each for '
            f'{size} bytes; nodes back in DOS: {back}'
        )
        # with one slot version f + 1 has overwritten version f
        ok = wrong[1] == 0 and (wrong[0] > 0) == (a.slots < 2)
        ok &= windows == (a.frames if a.peer else 0) and sends == a.frames + 2
        verdict(ok and back)
    finally:
        m.close()


if __name__ == '__main__':
    main()
