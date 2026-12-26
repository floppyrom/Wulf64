"""The KickAssembler and ca65 includes against the 64tass ones: every name, every value.

    python3 -m unittest tests/tools/test_includes.py    # KICKASS_JAR=KickAss.jar for KickAssembler

A probe per assembler includes the generated file, sets WF_RESIDENT and WF_SETUP, and stores each
name's value as a word; the bytes must be what docs/api.json gives. 64tass runs the same probe on
the 64tass includes, so all three agree. ca65 (cc65) and KickAssembler (Java) are skipped if absent.
"""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RESIDENT, SETUP = 0x6000, 0x5000
FAMILY = {'41': ('1541 family', 'WF_1541'), '81': ('1581', 'WF_1581')}


def api():
    return json.loads((ROOT / 'docs' / 'api.json').read_text())


def expected(part):
    """[(name, value)]: part 'c64' (constants, then calls and variables) or a kernel family ('41',
    '81')"""
    a = api()
    consts = {c['name']: c['value'] for c in a['constants']}
    if part == 'c64':
        base = {'resident': RESIDENT, 'setup': SETUP}
        return list(consts.items()) + [(e['name'], base[e['part']] + e['offset']) for e in a['c64']]
    return [
        (e['name'], consts[e['value']] if isinstance(e['value'], str) else e['value'])
        for e in a['kernel_abi'][FAMILY[part][0]]
    ]


class Includes(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def tass(self, part):
        if part == 'c64':
            head = f'WF_RESIDENT = ${RESIDENT:04x}\nWF_SETUP = ${SETUP:04x}\n        .include "wulf64.inc"\n'
        else:
            head = f'WF_TYPE = {FAMILY[part][1]}\n        .include "wfkernel.inc"\n'
        src = self.dir / 'probe.s'
        src.write_text(
            head
            + '        * = $1000\n'
            + ''.join(f'        .word {n}\n' for n, _ in expected(part))
        )
        out = self.dir / 'probe.bin'
        subprocess.run(
            ['64tass', '-q', '-b', '-I', str(ROOT / 'include'), '-o', str(out), str(src)],
            check=True,
        )
        return out.read_bytes()

    def ca65(self, part):
        name = 'wulf64.inc' if part == 'c64' else f'wfkernel{part}.inc'
        src = self.dir / 'probe.s'
        src.write_text(
            f'WF_RESIDENT = ${RESIDENT:04x}\nWF_SETUP = ${SETUP:04x}\n        .include "{name}"\n'
            + ''.join(f'        .word {n}\n' for n, _ in expected(part))
        )
        cfg = self.dir / 'probe.cfg'
        cfg.write_text(
            'MEMORY { M: start = $1000, size = $f000, file = %O; }\n'
            'SEGMENTS { CODE: load = M, type = ro; }\n'
        )
        obj, out = self.dir / 'probe.o', self.dir / 'probe.bin'
        subprocess.run(
            ['ca65', '-I', str(ROOT / 'include' / 'ca65'), '-o', str(obj), str(src)], check=True
        )
        subprocess.run(['ld65', '-C', str(cfg), '-o', str(out), str(obj)], check=True)
        return out.read_bytes()

    def kickass(self, part):
        name = 'wulf64.asm' if part == 'c64' else f'wfkernel{part}.asm'
        src = self.dir / 'probe.asm'
        src.write_text(
            f'.const WF_RESIDENT = ${RESIDENT:04x}\n.const WF_SETUP = ${SETUP:04x}\n#import "{name}"\n'
            '* = $1000\n' + ''.join(f'.word {n}\n' for n, _ in expected(part))
        )
        out = self.dir / 'probe.prg'
        r = subprocess.run(
            [
                'java', '-jar', os.environ['KICKASS_JAR'], str(src), '-o', str(out), '-libdir',
                str(ROOT / 'include' / 'kickass'),
            ],
            capture_output=True,
            text=True,
        )  # fmt: skip
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return out.read_bytes()[2:]  # the load address

    def check(self, assemble):
        for part in ('c64', '41', '81'):
            with self.subTest(part=part):
                want = expected(part)
                got = assemble(part)
                self.assertEqual(len(got), 2 * len(want))
                bad = [
                    n
                    for i, (n, v) in enumerate(want)
                    if got[2 * i : 2 * i + 2] != v.to_bytes(2, 'little')
                ]
                self.assertEqual(bad, [], f'{part}: wrong values')

    def test_64tass(self):
        self.check(self.tass)

    @unittest.skipUnless(
        shutil.which('ca65') and shutil.which('ld65'), 'needs ca65 and ld65 (cc65)'
    )
    def test_ca65(self):
        self.check(self.ca65)

    @unittest.skipUnless(
        os.environ.get('KICKASS_JAR') and shutil.which('java'),
        'needs KICKASS_JAR (KickAss.jar) and java',
    )
    def test_kickass(self):
        self.check(self.kickass)

    def test_generated_files_current(self):
        subprocess.run(
            ['python3', str(ROOT / 'tools' / 'gen_api.py'), '--check'],
            check=True,
            stdout=subprocess.DEVNULL,
        )


if __name__ == '__main__':
    unittest.main()
