/* xchacha20poly1305.h - authenticated encryption: ChaCha20 and Poly1305 as
 * RFC 8439, with the 24 byte nonce of XChaCha20 (draft-irtf-cfrg-xchacha).
 * The seal is that of Crypt::Symmetric::Primitives: these are the engine's
 * names for the two members of its table that seal and open, and each does
 * nothing but call it. See primitives.h. */
#ifndef PICLOCK_XCHACHA20POLY1305_H
#define PICLOCK_XCHACHA20POLY1305_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/primitives.h"

#define PICLOCK_AEAD_KEY   32
#define PICLOCK_AEAD_NONCE 24
#define PICLOCK_AEAD_TAG   16

/* out may be in. PICLOCK_E_ARGUMENT for a message too long for one nonce.
 *
 * A key and nonce pair must never seal two messages: the second gives away
 * both. This function makes no nonces. */
static inline int piclock_aead_seal(uint8_t *out, uint8_t tag[PICLOCK_AEAD_TAG],
                                    const uint8_t *in, size_t len,
                                    const uint8_t *ad, size_t ad_len,
                                    const uint8_t nonce[PICLOCK_AEAD_NONCE],
                                    const uint8_t key[PICLOCK_AEAD_KEY])
{
    return (piclock_primitives->aead_seal)(out, tag, in, len, ad, ad_len, nonce, key);
}

/* PICLOCK_E_AUTH when the tag does not match, and then out is not touched:
 * the tag is checked before one byte is decrypted. out may be in. */
static inline int piclock_aead_open(uint8_t *out,
                                    const uint8_t *in, size_t len,
                                    const uint8_t tag[PICLOCK_AEAD_TAG],
                                    const uint8_t *ad, size_t ad_len,
                                    const uint8_t nonce[PICLOCK_AEAD_NONCE],
                                    const uint8_t key[PICLOCK_AEAD_KEY])
{
    return (piclock_primitives->aead_open)(out, in, len, tag, ad, ad_len, nonce, key);
}

#endif
