#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

/* All that this file knows of Crypt::Symmetric::Primitives. */
#include "symprim_abi.h"

#include <string.h>

static const symprim_abi *SYMPRIM = NULL;

/* The table as a header of an earlier day would have had it: its head, its
 * first four members and no more. What is compiled against this must go on
 * working when the table has grown. */
typedef struct {
    uint32_t abi_version;
    uint32_t size;
    int (*blake2b)(void *out, size_t outlen, const void *in, size_t len,
                   const void *key, size_t keylen);
    int (*blake2b_init)(symprim_abi_blake2b *state, size_t outlen,
                        const void *key, size_t keylen,
                        const uint8_t *salt, const uint8_t *personal);
    void (*blake2b_update)(symprim_abi_blake2b *state, const void *in, size_t len);
    void (*blake2b_final)(symprim_abi_blake2b *state, void *out);
} earlier_abi;

/* The table, asked for as symprim_abi.h says to ask. */
static const void *asked(pTHX_ unsigned long version, unsigned long size)
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Crypt::Symmetric::Primitives;"
        " Crypt::Symmetric::Primitives::_abi_ptr(%lu, %lu)", version, size), TRUE);

    return INT2PTR(const void *, SvUV(at));
}

/* A salt or a personalisation as blake2b_init takes one: all sixteen bytes
 * of it, or NULL where a test gives none. One that a test gives shorter is
 * filled out with zero bytes, as a caller in C has to fill it. */
static const uint8_t *sixteen(pTHX_ SV *given, uint8_t *held)
{
    STRLEN len;
    const char *bytes;

    if (!SvOK(given))
        return NULL;
    bytes = SvPVbyte(given, len);
    if (len > 16)
        croak("this test has no such room");
    memset(held, 0, 16);
    memcpy(held, bytes, len);
    return held;
}

/* What a buffer that was all one byte holds after a call: nothing new, len
 * bytes and nothing after them, or something else. */
static const char *left_in(const uint8_t *buf, size_t room, size_t len, uint8_t was)
{
    size_t i, changed = 0;

    for (i = 0; i < room; i++)
        if (buf[i] != was)
            changed++;
    if (!changed)
        return "untouched";
    for (i = len < room ? len : room; i < room && buf[i] == was; i++)
        ;
    return i == room ? "filled" : "written past its end";
}

static int all_are(const void *bytes, size_t len, uint8_t value)
{
    const uint8_t *p = (const uint8_t *)bytes;
    size_t i;

    for (i = 0; i < len; i++)
        if (p[i] != value)
            return 0;
    return 1;
}

/* For has: the name of a member that a table of some size holds. */
#define NAMED_IF_THERE(member) \
    if (SYMPRIM_ABI_HAS(&shorter, member)) XPUSHs(sv_2mortal(newSVpv(#member, 0)))

/* For misuse: one check, counted, and a line pushed when it went another
 * way. They are here and not in the function because a line that starts at
 * the margin after an empty one ends a function in this kind of file. */
#define HELD(what, got, want) \
    do { \
        int had = (int)(got); \
        made++; \
        if (had != (int)(want)) \
            XPUSHs(sv_2mortal(newSVpvf("%s answered %d and not %d", what, had, (int)(want)))); \
    } while (0)
#define REFUSED(what, call) HELD(what, call, SYMPRIM_ABI_E_ARGUMENT)

MODULE = SymprimConsumer  PACKAGE = SymprimConsumer

PROTOTYPES: DISABLE

BOOT:
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Crypt::Symmetric::Primitives;"
        " Crypt::Symmetric::Primitives::_abi_ptr(%lu, %lu)",
        (unsigned long)SYMPRIM_ABI_VERSION,
        (unsigned long)sizeof(symprim_abi)), TRUE);
    SYMPRIM = INT2PTR(const symprim_abi *, SvUV(at));
}

void
table()
  PPCODE:
    EXTEND(SP, 4);
    mPUSHu(SYMPRIM->abi_version);
    mPUSHu(SYMPRIM->size);
    mPUSHu(SYMPRIM_ABI_VERSION);
    mPUSHu(sizeof(symprim_abi));

void
rooms()
  PPCODE:
    /* What this file's own compiler makes of the header: the room for a
     * hash, a pointer and a length. */
    EXTEND(SP, 3);
    mPUSHu(sizeof(symprim_abi_blake2b));
    mPUSHu(sizeof(void *));
    mPUSHu(sizeof(size_t));

