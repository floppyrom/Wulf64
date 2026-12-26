"""Exercise the profiler and kernel checker without VICE.

python3 -m unittest discover -s tests/tools
"""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from check_kernel import check_kernel
from wfprofile import benchmark, decode, stream_profile


class ProfileTests(unittest.TestCase):
    def test_stats_record(self):
        data = bytes.fromhex('10 00 01 00 00 01 00 01 02 00 10 00 00 23 01')
        self.assertEqual(
            decode(data),
            dict(
                frame=65552, inside=65536, outside=16, calls=256, waits=2, ready=16,
                after_ready=65536, frames=291,
            ),
        )  # fmt: skip
        self.assertIsNone(decode(bytes(15))['after_ready'])
        for bad in (data[:-1], data + b'0', bytes(3) + data[3:]):
            with self.assertRaises(ValueError):
                decode(bad)
        with self.assertRaises(ValueError):
            benchmark(['1541'], 254, 255, 1)

    def test_stream_profile(self):
        data = dict(
            validation='x64sc-validated',
            last_buffer_mismatches=0,
            exact_stores=48,
            frames=3,
            steady_c64_cycles_per_frame=2000,
            knobs=dict(MODE=2, BYTES=16, NODES=1),
            idle_microseconds_per_node={'8': 500},
            compute_drive_cycles_per_node={'8': 3000},
            call_cycles={'service': 400},
        )
        self.assertEqual(
            stream_profile(data)['nodes'], [dict(device=8, kernel_us=1500, idle_us=500)]
        )
        for field in ('last_buffer_mismatches', 'compute_drive_cycles_per_node'):
            with self.assertRaises(ValueError):
                stream_profile({k: v for k, v in data.items() if k != field})

    def test_kernel_boundaries_and_errors(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / 'kernel.bin'
            for drive, base, size in [
                ('1541', 0x400, 704),
                ('1571', 0x400, 704),
                ('1570', 0x400, 704),
                ('1581', 0xC00, 5120),
            ]:
                header = (
                    base.to_bytes(2, 'little') + (b'\x4c' + (base + 12).to_bytes(2, 'little')) * 4
                )
                full = header + bytes(size - 12)
                path.write_bytes(full)
                r = check_kernel(path, drive, [(0, base), (base + size, 65536)], idle=True)
                self.assertEqual((r['size'], r['remaining']), (size, 0))
                for region in [(base, base + 1), (base + size - 1, base + size + 1), (5, 5)]:
                    with self.assertRaises(ValueError):
                        check_kernel(path, drive, [region])
                for data in (
                    b'',
                    full[:10],
                    full + b'0',
                    b'00' + full[2:],
                    full[:2] + b'\x60' + full[3:],
                    full[:3] + b'\xff\xff' + full[5:],
                ):
                    path.write_bytes(data)
                    with self.assertRaises(ValueError):
                        check_kernel(path, drive)
