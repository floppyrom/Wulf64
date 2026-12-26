"""The planner (wf_budget, wf_plan) in x64sc: a part with two placements (tests/plan/host.s), reduce
on the C64 or on a coordinator node. For each music load (silent, then a raster IRQ chain that
takes about half of every frame) it runs both placements forced and timed, then lets wf_plan
choose: the choice must be the faster measured placement, and (unless --no-flip) it must change
with the load.

    . .tools/env.sh && python3 tests/plan/run.py [--types 1581] [--nodes 4] [--frames 4]
"""

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, tass
from harness import cluster, elapsed, finished, pcs, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'plan'
RESIDENT, SETUP = 0x8000, 0x6000
CHOOSE = 0xFF  # FORCE: wf_plan picks the placement itself


def run(defines, drives, load, force, frames):
    """one run of host.s; a dict of what it reports"""
    name = f'host{load}{force}.prg'
    settings = {**defines, 'FRAMES': frames, 'LOAD': load, 'FORCE': force}
    prg = tass(HERE / 'host.s', OUT / name, settings.items(), prg=True)
    m = Mon(drives=drives, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(0xC000, 40, finished)
        if res[0] != 0xAA:
            print(
                f'STOPPED: phase {res[7]}, error {res[9]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}'
            )
            sys.exit(1)
        return dict(
            placement=res[10],
            budget=word(res, 11),
            estimates=[word(res, at) * 256 for at in (13, 15)],
            roles=list(res[21 : 21 + len(drives)]),
            units=list(res[25 : 25 + len(drives)]),
            cycles=elapsed(res, 29) // frames,
            bad=res[33],
        )
    finally:
        m.close()


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument(
        '--types', default='1581', help='drive types for devices 8 on: one, or a comma list'
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument('--frames', type=int, default=4)
    ap.add_argument(
        '--flip',
        action=argparse.BooleanOptionalAction,
        default=True,
        help='require the choice to change with the load (true for the default four 1581s; on '
        'clusters where one placement wins under both loads, --no-flip)',
    )
    a = ap.parse_args()
    drives = cluster(a.types, a.nodes)
    OUT.mkdir(parents=True, exist_ok=True)
    defines = placed(build(OUT, RESIDENT, SETUP, features=('plan',)), RESIDENT, SETUP)
    for role, letter in enumerate('RC'):  # renderer, coordinator
        for family, wf_type in (('41', 1), ('81', 4)):
            options = [('WF_TYPE', wf_type), ('ROLE', role)]
            kernel = tass(HERE / 'pk.s', OUT / f'pk{wf_type}r{role}.bin', options)
            defines[f'{letter}{family}BIN'] = f'"{kernel}"'
    ok, picks = True, []
    for load, what in enumerate(('silent', '8x-like load')):
        forced = [run(defines, drives, load, force, a.frames) for force in (0, 1)]
        for force, r in enumerate(forced):
            print(
                f'{what}, placement {force} forced: {r["cycles"]} C64 cycles per picture '
                f'(estimate {r["estimates"][force]}), budget {r["budget"]}, roles {r["roles"]}, '
                f'units {r["units"]}, wrong bytes {r["bad"]}'
            )
            ok &= r['bad'] == 0 and r['placement'] == force
        r = run(defines, drives, load, CHOOSE, a.frames)
        faster = int(forced[0]['cycles'] > forced[1]['cycles'])
        print(
            f'{what}, wf_plan: placement {r["placement"]} (estimates {r["estimates"]}), '
            f'{r["cycles"]} cycles per picture; measured faster: {faster}; wrong bytes {r["bad"]}'
        )
        ok &= r['bad'] == 0 and r['placement'] == faster
        picks.append(r['placement'])
    follows = picks[0] != picks[1]
    print(
        'the choice follows the load'
        if follows
        else 'the same placement is faster under both loads'
    )
    verdict(ok and (follows or not a.flip))


if __name__ == '__main__':
    main()
