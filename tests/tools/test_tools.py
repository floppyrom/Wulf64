"""Regression checks for the build tools. Needs 64tass, no emulator.

python3 -m unittest discover -s tests/tools
"""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
sys.path.insert(0, str(ROOT / 'tests' / 'api'))
import build
import diskimg
import run
import sweep


class ToolTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)

    def test_release_labels_are_portable(self):
        from release import portable_labels

        labels = self.out / 'test.lbl'
        labels.write_text('z = 17\nIMAGE = "/local/private/file"\na = $8000\n')
        self.assertEqual(portable_labels(labels), 'a = $8000\nz = 17\n')

    def test_bad_options(self):
        for options in (
            dict(features=('strema',)),
            dict(zp=0),
            dict(zp=1),
            dict(zp=0xF9),
            dict(resident=-1),
            dict(setup=0x10000),
        ):
            with self.subTest(options=options), self.assertRaises(ValueError):
                build.build(self.out, **options)

    def test_jump_vectors_off_page_ends(self):
        for low, features in ((0x73, ()), (0x83, ()), (0x69, ('hook',))):
            with (
                self.subTest(low=low),
                self.assertRaisesRegex(ValueError, 'jump vector wf_.*last byte of a page'),
            ):
                build.build(self.out, 0x6000 + low, 0x5000, features=features)
        build.build(self.out, 0x6069, 0x5000)  # no hook: nothing there

    def test_bad_layout_preserves_last_good_build(self):
        fw = build.build(self.out)
        before = {name: Path(fw[name]).read_bytes() for name in ('resident', 'setup')}
        for options in (
            dict(resident=0xFA00, allow_rom=True),
            dict(setup=0x7800),
            dict(resident=0x9000),
        ):
            with self.subTest(options=options):
                with self.assertRaises(SystemExit):
                    build.build(self.out, **options)
                for name, data in before.items():
                    self.assertEqual(Path(fw[name]).read_bytes(), data)

    def test_diskonly(self):
        with self.assertRaisesRegex(
            ValueError, 'diskonly builds disk streams alone: leave out cols'
        ):
            build.build(self.out / 'diskonly', features=('diskonly', 'cols'))
        out = build.build(self.out / 'diskonly', 0x6000, 0x5000, features=('diskonly',))
        full = build.build(self.out / 'disk', 0x6000, 0x5000, features=('free', 'disk'))
        small, big = (
            build.label(Path(o['resident']).parent / 'resident.lbl', 'wf_resident_end') - 0x6000
            for o in (out, full)
        )
        self.assertLess(small, big // 2)  # about 3.4 KiB against 11.1
        self.assertEqual(out['disk'].endswith('wfdisk.bin'), True)

    def test_disk_options(self):
        with self.assertRaisesRegex(ValueError, 'diskprio, diskxor and diskmap go with disk'):
            build.build(self.out / 'prio', features=('free', 'diskprio'))
        base = build.build(self.out / 'd0', 0x6000, 0x5000, features=('diskonly',))
        both = build.build(
            self.out / 'd1', 0x6000, 0x5000, features=('diskonly', 'diskprio', 'diskxor')
        )
        for o in (base, both):
            self.assertTrue(Path(o['resident']).exists())
        lbl = Path(both['resident']).parent / 'resident.lbl'
        self.assertEqual(build.label(lbl, 'wff_dkxor'), 1)
        self.assertEqual(build.label(lbl, 'wff_dkprio'), 1)
        with self.assertRaisesRegex(ValueError, 'leave out park'):
            build.build(self.out / 'park1', features=('diskonly', 'park'))
        parked = build.build(self.out / 'd2', 0x6000, 0x5000, features=('diskonly', 'park81'))
        plbl = Path(parked['resident']).parent / 'resident.lbl'
        self.assertEqual(build.label(plbl, 'wff_park'), 2)
        self.assertNotEqual(build.label(plbl, 'wf_park_'), build.label(plbl, 'wf_left'))
        # the KERNAL's $DD00 (tests/disk/api.py --xor)
        self.assertEqual(diskimg.bus_constant(3), 0x0B)
        self.assertEqual(diskimg.xor_data(b'\x00\xff', 0x0B), b'\x0b\xf4')

    def test_disk_map(self):
        table = self.out / 'map.bin'
        table.write_bytes(bytes(255 - b for b in range(256)))
        with self.assertRaisesRegex(ValueError, 'go together'):
            build.build(self.out / 'm0', 0x6000, 0x5000, features=('diskonly', 'diskmap'))
        with self.assertRaisesRegex(ValueError, 'go together'):
            build.build(
                self.out / 'm0', 0x6000, 0x5000, features=('diskonly',), disk_map=str(table)
            )
        short = self.out / 'short.bin'
        short.write_bytes(bytes(255))
        with self.assertRaisesRegex(ValueError, 'must be 256 bytes'):
            build.build(
                self.out / 'm0',
                0x6000,
                0x5000,
                features=('diskonly', 'diskmap'),
                disk_map=str(short),
            )
        out = build.build(
            self.out / 'm1', 0x6000, 0x5000, features=('diskonly', 'diskmap'), disk_map=str(table)
        )
        lbl = Path(out['resident']).parent / 'resident.lbl'
        self.assertEqual(build.label(lbl, 'wff_dkmap'), 1)
        regions = dict(build.nonlinear_regions(out['disk']))
        # the map at $0600 in the drive (the sender follows)
        self.assertEqual(regions[0x0600][:256], table.read_bytes())

    def test_disk_receiver_vector(self):
        # On an NMOS 6510, JMP ($xxff) reads the high byte at $xx00.
        out = self.out / 'vector'
        features = ('free', 'disk', 'eor', 'park81')
        build.build(out, 0x6000, 0x5000, features=features)
        lbl = out / 'resident.lbl'
        # End xf_lo at $xx19 so both page-sensitive receive loops fit. Without
        # the guard this puts the receiver pointer at $xxff for this profile.
        base = 0x6000 + ((0x0A - build.label(lbl, 'xf_lo')) & 255)
        build.build(out, base, 0x5000, features=features)
        self.assertNotEqual(build.label(lbl, 'jfill') & 255, 0xFF)

    def test_feature_iterator(self):
        fw = build.build(self.out, 0x6000, 0x5000, features=iter(('cols', 'free')))
        resident = Path(fw['resident']).read_bytes()
        for name in ('wff_cols', 'wff_free'):
            self.assertEqual(build.label(self.out / 'resident.lbl', name), 1)
        build.build(self.out, 0x6000, 0x5000, features=('cols', 'free'))
        self.assertEqual(Path(fw['resident']).read_bytes(), resident)

    def test_long_definitions_and_prg_header(self):
        source = self.out / 'prog.s'
        source.write_text('* = $0801\n        .byte value0, value50, value99\n')
        defines = [(f'value{i}', i) for i in range(100)]
        raw = build.tass(source, self.out / 'prog.bin', defines)
        prg = build.tass(source, self.out / 'prog.prg', defines, prg=True)
        self.assertEqual(raw.read_bytes(), bytes([0, 50, 99]))
        self.assertEqual(prg.read_bytes(), b'\x01\x08' + raw.read_bytes())

    def test_long_definitions_with_loader_include_path(self):
        includes = self.out / 'extra includes'
        includes.mkdir()
        (includes / 'boot.s').write_text('        .byte PASSBY, value99\n')
        source = self.out / 'host.s'
        source.write_text('* = $0801\n        .include "boot.s"\n')
        defs = [('PASSBY', 1)] + [(f'value{i}', i) for i in range(100)]
        prg = build.tass(source, self.out / 'host.prg', defs, prg=True, include_dirs=(includes,))
        self.assertEqual(prg.read_bytes(), b'\x01\x08\x01\x63')

    def test_command_line_map_includes_buffers(self):
        result = subprocess.run(
            [
                sys.executable, ROOT / 'tools/build.py', self.out, '--map', '--features',
                'cols,stats', '--resident', '0x7000', '--setup', '0x6000', '--zp', '0xf0',
            ],
            capture_output=True,
            text=True,
            check=True,
        )  # fmt: skip
        end = build.label(self.out / 'resident.lbl', 'wf_resident_end')
        self.assertIn(f'$7000-${end - 1:04x}', result.stdout)
        self.assertIn('$00f0-$00f7', result.stdout)
        self.assertGreater(end - 0x7000, (self.out / 'wulf64-c64.prg').stat().st_size - 2)
        self.assertEqual(build.label(self.out / 'resident.lbl', 'wff_stats'), 1)
        self.assertEqual(build.label(self.out / 'resident.lbl', 'wff_free'), 0)

    def test_sector_boundaries(self):
        for size in (0, 1, 253, 254, 255, 508):
            with self.subTest(size=size):
                path = self.out / 'disk.d64'
                diskimg.write_d64(path, 'test', [('test', bytes(size))])
                # Track 18 follows 17 tracks of 21 sectors. Directory sector 1 holds the count.
                directory = (17 * 21 + 1) * 256
                entry = path.read_bytes()[directory : directory + 32]
                self.assertEqual(int.from_bytes(entry[30:32], 'little'), 1 if size <= 254 else 2)

    def test_directory_limits(self):
        for writer, limit, size in (
            (diskimg.write_d64, 144, 174848),
            (diskimg.write_d81, 296, 819200),
        ):
            with self.subTest(writer=writer.__name__):
                path = self.out / 'image'
                files = [(str(i), b'ab') for i in range(limit)]
                writer(path, 'test', files)
                full = path.read_bytes()
                self.assertEqual(len(full), size)
                with self.assertRaisesRegex(ValueError, 'directory full'):
                    writer(path, 'test', iter(files + [('extra', b'cd')]))
                self.assertEqual(path.read_bytes(), full)

    def test_d81_raw_data(self):
        path = self.out / 'raw.d81'
        data = bytes(range(256)) * 41 + b'end'  # 42 sectors: 38/30 to 39/31
        diskimg.write_d81(path, 'test', [('file', b'\x01\x08' + bytes(3000))], raw=[(38, 30, data)])
        img = path.read_bytes()
        at = ((38 - 1) * 40 + 30) * 256
        self.assertEqual(img[at : at + len(data)], data)
        bam = img[((40 - 1) * 40 + 1) * 256 :][:256]  # 40/1: tracks 1-40

        def free(t):
            return int.from_bytes(bam[16 + 6 * (t - 1) + 1 : 16 + 6 * (t - 1) + 6], 'little')

        self.assertEqual(free(38), (1 << 30) - 1)  # 38/30-39 used
        self.assertEqual(free(39) & ((1 << 32) - 1), 0)  # 39/0-31 used
        with self.assertRaisesRegex(ValueError, 'raw data'):
            diskimg.write_d81(path, 'test', [], raw=[(80, 39, bytes(512))])
        with self.assertRaisesRegex(ValueError, 'raw data'):
            diskimg.write_d81(path, 'test', [], raw=[(39, 39, bytes(512))])

    def test_d81_invalid_start(self):
        path = self.out / 'bad.d81'
        for t, s in ((1, 40), (2, -1), (0, 0), (81, 0)):
            with self.subTest(track=t, sector=s), self.assertRaisesRegex(ValueError, 'raw data'):
                diskimg.write_d81(path, 'test', [], raw=[(t, s, b'x')])
        self.assertFalse(path.exists())

    def test_filename_collision(self):
        for writer in (diskimg.write_d64, diskimg.write_d81):
            with (
                self.subTest(writer=writer.__name__),
                self.assertRaisesRegex(ValueError, 'duplicate'),
            ):
                writer(
                    self.out / 'image',
                    'test',
                    [('abcdefghijklmnop1', b'ab'), ('ABCDEFGHIJKLMNOP2', b'cd')],
                )

    def test_hardware_kit_without_vice(self):
        env = os.environ.copy()
        for k in ('VICE_ROMS', 'X64SC', 'CC1541'):
            env.pop(k, None)
        subprocess.run(
            [sys.executable, ROOT / 'tools/hwkit.py', self.out],
            check=True,
            env=env,
            stdout=subprocess.DEVNULL,
        )
        self.assertEqual((self.out / 'drvtest.d81').stat().st_size, 819200)
        self.assertEqual(len(list(self.out.glob('drvtest-*.d64'))), 2)

    def test_mapped_gather(self):
        # Exercise the same environment -> assembler path as tests/api/sweep.py.
        script = """import sys
sys.path.insert(0, 'tests/api')
import run
run.OUT = sys.argv[1]
run.prepare(4, 64, run.ENV)
"""
        env = dict(os.environ, XMAP='1', XLOOP='1', VARLEN='1', TIMING='4')
        subprocess.run([sys.executable, '-c', script, self.out], cwd=ROOT, env=env, check=True)
        self.assertEqual(build.label(self.out / 'host.lbl', 'XL_MAP'), 1)

    def test_monitor_requires_complete_dump_from_requested_device(self):
        with patch.dict(os.environ, X64SC='unused', VICE_ROMS='unused'):
            from mon import Mon
        monitor = Mock()
        monitor.c.return_value = '>C:0400  00 fF\n>8:0400  01 02 03\n'
        self.assertEqual(Mon.mem(monitor, 0x400, 2), b'\x00\xff')
        self.assertEqual(Mon.mem(monitor, 0x400, 3, 8), b'\x01\x02\x03')
        with self.assertRaisesRegex(RuntimeError, '0402'):
            Mon.mem(monitor, 0x400, 3)
        with self.assertRaisesRegex(RuntimeError, '0400'):
            Mon.mem(monitor, 0x400, 1, 9)

    def test_monitor_waits_for_registers_after_entry_prompt(self):
        with patch.dict(os.environ, X64SC='unused', VICE_ROMS='unused'):
            from mon import Mon
        monitor = Mon.__new__(Mon)
        monitor.s = Mock()
        monitor.s.recv.side_effect = [
            b'(C:$0000) ',
            b'  ADDR A X Y\n.;0831 01 02 03\n(1',
            b'1:$0aB2) ',
            b'(C:$0000) ',
            b'',
        ]
        with patch('mon.select.select', return_value=([monitor.s], [], [])):
            self.assertIn('.;0831', monitor.c('r'))
            self.assertEqual(monitor.s.recv.call_count, 3)
            with self.assertRaises(TimeoutError):
                monitor.c('r')

    def test_empty_sweep_is_not_a_pass(self):
        result = subprocess.run(
            [sys.executable, ROOT / 'tests/api/sweep.py', 'absent-case'],
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('no API cases match', result.stderr)

    def test_negative_control_requires_its_specific_failure(self):
        for env, expected in [({'SLOWF': '4'}, run.BAD_BYTES), ({'TMIN': '36000'}, run.BAD_TIMING)]:
            for code in (0, 1, run.BAD_BYTES, run.BAD_TIMING):
                with self.subTest(env=env, code=code):
                    self.assertEqual(sweep.case_passed(env, False, code), code == expected)
                    self.assertEqual(sweep.case_passed(env, True, code), code == 0)
