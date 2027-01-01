; Native 8502 text renderer for the validated cache stage. BANK 15, SLOW.
; The caller saves $fb..$fe and owns the header/footer. The editor is in
; normal text mode with its cursor outside these rows. No KERNAL calls.
; Draw an entire page on oldsel=$ff or crossing the 40-column viewport.
; Otherwise rewrite just the two affected list spans and the preview.
; C set on invalid arguments or a bounded VDC timeout.
dr_src = $fb
dr_dst = $fd

drawpage:
    lda count
    cmp #13
    bcs dr_invalid
    lda sel
    beq dr_sel_ok
    cmp count
    bcs dr_invalid
dr_sel_ok:
    lda oldsel
    cmp count
    bcc dr_old_ok
    lda #$ff
dr_old_ok:
    sta dr_prev
    lda #0
    sta dr_row
    lda width
    cmp #80
    beq dr_wide
    cmp #40
    bne dr_invalid
    lda sel
    and #8
    sta dr_row
    eor dr_prev
    and #8
    beq dr_same_view
    lda #$ff
    sta dr_prev
dr_same_view:
    lda #8
    ldx #<($0400+5*40)
    ldy #>($0400+5*40)
    bne dr_list
dr_invalid:
    sec
    rts
dr_wide:
    lda #12
    ldx #<(5*80)
    ldy #>(5*80)
dr_list:
    sta dr_left
    stx dr_dst
    sty dr_dst+1
    lda #24
    sta dr_len
    lda #0
    sta dr_reverse
dr_next:
    ldx dr_row
    lda dr_prev
    bmi dr_paint
    cpx sel
    beq dr_paint
    cpx dr_prev
    bne dr_skip
dr_paint:
    cpx count
    bcs dr_run
    jsr dr_record
    cpx sel
    bne dr_run
    lda #$80
    sta dr_reverse
dr_run:
    jsr dr_span
    bcs dr_done
    lda #0
    sta dr_reverse
dr_skip:
    jsr dr_advance
    inc dr_row
    dec dr_left
    bne dr_next
    ldx #<($0400+14*40)
    ldy #>($0400+14*40)
    lda width
    cmp #40
    beq dr_preview
    ldx #<(5*80+39)
    ldy #>(5*80+39)
dr_preview:
    stx dr_dst
    sty dr_dst+1
    ldx sel
    stx dr_row
    jsr dr_record
    lda #5
    sta dr_left
    lda #30
    sta dr_len
    lda count
    beq dr_field
    lda #$80
    sta dr_reverse
dr_field:
    jsr dr_span
    bcs dr_done
    jsr dr_advance
    clc
    lda dr_src
    adc dr_len
    sta dr_src
    bcc dr_field_next
    inc dr_src+1
dr_field_next:
    lda #0
    sta dr_reverse
    lda #38
    sta dr_len
    dec dr_left
    bne dr_field
    clc
dr_done:
    rts

dr_record:
    lda #<(stage+192)
    sta dr_src
    lda #>(stage+192)
    sta dr_src+1
    txa
    tay
    beq dr_ptr_ready
dr_ptr_add:
    clc
    lda dr_src
    adc #192
    sta dr_src
    bcc dr_ptr_next
    inc dr_src+1
dr_ptr_next:
    dey
    bne dr_ptr_add
dr_ptr_ready:
    rts

dr_advance:
    clc
    lda dr_dst
    adc width
    sta dr_dst
    bcc dr_advanced
    inc dr_dst+1
dr_advanced:
    rts

; Convert a validated, space-padded uppercase ASCII field into screen
; codes. An out-of-list index produces spaces without reading the stage.
dr_span:
    ldy #0
    ldx dr_row
    cpx count
    bcs dr_fill
dr_text:
    lda (dr_src),y
    and #$3f
    ora dr_reverse
    sta dr_line,y
    iny
    cpy dr_len
    bne dr_text
    beq dr_send
dr_fill:
    lda #32
dr_space:
    sta dr_line,y
    iny
    cpy dr_len
    bne dr_space
dr_send:
    lda width
    cmp #80
    beq dr_vdc
    ldy #0
dr_vic_text:
    lda dr_line,y
    sta (dr_dst),y
    iny
    cpy dr_len
    bne dr_vic_text
    lda dr_dst+1
    eor #$dc        ; $04xx..$06xx -> $d8xx..$daxx
    sta dr_dst+1
    lda #13
    bit dr_reverse
    bpl dr_vic_color
    lda #1
dr_vic_color:
    dey
    sta (dr_dst),y
    bne dr_vic_color
    lda dr_dst+1
    eor #$dc
    sta dr_dst+1
    clc
    rts

; 8563/8568, ordinary 80-column editor layout. Set R18/R19 once per
; span. R31 auto-increments. Keep interrupts suspended for one short
; burst at a time so editor IRQs cannot redirect the VDC writes.
dr_vdc:
    lda dr_dst+1
    jsr dr_burst
    bcs dr_done_vdc
    lda dr_dst+1
    ora #$08
