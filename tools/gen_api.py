"""Generate docs/api.json, the machine-readable Wulf64 API, from the include files the programs use:
include/wulf64.inc (the C64 calls and variables: their offsets from WF_RESIDENT or WF_SETUP),
include/wfdefs.inc (the constants) and include/wfkernel.inc (the kernel ABI per drive type).

    python3 tools/gen_api.py            # write docs/api.json and the other assemblers' includes
    python3 tools/gen_api.py --check    # exit 1 if any of them is not what the includes give

It also writes the same names and values for KickAssembler (include/kickass/wulf64.asm,
wfkernel41.asm, wfkernel81.asm) and ca65 (include/ca65/*.inc); tests/tools/test_includes.py
assembles them.

Every name's comment from its line (and the comment lines that continue it) comes along, so a tool
or a coding assistant can read the whole interface in one file. The prose is in docs/.
"""

import json
import os
import re
import sys
import textwrap
from pathlib import Path

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
INC = os.path.join(ROOT, 'include')
OUT = os.path.join(ROOT, 'docs', 'api.json')

# calls of the jump tables (the rest of wulf64.inc's entries are variables)
CALLS = {
    'wf_wake', 'wf_park', 'wf_join8', 'wf_leave8', 'wf_kernel', 'wf_job', 'wf_frame', 'wf_service',
    'wf_wait', 'wf_wait_for', 'wf_store_init', 'wf_store_get', 'wf_stats', 'wf_uninstall',
    'wf_peer', 'wf_peer_wait', 'wf_bcast', 'wf_state', 'wf_data', 'wf_slot', 'wf_budget', 'wf_plan',
    'wf_dest', 'wf_job2', 'wf_dest2', 'wf_poll', 'wf_stream_next', 'wf_gwait', 'wf_bgcall',
    'wf_detect', 'wf_reu', 'wf_install', 'wf_calibrate',
}  # fmt: skip
RESERVED = {'wf_join8', 'wf_leave8', 'wf_store_init', 'wf_store_get', 'wf_reu', 'wf_calibrate'}
FEATURE = {
    'wf_wait_for': 'timeout', 'wf_stats': 'stats', 'wf_budget': 'plan', 'wf_plan': 'plan',
    'wf_job2': 'free', 'wf_dest2': 'free', 'wf_stream_next': 'stream', 'wf_park': 'park',
    'wf_bghook': 'hook', 'wf_bgcall': 'hook',
}  # fmt: skip
DOCS = {
    'wf_wait_for': 'docs/c64-api.md#wf_wait_for',
    'wf_stats': 'docs/c64-api.md#wf_stats',
    'wf_job': 'docs/jobs.md',
    'wf_job2': 'docs/free-mode.md',
    'wf_stream_next': 'docs/streaming.md',
    'wf_peer': 'docs/drive-to-drive.md',
    'wf_peer_wait': 'docs/drive-to-drive.md',
    'wf_state': 'docs/planning.md',
    'wf_data': 'docs/planning.md',
    'wf_slot': 'docs/planning.md',
    'wf_budget': 'docs/planning.md',
    'wf_plan': 'docs/planning.md',
    'wf_park': 'docs/loader.md',
    'wf_poll': 'docs/c64-api.md#wf_poll',
    'wf_gwait': 'docs/gather.md#gates',
    'wf_gate': 'docs/gather.md#gates',
    'wf_xloop': 'docs/gather.md',
    'wf_bkey': 'docs/gather.md#the-bus-key',
    'wf_mtimer': 'docs/background.md#the-marker',
}


def comments(lines, i):
    """the comment on line i and on the comment-only lines right after it"""
    out = []
    m = re.search(r';\s?(.*)$', lines[i])
    if m and m.group(1).strip():
        out.append(m.group(1).strip())
    j = i + 1
    while j < len(lines) and re.match(r'^\s+;', lines[j]):
        out.append(lines[j].split(';', 1)[1].strip())
        j += 1
    return ' '.join(out)


