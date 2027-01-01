 ; PETSGI native 128 PS07. Assemble with tools/build-c128-cache.pl.
; Enter SYS at 1 MHz. Use BANK 0 ONLY for unpack/localpage,
; BANK 15 for everything else. No addresses in the external data are trusted.
.cpu "6502"
* = $2900
start:
width: .byte 40
sel: .byte 0
count: .byte 0
oldsel: .byte 255
req: .word 0
ok: .byte 0
enabled: .byte 0
hits: .word 0
misses: .word 0
repls: .word 0
backpg: .word 0
occupied: .byte 0
capacity: .byte 0
total: .word 0
origin: .fill 16
gen: .fill 16
session: .fill 12
tag: .fill 12
incoming: .fill 12
target: .fill 32
chosen: .fill 9
query: .fill 32
idout: .fill 9
flag: .byte 0
slot: .byte 0
sum: .word 0
mix: .word 0
left: .byte 0
remaining: .byte 0
row: .byte 0
used: .byte 0
timing: .byte 0
zpbackup: .fill 4
scratch = $3500
stage = $3600
src = $fb
dst = $fd
; Only the generated program supplies the compressed rows. Their RLE high
; bit denotes a run of spaces, capped by the remaining space in this row.
savezp:
 ldx #3
- lda $fb,x
 sta zpbackup,x
 dex
 bpl -
 lda #0
 sta ok
 rts
success:
 inc ok
restorezp:
 ldx #3
- lda zpbackup,x
 sta $fb,x
 dex
 bpl -
 rts
incsrc:
 inc src
 bne +
 inc src+1
+ rts
unpack:
 jsr savezp
 lda #0
 sta src
 sta dst
 lda #>stage
 sta src+1
 lda #$50
 sta dst+1
 lda count
 beq unpack_done
 cmp #25
 bcs unpack_fail
 sta remaining
unpack_row:
 ldy #0
unpack_byte:
 tya
 pha
 ldy #0
 lda (src),y
 tax
 jsr incsrc
 pla
 tay
 txa
 bmi spaces
 cmp #32
 bcc unpack_fail
 sta (dst),y
 iny
 jmp unpack_next
spaces:
 and #127
 beq unpack_fail
 tax
 lda #32
- sta (dst),y
 iny
 cpy #192
 beq unpack_next
 dex
 bne -
unpack_next:
 cpy #192
 bcc unpack_byte
 jsr advance
 dec remaining
 bne unpack_row
unpack_done:
 jmp success
unpack_fail:
 jmp restorezp
advance:
 clc
 lda dst
 adc #192
 sta dst
 bcc +
 inc dst+1
+ rts
; Host bank 0: direct copy from the immutable two-page snapshot to the
; safe DMA buffer. Never use the REU to transfer above the ROM boundary.
localpage:
 jsr savezp
 lda count
 beq unpack_done
 cmp #13
 bcs unpack_fail
 sta remaining
 lda #$50
 ldx flag
 beq +
 ldx capacity
 cpx #12
 bne local8
 lda #$59
 bne +
local8:
 lda #$56
+ sta src+1
 lda #0
 sta src
 lda #< (stage+192)
 sta dst
 lda #> (stage+192)
 sta dst+1
local_row:
 ldy #191
- lda (src),y
 sta (dst),y
 dey
 cpy #255
 bne -
 jsr advance
 clc
 lda src
 adc #192
 sta src
 bcc +
 inc src+1
+ dec remaining
 bne local_row
 jmp success
; Build a bounded row pointer for drawing, selection and local search.
rowptr:
 lda #<(stage+192)
 sta dst
 lda #>(stage+192)
 sta dst+1
 ldx row
 beq +
- jsr advance
 dex
 bne -
+ rts
focus:
 lda #0
 sta row
- jsr rowptr
 ldy #182
 ldx #0
focusloop:
 lda (dst),y
 cmp chosen,x
 bne focusnext
 iny
 inx
 cpx #9
 bne focusloop
 lda row
 sta sel
 rts
focusnext:
 inc row
 lda row
 cmp count
 bcc -
 rts
draw:
 jsr savezp
 lda sel
 cmp count
 bcc +
 lda #0
 sta sel
+ sta row
 jsr rowptr
 ldy #182
 ldx #0
- lda count
 beq +
 lda (dst),y
