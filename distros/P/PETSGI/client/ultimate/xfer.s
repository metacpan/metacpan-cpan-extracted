; PETSGI C64 Ultimate Command Interface (ca65). Only touch $DF1C..$DF1F.
; No zero page, IRQ, DMA or REU ownership. Keep KERNAL IRQs running.
.export _u_signature, _u_step, _u_cancel
.import _u_cmd, _u_n, _u_data, _u_dlen, _u_status, _u_slen

CONTROL = $df1c
COMMAND = $df1d
DATA    = $df1e
STATUS  = $df1f
JIFFY   = $a2                   ; C64 KERNAL low byte, 60 Hz

.bss
last_tick: .res 1
budget:    .res 2
spins:     .res 2
more:      .res 1

.code
.proc _u_signature
        ldx #0
        lda COMMAND
        and #$7f                ; $49 while a UCI IRQ is pending
        cmp #$49
        beq present
        txa
        rts
present:
        lda #1
        rts
.endproc

; X full groups of 256 jiffies. A separate watchdog also bounds a wait
; when a program has stopped the jiffy clock. Carry means timeout.
.proc start
        stx budget+1
        lda #0
        sta budget
        sta spins
        sta spins+1
        lda JIFFY
        sta last_tick
        rts
.endproc
.proc expired
        lda JIFFY
        cmp last_tick
        bne tick
        inc spins
        bne waiting
        inc spins+1
        bne waiting
        sec
        rts
tick:   sta last_tick
        lda #0
        sta spins
        sta spins+1
        lda budget
        bne low
        dec budget+1
low:    dec budget
        lda budget
        ora budget+1
        bne waiting
        sec
        rts
waiting:
        clc
        rts
.endproc

; Release an abandoned reply before requesting ABORT. Wait for ABORT_P
; to clear even if we started idle, or the next command can be erased.
.proc _u_cancel
        ldx #1
        jsr start
release:
        lda CONTROL
        and #$20
        beq abort
        lda #2
        sta CONTROL
        jsr expired
        bcc release
        rts
abort:  lda #4
        sta CONTROL
wait:   lda CONTROL
        and #$37
        beq clear
        jsr expired
        bcc wait
        rts
clear:  lda #8
        sta CONTROL
        rts
.endproc

; Emit complete 256-byte pages with indexed loads and no per-byte
; register polling. A partial page may contain as few as one byte.
.proc send
        ldx #0
        ldy _u_n+1
.repeat 2, P
        cpy #0
        beq :++
:       lda _u_cmd + P*256,x
        sta COMMAND
        inx
        bne :-
        dey
        jmp :+++
:       cpx _u_n
        beq done
:       lda _u_cmd + P*256,x
        sta COMMAND
        inx
        cpx _u_n
        bne :-
        rts
:
.endrepeat
        cpx _u_n
        beq done
tail:   lda _u_cmd+512,x
        sta COMMAND
        inx
        cpx _u_n
        bne tail
done:   rts
.endproc

; Stop at the physical FIFO capacity even if an older FPGA leaves
; DATA_AV or STAT_AV high after the last byte of a completely full block.
.proc receive
        ldy #0
        ldx #0
.repeat 3, P
:       bit CONTROL
        bpl status
        lda DATA
        sta _u_data + P*256,x
        inx
        bne :-
        iny
.endrepeat
:       bit CONTROL
        bpl status
        lda DATA
        sta _u_data+768,x
        inx
        bpl :-
status: stx _u_dlen
        sty _u_dlen+1
        ldx #0
        ldy #0
:       bit CONTROL
        bvc done
        lda STATUS
        sta _u_status,x
        inx
        bne :-
        iny
done:   stx _u_slen
        sty _u_slen+1
        rts
.endproc

.proc _u_step
        lda _u_n+1
        cmp #2
        bcc valid
        bne oversize
        lda _u_n
        cmp #4                  ; 512 payload + 3 command bytes
        bcs oversize
valid:  ldx #9                  ; up to 38.4s for DNS and connect
        jsr start
        lda _u_n
        ora _u_n+1
        beq wait
idle:   lda CONTROL
        and #$3f
        beq submit
        and #8
        bne fault
        jsr expired
        bcc idle
        bcs timeout
submit: jsr send
        lda #1
        sta CONTROL
wait:   lda CONTROL
        and #8
        bne fault
        lda CONTROL
        and #$22                ; data state, not acknowledging
        cmp #$20
        beq read
        jsr expired
        bcc wait
        bcs timeout
read:   jsr receive
        lda CONTROL             ; sample again after the transition
        and #$30
        cmp #$20
        bcc fault
        and #$10
        sta more
        lda #2
        sta CONTROL
        ldx #1
        jsr start
ack:    lda CONTROL
        and #2
        beq success
        jsr expired
        bcc ack
timeout:
        lda #2
        bne finish
oversize:
        lda #3
        bne finish
fault:  lda #4
        bne finish
success:
        lda more
        beq finish
        lda #1
finish: ldx #0
        rts
.endproc
