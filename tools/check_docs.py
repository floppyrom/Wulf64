"""Check the documentation: every relative link and #anchor resolves, and every ```asm snippet in
README.md, docs/ and examples/ assembles with 64tass against the real include files.

    python3 tools/check_docs.py [-v]

Snippets are often fragments. A snippet that includes wfkernel.inc is assembled as it is, once for
the 1541 family and once for the 1581. Any other snippet is wrapped in a minimal C64 program that
includes wulf64.inc (and wfkernel.inc when it uses the kernel's names); lines that are only "..."
are dropped, and labels the snippet uses but leaves to the reader (kset, job, ...) are defined as
dummies until it assembles or an error remains that is not a missing label. So what is checked is
the syntax and every framework name, constant and macro the snippet uses.
"""

import glob
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
INC = os.path.join(ROOT, 'include')
VERBOSE = '-v' in sys.argv
FRAMEWORK = r'(wf_|WF_|wfn_|wfk_|WFK_|WFP_|WFF_|xl_|XL_|idle_|IDLE_|xchg|XCHG_|rc_|RC_|ld_|LDR_)'


def files():
    out = [os.path.join(ROOT, f) for f in ('README.md', 'CONTRIBUTING.md', 'AGENTS.md')]
    out += sorted(glob.glob(os.path.join(ROOT, 'docs', '*.md')))
    out += sorted(glob.glob(os.path.join(ROOT, 'examples', '*', 'README.md')))
    return [f for f in out if os.path.exists(f)]


def anchors(path):
    out = set()
    for h in re.findall(r'^#+ (.+)$', open(path).read(), re.M):
        a = re.sub(r'[`*]', '', h.strip().lower())
        out.add(re.sub(r'[^\w\- ]', '', a).replace(' ', '-'))
    return out


def check_links():
    bad = []
    for f in files():
        for link in re.findall(r'\]\(([^)\s]+)\)', open(f).read()):
            if re.match(r'[a-z]+:', link):
                continue
            path, _, anchor = link.partition('#')
            target = os.path.normpath(os.path.join(os.path.dirname(f), path)) if path else f
            if not os.path.exists(target):
                bad.append(f'{os.path.relpath(f, ROOT)}: no such file: {link}')
            elif anchor and target.endswith('.md') and anchor not in anchors(target):
                bad.append(f'{os.path.relpath(f, ROOT)}: no such anchor: {link}')
    return bad


def snippets():
    for f in files():
        text = open(f).read()
        for m in re.finditer(r'```asm\n(.*?)```', text, re.S):
            line = text[: m.start()].count('\n') + 2
            if text[: m.start()].rstrip().endswith('<!-- check: skip -->'):
                continue  # it needs generated files, or another test builds it
            yield os.path.relpath(f, ROOT), line, m.group(1)


def clean(src):
    out = []
    for l in src.splitlines():
        code = l.split(';', 1)[0]
        if code.strip() == '...':
            continue
        m = re.match(r'^([\w+-]+)\s+\.\.\.\s*$', code)  # "k_frame ...", "- ...": the label alone
        if m:
            out.append(m.group(1))
            continue
        out.append(l)
    return '\n'.join(out) + '\n'


def assemble(src, defines, tmp):
    path = os.path.join(tmp, 'snip.s')
    open(path, 'w').write(src)
    args = [
        '64tass',
        '-q',
        '-Wno-portable',
        '-b',
        '-I',
        INC,
        '-I',
        os.path.join(ROOT, 'src', 'drive'),
        '-o',
        os.path.join(tmp, 'snip.bin'),
    ]
    for k, v in defines.items():
        args += ['-D', f'{k}={v}']
    r = subprocess.run(args + [path], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def check(src, kernel_type, tmp):
    """assemble the snippet, defining what it leaves to the reader; returns '' or the error"""
    body = clean(src)
    standalone = 'wfkernel.inc' in body
    kernel = (
        standalone
        or re.search(r'\bwf[nk]_|\bWFK_|#wfk_|xchg81|idle[48]1\.inc|\bk_init\b|\bWF_TYPE\b', body)
        is not None
    )
    c64 = re.search(r'\bjsr wf_|\bwf_[a-z]', body) is not None
    files = {}  # .binary NAME: a string naming a file
    for n in re.findall(r'\.binary\s+([A-Za-z_]\w*)', body):
        files[n] = f'"{n.lower()}.bin"'
    for n in re.findall(r'\.binary\s+"([^"]+)"', body):
        open(os.path.join(tmp, n), 'wb').write(bytes(64)) if '/' not in n else None
    for n in files:
        open(os.path.join(tmp, n.lower() + '.bin'), 'wb').write(bytes(64))
    extra = []
    for _ in range(60):
        head = []
        if not standalone:
            if kernel and not c64:
                head += [f'WF_TYPE = {kernel_type}', '        .include "wfkernel.inc"']
            else:
                if not re.search(r'^WF_RESIDENT\s*=', body, re.M):
                    head += ['WF_RESIDENT = $8000', 'WF_SETUP = $6000']
                if 'wulf64.inc' not in body:
                    head += ['        .include "wulf64.inc"']
        elif not re.search(r'^WF_TYPE\s*=', body, re.M):
            head += [f'WF_TYPE = {kernel_type}']
        head += [f'{n} = {v}' for n, v in files.items()]
        tail = ''.join(f'{n}\n        .byte 0\n' for n in extra)
        org = '' if standalone or re.search(r'^\s*\*\s*=', body, re.M) else '        * = $3000\n'
        rc, out = assemble('\n'.join(head) + '\n' + org + body + tail, {}, tmp)
        if rc == 0:
            return ''
        missing = [n for n in re.findall(r"not defined symbol '(\w+)'", out) if n not in extra]
        framework = [n for n in missing if re.match(FRAMEWORK, n)]
        if framework:  # never a dummy for the framework's own names: a typo
            return f'unknown framework name: {", ".join(framework)}'
        if not missing:
            errs = [l for l in out.splitlines() if 'error' in l]
            return (errs or out.strip().splitlines() or ['error'])[0]
        extra += list(dict.fromkeys(missing))
    return 'too many missing symbols'


def main():
    bad = check_links()
    n = 0
    with tempfile.TemporaryDirectory() as tmp:
        for f, line, src in snippets():
            types = (
                ('WF_1541', 'WF_1581')
                if 'wfkernel.inc' in src or 'WF_TYPE' in src
                else ('WF_1581',)
            )
            if 'idle41.inc' in src:  # the 1541 family's library
                types = ('WF_1541',)
            for t in types:
                n += 1
                err = check(src, t, tmp)
                if err:
                    bad.append(f'{f}:{line}: snippet does not assemble ({t}): {err}')
                elif VERBOSE:
                    print(f'ok {f}:{line} ({t})')
    for b in bad:
        print(b)
    print(f'{n} snippet builds, links checked: {"FAIL" if bad else "PASS"}')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
