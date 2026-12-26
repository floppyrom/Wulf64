"""Build Wulf64: the node cores (1541 family, 1581), the job code and the two C64 parts. Needs
64tass.

    python3 tools/build.py [outdir]     # build/wulf64: FEATURES, resident $6000, setup $5000
    python3 tools/build.py --features cols,stats --resident 0x7000 --setup 0x6000 --map

As a module: build() below returns the paths of what it built.

Calls that a build leaves out return WF_ERR_STATE, jobs that need a missing feature WF_ERR_JOB. With
FEATURES the resident part is larger than the 8 KB at $8000-$9fff: use the command line's addresses
or another layout.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
import peergen
import xchggen

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
ROM = ((0xA000, 0xC000), (0xD000, 0x10000))
DRIVE_TYPE = {'1541': 1, '1571': 3}  # WF_TYPE of the two builds of core1541.s and free41.s


def tass(
    src, out, defines=(), listing=None, labels=None, nonlinear=False, *, prg=False, include_dirs=()
):
    """Assemble a raw image, a non-linear image or a PRG with its load address."""
    if nonlinear and prg:
        raise ValueError('choose either non-linear or PRG output')
    args = ['64tass', '-q', '-Wno-portable', '-I', os.path.join(ROOT, 'include'), '-o', out]
    for directory in include_dirs:
        args += ['-I', directory]
    if not prg:
        args.append('--nonlinear' if nonlinear else '-b')
    if listing:
        args += ['-L', listing]
    if labels:
        args += ['-l', labels]
    # 64tass 1.60 on macOS can misread -D definitions once they reach 512 bytes.
    # Assemble long lists as a first source file on stdin, before the program.
    assignments = [f'{k}={v}' for k, v in defines]
    prelude = ''.join(line + '\n' for line in assignments).encode()
    if len(prelude) >= 512:
        subprocess.run(args + ['-', src], input=prelude, check=True)
    else:
        subprocess.run(args + ['-D' + line for line in assignments] + [src], check=True)
    return out


def kernels(source, outdir, prefix='kernel'):
    """Assembles a kernel once per drive family; the 1541's build also serves the 1570 and 1571.
    Returns {drive: path} and {drive: label file}, for '1541' and '1581'."""
    paths, labels = {}, {}
    for drive in ('1541', '1581'):
        labels[drive] = os.path.join(outdir, f'{prefix}{drive}.lbl')
        paths[drive] = tass(
            source,
            os.path.join(outdir, f'{prefix}{drive}.bin'),
            [('WF_TYPE', 'WF_' + drive)],
            labels=labels[drive],
        )
    return paths, labels


def nonlinear_regions(path):
    """[(address, bytes)] of a 64tass --nonlinear file"""
    d, i, regs = Path(path).read_bytes(), 0, []
    while True:
        n = d[i] | d[i + 1] << 8
        if not n:
            return regs
        regs.append((d[i + 2] | d[i + 3] << 8, d[i + 4 : i + 4 + n]))
        i += 4 + n


def bigkset(regions, path, package='fpackage'):
    """64tass source of a WF_KS_BIG81 kernel set (label kset) for a 1581 kernel in these regions,
    one record each: the header, the free mode package's label, then the records and their bytes"""
    o = [f'kset    .byte WF_KS_BIG81 | {len(regions)}', f'        .word {package}']
    for k, _ in enumerate(regions):
        o += ['        .byte 1 << WF_1581', f'        .word kb{k}, kb{k}_end - kb{k}']
    for k, (a, data) in enumerate(regions):
        o += [f'kb{k}    .word ${a:04x}']
        o += [
            '        .byte ' + ', '.join(str(b) for b in data[i : i + 32])
            for i in range(0, len(data), 32)
        ]
        o += [f'kb{k}_end']
    Path(path).write_text('\n'.join(o) + '\n')
    return len(regions)


def label(labels, name):
    """Look up a numeric 64tass label, ignoring case."""
    key = name.lower()
    for line in Path(labels).read_text().splitlines():
        m = re.match(r'\s*(\w+)\s*=\s*(\$[0-9a-fA-F]+|\d+)\s*$', line)
        if m and m.group(1).lower() == key:
            v = m.group(2)
            return int(v[1:], 16) if v.startswith('$') else int(v)
    raise KeyError(f'{name} not in {labels}')


