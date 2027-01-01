; PETSGI-UCI.PRG. Boot at $0801, keep ten SYS entry points at $4000.
; Each page runs as a fresh BASIC V2 program. SYS never returns into
; text which was just replaced. The KERNAL and BASIC ROMs stay visible.
.include "zeropage.inc"
.import _session, zerobss, __BSS_RUN__
.export __STARTUP__ : absolute = 1
.export _emit, _getkey, _action, _end_addr, _gates

.segment "BOOT"
        .word $0801
        .word stop
        .word 10
        .byte $9e,"2061",0
stop:   .word 0
boot:   .assert boot=$080d,lderror,"BASIC entry address changed"
        cld
        ; Copy high pages first as the load and run ranges may overlap.
        ; The final partially filled page is followed only by zeroed BSS.
        lda #>(__BSS_RUN__-1)
        sta store+2
        sec
        sbc #$37
        sta read+2
        ldx #0
read:   lda $0900,x
store:  sta $4000,x
        inx
        bne read
        dec read+2
        dec store+2
        lda store+2
        cmp #$40
        bcs read
        jmp first

.segment "GATE"
_gates: .assert _gates=$4000,lderror,"SYS table moved"
.repeat 10, I
        jmp dispatch + 4*I
.endrepeat
dispatch:
.repeat 10, I
        lda #I
        bpl enter
.endrepeat
first:  lda $37
        sta oldtop
        lda $38
        sta oldtop+1
        lda $0286
        sta oldcolor
        lda #10
enter:  sta _action
        cld
        ; cc65 uses BASIC's zero page. Save it on each transition.
        ldx #zpspace-1
save:   lda $02,x
        sta saved,x
        dex
        bpl save
        ldx #$fa
        txs
        lda #0
        sta sp
        lda #$d0
        sta sp+1
        lda _action
        cmp #10
        bne active
        jsr zerobss
active: jsr _session
        ldx #zpspace-1
restore:lda saved,x
        sta $02,x
        dex
        bpl restore
        lda #0
        sta $c6                 ; discard typeahead between programs
        sta $0800
        lda #1
        sta $2b
        lda #8
        sta $2c
        lda _end_addr+1
        beq quit
        sta $2e                 ; first free byte after end link
        lda _end_addr
        sta $2d
        lda #0
        sta $37
        lda #$40
        sta $38                 ; strings and arrays stay below loader
        lda #0                  ; Z selects RUN without a line number
        jsr $a871               ; RUN/CLR resets text, stack and DATA
        jmp $a7ae               ; BASIC V2 NEWSTT
quit:   lda oldtop
        sta $37
        lda oldtop+1
        sta $38
        lda oldcolor
        sta $0286
        lda #147
        jsr $ffd2
        jsr $a644               ; NEW, no dangling SYS links
        jmp $a474               ; READY

_emit:  jmp $ffd2
_getkey:jsr $ffe4
        beq _getkey
        ldx #0
        rts

.segment "DATA"
; Initialized storage survives zerobss on first entry.
_action:  .byte 0
oldtop:   .word 0
oldcolor: .byte 0
saved:    .res zpspace,0
.segment "BSS"
_end_addr: .res 2
