"""tools/kernelsim.py: right kernels pass on both drive families, and every rule of docs/kernels.md
that a kernel breaks is reported, by its label. Needs 64tass and py65, no emulator.

    python3 -m unittest discover -s tests/tools
"""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import build
from kernelsim import KernelError, check

# byte r of unit u in frame f: (u * 3 + r * 5 + f + p) & 255
KERNEL = """
        .include "wfkernel.inc"
unit    = WFK_ZP
left    = WFK_ZP + 1
val     = WFK_ZP + 2
        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin
k_init  lda #3
        sta three
        rts
k_begin rts
three   .byte 0
k_frame lda wfn_first
        sta unit
        lda wfn_count
        sta left
next    lda unit
        asl
        clc
        adc unit
        clc
        adc wfn_frame
        clc
        adc wfn_param
        sta val
        ldx wfn_bytes
row     lda val
        EMIT
        clc
        lda val
        adc #5
        sta val
        dex
        bne row
        BREAK
        inc unit
        dec left
        bne next
        rts
"""


def model(frame, unit):
    return bytes(unit * 3 + r * 5 + frame + (frame * 7 & 255) & 255 for r in range(25))


class KernelSim(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)

    def make(self, code='', drive='1581', emit='jsr wfn_emit', name='k', source=KERNEL):
        src = self.out / f'{name}.s'
        src.write_text(source.replace('EMIT', emit).replace('BREAK', code))
        path, labels = self.out / f'{name}.bin', self.out / f'{name}.lbl'
        build.tass(
            str(src),
            str(path),
            [('WF_TYPE', 'WF_1581' if drive == '1581' else 'WF_1541')],
            labels=str(labels),
        )
        return str(path), str(labels)

    def test_right_kernels(self):
        k81, k41 = self.make()[0], self.make(drive='1541', name='k41')[0]
        r = check(
            {'1541': k41, '1571': k41, '1581': k81},
            model,
            40,
            25,
            range(12),
            lambda f: [f * 7 & 255],
            quiet=True,
        )
        self.assertEqual(set(r), {'1541', '1571', '1581'})
        self.assertGreater(r['1541']['unit'], r['1581']['unit'])  # wfn_emit costs more there

    def test_inline_put(self):
        """wfk_put writes the queue itself: the same bytes, fewer cycles, blocks that end
        anywhere"""
        put, emit = self.make(emit='#wfk_put', name='put')[0], self.make()[0]
        for units, nbytes in ((40, 25), (3, 200), (7, 255), (255, 1)):

            def m(f, u):
                return bytes(u * 3 + r * 5 + f & 255 for r in range(nbytes))

            a = check({'1581': put}, m, units, nbytes, range(3), lambda f: [0], quiet=True)
            b = check({'1581': emit}, m, units, nbytes, range(3), lambda f: [0], quiet=True)
            self.assertLess(a['1581']['mean'], b['1581']['mean'])

    def refused(self, message, code='', drive='1581', use=model, **how):
        path, labels = self.make(code, drive, **how)
        with self.assertRaisesRegex(KernelError, message):
            check(
                {drive: path},
                use,
                40,
                25,
                range(4),
                lambda f: [f * 7 & 255],
                labels={drive: labels},
                quiet=True,
            )

    def test_carry_bug(self):
        """right up to unit 127: asl's carry goes into the sum"""
        path, _ = self.make(source=KERNEL.replace('asl\n        clc', 'asl'))
        check({'1581': path}, model, 100, 25, range(2), lambda f: [f * 7 & 255], quiet=True)
        with self.assertRaisesRegex(KernelError, 'unit 128: byte 0'):
            check({'1581': path}, model, 200, 25, range(2), lambda f: [f * 7 & 255], quiet=True)

    def test_wrong_byte(self):
        self.refused(
            r'k.bin on a 1581, frame 0, unit 1: byte 0 is \$06, expected \$03 \(run 0-39\)',
            'inc unit',
        )

    def test_outside_memory(self):
        self.refused(r'\(row \+ \d+\): writes \$0231, outside', 'sta $0231')
        self.refused(r'writes \$0700, outside', 'sta $0700', drive='1541')  # the core on a 1541 ...
        path, _ = self.make('sta $0700')  # ... a kernel's table on a 1581
        check({'1581': path}, model, 40, 25, range(2), lambda f: [f * 7 & 255], quiet=True)

    def test_variables(self):
        self.refused(r"writes \$0032, the core's wfn_first \(read-only\)", 'inc wfn_first')

    def test_ports(self):
        self.refused(r'uses \$4001, a port or timer', 'bit $4001')
        self.refused(r'uses \$1800, a port or timer', 'lda #0\n sta $1800', drive='1541')
        self.refused(
            r'writes \$1800, a port or timer', 'ldy #$ff\n lda #0\n sta $1701,y', drive='1541'
        )

    def test_stack(self):
        self.refused(r'more than 32 bytes of stack', 'deep: tsx\n jsr deep')

    def test_never_returns(self):
        path, labels = self.make('ever: jmp ever')
        with self.assertRaisesRegex(KernelError, r'\(ever \+ 0\): no return after 100,000 cycles'):
            check(
                {'1581': path},
                model,
                4,
                25,
                range(1),
                lambda f: [0],
                labels={'1581': labels},
                limit=100_000,
                quiet=True,
            )

    def test_runs_away(self):
        self.refused(r'the kernel runs into \$0033, outside', 'jmp $0033')

    def test_too_few_bytes(self):
        self.refused(
            r'units 0-39: 1001 bytes emitted, 40 units of 25 need 1000',
            'lda unit\n bne +\n jsr wfn_emit\n+',
        )

    def test_unset_memory(self):
        """a table read before k_init filled it: right or wrong by luck on a drive"""
        self.refused(
            r'on other garbage in RAM',
            'lda $1f00\n sta val',
            use=None,
            emit='eor $1f00\n jsr wfn_emit',
        )

    def test_units_not_independent(self):
        """a unit that builds on the unit before it in the run breaks on another split"""
        self.refused(r'in another run', 'inc three', use=None, emit='eor three\n jsr wfn_emit')

    def test_k_begin_emits(self):
        self.refused(
            'k_begin emits bytes', source=KERNEL.replace('k_begin rts', 'k_begin jmp wfn_emit')
        )

    def test_command_line(self):
        path, labels = self.make()
        r = subprocess.run(
            [
                sys.executable, str(ROOT / 'tools' / 'kernelsim.py'), path, '--units', '40',
                '--bytes', '25', '--params', '1', '--frames', '2', '--labels', labels, '--profile',
            ],
            capture_output=True,
            text=True,
        )  # fmt: skip
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('PASS 2 frames of 40 units', r.stdout)
        self.assertRegex(r.stdout, r'%\s+[\d,]+  row')


if __name__ == '__main__':
    unittest.main()
