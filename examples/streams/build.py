"""Build the disk streams example: the framework (feature diskonly: disk streams only), the digi and
the pictures, the C64 program and three disk images.

    python3 examples/streams/build.py [--check]

Writes build/streams/streams.prg and the disks streams8.d81 (the program, the digi's even pages),
streams9.d81 (its odd pages) and streams10.d81 (the pictures). --check adds a running checksum of
the played samples to the program (the test, run.py).
"""

import argparse
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'examples')]
import diskimg
from bypath import load
from shades import level

wulf64 = load('tools/build.py')  # the framework's builder

OUT = os.path.join(ROOT, 'build', 'streams')
SETUP, RESIDENT = 0x1200, 0x2200  # the program below $1200, the framework from there on
PAL_HZ = 985248
PERIOD = 197  # CIA 2 timer A: a sample every 197 cycles, 5001 Hz
SECONDS = 30
TRACK = 1  # every stream from track 1 sector 0
RLEN_D, RLEN_P = 21, 10  # ring lengths in pages: the digi's two, the pictures'
RINGP = 0x8800  # the pictures' ring: free RAM in picture A's VIC bank

# ---- the digi: 4-bit samples, one a byte, an arpeggio over Am F C G with a bass ----

NOTE = {'A2': 110.0, 'F2': 87.31, 'C3': 130.81, 'G2': 98.0}
CHORDS = [
    ('A2', (220.0, 261.63, 329.63, 440.0)),
    ('F2', (174.61, 220.0, 261.63, 349.23)),
    ('C3', (196.0, 261.63, 329.63, 392.0)),
    ('G2', (196.0, 246.94, 293.66, 392.0)),
]


