/* blake2b.h - BLAKE2b as RFC 7693, with the salt and personalisation fields
 * of the BLAKE2 paper. The hash is that of Crypt::Symmetric::Primitives:
 * these are the engine's names for the four members of its table that hash,
 * and each does nothing but call it. See primitives.h. */
#ifndef PICLOCK_BLAKE2B_H
#define PICLOCK_BLAKE2B_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/primitives.h"

#define PICLOCK_BLAKE2B_MAX      64
#define PICLOCK_BLAKE2B_KEY_MAX  64
#define PICLOCK_BLAKE2B_SALT     16
#define PICLOCK_BLAKE2B_PERSONAL 16

/* The state of a hash that is given its input in pieces. Whoever hashes
 * holds it and nobody reads it. It may be copied by assignment. */
typedef symprim_abi_blake2b piclock_blake2b_state;

/* outlen 1 to 64, keylen 0 to 64. salt and personal are 16 bytes each or
 * NULL for zeros. PICLOCK_E_ARGUMENT for a length out of range. */
static inline int piclock_blake2b_init(piclock_blake2b_state *s, size_t outlen,
                                       const void *key, size_t keylen,
                                       const uint8_t *salt, const uint8_t *personal)
{
    return (piclock_primitives->blake2b_init)(s, outlen, key, keylen, salt, personal);
}

static inline void piclock_blake2b_update(piclock_blake2b_state *s, const void *in, size_t len)
{
    (piclock_primitives->blake2b_update)(s, in, len);
}

/* Writes the outlen bytes asked for at init and wipes the state. */
static inline void piclock_blake2b_final(piclock_blake2b_state *s, void *out)
{
    (piclock_primitives->blake2b_final)(s, out);
}

static inline int piclock_blake2b(void *out, size_t outlen, const void *in, size_t len,
                                  const void *key, size_t keylen)
{
    return (piclock_primitives->blake2b)(out, outlen, in, len, key, keylen);
}

#endif
