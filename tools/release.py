"""Package a release: dist/wulf64-<VERSION>.zip with the framework built ready to include, the
include files, the examples ready to run (hello, screens, fractal, streams; chain when TSCrunch
from tools/setup.sh is there), and the documentation.

    python3 tools/release.py

The prebuilt framework uses the command-line defaults (plan, free, stream, eor and cols)
with the resident part at $6000 and setup at $5000. To change addresses or features,
run tools/build.py with 64tass and Python.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from bypath import load

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
VERSION = Path(ROOT, 'VERSION').read_text().strip()
DIST = os.path.join(ROOT, 'dist')


def source_files(root):
    """Include the inputs needed to rebuild from an extracted package."""
    tracked = None
    if (root / '.git').exists():
        # Keep local scratch files out of releases. Extracted archives have no index.
        tracked = set(
            subprocess.check_output(['git', '-C', str(root), 'ls-files', '-z'], text=True).split(
                '\0'
            )
        )
    for f in (
        'README.md', 'LICENSE', 'CHANGELOG.md', 'VERSION', 'AGENTS.md',
        'CONTRIBUTING.md', 'pyproject.toml',
    ):  # fmt: skip
        yield root / f
    for directory, suffixes in (
        ('include', {'.inc', '.asm'}),
        ('src', {'.s', '.inc'}),
        ('tools', {'.py', '.sh', '.s', '.md', '.go'}),
        ('examples', {'.s', '.asm', '.inc', '.py', '.md'}),
        ('kernels', {'.s', '.py'}),
        ('tests', {'.py', '.s', '.asm', '.inc', '.cfg', '.txt'}),
        ('docs', {'.md', '.json', '.gif', '.png'}),
        ('third_party', {'.md', '.txt', '.prg', '.inc', '.s'}),
    ):
        for p in sorted((root / directory).rglob('*')):
            if (
                p.is_file()
                and not p.is_symlink()
                and (p.suffix in suffixes or p.name == 'LICENSE')
                and (tracked is None or p.relative_to(root).as_posix() in tracked)
                and not any(part.startswith('.') for part in p.relative_to(root).parts)
            ):
                yield p


def portable_labels(path):
    # File-valued defines contain the builder's absolute paths. Keep the symbols.
    # The assembler can enumerate the same symbol table in different orders.
    lines = Path(path).read_text().splitlines()
    return ''.join(line + '\n' for line in sorted(lines) if not re.match(r'^\w+\s*=\s*"', line))


def verify(path, name):
    """Check the installed files independently of the source tree."""
    with tempfile.TemporaryDirectory() as work, zipfile.ZipFile(path) as z:
        z.extractall(work)
        package = Path(work) / name
        env = dict(os.environ, PYTHONPATH='')
        for script in (
            ['tools/gen_api.py', '--check'],
            ['tools/check_docs.py'],
            ['tools/build.py'],
            ['examples/hello/build.py'],
            [
                'tools/easy.py',
                'examples/short/hello.s',
                'examples/short/kernel.s',
                '--out',
                'build/short',
            ],
            ['tools/diagnose.py'],
        ):
            subprocess.run(
                [sys.executable, *script],
                cwd=package,
                env=env,
                check=True,
                stdout=subprocess.DEVNULL,
            )
        for folder, shipped, names in (
            (
                'wulf64',
                'prebuilt',
                [
                    'wulf64-c64.prg',
                    'wfsetup-c64.prg',
                    'wffree.bin',
                    'wffree-big81.bin',
                    'wfstream.bin',
                ],
            ),
            ('hello', 'examples/hello', ['hello.prg', 'hello.d64', 'hello.d81']),
            ('short', 'examples/short', ['hello.prg', 'hello.d64', 'hello.d81']),
            ('diagnose', 'prebuilt', ['wfdiag.prg', 'wfdiag.d64', 'wfdiag.d81']),
        ):
            for file in names:
                if (package / 'build' / folder / file).read_bytes() != (
                    package / shipped / file
                ).read_bytes():
                    raise ValueError(f'packaged {file} did not reproduce')


def main():
    build = load('tools/build.py')
    out = os.path.join(ROOT, 'build', 'release')
    shutil.rmtree(out, ignore_errors=True)
    fw = build.build(out, 0x6000, 0x5000, features=build.FEATURES)
    load('tools/diagnose.py').build_scan(Path(out) / 'diagnose')
    ready = {}  # example: its built files (the disk images and the PRG)
    for ex in ('hello', 'screens', 'fractal'):
        prg = load(f'examples/{ex}/build.py').build()
        ready[ex] = [prg, prg[:-4] + '.d64', prg[:-4] + '.d81']
    short = Path(ROOT, 'examples', 'short')
    prg = str(load('tools/easy.py').build(short / 'hello.s', short / 'kernel.s', f'{out}/short'))
    ready['short'] = [prg, prg[:-4] + '.d64', prg[:-4] + '.d81']
    easy = load('tools/easy.py')
    ready['ready'] = []
    for kernel in easy.READY:
        prg = str(
            easy.build(Path(ROOT, 'examples', 'ready', f'{kernel}.s'), kernel, f'{out}/ready')
        )
        ready['ready'] += [prg, prg[:-4] + '.d64', prg[:-4] + '.d81']
    kernels = load('tools/ready.py').build(f'{out}/kernels')
    prg = load('examples/streams/build.py').build()
    ready['streams'] = [prg] + [
        os.path.join(os.path.dirname(prg), f'streams{d}.d81') for d in (8, 9, 10)
    ]
    ts = os.environ.get('TSCRUNCH', os.path.join(ROOT, '.tools', 'tscrunch', 'tscrunch'))
    if os.path.exists(ts):  # part 2 is packed with TSCrunch
        ready['chain'] = [load('examples/chain/build.py').build(100, 0)['d81']]
    else:
        print('no TSCrunch (tools/setup.sh): examples/chain without its disk image')
    os.makedirs(DIST, exist_ok=True)
    name = f'wulf64-{VERSION}'
    path = os.path.join(DIST, name + '.zip')
    with tempfile.TemporaryDirectory(dir=DIST) as staging:
        staged = Path(staging) / (name + '.zip')
        write_zip(staged, name, fw, ready, kernels, out)
        verify(staged, name)
        staged.replace(path)
    print(f'{os.path.relpath(path, ROOT)}: {os.path.getsize(path)} bytes, extracted rebuild passed')
    return path


def write_zip(path, name, fw, ready, kernels, out):
    with zipfile.ZipFile(path, 'w') as z:

        def write(arc, data):
            # Stable timestamps and file modes across different build machines.
            info = zipfile.ZipInfo(f'{name}/{arc}')
            info.create_system = 3
            info.external_attr = (0o100755 if arc.endswith('.sh') else 0o100644) << 16
            z.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)

        for p in source_files(Path(ROOT)):
            write(p.relative_to(ROOT).as_posix(), p.read_bytes())
        for key, arc in (
            ('resident', 'wulf64-c64.prg'),
            ('setup', 'wfsetup-c64.prg'),
            ('free', 'wffree.bin'),
            ('freebig', 'wffree-big81.bin'),
            ('stream', 'wfstream.bin'),
        ):
            write(f'prebuilt/{arc}', Path(fw[key]).read_bytes())
        for files in kernels.values():
            for file in files.values():
                write(f'prebuilt/{file.name}', file.read_bytes())
        for file in ('wfdiag.prg', 'wfdiag.d64', 'wfdiag.d81'):
            write(f'prebuilt/{file}', (Path(out) / 'diagnose' / file).read_bytes())
        write('prebuilt/wulf64-c64.lbl', portable_labels(Path(out) / 'resident.lbl'))
        write('prebuilt/wfsetup-c64.lbl', portable_labels(Path(out) / 'setup.lbl'))
        write(
            'prebuilt/README.txt',
            'Built with plan, free, stream, eor and cols. Set WF_RESIDENT = $6000 and\n'
            'WF_SETUP = $5000 before including wulf64.inc. Run python3 tools/build.py --map\n'
            'to see the working buffers. See docs/tools.md for other build options.\n'
            'NAME1541.bin and NAME1581.bin are the ready-made drive programs\n'
            '(docs/ready-made.md). wfdiag is the standalone PAL timing scan. See docs/tools.md before use.\n',
        )
        for ex in ('short', 'ready', 'hello', 'screens', 'fractal', 'streams', 'chain'):
            for f in ready.get(ex, ()):
                write(f'examples/{ex}/{os.path.basename(f)}', Path(f).read_bytes())


if __name__ == '__main__':
    main()
