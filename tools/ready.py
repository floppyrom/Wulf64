"""Builds the ready-made drive programs (kernels/, docs/ready-made.md) as files, each for both drive
families: NAME1541.bin, which runs on the 1570 and 1571 too, and NAME1581.bin. A program in any
assembler can load them and put them into its kernel set (docs/c64-api.md, wf_kernel).

    python3 tools/ready.py prebuilt
"""

import sys
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory

sys.path.append(str(Path(__file__).resolve().parent))
import easy


def build(out):
    """the files in out: {name: {drive: path}}"""
    files, out = {}, Path(out)
    out.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory() as work:
        for name in easy.READY:
            paths, _ = easy.kernels(name, work)
            files[name] = {drive: out / f'{name}{drive}.bin' for drive in paths}
            for drive, path in paths.items():
                copyfile(path, files[name][drive])
    return files


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    for name, paths in build(sys.argv[1]).items():
        sizes = ', '.join(f'{path.stat().st_size - 2} bytes on a {d}' for d, path in paths.items())
        print(f'{name}: {sizes}')
