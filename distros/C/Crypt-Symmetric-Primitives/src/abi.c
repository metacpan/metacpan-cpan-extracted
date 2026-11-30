#include "symprim/abi.h"

#include "symprim/symprim.h"
#include "symprim/argon2id.h"
#include "symprim/blake2b.h"
#include "symprim/random.h"
#include "symprim/wipe.h"
#include "symprim/xchacha20poly1305.h"

/* symprim_abi.h spells out numbers that are the engine's, and a consumer was
 * compiled with them as they were on the day it was built. Where this does
 * not compile, a number of the engine's has moved: move it back, since no
 * consumer can be told. The line that counts them holds the header to every
 * answer the engine has: a new one is added to both. */
typedef char symprim_abi_numbers_are_the_engines[(
       SYMPRIM_ABI_OK                     == SYMPRIM_OK
    && SYMPRIM_ABI_E_ARGUMENT             == SYMPRIM_E_ARGUMENT
    && SYMPRIM_ABI_E_MEMORY               == SYMPRIM_E_MEMORY
    && SYMPRIM_ABI_E_RANDOM               == SYMPRIM_E_RANDOM
    && SYMPRIM_ABI_E_NOLOCK               == SYMPRIM_E_NOLOCK
    && SYMPRIM_ABI_E_AUTH                 == SYMPRIM_E_AUTH
    && SYMPRIM_ABI_E_AUTH + 1             == SYMPRIM_E_COUNT
    && SYMPRIM_ABI_BLAKE2B_MAX            == SYMPRIM_BLAKE2B_MAX
    && SYMPRIM_ABI_BLAKE2B_MAX            == SYMPRIM_BLAKE2B_KEY_MAX
    && SYMPRIM_ABI_BLAKE2B_SALT_BYTES     == SYMPRIM_BLAKE2B_SALT
    && SYMPRIM_ABI_BLAKE2B_PERSONAL_BYTES == SYMPRIM_BLAKE2B_PERSONAL
    && SYMPRIM_ABI_KEY_BYTES              == SYMPRIM_AEAD_KEY
    && SYMPRIM_ABI_NONCE_BYTES            == SYMPRIM_AEAD_NONCE
    && SYMPRIM_ABI_TAG_BYTES              == SYMPRIM_AEAD_TAG) ? 1 : -1];

/* A caller holds the state of a hash as the 28 words symprim_abi.h spells,
 * and the engine uses that room as its own state. Where this does not
 * compile, the engine's state has outgrown the room or asks to be laid more
 * strictly than the room is: make it fit again, since the room is what every
 * consumer was compiled with. How strictly each is laid is measured here and
 * not taken for 8, since there are machines that lay a 64 bit word on a 4
 * byte boundary. */
struct symprim_abi_engine_state_laid { char before; symprim_blake2b_state state; };
struct symprim_abi_caller_state_laid { char before; symprim_abi_blake2b state; };
typedef char symprim_abi_state_holds_the_engines[(
       sizeof(symprim_abi_blake2b) == 28 * sizeof(uint64_t)
    && sizeof(symprim_blake2b_state) <= sizeof(symprim_abi_blake2b)
    && offsetof(struct symprim_abi_engine_state_laid, state)
           <= offsetof(struct symprim_abi_caller_state_laid, state)) ? 1 : -1];

/* Where the seal points when there are no bytes. A caller with nothing to
 * give may give NULL and a length of 0, and no function of the C library is
 * to be handed that. */
static const uint8_t no_bytes[1] = { 0 };

/* ---- a hash --------------------------------------------------------------- */

static int abi_blake2b(void *out, size_t outlen, const void *in, size_t len,
                       const void *key, size_t keylen)
{
    if (!out || (!in && len))
        return SYMPRIM_E_ARGUMENT;
    return symprim_blake2b(out, outlen, in, len, key, keylen);
}

/* The engine's state, in the room a caller holds for it. */
static symprim_blake2b_state *state_in(symprim_abi_blake2b *held)
{
    return (symprim_blake2b_state *)(void *)held;
}

/* Whether a state is one blake2b_init made, as far as what it holds can
 * tell. One that was never made holds whatever was in its memory, and one
 * that was wiped holds zeros: each says a length that no state has. The
 * engine would follow such a length out of the state, so it is not given
 * one. A state that was never made and happens to hold two lengths that
 * could be is not told from one that was. */
static int state_is_made(const symprim_blake2b_state *s)
{
    return s->buflen <= SYMPRIM_BLAKE2B_BLOCK
        && s->outlen >= 1 && s->outlen <= SYMPRIM_BLAKE2B_MAX;
}

static int abi_blake2b_init(symprim_abi_blake2b *state, size_t outlen,
                            const void *key, size_t keylen,
                            const uint8_t *salt, const uint8_t *personal)
{
    return symprim_blake2b_init(state_in(state), outlen, key, keylen, salt, personal);
}

