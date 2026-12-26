"""The framework's loader in x64sc (host.s): four 1581s, raw tracks 61-80 filled with known bytes,
two loads checked byte for byte and timed.

    . .tools/env.sh
    python3 tests/loader/run.py [--irq] [--wake] [--boot] [--hook] [--pass] [--diskonly]

--wake      after ld_park, ld_wake (the loader again from the boot receiver), a load, then ld_dos:
            drive 8 in its DOS, drives 9-11 still in the receiver
--pass      after the second load, ld_wake's go and image while drive 8 still runs the loader:
            drives 9-11 take it, drive 8 must let it pass (it waits for ATN between commands), and
            the loads after it must be right. With --wake the same receivers get a second image, and
            the load after that is checked too
--boot      no cluster: drives 9-11 get the boot receiver by M-W and M-E, and src/c64/ldboot.s
            starts the loader from drive 8's DOS (without --irq)
--hook      the loader built with LDR_HOOK: wf_bghook and ld_hook count their calls and change A, X
            and Y; both must have been called, and every byte still be right
--diskonly  stream the last two sectors of track 61, then call wf_park with the loader's descriptor
            while drive 8 reads the next side; the ring is checked as well as the loads
"""

import argparse
import os
import random
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, tass
from harness import PAL_CLOCK, differ, elapsed, finished, in_dos, pcs, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'loader-test'
RESIDENT, SETUP = 0x6000, 0x5000
TSCRUNCH = os.environ.get('TSCRUNCH', ROOT / '.tools' / 'tscrunch' / 'tscrunch')
REQUESTS = [(61, 0, 12000, 0x1000), (63, 17, 9000, 0x8000)]  # track, sector, length, destination
RECEIVER = range(0x0300, 0x03A0)  # the boot receiver in a drive


def options():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    for name in ('irq', 'wake', 'boot', 'hook', 'pass', 'diskonly'):
        ap.add_argument('--' + name, action='store_true')
    a = ap.parse_args()
    a.passby = getattr(a, 'pass')
    if a.diskonly and (a.boot or a.hook):
        ap.error('--diskonly needs the cluster and cannot include hook')
    return a


