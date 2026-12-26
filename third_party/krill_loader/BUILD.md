# Krill's Loader, repository version 194

Source: CSDb release 226124 ("Krill's Loader, Repository Version 194").
Credit: Loader by Krill (Gunnar Ruthenberg). License text in LICENSE.txt.

Built from the unmodified r194 source with `loaderconfig.inc` (this folder):

    DECOMPRESSOR             = NONE
    LOAD_COMPD_API           = 0
    UNINSTALL_API            = 0
    ONLY_1541_AND_COMPATIBLE = 1

twice, with `NTSC_COMPATIBILITY` 0 (PAL) and 1:

    sh tools/setup.sh && sh tools/build_krill.sh

| File | Load | What |
| --- | --- | --- |
| install-c64.prg | $1000-$1C97 | one-shot install (KERNAL on), for PAL and NTSC |
| loader-c64.prg | $CA00-$CADF | resident `loadraw` for PAL |
| loader-ntsc-c64.prg | $CA00-$CAE0 | resident `loadraw` for NTSC: later reads (it runs on PAL too, a little slower) |
| customdrivecode-c64.prg | $C400-$C646 | custom drive code API, for PAL and NTSC: `swapdrvcod` $C400, `restoreldr` $C487, `sendbyte` $C4A9, `receivbyte` $C4C6 |

`src/c64/krill.inc` puts the right resident part in place. The installer and the API come from the
NTSC build: they differ from PAL's by one `nop` in the byte sender, and refer to the same addresses
in the resident part.

Zeropage $E0-$EE (loader $E0-$E4, plugin up to $EE).

Ubuntu's cc65 package (2.19-1, ca65 V2.18) reproduces the files byte for byte. Run `tests/krill` and
`tests/coexist`, also with `MON_MODEL=ntsc`, before replacing them.