+ sta idout,x
 iny
 inx
 cpx #9
 bne -
 lda oldsel
 cmp #255
 bne +
 jsr drawframe
 bcs draw_bad
+ jsr drawpage
 bcs draw_bad
 jmp success
draw_bad:
 jmp restorezp
findname:
 jsr savezp
 lda #0
 sta row
findrow:
 lda row
 cmp count
 bcs draw_bad
 jsr rowptr
 lda #0
 sta left
findstart:
 ldy left
 ldx #0
- lda query,x
 beq found
 cpy #30
 bcs draw_badrow
 cmp (dst),y
 bne findmore
 iny
 inx
 bne -
findmore:
 inc left
 lda left
 cmp #30
 bcc findstart
draw_badrow:
 inc row
 bne findrow
found:
 lda row
 sta sel
 jmp success
; REU slot address from a host-side checked page number, never a pointer
; from a header. Last inclusive byte is $ffff, no REU bank wrap.
address:
 lda req+1
 cmp #4
 bcs invalid
 cmp #3
 bne +
 ldx req
 cpx #232
 bcs invalid
+
 asl
 asl
 sta left
 lda req
 ora req+1
 beq invalid
 lda left
 clc
 adc req
 bcc mod6
 adc #3
mod6:
 cmp #6
 bcc modulo
 sbc #6
 bcs mod6
modulo:
 tax
 lda slots,x
 sta slot
 clc
 rts
slots: .byte $f6,$c4,$ce,$d8,$e2,$ec
invalid:
 sec
 rts
; $DF01 is always written last. Fixed positive lengths and fixed bank 0.
; $D506 bits 6-7 select the expansion DMA bank on the C128.
read_header:
 lda #$91
 .byte $2c
write_header:
 lda #$90
 ldx #192
 ldy #0
 beq dma
read_page:
 lda #$91
 .byte $2c
write_page:
 lda #$90
 ldx #0
 ldy #10
dma:
 php
 sei
 pha
 lda $d506
 and #$c0
 bne dma_abort
 lda $df00
 lda #0
 sta $df02
 sta $df04
 sta $df06
 sta $df09
 sta $df0a
 lda slot
 sta $df05
 stx $df07
 sty $df08
 lda #>scratch
 cpy #0
 beq +
 lda #>stage
+ sta $df03
 pla
 sta $df01
 lda $df00
 and #$40
 beq dma_fail
 plp
 clc
 rts
dma_abort:
 pla
dma_fail:
 plp
 sec
 rts
; Header checksum is deliberately simple for independent BASIC inspection.
; A separate order-sensitive payload checksum covers all data rows.
hsum:
 lda #0
 sta sum
 sta sum+1
 ldy #0
- clc
 lda (dst),y
 adc sum
 sta sum
 bcc +
 inc sum+1
+ iny
 dex
 bne -
 rts
scratchptr:
 lda #0
 sta dst
 lda #>scratch
 sta dst+1
 rts
stageptr:
 jsr scratchptr
 inc dst+1
 rts
; A root only calls claim after explicit Y. Other LOADs must first
; consume a valid single-use handoff for the same selector and origin.
claim:
 jsr savezp
 jmp consume
resume:
 jsr savezp
 lda #$c0
 sta slot
 jsr read_header
 bcs rejected
 jsr prep
 lda #80
 sta transfer
 lda #72
 sta transfer+1
 lda #48
 sta transfer+2
 lda #55
 sta transfer+3
 ldx #15
- lda origin,x
 sta transfer+4,x
 dex
 bpl -
 jsr scratchptr
 ldx #190
 jsr hsum
 lda sum
 cmp scratch+190
 bne rejected
 lda sum+1
 cmp scratch+191
 bne rejected
 ldx #19
- lda scratch,x
 cmp transfer,x
 bne rejected
 dex
 bpl -
 ldx #43
- lda scratch+48,x
 cmp incoming,x
 bne rejected
 dex
 bpl -
 lda scratch+109
 bne newgen
 ldx #15
- lda gen,x
 cmp scratch+20,x
 bne newgen
 dex
 bpl -
 ldx #11
- lda scratch+36,x
 sta session,x
 dex
 bpl -
newgen:
 ldx #7
- lda scratch+92,x
 sta hits,x
 dex
 bpl -
 ldx #8
- lda scratch+100,x
 sta chosen,x
 dex
 bpl -
 jmp consume
