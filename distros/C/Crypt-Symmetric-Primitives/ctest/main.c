/* The engine built and run with no perl: `make ctest`. */
#if !defined(_WIN32) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE 1
#endif

#include "symprim/symprim.h"
#include "symprim/abi.h"
#include "symprim/argon2id.h"
#include "symprim/blake2b.h"
#include "symprim/random.h"
#include "symprim/wipe.h"
#include "symprim/xchacha20poly1305.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failed = 0;
static int ran    = 0;

static void check(int ok, const char *name)
{
    ran++;
    if (!ok)
        failed++;
    printf("%s %d - %s\n", ok ? "ok" : "not ok", ran, name);
    /* Now, so that a check that dies of a guard page leaves the lines before
     * it in a log that is a file or a pipe. */
    fflush(stdout);
}

static int fail_after = -1;

static void *counting_malloc(size_t size)
{
    if (fail_after == 0)
        return NULL;
    if (fail_after > 0)
        fail_after--;
    return malloc(size);
}

static const char abc_hex[] =
    "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"
    "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923";
static const char empty_hex[] =
    "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419"
    "d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce";

static int is_hex(const unsigned char *bytes, size_t len, const char *hex)
{
    static const char digits[] = "0123456789abcdef";
    size_t i;

    for (i = 0; i < len; i++)
        if (digits[bytes[i] >> 4] != hex[2 * i] || digits[bytes[i] & 15] != hex[2 * i + 1])
            return 0;
    return hex[2 * len] == 0;
}

static void blake2b_checks(void)
{
    unsigned char message[300], whole[64], out[64], longer[200];
    symprim_blake2b_state s;
    size_t cut, i;
    int same = 1;

    check(symprim_blake2b(out, 64, "abc", 3, NULL, 0) == SYMPRIM_OK
          && is_hex(out, 64, abc_hex), "blake2b of abc is the RFC 7693 vector");
    check(symprim_blake2b(out, 64, "", 0, NULL, 0) == SYMPRIM_OK
          && is_hex(out, 64, empty_hex), "blake2b of nothing");

    for (i = 0; i < sizeof message; i++)
        message[i] = (unsigned char)(i * 131 + 7);
    symprim_blake2b(whole, 64, message, sizeof message, NULL, 0);
    for (cut = 0; cut <= sizeof message; cut++) {
        symprim_blake2b_init(&s, 64, NULL, 0, NULL, NULL);
        symprim_blake2b_update(&s, message, cut);
        symprim_blake2b_update(&s, message + cut, sizeof message - cut);
        symprim_blake2b_final(&s, out);
        same &= symprim_equal(out, whole, 64);
    }
    check(same, "every split into two updates gives one digest");
    for (i = 0, same = 1; i < sizeof s; i++)
        same &= ((unsigned char *)&s)[i] == 0;
    check(same, "final wipes the state");

    check(symprim_blake2b(out, 0, "", 0, NULL, 0) == SYMPRIM_E_ARGUMENT, "no output is refused");
    check(symprim_blake2b(out, 65, "", 0, NULL, 0) == SYMPRIM_E_ARGUMENT, "65 bytes out is refused");
    check(symprim_blake2b(out, 64, "", 0, message, 65) == SYMPRIM_E_ARGUMENT, "a 65 byte key is refused");
    check(symprim_blake2b(out, 64, "", 0, NULL, 1) == SYMPRIM_E_ARGUMENT, "a key length with no key is refused");
    check(symprim_blake2b_long(longer, 0, "", 0) == SYMPRIM_E_ARGUMENT, "a long hash of no bytes is refused");

    memset(longer, 0xA5, sizeof longer);
    check(symprim_blake2b_long(longer, 150, "abc", 3) == SYMPRIM_OK, "a long hash of 150 bytes");
    for (i = 150, same = 1; i < sizeof longer; i++)
        same &= longer[i] == 0xA5;
    check(same, "a long hash writes no further than asked");
}

static int live = 0;
static int dirty = 0;
static size_t live_size = 0;

static void *live_malloc(size_t size)
{
    void *p = counting_malloc(size);
    if (p) {
        live++;
        live_size = size;
    }
    return p;
}

/* One allocation at a time is all this follows: enough for Argon2. */
static void live_free(void *p)
{
    size_t i;

    for (i = 0; i < live_size; i++)
        dirty |= ((unsigned char *)p)[i];
    live--;
    free(p);
}

