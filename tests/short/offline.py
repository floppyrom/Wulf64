"""The short form without an emulator: the kernels of examples/short, options.s and
docs/short-form.md against their models, the page's program built, and what the assembler says to
the usual mistakes.

    python3 tests/short/offline.py
    KICKASS_JAR=KickAss.jar python3 tests/short/offline.py --kickass     # the same for KickAssembler
"""

import re
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [
    str(ROOT / 'tests' / 'short'),
    str(ROOT / 'tools'),
    str(ROOT / 'examples' / 'hello'),
]
import easy
import kickass
import model
from kernelsim import KernelError, check

HERE = Path(__file__).resolve().parent
SHORT = ROOT / 'examples' / 'short'
PROGRAM = """
        .include "wfeasy.inc"
        #wulf_basic start
start   #wulf_start
        {}
loop    #wulf_frame
        #wulf_wait
        jmp loop
        .include "wfend.inc"
"""
MISTAKES = (  # a line, features, what the assembler must say
    ('#wulf_columns $0400, 40, 25', (), 'wulf_columns needs the feature cols'),
    ('#wulf_columns $0400, 40, 65', ('cols',), 'wulf_columns: 1 to 64 rows, this has 65'),
    ('#wulf_linear $4000, 300, 8', (), 'a frame has 1 to 255 units, this one has 300'),
    ('#wulf_linear $4000, 0, 8', (), 'a frame has 1 to 255 units, this one has 0'),
    ('#wulf_linear $4000, 8, 256', (), 'a unit has 1 to 255 bytes, this one has 256'),
    ('#wulf_linear $4000, 8, 8, 17', (), 'at most 16 parameter bytes, not 17'),
    ('.fill $6000', (), 'the program is too long by '),
)


KICKASS_PROGRAM = """
#import "wfeasy.asm"
        BasicUpstart2(start)
start:  wulf_start()
        {}
loop:   wulf_frame()
        wulf_wait()
        jmp loop
.macro wulf_kernel(wfn_emit) {{
k_unit: jsr wfn_emit
k_begin:
k_init: rts
        {}
}}
#import "wfend.asm"
"""
KICKASS_MISTAKES = (  # a line, a line in the kernel, what KickAssembler must say
    ('wulf_columns($0400, 40, 65)', '', 'wulf_columns: 1 to 64 rows, this has 65'),
    ('wulf_linear($4000, 300, 8)', '', 'a frame has 1 to 255 units, this one has 300'),
    ('wulf_linear($4000, 8, 256)', '', 'a unit has 1 to 255 bytes, this one has 256'),
    ('.eval wulf_params = 17; wulf_linear($4000, 8, 8)', '', 'at most 16 parameter bytes, not 17'),
    ('.fill $5000, 0', '', 'the program is too long by '),
    ('wulf_linear($4000, 8, 8)', '.fill 700, 0', 'the kernel is too long for the drive by '),
)


def options_unit(frame, unit):
    """a unit's bytes of options_kernel.s; its parameters for a frame: parameters() below"""
    p0, p1, p2 = parameters(frame)
    key = p0 ^ p1 ^ p2 ^ unit * 3
    return bytes((unit * 8 + r & 0xFF) ^ key for r in range(20))


def parameters(frame):
    return frame & 0xFF, frame & 0xFF ^ 0xFF, 0x5A


def hello_unit(frame, unit):
    return model.screen(frame)[unit::40]


def page(out, assembler='asm'):
    """the program of docs/short-form.md as files: for 64tass (asm) the C64 side and the kernel, for
    KickAssembler (kickass) both in one"""
    text = (ROOT / 'docs' / 'short-form.md').read_text()
    names = {'asm': ('page.s', 'page_kernel.s'), 'kickass': ('page.asm',)}[assembler]
    files = [Path(out) / name for name in names]
    for file, code in zip(files, re.findall(rf'```{assembler}\n(.*?)```', text, re.S), strict=True):
        file.write_text(code)
    return files


def page_unit(frame, unit):
    return bytes(unit + frame + r & 0xFF for r in range(25))


