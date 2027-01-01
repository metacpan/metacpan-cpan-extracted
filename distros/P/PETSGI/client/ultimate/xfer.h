#ifndef PETSGI_UCI_XFER_H
#define PETSGI_UCI_XFER_H

/* Internal interface between net.c and xfer.s. Replace only xfer.s
 * with a scripted peer to test the entire socket and HTTP layer. */
extern unsigned char u_cmd[515], u_data[896], u_status[257];
extern unsigned u_n, u_dlen, u_slen;

unsigned char u_signature(void);
void u_cancel(void);

/* u_n bytes to submit, or zero to receive a continuation. Output lengths
 * exclude any terminator. A block has been acknowledged before return.
 * 0 last, 1 more, 2 timeout, 3 oversized command, 4 interface error. */
unsigned char u_step(void);

#endif