static void abi_blake2b_update(symprim_abi_blake2b *state, const void *in, size_t len)
{
    symprim_blake2b_state *s = state_in(state);

    if (!s || !in || !len || !state_is_made(s))
        return;
    symprim_blake2b_update(s, in, len);
}

static void abi_blake2b_final(symprim_abi_blake2b *state, void *out)
{
    symprim_blake2b_state *s = state_in(state);

    if (!s)
        return;
    if (out && state_is_made(s))
        symprim_blake2b_final(s, out);
    /* All of the room, which the engine's own wipe may fall short of where
     * its state is the smaller of the two. */
    symprim_wipe(state, sizeof *state);
}

/* ---- a password hash ------------------------------------------------------ */

static int abi_argon2id(const symprim_abi_argon2 *in, uint8_t *tag, size_t tag_len)
{
    symprim_argon2_in at;

    if (!in)
        return SYMPRIM_E_ARGUMENT;
    at.memory_kib   = in->memory_kib;
    at.passes       = in->passes;
    at.lanes        = in->lanes;
    at.password     = in->password;
    at.password_len = in->password_len;
    at.salt         = in->salt;
    at.salt_len     = in->salt_len;
    at.secret       = in->secret;
    at.secret_len   = in->secret_len;
    at.data         = in->data;
    at.data_len     = in->data_len;
    return symprim_argon2id(&at, tag, tag_len);
}

/* ---- a seal --------------------------------------------------------------- */

/* What the two halves of the seal ask of their pointers. */
static int sealing_fits(const uint8_t *out, const uint8_t *in, size_t len, const uint8_t *tag,
                        const uint8_t *ad, size_t ad_len,
                        const uint8_t *nonce, const uint8_t *key)
{
    return tag && nonce && key && (!len || (out && in)) && (!ad_len || ad);
}

static int abi_aead_seal(uint8_t *out, uint8_t *tag,
                         const uint8_t *in, size_t len,
                         const uint8_t *ad, size_t ad_len,
                         const uint8_t *nonce, const uint8_t *key)
{
    uint8_t nowhere[1];

    if (!sealing_fits(out, in, len, tag, ad, ad_len, nonce, key))
        return SYMPRIM_E_ARGUMENT;
    return symprim_aead_seal(out ? out : nowhere, tag, in ? in : no_bytes, len,
                             ad ? ad : no_bytes, ad_len, nonce, key);
}

static int abi_aead_open(uint8_t *out,
                         const uint8_t *in, size_t len, const uint8_t *tag,
                         const uint8_t *ad, size_t ad_len,
                         const uint8_t *nonce, const uint8_t *key)
{
    uint8_t nowhere[1];

    if (!sealing_fits(out, in, len, tag, ad, ad_len, nonce, key))
        return SYMPRIM_E_ARGUMENT;
    return symprim_aead_open(out ? out : nowhere, in ? in : no_bytes, len, tag,
                             ad ? ad : no_bytes, ad_len, nonce, key);
}

/* ---- what everything rests on --------------------------------------------- */

static int abi_random_bytes(void *buf, size_t len)
{
    if (!len)
        return SYMPRIM_OK;
    if (!buf)
        return SYMPRIM_E_ARGUMENT;
    return symprim_random(buf, len);
}

static void abi_wipe(void *buf, size_t len)
{
    if (buf)
        symprim_wipe(buf, len);
}

static int abi_equal(const void *a, const void *b, size_t len)
{
    if (!len)
        return 1;
    if (!a || !b)
        return 0;
    return symprim_equal(a, b, len);
}

static int abi_lock_memory(void *buf, size_t len)
{
    if (!len)
        return SYMPRIM_OK;
    if (!buf)
        return SYMPRIM_E_ARGUMENT;
    return symprim_lock_memory(buf, len);
}

static int abi_unlock_memory(void *buf, size_t len)
{
    if (!len)
        return SYMPRIM_OK;
    if (!buf)
        return SYMPRIM_E_ARGUMENT;
    return symprim_unlock_memory(buf, len);
}

/* ---- the table ------------------------------------------------------------ */

/* In the order of the structure, which is the order they were added in and
 * never changes. A new member goes at the end of both. */
static const symprim_abi table = {
    SYMPRIM_ABI_VERSION,
    (uint32_t)sizeof(symprim_abi),
    abi_blake2b,
    abi_blake2b_init,
    abi_blake2b_update,
    abi_blake2b_final,
    abi_argon2id,
    abi_aead_seal,
    abi_aead_open,
    abi_random_bytes,
    abi_wipe,
    abi_equal,
    abi_lock_memory,
    abi_unlock_memory,
    symprim_error_message
};

const symprim_abi *symprim_abi_table(void)
{
    return &table;
}