rejected:
 jmp restorezp
consume:
 jsr prep
 lda #$58
 sta transfer+1
 jsr writeverify
 bcs rejected
 lda #1
 sta enabled
 jmp success
handoff:
 jsr savezp
 lda enabled
 beq rejected
 lda flag
 sta transfer+109
 lda #$48
 sta transfer+1
 ldx #7
- lda hits,x
 sta transfer+92,x
 dex
 bpl -
 ldx #8
- lda idout,x
 sta transfer+100,x
 dex
 bpl -
 jsr writeverify
 bcs rejected
 jmp success
prep:
 lda #0
 ldx #189
- sta transfer,x
 dex
 cpx #255
 bne -
 rts
writeverify:
 lda #80
 sta transfer
 lda #48
 sta transfer+2
 lda #55
 sta transfer+3
 lda #$c0
 sta slot
 ldx #55
- lda origin,x
 sta transfer+4,x
 dex
 bpl -
 ldx #189
- lda transfer,x
 sta scratch,x
 dex
 cpx #255
 bne -
 jsr scratchptr
 ldx #190
 jsr hsum
 lda sum
 sta scratch+190
 sta transfer+190
 lda sum+1
 sta scratch+191
 sta transfer+191
 jsr write_header
 bcs writebad
 ldx #191
 lda #0
- sta scratch,x
 dex
 cpx #255
 bne -
 jsr read_header
 bcs writebad
 ldx #191
- lda scratch,x
 cmp transfer,x
 bne writebad
 dex
 cpx #255
 bne -
 clc
 rts
writebad:
 sec
 rts
; Reuse the stage destructively only after unpack or on departure.
transfer = stage+64

; Stage includes a 192-byte header and up to 12 rows, padded to 10 pages.
; Scratch holds headers for inspection, so V never displaces the active row.
checkhdr:
 ldx #54
 jsr hsum
 lda (dst),y
 cmp sum
 bne hbad
 iny
 lda (dst),y
 cmp sum+1
 bne hbad
 ldy #3
- lda (dst),y
 cmp magic,y
 bne hbad
 dey
 bpl -
 ldy #9
 lda (dst),y
 cmp capacity
 bne hbad
 ldx #0
 iny
- lda (dst),y
 cmp session,x
 bne hbad
 inx
 iny
 cpx #12
 bne -
 ldx #0
- lda (dst),y
 cmp gen,x
 bne hbad
 iny
 inx
 cpx #16
 bne -
 ldx #0
- lda (dst),y
 cmp origin,x
 bne hbad
 iny
 inx
 cpx #16
 bne -
 clc
 rts
hbad:
 sec
 rts
magic: .byte 80,83,48,55
; Fletcher-like order-sensitive checksum modulo 65536. Validate the
; printable bytes and the positive, zero-padded nine-digit record IDs.
payload:
 ; In the 80-column build only, accelerate bounded RAM-only validation.
 ; Restore the exact speed register even on a bad row, before I/O or DMA.
 lda width
 cmp #80
 bne check_rows
 lda $d030
 pha
 ora #1
 sta $d030
 jsr check_rows
 pla
 sta $d030
 rts
check_rows:
 lda #0
 sta sum
 sta sum+1
 sta mix
 sta mix+1
 lda count
 sta remaining
 jsr stageptr
payrow:
 jsr advance
 ldy #0
paybyte:
 lda (dst),y
 cmp #32
 bcc badrow
 cmp #96
 bcs badrow
 clc
 adc sum
 sta sum
 bcc +
 inc sum+1
+ clc
 adc mix
 sta mix
 lda sum+1
 adc mix+1
 sta mix+1
 iny
 cpy #192
 bne paybyte
 ldy #182
 ldx #0
- lda (dst),y
 cmp #48
 bcc badrow
 beq +
 cmp #58
 bcs badrow
 inx
+ iny
 cpy #191
 bne -
 cpx #0
 beq badrow
 dec remaining
 bne payrow
 clc
 rts
badrow:
 sec
 rts
storepage:
 jsr savezp
 lda enabled
 beq storefail
 lda count
 beq storefail
 cmp #13
 bcs storefail
 jsr address
 bcs storefail
 jsr read_header
 bcs storefail
 jsr scratchptr
 jsr checkhdr
 bcs fresh
 lda scratch+4
 cmp req
 bne evict
 lda scratch+5
 cmp req+1
 beq fresh
