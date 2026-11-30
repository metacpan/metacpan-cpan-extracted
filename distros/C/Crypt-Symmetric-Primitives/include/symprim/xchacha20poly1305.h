/* xchacha20poly1305.h - authenticated encryption: ChaCha20 and Poly1305 as
 * RFC 8439, with the 24 byte nonce of XChaCha20 (draft-irtf-cfrg-xchacha). */
#ifndef SYMPRIM_XCHACHA20POLY1305_H
#define SYMPRIM_XCHACHA20POLY1305_H

#include <stddef.h>
#include <stdint.h>

#define SYMPRIM_AEAD_KEY   32
#define SYMPRIM_AEAD_NONCE 24
#define SYMPRIM_AEAD_TAG   16

/* out may be in. SYMPRIM_E_ARGUMENT for a message too long for one nonce.
 *
 * A key and nonce pair must never seal two messages: the second gives away
 * both. This function makes no nonces. */
int symprim_aead_seal(uint8_t *out, uint8_t tag[SYMPRIM_AEAD_TAG],
                      const uint8_t *in, size_t len,
                      const uint8_t *ad, size_t ad_len,
                      const uint8_t nonce[SYMPRIM_AEAD_NONCE],
                      const uint8_t key[SYMPRIM_AEAD_KEY]);

/* SYMPRIM_E_AUTH when the tag does not match, and then out is not touched:
 * the tag is checked before one byte is decrypted. out may be in. */
int symprim_aead_open(uint8_t *out,
                      const uint8_t *in, size_t len,
                      const uint8_t tag[SYMPRIM_AEAD_TAG],
                      const uint8_t *ad, size_t ad_len,
                      const uint8_t nonce[SYMPRIM_AEAD_NONCE],
                      const uint8_t key[SYMPRIM_AEAD_KEY]);

/* The parts, for tests and for the stream of Phase 11. */
int  symprim_chacha20(uint8_t *out, const uint8_t *in, size_t len,
                      const uint8_t key[32], const uint8_t nonce[12], uint32_t counter);
void symprim_hchacha20(uint8_t out[32], const uint8_t key[32], const uint8_t nonce[16]);

typedef struct {
    uint32_t r[5], h[5], pad[4];
    uint8_t  buf[16];
    size_t   buflen;
} symprim_poly1305_state;

void symprim_poly1305_init(symprim_poly1305_state *s, const uint8_t key[32]);
void symprim_poly1305_update(symprim_poly1305_state *s, const uint8_t *in, size_t len);
void symprim_poly1305_final(symprim_poly1305_state *s, uint8_t tag[16]);

/* The AEAD of RFC 8439 itself, 12 byte nonce. */
int symprim_chacha20poly1305_seal(uint8_t *out, uint8_t tag[16],
                                  const uint8_t *in, size_t len,
                                  const uint8_t *ad, size_t ad_len,
                                  const uint8_t nonce[12], const uint8_t key[32]);
int symprim_chacha20poly1305_open(uint8_t *out,
                                  const uint8_t *in, size_t len, const uint8_t tag[16],
                                  const uint8_t *ad, size_t ad_len,
                                  const uint8_t nonce[12], const uint8_t key[32]);

#endif
