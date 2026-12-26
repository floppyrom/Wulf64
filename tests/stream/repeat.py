"""stream.inc's ss_copy in py65: it must pick WFP_S_REPEAT for frame + 1 with the same parameters,
WFP_S_PARAMS for frame + 1 with others and a full copy for any other frame, and always keep the new
block.

    python3 tests/stream/repeat.py [a build directory with the feature stream, default build/stream]
"""

import random
import sys
from pathlib import Path

from py65.devices.mpu6502 import MPU

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from build import label

COPY, PARAMS, REPEAT = 0, 16, 8  # ss_copy's results
NEW = 0x0400  # wf_frame's block


def main():
    built = ROOT / (sys.argv[1] if len(sys.argv) > 1 else 'build/stream')
    at = {n: label(built / 'resident.lbl', n) for n in ('jparams', 'sparam', 'srepeat', 'ss_copy')}
    prg = (built / 'wulf64-c64.prg').read_bytes()
    base = int.from_bytes(prg[:2], 'little')
    cpu = MPU()
    mem = cpu.memory
    mem[base : base + len(prg) - 2] = prg[2:]
    rng = random.Random(20261027)

    def ss_copy(before, block):
        """the choice for a block after another"""
        mem[at['jparams']] = len(block) - 2
        mem[at['sparam'] : at['sparam'] + len(before)] = before
        mem[NEW : NEW + len(block)] = block
        mem[0x200:0x203] = [0x20, at['ss_copy'] & 255, at['ss_copy'] >> 8]
        cpu.pc, cpu.sp, cpu.x, cpu.y, cpu.p = 0x200, 0xFF, NEW & 255, NEW >> 8, 0x24
        for _ in range(2000):
            cpu.step()
            if cpu.pc == 0x203:
                break
        else:
            raise AssertionError('ss_copy does not return')
        assert bytes(mem[at['sparam'] : at['sparam'] + len(block)]) == block
        return mem[at['srepeat']]

    count = 0
    for length in range(17):
        for frame in [0, 1, 254, 255, 256, 65534, 65535] + [
            rng.randrange(65536) for _ in range(40)
        ]:
            params = bytes(rng.randrange(256) for _ in range(length))
            other = params[:-1] + bytes(b ^ 1 for b in params[-1:])
            following = frame + 1 & 0xFFFF
            for new, now in (
                (following, params),
                (following, other),
                (frame, params),
                (rng.randrange(65536), params),
            ):
                want = (REPEAT if now == params else PARAMS) if new == following else COPY
                got = ss_copy(frame.to_bytes(2, 'little') + params, new.to_bytes(2, 'little') + now)
                assert got == want, (length, frame, new, got, want)
                count += 1
    print(f'PASS {count} parameter blocks, 0 to 16 bytes')


if __name__ == '__main__':
    main()