static void argon2id_checks(void)
{
    static const char rfc_hex[] =
        "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659";
    symprim_allocator hooked = { live_malloc, realloc, live_free };
    unsigned char password[32], salt[16], secret[8], data[12], tag[40];
    symprim_argon2_in in, bad;
    size_t i;
    int same;

    memset(password, 1, sizeof password);
    memset(salt, 2, sizeof salt);
    memset(secret, 3, sizeof secret);
    memset(data, 4, sizeof data);
    memset(&in, 0, sizeof in);
    in.memory_kib = 32; in.passes = 3; in.lanes = 4;
    in.password = password; in.password_len = sizeof password;
    in.salt = salt;         in.salt_len = sizeof salt;
    in.secret = secret;     in.secret_len = sizeof secret;
    in.data = data;         in.data_len = sizeof data;

    memset(tag, 0xA5, sizeof tag);
    check(symprim_argon2id(&in, tag, 32) == SYMPRIM_OK && is_hex(tag, 32, rfc_hex),
          "argon2id gives the RFC 9106 vector");
    for (i = 32, same = 1; i < sizeof tag; i++)
        same &= tag[i] == 0xA5;
    check(same, "argon2id writes no further than the tag");

    symprim_set_allocator(&hooked);
    fail_after = -1; live = 0;
    check(symprim_argon2id(&in, tag, 32) == SYMPRIM_OK && live == 0, "argon2id frees its memory");
    check(live_size == 32 * 1024 && dirty == 0, "and wipes all of it first");
    fail_after = 0;
    memset(tag, 0xA5, 32);
    check(symprim_argon2id(&in, tag, 32) == SYMPRIM_E_MEMORY && live == 0, "argon2id reports memory it cannot get");
    for (i = 0, same = 1; i < 32; i++)
        same &= tag[i] == 0xA5;
    check(same, "and writes no tag then");
    fail_after = -1;
    symprim_set_allocator(NULL);

    bad = in; bad.salt_len = 7;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "a 7 byte salt is refused");
    bad = in; bad.memory_kib = 31;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "under 8 KiB a lane is refused");
    bad = in; bad.passes = 0;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "no passes is refused");
    bad = in; bad.lanes = 0;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "no lanes is refused");
    bad = in; bad.lanes = 0x1000000; bad.memory_kib = 0xFFFFFFFF;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "2**24 lanes is refused");
    check(symprim_argon2id(&in, tag, 3) == SYMPRIM_E_ARGUMENT, "a 3 byte tag is refused");
    bad = in; bad.password = NULL;
    check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_ARGUMENT, "a length with no password is refused");
    check(symprim_argon2id(NULL, tag, 32) == SYMPRIM_E_ARGUMENT, "no input is refused");
    if (sizeof(size_t) == 4) {
        bad = in; bad.memory_kib = 0xFFFFFFF0; bad.lanes = 1;
        check(symprim_argon2id(&bad, tag, 32) == SYMPRIM_E_MEMORY, "more than the address space is a memory error");
    }
}

