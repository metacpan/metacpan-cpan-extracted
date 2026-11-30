/* symprim_abi.h - Crypt::Symmetric::Primitives from C: a hash, a password
 * hash and a seal, called from another extension with no Perl call between.
 *
 * This is the only header of Crypt::Symmetric::Primitives that is installed,
 * and it stands alone: it needs <stddef.h> and <stdint.h> and nothing of
 * perl's.
 *
 * ---- WHAT IT IS ---------------------------------------------------------
 *
 * One table of function pointers, symprim_abi, that lives in
 * Crypt::Symmetric::Primitives' own shared object. Nothing is linked: a
 * consumer names no symbol of Crypt::Symmetric::Primitives and each of the
 * two builds, installs and upgrades by itself. A consumer finds this header
 * through ExtUtils::Depends,
 *
 *     my $pkg = ExtUtils::Depends->new('My::Module', 'Crypt::Symmetric::Primitives');
 *     WriteMakefile(..., $pkg->get_makefile_vars);
 *
 * and asks for the table once, when it loads.
 *
 * ---- ASKING FOR THE TABLE -----------------------------------------------
 *
 *     static const symprim_abi *SYMPRIM = NULL;
 *
 *     BOOT:
 *     {
 *         SV *at = eval_pv(Perl_form(aTHX_
 *             "require Crypt::Symmetric::Primitives;"
 *             " Crypt::Symmetric::Primitives::_abi_ptr(%lu, %lu)",
 *             (unsigned long)SYMPRIM_ABI_VERSION,
 *             (unsigned long)sizeof(symprim_abi)), TRUE);
 *         SYMPRIM = INT2PTR(const symprim_abi *, SvUV(at));
 *     }
 *
 * The two numbers are the version this header has and the size the table
 * has in it. Crypt::Symmetric::Primitives croaks, naming its own number
 * beside the one asked, when its table is of an earlier version or is
 * shorter. Any later table is given: a consumer never asks for a version to
 * be equal, since the table only ever grows at its end.
 *
 * With TRUE the consumer does not load where Crypt::Symmetric::Primitives is
 * missing or too old, and says why. A consumer that would sooner go without
 * passes 0 there and looks at ERRSV before it uses what came back.
 *
 * ---- WHERE THE TABLE IS REFUSED -----------------------------------------
 *
 * Perl is given every function of an extension before its BOOT block runs.
 * So where the load croaks, those functions are still there for a program
 * that caught the croak, and SYMPRIM is still NULL. A function that calls
 * through the table must not follow it then. Either each one tests it,
 *
 *     if (!SYMPRIM)
 *         croak("My::Module did not load");
 *
 * or SYMPRIM is set, before the table is asked for, to a table of the
 * consumer's own whose every member croaks, and then nothing need test.
 *
 * ---- CALLING IT ---------------------------------------------------------
 *
 * A consumer written for this version that can use a member of a later one
 * asks for this version and tests for the member with SYMPRIM_ABI_HAS.
 *
 * Calls are written (SYMPRIM->blake2b)(out, 32, in, len, NULL, 0). The
 * brackets keep a member's name from being read as a macro of the same
 * name, which XSUB.h makes of a number of ordinary names on some perls.
 *
 * ---- WHAT EVERY MEMBER PROMISES -----------------------------------------
 *
 * None takes an interpreter and none calls Perl. None keeps a pointer after
 * it returns and none frees one: every buffer is the caller's, before and
 * after. A NULL where bytes are needed is refused and is never followed.
 * Nothing is printed. None allocates but argon2id, which gives back all it
 * took before it returns.
 *
 * A member that MAKES something answers SYMPRIM_ABI_OK, which is 0, or one
 * of the SYMPRIM_ABI_E numbers, and has then written nothing to what it was
 * to fill.
 *
 * equal ANSWERS A QUESTION: 1 or 0 and nothing else, so that it can stand in
 * an if.
 *
 * wipe, blake2b_update and blake2b_final answer nothing. They cannot refuse,
 * and what each does when it is given what it cannot use is in its own
 * words below.
 *
 * No member keeps anything between one call and the next. What a hash that
 * is given its input in pieces has to remember is in the state its caller
 * holds. */
#ifndef SYMPRIM_ABI_H
#define SYMPRIM_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* One more for every release that adds a member. */
#define SYMPRIM_ABI_VERSION 1

