/* blake2b.h - BLAKE2b as RFC 7693, with the salt and personalisation fields
 * of the BLAKE2 paper, and the variable length hash Argon2 builds on it. */
#ifndef SYMPRIM_BLAKE2B_H
#define SYMPRIM_BLAKE2B_H

#include <stddef.h>
#include <stdint.h>

#define SYMPRIM_BLAKE2B_BLOCK    128
#define SYMPRIM_BLAKE2B_MAX      64
#define SYMPRIM_BLAKE2B_KEY_MAX  64
#define SYMPRIM_BLAKE2B_SALT     16
#define SYMPRIM_BLAKE2B_PERSONAL 16

typedef struct {
    uint64_t h[8];
    uint64_t t[2];
    uint8_t  buf[SYMPRIM_BLAKE2B_BLOCK];
    size_t   buflen;
    size_t   outlen;
} symprim_blake2b_state;

/* outlen 1 to 64, keylen 0 to 64. salt and personal are 16 bytes each or
 * NULL for zeros. SYMPRIM_E_ARGUMENT for a length out of range. */
int  symprim_blake2b_init(symprim_blake2b_state *s, size_t outlen,
                          const void *key, size_t keylen,
                          const uint8_t *salt, const uint8_t *personal);
void symprim_blake2b_update(symprim_blake2b_state *s, const void *in, size_t len);

/* Writes s->outlen bytes and wipes the state. */
void symprim_blake2b_final(symprim_blake2b_state *s, void *out);

int  symprim_blake2b(void *out, size_t outlen, const void *in, size_t len,
                     const void *key, size_t keylen);

/* H' of RFC 9106 section 3.3: any length from 1 byte up. */
int  symprim_blake2b_long(void *out, uint32_t outlen, const void *in, size_t len);

#endif