def packed_file():
    """a compressible 16 KB for $4000, packed in place: (the bytes, the packed file's address, its
    bytes)"""
    text = b'THE QUICK BROWN FOX '
    plain = bytes((i * 7 // 13 + (i >> 9)) & 255 if i % 97 else text[i % 20] for i in range(16384))
    prg, packed = OUT / 'plain.prg', OUT / 'plain.ts'
    prg.write_bytes(bytes([0, 0x40]) + plain)
    subprocess.run([TSCRUNCH, '-q', '-i', prg, packed], check=True, stdout=subprocess.DEVNULL)
    data = packed.read_bytes()
    return plain, word(data), data[2:]


def raw_disk():
    """a D81 with known bytes on tracks 61-80"""
    rnd = random.Random(81)
    raw = bytes(rnd.randrange(256) for _ in range(20 * 40 * 256))
    return bytes(60 * 40 * 256) + raw


def program(a, address, length):
    """the host and the loader; address and length are the packed file's. Returns the host, the
    drive's loader"""
    parts = build(
        OUT,
        RESIDENT,
        SETUP,
        features=('diskonly', 'park81') if a.diskonly else ('park', *(('hook',) * a.hook)),
        setup_defines=(('WFF_FAMILY', 0), ('WFF_BOOT81', 1)),
    )
    ldr81 = tass(
        ROOT / 'src' / 'drive' / 'ldr81.s',
        OUT / 'ldr81.bin',
        [('BOOT81BIN', f'"{parts["boot81"]}"'), ('STATS', int(not a.wake))],
    )
    ldr = tass(
        ROOT / 'src' / 'c64' / 'ldr.s',
        OUT / 'ldr.prg',
        [('LDR_WAKE', int(a.wake or a.passby)), ('LDR_HOOK', int(a.hook))],
        prg=True,
    )
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'N3': length,
        'A3': f'${address:04x}',
        'IRQ': int(a.irq),
        'WAKE': int(a.wake),
        'PASSBY': int(a.passby),
        'BOOT': int(a.boot),
        'HOOK': int(a.hook),
        'BOOT81BIN': f'"{parts["boot81"]}"',
        'LDR81BIN': f'"{ldr81}"',
        'LDRPRG': f'"{ldr}"',
    }
    if a.diskonly:
        defines.update(DISKONLY=1, DISKBIN=f'"{parts["disk"]}"')
    c64 = ROOT / 'src' / 'c64'  # ldboot.s, for --boot
    prg = tass(HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True, include_dirs=(c64,))
    return prg, ldr81


def check_loads(m, requests, disk):
    """every request's bytes in C64 memory against the disk image"""
    ok = True
    for track, sector, length, address in requests:
        at = ((track - 1) * 40 + sector) * 256
        bad = differ(m.mem(address, length), disk[at : at + length])
        print(f'track {track} sector {sector}, {length} bytes to ${address:04x}: {bad} wrong')
        ok &= bad == 0
    return ok


def print_rate(res, irq):
    cycles = elapsed(res, 3)
    print(
        f'the first load: {cycles} cycles, {12000 / (cycles / PAL_CLOCK) / 1024:.1f} KB a second'
        + (' (with the interrupt)' if irq else '')
    )


def check_image(m, path):
    """after ld_wake drives 9-11 hold the loader: ld_wake pads it to four pages, with a 64-byte
    mover at $0c00"""
    image, ok = Path(path).read_bytes().ljust(1024, b'\0'), True
    for dev in (9, 10, 11):
        bad = differ(m.mem(0x0900, 768, dev=dev) + m.mem(0x0C40, 256, dev=dev), image)
        print(f'drive {dev} after ld_wake: {bad} of 1024 loader bytes wrong')
        ok &= bad == 0
    return ok


def check_drives(m, in_dos_8):
    """where the drives are at the end: drive 8 in its DOS or, like the others, in the receiver"""
    print(
        'drives:',
        pcs(m, range(8, 12)),
        '(drive 8 in its DOS, $8000 on; 9-11 in the boot receiver)'
        if in_dos_8
        else '(all in the boot receiver at $03xx: parked)',
    )
    parked = [d for d in range(8, 12) if d != 8 or not in_dos_8]
    ok = all((m.pc(dev=d) or 0) in RECEIVER for d in parked)
    return ok and (not in_dos_8 or in_dos(m, {8: '1581'}))


def main():
    a = options()
    OUT.mkdir(parents=True, exist_ok=True)
    plain, address, packed = packed_file()
    prg, ldr81 = program(a, address, len(packed))
    raw = raw_disk()
    disk = bytearray(raw)
    at = 69 * 40 * 256  # the packed file, from track 70 on
    disk[at : at + len(packed)] = packed
    path = OUT / 'raw.d81'
    path.write_bytes(disk)
    m = Mon(
        drives=dict.fromkeys(range(8, 12), '1581'),
        disks={8: str(path)},
        autostart=str(prg),
        inject=True,
    )
    try:
        res = m.wait_for(0xC000, 8, finished, timeout=150)
        if res[0] != 0xAA:
            print(f'STOPPED: phase {res[7]}, result ${res[0]:02x}, C64 pc ${m.pc():04x}')
            print('drives:', pcs(m, range(8, 12)))
            sys.exit(1)
        m.c('bank ram', 0.3)
        requests = list(REQUESTS)
        if a.diskonly:  # the two pages in the ring at wf_park
            requests.insert(0, (61, 38, 512, 0xC400))
        ok = check_loads(m, requests, raw)
        print_rate(res, a.irq)
        bad = differ(m.mem(0x4000, len(plain)), plain)
        ok &= bad == 0
        print(
            f'a TSCrunch file ({len(packed)} bytes at ${address:04x}) unpacked in place: '
            f'{bad} of {len(plain)} bytes wrong'
        )
        if a.wake:
            print('after ld_wake:')
            ok &= check_loads(m, [(63, 17, 4000, 0xB000)], raw)
            m.run(3)
        else:
            ms_low, ms_high, sides, again = m.mem(0x4D, 4, dev=8)
            print(
                f'drive 8, all loads: {sides} sides read in {ms_low | ms_high << 8} ms, {again} '
                'sector reads tried again'
            )
        if a.hook:
            calls = m.mem(0xC010, 4)
            install, loads = word(calls), word(calls, 2)
            print(f'wf_bghook called {install} times (wf_install), ld_hook {loads} (the loads)')
            ok &= install > 0 and loads > 0
        if a.passby or a.wake:
            ok &= check_image(m, ldr81)
        verdict(ok & check_drives(m, a.wake))
    finally:
        m.close()


if __name__ == '__main__':
    main()