/* The answers. The numbers are fixed. */
#define SYMPRIM_ABI_OK          0
#define SYMPRIM_ABI_E_ARGUMENT  1   /* the caller's mistake: a NULL where bytes are needed, a length out of range */
#define SYMPRIM_ABI_E_MEMORY    2   /* the machine's: argon2id could not have its memory */
#define SYMPRIM_ABI_E_RANDOM    3   /* the machine's: the system gave no random bytes */
#define SYMPRIM_ABI_E_NOLOCK    4   /* the machine's: memory could not be locked */
#define SYMPRIM_ABI_E_AUTH      5   /* a tag did not match */

#define SYMPRIM_ABI_BLAKE2B_MAX            64   /* the longest hash, and the longest key */
#define SYMPRIM_ABI_BLAKE2B_SALT_BYTES     16   /* a salt, where one is given */
#define SYMPRIM_ABI_BLAKE2B_PERSONAL_BYTES 16   /* a personalisation, where one is given */
#define SYMPRIM_ABI_KEY_BYTES              32   /* a key of the seal */
#define SYMPRIM_ABI_NONCE_BYTES            24
#define SYMPRIM_ABI_TAG_BYTES              16

/* The state of a hash that is given its input in pieces. The caller holds
 * it, on its stack or in a structure of its own, and nothing in it is the
 * caller's to read or to set: blake2b_init makes it, and blake2b_update and
 * blake2b_final use it. It is 28 words of 64 bits for as long as version 1
 * is answered.
 *
 * It may be copied by assignment, and the copy goes on from where the first
 * stood: that is how the hash so far is had while the first goes on taking
 * input.
 *
 * A state holds what was hashed into it, a key among it, until
 * blake2b_final wipes it. One that is given up before then is the caller's
 * to wipe. */
typedef struct {
    uint64_t opaque[28];
} symprim_abi_blake2b;

/* What Argon2id is given. secret and data may be NULL with a length of 0. */
typedef struct {
    uint32_t       memory_kib;
    uint32_t       passes;
    uint32_t       lanes;
    const uint8_t *password;
    size_t         password_len;
    const uint8_t *salt;
    size_t         salt_len;
    const uint8_t *secret;
    size_t         secret_len;
    const uint8_t *data;
    size_t         data_len;
} symprim_abi_argon2;

/* The table. It grows at its end and nowhere else: a member is never
 * removed, moved or given another meaning, and no structure above is ever
 * changed. */