# the optional parts of the resident part, with their sizes: docs/disk-streams.md, or --map
FEATURES = ('plan', 'free', 'stream', 'eor', 'cols')  # default command-line build
STREAMS = ('diskprio', 'diskxor', 'diskmap', 'park81')  # what diskonly may have beside it
ALL_FEATURES = FEATURES + ('disk', 'diskonly', *STREAMS, 'park', 'stats', 'timeout', 'hook')


def memory_map(outdir):
    """C64 ranges (name, start, exclusive end), including buffers absent from the PRGs."""
    spans = []
    for part in ('resident', 'setup'):
        lab = Path(outdir) / (part + '.lbl')
        start = label(lab, 'wf_' + part)
        end = label(lab, 'wf_' + part + '_end')
        spans.append((part + ' part', start, end or 0x10000))
    zp = label(Path(outdir) / 'resident.lbl', 'wf_zp')
    return spans + [('zero page', zp, zp + 8)]


def chosen(features, disk_map):
    """the features of a build, checked: a tuple of names of ALL_FEATURES"""
    features = (features,) if isinstance(features, str) else tuple(features)
    for feature in features:
        if feature not in ALL_FEATURES:
            raise ValueError(f'unknown feature {feature!r}, choose from {", ".join(ALL_FEATURES)}')
    if 'diskonly' in features:
        alone = ('free', 'disk', 'diskonly')
        others = set(features) - {*alone, *STREAMS}
        if others:
            names = ', '.join(sorted(others))
            raise ValueError(f'diskonly builds disk streams alone: leave out {names}')
        features = alone + tuple(f for f in STREAMS if f in features)
    if {'diskprio', 'diskxor', 'diskmap'} & set(features) and 'disk' not in features:
        raise ValueError('diskprio, diskxor and diskmap go with disk (or diskonly)')
    if ('diskmap' in features) != (disk_map is not None):
        raise ValueError("feature diskmap and disk_map (the nodes' 256-byte map) go together")
    if disk_map is not None and os.path.getsize(disk_map) != 256:
        raise ValueError(f'{disk_map}: the map must be 256 bytes')
    return features


def check_addresses(resident, setup, zp, features):
    for part, addr in (('resident', resident), ('setup', setup)):
        if not 0 <= addr <= 0xFFFF:
            raise ValueError(f'{part} address must fit in 16 bits')
    vectors = [('wf_gate', 124), ('wf_xloop', 140)]  # their offsets are the ABI: no padding
    if 'hook' in features:
        vectors.append(('wf_bghook', 150))
    for name, offset in vectors:
        if (resident + offset) & 0xFF == 0xFF:
            raise ValueError(
                f'the resident part at ${resident:04x} would put the jump vector {name} on the '
                'last byte of a page, which the 6502 reads wrongly (JMP ($xxFF)): move it, best '
                'to a page start'
            )
    if not 0x02 <= zp <= 0xF8:
        raise ValueError('WF_ZP needs 8 bytes of zero page after the CPU port (start $02-$f8)')


def regions_file(path, regions):
    """writes [(address, bytes)] as 64tass --nonlinear does: per region its length, address and
    bytes, then a zero length"""
    with open(path, 'wb') as f:
        for addr, data in regions:
            f.write(len(data).to_bytes(2, 'little') + addr.to_bytes(2, 'little') + data)
        f.write(b'\0\0')
    return path


