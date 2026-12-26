"""Disk streams through the C64 API (docs/disk-streams.md) in x64sc, on one to four 1581s: a
WF_DISK job, wf_frame and wf_service, the program (api.s) emptying one ring per stream. Every byte
is checked against the D81 images, which run.py makes the same way.

    . .tools/env.sh
    python3 tests/disk/api.py [--nodes 1-4] [--pages N] [--ring N] [the options below]

What the C64 does meanwhile:
--throttle N    stream 0's ring is emptied only every N-th pass: it fills and is skipped, and the
                others must finish while stream 0 still has pages to come
--irq           a raster interrupt with a tune's load (about 39% of the CPU)
--poll PAGES    that interrupt serves the streams with wf_poll, PAGES pages a step (job +4); the
                program only empties the rings
--nmi CYCLES    from wf_frame on, a CIA 2 timer NMI every CYCLES cycles that writes $d418

The build (features of tools/build.py):
--fast          the unrolled page receiver (job +15)
--xor           diskxor: the images xored with the bus constant (diskimg.bus_constant)
--prio          diskprio
--park          park81: wf_park instead of wf_uninstall at the end; drive 8 must be back in its DOS,
                the others in the boot receiver
--map           diskmap with a test map, a permutation, so that any byte left out of it or mapped
                twice shows. The streams of drives 9 and 11 ask for it (WF_DK_MAP) and must arrive
                mapped, those of drives 8 and 10 as they are on the disk
--diskonly      disk streams alone
--combined      WF_STREAM and the WF_T_EOR gather beside the disk streams

Cases:
--error         the last stream starts at track 80 sector 30 and runs past the disk's end: it must
                end with WF_DK_ERROR after its 10 readable pages while the others complete
--cancel WHEN   stop at spin-up (start) or with the first ring full (full); the ring is checked
                against the image, and each node's state after wf_park or wf_uninstall
--idle          the nodes compute in their waits (idle.inc, WF_JF_IDLE): each node's count of
                products and their sum must match a model
--no-flag       with --idle, without WF_JF_IDLE: the computing nodes miss most of the fast markers
                and the C64 asks again at its next step, so the streams complete, much more slowly
--measure       only the time to the first page and the rate from there on, for long streams
                (--pages 400); nothing is copied or checked

On a timeout it prints the C64's and the drives' PCs and records.
"""

import argparse
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE.parent), str(ROOT / 'tools')]
from build import build, label, tass
from diskimg import bus_constant, xor_data
from harness import differ, finished, nearest, verdict, word
from mon import Mon
from run import STARTS, d81, expected

DD00 = 3  # $DD00's bits 0-2 while api.s runs (the KERNAL's: VIC bank 0, RS-232 output low)
OUT = ROOT / 'build' / 'disk-api'
RESIDENT, SETUP = 0x6000, 0x5000
RESULT = 0x0400
WF_DK_DONE, WF_DK_ERROR = 0x80, 0x40
MAP = bytes((x * 167 + 89) & 255 for x in range(256))  # --map: a permutation


