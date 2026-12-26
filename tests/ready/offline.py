"""The ready-made drive programs (kernels/, docs/ready-made.md) without an emulator: both builds of
each against models.py, over many frames, parameters and ways to share the units out; and the program
of docs/ready-made.md, built.

    python3 tests/ready/offline.py [points3d balls3d rotozoom fractal particles]
"""

import random
import re
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / 'kernels'), str(ROOT / 'tools')]
import easy
import models
from kernelsim import Check, Kernel, KernelError, splits


def ball(count, seed=1):
    """an object: points as far out as they may be"""
    rng, out = random.Random(seed), bytearray()
    while len(out) < 3 * count:
        p = [rng.randrange(-120, 121) for _ in range(3)]
        if 60 <= sum(v * v for v in p) ** 0.5 <= 120:
            out += bytes(v & 0xFF for v in p)
    return bytes(out)


def turning(frame, rng):
    if frame < 24:  # small steps, then anything
        return bytes((frame * 3 & 255, frame * 2, 256 - frame & 255, 128, 128, 100))
    return bytes(rng.randrange(256) for _ in range(6))


def view(frame, rng):
    """a part of the Mandelbrot set: left, top, step, the most steps"""
    step = rng.choice((1, 5, 40, 130, 348))
    x, y = rng.randrange(-8192, 2048), rng.randrange(-5000, 5000)
    words = (-9830, -5120, 348) if frame == 0 else (x - 20 * step, y - 12 * step, step)
    return b''.join((w & 0xFFFF).to_bytes(2, 'little') for w in words) + bytes(
        (rng.choice((9, 24)),)
    )


def texture():
    rng = random.Random(2)
    return bytes(rng.choice((0, 0x55, 0xAA, 0xFF)) for _ in range(256))


def spin(frame, rng):
    if frame < 12:
        return bytes((frame * 5, 40 + frame * 8, 128, frame * 20 & 255))
    return bytes(rng.randrange(256) for _ in range(4))


def fountain(frame, rng):
    if frame < 12:
        return bytes((128, 180, 200 + frame, 100, 60))
    return bytes(rng.randrange(256) for _ in range(5))


# name: units, bytes a unit, the data and its label, the parameters of a frame
CASES = {
    'points3d': (64, 3, ball(64), 'object', turning),
    'balls3d': (12, 4, ball(12), 'object', lambda f, rng: turning(f, rng) + bytes((12,))),
    'rotozoom': (40, 25, texture(), 'texture', spin),
    'particles': (100, 3, b'', None, fountain),
    'fractal': (40, 25, b'', None, view),
}


def test(name, out):
    units, size, data, place, params = CASES[name]
    paths, labels = easy.kernels(ROOT / 'kernels' / f'{name}.s', out)
    model = getattr(models, name)
    for drive, path in paths.items():
        rng = random.Random(1)
        benches = [Kernel(path, drive, labels=labels[drive], seed=seed) for seed in (1, 2)]
        for bench in benches:
            if place:
                bench.mem.poke(easy.labels(path)[place], data)
        case = Check(benches, None, units, size, {})
        for n in range(40 if name != 'fractal' else 5):
            frame = n if n < 24 else rng.randrange(65536)
            p = params(n, rng)
            case.memo, case.model = {}, lambda f, u, p=p: model(f, u, p, data)
            ways = list(splits(units, rng))
            for bench in benches:
                for way in ways if n < 2 else [rng.choice(ways)]:
                    for node, runs in enumerate(way):
                        case.run(bench, frame, p, node, runs)
        print(name, case.summary())


def page(out):
    """the program of docs/ready-made.md"""
    text = (ROOT / 'docs' / 'ready-made.md').read_text()
    source = Path(out) / 'page.s'
    source.write_text(re.search(r'```asm\n(.*?)```', text, re.S)[1])
    easy.build(source, 'points3d', out)


def main():
    with TemporaryDirectory() as out:
        page(out)
        for name in sys.argv[1:] or CASES:
            try:
                test(name, out)
            except KernelError as error:
                sys.exit(f'FAIL {name}: {error}')
    print('PASS')


if __name__ == '__main__':
    main()