IV
ask(version, size)
    UV version
    UV size
  CODE:
    RETVAL = asked(aTHX_ (unsigned long)version, (unsigned long)size) == (const void *)SYMPRIM;
  OUTPUT:
    RETVAL

void
has(size)
    UV size
  PREINIT:
    symprim_abi shorter;
  PPCODE:
    shorter = *SYMPRIM;
    shorter.size = (uint32_t)size;
    NAMED_IF_THERE(blake2b);
    NAMED_IF_THERE(blake2b_init);
    NAMED_IF_THERE(blake2b_update);
    NAMED_IF_THERE(blake2b_final);
    NAMED_IF_THERE(argon2id);
    NAMED_IF_THERE(aead_seal);
    NAMED_IF_THERE(aead_open);
    NAMED_IF_THERE(random_bytes);
    NAMED_IF_THERE(wipe);
    NAMED_IF_THERE(equal);
    NAMED_IF_THERE(lock_memory);
    NAMED_IF_THERE(unlock_memory);
    NAMED_IF_THERE(error_message);

void
blake2b(data, bytes, key)
    SV *data
    UV bytes
    SV *key
  PREINIT:
    STRLEN len, keylen = 0;
    const char *in, *keyed = NULL;
    uint8_t out[SYMPRIM_ABI_BLAKE2B_MAX + 8];
    int code;
  PPCODE:
    in = SvPVbyte(data, len);
    if (SvOK(key))
        keyed = SvPVbyte(key, keylen);
    memset(out, 0xA5, sizeof out);
    code = (SYMPRIM->blake2b)(out, (size_t)bytes, in, len, keyed, keylen);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? sv_2mortal(newSVpvn((const char *)out, (STRLEN)bytes)) : &PL_sv_undef);
    PUSHs(sv_2mortal(newSVpv(left_in(out, sizeof out, (size_t)bytes, 0xA5), 0)));

void
blake2b_pieces(data, piece, bytes, key, salt, personal)
    SV *data
    UV piece
    UV bytes
    SV *key
    SV *salt
    SV *personal
  PREINIT:
    symprim_abi_blake2b state;
    STRLEN len, keylen = 0, at;
    const char *in, *keyed = NULL;
    const uint8_t *salted, *named;
    uint8_t out[SYMPRIM_ABI_BLAKE2B_MAX + 8], salt_held[16], personal_held[16];
    int code, wiped = 0;
  PPCODE:
    /* The hash of data given in pieces of piece bytes, the last one shorter,
     * through a state that this file holds. */
    if (!piece)
        croak("this test cuts into pieces of a byte or more");
    in = SvPVbyte(data, len);
    if (SvOK(key))
        keyed = SvPVbyte(key, keylen);
    salted = sixteen(aTHX_ salt, salt_held);
    named  = sixteen(aTHX_ personal, personal_held);
    memset(out, 0xA5, sizeof out);
    memset(&state, 0xA5, sizeof state);
    code = (SYMPRIM->blake2b_init)(&state, (size_t)bytes, keyed, keylen, salted, named);
    if (code == SYMPRIM_ABI_OK) {
        for (at = 0; at < len; at += (STRLEN)piece)
            (SYMPRIM->blake2b_update)(&state, in + at, len - at < piece ? len - at : (size_t)piece);
        (SYMPRIM->blake2b_final)(&state, out);
        wiped = all_are(&state, sizeof state, 0);
    }
    EXTEND(SP, 4);
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? sv_2mortal(newSVpvn((const char *)out, (STRLEN)bytes)) : &PL_sv_undef);
    PUSHs(sv_2mortal(newSVpv(left_in(out, sizeof out, (size_t)bytes, 0xA5), 0)));
    PUSHs(sv_2mortal(newSVpv(code == SYMPRIM_ABI_OK ? (wiped ? "wiped" : "not wiped")
                             : all_are(&state, sizeof state, 0xA5) ? "untouched" : "written to", 0)));