def kernels(out):
    main, kernel = page(out)
    readme = (ROOT / 'README.md').read_text()
    if any(file.read_text() not in readme for file in (main, kernel)):
        sys.exit("FAIL README.md's program is not the one in docs/short-form.md")
    easy.build(main, kernel, out)
    for source, unit, units, size, params in (
        (kernel, page_unit, 40, 25, None),
        (SHORT / 'kernel.s', hello_unit, 40, 25, None),
        (HERE / 'options_kernel.s', options_unit, 24, 20, parameters),
    ):
        built, labels = easy.wulf64.kernels(str(source), out, source.stem)
        check(built, unit, units, size, [*range(66), 255, 256, 65535], params, labels=labels)


def mistakes(out):
    """each mistake stops the build with its message"""
    source = Path(out) / 'program.s'
    script = [sys.executable, str(ROOT / 'tools' / 'easy.py'), str(source), str(SHORT / 'kernel.s')]
    for line, features, message in MISTAKES:
        source.write_text(PROGRAM.format(line))
        options = ['--features', ','.join(features) or 'none']
        run = subprocess.run(script + options, capture_output=True, text=True)
        if run.returncode != 1 or message not in run.stderr + run.stdout:
            sys.exit(f'FAIL {line}: exit {run.returncode}\n{run.stderr}{run.stdout}')
        print(f'{line:32} {message}')


def own_handler(out):
    """with wulf_fail defined, wulf_error and its texts are not in the program"""
    source = Path(out) / 'handler.s'
    for line, there in (('', True), ('wulf_fail = $c000', False)):
        source.write_text(f'{line}\n' + PROGRAM.format('#wulf_linear $4000, 8, 8'))
        prg = easy.build(source, SHORT / 'kernel.s', out, features=())
        if (b'SWITCH ON A 1541' in prg.read_bytes()) != there:
            sys.exit(f'FAIL {line or "no wulf_fail"}: the error texts')


def with_kickass(out):
    """KickAssembler: the drive code of its programs against the models, and its messages"""
    main, *_ = page(out, 'kickass')
    for source, unit, units, size, params in (
        (main, page_unit, 40, 25, None),
        (ROOT / 'examples' / 'kickass' / 'hello.asm', hello_unit, 40, 25, None),
        (HERE / 'options.asm', options_unit, 24, 20, parameters),
    ):
        prg = kickass.build(source, out, layout=0)
        check(kickass.kernels(prg), unit, units, size, [*range(66), 255, 256, 65535], params)
    source = Path(out) / 'program.asm'
    program = KICKASS_PROGRAM.format('wulf_linear($4000, 8, 8)', '')
    source.write_text(f'#define WULF_FAIL\n.const wulf_fail = $c000\n{program}')
    if b'SWITCH ON A 1541' in kickass.build(source, out).read_bytes():
        sys.exit('FAIL the error texts are in a program with a wulf_fail of its own')
    source.write_text(
        '#define WF_PARTS\n.const WF_RESIDENT = $6800\n.const WF_SETUP = $5800\n' + program
    )
    prg = kickass.build(source, out, resident=0x6800, setup=0x5800)
    if kickass.labels(prg)['wf_wake'] != 0x6800 or prg.stat().st_size < 0x6800 - 0x0801 + 12000:
        sys.exit("FAIL the framework's parts at other addresses")
    for line, inside, message in KICKASS_MISTAKES:
        source.write_text(KICKASS_PROGRAM.format(line, inside))
        log, done = kickass.assemble(source, out)
        if done or message not in log:
            sys.exit(f'FAIL {line}\n{log}')
        print(f'{inside or line:50} {message}')


def main():
    kick = '--kickass' in sys.argv[1:]
    if kick and kickass.missing():
        print(f'skipped: {kickass.missing()}')
        return
    with TemporaryDirectory() as out:
        try:
            if kick:
                with_kickass(out)
            else:
                kernels(out)
        except KernelError as error:
            sys.exit(f'FAIL {error}')
        if not kick:
            own_handler(out)
            mistakes(out)
    print('PASS')


if __name__ == '__main__':
    main()
