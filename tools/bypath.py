"""Load a Python file as a module by its path. The framework, the examples and every project made
from the template have a build.py of their own, which a plain import cannot tell apart.

    from bypath import load
    wulf64 = load('tools/build.py')     # relative to the repository, or an absolute path
"""

import importlib.util
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load(path):
    path = (ROOT / path).resolve()
    name = re.sub(r'\W', '_', '_'.join(path.with_suffix('').parts[-2:]))
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module
