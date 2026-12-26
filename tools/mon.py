"""Drive x64sc through its remote monitor (true drive emulation for every drive).

    from mon import Mon
    m = Mon(drives={8: '1541', 9: '1581'}, disks={8: 'test.d64'}, autostart='test.d64')
    m.run(2.0)                  # let the machine run for 2 s of wall time, then stop
    data = m.mem(0xc000, 16)    # C64 memory
    code = m.mem(0x0500, 32, dev=9)
    print(m.pc(), m.pc(dev=9))
    m.close()

Drive types: '1541', '1541-II', '1570', '1571', '1581'. Needs X64SC and VICE_ROMS
(. .tools/env.sh after sh tools/setup.sh): VICE 3.11 (its drives run in step, so they see each
other's bus lines), headless, in warp mode.
"""

import os
import random
import re
import select
import socket
import subprocess
import sys
import time

R = os.environ.get('VICE_ROMS') or sys.exit('VICE_ROMS not set: . .tools/env.sh')
X64SC = os.environ.get('X64SC') or sys.exit('X64SC not set: . .tools/env.sh')
HERE = os.path.dirname(os.path.abspath(__file__))
BLANK = os.path.join(HERE, '..', '.tools', 'blank')


def vice_version():
    """the emulator's version line, e.g. 'x64sc (VICE 3.11)'"""
    out = subprocess.run([X64SC, '--version'], capture_output=True, text=True).stdout
    return next((l.strip() for l in out.splitlines() if 'VICE' in l), X64SC)


# drive type name -> VICE's drive type number
TYPES = {'1541': '1541', '1541-II': '1542', '1570': '1570', '1571': '1571', '1581': '1581'}
ROMS = {
    '-kernal': 'C64/kernal-901227-03.bin',
    '-basic': 'C64/basic-901226-01.bin',
    '-chargen': 'C64/chargen-901225-01.bin',
    '-dos1541': 'DRIVES/dos1541-325302-01+901229-05.bin',
    '-dos1541II': 'DRIVES/dos1541ii-251968-03.bin',
    '-dos1570': 'DRIVES/dos1570-315090-01.bin',
    '-dos1571': 'DRIVES/dos1571-310654-05.bin',
    '-dos1581': 'DRIVES/dos1581-318045-02.bin',
}
PROMPT = re.compile(rb'(?:^|\n)\((?:C|[0-9]+):\$[0-9a-f]{4}\) \Z', re.I)


def blank_d64(dev):
    """An empty formatted disk for a drive that only runs code."""
    os.makedirs(BLANK, exist_ok=True)
    p = os.path.join(BLANK, f'blank{dev}.d64')
    if not os.path.exists(p):
        if os.environ.get('CC1541'):
            subprocess.run(
                [os.environ['CC1541'], '-q', '-n', f'drive{dev}', '-i', f'd{dev}', p],
                check=True,
                stdout=subprocess.DEVNULL,
            )
        else:
            from diskimg import write_d64

            write_d64(p, f'drive{dev}', [], disk_id=f'd{dev}')
    return p