evict:
 inc repls
 bne fresh
 inc repls+1
fresh:
 ; Invalidate before filling. Publish the valid magic only after DMA.
 lda #0
 sta scratch
 jsr write_header
 bcs storefail
 ldx #191
 lda #0
- sta stage,x
 dex
 cpx #255
 bne -
 ldx #3
- lda magic,x
 sta stage,x
 dex
 bpl -
 ldx #1
- lda req,x
 sta stage+4,x
 lda total,x
 sta stage+6,x
 dex
 bpl -
 lda count
 sta stage+8
 lda capacity
 sta stage+9
 ldx #11
- lda session,x
 sta stage+10,x
 dex
 bpl -
 ldx #15
- lda gen,x
 sta stage+22,x
 lda origin,x
 sta stage+38,x
 dex
 bpl -
 jmp publish
storefail:
 jmp restorezp
publish:
 jsr stageptr
 ldx #54
 jsr hsum
 lda sum
 sta stage+54
 lda sum+1
 sta stage+55
 jsr payload
 bcs storefail
 ldx #3
- lda sum,x
 sta stage+56,x
 dex
 bpl -
 ; Clear unused rows and tail (never store unrelated host bytes).
 jsr advance
 lda #0
 ldy #0
- sta (dst),y
 inc dst
 bne -
 inc dst+1
 ldx dst+1
 cpx #$40
 bcc -
 ; Write a non-committed page, then publish just its header.
 sta stage
 jsr write_page
 bcs storefail
 lda #80
 sta stage
 ldx #191
- lda stage,x
 sta scratch,x
 dex
 cpx #255
 bne -
 jsr write_header
 bcs storefail
 jmp success
step:
 ; SYS step,ASC(K$) means forward (N), back (P), or detail Back (B).
 pha
 jsr savezp
 lda $a2
 sta timing
 pla
 cmp #66
 bne step_list
 lda backpg
 sta req
 lda backpg+1
 sta req+1
 jmp loadpage
step_list:
 cmp #78
 bne step_prev
 inc req
 bne loadpage
 inc req+1
 jmp loadpage
step_prev:
 lda req
 bne +
 dec req+1
+ dec req
loadpage:
 lda enabled
 beq loadfail
 jsr address
 bcs loadfail
 lda #0
 sta stage
 jsr read_page
 bcs loadfail
 jsr stageptr
 jsr checkhdr
 bcs loadfail
 ldx #1
- lda stage+4,x
 cmp req,x
 bne loadfail
 dex
 bpl -
 lda total
 ora total+1
 beq total_unknown
 lda stage+6
 cmp total
 bne loadfail
 lda stage+7
 cmp total+1
 bne loadfail
total_unknown:
 lda stage+7
 cmp #4
 bcs loadfail
 cmp req+1
 bcc loadfail
 bne +
 lda stage+6
 cmp req
 bcc loadfail
+ lda stage+7
 cmp #3
 bne +
 lda stage+6
 cmp #232
 bcs loadfail
+ lda stage+8
 beq loadfail
 cmp #13
 bcs loadfail
 cmp capacity
 beq +
 bcs loadfail
+ sta count
 jsr payload
 bcs loadfail
 ldx #3
- lda sum,x
 cmp stage+56,x
 bne loadfail
 dex
 bpl -
 lda stage+6
 sta total
 lda stage+7
 sta total+1
 lda #0
 sta sel
 lda chosen
 beq skipfocus
 jsr focus
skipfocus:
 lda #0
 sta chosen
 inc hits
 bne +
 inc hits+1
+ sec
 lda $a2
 sbc timing
 sta timing
 lda #255
 sta oldsel
 jsr restorezp
 jmp draw
loadfail:
 inc misses
 bne +
 inc misses+1
+ jmp restorezp
inspect:
 jsr savezp
 lda #0
 sta occupied
 lda enabled
 beq inspectdone
 lda #$c4
 sta slot
inspectloop:
 jsr read_header
 bcs inspectdone
 jsr scratchptr
 jsr checkhdr
 bcs +
 inc occupied
+ clc
 lda slot
 adc #10
 sta slot
 bcc inspectloop
inspectdone:
 jmp success
.include "c128-cache-display.asm"
engine_end:
.cerror engine_end > scratch, "code overlaps handoff"