static void aead_checks(void)
{
    static const char plain[] =
        "Ladies and Gentlemen of the class of '99: If I could offer you "
        "only one tip for the future, sunscreen would be it.";
    static const char ietf_hex[] =
        "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6"
        "3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36"
        "92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc"
        "3ff4def08e4b7a9de576d26586cec64b6116";
    static const char x_hex[] =
        "bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb"
        "731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b452"
        "2f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff9"
        "21f9664c97637da9768812f615c68b13b52e";
    static const unsigned char ad[12] = { 0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7 };
    static const unsigned char n12[12] = { 7, 0, 0, 0, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47 };
    unsigned char key[32], n24[24], box[114], out[114], tag[16], bad[16];
    size_t len = sizeof plain - 1, i;
    int same, refused;

    for (i = 0; i < 32; i++) key[i] = (unsigned char)(0x80 + i);
    for (i = 0; i < 24; i++) n24[i] = (unsigned char)(0x40 + i);

    check(symprim_chacha20poly1305_seal(box, tag, (const unsigned char *)plain, len, ad, 12, n12, key) == SYMPRIM_OK
          && is_hex(box, len, ietf_hex) && is_hex(tag, 16, "1ae10b594f09e26a7e902ecbd0600691"),
          "the RFC 8439 AEAD vector");
    check(symprim_chacha20poly1305_open(out, box, len, tag, ad, 12, n12, key) == SYMPRIM_OK
          && memcmp(out, plain, len) == 0, "and it opens");

    check(symprim_aead_seal(box, tag, (const unsigned char *)plain, len, ad, 12, n24, key) == SYMPRIM_OK
          && is_hex(box, len, x_hex) && is_hex(tag, 16, "c0875924c1c7987947deafd8780acf49"),
          "the XChaCha20-Poly1305 draft vector");
    check(symprim_aead_open(out, box, len, tag, ad, 12, n24, key) == SYMPRIM_OK
          && memcmp(out, plain, len) == 0, "and it opens");

    for (i = 0, refused = 1, same = 1; i < 16 * 8; i++) {
        memcpy(bad, tag, 16);
        bad[i / 8] ^= (unsigned char)(1 << (i % 8));
        memset(out, 0xA5, sizeof out);
        refused &= symprim_aead_open(out, box, len, bad, ad, 12, n24, key) == SYMPRIM_E_AUTH;
        same &= out[0] == 0xA5 && out[len / 2] == 0xA5 && out[len - 1] == 0xA5;
    }
    check(refused, "every bit of the tag flipped is refused");
    check(same, "and a refusal writes no plaintext");

    box[40] ^= 1;
    memset(out, 0xA5, sizeof out);
    check(symprim_aead_open(out, box, len, tag, ad, 12, n24, key) == SYMPRIM_E_AUTH && out[40] == 0xA5,
          "a changed ciphertext is refused and nothing is written");
    box[40] ^= 1;
    check(symprim_aead_open(out, box, len, tag, ad, 11, n24, key) == SYMPRIM_E_AUTH, "shorter data is refused");

    memcpy(out, plain, len);
    symprim_aead_seal(out, bad, out, len, ad, 12, n24, key);
    check(memcmp(out, box, len) == 0 && memcmp(bad, tag, 16) == 0, "sealing in place gives the same bytes");
    check(symprim_aead_open(out, out, len, tag, ad, 12, n24, key) == SYMPRIM_OK
          && memcmp(out, plain, len) == 0, "and opening in place gives the plaintext back");

    check(symprim_aead_seal(out, tag, out, 0, NULL, 0, n24, key) == SYMPRIM_OK
          && symprim_aead_open(out, out, 0, tag, NULL, 0, n24, key) == SYMPRIM_OK, "nothing at all seals and opens");
    check(symprim_chacha20(out, out, 65, key, n12, 0xFFFFFFFFu) == SYMPRIM_E_ARGUMENT,
          "a counter that would wrap is refused");
}

static int refusing_random(void *buf, size_t len)
{
    (void)buf;
    (void)len;
    return SYMPRIM_E_RANDOM;
}

static int all_are(const unsigned char *bytes, size_t len, unsigned char value)
{
    size_t i;

    for (i = 0; i < len; i++)
        if (bytes[i] != value)
            return 0;
    return 1;
}

/* ---- the table another extension is given -------------------------------- */

/* The members as a stranger calls them, with nothing of perl in between: so
 * that the sanitizers see every buffer at its exact size and every refusal.
 * t/60-abi.t holds the same members against the Perl functions. */
