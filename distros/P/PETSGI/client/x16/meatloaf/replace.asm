; SPDX-License-Identifier: MIT
; R49 BASIC only. $0400-$07ff is user RAM. The BASIC transport checks
; length, load address, line links and terminators before invoking this.
; Buffer: RAM bank 1 $a002, exclusive destination end at $04fc/$04fd.
.setcpu "65C02"
.segment "CODE"
read_screen:
    lda $01
    pha
    stz $01
    stz $04fa
    stz $04fb
    stz $04fe
    lda #1
    sta $00
    stz read_store+1
    lda #$a0
    sta read_store+2
    ldx #2
    jsr $ffc6       ; CHKIN: one continuous TALK, not one per byte
    bcs read_error
read_byte:
    jsr $ffcf       ; CHRIN: raw byte, including NUL
    pha
    jsr $ffb7       ; READST
    sta $04ff
    pla
read_store:
    sta $a000
    inc read_store+1
    bne :+
    inc read_store+2
:
    inc $04fa
    bne :+
    inc $04fb
:
    lda $04ff
    and #$bf
    bne read_error
    lda $04ff
    and #$40
    bne read_ok
    lda $04fb
    cmp #$20
    bcc read_byte
read_error:
    lda #1
    sta $04fe
read_ok:
    jsr $ffcc       ; CLRCHN, release TALK before BASIC CLOSE
    pla
    sta $01
    rts
    .assert *-read_screen <= $80, error, "read routine does not fit"
    .res $80-(*-read_screen), $ea
replace_screen:
    lda #1
    sta $00
    lda #2
    sta $02
    lda #$a0
    sta $03
    lda #1
    sta $04
    lda #8
    sta $05
copy:
    lda ($02)
    sta ($04)
    inc $02
    bne :+
    inc $03
:
    inc $04
    bne :+
    inc $05
:
    lda $04
    cmp $04fc
    bne copy
    lda $05
    cmp $04fd
    bne copy
    lda $04
    sta $03e1
    lda $05
    sta $03e2
    ; R49 BASIC bank 4. runc clears variables and resets the stack.
    lda #4
    sta $01
    jsr $ca60
    jmp $cc21