def options():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument('--pages', type=int, default=0)
    ap.add_argument('--ring', type=int, default=4)
    ap.add_argument('--throttle', type=int, default=1)
    ap.add_argument('--error', action='store_true')
    ap.add_argument(
        '--nmi',
        type=int,
        default=0,
        metavar='CYCLES',
        help="a CIA 2 timer NMI every CYCLES cycles from wf_frame on (126: the rate of DRIVE BY's film)",
    )
    ap.add_argument('--irq', action='store_true', help="a raster interrupt with a tune's load")
    ap.add_argument(
        '--poll',
        type=int,
        default=0,
        metavar='PAGES',
        help='wf_poll from the interrupt (implies --irq), steps of PAGES pages (job +4)',
    )
    ap.add_argument(
        '--fast',
        action='store_true',
        help='the unrolled page receiver (job +15): at $3000, over '
        'the setup part (not needed after wf_install); with --measure at $ab00',
    )
    ap.add_argument(
        '--idle',
        action='store_true',
        help='the nodes compute in their waits (tests/disk/idle.inc, WF_JF_IDLE): their products checked',
    )
    ap.add_argument(
        '--no-flag',
        action='store_true',
        help='with --idle, the job without WF_JF_IDLE: computing nodes miss most markers (slower)',
    )
    profile = ap.add_mutually_exclusive_group()
    profile.add_argument(
        '--diskonly',
        action='store_true',
        help='disk streams only, including rejection of bad records and unsupported calls',
    )
    profile.add_argument('--combined', action='store_true', help='also build with stream and eor')
    ap.add_argument(
        '--xor',
        action='store_true',
        help='feature diskxor: the images xored with the bus constant, the receiver without its eor',
    )
    ap.add_argument(
        '--prio', action='store_true', help='feature diskprio: the stream with the most room first'
    )
    ap.add_argument(
        '--park',
        action='store_true',
        help='feature park81: wf_park at the end; drive 8 in its DOS, the others in the boot receiver',
    )
    ap.add_argument(
        '--cancel',
        choices=('start', 'full'),
        help='stop with disk reads in progress or a full ring',
    )
    ap.add_argument(
        '--measure', action='store_true', help='pages not copied or checked: timing only'
    )
    ap.add_argument(
        '--map', action='store_true', help='feature diskmap: drives 9 and 11 map their streams'
    )
    a = ap.parse_args()
    if a.cancel and (a.poll or a.nmi or a.measure or a.error or a.throttle != 1):
        ap.error('--cancel needs mainline servicing without timing, error or throttle options')
    return a