def num(v):
    v = v.strip()
    if v.startswith('$'):
        return int(v[1:], 16)
    if v.startswith('%'):
        return int(v[1:], 2)
    return int(v)


def c64():
    lines = open(os.path.join(INC, 'wulf64.inc')).read().splitlines()
    entries = []
    for i, l in enumerate(lines):
        m = re.match(r'^(wf_\w+)\s*=\s*(WF_RESIDENT|WF_SETUP)\s*\+\s*(\d+)', l)
        if not m:
            continue
        name, base, off = m.group(1), m.group(2), int(m.group(3))
        e = {
            'name': name,
            'part': 'resident' if base == 'WF_RESIDENT' else 'setup',
            'offset': off,
            'kind': 'call' if name in CALLS else 'variable',
            'comment': comments(lines, i),
        }
        if name in RESERVED:
            e['reserved'] = True
        if name in FEATURE:
            e['feature'] = FEATURE[name]
        if name in DOCS:
            e['docs'] = DOCS[name]
        entries.append(e)
    entries.sort(key=lambda e: (e['part'], e['offset']))
    return entries


def constants():
    lines = open(os.path.join(INC, 'wfdefs.inc')).read().splitlines()
    out = []
    group = ''
    for i, l in enumerate(lines):
        g = re.match(r'^;\s*(.+)$', l)
        if g and not re.match(r'^;\s', lines[i - 1] if i else ''):
            group = g.group(1).strip(' -')
        m = re.match(r'^(WFP?_\w+)\s*=\s*([$%]?[0-9A-Fa-f]+)\b', l)
        # an earlier name + n
        e = re.match(r'^(WFP?_\w+)\s*=\s*(WFP?_\w+)\s*\+\s*([$%]?[0-9A-Fa-f]+)\b', l)
        if m or e:
            if m:
                value = num(m.group(2))
            else:
                value = next(c['value'] for c in out if c['name'] == e.group(2)) + num(e.group(3))
            name = (m or e).group(1)
            out.append(
                {
                    'name': name,
                    'value': value,
                    'group': group,
                    'internal': name.startswith('WFP_'),
                    'comment': comments(lines, i),
                }
            )
    lines = open(os.path.join(INC, 'wulf64.inc')).read().splitlines()
    for i, l in enumerate(lines):
        m = re.match(r'^(WF_PARK\w*)\s*=\s*([$%]?[0-9A-Fa-f]+)\b', l)
        if m:
            out.append(
                {
                    'name': m.group(1),
                    'value': num(m.group(2)),
                    'group': 'parking (wulf64.inc)',
                    'internal': False,
                    'comment': comments(lines, i),
                }
            )
    return out


def kernel_abi():
    """per drive family: the names wfkernel.inc defines with a value, and their comments"""
    lines = Path(INC, 'wfkernel.inc').read_text().splitlines()
    fam, out = None, {}
    for i, l in enumerate(lines):
        if re.match(r'^\s*\.if WF_TYPE == WF_1541', l):
            fam = '1541 family'
        elif re.match(r'^\s*\.elsif WF_TYPE == WF_1581', l):
            fam = '1581'
        elif re.match(r'^\s*\.else\b', l) and fam == '1581':
            fam = None
        if not fam:
            continue
        m = re.match(r'^(WFK_\w+|wfn_\w+)\s*=\s*([$%]?[0-9A-Fa-f]+|WFP_\w+)\b', l)
        if m:
            v = m.group(2)
            out.setdefault(fam, []).append(
                {
                    'name': m.group(1),
                    'value': v if v.startswith('WFP_') else num(v),
                    'comment': comments(lines, i),
                }
            )
    return out


