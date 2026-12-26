#!/bin/sh
# Fetch and build the toolchain for this repository into ./.tools (not committed).
#
#   sh tools/setup.sh                # from the repository root
#   sh tools/setup.sh --vice-only    # just VICE's x64sc, then . .tools/vice-env.sh
#   . .tools/env.sh                  # sets CC1541, KRILL_LOADER, TSCRUNCH, X64SC, VICE_ROMS
#
# Also needed from the system: python3 with py65, gcc, g++, make, flex, bison, 64tass, ca65/ld65
# (cc65), dos2unix, makeinfo, go, unzip, git, curl. On Debian/Ubuntu:
#   apt-get install 64tass cc65 build-essential flex bison xa65 pkg-config \
#       zlib1g-dev dos2unix texinfo unzip git curl golang python3-pip && pip install py65
#
# Sources (checked by SHA-256):
#   Krill's Loader r194, CSDb release 226124: https://csdb.dk/release/download.php?id=278246
#     cc1541 is built from it; the loader binaries we use are committed in
#     third_party/krill_loader with the exact build recipe (BUILD.md there).
#   TSCrunch by Antonio Savona, from Krill's Loader's tools/tscrunch: the in-place packer whose
#     files the framework's loader unpacks (src/c64/ldr.s, ld_unpack). Built with Go and with
#     tools/dijkstra.go, so that it packs a file the same way every time.
#   VICE 3.11, the release as it is: https://vice-emu.sourceforge.io
#     x64sc headless, its C64 and drive ROMs. Older releases run the drives one after the other, not
#     in step: drive to drive transfers fail there. VICE_TAR=/path/to/vice-3.11.tar.gz uses a copy
#     you have instead of the download.
set -eu
case "$*" in
    ""|--vice-only) ;;
    *) echo "usage: sh tools/setup.sh [--vice-only]" >&2; exit 2 ;;
esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T="$ROOT/.tools"
mkdir -p "$T"
cd "$T"

fetch() { # url file sha256
    for try in 1 2 3 4 5; do
        [ -s "$2" ] || curl -fsSL -o "$2" "$1" || true
        case $(head -c 2 "$2" | od -An -c | tr -d ' ') in
            PK|037213) break ;;                       # zip, gzip
        esac
        rm -f "$2"; sleep 6
    done
    [ -s "$2" ] || { echo "download failed: $1" >&2; exit 1; }
    echo "$3  $2" | sha256sum -c - >/dev/null || { echo "checksum mismatch: $2" >&2; exit 1; }
}

if [ "$#" -eq 0 ]; then
    echo "Krill's Loader r194"
    fetch 'https://csdb.dk/release/download.php?id=278246' loader194.zip \
          c273980bb81eb5b16e6163869cec147fc76e27bdba6d03e8a3438b8251aa00f1
    [ -d krill/loader ] || { mkdir -p krill && unzip -oq loader194.zip -d krill; }
    KRILL_LOADER=$(dirname "$(find "$T/krill" -name install.s -path '*src*' | head -1)")/..
    KRILL_LOADER=$(cd "$KRILL_LOADER" && pwd)
    make -s -C "$KRILL_LOADER/tools/cc1541" cc1541
    CC1541="$KRILL_LOADER/tools/cc1541/cc1541"

    echo "TSCrunch"
    rm -rf tscrunch && mkdir -p tscrunch/dijkstra
    sed 's|"dijkstra" //go get github.com/RyanCarrier/dijkstra|"tscrunch/dijkstra"|' \
        "$KRILL_LOADER/tools/tscrunch/tscrunch.go" > tscrunch/tscrunch.go
    cp "$ROOT/tools/dijkstra.go" tscrunch/dijkstra/
    (cd tscrunch && go mod init tscrunch >/dev/null 2>&1 && go build -o tscrunch .)
    TSCRUNCH="$T/tscrunch/tscrunch"
fi

VICE=3.11
echo "VICE $VICE (x64sc, headless)"
V="$T/vice-$VICE"
if [ ! -x "$V/bin/x64sc" ]; then
    [ -z "${VICE_TAR:-}" ] || cp "$VICE_TAR" "vice-$VICE.tar.gz"
    fetch "https://sourceforge.net/projects/vice-emu/files/releases/vice-$VICE.tar.gz/download" \
          "vice-$VICE.tar.gz" e1a01e74b277e651b18a15a51d9a9c635bc976ce76ce678ca0009a1739250c96
    rm -rf vice-src && mkdir vice-src
    tar -xzf "vice-$VICE.tar.gz" -C vice-src --strip-components=1
    (cd vice-src &&
     ./configure -q --enable-headlessui --disable-html-docs --disable-pdf-docs \
                 --without-pulse --without-alsa --without-png --without-libcurl \
                 --disable-realdevice --disable-hardsid >/dev/null &&
     make -s -j"$(nproc)" -C src/lib >/dev/null &&
     make -s -j"$(nproc)" -C src x64sc >/dev/null)
    mkdir -p "$V/bin" "$V/share/vice"
    cp vice-src/src/x64sc "$V/bin/"
    cp -a vice-src/data/C64 vice-src/data/DRIVES "$V/share/vice/"
    rm -rf vice-src
fi
"$V/bin/x64sc" --version 2>/dev/null | grep -q "VICE $VICE" ||
    { echo "not VICE $VICE: $V/bin/x64sc" >&2; exit 1; }
mkdir -p "$HOME/.local/state/vice"  # x64sc's log file goes there

cat > vice-env.sh <<ENV
export X64SC="$V/bin/x64sc"
export VICE_ROMS="$V/share/vice"
ENV
if [ "$#" -eq 0 ]; then
    cat > env.sh <<ENV
export CC1541="$CC1541"
export KRILL_LOADER="$KRILL_LOADER"
export TSCRUNCH="$TSCRUNCH"
ENV
    cat vice-env.sh >> env.sh
    echo "done: . .tools/env.sh"
else
    echo "done: . .tools/vice-env.sh"
fi