def drive_images(outdir, slowf, slowf71, disk_idle, disk_map):
    """assembles all that runs on the drives: {name: path}"""

    def drive(source, name, defines=(), **kw):
        return tass(
            os.path.join(ROOT, 'src', 'drive', source),
            os.path.join(outdir, name + '.bin'),
            defines,
            os.path.join(outdir, kw.pop('listing', name) + '.lst'),
            **kw,
        )

    def labels(name):
        return os.path.join(outdir, name + '.lbl')

    out = {}
    # the node cores; the 1571's is core1541.s built for the 1571
    for name, late in (('1541', slowf), ('1571', slowf71)):
        defines = [('WF_TYPE', DRIVE_TYPE[name])] + ([('SLOWF', late)] if late is not None else [])
        out['core' + name] = drive(
            'core1541.s', 'core' + name, defines, labels=labels('core' + name)
        )
    out['core1581'] = drive('core1581.s', 'core1581', labels=labels('core1581'))
    out['job'] = drive('job.s', 'job')
    out['boot81'] = drive('boot81.s', 'boot81')  # the 1581's boot receiver and park loop

    # the 1581's overlays call the core's qreset and sendblk
    sym = os.path.join(outdir, 'free81-sym.inc')
    with open(sym, 'w') as f:
        for n in ('qreset', 'sendblk'):
            f.write(f'{n} = ${label(labels("core1581"), n):04x}\n')
    core = [('FREESYM', f'"{sym}"')]
    out['stream'] = drive(
        'stream81.s',
        'wfstream',
        core,
        listing='stream81',
        labels=labels('stream81'),
        nonlinear=True,
    )
    options = []
    if disk_idle:
        options += [('IDLE', 1), ('IDLE_INC', f'"{os.path.abspath(disk_idle)}"')]
    if disk_map:
        options += [('MAP', 1), ('MAP_BIN', f'"{os.path.abspath(disk_map)}"')]
    out['disk'] = drive(
        'disk81.s', 'wfdisk', options, listing='disk81', labels=labels('disk81'), nonlinear=True
    )
    out['free81'] = drive('free81.s', 'free81', core, nonlinear=True)
    out['free81s'] = drive('free81.s', 'free81s', [*core, ('SAFE', 1)], nonlinear=True)

    # the 1541 family's free mode replaces parts of its core: the C64 keeps those bytes of each
    # build to put them back
    for name in ('1541', '1571'):
        out['free' + name] = drive(
            'free41.s', 'free' + name, [('WF_TYPE', DRIVE_TYPE[name])], nonlinear=True
        )
        image = Path(out['core' + name]).read_bytes()  # it starts at $0400
        lab = labels('core' + name)
        frame, end = label(lab, 'frame'), label(lab, 'waitsig') + 9
        assert (frame, end) == (0x0131, 0x01CF), (hex(frame), hex(end))
        stack = label(lab, 'stk_img') - 0x0400  # the stack page code's place in the image
        out['r' + name] = regions_file(
            os.path.join(outdir, f'restore{name}.bin'),
            [(0x0131, image[stack + 0x31 : stack + 0xCF]), (0x0700, image[0x300:0x3ED])],
        )

    # the 1581 free mode core for big kernels: one region, the image at $0400, then its copier
    image = Path(drive('freecore81.s', 'freecore81', labels=labels('freecore81'))).read_bytes()
    assert 0x300 < len(image) <= 0x340, len(image)
    out['big81'] = regions_file(os.path.join(outdir, 'big81.bin'), [(0x0400, image)])
    return out


def free_packages(outdir, images):
    """The free mode package (wffree.bin): what wf_job uploads for WF_FREE, for the part to include
    anywhere and name in its job descriptor. A header of six offsets from its start (the 1581 code,
    the 1581 code with SAFE transfers, the 1541 family's, the 1541's and the 1571's own core code to
    put back, the 1581 free mode core), then those non-linear images. And the package of a part that
    runs only on the 1581 free mode core (WF_KS_BIG81): every entry names that core's image."""
    data = {k: Path(path).read_bytes() for k, path in images.items()}
    assert data['free1541'] == data['free1571']
    parts = [data[k] for k in ('free81', 'free81s', 'free1541', 'r1541', 'r1571', 'big81')]
    header, offset = b'', 12
    for part in parts:
        header += offset.to_bytes(2, 'little')
        offset += len(part)
    paths = {}
    for name, file, package in (
        ('free', 'wffree.bin', header + b''.join(parts)),
        ('freebig', 'wffree-big81.bin', (12).to_bytes(2, 'little') * 6 + data['big81']),
    ):
        paths[name] = os.path.join(outdir, file)
        Path(paths[name]).write_bytes(package)
    return paths