class Case:
    """One run: what the options ask for, the framework built for it, the streams and their disks"""

    def __init__(self, a):
        self.a, self.nodes = a, a.nodes
        self.mapped = 0b1010 & ((1 << a.nodes) - 1) if a.map else 0  # the nodes that map
        self.parts = build(
            OUT,
            RESIDENT,
            SETUP,
            features=self.features(),
            disk_idle=HERE / 'idle.inc' if a.idle else None,
            disk_map=self.map_file() if a.map else None,
        )
        end = label(OUT / 'resident.lbl', 'wf_resident_end')
        self.dest = (end + 255) & ~255  # the pages the program copies out of the rings
        room = 0xD000 - self.dest
        self.pages = a.pages or min(70, room // 256 // a.nodes)
        assert a.measure or a.nodes * self.pages * 256 <= room, (
            f'the streams do not fit ${self.dest:04x}-$cfff'
        )
        assert a.cancel != 'full' or self.pages >= a.ring, '--cancel full needs a full ring'
        self.starts = [(3, 15), (40, 38), (20, 0), (55, 7)] if a.measure else list(STARTS)
        self.starts = self.starts[: a.nodes]
        if a.error:
            self.starts[-1] = (80, 30)
        self.drives = {8 + i: '1581' for i in range(a.nodes)}
        self.disks = {dev: self.disk(dev) for dev in self.drives}

    def features(self):
        a = self.a
        chosen = ['diskonly' if a.diskonly else 'disk']
        chosen += [
            name
            for name, wanted in (
                ('diskxor', a.xor),
                ('diskprio', a.prio),
                ('park81', a.park),
                ('diskmap', a.map),
            )
            if wanted
        ]
        return (*chosen, *(('free', 'stream', 'eor') if a.combined else ()))

    def map_file(self):
        """the nodes map the bytes on the disk: with diskxor, the stored ones"""
        k = bus_constant(DD00) if self.a.xor else 0
        path = OUT / 'map.bin'
        path.write_bytes(bytes(MAP[b ^ k] ^ k for b in range(256)))
        return path

    def disk(self, dev):
        data = d81(dev)
        path = OUT / f'stream{dev}.d81'
        path.write_bytes(xor_data(data, bus_constant(DD00)) if self.a.xor else data)
        return str(path)

    def want(self, i, pages):
        """what stream i delivers in its first pages"""
        data = expected(8 + i, *self.starts[i], pages)
        return data.translate(MAP) if self.mapped >> i & 1 else data

    def program(self):
        a = self.a
        receiver = (0xAB00 if a.measure else 0x3000) if a.fast else 0
        defines = {
            'WF_RESIDENT': f'${RESIDENT:04x}',
            'WF_SETUP': f'${SETUP:04x}',
            'WF_ZP': '$f8',
            'NODES': a.nodes,
            'PAGES': self.pages,
            'RLEN': a.ring,
            'THROTTLE': a.throttle,
            'MEASURE': int(a.measure),
            'RXBUF': f'${receiver:04x}',
            'IDLE': int(a.idle),
            'DISKONLY': int(a.diskonly),
            'IDLEFLAG': int(a.idle and not a.no_flag),
            'IRQ': int(a.irq or a.poll > 0),
            'NMI': a.nmi,
            'PARK': int(a.park),
            'POLL': a.poll,
            'DEST': f'${self.dest:04x}',
            'CANCEL': (None, 'start', 'full').index(a.cancel),
            'MAPS': self.mapped,
            'STARTS': '[' + ', '.join(str(v) for t in self.starts for v in t) + ']',
            'DISKBIN': f'"{self.parts["disk"]}"',
            'SETUPPRG': f'"{self.parts["setup"]}"',
            'RESPRG': f'"{self.parts["resident"]}"',
        }
        return tass(
            HERE / 'api.s', OUT / 'api.prg', defines.items(), prg=True, labels=OUT / 'api.lbl'
        )


def idle_products(m, nodes):
    """--idle: the products the nodes computed in their waits (idle.inc), against a model"""
    ok = True
    for dev in range(8, 8 + nodes):
        z = m.mem(0x60, 13, dev=dev)
        got, count = word(z, 7), int.from_bytes(z[9:13], 'little')
        factor = total = 0
        for _ in range(count):
            factor = (5 * factor + 1) & 255
            total = (total + factor * (factor ^ 0xA7)) & 0xFFFF
        good = count > 0 and got == total
        ok &= good
        print(
            f'drive {dev}: {count} products computed in its waits, their sum ${got:04x} '
            f"(the model's ${total:04x}){'' if good else '  WRONG'}"
        )
    return ok


def explain(m, case, res):
    """for a run that stopped: where the C64 and the drives are, and the streams' records"""
    print('C64:', nearest(OUT / 'resident.lbl', m.pc(), 0x6000, 0x9000))
    table = m.mem(label(OUT / 'api.lbl', 'table'), 1 + 12 * case.nodes)
    for i in range(case.nodes):
        r = table[1 + 12 * i :][:12]
        print(f'  stream {i}: status ${r[7]:02x} write {r[8]} read {r[9]} left {word(r, 10)}')
    for dev in case.drives:
        v = m.mem(0x40, 26, dev=dev)
        where = nearest(OUT / 'disk81.lbl', m.pc(dev=dev) or 0, 0x0200, 0x0800)
        print(
            f'  drive {dev}: {where} left {word(v, 2)} page read {v[18]} pointer ${word(v, 8):04x}'
        )
    emptied = list(res[8 : 8 + case.nodes])
    sys.exit(f'FAIL: state ${res[0]:02x}, code {res[1]}, pages emptied {emptied}')


def check_cancelled(m, case, res):
    """--cancel: each ring against the image, and what is left of each stream"""
    a, ok = case.a, True
    records = m.mem(label(OUT / 'api.lbl', 'table') + 1, case.nodes * 12)
    ring = label(OUT / 'api.lbl', 'RING')
    full = a.ring - 1 if a.cancel == 'full' else 0
    for i in range(case.nodes):
        r = records[i * 12 :][:12]
        status, write, read, left = r[7], r[8], r[9], word(r, 10)
        ok &= read == status == 0 and write == res[32 + i] and write <= full
        ok &= left == case.pages - write
        if i == 0:
            ok &= write == full
        if 0 < write < a.ring:
            ok &= m.mem(ring + i * a.ring * 256, write * 256) == case.want(i, write)
        print(f'drive {8 + i}: cancelled with {write} pages in the ring, {left} outstanding')
    return ok


def check_streams(m, case, res):
    """every stream's pages, status and bytes"""
    a, ok = case.a, True
    for i, (track, sector) in enumerate(case.starts):
        past_end = a.error and i == case.nodes - 1 and case.pages > 10
        want_pages = 10 if past_end else case.pages
        want_status = WF_DK_ERROR if past_end else WF_DK_DONE
        pages, status = res[8 + i] | res[24 + i] << 8, res[12 + i]
        wrong = 0
        if not a.measure:
            data = m.mem(case.dest + i * case.pages * 256, want_pages * 256)
            want = case.want(i, want_pages)
            wrong = differ(data, want)
            for page in range(want_pages):
                at = slice(page * 256, page * 256 + 256)
                if data[at] != want[at]:
                    print(f'  page {page}: {differ(data[at], want[at])} wrong')
        ok &= wrong == 0 and pages == want_pages and status == want_status
        print(
            f'drive {8 + i}: track {track} sector {sector}'
            f'{" (mapped)" if case.mapped >> i & 1 else ""}: {pages} pages emptied (want '
            f'{want_pages}), status ${status:02x} (want ${want_status:02x}), {wrong} bytes wrong'
        )
    return ok


def check_drives(m, case):
    """after wf_park drive 8 is in its DOS and the others in the boot receiver; after
    wf_uninstall all are in their DOS"""
    ok = True
    receiver = Path(case.parts['boot81']).read_bytes()
    m.run(1)
    for dev in case.drives:
        pc = m.pc(dev=dev) or 0
        parked = case.a.park and dev != 8
        if parked:
            good = 0x300 <= pc < 0x300 + len(receiver)
            good &= m.mem(0x300, len(receiver), dev=dev) == receiver
        else:
            good = pc >= 0x8000
        print(
            f'drive {dev}: ${pc:04x} (expected {"boot receiver" if parked else "DOS"})'
            + ('' if good else ' WRONG')
        )
        ok &= good
    return ok


def seconds(tod):
    """a CIA time of day: minutes, seconds, tenths, in BCD"""
    m, s, tenths = ((v >> 4) * 10 + (v & 15) for v in tod)
    return m * 60 + s + tenths / 10


def print_rates(case, res):
    total = sum(res[8 + i] | res[24 + i] << 8 for i in range(case.nodes)) * 256
    whole, first = seconds(res[5:8]), seconds(res[20:23])
    print(f'{total} bytes in {whole:.1f} s: {total / max(whole, 0.1) / 1024:.1f} KB/s')
    rate = (total - 256) / max(whole - first, 0.1) / 1024
    print(f'first page after {first:.1f} s; from there {rate:.1f} KB/s')


def main():
    a = options()
    OUT.mkdir(parents=True, exist_ok=True)
    case = Case(a)
    m = Mon(drives=case.drives, disks=case.disks, autostart=str(case.program()), inject=True)
    try:
        timeout, ok = float(os.environ.get('API_TIMEOUT', 600)), True
        idle_ready = 0xBB  # the program waits before wf_uninstall
        res = m.wait_for(
            RESULT, 40, lambda r: finished(r) or r[0] == idle_ready, timeout=timeout, step=1
        )
        if res[0] == idle_ready:
            ok &= idle_products(m, case.nodes)
            m.c(f'> {RESULT + 31:04x} 01', 0.3)
            res = m.wait_for(RESULT, 40, finished, timeout=timeout, step=1)
        if res[0] != 0xAA:
            explain(m, case, res)
        ok &= res[4] == case.nodes
        m.c('bank ram', 0.3)
        ok &= (check_cancelled if a.cancel else check_streams)(m, case, res)
        m.c('bank cpu', 0.3)
        if a.park or a.cancel:
            ok &= check_drives(m, case)
        if not a.cancel:
            print_rates(case, res)
        if a.throttle > 1 and case.nodes > 1:
            left = word(res, 16)
            print(f'stream 0 had {left} pages to come when the others were done')
            ok &= 0 < left < 0xFFFF
        verdict(ok)
    finally:
        m.close()


if __name__ == '__main__':
    main()
