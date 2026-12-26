"""The raster chain and the flip service (tools/raster.py) in x64sc, no drives: 25 splits writing
$d021, the colour RAM chase, 8 player calls per frame, flips between two buffers.

    . .tools/env.sh
    python3 tests/raster/run.py     # MON_MODEL=ntsc or oldntsc: on that C64

Checks the player calls against the frames, colour RAM against the shown buffer, and every pixel of
a screenshot: each row's background (right half) and colour RAM (left half) colour, every row a
different pair. The chains: for this C64 alone, for both, for both with ntsc_skip, the same with
poll.
"""

import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
import raster
from build import tass
from harness import differ, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'raster'
MODEL = os.environ.get('MON_MODEL', '')
NTSC = MODEL in ('ntsc', 'oldntsc')
TOP = 23 if NTSC else 35  # x64sc's screenshots: the picture's first line


def picture_faults(path):
    """The 25 rows in a screenshot, their left half colour RAM and their right half the background:
    (colours seen, colours with a wrong pixel, whether the picture is where we look and every
    colour differs)"""
    from PIL import Image

    image = Image.open(path).convert('RGB')
    pixels, left = image.load(), (image.size[0] - 320) // 2
    seen, border = {}, pixels[2, TOP + 100]
    for y in range(200):
        for x in range(320):
            colour = (y // 8 + (9 if x < 160 else 5)) & 15
            seen.setdefault(colour, set()).add(pixels[left + x, TOP + y])
    in_place = all(pixels[left + x, y] == border for y in (TOP - 1, TOP + 200) for x in range(320))
    clean = [min(v) for v in seen.values() if len(v) == 1]
    return len(seen), len(seen) - len(clean), in_place and len(set(clean)) == len(clean)


def check(system, skip, poll):
    """one chain"""
    OUT.mkdir(parents=True, exist_ok=True)
    source, shot = OUT / 'chain.inc', OUT / 'shot.bmp'
    source.write_text(
        raster.chain(
            [(50 + 8 * r, ('$d021',)) for r in range(25)],
            ticks=8,
            flip=251,
            colram=True,
            system=system,
            ntsc_skip=skip,
            poll=poll,
        )
    )
    prg = tass(HERE / 'host.s', OUT / 'host.prg', [('CHAININC', f'"{source}"')], prg=True)
    m = Mon(drives={}, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(0xC000, 8, lambda r: r[0] == 0xAA, timeout=90)
        assert res[0] == 0xAA, ('not done', res.hex(), hex(m.pc() or 0))
        colour_ram = bytes(b & 15 for b in m.mem(0xD800, 1000))
        m.c(f'screenshot "{shot}" 0', 1.0)
    finally:
        m.close()
    frames, ticks, shown, polls = word(res, 1), word(res, 3), res[5], word(res, 6)
    want = 8 * frames
    if NTSC and skip:
        want = want * (skip - 1) // skip
    # every tick polls, those without the player too; a tick played late shares the poll of the
    # one it waited for
    polls_ok = 7 * frames < polls <= 8 * frames if poll else not polls
    cells = differ(colour_ram, bytes((r + 9) & 15 for r in range(25) for _ in range(40)))
    colours, faults, good = picture_faults(shot)
    ok = abs(ticks - want) <= 8 and shown == 1 and polls_ok and not cells and not faults and good
    print(
        f'{"PASS" if ok else "FAIL"} chain for {system}{f", ntsc_skip={skip}" if skip else ""}, '
        f'on {MODEL or "pal"}: frames {frames}, player calls {ticks} ({want} +- 8), '
        f'{f"polls {polls}, " if poll else ""}buffer {shown} shown, {cells} colour RAM cells of '
        f'the other one, {colours} colours, {faults} of them with a wrong pixel',
        flush=True,
    )
    return ok


def main():
    own = 'ntsc' if NTSC else 'pal'
    chains = ((own, 0, False), ('both', 0, False), ('both', 6, False), ('both', 6, True))
    verdict(all([check(*chain) for chain in chains]))


if __name__ == '__main__':
    main()