void
blake2b_forked(data, cut, bytes)
    SV *data
    UV cut
    UV bytes
  PREINIT:
    symprim_abi_blake2b state, copy;
    STRLEN len;
    const char *in;
    uint8_t so_far[SYMPRIM_ABI_BLAKE2B_MAX], whole[SYMPRIM_ABI_BLAKE2B_MAX];
    int code;
  PPCODE:
    /* A state copied by assignment after cut bytes: the copy is finished,
     * and the first goes on to the end. */
    in = SvPVbyte(data, len);
    if (cut > len || bytes < 1 || bytes > SYMPRIM_ABI_BLAKE2B_MAX)
        croak("this test has no such room");
    code = (SYMPRIM->blake2b_init)(&state, (size_t)bytes, NULL, 0, NULL, NULL);
    (SYMPRIM->blake2b_update)(&state, in, (size_t)cut);
    copy = state;
    (SYMPRIM->blake2b_final)(&copy, so_far);
    (SYMPRIM->blake2b_update)(&state, in + cut, len - (STRLEN)cut);
    (SYMPRIM->blake2b_final)(&state, whole);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)so_far, (STRLEN)bytes)));
    PUSHs(sv_2mortal(newSVpvn((const char *)whole, (STRLEN)bytes)));

void
argon2id(password, salt, secret, data, memory, passes, lanes, bytes)
    SV *password
    SV *salt
    SV *secret
    SV *data
    UV memory
    UV passes
    UV lanes
    UV bytes
  PREINIT:
    symprim_abi_argon2 in;
    STRLEN len;
    uint8_t tag[264];
    int code;
  PPCODE:
    if (bytes > sizeof tag - 8)
        croak("this test has no such room");
    memset(&in, 0, sizeof in);
    in.memory_kib = (uint32_t)memory;
    in.passes     = (uint32_t)passes;
    in.lanes      = (uint32_t)lanes;
    in.password     = (const uint8_t *)SvPVbyte(password, len);
    in.password_len = len;
    in.salt     = (const uint8_t *)SvPVbyte(salt, len);
    in.salt_len = len;
    if (SvOK(secret)) {
        in.secret     = (const uint8_t *)SvPVbyte(secret, len);
        in.secret_len = len;
    }
    if (SvOK(data)) {
        in.data     = (const uint8_t *)SvPVbyte(data, len);
        in.data_len = len;
    }
    memset(tag, 0xA5, sizeof tag);
    code = (SYMPRIM->argon2id)(&in, tag, (size_t)bytes);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? sv_2mortal(newSVpvn((const char *)tag, (STRLEN)bytes)) : &PL_sv_undef);
    PUSHs(sv_2mortal(newSVpv(left_in(tag, sizeof tag, (size_t)bytes, 0xA5), 0)));

void
seal(key, nonce, plain, bound)
    SV *key
    SV *nonce
    SV *plain
    SV *bound
  PREINIT:
    STRLEN keylen, noncelen, len, adlen = 0;
    const uint8_t *k, *n, *in, *ad = NULL;
    SV *made;
    uint8_t *out;
    int code;
  PPCODE:
    k  = (const uint8_t *)SvPVbyte(key, keylen);
    n  = (const uint8_t *)SvPVbyte(nonce, noncelen);
    in = (const uint8_t *)SvPVbyte(plain, len);
    if (SvOK(bound))
        ad = (const uint8_t *)SvPVbyte(bound, adlen);
    if (keylen != SYMPRIM_ABI_KEY_BYTES || noncelen != SYMPRIM_ABI_NONCE_BYTES)
        croak("a key is %d bytes and a nonce %d", SYMPRIM_ABI_KEY_BYTES, SYMPRIM_ABI_NONCE_BYTES);
    made = sv_2mortal(newSV(len + SYMPRIM_ABI_TAG_BYTES + 1));
    SvPOK_only(made);
    out = (uint8_t *)SvPVX(made);
    code = (SYMPRIM->aead_seal)(out, out + len, in, len, ad, adlen, n, k);
    out[len + SYMPRIM_ABI_TAG_BYTES] = '\0';
    SvCUR_set(made, len + SYMPRIM_ABI_TAG_BYTES);
    EXTEND(SP, 2);
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? made : &PL_sv_undef);

