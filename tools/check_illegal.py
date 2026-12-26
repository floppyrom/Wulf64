"""Check tools/mpu6502x.py (py65 with the stable undocumented opcodes) against x64sc: every
opcode it adds, in every addressing mode, on random A, X, Y, carry and operand.

    . .tools/env.sh
    python3 tools/check_illegal.py [cases per opcode, default 8] [seed, default 64]

One program runs in both; A, X, Y, the flags (NV-DIZC, without B and bit 5) and the operand's byte
after each case must agree.
"""

import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mpu6502x import MPU

CASES = int(sys.argv[1]) if len(sys.argv) > 1 else 8
SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 64
ORG, RES, M = 0x0810, 0x6000, 0xC000  # the code, the results, the operand (zero page: $fb)
NEW = [
    op
    for op in range(256)
    if MPU.disassemble[op][0] != '???'
    and __import__('py65.devices.mpu6502', fromlist=['MPU']).MPU.disassemble[op][0] == '???'
]


def case(op, mode, a, x, y, c, m):
    """the code of one case: inputs, the opcode, its results to RES + 5 * n"""
    k = []

    def b(*v):
        k.extend(v)

    zp = 0xFB
    if mode in ('zpg', 'zpx', 'zpy'):
        b(0xA9, m, 0x85, zp)  # lda #m, sta $fb
    else:
        b(0xA9, m, 0x8D, M & 255, M >> 8)  # lda #m, sta M
    b(0xA2, x, 0xA0, y)
    if mode == 'inx':  # ($fc - x),x -> M
        p = (0xFC - x) & 255
        b(0xA9, M & 255, 0x85, (p + x) & 255, 0xA9, M >> 8, 0x85, (p + x + 1) & 255)
    if mode == 'iny':  # ($fc),y -> M
        b(0xA9, (M - y) & 255, 0x85, 0xFC, 0xA9, (M - y) >> 8, 0x85, 0xFD)
    b(0x18 if not c else 0x38, 0xA9, a)  # clc/sec, lda #a
    opnd = {
        'imm': [m], 'zpg': [zp], 'zpx': [(zp - x) & 255], 'zpy': [(zp - y) & 255],
        'abs': [M & 255, M >> 8], 'abx': [(M - x) & 255, (M - x) >> 8],
        'aby': [(M - y) & 255, (M - y) >> 8], 'inx': [(0xFC - x) & 255], 'iny': [0xFC],
    }[mode]  # fmt: skip
    b(op, *opnd)
    return k


def program(cases):
    code = [0x78, 0xD8]  # sei, cld
    for n, (op, mode, a, x, y, c, m) in enumerate(cases):
        r = RES + 5 * n
        code += case(op, mode, a, x, y, c, m)
        code += [
            0x08,
            0x8D,
            r & 255,
            r >> 8,
            0x8E,
            (r + 1) & 255,
            (r + 1) >> 8,  # php, sta, stx
            # sty, pla, sta
            0x8C,
            (r + 2) & 255,
            (r + 2) >> 8,
            0x68,
            0x8D,
            (r + 3) & 255,
            (r + 3) >> 8,
        ]
        src = 0xFB if mode in ('zpg', 'zpx', 'zpy') else M
        code += [0xAD if src > 255 else 0xA5] + ([src & 255, src >> 8] if src > 255 else [src])
        code += [0x8D, (r + 4) & 255, (r + 4) >> 8]
    code += [0xA9, 0x5A, 0x8D, 0x00, 0x5F]  # lda #$5a, sta $5f00
    here = ORG + len(code)
    code += [0x4C, here & 255, here >> 8]  # jmp *
    return bytes(code)


def run_py65(code, n):
    mpu = MPU()
    mpu.memory[ORG : ORG + len(code)] = code
    mpu.pc = ORG
    while mpu.memory[0x5F00] != 0x5A:
        mpu.step()
    return bytes(mpu.memory[RES : RES + 5 * n])


def main():
    rnd = random.Random(SEED)
    cases = []
    for op in NEW:
        mode = MPU.disassemble[op][1]
        for _ in range(CASES):
            cases.append(
                (
                    op, mode, rnd.randrange(256), rnd.randrange(256), rnd.randrange(256),
                    rnd.randrange(2), rnd.randrange(256),
                )
            )  # fmt: skip
    code = program(cases)
    assert ORG + len(code) < 0x5F00, len(code)
    want = run_py65(code, len(cases))
    from mon import Mon

    prg = os.path.join(os.environ.get('TMPDIR', '/tmp'), 'check_illegal.prg')
    stub = bytes([0x0B, 0x08, 0x0A, 0x00, 0x9E]) + b'2064' + bytes([0, 0, 0])  # 10 SYS2064
    open(prg, 'wb').write(bytes([1, 8]) + stub + bytes(ORG - 0x0801 - len(stub)) + code)
    m = Mon(autostart=prg, inject=True)
    try:
        assert m.wait_byte(0x5F00, 0x5A, timeout=120), 'the program did not finish in x64sc'
        got = m.mem(RES, 5 * len(cases))
    finally:
        m.close()
    bad = 0
    for n, cs in enumerate(cases):
        w, g = want[5 * n : 5 * n + 5], got[5 * n : 5 * n + 5]
        w = bytes([w[0], w[1], w[2], w[3] & 0xCF, w[4]])
        g = bytes([g[0], g[1], g[2], g[3] & 0xCF, g[4]])
        if w != g:
            bad += 1
            if bad <= 10:
                print(
                    'differs:',
                    MPU.disassemble[cs[0]],
                    'a x y c m',
                    cs[2:],
                    'py65',
                    w.hex(),
                    'x64sc',
                    g.hex(),
                )
    ops = sorted({MPU.disassemble[op][0] for op in NEW})
    print(f'{len(NEW)} opcodes ({", ".join(ops)}), {len(cases)} cases: {bad} differ')
    print('PASS' if not bad else 'FAIL')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