static void abi_checks(void)
{
    const symprim_abi *t = symprim_abi_table();
    symprim_allocator starved = { counting_malloc, realloc, free };
    symprim_abi shorter;
    symprim_abi_blake2b state, copy, kept;
    symprim_blake2b_state engine_state;
    symprim_abi_argon2 in;
    symprim_argon2_in direct;
    unsigned char message[600], hash[64], want_hash[64], key[32], nonce[24], tag[16], want_tag[16];
    unsigned char salt[16], personal[16];
    unsigned char sealed[20], want_sealed[20], opened[20], drawn[64], more[64];
    size_t piece, at, too_long, i;
    int code, same;

    /* The table itself. */
    check(t != NULL && t == symprim_abi_table() && SYMPRIM_ABI_VERSION == 1
          && t->abi_version == SYMPRIM_ABI_VERSION && t->size == sizeof(symprim_abi)
          && sizeof(symprim_abi) == 8 + 13 * sizeof t->wipe
          && offsetof(symprim_abi, blake2b) == 8
          && offsetof(symprim_abi, error_message) == 8 + 12 * sizeof t->wipe,
          "the table is one table at version 1: two numbers and thirteen pointers, with nothing between them");
    check(t->blake2b && t->blake2b_init && t->blake2b_update && t->blake2b_final && t->argon2id
          && t->aead_seal && t->aead_open && t->random_bytes && t->wipe && t->equal
          && t->lock_memory && t->unlock_memory && t->error_message,
          "and each of the thirteen is there");
    shorter = *t;
    shorter.size = (uint32_t)offsetof(symprim_abi, argon2id);
    check(SYMPRIM_ABI_HAS(t, error_message) && SYMPRIM_ABI_HAS(&shorter, blake2b_final)
          && !SYMPRIM_ABI_HAS(&shorter, argon2id) && !SYMPRIM_ABI_HAS(&shorter, error_message),
          "a shorter table has the members that end inside it and no other");
    shorter.size = (uint32_t)offsetof(symprim_abi, argon2id) + (uint32_t)sizeof t->wipe - 1;
    check(!SYMPRIM_ABI_HAS(&shorter, argon2id), "nor one that ends a byte past it");
    check(sizeof(symprim_abi_blake2b) == 224 && sizeof state.opaque[0] == 8
          && sizeof(symprim_blake2b_state) == 208 + 2 * sizeof(size_t)
          && sizeof(symprim_blake2b_state) <= sizeof(symprim_abi_blake2b),
          "the room a caller holds for a hash is 28 words of 64 bits, and the engine's state fits in it");
    printf("# a hash state: the engine's %lu bytes in the %lu a caller holds\n",
           (unsigned long)sizeof(symprim_blake2b_state), (unsigned long)sizeof(symprim_abi_blake2b));

    /* A hash. */
    memset(key, 'k', sizeof key);
    memset(nonce, 'n', sizeof nonce);
    for (i = 0; i < sizeof message; i++)
        message[i] = (unsigned char)(i * 131 + 7);
    for (i = 0; i < 16; i++) {
        salt[i]     = (unsigned char)(0x30 + i);
        personal[i] = (unsigned char)(0x50 + i);
    }
    symprim_blake2b(want_hash, 32, "abc", 3, key, 32);
    code = (t->blake2b)(hash, 32, "abc", 3, key, 32);
    same = memcmp(hash, want_hash, 32) == 0;
    symprim_blake2b(want_hash, 64, "", 0, NULL, 0);
    code |= (t->blake2b)(hash, 64, NULL, 0, NULL, 0);
    same &= memcmp(hash, want_hash, 64) == 0;
    check(code == SYMPRIM_ABI_OK && same, "blake2b gives the engine's hash, keyed and of no bytes given as nothing");
    memset(hash, 0xA5, sizeof hash);
    check((t->blake2b)(NULL, 32, "abc", 3, NULL, 0) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b)(hash, 32, NULL, 3, NULL, 0) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b)(hash, 32, "abc", 3, NULL, 1) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b)(hash, 0, "abc", 3, NULL, 0) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b)(hash, 65, "abc", 3, NULL, 0) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b)(hash, 32, "abc", 3, message, 65) == SYMPRIM_ABI_E_ARGUMENT
          && all_are(hash, 64, 0xA5),
          "a NULL and a length out of range are refused, with nothing written");

    /* A hash in pieces. */
    symprim_blake2b_init(&engine_state, 48, key, 32, salt, personal);
    symprim_blake2b_update(&engine_state, message, sizeof message);
    symprim_blake2b_final(&engine_state, want_hash);
    for (piece = 1, code = 0, same = 1; piece <= 257; piece++) {
        code |= (t->blake2b_init)(&state, 48, key, 32, salt, personal);
        for (at = 0; at < sizeof message; at += piece)
            (t->blake2b_update)(&state, message + at, sizeof message - at < piece ? sizeof message - at : piece);
        memset(hash, 0xA5, sizeof hash);
        (t->blake2b_final)(&state, hash);
        same &= memcmp(hash, want_hash, 48) == 0 && all_are(hash + 48, 16, 0xA5);
    }
    check(code == SYMPRIM_ABI_OK && same,
          "600 bytes in pieces of every length from 1 to 257, under a key, a salt and a personalisation, give the engine's hash of the whole and no byte more");
    symprim_blake2b(want_hash, 64, message, sizeof message, NULL, 0);
    code = (t->blake2b_init)(&state, 64, NULL, 0, NULL, NULL);
    (t->blake2b_update)(&state, message, 1);
    (t->blake2b_update)(&state, message + 1, 0);
    (t->blake2b_update)(&state, NULL, 0);
    (t->blake2b_update)(&state, message + 1, sizeof message - 1);
    (t->blake2b_final)(&state, hash);
    check(code == SYMPRIM_ABI_OK && memcmp(hash, want_hash, 64) == 0,
          "with no key, no salt and no personalisation it is blake2b itself, and a piece of no bytes adds nothing");
    check(all_are((const unsigned char *)&state, sizeof state, 0), "blake2b_final leaves the whole of the state wiped");
    memset(hash, 0xA5, sizeof hash);
    (t->blake2b_update)(&state, message, 100);
    same = all_are((const unsigned char *)&state, sizeof state, 0);
    (t->blake2b_final)(&state, hash);
    check(same && all_are(hash, 64, 0xA5) && all_are((const unsigned char *)&state, sizeof state, 0),
          "a state is used once: after that it takes nothing and gives nothing");
    code = (t->blake2b_init)(&state, 32, key, 32, NULL, NULL);
    (t->blake2b_update)(&state, message, 200);
    copy = state;
    (t->blake2b_final)(&copy, hash);
    symprim_blake2b(want_hash, 32, message, 200, key, 32);
    same = memcmp(hash, want_hash, 32) == 0;
    (t->blake2b_update)(&state, message + 200, 400);
    (t->blake2b_final)(&state, hash);
    symprim_blake2b(want_hash, 32, message, 600, key, 32);
    check(code == SYMPRIM_ABI_OK && same && memcmp(hash, want_hash, 32) == 0,
          "a state copied by assignment gives the hash so far, and the first goes on to the hash of the whole");
    memset(&state, 0xA5, sizeof state);
    check((t->blake2b_init)(NULL, 32, NULL, 0, NULL, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b_init)(&state, 0, NULL, 0, NULL, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b_init)(&state, 65, NULL, 0, NULL, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b_init)(&state, 32, message, 65, NULL, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->blake2b_init)(&state, 32, NULL, 1, NULL, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && all_are((const unsigned char *)&state, sizeof state, 0xA5),
          "blake2b_init refuses no state, a length out of range and a key promised and not given, and writes nothing to the state");
    kept = state;
    memset(hash, 0xA5, sizeof hash);
    (t->blake2b_update)(&state, message, 300);
    same = memcmp(&state, &kept, sizeof state) == 0;
    (t->blake2b_final)(&state, hash);
    check(same && all_are(hash, 64, 0xA5) && all_are((const unsigned char *)&state, sizeof state, 0),
          "a state that blake2b_init refused is not followed: nothing is added to it, nothing is written from it, and it is wiped");
    code = (t->blake2b_init)(&state, 64, NULL, 0, NULL, NULL);
    (t->blake2b_update)(NULL, message, 10);
    (t->blake2b_update)(&state, message, 10);
    (t->blake2b_update)(&state, NULL, 10);
    (t->blake2b_final)(NULL, hash);
    copy = state;
    memset(hash, 0xA5, sizeof hash);
    (t->blake2b_final)(&copy, NULL);
    same = all_are(hash, 64, 0xA5) && all_are((const unsigned char *)&copy, sizeof copy, 0);
    (t->blake2b_final)(&state, hash);
    symprim_blake2b(want_hash, 64, message, 10, NULL, 0);
    check(code == SYMPRIM_ABI_OK && same && memcmp(hash, want_hash, 64) == 0,
          "no state, and no bytes where some are promised, add nothing, and nowhere to write wipes the state and writes nothing");

    /* A password hash. */
    memset(&in, 0, sizeof in);
    in.memory_kib   = 16;
    in.passes       = 2;
    in.lanes        = 1;
    in.password     = (const uint8_t *)"the password";
    in.password_len = 12;
    in.salt         = (const uint8_t *)"saltsalt";
    in.salt_len     = 8;
    in.secret       = key;
    in.secret_len   = 32;
    in.data         = nonce;
    in.data_len     = 24;
    memset(&direct, 0, sizeof direct);
    direct.memory_kib   = in.memory_kib;
    direct.passes       = in.passes;
    direct.lanes        = in.lanes;
    direct.password     = in.password;
    direct.password_len = in.password_len;
    direct.salt         = in.salt;
    direct.salt_len     = in.salt_len;
    direct.secret       = in.secret;
    direct.secret_len   = in.secret_len;
    direct.data         = in.data;
    direct.data_len     = in.data_len;
    symprim_argon2id(&direct, want_hash, 48);
    code = (t->argon2id)(&in, hash, 48);
    same = memcmp(hash, want_hash, 48) == 0;
    in.passes = 1;
    code |= (t->argon2id)(&in, hash, 48);
    check(code == SYMPRIM_ABI_OK && same && memcmp(hash, want_hash, 48) != 0,
          "argon2id gives the engine's tag for a password, a salt, a secret, data and a cost, and another for another cost");
    memset(hash, 0xA5, sizeof hash);
    in.salt_len = 7;
    same = (t->argon2id)(NULL, hash, 48) == SYMPRIM_ABI_E_ARGUMENT
        && (t->argon2id)(&in, hash, 48) == SYMPRIM_ABI_E_ARGUMENT;
    in.salt_len = 8;
    same &= (t->argon2id)(&in, NULL, 48) == SYMPRIM_ABI_E_ARGUMENT
         && (t->argon2id)(&in, hash, 3) == SYMPRIM_ABI_E_ARGUMENT;
    symprim_set_allocator(&starved);
    fail_after = 0;
    code = (t->argon2id)(&in, hash, 48);
    fail_after = -1;
    symprim_set_allocator(NULL);
    check(same && code == SYMPRIM_ABI_E_MEMORY && all_are(hash, 64, 0xA5),
          "nothing to derive from, a salt of seven bytes, nowhere to write and a tag of three bytes are refused, memory that cannot be had is told, and none of them writes");

    /* A seal. */
    for (i = 0; i < sizeof drawn; i++)
        drawn[i] = (unsigned char)(i * 5 + 1);
    symprim_aead_seal(want_sealed, want_tag, drawn, 20, drawn + 30, 9, nonce, key);
    code = (t->aead_seal)(sealed, tag, drawn, 20, drawn + 30, 9, nonce, key);
    same = memcmp(sealed, want_sealed, 20) == 0 && memcmp(tag, want_tag, 16) == 0;
    code |= (t->aead_open)(opened, sealed, 20, tag, drawn + 30, 9, nonce, key);
    check(code == SYMPRIM_ABI_OK && same && memcmp(opened, drawn, 20) == 0,
          "aead_seal gives the engine's sealed bytes and tag, and aead_open gives back what was sealed");
    memset(opened, 0xA5, sizeof opened);
    tag[15] ^= 0x80;
    code = (t->aead_open)(opened, sealed, 20, tag, drawn + 30, 9, nonce, key);
    tag[15] ^= 0x80;
    same = (t->aead_open)(opened, sealed, 20, tag, drawn + 30, 8, nonce, key);
    check(code == SYMPRIM_ABI_E_AUTH && same == SYMPRIM_ABI_E_AUTH && all_are(opened, 20, 0xA5),
          "a tag with a bit changed, and data a byte shorter, do not open, and nothing is written");
    symprim_aead_seal(want_sealed, want_tag, drawn, 0, drawn, 0, nonce, key);
    code = (t->aead_seal)(NULL, tag, NULL, 0, NULL, 0, nonce, key);
    check(code == SYMPRIM_ABI_OK && memcmp(tag, want_tag, 16) == 0
          && (t->aead_open)(NULL, NULL, 0, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_OK,
          "no bytes, given as nothing, are sealed to the engine's tag and open");
    check((t->aead_seal)(sealed, tag, drawn, 20, NULL, 0, nonce, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_seal)(sealed, tag, drawn, 20, NULL, 0, NULL, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_seal)(sealed, NULL, drawn, 20, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_seal)(NULL, tag, drawn, 20, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_seal)(sealed, tag, NULL, 20, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_seal)(sealed, tag, drawn, 20, NULL, 1, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(opened, sealed, 20, tag, NULL, 0, nonce, NULL) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(opened, sealed, 20, tag, NULL, 0, NULL, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(opened, sealed, 20, NULL, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(NULL, sealed, 20, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(opened, NULL, 20, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
          && (t->aead_open)(opened, sealed, 20, tag, NULL, 1, nonce, key) == SYMPRIM_ABI_E_ARGUMENT,
          "and a NULL key, nonce, tag, or bytes that were promised, is refused by both");
    if (sizeof(size_t) > 4) {
        /* A length no buffer here has: it must be refused before it is used. */
        too_long = (size_t)1 << (4 * sizeof(size_t) + 8);
        memset(tag, 0xA5, sizeof tag);
        memset(sealed, 0xA5, sizeof sealed);
        memset(opened, 0xA5, sizeof opened);
        check((t->aead_seal)(sealed, tag, drawn, too_long, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && (t->aead_open)(opened, sealed, too_long, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && all_are(tag, 16, 0xA5) && all_are(sealed, 20, 0xA5) && all_are(opened, 20, 0xA5),
              "a message too long for one nonce is refused by both before a byte of it is read or written");
        /* The longest lengths there are. A count of blocks that added 63
         * before it divided took each of these for less than a block. */
        check((t->aead_seal)(sealed, tag, drawn, (size_t)-1, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && (t->aead_open)(opened, sealed, (size_t)-1, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && (t->aead_seal)(sealed, tag, drawn, (size_t)-1 - 62, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && (t->aead_open)(opened, sealed, (size_t)-1 - 62, tag, NULL, 0, nonce, key) == SYMPRIM_ABI_E_ARGUMENT
              && symprim_chacha20(opened, sealed, (size_t)-1, key, nonce, 0) == SYMPRIM_E_ARGUMENT
              && symprim_chacha20(opened, sealed, (size_t)-1 - 62, key, nonce, 0) == SYMPRIM_E_ARGUMENT
              && all_are(tag, 16, 0xA5) && all_are(sealed, 20, 0xA5) && all_are(opened, 20, 0xA5),
              "and so is each of the longest lengths there are, none of them taken for less than a block");
    }

    /* What everything rests on. */
    memset(drawn, 0xA5, sizeof drawn);
    memset(more, 0xA5, sizeof more);
    code = (t->random_bytes)(drawn, 48) | (t->random_bytes)(more, 48);
    check(code == SYMPRIM_ABI_OK && memcmp(drawn, more, 48) != 0 && !all_are(drawn, 48, 0xA5)
          && all_are(drawn + 48, 16, 0xA5) && all_are(more + 48, 16, 0xA5),
          "random_bytes draws as many bytes as it was asked for, and others the next time");
    symprim_set_random(refusing_random);
    memset(drawn, 0xA5, sizeof drawn);
    check((t->random_bytes)(drawn, 8) == SYMPRIM_ABI_E_RANDOM && all_are(drawn, 64, 0xA5)
          && (t->random_bytes)(drawn, 0) == SYMPRIM_ABI_OK && (t->random_bytes)(NULL, 0) == SYMPRIM_ABI_OK
          && (t->random_bytes)(NULL, 8) == SYMPRIM_ABI_E_ARGUMENT,
          "a source that gives nothing is told, none can always be had, and nowhere to write is refused");
    symprim_set_random(NULL);
    (t->wipe)(drawn, 40);
    (t->wipe)(NULL, 40);
    (t->wipe)(drawn + 40, 0);
    check(all_are(drawn, 40, 0) && all_are(drawn + 40, 24, 0xA5), "wipe leaves zero bytes, as many as it was asked for");
    memcpy(more, drawn, sizeof more);
    more[63] ^= 1;
    same = (t->equal)(drawn, more, 63) == 1 && (t->equal)(drawn, more, 64) == 0;
    more[63] ^= 1;
    more[0] ^= 0x80;
    check(same && (t->equal)(drawn, more, 64) == 0 && (t->equal)(drawn + 1, more + 1, 63) == 1
          && (t->equal)(NULL, more, 8) == 0 && (t->equal)(drawn, NULL, 8) == 0 && (t->equal)(NULL, NULL, 0) == 1,
          "equal says yes of the same bytes and of none, and no of a last byte, of a first, and of nothing");
    memcpy(more, drawn, sizeof more);
    code = symprim_lock_memory(drawn, sizeof drawn);
    if (code == SYMPRIM_OK)
        symprim_unlock_memory(drawn, sizeof drawn);
    same = (t->lock_memory)(drawn, sizeof drawn);
    check(same == code && (same == SYMPRIM_ABI_OK || same == SYMPRIM_ABI_E_NOLOCK)
          && (same != SYMPRIM_ABI_OK || (t->unlock_memory)(drawn, sizeof drawn) == SYMPRIM_ABI_OK)
          && memcmp(drawn, more, sizeof drawn) == 0,
          "lock_memory answers as the engine does, yes or no, what it locked is let go, and the bytes are as they were");
    check((t->lock_memory)(drawn, 0) == SYMPRIM_ABI_OK && (t->lock_memory)(NULL, 0) == SYMPRIM_ABI_OK
          && (t->unlock_memory)(drawn, 0) == SYMPRIM_ABI_OK && (t->unlock_memory)(NULL, 0) == SYMPRIM_ABI_OK
          && (t->lock_memory)(NULL, 8) == SYMPRIM_ABI_E_ARGUMENT
          && (t->unlock_memory)(NULL, 8) == SYMPRIM_ABI_E_ARGUMENT,
          "no bytes can always be locked and let go, and nowhere is refused by both");
    for (code = 0, same = 1; code < SYMPRIM_E_COUNT; code++)
        same &= (t->error_message)(code) == symprim_error_message(code);
    check(same && strcmp((t->error_message)(-1), "unknown error") == 0
          && strcmp((t->error_message)(SYMPRIM_E_COUNT), "unknown error") == 0,
          "error_message has the engine's words for every answer, and words for a number that is none");
}

int main(void)
{
    unsigned char a[320], b[320];
    symprim_allocator hooked = { counting_malloc, realloc, free };
    size_t i;
    int code, tail;
    void *p;

    for (code = -1; code <= SYMPRIM_E_COUNT; code++)
        check(symprim_error_message(code) != NULL
              && symprim_error_message(code)[0] != '\0', "error has a message");
    check(strcmp(symprim_error_message(SYMPRIM_E_COUNT), "unknown error") == 0,
          "a code past the table is unknown");

    memset(a, 0xA5, sizeof a);
    check(symprim_random(a, sizeof a) == SYMPRIM_OK, "random succeeds");
    tail = 0;
    for (i = 256; i < sizeof a; i++)
        tail += a[i] != 0xA5;
    check(tail > 32, "random fills past byte 256");
    check(symprim_random(a, 0) == SYMPRIM_OK, "random of nothing succeeds");
    check(symprim_random(b, sizeof b) == SYMPRIM_OK, "random again");
    check(!symprim_equal(a, b, sizeof a), "two fills differ");
    printf("# random source: %s\n", symprim_random_source());
    symprim_set_random(refusing_random);
    check(symprim_random(b, sizeof b) == SYMPRIM_E_RANDOM, "a replaced source is used");
    symprim_set_random(NULL);
    check(symprim_random(b, sizeof b) == SYMPRIM_OK, "the system source is back");

    memcpy(b, a, sizeof a);
    check(symprim_equal(a, b, sizeof a) == 1, "equal buffers are equal");
    b[0] ^= 1;
    check(symprim_equal(a, b, sizeof a) == 0, "a first byte differs");
    b[0] ^= 1;
    b[sizeof b - 1] ^= 0x80;
    check(symprim_equal(a, b, sizeof a) == 0, "a last byte differs");
    check(symprim_equal(a, b, 0) == 1, "nothing equals nothing");

    symprim_wipe(a, sizeof a);
    tail = 0;
    for (i = 0; i < sizeof a; i++)
        tail |= a[i];
    check(tail == 0, "wipe leaves zeros");
    symprim_wipe(NULL, 0);

    code = symprim_lock_memory(a, sizeof a);
    check(code == SYMPRIM_OK || code == SYMPRIM_E_NOLOCK, "lock answers");
    if (code == SYMPRIM_OK)
        check(symprim_unlock_memory(a, sizeof a) == SYMPRIM_OK, "unlock");
    printf("# memory lock: %s\n", code == SYMPRIM_OK ? "yes" : "no");

    symprim_set_allocator(&hooked);
    fail_after = 1;
    p = symprim_malloc(16);
    check(p != NULL, "hooked allocator gives memory");
    symprim_free(p);
    check(symprim_malloc(16) == NULL, "hooked allocator fails when told to");
    symprim_set_allocator(NULL);
    p = symprim_malloc(16);
    check(p != NULL, "the default allocator is back");
    symprim_free(p);
    symprim_free(NULL);

    blake2b_checks();
    argon2id_checks();
    aead_checks();
    abi_checks();

    printf("1..%d\n", ran);
    return failed ? 1 : 0;
}
