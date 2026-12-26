"""The sizes and addresses the documentation states against what the builder makes at its default
addresses, and the builds that need a file of their own. Needs 64tass, no emulator.

    python3 -m unittest tests.tools.test_sizes          (or discover -s tests/tools)
"""

import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import build

RESIDENT, SETUP = 0x6000, 0x5000  # tools/build.py's default addresses on the command line
DEFAULT = build.FEATURES
EIGHT = DEFAULT + ('park', 'hook', 'stats')


class SizeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.built = {}

    def spans(self, features):
        """{part: (start, exclusive end)} and the paths of a build."""
        if features not in self.built:
            out = Path(self.tmp.name) / ('_'.join(features) or 'none')
            fw = build.build(out, RESIDENT, SETUP, features=features)
            self.built[features] = {n: (a, b) for n, a, b in build.memory_map(out)}, fw
        return self.built[features]

    def size(self, features, part='resident part'):
        a, b = self.spans(features)[0][part]
        return b - a

    def says(self, page, text):
        have = re.sub(r'\s+', ' ', (ROOT / page).read_text())
        self.assertTrue(text in have, f'{page} does not say: {text}')

    def test_memory_maps(self):
        spans, fw = self.spans(DEFAULT)
        page = 'docs/memory-maps.md'
        (r0, r1), (s0, s1) = spans['resident part'], spans['setup part']
        loaded = Path(fw['resident']).stat().st_size - 2
        self.says(
            page,
            f'`${r0:04X}`–`${r1 - 1:04X}` for the resident part ({r1 - r0:,} bytes, of which '
            f'{r1 - r0 - loaded} are working buffers beyond the loaded PRG)',
        )
        self.says(page, f'`${s0:04X}`–`${s1 - 1:04X}` for setup ({s1 - s0:,} bytes)')
        self.says(page, f'| `none` | {self.size(()):,} bytes |')
        self.says(page, f'the default | {self.size(DEFAULT):,} bytes |')
        self.says(page, f'with `park,hook,stats` | {self.size(EIGHT):,} bytes |')
        for features in (
            ('eor',),
            ('stream', 'eor'),
            ('free', 'stream', 'eor'),
            ('disk',),
            ('diskonly',),
        ):
            self.says(page, f'| `{",".join(features)}` | {self.size(features):,} bytes |')
        self.says(
            page, f'| anywhere | {Path(fw["stream"]).stat().st_size} bytes in the default build |'
        )

    def test_disk_streams(self):
        page = 'docs/disk-streams.md'
        only = self.size(('diskonly',))
        self.says(
            page,
            f'{only:,} bytes with its buffers instead of {self.size(("disk",)):,} with `disk`',
        )
        self.says(page, f'| none | {only:,} bytes |')
        for more in ('park81',), ('diskprio', 'diskxor'), ('diskprio', 'diskxor', 'park81'):
            self.says(page, f'| `{",".join(more)}` | {self.size(("diskonly",) + more):,} bytes |')

    def test_detector(self):
        fw = build.build(
            Path(self.tmp.name) / 'detector', RESIDENT, SETUP, setup_defines=(('WFF_INSTALL', 0),)
        )
        self.says(
            'docs/tools.md',
            f"`('WFF_INSTALL', 0)` (`wf_detect` alone, {Path(fw['setup']).stat().st_size - 2} bytes",
        )

    def test_disk_map(self):
        out = Path(self.tmp.name)
        table = out / 'map.bin'
        table.write_bytes(bytes(255 - b for b in range(256)))
        for features in ('diskonly', 'diskxor', 'diskmap'), ('free', 'disk', 'diskmap'):
            fw = build.build(out / 'map', RESIDENT, SETUP, features=features, disk_map=table)
            self.assertIn(
                table.read_bytes(),
                Path(fw['disk']).read_bytes()
                if 'disk' in fw
                else (out / 'map' / 'wfdisk.bin').read_bytes(),
            )
        table.write_bytes(bytes(255))
        with self.assertRaisesRegex(ValueError, 'the map must be 256 bytes'):
            build.build(
                out / 'map', RESIDENT, SETUP, features=('diskonly', 'diskmap'), disk_map=table
            )


if __name__ == '__main__':
    unittest.main()
