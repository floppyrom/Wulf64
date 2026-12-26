"""Use py65 to check the busy job calls against a built resident, including its buffers.

python3 tests/api/busy.py build/wulf64
"""

import sys
from pathlib import Path

from py65.devices.mpu6502 import MPU

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from build import label


def check(out):
    prg = (out / 'wulf64-c64.prg').read_bytes()
    base = int.from_bytes(prg[:2], 'little')

    def sym(name):
        return label(out / 'resident.lbl', name.lower())

    states = ['FS_WAIT', 'FS_GATHER']
    if sym('WFF_FREE'):
        states.append('FS_FREE')
    if sym('WFF_STREAM'):
        states += ['FS_STREAM', 'FS_IDLE']  # a primed stream between gathers is busy too
    end = sym('wf_resident_end') or 0x10000
    errors = []
    for state in states:
        for call, offset in [('wf_job', 15), ('wf_job2', 108)]:
            cpu = MPU()
            mem = cpu.memory
            mem[base : base + len(prg) - 2] = prg[2:]
            mem[sym('fstate')] = sym(state)
            stream = state in ('FS_STREAM', 'FS_IDLE')
            if stream:
                mem[sym('sactive')] = 1
            # In free mode the second job is current, with cached column code.
            free = state == 'FS_FREE'
            mem[sym('fjobs')] = 2 if free else 1
            if free:
                mem[sym('fcur')] = mem[sym('jfree')] = mem[sym('ghok')] = 1
            desc = sym('jdesc')
            mode = sym('WF_STREAM') if stream else sym('WF_FREE') if free else sym('WF_LOCKSTEP')
            layout = sym('WF_CHARCOL') if free else sym('WF_LINEAR')
            mem[desc : desc + 17] = [4, 25, 0, mode, layout, 0, 4, 40] + [0] * 9
            mem[0x3000:0x3011] = [1, 16, 3, 0, 0, 0, 0x44] + [0] * 10
            cpu.x, cpu.y = 0, 0x30
            entry = base + offset
            mem[0x200:0x203] = [0x20, entry & 255, entry >> 8]  # JSR public entry
            cpu.pc = 0x200
            before = mem[base:end]
            zp = mem[:256]
            for _ in range(500):
                if cpu.pc == 0x203:
                    break
                cpu.step()
            changed = [f'${base + i:04x}' for i, b in enumerate(before) if mem[base + i] != b]
            changed += [f'${i:02x}' for i, b in enumerate(zp) if mem[i] != b]
            if cpu.pc != 0x203 or not cpu.p & 1 or cpu.a != sym('WF_ERR_STATE') or changed:
                errors.append(
                    f'{call} {state}: pc=${cpu.pc:04x} C={cpu.p & 1} A={cpu.a}, changed {changed}'
                )
    if errors:
        sys.exit('\n'.join(errors))
    print(f'PASS both job calls preserve resident state in {len(states)} busy states')


if __name__ == '__main__':
    check(Path(sys.argv[1]))
