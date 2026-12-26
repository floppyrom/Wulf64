"""Build @NAME@: the framework, the kernel for both drive families, the program, and disk images
with it.

    python3 build.py            # build/@FILE@.prg, .d64 (1541, 1570, 1571) and .d81 (1581)

The framework is at WULF64 (an environment variable; without it the checkout this project was made
from)."""

import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
WULF64 = Path(os.environ.get('WULF64') or r'@WULF64@')
if not (WULF64 / 'tools' / 'easy.py').is_file():
    sys.exit(f'no Wulf64 at {WULF64}: set WULF64 to its directory')
sys.path.insert(0, str(WULF64 / 'tools'))
import easy  # tools/easy.py

OUT = HERE / 'build'
FEATURES = ('cols',)  # the framework's optional parts (docs/which-call.md): cols for wulf_columns
RESIDENT, SETUP, ZP = 0x8000, 0x6000, 0xF8  # where the framework goes in C64 memory


def build():
    """the program's path"""
    return easy.build(
        HERE / 'main.s', HERE / 'kernel.s', OUT, name='@FILE@',
        features=FEATURES, resident=RESIDENT, setup=SETUP, zp=ZP,
    )  # fmt: skip


def kernels():
    """the kernel's two builds and their labels: {drive: path}, {drive: labels}"""
    return easy.kernels(HERE / 'kernel.s', OUT)


if __name__ == '__main__':
    path = build()
    print(f'{os.path.relpath(path)} ({path.stat().st_size} bytes) and its disk images')
