"""Builds a program in the short form (docs/short-form.md): the framework, the kernel for each drive
family, the C64 program, and disk images with it. It needs only 64tass and Python.

    python3 tools/easy.py hello.s kernel.s              # build/hello.prg, .d64 and .d81
    python3 tools/easy.py hello.s kernel.s --features cols,stats --resident 0x9000 --setup 0x7000

hello.s includes wfeasy.inc and wfend.inc, kernel.s includes wfkeasy.inc. In place of kernel.s goes the
name of a ready-made drive program (docs/ready-made.md): python3 tools/easy.py main.s points3d. The
files go into build/ beside hello.s, or to --out. As a module: build() below.
"""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
import diskimg
from bypath import load
from check_kernel import check_kernel

wulf64 = load('tools/build.py')
KERNELS = Path(__file__).resolve().parents[1] / 'kernels'
READY = tuple(sorted(p.stem for p in KERNELS.glob('*.s')))  # the ready-made drive programs


def build(
    main,
    kernel,
    out=None,
    *,
    name=None,
    features=('cols',),
    resident=0x8000,
    setup=0x6000,
    zp=0xF8,
    defines=(),
):
    """Builds main and kernel (paths) into out; returns the PRG's path. The disk images and the labels
    are beside it. name: the program's, if not main's. The other parameters: build() in build.py."""
    main = Path(main).resolve()
    out = Path(out).resolve() if out else main.parent / 'build'
    drive, _ = kernels(kernel, out)
    parts = wulf64.build(
        str(out / 'wulf64'), resident=resident, setup=setup, zp=zp, features=features
    )
    name = name or main.stem
    prg = out / f'{name}.prg'
    names = {
        'WF_RESIDENT': f'${resident:04x}',
        'WF_SETUP': f'${setup:04x}',
        'WF_FEATURES': f'"{",".join(features)}"',
        'K41BIN': f'"{drive["1541"]}"',
        'K81BIN': f'"{drive["1581"]}"',
        'SETUPPRG': f'"{parts["setup"]}"',
        'RESPRG': f'"{parts["resident"]}"',
    }
    wulf64.tass(
        str(main),
        str(prg),
        [*names.items(), *defines],
        labels=str(prg.with_suffix('.lbl')),
        prg=True,
    )
    data = prg.read_bytes()
    diskimg.write_d64(str(prg.with_suffix('.d64')), name, [(name, data)])
    diskimg.write_d81(str(prg.with_suffix('.d81')), name, [(name, data)])
    return prg


def kernels(source, out):
    """Builds the drive side alone, for each drive family, and checks that it fits; returns {drive:
    path} and {drive: label file}. source: a file or the name of a ready-made drive program"""
    if str(source) in READY and not Path(source).is_file():
        source = KERNELS / f'{source}.s'
    source, out = Path(source).resolve(), Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    paths, labels = wulf64.kernels(str(source), str(out), source.stem)
    for drive, path in paths.items():
        check_kernel(path, drive)
    return paths, labels


def labels(prg):
    """the labels of a program that build() made: {name: address}"""
    text = Path(prg).with_suffix('.lbl').read_text()
    found = re.findall(r'^(\w+)\s*=\s*(\$[0-9a-f]+|\d+)$', text, re.M)
    return {name: int(v[1:], 16) if v[0] == '$' else int(v) for name, v in found}


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument('main', type=Path, help='the C64 program')
    parser.add_argument('kernel', type=Path, help=f'the drive side, or one of {", ".join(READY)}')
    parser.add_argument('--out', type=Path, help='the folder for the results')
    parser.add_argument('--name', help="the program's name (default: the C64 program's file name)")
    parser.add_argument('--features', default='cols', metavar='LIST', help='default: cols')
    for part, default in (('resident', 0x8000), ('setup', 0x6000), ('zp', 0xF8)):
        parser.add_argument(
            f'--{part}', type=lambda s: int(s, 0), default=default, help=f'default: {default:#x}'
        )
    a = parser.parse_args()
    features = tuple(f.strip() for f in a.features.split(',') if f.strip() not in ('', 'none'))
    try:
        prg = build(
            a.main, a.kernel, a.out, name=a.name,
            features=features, resident=a.resident, setup=a.setup, zp=a.zp,
        )  # fmt: skip
    except subprocess.CalledProcessError:
        sys.exit(1)  # 64tass has said why
    except (OSError, ValueError) as error:
        sys.exit(f'{error}')
    print(f'{os.path.relpath(prg)} ({prg.stat().st_size} bytes), with a .d64 and a .d81')


if __name__ == '__main__':
    main()
