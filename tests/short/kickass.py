"""The short form for KickAssembler: builds a program with KickAss.jar, whose path is in KICKASS_JAR,
and the framework's parts where the release's prebuilt folder has them ($5000, $6000)."""

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / 'tools')]
import ready
from bypath import load

wulf64 = load('tools/build.py')


def missing():
    """why the tests for KickAssembler cannot run, or ''"""
    if not os.environ.get('KICKASS_JAR'):
        return 'KICKASS_JAR is not set (the path of KickAss.jar)'
    return '' if shutil.which('java') else 'java is not there'


def assemble(source, out, resident=0x6000, setup=0x5000, **variables):
    """KickAssembler's run: its output, and whether it wrote the program"""
    parts = Path(out) / f'prebuilt-{resident:04x}'
    if not parts.is_dir():
        wulf64.build(str(parts), resident=resident, setup=setup, features=wulf64.FEATURES)
        ready.build(parts)
    prg = Path(out) / f'{Path(source).stem}.prg'
    prg.unlink(missing_ok=True)
    command = ['java', '-jar', os.environ['KICKASS_JAR'], str(source), '-odir', str(out)]
    command += ['-libdir', str(ROOT / 'include' / 'kickass'), '-libdir', str(parts)]
    command += ['-symbolfile', '-symbolfiledir', str(out)]
    command += [f':{name}={value}' for name, value in variables.items()]
    run = subprocess.run(command, capture_output=True, text=True)
    return run.stdout + run.stderr, prg.is_file()


def build(source, out, **variables):
    """the PRG's path; its labels are beside it (.sym)"""
    log, done = assemble(source, out, **variables)
    if not done:
        raise RuntimeError(f'{source}\n{log}')
    return Path(out) / f'{Path(source).stem}.prg'


def labels(prg):
    """the program's own labels, not those inside macros and scopes"""
    text = Path(prg).with_suffix('.sym').read_text()
    return {n: int(v, 16) for n, v in re.findall(r'^\.label (\w+)=\$([0-9a-f]+)', text, re.M)}


def kernels(prg):
    """the drive code out of the program: {drive: path}, as tools/build.py's kernels() writes it"""
    data, at, out = prg.read_bytes(), labels(prg), {}
    start = int.from_bytes(data[:2], 'little')
    for drive, name in (('1541', 'wulf_k41'), ('1581', 'wulf_k81')):
        out[drive] = prg.with_name(f'{prg.stem}{drive}.bin')
        first, end = (at[n] - start + 2 for n in (name, f'{name}_end'))
        out[drive].write_bytes(data[first:end])
    return out
