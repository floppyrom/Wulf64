"""The short form in x64sc: examples/short on a set of drives, every character of several frames
against hello's model; the program of docs/short-form.md; options.s, every byte of its layouts; and
the texts of wulf_error.

    . .tools/env.sh && python3 tests/short/run.py [hello | page | linear | table | columns | errors]
                                                  [--types 1541,1571,1581] [--kickass]

--kickass: the same programs written for KickAssembler (KICKASS_JAR: the path of KickAss.jar).
"""

import argparse
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / 'tests' / 'short'), str(ROOT / 'tests'), str(ROOT / 'tools')]
sys.path.append(str(ROOT / 'examples' / 'hello'))
import easy
import kickass
import model
import offline
from harness import in_dos, verdict, word
from mon import Frames

HERE = Path(__file__).resolve().parent
SHORT = ROOT / 'examples' / 'short'
LAYOUTS = {'linear': 0, 'table': 1, 'columns': 2}
UNITS, BYTES = 24, 20
FIRST, SECOND = 0x4000, 0x4400


def watch(prg, types, kick, shown='shown'):
    """the program in x64sc, stopped at each complete frame"""
    return Frames(prg, types, (kickass if kick else easy).labels(prg), shown)


def hello(out, types, kick):
    """every character of twelve frames, then a key: the drives in their DOS, BASIC back"""
    if kick:
        prg = kickass.build(ROOT / 'examples' / 'kickass' / 'hello.asm', out)
    else:
        prg = easy.build(SHORT / 'hello.s', SHORT / 'kernel.s', out)
    m = watch(prg, types, kick)
    try:
        wrong, times = 0, []
        for n in range(12):
            assert m.frame() == n, 'the frame numbers'
            times.append(m.clock())
            wrong += m.mem(0x0400, 1000) != model.screen(n)
        cycles = (times[-1] - times[1]) / (len(times) - 2)
        print(f'{len(times)} frames, {wrong} wrong; {cycles:,.0f} C64 cycles a frame')
        m.c('delete')
        m.c('> 0277 20')  # a key in the KERNAL's buffer
        m.c('> c6 01')
        m.run(6)
        text = m.text()
        back = in_dos(m, m.drives) and 'READY.' in text
        print('after a key:', 'the drives are in their DOS, READY.' if back else text)
        return not wrong and back
    finally:
        m.close()


def page(out, types, kick):
    """docs/short-form.md's program: it stops at loop, first before any frame"""
    if kick:
        prg = kickass.build(*offline.page(out, 'kickass'), out)
    else:
        prg = easy.build(*offline.page(out), out)
    m = watch(prg, types, kick, 'loop')
    try:
        m.frame()
        wrong = 0
        for n in range(8):
            assert m.frame() == n, 'the frame numbers'
            screen = m.mem(0x0400, 1000)
            wrong += any(screen[u::40] != offline.page_unit(n, u) for u in range(40))
        print(f'docs/short-form.md: 8 frames, {wrong} wrong')
        return not wrong
    finally:
        m.close()


def options(out, types, layout, kick):
    """two destinations in turn, three parameters, work between the results"""
    if kick:
        prg = kickass.build(HERE / 'options.asm', out, layout=LAYOUTS[layout])
    else:
        features = ('cols',) if layout == 'columns' else ()
        prg = easy.build(
            HERE / 'options.s', HERE / 'options_kernel.s', out,
            features=features, defines=[('LAYOUT', LAYOUTS[layout])],
        )  # fmt: skip
    m = watch(prg, types, kick)
    try:
        wrong = 0
        for n in range(8):
            assert m.frame() == n, 'the frame numbers'
            base = SECOND if n & 1 and layout != 'table' else FIRST
            memory = m.mem(base, 0x400)
            for u in range(UNITS):
                unit = {
                    'linear': memory[u * BYTES :][:BYTES],
                    'table': memory[32 * (UNITS - 1 - u) :][:BYTES],
                    'columns': memory[u::40][:BYTES],
                }[layout]
                wrong += unit != offline.options_unit(n, u)
        work = word(m.mem(m.labels['count'], 2))
        print(f'{layout}: 8 frames, {wrong} of {8 * UNITS} units wrong; work called {work} times')
        return not wrong and work > 8
    finally:
        m.close()


def errors(out, kick):
    """what the C64 says without a drive, about a job that no cluster takes, and about a frame
    that starts too early"""
    ok = True
    for name, units, size, drives, want in (
        ('no drive', 24, 20, [], 'SWITCH ON A 1541, 1570, 1571 OR 1581.'),
        ('too much', 255, 200, ['1581'], 'THE JOB DOES NOT FIT'),
        ('too early', 24, 20, ['1581'], 'A CALL CAME AT THE WRONG TIME.'),
    ):
        source = Path(out) / ('program.asm' if kick else 'program.s')
        if kick:
            line = f'wulf_linear($4000, {units}, {size})\n        wulf_frame()'
            source.write_text(offline.KICKASS_PROGRAM.format(line, ''))
            prg = kickass.build(source, out)
        else:
            line = f'#wulf_linear $4000, {units}, {size}\n        #wulf_frame'
            source.write_text(offline.PROGRAM.format(line))
            prg = easy.build(source, HERE / 'options_kernel.s', out)
        m = Frames(prg, drives, (kickass if kick else easy).labels(prg), 'loop')
        try:
            for _ in range(20):
                m.run(1)
                text = m.text()
                if want in text and 'READY.' in text.split(want)[1]:
                    break
            else:
                print(text)
                ok = False
            print(f'{name}: {"" if want in text else "NOT "}"{want}"')
        finally:
            m.close()
    return ok


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument(
        'what', nargs='?', default='hello', choices=('hello', 'page', *LAYOUTS, 'errors')
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--kickass', action='store_true')
    a = ap.parse_args()
    types = a.types.split(',')
    if a.kickass and kickass.missing():
        print(f'skipped: {kickass.missing()}')
        return
    with TemporaryDirectory() as out:
        if a.what == 'hello':
            ok = hello(out, types, a.kickass)
        elif a.what == 'page':
            ok = page(out, types, a.kickass)
        elif a.what == 'errors':
            ok = errors(out, a.kickass)
        else:
            ok = options(out, types, a.what, a.kickass)
    verdict(ok)


if __name__ == '__main__':
    main()