def resident_defines(images, features, kfast, fprof):
    """the resident part's build options"""

    def has(*names):
        return int(any(n in features for n in names))

    return [
        ('JOBBIN', f'"{images["job"]}"'),
        ('BOOT81BIN', f'"{images["boot81"]}"'),
        ('KUPFAST', kfast),
        ('FPROF', fprof),
        ('WFF_PLAN', has('plan')),
        ('WFF_FREE', has('free', 'stream', 'disk')),
        ('WFF_FREEJOBS', int('free' in features and 'diskonly' not in features)),
        ('WFF_STREAM', has('stream')),
        ('WFF_DISK', has('disk')),
        ('WFF_DISKONLY', has('diskonly')),
        ('WFF_DKPRIO', has('diskprio')),
        ('WFF_DKXOR', has('diskxor')),
        ('WFF_DKMAP', has('diskmap')),
        ('WFF_EOR', has('eor')),
        ('WFF_PARK', 1 if 'park' in features else 2 if 'park81' in features else 0),
        ('WFF_COLS', has('cols')),
        ('WFF_HOOK', has('hook')),
        ('WFF_STATS', has('stats')),
        ('WFF_TIMEOUT', has('timeout')),
    ]


def check_map(spans, allow_rom):
    """stops when a part wraps past $ffff, lies under ROM or I/O, or on another part"""
    for i, (what, start, end) in enumerate(spans):
        if end <= start or end > 0x10000:
            sys.exit(f'the {what} at ${start:04x} wraps past $ffff')
        if not allow_rom and any(start < hi and end > lo for lo, hi in ROM):
            sys.exit(
                f'the {what} at ${start:04x}-${end - 1:04x} lies under ROM or I/O: '
                'move it or pass allow_rom'
            )
        for other, lo, hi in spans[:i]:
            if start < hi and end > lo:
                sys.exit(f'the {other} and the {what} overlap')


def build(
    outdir=None,
    resident=0x8000,
    setup=0x6000,
    zp=0xF8,
    slowf=None,
    slowf71=None,
    allow_rom=False,
    kfast=1,
    fprof=0,
    features=(),
    defines=(),
    setup_defines=(),
    disk_idle=None,
    disk_map=None,
):
    """Builds everything into outdir; returns the paths: 'resident' (wulf64-c64.prg), 'setup'
    (wfsetup-c64.prg) and the drive images by name.

    features        names of ALL_FEATURES: docs/c64-api.md says what each one adds
    allow_rom       both C64 parts read their own data with the CPU, so neither may lie under the
                    BASIC ROM, the I/O area or the KERNAL unless the program banks them out
    defines, setup_defines   (name, value) pairs for the resident and the setup part (setup.s:
                    WFF_INSTALL 0 is a detector only, wf_install left out with the core images)
    disk_idle       disk streams: a file with idle_init and idle_step, which the nodes run in their
                    waits (the job then needs WF_JF_IDLE)
    disk_map        diskmap: 256 bytes, the map the bytes of the streams that ask for it go through
    slowf, slowf71  tests: the 1541 or the 1571 followers late by so many cycles
    kfast, fprof    tests: the options KUPFAST and FPROF of the resident part
    """
    features = chosen(features, disk_map)
    check_addresses(resident, setup, zp, features)
    # an absolute path: 64tass resolves includes from the source
    outdir = os.path.abspath(outdir or os.path.join(ROOT, 'build', 'wulf64'))
    os.makedirs(outdir, exist_ok=True)
    out = drive_images(outdir, slowf, slowf71, disk_idle, disk_map)
    out.update(free_packages(outdir, out))
    out['resident'] = os.path.join(outdir, 'wulf64-c64.prg')
    out['setup'] = os.path.join(outdir, 'wfsetup-c64.prg')
    common = [
        ('WF_RESIDENT', f'${resident:04x}'),
        ('WF_SETUP', f'${setup:04x}'),
        ('WF_ZP', f'${zp:02x}'),
    ]
    setup_defs = [(f'CORE{n}BIN', f'"{out["core" + n]}"') for n in ('1541', '1571', '1581')]
    setup_defs += [('BOOT81BIN', f'"{out["boot81"]}"'), ('WFF_HOOK', int('hook' in features))]
    # Only replace the last usable pair of C64 programs once both assemble and fit.
    with tempfile.TemporaryDirectory(dir=outdir) as tmp:
        staged = Path(tmp)
        try:
            tass(
                os.path.join(ROOT, 'src', 'c64', 'resident.s'),
                staged / 'wulf64-c64.prg',
                [*common, *resident_defines(out, features, kfast, fprof), *defines],
                staged / 'resident.lst',
                staged / 'resident.lbl',
            )
        except subprocess.CalledProcessError:
            if resident < 0x10000 - 15000:  # the largest is under 15,000 bytes
                raise
            sys.exit(f'the resident part at ${resident:04x} does not fit below $ffff')
        tass(
            os.path.join(ROOT, 'src', 'c64', 'setup.s'),
            staged / 'wfsetup-c64.prg',
            [*common, *setup_defs, *setup_defines],
            labels=staged / 'setup.lbl',
        )
        check_map(memory_map(staged), allow_rom)
        for path in staged.iterdir():
            path.replace(Path(outdir) / path.name)
    return out