void
open_sealed(key, nonce, sealed, bound)
    SV *key
    SV *nonce
    SV *sealed
    SV *bound
  PREINIT:
    STRLEN keylen, noncelen, len, adlen = 0;
    const uint8_t *k, *n, *in, *ad = NULL;
    SV *made;
    uint8_t *out;
    int code, untouched;
  PPCODE:
    k  = (const uint8_t *)SvPVbyte(key, keylen);
    n  = (const uint8_t *)SvPVbyte(nonce, noncelen);
    in = (const uint8_t *)SvPVbyte(sealed, len);
    if (SvOK(bound))
        ad = (const uint8_t *)SvPVbyte(bound, adlen);
    if (keylen != SYMPRIM_ABI_KEY_BYTES || noncelen != SYMPRIM_ABI_NONCE_BYTES || len < SYMPRIM_ABI_TAG_BYTES)
        croak("a key is %d bytes, a nonce %d, and what is sealed has a tag", SYMPRIM_ABI_KEY_BYTES, SYMPRIM_ABI_NONCE_BYTES);
    len -= SYMPRIM_ABI_TAG_BYTES;
    made = sv_2mortal(newSV(len + 1));
    SvPOK_only(made);
    out = (uint8_t *)SvPVX(made);
    memset(out, 0xA5, len);
    code = (SYMPRIM->aead_open)(out, in, len, in + len, ad, adlen, n, k);
    untouched = all_are(out, len, 0xA5);
    out[len] = '\0';
    SvCUR_set(made, len);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? made : &PL_sv_undef);
    mPUSHi(untouched);

void
random_bytes(len)
    UV len
  PREINIT:
    uint8_t drawn[64];
    int code;
  PPCODE:
    if (len > sizeof drawn)
        croak("this test has no such room");
    memset(drawn, 0xA5, sizeof drawn);
    code = (SYMPRIM->random_bytes)(drawn, (size_t)len);
    EXTEND(SP, 2);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)drawn, sizeof drawn)));

SV *
wiped(bytes, len)
    SV *bytes
    UV len
  PREINIT:
    STRLEN had;
    const char *given;
  CODE:
    given = SvPVbyte(bytes, had);
    if (len > had)
        croak("this test has no such room");
    RETVAL = newSVpvn(given, had);
    (SYMPRIM->wipe)(SvPVX(RETVAL), (size_t)len);
  OUTPUT:
    RETVAL

IV
equal(a, b)
    SV *a
    SV *b
  PREINIT:
    STRLEN alen, blen;
    const char *ap, *bp;
  CODE:
    ap = SvPVbyte(a, alen);
    bp = SvPVbyte(b, blen);
    if (alen != blen)
        croak("this test compares two of one length");
    RETVAL = (SYMPRIM->equal)(ap, bp, alen);
  OUTPUT:
    RETVAL

void
locked(len)
    UV len
  PREINIT:
    static uint8_t held[3 * 65536];
    uint8_t *page;
    size_t rest;
    int lock, unlock = -1, lock_inside, unlock_inside = -1;
  PPCODE:
    /* What lock_memory answers for len bytes at the start of a page, what
     * unlock_memory answers where they were locked, the same two for the
     * bytes from one past that start to the same end, and whether every
     * byte is as it was. A multiple of 65536 is the start of a page wherever
     * a page is no longer than that, and the byte after it starts no page
     * anywhere, so the two runs lie in the same pages and a system can
     * only answer alike for both. */
    if (len > 65536)
        croak("this test has no such room");
    memset(held, 0x5A, sizeof held);
    page = held + (65536 - PTR2UV(held) % 65536) % 65536;
    rest = len > 1 ? (size_t)len - 1 : (size_t)len;
    lock = (SYMPRIM->lock_memory)(page, (size_t)len);
    if (lock == SYMPRIM_ABI_OK)
        unlock = (SYMPRIM->unlock_memory)(page, (size_t)len);
    lock_inside = (SYMPRIM->lock_memory)(page + 1, rest);
    if (lock_inside == SYMPRIM_ABI_OK)
        unlock_inside = (SYMPRIM->unlock_memory)(page + 1, rest);
    EXTEND(SP, 5);
    mPUSHi(lock);
    mPUSHi(unlock);
    mPUSHi(lock_inside);
    mPUSHi(unlock_inside);
    mPUSHi(all_are(held, sizeof held, 0x5A));

const char *
error_message(code)
    IV code
  CODE:
    RETVAL = (SYMPRIM->error_message)((int)code);
  OUTPUT:
    RETVAL