def digi():
    rate = PAL_HZ / PERIOD
    n = int(SECONDS * rate)
    step = 60 / 132 / 2  # eighth notes at 132 beats a minute
    out = []
    rnd = random.Random(64)
    for i in range(n):
        t = i / rate
        k = int(t / step)  # the eighth note
        bar = (k // 8) % 4
        root, arp = CHORDS[bar]
        tn = t - k * step
        f = arp[(0, 1, 2, 3, 2, 1, 2, 3)[k % 8]] * (2 if (k // 32) % 2 else 1)
        lead = math.exp(-tn * 9) * (1 if (t * f) % 1 < 0.5 else -1) * 0.5  # a plucked square
        tb = t - (k // 4) * step * 4
        bass = math.exp(-tb * 2.5) * (2 * abs(2 * ((t * NOTE[root]) % 1) - 1) - 1) * 0.6  # triangle
        fade = min(1, t / 0.5, (SECONDS - t) / 1.5)
        v = (lead + bass) * fade * 0.55
        out.append(max(0, min(15, int(7.5 + v * 7.5 + rnd.random() - 0.5))))
    pages = (len(out) + 255) // 256
    pages += pages % 2  # an even count: the two drives' streams the same length
    return bytes(out) + bytes([8]) * (pages * 256 - len(out))


# ---- the pictures: 160 x 200 multicolour bitmaps, four colours each, from formulas ----


def mandel(x, y):
    c = complex(-2.1 + x * 2.9, -1.25 + y * 2.5)
    z = 0
    for i in range(40):
        z = z * z + c
        if abs(z) > 2:
            return (i / 40) ** 0.5
    return 0.0


def plasma(x, y):
    return (
        math.sin(x * 11) + math.sin(y * 9 + x * 4) + math.sin(math.hypot(x - 0.5, y - 0.5) * 22) + 3
    ) / 6


def tunnel(x, y):
    dx, dy = x - 0.5, (y - 0.5) * 1.25
    r = math.hypot(dx, dy) + 1e-6
    a = math.atan2(dy, dx)
    return ((1 / r * 0.6 + a / math.pi * 2) % 1) * min(1, r * 3)


def sunset(x, y):
    if y < 0.62:
        d = math.hypot(x - 0.5, (y - 0.48) * 1.25)
        if d < 0.2 and not (y > 0.4 and int((y - 0.4) * 60) % 2):
            return 1.0
        return 0.55 - y * 0.7
    return (0.3 + 0.25 * math.sin(y * 90 + math.sin(x * 40))) * (
        1 if abs(x - 0.5) < 0.2 - (y - 0.62) * 0.2 else 0.5
    )


def floor(x, y):
    if y < 0.45:
        return 0.35 + y
    z = 0.2 / (y - 0.43)
    u = (x - 0.5) * z * 4
    return (0.8 if (int(z * 6) + int(u + 50)) % 2 else 0.15) * min(1, (y - 0.45) * 4)


def spiral(x, y):
    dx, dy = x - 0.5, (y - 0.5) * 1.25
    a = math.atan2(dy, dx)
    r = math.hypot(dx, dy)
    return (math.sin(a * 6 + r * 30) + 1) / 2 * max(0, 1 - r * 1.3) + 0.1


PICTURES = [
    (mandel, (0, 6, 14, 1)), (plasma, (9, 2, 8, 7)), (tunnel, (0, 11, 12, 15)),
    (sunset, (6, 4, 10, 7)), (floor, (0, 5, 13, 1)), (spiral, (0, 2, 10, 1)),
]  # fmt: skip


def picture(f, colours):
    """40 pages: the bitmap, the screen (colours 1 and 2), the colour RAM (colour 3), the
    background (colour 0) at +1000 of the colour pages"""
    bitmap = bytearray(8192)
    for y in range(200):
        for x in range(160):
            v = max(0.0, min(1.0, f((x + 0.5) / 160, (y + 0.5) / 200)))
            at = (y // 8 * 40 + x // 4) * 8 + y % 8
            bitmap[at] = bitmap[at] << 2 & 255 | level(v * 47, x, y)
    screen = bytes([colours[1] << 4 | colours[2]]) * 1000 + bytes(24)
    colour = bytes([colours[3]]) * 1000 + bytes([colours[0]]) + bytes(23)
    return bytes(bitmap) + screen + colour


def pictures():
    return b''.join(picture(f, c) for f, c in PICTURES)


def build(check=False):
    os.makedirs(OUT, exist_ok=True)
    # The resident part's 8 bytes of zero page at $f0 (zp=), so that streams.s keeps $fb-$fe.
    # The streams-only profile (feature diskonly): the resident part is about 3.4 KiB
    fw = wulf64.build(OUT, resident=RESIDENT, setup=SETUP, zp=0xF0, features=('diskonly',))
    end = wulf64.label(os.path.join(OUT, 'resident.lbl'), 'wf_resident_end')
    ring = (end + 255) >> 8  # the digi's rings from the page after the framework
    assert ring + 2 * RLEN_D <= 0x80, f'the rings do not fit below $8000 (framework to ${end:04x})'
    d = digi()
    pics = pictures()
    half = len(d) // 512  # pages a digi stream
    even = b''.join(d[p * 256 : p * 256 + 256] for p in range(0, 2 * half, 2))
    odd = b''.join(d[p * 256 : p * 256 + 256] for p in range(1, 2 * half, 2))
    open(os.path.join(OUT, 'digi.bin'), 'wb').write(d)
    open(os.path.join(OUT, 'pictures.bin'), 'wb').write(pics)
    prg = os.path.join(OUT, 'streams.prg')
    defines = {
        'WF_RESIDENT': f'${RESIDENT:04x}',
        'WF_SETUP': f'${SETUP:04x}',
        'SETUPPRG': f'"{fw["setup"]}"',
        'RESPRG': f'"{fw["resident"]}"',
        'DISKBIN': f'"{fw["disk"]}"',
        'CHECK': int(check),
        'RINGA': f'${ring:02x}00',
        'RINGB': f'${ring + RLEN_D:02x}00',
        'RINGP': f'${RINGP:04x}',
        'RLEN_D': RLEN_D,
        'RLEN_P': RLEN_P,
        'PERIOD': PERIOD,
        'DPAGES': half,
        'NPICS': len(PICTURES),
        'TRACK': TRACK,
    }
    wulf64.tass(
        os.path.join(HERE, 'streams.s'),
        prg,
        defines.items(),
        labels=os.path.join(OUT, 'streams.lbl'),
        prg=True,
    )
    data = open(prg, 'rb').read()
    diskimg.write_d81(
        os.path.join(OUT, 'streams8.d81'),
        'wulf64 streams',
        [('streams', data)],
        raw=[(TRACK, 0, even)],
    )
    diskimg.write_d81(
        os.path.join(OUT, 'streams9.d81'), 'wulf64 streams', [], raw=[(TRACK, 0, odd)]
    )
    diskimg.write_d81(
        os.path.join(OUT, 'streams10.d81'), 'wulf64 streams', [], raw=[(TRACK, 0, pics)]
    )
    return prg


if __name__ == '__main__':
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument(
        '--check', action='store_true', help='a checksum of the played samples (run.py)'
    )
    prg = build(ap.parse_args().check)
    print(prg)
