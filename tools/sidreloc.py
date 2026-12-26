"""Relocate a PSID tune by whole pages.

    python3 tools/sidreloc.py tune.sid $e0 out.bin [calls]

$e0 is the new load page; out.bin has no load address.

Runs init and play in py65, follows where every byte the player loads goes (registers, memory, the
stack), and marks the bytes that end up as the high byte of an address inside the tune: an absolute
operand in its code, a pointer's high byte in zero page, a code byte the player writes. Those bytes
get the page offset; nothing else changes. Then both copies play side by side and must write the
same SID registers on every call.

relocate(path, page, calls) returns (bytes, load address, init, play, info).
"""

import sys

from py65.devices.mpu6502 import MPU


def psid(path):
    d = open(path, 'rb').read()

    def be(o):
        return d[o] << 8 | d[o + 1]

    off, load, init, play = be(6), be(8), be(10), be(12)
    body = d[off:]
    if load == 0:
        load, body = body[0] | body[1] << 8, body[2:]
    return bytes(body), load, init, play


class Trace:
    """py65 with a source for every register and memory byte: the address its value came from
    (None: computed from nothing in the tune)"""

    def __init__(self, body, load, lo, hi):
        self.q = MPU()
        self.q.memory[load : load + len(body)] = body
        self.load, self.end, self.lo, self.hi = load, load + len(body), lo, hi
        self.src = {}  # memory address -> the source of the value stored there
        self.reg = {'a': None, 'x': None, 'y': None}
        self.stack = {}
        self.code = set()  # executed instruction addresses
        self.mark = set()  # bytes to relocate (high bytes)
        self.sid = []

    def msrc(self, a):
        if a in self.src:
            return self.src[a]
        return a if self.load <= a < self.end else None

    def use_hi(self, s):
        """the byte at source s became an address's high byte inside the tune"""
        if s is not None:
            self.mark.add(s)

    def ea(self, mode, pc):
        q, m = self.q, self.q.memory
        b1, b2 = m[pc + 1], m[(pc + 2) & 0xFFFF]
        w = b1 | b2 << 8
        if mode == 'abs':
            return w, pc + 2
        if mode == 'abx':
            return (w + q.x) & 0xFFFF, pc + 2
        if mode == 'aby':
            return (w + q.y) & 0xFFFF, pc + 2
        if mode == 'zpg':
            return b1, None
        if mode == 'zpx':
            return (b1 + q.x) & 255, None
        if mode == 'zpy':
            return (b1 + q.y) & 255, None
        if mode == 'iny':
            p = m[b1] | m[(b1 + 1) & 255] << 8
            return (p + q.y) & 0xFFFF, ('zp', (b1 + 1) & 255)
        if mode == 'inx':
            z = (b1 + q.x) & 255
            return m[z] | m[(z + 1) & 255] << 8, ('zp', (z + 1) & 255)
        if mode == 'ind':
            return m[w] | m[(w + 1) & 0xFFFF] << 8, ('mem', (w + 1) & 0xFFFF, pc + 2)
        return None, None

    def step(self):
        q, m = self.q, self.q.memory
        pc = q.pc
        op = m[pc]
        mn, mode = q.disassemble[op]
        mn = mn.lower()
        mode = mode.lower()
        if mn == '???':
            raise ValueError(f'an opcode py65 does not know: ${op:02x} at ${pc:04x}')
        self.code.add(pc)
        if mn == 'rts':  # a pushed address: its high byte's source
            hs = self.stack.get((q.sp + 2) & 255)
            t = (m[0x100 + ((q.sp + 1) & 255)] | m[0x100 + ((q.sp + 2) & 255)] << 8) + 1
            if hs is not None and self.load <= t < self.end:
                self.use_hi(hs)
        a, hiref = self.ea(mode, pc)
        R = self.reg
        # the operand's high byte, when the address lies in the tune
        if a is not None and self.load <= a < self.end:
            if isinstance(hiref, int):  # absolute: the code byte, or what was stored there
                self.use_hi(self.msrc(hiref))
            elif isinstance(hiref, tuple) and hiref[0] == 'zp':
                self.use_hi(self.msrc(hiref[1]))
            elif isinstance(hiref, tuple) and hiref[0] == 'mem':
                self.use_hi(self.msrc(hiref[1]))
                self.use_hi(self.msrc(hiref[2]))
        if mode == 'abs' and mn in ('jmp', 'jsr'):
            w = m[pc + 1] | m[pc + 2] << 8
            if self.load <= w < self.end:
                self.use_hi(self.msrc(pc + 2))
        imm = pc + 1 if mode == 'imm' else None
        osrc = (
            imm
            if imm is not None
            else (self.msrc(a) if a is not None and mode not in ('rel',) else None)
        )
        if mn in ('lda', 'ldx', 'ldy'):
            R[mn[2]] = osrc
        elif mn in ('sta', 'stx', 'sty'):
            self.src[a] = R[mn[2]]
            if 0xD400 <= a < 0xD420:
                self.sid.append((a, {'sta': q.a, 'stx': q.x, 'sty': q.y}[mn]))
        elif mn in ('tax', 'tay'):
            R[mn[2]] = R['a']
        elif mn in ('txa', 'tya'):
            R['a'] = R[mn[1]]
        elif mn == 'pha':
            self.stack[q.sp] = R['a']
        elif mn == 'pla':
            R['a'] = self.stack.get((q.sp + 1) & 255)
        elif mn in ('adc', 'sbc', 'and', 'ora', 'eor'):
            R['a'] = R['a'] if R['a'] is not None else osrc
        elif mn in ('asl', 'lsr', 'rol', 'ror', 'inc', 'dec') and a is not None:
            pass  # keeps its source
        elif mn in ('inx', 'dex', 'iny', 'dey'):
            pass
        elif mn in ('lax',):
            R['a'] = R['x'] = osrc
        elif mn in ('sax',):
            self.src[a] = R['a']
        elif mn == 'jsr':  # the return address: not the tune's bytes
            self.stack[q.sp] = self.stack[(q.sp - 1) & 255] = None
        q.step()

    def call(self, addr, A=0):
        q = self.q
        q.memory[0x0200:0x0203] = [0x20, addr & 255, addr >> 8]
        q.memory[0x0203] = 0
        q.pc, q.sp, q.a, q.x, q.y = 0x0200, 0xFF, A, 0, 0
        self.reg = {'a': None, 'x': None, 'y': None}
        while q.pc != 0x0203:
            self.step()