def api():
    return {
        'name': 'Wulf64',
        'about': 'Generated by tools/gen_api.py from include/wulf64.inc, wfdefs.inc and wfkernel.inc. '
        'Calls: jsr to WF_RESIDENT + offset (resident part) or WF_SETUP + offset (setup part); '
        'pointers in X (low) and Y (high); C = 1 on return means an error code in A. '
        'Prose: docs/c64-api.md, docs/jobs.md, docs/kernels.md.',
        'c64': c64(),
        'constants': constants(),
        'kernel_abi': kernel_abi(),
        'kernel_header': [
            'k_init (WFK_START + 0)',
            'k_frame (WFK_START + 3)',
            'k_begin (WFK_START + 6)',
            'k_wait (WFK_START + 9, background work only: jmp idle_wait)',
        ],
        'job_descriptor': [
            {'offset': 0, 'size': 1, 'field': 'units per frame (1-255)'},
            {'offset': 1, 'size': 1, 'field': 'bytes per unit (1-255; at most 64 with WF_COLUMNS)'},
            {'offset': 2, 'size': 1, 'field': 'parameter bytes per frame (0-16)'},
            {'offset': 3, 'size': 1, 'field': 'transfer mode: WF_LOCKSTEP, WF_FREE, WF_STREAM'},
            {
                'offset': 4,
                'size': 1,
                'field': 'layout: WF_LINEAR, WF_COLUMNS, WF_TABLE, WF_CHARCOL, WF_RUNS',
            },
            {
                'offset': 5,
                'size': 2,
                'field': 'destination (WF_TABLE: the table of unit addresses)',
            },
            {'offset': 7, 'size': 1, 'field': 'stride (WF_COLUMNS)'},
            {'offset': 8, 'size': 1, 'field': 'reserved: 0'},
            {
                'offset': 9,
                'size': 1,
                'field': 'assignment: WF_RANGES, WF_INTERLEAVED (free mode: ignored)',
            },
            {'offset': 10, 'size': 1, 'field': 'chunk (interleaved), smallest run (free mode)'},
            {'offset': 11, 'size': 1, 'field': 'flags: WF_JF_*'},
            {'offset': 12, 'size': 1, 'field': 'role mask (WF_JF_ROLES)'},
            {
                'offset': 13,
                'size': 2,
                'field': 'package: wffree.bin (WF_FREE), wfstream.bin (WF_STREAM), else 0',
            },
            {'offset': 15, 'size': 2, 'field': 'fill codes (WF_CHARCOL)'},
        ],
        'frame_block': "frame number (word), then the job's parameter bytes",
    }


# ---- the same interface for KickAssembler and ca65 (cc65), from the data above
FAMILY = {'41': '1541 family', '81': '1581'}
SYNTAX = {
    'kickass': dict(
        ext='asm',
        note='//',
        const='.const {n} = {v}',
        addr='.label {n} = {b} + {o}',
        use='Define .const WF_RESIDENT and WF_SETUP (the addresses the two parts were built '
        'at, tools/build.py), then #import "wulf64.asm".',
        kuse='#import it in a kernel built for that family (its image from *= WFK_START).',
    ),
    'ca65': dict(
        ext='inc',
        note=';',
        const='{n} = {v}',
        addr='{n} = {b} + {o}',
        use='Define WF_RESIDENT and WF_SETUP (the addresses the two parts were built at, '
        'tools/build.py), then .include "wulf64.inc".',
        kuse='.include it in a kernel built for that family (its image at WFK_START).',
    ),
}


def hexv(v):
    return f'${v:04x}' if v > 255 else f'${v:02x}' if v > 9 else str(v)


def note(mark, text):
    """a comment of its own lines"""
    return textwrap.wrap(text, 100, initial_indent=mark + ' ', subsequent_indent=mark + ' ')


def definition(s, form, name, comment, **values):
    """name = value with its comment beside it, in as many lines as that needs"""
    code = s[form].format(n=name, **values)
    if not comment:
        return [code]
    first, rest = f'{code:<36} {s["note"]} ', ' ' * 37 + s['note'] + ' '
    return textwrap.wrap(comment, 100, initial_indent=first, subsequent_indent=rest)