typedef struct symprim_abi {
    uint32_t abi_version;   /* SYMPRIM_ABI_VERSION as Crypt::Symmetric::Primitives was built */
    uint32_t size;          /* sizeof(symprim_abi) as Crypt::Symmetric::Primitives was built */

    /* ---- version 1 ------------------------------------------------------ */

    /* BLAKE2b as RFC 7693: outlen bytes, 1 to 64, of in, under a key of 0 to
     * 64 bytes. SYMPRIM_ABI_E_ARGUMENT for a length outside those, a NULL
     * out, a NULL in with len above 0, and a NULL key with keylen above 0. */
    int (*blake2b)(void *out, size_t outlen, const void *in, size_t len,
                   const void *key, size_t keylen);

    /* Begins a hash in a state the caller holds: for input that comes in
     * pieces, or for a salt or a personalisation. outlen and the key are as
     * blake2b takes them. salt is SYMPRIM_ABI_BLAKE2B_SALT_BYTES and
     * personal SYMPRIM_ABI_BLAKE2B_PERSONAL_BYTES, every one of which is
     * read, and either may be NULL for zero bytes.
     * SYMPRIM_ABI_E_ARGUMENT for a NULL state and for what blake2b refuses,
     * AND THE STATE IS THEN NOT ONE TO USE. */
    int (*blake2b_init)(symprim_abi_blake2b *state, size_t outlen,
                        const void *key, size_t keylen,
                        const uint8_t *salt, const uint8_t *personal);

    /* Adds len bytes of in. How the input is cut into calls makes no
     * difference to the hash. Nothing is added for a NULL state, for a NULL
     * in with len above 0, or to a state that blake2b_init did not make,
     * where that can be told from what it holds. */
    void (*blake2b_update)(symprim_abi_blake2b *state, const void *in, size_t len);

    /* Writes to out the outlen bytes asked for at blake2b_init, and wipes
     * the state. A state is used once: after this it holds nothing, takes
     * nothing and gives nothing. Nothing is written for a NULL out, or from
     * a state that blake2b_init did not make where that can be told, and
     * the state is wiped all the same. For a NULL state nothing is done. */
    void (*blake2b_final)(symprim_abi_blake2b *state, void *out);

    /* Argon2id version 1.3 as RFC 9106: tag_len bytes into tag.
     * SYMPRIM_ABI_E_ARGUMENT for a NULL, and for a cost or a length the RFC
     * does not allow: a salt under 8 bytes, a tag under 4, less than 8 KiB
     * of memory a lane, no passes, no lanes or more than 16777215 of them.
     * SYMPRIM_ABI_E_MEMORY when the memory cannot be had. Lanes are computed
     * in turn, and the tag is the one a threaded run gives.
     *
     * THE COST IS NOT BOUNDED HERE. It is an instruction to allocate, and a
     * cost that came from outside is the caller's to bound first. */
    int (*argon2id)(const symprim_abi_argon2 *in, uint8_t *tag, size_t tag_len);

    /* XChaCha20-Poly1305: len bytes of in sealed into out, and the
     * SYMPRIM_ABI_TAG_BYTES that prove them into tag. ad is bound into the
     * tag and is not sealed. out may be in. key is SYMPRIM_ABI_KEY_BYTES and
     * nonce SYMPRIM_ABI_NONCE_BYTES. SYMPRIM_ABI_E_ARGUMENT for a NULL key,
     * nonce or tag, a NULL out or in with len above 0, a NULL ad with ad_len
     * above 0, and a message too long for one nonce.
     *
     * A KEY AND A NONCE MUST NEVER SEAL TWO MESSAGES: the second gives away
     * both. Nothing here makes a nonce. random_bytes does. */
    int (*aead_seal)(uint8_t *out, uint8_t *tag,
                     const uint8_t *in, size_t len,
                     const uint8_t *ad, size_t ad_len,
                     const uint8_t *nonce, const uint8_t *key);

    /* The other way. SYMPRIM_ABI_E_AUTH when the tag does not match, and out
     * is then not touched: the tag is checked before a byte is decrypted.
     * Otherwise as aead_seal. */
    int (*aead_open)(uint8_t *out,
                     const uint8_t *in, size_t len, const uint8_t *tag,
                     const uint8_t *ad, size_t ad_len,
                     const uint8_t *nonce, const uint8_t *key);

    /* len bytes from the system. SYMPRIM_ABI_E_RANDOM when it gives none:
     * there is no weaker source behind it. SYMPRIM_ABI_E_ARGUMENT for a NULL
     * with len above 0. A len of 0 is SYMPRIM_ABI_OK. */
    int (*random_bytes)(void *buf, size_t len);

    /* Zero bytes that the compiler cannot leave out. Nothing for a NULL. */
    void (*wipe)(void *buf, size_t len);

    /* 1 when the two are the same over len bytes, in time that does not
     * turn on where they differ. Otherwise 0, and 0 for a NULL with len
     * above 0. */
    int (*equal)(const void *a, const void *b, size_t len);

    /* Asks the system to keep len bytes at buf out of its swap, for a key
     * that is held a while. SYMPRIM_ABI_OK, or SYMPRIM_ABI_E_NOLOCK where
     * the system will not or cannot: a caller carries on without the lock,
     * and says so where that matters. SYMPRIM_ABI_E_ARGUMENT for a NULL with
     * len above 0. A len of 0 is SYMPRIM_ABI_OK. A system locks whole pages,
     * so what shares a page with buf is locked with it. */
    int (*lock_memory)(void *buf, size_t len);

    /* Lets them go again, and answers as lock_memory does. It does not wipe
     * them: wipe does. A system lets go the whole of every page it is given
     * a part of, whatever else on that page had been locked. */
    int (*unlock_memory)(void *buf, size_t len);

    /* Words for any answer above, and words of its own for any other
     * number. Never NULL. Not the caller's to free or to change. */
    const char *(*error_message)(int code);
} symprim_abi;

/* Whether a table has a member: for one added after the version a consumer
 * asked for. It is arithmetic on size and reads nothing past it. */
#define SYMPRIM_ABI_HAS(table, member) \
    ((table)->size >= offsetof(symprim_abi, member) + sizeof((table)->member))

#ifdef __cplusplus
}
#endif

#endif
