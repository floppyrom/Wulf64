// rotozoom.asm - a floppy disk, turning and zooming over the whole screen, for KickAssembler, with
// the ready-made drive program rotozoom (docs/ready-made.md): no code for the drives in here. A key
// ends it.
//
//      java -jar KickAss.jar rotozoom.asm -libdir ../../include/kickass -libdir ../../prebuilt

#define WULF_READY
.const wulf_ready = "rotozoom"
#import "wfeasy.asm"
#import "wfready.asm"

.disk [filename="rotozoom.d64", name="WULF64 ROTOZOOM", id="64"] {
        [name="ROTOZOOM", type="prg", segments="Default"]
}

.const CHARSET = $2000
.const SCREENS = $3000                  // two of them, $3000 and $3400: one is shown, one drawn
.const GETIN = $ffe4                    // KERNAL: a key (0: none)

        BasicUpstart2(start)
start:  jsr screen_on
        wulf_start()                    // find the drives, start them, send the drive program
        rotozoom_texture(disk)          // the texture: 16 x 16 points
        rotozoom(SCREENS)               // a frame: a screen of characters
loop:   wulf_frame()
        wulf_wait()
shown:  lda wulf_number                 // show it, and draw into the other one next
        and #1
        bne odd
        lda #$c8                        // the screen at $3000, the characters at $2000
        sta $d018
        wulf_dest(SCREENS + $400)
        jmp turn
odd:    lda #$d8
        sta $d018
        wulf_dest(SCREENS)
turn:   lda rotozoom_angle
        clc
        adc #3
        sta rotozoom_angle
        inc rotozoom_x
        lda wulf_number                 // in and out
        and #63
        tax
        lda zooms,x
        sta rotozoom_zoom
        jsr GETIN
        beq loop
        wulf_stop()
        jmp $ff81

screen_on:
        rotozoom_characters(CHARSET)
        ldx #0
!:      lda #0
        sta SCREENS,x
        sta SCREENS + $100,x
        sta SCREENS + $200,x
        sta SCREENS + $300,x
        lda #8                          // multicolour, %11 black
        sta $d800,x
        sta $d900,x
        sta $da00,x
        sta $dae8,x
        inx
        bne !-
        lda #6                          // %00 blue, the ground
        sta $d020
        sta $d021
        lda #14                         // %01 light blue, the disk
        sta $d022
        lda #1                          // %10 white, its label
        sta $d023
        lda #$18                        // multicolour characters
        sta $d016
        lda #$c8
        sta $d018
        rts

zooms:  .fill 64, 70 - 50 * cos(toRadians(i * 360 / 64))

.const colour = Hashtable().put(".", 0, "o", 1, ":", 2, "#", 3)
.const picture = List().add(
        "................",
        ".oooooooooooooo.",
        ".o##ooooooo##oo.",
        ".o##ooo##oo##oo.",
        ".o##ooo##oo##oo.",
        ".o##ooo##oo##oo.",
        ".o##ooooooo##oo.",
        ".oooooooooooooo.",
        ".oooooooooooooo.",
        ".oo::::::::::oo.",
        ".oo:########:oo.",
        ".oo::::::::::oo.",
        ".oo:######:::oo.",
        ".oo::::::::::oo.",
        ".oo::::::::::oo.",
        "................")
disk:   .for (var y = 0; y < 16; y++) {
        .fill 16, $55 * colour.get(picture.get(y).charAt(i))
}

#import "wfend.asm"
