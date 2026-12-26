"""Start a program of your own: a directory with a C64 program, a drive kernel, its model, and
tests, all working.

    python3 tools/new_project.py ../plasma [--name "Plasma"]

The project may be anywhere; it finds this framework through the WULF64 environment variable, or
else at the path it had when the project was made. The files come from tools/template."""

import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = Path(__file__).resolve().parent / 'template'


def create(path, name=None):
    """write the project; returns its files"""
    path = Path(path).resolve()
    name = name or path.name
    stem = re.sub(r'[^a-z0-9-]', '-', name.lower()).strip('-')[:16] or 'program'
    title = re.sub(r'[^A-Z0-9 .,!?-]', ' ', name.upper()).strip()[:38] or 'A WULF64 PROGRAM'
    if path.exists() and (not path.is_dir() or any(path.iterdir())):
        raise ValueError(f'{path} is there already and not empty')
    path.mkdir(parents=True, exist_ok=True)
    files = []
    for source in sorted(TEMPLATE.iterdir()):
        if not source.is_file():
            continue
        text = source.read_text()
        for key, value in (
            ('@NAME@', name),
            ('@TITLE@', title),
            ('@FILE@', stem),
            ('@WULF64@', str(ROOT)),
        ):
            text = text.replace(key, value)
        (path / source.name).write_text(text)
        files.append(path / source.name)
    (path / '.gitignore').write_text('build/\n__pycache__/\n')
    return files


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('path', help='the new directory')
    ap.add_argument('--name', help="the program's name (default: the directory's)")
    a = ap.parse_args()
    try:
        files = create(a.path, a.name)
    except (OSError, ValueError) as error:
        ap.error(str(error))
    print(f'{files[0].parent}: ' + ', '.join(f.name for f in files))
    print('next: python3 build.py, python3 test.py, python3 run.py (README.md)')


if __name__ == '__main__':
    main()