class Mon:
    def __init__(
        self, drives=None, disks=None, autostart=None, inject=False, model='6569', extra=()
    ):
        """drives: {device: type}, every listed drive in true drive emulation, the others off. A
        drive without a disk in `disks` gets a blank one (a 1581 none). inject=True puts a PRG
        straight into RAM, so no drive loads it and no drive is left in DOS by the load."""
        drives = drives if drives is not None else {8: '1541'}
        disks = disks or {}
        self.port = random.randint(20000, 40000)
        # another C64 for a whole test run: ntsc, oldntsc, drean
        machine = os.environ.get('MON_MODEL')
        args = [X64SC, '-default', '+sound', '-warp', '-jamaction', '2']
        args += ['-model', machine] if machine else ['-VICIImodel', model]
        for option, rom in ROMS.items():
            args += [option, f'{R}/{rom}']
        args += ['-remotemonitor', '-remotemonitoraddress', f'ip4://127.0.0.1:{self.port}']
        for dev in range(8, 12):
            if dev in drives:
                args += [f'-drive{dev}type', TYPES[drives[dev]], f'-drive{dev}truedrive']
                disk = disks.get(dev) or (blank_d64(dev) if drives[dev] != '1581' else None)
                if disk:  # a 1581 runs code without a disk: no blank D81 needed
                    args += [f'-{dev}', disk]
            else:
                args += [f'-drive{dev}type', '0']
        if inject:
            args += ['-autostartprgmode', '1']
        args += list(extra)
        # MON_RAMFILL: every byte of the C64's RAM at power-on (hex), in place of VICE's pattern, to
        # find code that reads memory it never wrote
        fill = os.environ.get('MON_RAMFILL')
        if fill:
            args += ['-raminitstartvalue', str(int(fill, 16))]
            args += ['-raminitvalueinvert', '0', '-raminitpatterninvert', '0']
        if autostart:
            args += ['-autostart', autostart]
        self.p = subprocess.Popen(
            args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=os.setsid
        )
        try:
            self.connect()
        except BaseException:
            self.close()
            raise

    def connect(self):
        for _ in range(3000):
            if self.p.poll() is not None:
                raise RuntimeError(
                    f'x64sc exited before its monitor opened (status {self.p.returncode})'
                )
            try:
                self.s = socket.create_connection(('127.0.0.1', self.port), 0.2)
                break
            except OSError:
                time.sleep(0.01)
        else:
            raise TimeoutError('monitor unavailable')
        self.s.setblocking(False)
        # A connection alone doesn't enter the monitor. Synchronize before the first command.
        self.c('r', 3)

    def rr(self, t=0.1, *, registers=False):
        """Read a whole monitor reply. Commands such as x have no prompt."""
        end = time.monotonic() + t
        o = bytearray()
        while (left := end - time.monotonic()) > 0:
            r, _, _ = select.select([self.s], [], [], left)
            if r:
                try:
                    b = self.s.recv(262144)
                except BlockingIOError:
                    continue
                if not b:
                    break
                o += b
                # The prompt can straddle two packets. Only match at a line boundary.
                if PROMPT.search(o, max(0, len(o) - 24)):
                    # Coming back from x, VICE sends an entry prompt *before* it reads r.
                    # If that prompt arrives alone the actual reply belongs to this call too.
                    if not registers or b'.;' in o:
                        return o.decode('latin1')
        if registers:
            raise TimeoutError('no complete register reply from the VICE monitor')
        return o.decode('latin1')

    def c(self, x, t=0.3):
        """send one monitor command, return what came back within t seconds"""
        self.s.sendall((x + '\n').encode())
        return self.rr(t, registers=x == 'r')

    def run(self, seconds):
        """leave the monitor, let the machine run, then stop it again"""
        self.c('x', 0.05)
        time.sleep(seconds)
        self.c('r', 3)

    def dev(self, d):
        self.c('dev c:' if d in ('c', None) else f'dev {d}:', 0.3)

    def mem(self, a, n, dev='c'):
        """Read an exact range. Missing monitor output must never pass as zero bytes."""
        if not 0 <= a <= 0xFFFF or not 0 <= n <= 0x10000 - a:
            raise ValueError('memory range outside the 16-bit address space')
        if not n:
            return b''
        self.dev(dev)
        space = 'c' if dev is None else str(dev).lower()
        out = {}
        o = self.c(f'm {a:04x} {a + n - 1:04x}', 0.5 + n / 3000).lower()
        for l in o.splitlines():
            g = re.match(r'>(c|\d+):([0-9a-f]{4})\s+((?:[0-9a-f]{2}(?:\s+|$)){1,16})', l.strip())
            if g and g.group(1) == space:
                base = int(g.group(2), 16)
                for i, v in enumerate(g.group(3).split()):
                    out[base + i] = int(v, 16)
        if dev not in ('c', None):
            self.dev('c')
        try:
            return bytes(out[a + i] for i in range(n))
        except KeyError as missing:
            raise RuntimeError(
                f'incomplete VICE memory dump for {space}: missing ${missing.args[0]:04x}'
            ) from None

    def pc(self, dev='c'):
        self.dev(dev)
        pcs = re.findall(r'\.;([0-9a-f]{4})', self.c('r', 0.4).lower())
        if dev not in ('c', None):
            self.dev('c')
        return int(pcs[-1], 16) if pcs else None

    def wait_for(self, a, n, done, timeout=300, step=0.5):
        """run until done(the n bytes of C64 memory at a) is true, or for timeout wall seconds;
        returns those bytes as last read"""
        end = time.monotonic() + timeout
        while True:
            self.run(step)
            data = self.mem(a, n)
            if done(data) or time.monotonic() > end:
                return data

    def wait_byte(self, a, value, timeout=120, step=0.5):
        """run until C64 memory at a holds value; True if it did within timeout (wall seconds)"""
        return self.wait_for(a, 1, lambda data: data[0] == value, timeout, step)[0] == value

    def close(self):
        if hasattr(self, 's'):
            self.s.close()
        if self.p.poll() is None:
            try:
                os.killpg(self.p.pid, 9)
            except ProcessLookupError:
                pass
        self.p.wait()


class Frames(Mon):
    """A program in the short form (tools/easy.py), stopped each time that a frame is complete: at
    its label shown. types: the drives from device 8 up; labels: easy.labels(prg)."""

    def __init__(self, prg, types, labels, shown='shown'):
        self.labels, self.shown = labels, labels[shown]
        self.drives = {8 + i: t for i, t in enumerate(types)}
        super().__init__(drives=self.drives, autostart=str(prg), inject=True)
        self.c(f'break {self.shown:04x}')

    def frame(self, timeout=60):
        """on to the next complete frame; returns its number"""
        self.c('x', timeout)
        if self.pc() != self.shown:
            at = self.pc() or 0
            raise RuntimeError(f'no frame, the C64 is at ${at:04x}; its screen:\n{self.text()}')
        low, high = self.mem(self.labels['wulf_number'], 2)
        return low | high << 8

    def nodes(self):
        """how many drives take part"""
        return self.mem(self.labels['wf_nnodes'], 1)[0]

    def clock(self):
        """the C64's cycles since the start"""
        return int(re.findall(r'(\d{5,})', self.c('stopwatch', 0.5))[-1])

    def text(self):
        """the screen at $0400 as text"""
        codes = self.mem(0x0400, 1000)
        rows = (codes[i : i + 40] for i in range(0, 1000, 40))
        shown = (''.join(chr(c + 64 if c < 32 else c & 0x7F) for c in row) for row in rows)
        return '\n'.join(row.rstrip() for row in shown)
