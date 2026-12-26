"""Exercise the actual PAL diagnostic table and recommendation in py65.

python3 -m unittest discover -s tests/tools
"""

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from py65.devices.mpu6502 import MPU

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import diagnose
from build import label


class ScanTest(unittest.TestCase):
    def test_bad_fastest_result_and_counter_wrap(self):
        with tempfile.TemporaryDirectory() as work, patch.object(diagnose.run, 'OUT'):
            out = diagnose.build_scan(Path(work))
            labels = out / 'obj' / 'host.lbl'
            image = (out / 'wfdiag.prg').read_bytes()
            cpu = MPU()
            m = cpu.memory
            m[0x801 : 0x801 + len(image) - 2] = image[2:]
            symbols = {
                k: label(labels, k)
                for k in (
                    'wf_ndev', 'wf_xtype', 'di_init', 'di_sample', 'round', 'tstart', 'fblock',
                    'verify',
                )
            }  # fmt: skip

            def execute(name, end=0x203):
                addr = symbols[name]
                m[0x200:0x203] = [0x20, addr & 255, addr >> 8]
                cpu.pc, cpu.sp = 0x200, 0xFF
                for _ in range(12000):
                    if cpu.pc == end:
                        return
                    cpu.step()
                self.fail(f'{name} did not return')

            start = symbols['wf_ndev']
            m[start : start + 8] = [8, 0, 0, 0, 4, 0, 0, 0]
            m[0xC008] = 1
            execute('di_init')
            for k in range(30):
                execute('round', symbols['tstart'])
                f = symbols['fblock']
                self.assertEqual(m[f : f + 3], [3 * k + 1, 0, (0x5A + 17 * k) & 255])
                mode = k // 6
                m[symbols['wf_xtype']] = (1, 1, 2, 3, 4)[mode]
                m[0x4000:0x4080] = [
                    (u * 29 + r * 7 + m[f] + m[f + 2]) & 255 for u in range(4) for r in range(32)
                ]
                if k == 25:  # fastest loop has one bad byte, so it must lose
                    m[0x4020] ^= 1
                execute('verify')
                elapsed = (10, 0x10000, 0x8000, 0x20000, 1)[mode] + k % 6
                m[0xC003:0xC007] = (0xFFFFFFFF - elapsed).to_bytes(4, 'little')
                m[0xC00A] = k + 1
                execute('di_sample')
            m[0xC000] = 0xAA
            report = diagnose.check(['1581'], bytes(m[0xC000:0xC068]), bytes(m[0x4080:0x4F80]))
            self.assertEqual(report['recommendation'], 'normal')
            self.assertEqual(report['errors'], 1)
            self.assertEqual(report['timings'][1]['worst_cycles'], 0x10005)
            m[0xC021] = 4
            with self.assertRaisesRegex(ValueError, 'recommendation'):
                diagnose.check(['1581'], bytes(m[0xC000:0xC068]), bytes(m[0x4080:0x4F80]))