void
earlier(data, bytes)
    SV *data
    UV bytes
  PREINIT:
    const earlier_abi *table;
    symprim_abi_blake2b state;
    STRLEN len;
    const char *in;
    uint8_t whole[SYMPRIM_ABI_BLAKE2B_MAX], pieces[SYMPRIM_ABI_BLAKE2B_MAX];
    int code;
  PPCODE:
    /* Asked for by the size this file declares, which is less than the
     * table has, and called through that declaration alone. */
    if (bytes < 1 || bytes > SYMPRIM_ABI_BLAKE2B_MAX)
        croak("this test has no such room");
    table = (const earlier_abi *)asked(aTHX_ SYMPRIM_ABI_VERSION, (unsigned long)sizeof(earlier_abi));
    in = SvPVbyte(data, len);
    memset(pieces, 0, sizeof pieces);
    code = (table->blake2b)(whole, (size_t)bytes, in, len, NULL, 0);
    if (code == SYMPRIM_ABI_OK)
        code = (table->blake2b_init)(&state, (size_t)bytes, NULL, 0, NULL, NULL);
    if (code == SYMPRIM_ABI_OK) {
        (table->blake2b_update)(&state, in, len / 2);
        (table->blake2b_update)(&state, in + len / 2, len - len / 2);
        (table->blake2b_final)(&state, pieces);
    }
    EXTEND(SP, 4);
    mPUSHu(sizeof(earlier_abi));
    mPUSHi(code);
    PUSHs(code == SYMPRIM_ABI_OK ? sv_2mortal(newSVpvn((const char *)whole, (STRLEN)bytes)) : &PL_sv_undef);
    PUSHs(code == SYMPRIM_ABI_OK ? sv_2mortal(newSVpvn((const char *)pieces, (STRLEN)bytes)) : &PL_sv_undef);