def play_sid(body, load, init, play, calls, A=0):
    q = MPU()
    q.memory[load : load + len(body)] = body
    out = []

    def run(addr, a=0):
        q.memory[0x0200:0x0203] = [0x20, addr & 255, addr >> 8]
        q.memory[0x0203] = 0
        q.pc, q.sp, q.a, q.x, q.y = 0x0200, 0xFF, a, 0, 0
        w, n = [], 0
        while q.pc != 0x0203:
            n += 1
            if n > 100000:
                return 'runaway'
            pc = q.pc
            mn, mode = q.disassemble[q.memory[pc]]
            if mn in ('STA', 'STX', 'STY') and mode.lower() in ('abs', 'abx', 'aby', 'iny', 'inx'):
                before = bytes(q.memory[0xD400:0xD420])
                q.step()
                after = bytes(q.memory[0xD400:0xD420])
                if before != after:
                    w.append([(i, after[i]) for i in range(32) if before[i] != after[i]])
            else:
                q.step()
        return w

    out.append(run(init, A))
    for _ in range(calls):
        out.append(run(play))
    return out


def relocate(path, page, calls=20000):
    body, load, init, play = psid(path)
    t = Trace(body, load, 0, 0)
    t.call(init)
    for _ in range(calls):
        t.call(play)
    delta = (page - (load >> 8)) & 255
    new = bytearray(body)
    lo, hi = load >> 8, (load + len(body) - 1) >> 8
    bad = []
    for s in sorted(t.mark):
        if not (load <= s < load + len(body)):
            continue
        v = body[s - load]
        if not lo <= v <= hi:
            bad.append(s)
            continue
        new[s - load] = (v + delta) & 255
    nload = (load & 255) | page << 8
    off = nload - load
    info = dict(marked=len(t.mark), odd=bad, code=len(t.code))
    return bytes(new), nload, init + off, play + off, info


def check(path, new, nload, ninit, nplay, calls):
    body, load, init, play = psid(path)
    a = play_sid(body, load, init, play, calls)
    b = play_sid(new, nload, ninit, nplay, calls)
    return next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), None)


if __name__ == '__main__':
    path, page, out = sys.argv[1], int(sys.argv[2].lstrip('$'), 16), sys.argv[3]
    calls = int(sys.argv[4]) if len(sys.argv) > 4 else 20000
    new, nload, ninit, nplay, info = relocate(path, page, calls)
    print(
        f'load ${nload:04x} init ${ninit:04x} play ${nplay:04x}; {info["marked"]} high bytes, '
        f'{info["code"]} instructions run, outside the pages: {[hex(x) for x in info["odd"]]}'
    )
    diff = check(path, new, nload, ninit, nplay, calls)
    print(
        'SID writes: the same on every call'
        if diff is None
        else f'SID writes differ at call {diff}'
    )
    open(out, 'wb').write(new)
    sys.exit(0 if diff is None else 1)
