# TSCrunch's decruncher

TSCrunch is by Antonio Savona (Copyright Antonio Savona 2022), under the Apache License 2.0
(`LICENSE` in this folder). Wulf64 takes the packer from Krill's Loader's `tools/tscrunch`
(`tools/setup.sh` builds it into `.tools/`) and does not include it here.

`src/c64/ldr.s` (`ld_unpack`) contains a port of its in-place decruncher (`decrunch.asm`, version
1.3): changed from KickAssembler to 64tass, with its zero page moved to the loader's
(`LDR_ZP + 3` on).
