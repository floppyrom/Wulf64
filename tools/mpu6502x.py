"""py65's 6502 with the stable undocumented opcodes of the NMOS 6502 (the C64's 6510 and the
1581's 6502): SLO, RLA, SRE, RRA, SAX, LAX, DCP, ISC, ANC, ALR, ARR and SBX, with their cycles.
Binary mode only (the parts never set D with these). tools/check_illegal.py checks them against
x64sc on random operands.

    from mpu6502x import MPU
"""

from py65.devices.mpu6502 import MPU as _MPU

C, Z, V, N = 1, 2, 64, 128


class MPU(_MPU):
    instruct = list(_MPU.instruct)
    cycletime = list(_MPU.cycletime)
    extracycles = list(_MPU.extracycles)
    disassemble = list(_MPU.disassemble)

    def _nz(self, v):
        self.FlagsNZ(v)

    def _cmp(self, reg, m):
        self.p &= ~(C | Z | N)
        r = (reg - m) & 255
        if reg >= m:
            self.p |= C
        if r == 0:
            self.p |= Z
        self.p |= r & N

    def _adc(self, m):
        assert not self.p & self.DECIMAL, 'decimal mode with an undocumented opcode'
        r = self.a + m + (self.p & C)
        self.p &= ~(C | Z | V | N)
        if ~(self.a ^ m) & (self.a ^ r) & N:
            self.p |= V
        if r > 255:
            self.p |= C
        self.a = r & 255
        self._nz(self.a)

    def _sbc(self, m):
        self._adc(m ^ 255)

    # read-modify-write: the new byte, the carry; then the second operation
    def rmw(self, addr, op):
        m = self.memory[addr]
        if op == 'slo':
            c, m = m >> 7, (m << 1) & 255
        elif op == 'rla':
            c, m = m >> 7, ((m << 1) | (self.p & C)) & 255
        elif op == 'sre':
            c, m = m & 1, m >> 1
        elif op == 'rra':
            c, m = m & 1, (m >> 1) | ((self.p & C) << 7)
        elif op == 'dcp':
            m = (m - 1) & 255
        elif op == 'isc':
            m = (m + 1) & 255
        self.memory[addr] = m
        if op in ('slo', 'rla', 'sre', 'rra'):
            self.p = (self.p & ~C) | c
        if op == 'slo':
            self.a |= m
            self._nz(self.a)
        elif op == 'rla':
            self.a &= m
            self._nz(self.a)
        elif op == 'sre':
            self.a ^= m
            self._nz(self.a)
        elif op == 'rra':
            self._adc(m)
        elif op == 'dcp':
            self._cmp(self.a, m)
        elif op == 'isc':
            self._sbc(m)


MODES = {
    'zpg': ('ZeroPageAddr', 1), 'zpx': ('ZeroPageXAddr', 1), 'zpy': ('ZeroPageYAddr', 1),
    'abs': ('AbsoluteAddr', 2), 'abx': ('AbsoluteXAddr', 2), 'aby': ('AbsoluteYAddr', 2),
    'inx': ('IndirectXAddr', 1), 'iny': ('IndirectYAddr', 1),
}  # fmt: skip


def _add(op, name, mode, cycles, fn, extra=0):
    getter, size = MODES[mode] if mode != 'imm' else (None, 1)

    def inst(self):
        if getter is None:
            fn(self, self.memory[self.pc])
        else:
            fn(self, getattr(self, getter)())
        self.pc += size

    MPU.instruct[op] = inst
    MPU.cycletime[op] = cycles
    MPU.extracycles[op] = extra
    MPU.disassemble[op] = (name, mode)


RMW_CYCLES = {'zpg': 5, 'zpx': 6, 'abs': 6, 'abx': 7, 'aby': 7, 'inx': 8, 'iny': 8}
for name, base in (
    ('slo', 0x00), ('rla', 0x20), ('sre', 0x40), ('rra', 0x60), ('dcp', 0xC0), ('isc', 0xE0),
):  # fmt: skip
    for mode, low in (
        ('inx', 0x03), ('zpg', 0x07), ('abs', 0x0F), ('iny', 0x13), ('zpx', 0x17), ('aby', 0x1B),
        ('abx', 0x1F),
    ):  # fmt: skip
        _add(base + low, name.upper(), mode, RMW_CYCLES[mode], lambda s, a, n=name: s.rmw(a, n))


def _sax(s, a):
    s.memory[a] = s.a & s.x


for op, mode, cyc in ((0x83, 'inx', 6), (0x87, 'zpg', 3), (0x8F, 'abs', 4), (0x97, 'zpy', 4)):
    _add(op, 'SAX', mode, cyc, _sax)


def _lax(s, a):
    s.a = s.x = s.memory[a]
    s._nz(s.a)


for op, mode, cyc, extra in (
    (0xA3, 'inx', 6, 0), (0xA7, 'zpg', 3, 0), (0xAF, 'abs', 4, 0), (0xB3, 'iny', 5, 1),
    (0xB7, 'zpy', 4, 0), (0xBF, 'aby', 4, 1),
):  # fmt: skip
    _add(op, 'LAX', mode, cyc, _lax, extra)


def _anc(s, m):
    s.a &= m
    s._nz(s.a)
    s.p = (s.p & ~C) | (s.a >> 7)


def _alr(s, m):
    s.a &= m
    s.p = (s.p & ~C) | (s.a & 1)
    s.a >>= 1
    s._nz(s.a)


def _arr(s, m):
    assert not s.p & s.DECIMAL, 'decimal mode with ARR'
    s.a = ((s.a & m) >> 1) | ((s.p & C) << 7)
    s._nz(s.a)
    b6, b5 = (s.a >> 6) & 1, (s.a >> 5) & 1
    s.p = (s.p & ~(C | V)) | b6 | ((b6 ^ b5) << 6)


def _sbx(s, m):
    t = s.a & s.x
    s._cmp(t, m)
    s.x = (t - m) & 255
    s._nz(s.x)


for op, name, fn in (
    (0x0B, 'ANC', _anc),
    (0x2B, 'ANC', _anc),
    (0x4B, 'ALR', _alr),
    (0x6B, 'ARR', _arr),
    (0xCB, 'SBX', _sbx),
):
    _add(op, name, 'imm', 2, fn)