void
misuse()
  PREINIT:
    symprim_abi_blake2b state, copy, kept;
    symprim_abi_argon2 in;
    uint8_t hash[SYMPRIM_ABI_BLAKE2B_MAX], want[SYMPRIM_ABI_BLAKE2B_MAX];
    uint8_t key[SYMPRIM_ABI_KEY_BYTES], nonce[SYMPRIM_ABI_NONCE_BYTES], tag[SYMPRIM_ABI_TAG_BYTES];
    uint8_t byte[8], longer[SYMPRIM_ABI_BLAKE2B_MAX + 1];
    int made = 0;
  PPCODE:
    /* What no value from Perl can spell: a NULL where bytes are needed, a
     * state that was never made, a length out of range. Each must be
     * refused as the header says and none may be followed. Pushes the
     * number of checks made, then a line for each that went another way. */
    XPUSHs(&PL_sv_undef);
    memset(hash, 'h', sizeof hash);
    memset(key, 'k', sizeof key);
    memset(nonce, 'n', sizeof nonce);
    memset(byte, 'b', sizeof byte);
    memset(longer, 'l', sizeof longer);

    REFUSED("blake2b with nowhere to write", (SYMPRIM->blake2b)(NULL, 32, byte, 8, NULL, 0));
    REFUSED("blake2b with no bytes where one is promised", (SYMPRIM->blake2b)(hash, 32, NULL, 1, NULL, 0));
    REFUSED("blake2b with no key where one is promised", (SYMPRIM->blake2b)(hash, 32, byte, 8, NULL, 1));
    REFUSED("blake2b asked for no bytes", (SYMPRIM->blake2b)(hash, 0, byte, 8, NULL, 0));
    REFUSED("blake2b asked for 65 bytes", (SYMPRIM->blake2b)(hash, 65, byte, 8, NULL, 0));
    REFUSED("blake2b with a key of 65 bytes", (SYMPRIM->blake2b)(hash, 32, byte, 8, longer, 65));
    HELD("blake2b refusing six times, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
    HELD("blake2b with no bytes and none promised", (SYMPRIM->blake2b)(hash, 32, NULL, 0, NULL, 0), SYMPRIM_ABI_OK);
    (SYMPRIM->blake2b)(want, 32, byte, 0, NULL, 0);
    HELD("which is the hash of no bytes", memcmp(hash, want, 32) == 0, 1);

    memset(&state, 0xA5, sizeof state);
    REFUSED("blake2b_init with no state", (SYMPRIM->blake2b_init)(NULL, 32, NULL, 0, NULL, NULL));
    REFUSED("blake2b_init asked for no bytes", (SYMPRIM->blake2b_init)(&state, 0, NULL, 0, NULL, NULL));
    REFUSED("blake2b_init asked for 65 bytes", (SYMPRIM->blake2b_init)(&state, 65, NULL, 0, NULL, NULL));
    REFUSED("blake2b_init with a key of 65 bytes", (SYMPRIM->blake2b_init)(&state, 32, longer, 65, NULL, NULL));
    REFUSED("blake2b_init with no key where one is promised", (SYMPRIM->blake2b_init)(&state, 32, NULL, 1, NULL, NULL));
    HELD("blake2b_init refusing five times, and the state", all_are(&state, sizeof state, 0xA5), 1);

    kept = state;
    memset(hash, 'h', sizeof hash);
    (SYMPRIM->blake2b_update)(&state, byte, 8);
    HELD("blake2b_update of a state that was refused, and the state", memcmp(&state, &kept, sizeof state) == 0, 1);
    (SYMPRIM->blake2b_final)(&state, hash);
    HELD("blake2b_final of a state that was refused, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
    HELD("blake2b_final of a state that was refused, and the state", all_are(&state, sizeof state, 0), 1);
    (SYMPRIM->blake2b_update)(&state, byte, 8);
    (SYMPRIM->blake2b_final)(&state, hash);
    HELD("blake2b_final of a state used once already, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
    if (sizeof(size_t) == 8 && sizeof state == 224) {
        /* A state that says it gives 65 bytes, which no state that was made
         * says. Where a length is 64 bits wide the last word of a state is
         * the length it gives and the word before it the bytes it holds:
         * that is the engine's own business, and this check looks at it
         * only to forge what a caller's memory might happen to hold. */
        memset(&state, 0, sizeof state);
        state.opaque[27] = 65;
        kept = state;
        (SYMPRIM->blake2b_update)(&state, byte, 8);
        HELD("blake2b_update of a state that says it gives 65 bytes, and the state", memcmp(&state, &kept, sizeof state) == 0, 1);
        (SYMPRIM->blake2b_final)(&state, hash);
        HELD("blake2b_final of it, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
        HELD("blake2b_final of it, and the state", all_are(&state, sizeof state, 0), 1);
    }

    HELD("blake2b_init", (SYMPRIM->blake2b_init)(&state, 32, NULL, 0, NULL, NULL), SYMPRIM_ABI_OK);
    (SYMPRIM->blake2b_update)(NULL, byte, 8);
    (SYMPRIM->blake2b_update)(&state, byte, 4);
    (SYMPRIM->blake2b_update)(&state, NULL, 4);
    (SYMPRIM->blake2b_update)(&state, NULL, 0);
    (SYMPRIM->blake2b_update)(&state, byte + 4, 0);
    (SYMPRIM->blake2b_final)(NULL, hash);
    copy = state;
    (SYMPRIM->blake2b_final)(&copy, NULL);
    HELD("blake2b_final with nowhere to write, and what the others were to fill", all_are(hash, sizeof hash, 'h'), 1);
    HELD("blake2b_final with nowhere to write, and the state", all_are(&copy, sizeof copy, 0), 1);
    (SYMPRIM->blake2b_final)(&state, hash);
    (SYMPRIM->blake2b)(want, 32, byte, 4, NULL, 0);
    HELD("a hash that was given no state and no bytes along the way", memcmp(hash, want, 32) == 0, 1);
    memset(hash, 'h', sizeof hash);

    memset(&in, 0, sizeof in);
    in.memory_kib   = 8;
    in.passes       = 1;
    in.lanes        = 1;
    in.password     = byte;
    in.password_len = 8;
    in.salt         = byte;
    in.salt_len     = 8;
    REFUSED("argon2id with nothing", (SYMPRIM->argon2id)(NULL, hash, 32));
    REFUSED("argon2id with nowhere to write", (SYMPRIM->argon2id)(&in, NULL, 32));
    in.salt = NULL;
    REFUSED("argon2id with no salt", (SYMPRIM->argon2id)(&in, hash, 32));
    in.salt = byte;
    in.password = NULL;
    REFUSED("argon2id with no password where one is promised", (SYMPRIM->argon2id)(&in, hash, 32));
    in.password = byte;
    in.secret_len = 1;
    REFUSED("argon2id with no secret where one is promised", (SYMPRIM->argon2id)(&in, hash, 32));
    in.secret_len = 0;
    in.data_len = 1;
    REFUSED("argon2id with no data where some is promised", (SYMPRIM->argon2id)(&in, hash, 32));
    in.data_len = 0;
    HELD("argon2id refusing six times, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
    in.lanes = 16777216;
    REFUSED("argon2id with more lanes than there can be", (SYMPRIM->argon2id)(&in, hash, 32));
    in.lanes = 1;
    if (sizeof(size_t) > 4) {
        /* Lengths that 32 bits do not hold, which only a length of 64 bits
         * can say. Not one of them is followed: each is refused first. */
        size_t past = (size_t)1 << (4 * sizeof(size_t));
        REFUSED("argon2id asked for a tag of 2**32 bytes", (SYMPRIM->argon2id)(&in, hash, past));
        in.salt_len = past;
        REFUSED("argon2id with a salt of 2**32 bytes", (SYMPRIM->argon2id)(&in, hash, 32));
        in.salt_len = 8;
        in.password_len = past;
        REFUSED("argon2id with a password of 2**32 bytes", (SYMPRIM->argon2id)(&in, hash, 32));
        in.password_len = 8;
        in.secret = byte;
        in.secret_len = past;
        REFUSED("argon2id with a secret of 2**32 bytes", (SYMPRIM->argon2id)(&in, hash, 32));
        in.secret = NULL;
        in.secret_len = 0;
        in.data = byte;
        in.data_len = past;
        REFUSED("argon2id with data of 2**32 bytes", (SYMPRIM->argon2id)(&in, hash, 32));
        in.data = NULL;
        in.data_len = 0;
    }
    HELD("argon2id refusing those lengths, and what it was to fill", all_are(hash, sizeof hash, 'h'), 1);
    in.password = NULL;
    in.password_len = 0;
    HELD("argon2id with no password and none promised", (SYMPRIM->argon2id)(&in, hash, 32), SYMPRIM_ABI_OK);
    memset(hash, 'h', sizeof hash);

    REFUSED("aead_seal with no key", (SYMPRIM->aead_seal)(byte, tag, byte, 8, NULL, 0, nonce, NULL));
    REFUSED("aead_seal with no nonce", (SYMPRIM->aead_seal)(byte, tag, byte, 8, NULL, 0, NULL, key));
    REFUSED("aead_seal with nowhere for the tag", (SYMPRIM->aead_seal)(byte, NULL, byte, 8, NULL, 0, nonce, key));
    REFUSED("aead_seal with nowhere to write", (SYMPRIM->aead_seal)(NULL, tag, byte, 8, NULL, 0, nonce, key));
    REFUSED("aead_seal with no bytes where one is promised", (SYMPRIM->aead_seal)(byte, tag, NULL, 8, NULL, 0, nonce, key));
    REFUSED("aead_seal with no data where some is promised", (SYMPRIM->aead_seal)(byte, tag, byte, 8, NULL, 1, nonce, key));
    HELD("aead_seal refusing six times, and what it was to fill", all_are(byte, sizeof byte, 'b'), 1);
    HELD("aead_seal with no bytes and none promised", (SYMPRIM->aead_seal)(NULL, tag, NULL, 0, NULL, 0, nonce, key), SYMPRIM_ABI_OK);
    HELD("aead_open of that", (SYMPRIM->aead_open)(NULL, NULL, 0, tag, NULL, 0, nonce, key), SYMPRIM_ABI_OK);
    tag[0] ^= 1;
    HELD("aead_open of that with a bit of its tag changed", (SYMPRIM->aead_open)(NULL, NULL, 0, tag, NULL, 0, nonce, key), SYMPRIM_ABI_E_AUTH);
    REFUSED("aead_open with no key", (SYMPRIM->aead_open)(byte, byte, 8, tag, NULL, 0, nonce, NULL));
    REFUSED("aead_open with no nonce", (SYMPRIM->aead_open)(byte, byte, 8, tag, NULL, 0, NULL, key));
    REFUSED("aead_open with no tag", (SYMPRIM->aead_open)(byte, byte, 8, NULL, NULL, 0, nonce, key));
    REFUSED("aead_open with nowhere to write", (SYMPRIM->aead_open)(NULL, byte, 8, tag, NULL, 0, nonce, key));
    REFUSED("aead_open with no bytes where one is promised", (SYMPRIM->aead_open)(byte, NULL, 8, tag, NULL, 0, nonce, key));
    REFUSED("aead_open with no data where some is promised", (SYMPRIM->aead_open)(byte, byte, 8, tag, NULL, 1, nonce, key));
    HELD("aead_open refusing six times, and what it was to fill", all_are(byte, sizeof byte, 'b'), 1);
    if (sizeof(size_t) > 4) {
        /* Lengths no nonce can carry, which only a size_t of 64 bits holds:
         * the first one that is too long, one well past it, and the longest
         * there are, which a count of blocks that added 63 before it
         * divided took for less than a block. Each is refused before a byte
         * is read or written. */
        size_t too_long = (size_t)1 << (4 * sizeof(size_t) + 8);
        size_t one_more = (size_t)0xFFFFFFFFUL * 64 + 1;
        REFUSED("aead_seal of one byte more than a nonce carries", (SYMPRIM->aead_seal)(byte, tag, byte, one_more, NULL, 0, nonce, key));
        REFUSED("aead_open of one byte more than a nonce carries", (SYMPRIM->aead_open)(byte, byte, one_more, tag, NULL, 0, nonce, key));
        REFUSED("aead_seal of more than a nonce carries", (SYMPRIM->aead_seal)(byte, tag, byte, too_long, NULL, 0, nonce, key));
        REFUSED("aead_open of more than a nonce carries", (SYMPRIM->aead_open)(byte, byte, too_long, tag, NULL, 0, nonce, key));
        REFUSED("aead_seal of the longest length there is", (SYMPRIM->aead_seal)(byte, tag, byte, (size_t)-1, NULL, 0, nonce, key));
        REFUSED("aead_open of the longest length there is", (SYMPRIM->aead_open)(byte, byte, (size_t)-1, tag, NULL, 0, nonce, key));
        REFUSED("aead_seal of 62 bytes less than that", (SYMPRIM->aead_seal)(byte, tag, byte, (size_t)-1 - 62, NULL, 0, nonce, key));
        REFUSED("aead_open of 62 bytes less than that", (SYMPRIM->aead_open)(byte, byte, (size_t)-1 - 62, tag, NULL, 0, nonce, key));
        HELD("eight lengths refused, and what they were to fill", all_are(byte, sizeof byte, 'b'), 1);
    }

    REFUSED("random_bytes with nowhere to write", (SYMPRIM->random_bytes)(NULL, 1));
    HELD("random_bytes asked for none", (SYMPRIM->random_bytes)(NULL, 0), SYMPRIM_ABI_OK);
    (SYMPRIM->wipe)(NULL, 8);
    (SYMPRIM->wipe)(byte, 0);
    HELD("wipe of no bytes leaves what was there", byte[0], 'b');
    HELD("equal with nothing on the left", (SYMPRIM->equal)(NULL, byte, 8), 0);
    HELD("equal with nothing on the right", (SYMPRIM->equal)(byte, NULL, 8), 0);
    HELD("equal over no bytes", (SYMPRIM->equal)(NULL, NULL, 0), 1);
    REFUSED("lock_memory with nothing to lock", (SYMPRIM->lock_memory)(NULL, 8));
    REFUSED("unlock_memory with nothing to let go", (SYMPRIM->unlock_memory)(NULL, 8));
    HELD("lock_memory of no bytes", (SYMPRIM->lock_memory)(byte, 0), SYMPRIM_ABI_OK);
    HELD("lock_memory of no bytes at nowhere", (SYMPRIM->lock_memory)(NULL, 0), SYMPRIM_ABI_OK);
    HELD("unlock_memory of no bytes", (SYMPRIM->unlock_memory)(byte, 0), SYMPRIM_ABI_OK);
    HELD("unlock_memory of no bytes at nowhere", (SYMPRIM->unlock_memory)(NULL, 0), SYMPRIM_ABI_OK);
    HELD("lock_memory of more bytes than there are", (SYMPRIM->lock_memory)(byte, ~(size_t)0), SYMPRIM_ABI_E_NOLOCK);
    HELD("unlock_memory of more bytes than there are", (SYMPRIM->unlock_memory)(byte, ~(size_t)0), SYMPRIM_ABI_E_NOLOCK);
    HELD("error_message for a number under every one", (SYMPRIM->error_message)(-1) != NULL, 1);
    HELD("error_message for a number past every one", (SYMPRIM->error_message)(100000) != NULL, 1);
    ST(0) = sv_2mortal(newSViv(made));
