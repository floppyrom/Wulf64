"""The ready-made drive programs in x64sc: the programs of examples/ready, every byte that comes back
against models.py, with the parameters and the data that the C64 sent.

    . .tools/env.sh && python3 tests/ready/run.py [points3d] [--types 1541,1571,1581] [--frames 12]
                                                  [--shots FOLDER] [--kickass]

It prints how many frames a second the drives and the bus manage, from wulf_frame to the last byte.
--kickass: the same for KickAssembler (KICKASS_JAR: the path of KickAss.jar), rotozoom with
examples/kickass/rotozoom.asm, the others with a small program that uses their macros. --shots: the
screen at the end of each frame, which still shows the one before it.
"""

import argparse
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / d) for d in ('kernels', 'tests', 'tests/short', 'tools')]
import easy
import kickass
import models
from harness import PAL_CLOCK, verdict
from mon import Frames

RESULT, SCREENS = 0x5000, (0x3000, 0x3400)
# name: units, bytes a unit, parameters, the label of the data and its length
PROGRAMS = {
    'points3d': (64, 3, 6, 'object', 192),
    'balls3d': (8, 4, 7, 'cube', 24),
    'rotozoom': (40, 25, 4, 'disk', 256),
    'fractal': (40, 25, 7, None, 0),
    'particles': (85, 3, 5, None, 0),
}


KICKASS = """
#define WULF_READY
.const wulf_ready = "{name}"
#import "wfeasy.asm"
#import "wfready.asm"
        BasicUpstart2(start)
start:  wulf_start()
        {data}
        {name}({to})
        ldx #parameters_end - parameters - 1
!:      lda parameters,x
        sta wulf_param,x
        dex
        bpl !-
loop:   wulf_frame()
        wulf_wait()
shown:  {next}
        inc wulf_param
        jmp loop
parameters:
        .byte {parameters}
parameters_end:
cube:
object: .fill 192, 13 * i & 63
flip:   lda wulf_number                 // (the fractal's test looks at two screens in turn)
        and #1
        bne odd
        wulf_dest($3400)
        rts
odd:    wulf_dest($3000)
        rts
#import "wfend.asm"
"""


def build(name, out, kick):
    """the program and its labels"""
    source = ROOT / 'examples' / 'ready' / f'{name}.s'
    if not kick:
        prg = easy.build(source, name, out)
        return prg, easy.labels(prg)
    if name == 'rotozoom':
        source = ROOT / 'examples' / 'kickass' / 'rotozoom.asm'
    else:
        parameters, data, to, following = {
            'points3d': ('1, 2, 3, 150, 128, 100', 'points3d_object(object, 64)', '$5000, 64', ''),
            'balls3d': ('1, 2, 3, 150, 128, 100, 8', 'balls3d_object(cube, 8)', '$5000, 8', ''),
            'fractal': ('$9a, $d9, $b0, $ef, $5c, $01, 20', '', '$3000', 'jsr flip'),
            'particles': ('128, 190, 220, 120, 200', '', '$5000, 85', ''),
        }[name]
        source = Path(out) / f'{name}.asm'
        text = KICKASS.format(
            name=name, parameters=parameters, data=data, to=to, next=following or 'nop'
        )
        source.write_text(text)
    prg = kickass.build(source, out)
    return prg, kickass.labels(prg)


def results(m, name, frame):
    """the frame's units as the C64 has them"""
    units, size, *_ = PROGRAMS[name]
    if name in ('rotozoom', 'fractal'):
        screen = m.mem(SCREENS[frame & 1], 1000)
        return [screen[u::40] for u in range(units)]
    data = m.mem(RESULT, units * size)
    return [data[u * size :][:size] for u in range(units)]


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('name', nargs='?', default='points3d', choices=PROGRAMS)
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--frames', type=int, default=12)
    ap.add_argument('--shots', type=Path)
    ap.add_argument('--kickass', action='store_true')
    a = ap.parse_args()
    if a.kickass and kickass.missing():
        print(f'skipped: {kickass.missing()}')
        return
    units, _, count, place, length = PROGRAMS[a.name]
    model, wrong, cycles = getattr(models, a.name), 0, 0
    with TemporaryDirectory() as out:
        prg, labels = build(a.name, out, a.kickass)
        m = Frames(prg, a.types.split(','), labels)
        try:
            data = m.mem(m.labels[place], length) if place else None
            for n in range(a.frames):
                if n:  # from the start of the frame
                    m.c(f'until {m.labels["loop"]:04x}', 60)
                    start = m.clock()
                frame = m.frame()
                if n:
                    cycles += m.clock() - start
                if n == 0 and place:
                    data = m.mem(m.labels[place], length)
                p = m.mem(m.labels['wulf_param'], count)
                got = results(m, a.name, frame)
                wrong += sum(got[u] != model(frame, u, p, data) for u in range(units))
                if a.shots:
                    a.shots.mkdir(parents=True, exist_ok=True)
                    m.c(f'screenshot "{a.shots.resolve()}/{a.name}{n:03}.bmp" 0', 1.5)
            nodes = m.nodes()
        finally:
            m.close()
    speed = PAL_CLOCK * (a.frames - 1) / cycles
    print(f'{a.name} on {a.types}: {a.frames} frames, {wrong} units wrong; {speed:.1f} a second')
    verdict(not wrong and nodes == len(a.types.split(',')))


if __name__ == '__main__':
    main()
