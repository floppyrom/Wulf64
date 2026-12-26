#!/bin/sh
# Rebuild Krill's Loader r194 into third_party/krill_loader with this repo's loaderconfig.inc: once for
# PAL and once with NTSC_COMPATIBILITY = 1. The result is byte for byte what is committed there.
#   sh tools/build_krill.sh     (after sh tools/setup.sh)
# Layout: install $1000, resident loadraw $CA00, custom drive code plugin $C400, zeropage $E0-$EE.
#   install-c64.prg, customdrivecode-c64.prg    from the NTSC build: they fit both machines
#   loader-c64.prg                              the resident part for PAL
#   loader-ntsc-c64.prg                         the resident part for NTSC (src/c64/krill.inc picks)
# KRILL_RESIDENT, KRILL_ZP and KRILL_OUT (hex addresses without $, an output directory) override
# the resident's address, the zero page and where the binaries go. KRILL_ALL=1: with the native drive
# code for the 1571 and 1581 too (a larger installer); tests/krill --type 1581 needs it with KRILL_OUT=.tools/krill_all.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/.tools/env.sh"
OUT="${KRILL_OUT:-$ROOT/third_party/krill_loader}"
RES="${KRILL_RESIDENT:-ca00}"
KZP="${KRILL_ZP:-e0}"
ONLY41=1; [ "${KRILL_ALL:-0}" = 0 ] || ONLY41=0
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
for NTSC in 0 1; do
    W="$ROOT/.tools/krill_build_$NTSC"
    rm -rf "$W"; mkdir -p "$W/cfg"
    cp -r "$KRILL_LOADER" "$W/loader"
    cp -r "$KRILL_LOADER/../shared" "$W/shared"
    rm -rf "$W/loader/build"
    sed -e "s/^\(\.define NTSC_COMPATIBILITY  *\)[01]/\1$NTSC/" \
        -e "s/^\(\.define ONLY_1541_AND_COMPATIBLE  *\)[01]/\1$ONLY41/" \
        "$ROOT/third_party/krill_loader/loaderconfig.inc" > "$W/cfg/loaderconfig.inc"
    make -s -C "$W/loader/src" prg customdrivecode PLATFORM=c64 INSTALL=1000 RESIDENT=$RES TRANSIENT=c400 ZP=$KZP \
         EXTCONFIGPATH=../../cfg PROJECT=wulf64 >/dev/null
done
B="$ROOT/.tools/krill_build_"
cp "${B}0/loader/build/loader-c64.prg" "$OUT/loader-c64.prg"
cp "${B}1/loader/build/loader-c64.prg" "$OUT/loader-ntsc-c64.prg"
for f in install-c64.prg customdrivecode-c64.prg; do
    cp "${B}1/loader/build/$f" "$OUT/$f"
done
sed 's/, built on .* for project/ for project/' "${B}1/loader/build/loadersymbols-c64.inc" > "$OUT/loadersymbols-c64.inc"
echo "built into $OUT"