dr_burst:
    sta dr_plane
    php
    sei
    ldx #18
    stx $d600
    jsr dr_wait
    bcs dr_timeout
    sta $d601
    ldx #19
    stx $d600
    jsr dr_wait
    bcs dr_timeout
    lda dr_dst
    sta $d601
    ldx #31
    stx $d600
    ldy #0
    lda dr_plane
    and #$08
    bne dr_attr
dr_vtext:
    jsr dr_wait
    bcs dr_timeout
    lda dr_line,y
    sta $d601
    iny
    cpy dr_len
    bne dr_vtext
    beq dr_ok
dr_attr:
    lda #7
    bit dr_reverse
    bpl dr_vattr
    lda #15
dr_vattr:
    jsr dr_wait
    bcs dr_timeout
    sta $d601
    iny
    cpy dr_len
    bne dr_vattr
dr_ok:
    plp
    clc
dr_done_vdc:
    rts
dr_timeout:
    plp
    sec
    rts
dr_wait:
    ldx #0
dr_poll:
    bit $d600
    bmi dr_ready
    dex
    bne dr_poll
    sec
    rts
dr_ready:
    clc
    rts

dr_plane:   .byte 0
dr_left:    .byte 0
dr_len:     .byte 0
dr_row:     .byte 0
dr_prev:    .byte 0
dr_reverse: .byte 0
dr_line:    .fill 38,32
; Static frame and dynamic counters. Call on page changes after validating
; width. Controls 1..31 inside the private text refer to unsigned words
; in the engine's parameter block, never to bytes from the cache.
drawframe:
    lda #38
    sta dr_len
    lda #0
    sta dr_dst
    sta dr_row
    lda width
    cmp #80
    beq dr_base
    cmp #40
    bne dr_frame_bad
    lda #4
    .byte $2c
dr_base:
    lda #0
    sta dr_dst+1
    lda #$80
    sta dr_reverse
dr_frame_next:
    ldy dr_row
    lda dr_santa,y
    ldx capacity
    cpx #8
    bne +
    lda dr_guest,y
+   cpy #6
    bne +
    ldx enabled
    bne +
    lda #dr_off-dr_words
+   tax
    ldy #0
dr_decode:
    lda dr_words,x
    inx
    cmp #32
    bcs dr_literal
    cmp #0
    beq dr_endline
    stx scratch+2
    tax
    lda start,x
    sta scratch
    lda start+1,x
    sta scratch+1
    jsr dr_decimal
    ldx scratch+2
    bne dr_decode
dr_literal:
    and #$3f
    ora dr_reverse
    sta dr_line,y
    iny
    bne dr_decode
dr_endline:
    lda #32
-   sta dr_line,y
    iny
    cpy #38
    bcc -
    jsr dr_send
    bcs dr_frame_bad
    lda #0
    sta dr_reverse
    jsr dr_advance
    inc dr_row
    lda dr_row
    cmp #5
    bne +
    ldx #16
-   jsr dr_advance
    dex
    bne -
+   lda dr_row
    cmp #7
    bcc dr_frame_next
    clc
    rts
dr_frame_bad:
    sec
    rts

; Decimal expansion with no leading zeroes. Handles full 16-bit counts.
dr_decimal:
    ldx #0
    stx scratch+3
dr_digit:
    lda #48
    sta dr_line,y
dr_sub:
    sec
    lda scratch
    sbc dr_powlo,x
    sta scratch+4
    lda scratch+1
    sbc dr_powhi,x
    bcc dr_finish_digit
    sta scratch+1
    lda scratch+4
    sta scratch
    lda dr_line,y
    adc #0
    sta dr_line,y
    bne dr_sub
dr_finish_digit:
    lda dr_line,y
    cmp #48
    bne dr_output
    cpx #4
    beq dr_output
    lda scratch+3
    beq dr_leading
dr_output:
    iny
    inc scratch+3
dr_leading:
    inx
    cpx #5
    bne dr_digit
    rts
dr_powlo: .byte <10000,<1000,<100,<10,<1
dr_powhi: .byte >10000,>1000,>100,>10,>1

dr_santa:
    .byte 0,dr_by-dr_words,dr_page-dr_words,dr_open-dr_words,dr_nav-dr_words,dr_add-dr_words,dr_stats-dr_words
dr_guest:
    .byte dr_book-dr_words,dr_by-dr_words,dr_page-dr_words,dr_open-dr_words,dr_nav-dr_words,dr_sign-dr_words,dr_stats-dr_words
dr_words: .text "santa's good list",0
dr_book:  .text "christmas guestbook",0
dr_by:    .text "powered by perl petsgi",0
dr_page:  .text "page ",req-start," / ",total-start,0
dr_open:  .text "up/down  return open  f find",0
dr_nav:   .text "n/p page  r refresh  q quit",0
dr_add:   .text "a add  e edit  c check  w workshop",0
dr_sign:  .text "a sign guestbook",0
dr_stats: .text "reu h ",hits-start,"  m ",misses-start,"  v stats",0
dr_off:   .text "reu off",0
    .cerror *-dr_words > 255, "frame text offsets exceed one byte"