def c64_include(asm, a):
    """the calls, the variables and the constants for a C64 program"""
    s = SYNTAX[asm]
    c = s['note']
    lines = note(
        c,
        f'Wulf64 for {asm}: generated by tools/gen_api.py from include/*.inc (64tass), do not edit. '
        'The same names and values as the 64tass files; their comments abridged. Calls and '
        'conventions: docs/c64-api.md. The 64tass macros (wfxloop.inc, wfkernel.inc) have no '
        'counterpart here.',
    )
    lines += note(c, s['use'])
    group = None
    for k in a['constants']:
        if k['group'] != group:
            group = k['group']
            lines += ['', f'{c} ---- {group}' + (' (internal)' if k['internal'] else '')]
        lines += definition(s, 'const', k['name'], k['comment'], v=hexv(k['value']))
    for part, base in (('resident', 'WF_RESIDENT'), ('setup', 'WF_SETUP')):
        lines += ['', f'{c} ---- the {part} part: calls (jsr) and variables']
        for e in a['c64']:
            if e['part'] == part:
                feature = f'(feature {e["feature"]}) ' if e.get('feature') else ''
                comment = feature + e['comment']
                lines += definition(s, 'addr', e['name'], comment, b=base, o=e['offset'])
    return lines


def kernel_include(asm, family, a):
    """the kernel ABI of a drive family"""
    s, abi = SYNTAX[asm], a['kernel_abi'][FAMILY[family]]
    types = '1581' if family == '81' else '1541, 1570 or 1571'
    *jumps, more = a['kernel_header'][:4]
    lines = note(
        s['note'],
        f'Wulf64 kernel ABI, {FAMILY[family]} (WF_TYPE {types}) for {asm}: generated by '
        'tools/gen_api.py from include/wfkernel.inc, do not edit. Kernels: docs/kernels.md. '
        f'{s["kuse"]} The kernel starts with three jmps: {", ".join(jumps)}; then {more}.',
    )
    lines.append('')
    # first the protocol constants that values of the ABI are named after
    named = {e['value'] for e in abi if isinstance(e['value'], str)}
    for k in a['constants']:
        if k['name'] in named:
            lines += definition(s, 'const', k['name'], k['comment'], v=hexv(k['value']))
    for e in abi:
        value = e['value'] if isinstance(e['value'], str) else hexv(e['value'])
        lines += definition(s, 'const', e['name'], e['comment'], v=value)
    return lines


def includes(a=None):
    """{path relative to ROOT: text}: wulf64 and the two kernel ABIs for each assembler in SYNTAX"""
    a = a or api()
    out = {}
    for asm, s in SYNTAX.items():
        files = {'wulf64': c64_include(asm, a)}
        files.update({f'wfkernel{family}': kernel_include(asm, family, a) for family in FAMILY})
        for name, lines in files.items():
            out[f'include/{asm}/{name}.{s["ext"]}'] = '\n'.join(lines) + '\n'
    return out


def main():
    a = api()
    files = {os.path.relpath(OUT, ROOT): json.dumps(a, indent=1) + '\n', **includes(a)}
    if '--check' in sys.argv:
        stale = [
            p
            for p, text in files.items()
            if not os.path.exists(os.path.join(ROOT, p)) or Path(ROOT, p).read_text() != text
        ]
        if stale:
            sys.exit(f'out of date: {", ".join(stale)}: run python3 tools/gen_api.py')
        print('docs/api.json and the KickAssembler and ca65 includes are up to date')
        return
    for p, text in files.items():
        Path(ROOT, p).parent.mkdir(parents=True, exist_ok=True)
        Path(ROOT, p).write_text(text)
        print(f'{p}: {len(text)} bytes')


if __name__ == '__main__':
    main()