def xchg(outdir, block=32, fam='81', slow=False):
    """the in-frame exchange's block code (tools/xchggen.py) for kernels that include
    src/drive/xchg81.inc, fam '81' (the 1581) or '41' (the 1541 family): returns the talker's and
    the listener's include paths (XCHG_TALK, XCHG_LIST); slow: the 1581's code at a 1541's timing
    (XCHG_TALKS, XCHG_LISTS), for a 1581 kernel that may run beside a 1541"""
    return xchggen.write(outdir, block, fam, slow)


def xchg2(outdir, block=32):
    """the 2-bit in-frame exchange's block code (1581 clusters, XCHG_2BIT): returns the talker's and
    the listener's include paths (XCHG_TALK2, XCHG_LIST2)"""
    return xchggen.write2(outdir, block)


def peer(outdir, org=0x1E00, block=32):
    """the 1581 peer library (src/drive/peer81.s) at org, for the kernel set; returns its path
    (a kernel binary: load address first) and its end address"""
    talk, lst = peergen.write(outdir, block)
    lab = os.path.join(outdir, f'peer81-{org:04x}.lbl')
    path = tass(
        os.path.join(ROOT, 'src', 'drive', 'peer81.s'),
        os.path.join(outdir, f'peer81-{org:04x}.bin'),
        [
            ('PEERORG', f'${org:04x}'),
            ('PEERB', block),
            ('PEER_TALK', f'"{talk}"'),
            ('PEER_LIST', f'"{lst}"'),
        ],
        labels=lab,
    )
    return path, label(lab, 'peer_end')


def main():
    parser = argparse.ArgumentParser(description='Build Wulf64 for a C64 memory layout.')
    parser.add_argument('outdir', nargs='?', default=os.path.join(ROOT, 'build', 'wulf64'))
    parser.add_argument(
        '--features',
        default=','.join(FEATURES),
        metavar='LIST',
        help=f'comma-separated features ({", ".join(ALL_FEATURES)}) or none. '
        f'Default: {",".join(FEATURES)}',
    )
    for arg, default in (('resident', 0x6000), ('setup', 0x5000), ('zp', 0xF8)):
        parser.add_argument(
            '--' + arg,
            type=lambda s: int(s, 0),
            default=default,
            metavar='ADDR',
            help=f'{arg} address (decimal or 0x hex, default {default:#x})',
        )
    parser.add_argument(
        '--disk-idle',
        metavar='FILE',
        help="disk streams: idle_init and idle_step for the nodes' waits (docs/disk-streams.md)",
    )
    parser.add_argument(
        '--disk-map',
        metavar='FILE',
        help="disk streams, with feature diskmap: the nodes' 256-byte map for the streams whose "
        'track has WF_DK_MAP (docs/disk-streams.md)',
    )
    parser.add_argument('--allow-rom', action='store_true', help='allow placement under ROM or I/O')
    parser.add_argument('--map', action='store_true', help='show the occupied C64 memory ranges')
    args = parser.parse_args()
    features = () if args.features == 'none' else [f.strip() for f in args.features.split(',')]
    try:
        out = build(
            args.outdir,
            args.resident,
            args.setup,
            args.zp,
            features=features,
            allow_rom=args.allow_rom,
            disk_idle=args.disk_idle,
            disk_map=args.disk_map,
        )
    except ValueError as exc:
        parser.error(str(exc))
    for k, v in out.items():
        print(f'{k:9s} {os.path.getsize(v):5d} bytes  {os.path.relpath(v, ROOT)}')
    if args.map:
        print('C64 memory including working buffers')
        for what, start, end in memory_map(args.outdir):
            print(f'{what:14s}  ${start:04x}-${end - 1:04x}  {end - start:5d} bytes')


if __name__ == '__main__':
    main()
