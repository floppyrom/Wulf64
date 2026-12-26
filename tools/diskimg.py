"""Write .d64 (1541) and .d81 (1581) disk images holding PRG files, for running the tests on real
drives (tools/hwkit.py). Standard Commodore DOS layout: on a .d64 the BAM at 18/0 and the
directory from 18/1; on a .d81 the header at 40/0, the BAM at 40/1-2 and the directory from 40/3.
Files are written sector chain by sector chain (two bytes link, 254 bytes data).

    write_d64(path, name, files)   files: [(name, bytes)], bytes with their load address
    write_d81(path, name, files, raw=[(track, sector, bytes)])
                                   raw: data outside the file system (disk streams,
                                   docs/disk-streams.md) from that sector on, in logical order,
                                   marked used in the BAM so that no file goes there
    bus_constant(dd00)             the byte a disk stream built with feature diskxor expects its
                                   data xored with, for the low three bits of $DD00 while it runs
    xor_data(data, k)              data with every byte xored with k

"""

from pathlib import Path


def bus_constant(dd00):
    """The bus constant of disk streams (src/c64/disk.inc) for $DD00's bits 0-2 (the VIC bank and
    the RS-232 output) while the streams run: write data xored with it for feature diskxor."""
    v = dd00 & 7
    return v ^ (v >> 2) ^ 8


def xor_data(data, k):
    """data with every byte xored with k (feature diskxor's disks: k = bus_constant(dd00))"""
    return bytes(b ^ k for b in data)


def blocks(size):
    """Number of 254-byte data blocks, including the final sector of an empty file."""
    return max(1, (size + 253) // 254)


def _petscii(s, n):
    b = s.upper().encode('ascii')[:n]
    return b + b'\xa0' * (n - len(b))


class _Disk:
    def __init__(self, tracks, spt, dirtrack, skip):
        self.spt = spt  # sectors per track: a function of the track
        self.tracks = tracks
        self.dirtrack = dirtrack
        self.off = {}
        o = 0
        for t in range(1, tracks + 1):
            self.off[t] = o
            o += spt(t) * 256
        self.img = bytearray(o)
        self.used = {(dirtrack, s) for s in skip}

    def sec(self, t, s):
        o = self.off[t] + 256 * s
        return memoryview(self.img)[o : o + 256]

    def alloc(self):
        """the next free sector, outwards from the directory track (as the DOS roughly does)"""
        order = []
        for d in range(1, self.tracks):
            for t in (self.dirtrack - d, self.dirtrack + d):
                if 1 <= t <= self.tracks:
                    order.append(t)
        for t in order:
            for s in range(self.spt(t)):
                if (t, s) not in self.used:
                    self.used.add((t, s))
                    return t, s
        raise ValueError('disk full')

    def file(self, data):
        """data as a sector chain; returns the first sector and the block count"""
        secs = [self.alloc() for _ in range(blocks(len(data)))]
        for i, (t, s) in enumerate(secs):
            c = data[254 * i : 254 * (i + 1)]
            b = self.sec(t, s)
            if i + 1 < len(secs):
                b[0], b[1] = secs[i + 1]
            else:
                b[0], b[1] = 0, len(c) + 1
            b[2 : 2 + len(c)] = c
        return secs[0], len(secs)

    def dirents(self, files, first):
        """directory entries (8 a sector) from sector `first` of the directory track"""
        # A directory link past the last sector would overwrite the next track's data.
        limit = (self.spt(self.dirtrack) - first) * 8
        ents, names = [], set()
        for name, data in files:
            if len(ents) >= limit:
                raise ValueError(f'directory full (maximum {limit} files)')
            encoded = _petscii(name, 16)
            if encoded in names:
                raise ValueError(f'duplicate disk filename after conversion: {name!r}')
            names.add(encoded)
            (t, s), n = self.file(data)
            e = bytearray(32)
            e[2] = 0x82  # PRG, closed
            e[3], e[4] = t, s
            e[5:21] = encoded
            e[30], e[31] = n & 255, n >> 8
            ents.append(e)
        sectors = [first]
        while len(sectors) * 8 < len(ents):
            sectors.append(sectors[-1] + 1)
            self.used.add((self.dirtrack, sectors[-1]))
        for i, s in enumerate(sectors):
            b = self.sec(self.dirtrack, s)
            if i + 1 < len(sectors):
                b[0], b[1] = self.dirtrack, sectors[i + 1]
            else:
                b[0], b[1] = 0, 255
            for j, e in enumerate(ents[8 * i : 8 * i + 8]):
                b[32 * j + 2 : 32 * j + 32] = e[2:]


def _d64_spt(t):
    return 21 if t <= 17 else 19 if t <= 24 else 18 if t <= 30 else 17


def write_d64(path, name, files, disk_id='WF'):
    d = _Disk(35, _d64_spt, 18, (0, 1))
    d.dirents(files, 1)
    bam = d.sec(18, 0)
    bam[0], bam[1], bam[2] = 18, 1, 0x41
    for t in range(1, 36):
        free = [s for s in range(_d64_spt(t)) if (t, s) not in d.used]
        bits = sum(1 << s for s in free)
        bam[4 * t : 4 * t + 4] = bytes([len(free), bits & 255, bits >> 8 & 255, bits >> 16 & 255])
    bam[0x90:0xA0] = _petscii(name, 16)
    bam[0xA0:0xA2] = b'\xa0\xa0'
    bam[0xA2:0xA4] = _petscii(disk_id, 2)
    bam[0xA4] = 0xA0
    bam[0xA5:0xA7] = b'2A'
    bam[0xA7:0xAB] = b'\xa0' * 4
    Path(path).write_bytes(d.img)


def write_d81(path, name, files, disk_id='WF', raw=()):
    d = _Disk(80, lambda t: 40, 40, (0, 1, 2, 3))
    for t, s, data in raw:
        for i in range(0, len(data), 256):
            if not 1 <= t <= 80 or not 0 <= s < 40 or t == 40 or (t, s) in d.used:
                raise ValueError(
                    f'raw data at track {t} sector {s}: past the disk, on the directory '
                    'track or over other data'
                )
            d.used.add((t, s))
            d.sec(t, s)[: len(data[i : i + 256])] = data[i : i + 256]
            s += 1
            if s == 40:
                t, s = t + 1, 0
    d.dirents(files, 3)
    h = d.sec(40, 0)
    h[0], h[1], h[2] = 40, 3, 0x44
    h[4:20] = _petscii(name, 16)
    h[20:22] = b'\xa0\xa0'
    h[22:24] = _petscii(disk_id, 2)
    h[24] = 0xA0
    h[25:27] = b'3D'
    h[27:29] = b'\xa0\xa0'
    for i, (bt, rng) in enumerate(((1, range(1, 41)), (2, range(41, 81)))):
        b = d.sec(40, bt)
        b[0], b[1] = (40, 2) if bt == 1 else (0, 255)
        b[2], b[3] = 0x44, 0xBB
        b[4:6] = _petscii(disk_id, 2)
        b[6], b[7] = 0xC0, 0
        for j, t in enumerate(rng):
            free = [s for s in range(40) if (t, s) not in d.used]
            bits = sum(1 << s for s in free)
            b[16 + 6 * j : 22 + 6 * j] = bytes(
                [len(free)] + [bits >> (8 * k) & 255 for k in range(5)]
            )
    Path(path).write_bytes(d.img)
