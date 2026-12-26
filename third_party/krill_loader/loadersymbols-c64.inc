; repository version 194 for project "wulf64" using
; make PLATFORM=c64 customdrivecode INSTALL=1000 RESIDENT=ca00 TRANSIENT=c400 ZP=e0 PROJECT=wulf64

; configuration
config_ALLOW_2_MHZ_ON_C128      = 0
config_DECOMPRESSOR             = 0; NONE
config_DIRTRACK                 = 18
config_DIRTRACK81               = 40
config_END_ADDRESS_API          = 0
config_FILENAME_MAXLENGTH       = 16
config_FILE_EXISTS_API          = 0
config_INTERNAL                 = 0
config_LOAD_COMPD_API           = 0
config_LOAD_RAW_API             = 1
config_LOAD_TO_API              = 0
config_LOAD_UNDER_D000_DFFF     = 0
config_LOAD_VIA_KERNAL_FALLBACK = 0
config_MEM_DECOMP_API           = 0
config_MEM_DECOMP_TO_API        = 0
config_NTSC_COMPATIBILITY       = 1
config_ONLY_1541_AND_COMPATIBLE = 1
config_PREFER_SPEED_OVER_SIZE   = 0
config_UNINSTALL_API            = 0

; status codes
status_OK                       = $00
status_DEVICE_INCOMPATIBLE      = $fb
status_TOO_MANY_DEVICES         = $fc
status_GENERIC_KERNAL_ERROR     = $fd
status_DEVICE_NOT_PRESENT       = $fe
status_FILE_NOT_FOUND           = $ff

; zeropage $e0-$ef
loader_zp_first                 = $e0
loadaddrlo                      = $e0
loadaddrhi                      = $e1
loader_zp_last                  = $e4
plugin_zp_last                  = $ee

; install $1000-$1c98
install                         = $1000

; resident $ca00-$cae1
loadraw                         = $ca00

; transient $c400-$c647
swapdrvcod                      = $c400
restoreldr                      = $c487
sendbyte                        = $c4a9
receivbyte                      = $c4c6

; drive
V1B41                           = $07
V2B41                           = $0f
SECTORLINKTABLE41               = $3e
ID041                           = $59
FILESECTOR41                    = $76
NUMFILES41                      = $78
CURRTRACK41                     = $7a
LINKSECTOR41                    = $7f
LINKTRACK41                     = $b8
LEDSTATE41                      = $ed
REQUESTEDSECTOR41               = $ee
FILENAME41                      = $ef
BLOCKBUFFER41                   = $0100
topofstack41                    = $0106
sertoraw41                      = $0216
trkseek41                       = $022c
initlink41                      = $027b
setbv2b41                       = $02ad
getblock41                      = $0381
idxloop41                       = $0424
wdogentr41                      = $04c4
idleloop41                      = $04e3
getbytewdog41                   = $04f4
getbyte41                       = $04fd
getbytecmp41                    = $050a
getbyterts41                    = $050f
findfile41                      = $0523
loadfile41                      = $05ba


