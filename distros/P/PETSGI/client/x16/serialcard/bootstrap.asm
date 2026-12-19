.cpu "65c02"
* = $0801
    .word second,10
    .byte $9e
    .text "8192"
    .byte 0
second:
    .word end_program,20
    .byte $8b,$c2
    .text "(7679)"
    .byte $b1
    .text "0"
    .byte $a7,$93
    .text '"PETSGI-TMP.PRG",8'
    .byte 0
end_program:
    .word 0

* = $2000
    lda $1dfc
    bne fetch
    sec
    jsr $ff99
    sta $1dfa       ; MEMTOP also returns the RAM bank count in A
    stx $1dfd
    sty $1dfe
    inc $1dfc
fetch:
    jsr $2100
    lda $1dff
    beq done
    cmp #2
    bne reserve
    ; Executing a catalog program ends the PETSGI loader session.
    ldx $1dfd
    ldy $1dfe
    bra set_top
reserve:
    ; Keep BASIC's strings and variables below the resident loader and URL.
    ldx #$fa
    ldy #$1d
set_top:
    lda $1dfa       ; preserve the bank count for every MEMTOP write
    clc
    jsr $ff99
done:
    rts
* = $2100
    .binary "loader.prg",2
