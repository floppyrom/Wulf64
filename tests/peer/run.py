"""Peer windows and the broadcast through the framework (wf_bcast, wf_peer, wf_peer_wait; the 1581
core's broadcast receiver, src/drive/peer81.s), in x64sc: a broadcast checked on every node, one
window per node, every node's four pages checked in drive memory; ROUNDS rounds of windows, each
with another start delay and followed by a frame in which every node sends its pages' sums.

    . .tools/env.sh && python3 tests/peer/run.py [--nodes 4] [--irq 1|2] [--blen 600]
"""

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, peer, tass
from harness import differ, elapsed, finished, in_dos, pcs, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'peer-api'
RESIDENT, SETUP, PEERORG = 0x8000, 0x6000, 0x1E00
WINDOWS, BROADCAST = 0x1000, 0x1400  # in a drive: the four pages, wf_bcast's bytes
READY = 3  # host.s waits in this phase


def page(slot):
    return bytes(((i * 13 + slot * 71 + 5) ^ (slot * 0x35)) & 255 for i in range(256))


def checksum(data):
    """pk.s: rotate and add"""
    v = 0
    for x in data:
        v = (x + ((v << 1) & 255) + (v >> 7)) & 255
    return v


def program(a):
    """returns the host and the bytes of its kernel set"""
    parts = build(OUT, RESIDENT, SETUP, kfast=0 if a.kslow else 1)
    kernel = Path(tass(HERE / 'pk.s', OUT / 'pk.bin'))
    library = Path(peer(OUT, PEERORG)[0])
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'PEERORG': f'${PEERORG:04x}',
        'KERNBIN': f'"{kernel}"',
        'PEERBIN': f'"{library}"',
        'IRQ': a.irq,
        'BLEN': a.blen,
        'ROUNDS': a.rounds,
        'NN': a.nodes,
    }
    # the set's third variant is KBIG bytes of filler; each has a load address
    size = kernel.stat().st_size + library.stat().st_size + 2048 - 6
    return tass(HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True), size


def check_drives(m, drives, name, address, want):
    """these bytes in every drive"""
    ok = True
    for dev in drives:
        bad = differ(m.mem(address, len(want), dev=dev), want)
        print(f'node {dev}: {name}: {bad} bad bytes of {len(want)}')
        ok &= bad == 0
    return ok


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument(
        '--irq',
        type=int,
        default=0,
        help='1: a raster IRQ with a music-sized load that flips the VIC '
        'bank through $DD00; 2: the same without $DD00',
    )
    ap.add_argument('--blen', type=int, default=600, help='broadcast length, 1-2560')
    ap.add_argument(
        '--kslow', action='store_true', help='wf_kernel without the broadcast library (comparison)'
    )
    ap.add_argument(
        '--rounds',
        type=int,
        default=1,
        help='rounds of windows (1-16), each with another start delay',
    )
    a = ap.parse_args()
    drives = dict.fromkeys(range(8, 8 + a.nodes), '1581')
    pages = [page(slot) if slot < a.nodes else bytes(256) for slot in range(4)]
    sums = bytes(map(checksum, pages))
    OUT.mkdir(parents=True, exist_ok=True)
    prg, set_size = program(a)
    m = Mon(drives=drives, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(0xC000, 32, lambda r: r[7] == READY or r[0] == 0xEE)
        if res[7] != READY:
            print(f'STOPPED in phase {res[7]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}')
            sys.exit(1)
        want = bytes((i * 7 + i // 256 * 3 + 11) & 255 for i in range(a.blen))
        ok = check_drives(m, drives, 'broadcast', BROADCAST, want)
        ok &= check_drives(m, drives, 'windows', WINDOWS, b''.join(pages))
        cycles = elapsed(res, 12)
        print(f'wf_bcast: {cycles} C64 cycles for {a.blen} bytes, {cycles / a.blen:.1f} per byte')
        cycles = elapsed(m.mem(0xC0F0, 4))
        print(f'wf_kernel: {cycles} C64 cycles for its three variants ({set_size} bytes)')

        m.c('> c007 04')
        res = m.wait_for(0xC000, 32, finished, timeout=60 + 20 * a.rounds)
        got = m.mem(0xC100, 16 * a.rounds)
        bad = 0
        for r in range(a.rounds):
            line = got[16 * r :][: 4 * a.nodes]
            if line != sums * a.nodes:
                bad += 1
                print(f'round {r}: page sums {line.hex(" ", 4)}, want {sums.hex()} from every node')
        windows = [0xFFFF - word(res, 16 + 2 * i) for i in range(a.nodes)]
        calls = [0xFFFF - word(res, 24 + 2 * i) for i in range(a.nodes)]
        back = in_dos(m, drives)
        print(
            f'{a.nodes} nodes, {a.rounds} rounds: {bad} rounds with a wrong page; the last windows '
            f'{windows} C64 cycles after wf_peer (256 bytes each), wf_peer {calls}; nodes back in '
            f'DOS: {back}'
        )
        verdict(ok and not bad and res[0] == 0xAA and back)
    finally:
        m.close()


if __name__ == '__main__':
    main()
