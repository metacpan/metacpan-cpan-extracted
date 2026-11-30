#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

/* All that this file knows of Picture::Lock. */
#include "piclock_abi.h"

#include <errno.h>
#include <string.h>

static const piclock_abi *PICLOCK = NULL;

/* The table as a header of an earlier day would have had it: its head, its
 * first four members and no more. What is compiled against this must go on
 * working when the table has grown. */
typedef struct {
    uint32_t abi_version;
    uint32_t size;
    int (*picture_bytes)(const void *bytes, size_t len,
                         uint8_t *hash, uint32_t *width, uint32_t *height);
    int (*picture_file)(const char *path,
                        uint8_t *hash, uint32_t *width, uint32_t *height);
    int (*password_generate)(const piclock_abi_offer *offer, const uint32_t *radius,
                             const piclock_abi_cost *cost,
                             char *out, size_t room, size_t *len);
    int (*password_validate)(const char *stored, size_t stored_len,
                             const piclock_abi_offer *offer, int *why);
} earlier_abi;

/* The table, asked for as piclock_abi.h says to ask. */
static const void *asked(pTHX_ unsigned long version, unsigned long size)
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Picture::Lock; Picture::Lock::_abi_ptr(%lu, %lu)", version, size), TRUE);

    return INT2PTR(const void *, SvUV(at));
}

#define CLICKS_ROOM 48

typedef struct {
    piclock_abi_offer offer;
    piclock_abi_click held[CLICKS_ROOM];
} offered;

/* An offer out of what a test hands over: clicks as a list of pairs are
 * given as numbers, and anything else as text. */
static void offer_from(pTHX_ offered *o, SV *hash, UV width, UV height, SV *clicks)
{
    STRLEN len;
    AV *list, *pair;
    I32 i, count;

    memset(o, 0, sizeof *o);
    o->offer.image_hash = (const uint8_t *)SvPVbyte(hash, len);
    if (len != PICLOCK_ABI_HASH_BYTES)
        croak("a hash is %d bytes", PICLOCK_ABI_HASH_BYTES);
    o->offer.width  = (uint32_t)width;
    o->offer.height = (uint32_t)height;
    if (SvROK(clicks) && SvTYPE(SvRV(clicks)) == SVt_PVAV) {
        list  = (AV *)SvRV(clicks);
        count = (I32)av_len(list) + 1;
        if (count > CLICKS_ROOM)
            croak("this test holds %d clicks at most", CLICKS_ROOM);
        for (i = 0; i < count; i++) {
            pair = (AV *)SvRV(*av_fetch(list, i, 0));
            o->held[i].x = (int64_t)SvIV(*av_fetch(pair, 0, 0));
            o->held[i].y = (int64_t)SvIV(*av_fetch(pair, 1, 0));
        }
        o->offer.clicks = o->held;
        o->offer.count  = (size_t)count;
    } else {
        o->offer.text     = SvPVbyte(clicks, len);
        o->offer.text_len = len;
    }
}

/* What a buffer that was all one byte holds after a call: nothing new, a
 * string of len bytes ended with a zero byte and nothing after it, or
 * something else. */
static const char *left_in(const char *buf, size_t room, size_t len, char was)
{
    size_t i, changed = 0;

    for (i = 0; i < room; i++)
        if (buf[i] != was)
            changed++;
    if (!changed)
        return "untouched";
    if (len < room && buf[len] == '\0') {
        for (i = len + 1; i < room && buf[i] == was; i++)
            ;
        if (i == room)
            return "ended";
    }
    return "written past its end";
}

/* For has: the name of a member that a table of some size holds. */
#define NAMED_IF_THERE(member) \
    if (PICLOCK_ABI_HAS(&shorter, member)) XPUSHs(sv_2mortal(newSVpv(#member, 0)))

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
#define REFUSED(what, call) HELD(what, call, PICLOCK_ABI_E_ARGUMENT)
#define ANSWERED_NO(what, call) \
    do { \
        why = -1; \
        HELD(what, call, 0); \
        HELD(what " and why", why, PICLOCK_ABI_E_ARGUMENT); \
    } while (0)
#define EACH_WAY(what, change) \
    do { \
        bad = good; \
        change; \
        REFUSED("password_generate with " what, (PICLOCK->password_generate)(&bad, NULL, &cost, out, sizeof out, &len)); \
        REFUSED("password_rehash with " what, (PICLOCK->password_rehash)(clicks, 5, &bad, &cost, out, sizeof out, &len)); \
        ANSWERED_NO("password_validate with " what, (PICLOCK->password_validate)(clicks, 5, &bad, &why)); \
        if (bad.text) { \
            bad.text     = spaced; \
            bad.text_len = sizeof spaced - 1; \
            REFUSED("password_generate with text that is not clicks and " what, \
                    (PICLOCK->password_generate)(&bad, NULL, &cost, out, sizeof out, &len)); \
        } \
    } while (0)

MODULE = PiclockConsumer  PACKAGE = PiclockConsumer

PROTOTYPES: DISABLE

BOOT:
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Picture::Lock; Picture::Lock::_abi_ptr(%lu, %lu)",
        (unsigned long)PICLOCK_ABI_VERSION,
        (unsigned long)sizeof(piclock_abi)), TRUE);
    PICLOCK = INT2PTR(const piclock_abi *, SvUV(at));
}

void
table()
  PPCODE:
    EXTEND(SP, 4);
    mPUSHu(PICLOCK->abi_version);
    mPUSHu(PICLOCK->size);
    mPUSHu(PICLOCK_ABI_VERSION);
    mPUSHu(sizeof(piclock_abi));

IV
ask(version, size)
    UV version
    UV size
  CODE:
    RETVAL = asked(aTHX_ (unsigned long)version, (unsigned long)size) == (const void *)PICLOCK;
  OUTPUT:
    RETVAL

void
has(size)
    UV size
  PREINIT:
    piclock_abi shorter;
  PPCODE:
    shorter = *PICLOCK;
    shorter.size = (uint32_t)size;
    NAMED_IF_THERE(picture_bytes);
    NAMED_IF_THERE(picture_file);
    NAMED_IF_THERE(password_generate);
    NAMED_IF_THERE(password_validate);
    NAMED_IF_THERE(password_needs_rehash);
    NAMED_IF_THERE(password_rehash);
    NAMED_IF_THERE(password_dummy);
    NAMED_IF_THERE(error_message);

void
picture_bytes(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    const char *given;
    uint8_t hash[PICLOCK_ABI_HASH_BYTES];
    uint32_t width = 77, height = 77;
    int code;
  PPCODE:
    given = SvPVbyte(bytes, len);
    memset(hash, 0xA5, sizeof hash);
    code = (PICLOCK->picture_bytes)(given, len, hash, &width, &height);
    EXTEND(SP, 4);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)hash, sizeof hash)));
    mPUSHu(width);
    mPUSHu(height);

void
picture_file(path)
    const char *path
  PREINIT:
    uint8_t hash[PICLOCK_ABI_HASH_BYTES];
    uint32_t width = 77, height = 77;
    int code, why;
  PPCODE:
    memset(hash, 0xA5, sizeof hash);
    errno = 0;
    code = (PICLOCK->picture_file)(path, hash, &width, &height);
    why = errno;
    EXTEND(SP, 5);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)hash, sizeof hash)));
    mPUSHu(width);
    mPUSHu(height);
    mPUSHi(why);

void
generate(hash, width, height, clicks, radius, memory, passes, lanes, room)
    SV *hash
    UV width
    UV height
    SV *clicks
    SV *radius
    SV *memory
    UV passes
    UV lanes
    UV room
  PREINIT:
    offered o;
    piclock_abi_cost cost;
    uint32_t pixels = 0;
    char out[PICLOCK_ABI_STORED_ROOM + 16];
    size_t len = 0;
    int code;
  PPCODE:
    if (room > sizeof out)
        croak("this test has no such room");
    offer_from(aTHX_ &o, hash, width, height, clicks);
    cost.memory_kib = SvOK(memory) ? (uint32_t)SvUV(memory) : 0;
    cost.passes     = (uint32_t)passes;
    cost.lanes      = (uint32_t)lanes;
    if (SvOK(radius))
        pixels = (uint32_t)SvUV(radius);
    memset(out, '#', sizeof out);
    code = (PICLOCK->password_generate)(&o.offer, SvOK(radius) ? &pixels : NULL,
                                        SvOK(memory) ? &cost : NULL, out, (size_t)room, &len);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(code == PICLOCK_ABI_OK ? sv_2mortal(newSVpvn(out, len)) : &PL_sv_undef);
    PUSHs(sv_2mortal(newSVpv(left_in(out, sizeof out, len, '#'), 0)));

void
validate(stored, hash, width, height, clicks, ...)
    SV *stored
    SV *hash
    UV width
    UV height
    SV *clicks
  PREINIT:
    offered o;
    STRLEN len = 0;
    const char *text = NULL;
    int answer, why = -1, quiet;
  PPCODE:
    quiet = items > 5 && SvTRUE(ST(5));
    offer_from(aTHX_ &o, hash, width, height, clicks);
    if (SvOK(stored))
        text = SvPVbyte(stored, len);
    answer = (PICLOCK->password_validate)(text, len, &o.offer, quiet ? NULL : &why);
    EXTEND(SP, 2);
    mPUSHi(answer);
    mPUSHi(why);

IV
needs_rehash(stored, memory, passes)
    SV *stored
    SV *memory
    UV passes
  PREINIT:
    piclock_abi_cost wanted;
    STRLEN len = 0;
    const char *text = NULL;
  CODE:
    wanted.memory_kib = SvOK(memory) ? (uint32_t)SvUV(memory) : 0;
    wanted.passes     = (uint32_t)passes;
    wanted.lanes      = 1;
    if (SvOK(stored))
        text = SvPVbyte(stored, len);
    RETVAL = (PICLOCK->password_needs_rehash)(text, len, SvOK(memory) ? &wanted : NULL);
  OUTPUT:
    RETVAL

void
rehash(stored, hash, width, height, clicks, memory, passes, lanes, where)
    SV *stored
    SV *hash
    UV width
    UV height
    SV *clicks
    UV memory
    UV passes
    UV lanes
    const char *where
  PREINIT:
    offered o;
    piclock_abi_cost cost;
    STRLEN len = 0;
    const char *text = NULL;
    char out[PICLOCK_ABI_STORED_ROOM + 16];
    size_t made = 0;
    int code;
  PPCODE:
    offer_from(aTHX_ &o, hash, width, height, clicks);
    cost.memory_kib = (uint32_t)memory;
    cost.passes     = (uint32_t)passes;
    cost.lanes      = (uint32_t)lanes;
    memset(out, '#', sizeof out);
    if (SvOK(stored))
        text = SvPVbyte(stored, len);
    if (strEQ(where, "over itself")) {
        /* The old string and the new in one buffer. */
        if (!text || len >= PICLOCK_ABI_STORED_ROOM)
            croak("this test has no string to write over");
        memcpy(out, text, len);
        text = out;
    }
    code = (PICLOCK->password_rehash)(text, len, &o.offer, &cost, out, PICLOCK_ABI_STORED_ROOM, &made);
    EXTEND(SP, 2);
    mPUSHi(code);
    PUSHs(code == PICLOCK_ABI_OK ? sv_2mortal(newSVpvn(out, made)) : &PL_sv_undef);

void
dummy(memory, passes, lanes)
    UV memory
    UV passes
    UV lanes
  PREINIT:
    piclock_abi_cost cost;
    int answer, why = -1;
  PPCODE:
    cost.memory_kib = (uint32_t)memory;
    cost.passes     = (uint32_t)passes;
    cost.lanes      = (uint32_t)lanes;
    answer = (PICLOCK->password_dummy)(&cost, &why);
    EXTEND(SP, 3);
    mPUSHi(answer);
    mPUSHi(why);
    mPUSHi((PICLOCK->password_dummy)(&cost, NULL));

const char *
error_message(code)
    IV code
  CODE:
    RETVAL = (PICLOCK->error_message)((int)code);
  OUTPUT:
    RETVAL

void
earlier(bytes, clicks, memory)
    SV *bytes
    SV *clicks
    UV memory
  PREINIT:
    const earlier_abi *table;
    piclock_abi_offer offer;
    piclock_abi_cost cost;
    STRLEN len;
    const char *given;
    uint8_t hash[PICLOCK_ABI_HASH_BYTES];
    char out[PICLOCK_ABI_STORED_ROOM];
    size_t made = 0;
    int code, answer = 0, why = -1;
  PPCODE:
    /* Asked for by the size this file declares, which is less than the
     * table has, and called through that declaration alone. */
    table = (const earlier_abi *)asked(aTHX_ PICLOCK_ABI_VERSION, (unsigned long)sizeof(earlier_abi));
    memset(&offer, 0, sizeof offer);
    given = SvPVbyte(bytes, len);
    code = (table->picture_bytes)(given, len, hash, &offer.width, &offer.height);
    offer.image_hash = hash;
    offer.text       = SvPVbyte(clicks, len);
    offer.text_len   = len;
    cost.memory_kib  = (uint32_t)memory;
    cost.passes      = 1;
    cost.lanes       = 1;
    if (code == PICLOCK_ABI_OK)
        code = (table->password_generate)(&offer, NULL, &cost, out, sizeof out, &made);
    if (code == PICLOCK_ABI_OK)
        answer = (table->password_validate)(out, made, &offer, &why);
    EXTEND(SP, 5);
    mPUSHu(sizeof(earlier_abi));
    mPUSHi(code);
    PUSHs(code == PICLOCK_ABI_OK ? sv_2mortal(newSVpvn(out, made)) : &PL_sv_undef);
    mPUSHi(answer);
    mPUSHi(why);

void
misuse()
  PREINIT:
    static const char clicks[] = "412,96 1310,540 88,901 960,333 1702,77";
    static const char spaced[] = "412,96 1310,540 88,901 960,333 1702,77 ";
    piclock_abi_click pairs[5];
    piclock_abi_offer good, bad;
    piclock_abi_cost cost;
    uint8_t hash[PICLOCK_ABI_HASH_BYTES], byte[8];
    char out[PICLOCK_ABI_STORED_ROOM];
    uint32_t width = 0, height = 0;
    size_t len = 0;
    int why, made = 0;
  PPCODE:
    /* What no value from Perl can spell: a NULL where bytes are needed, an
     * offer that is half made, a room one byte short. Each must be refused
     * as the header says and none may be followed. Pushes the number of
     * checks made, then a line for each that went another way. */
    XPUSHs(&PL_sv_undef);
    memset(hash, 'h', sizeof hash);
    memset(byte, 'b', sizeof byte);
    memset(out, '#', sizeof out);
    memset(pairs, 0, sizeof pairs);
    memset(&good, 0, sizeof good);
    good.image_hash = hash;
    good.width      = 1920;
    good.height     = 1080;
    good.text       = clicks;
    good.text_len   = sizeof clicks - 1;
    cost.memory_kib = 1024;
    cost.passes     = 1;
    cost.lanes      = 1;

    REFUSED("picture_bytes with no bytes where one is promised", (PICLOCK->picture_bytes)(NULL, 1, hash, &width, &height));
    REFUSED("picture_bytes with nowhere for the hash", (PICLOCK->picture_bytes)(byte, 8, NULL, &width, &height));
    REFUSED("picture_bytes with nowhere for the width", (PICLOCK->picture_bytes)(byte, 8, hash, NULL, &height));
    REFUSED("picture_bytes with nowhere for the height", (PICLOCK->picture_bytes)(byte, 8, hash, &width, NULL));
    HELD("picture_bytes with no bytes and none promised", (PICLOCK->picture_bytes)(NULL, 0, hash, &width, &height), PICLOCK_ABI_E_IMAGE);
    REFUSED("picture_file with no path", (PICLOCK->picture_file)(NULL, hash, &width, &height));
    REFUSED("picture_file with nowhere for the hash", (PICLOCK->picture_file)(".", NULL, &width, &height));
    REFUSED("picture_file with nowhere for the width", (PICLOCK->picture_file)(".", hash, NULL, &height));
    REFUSED("picture_file with nowhere for the height", (PICLOCK->picture_file)(".", hash, &width, NULL));
    memset(hash, 'h', sizeof hash);

    REFUSED("password_generate with no offer", (PICLOCK->password_generate)(NULL, NULL, &cost, out, sizeof out, &len));
    REFUSED("password_generate with nowhere to write", (PICLOCK->password_generate)(&good, NULL, &cost, NULL, sizeof out, &len));
    REFUSED("password_generate with nowhere for the length", (PICLOCK->password_generate)(&good, NULL, &cost, out, sizeof out, NULL));
    REFUSED("password_generate with room one byte short", (PICLOCK->password_generate)(&good, NULL, &cost, out, sizeof out - 1, &len));
    REFUSED("password_generate with no room", (PICLOCK->password_generate)(&good, NULL, &cost, out, 0, &len));
    REFUSED("password_rehash with no offer", (PICLOCK->password_rehash)(clicks, 5, NULL, &cost, out, sizeof out, &len));
    REFUSED("password_rehash with nowhere to write", (PICLOCK->password_rehash)(clicks, 5, &good, &cost, NULL, sizeof out, &len));
    REFUSED("password_rehash with nowhere for the length", (PICLOCK->password_rehash)(clicks, 5, &good, &cost, out, sizeof out, NULL));
    REFUSED("password_rehash with room one byte short", (PICLOCK->password_rehash)(clicks, 5, &good, &cost, out, sizeof out - 1, &len));
    ANSWERED_NO("password_validate with no offer", (PICLOCK->password_validate)(clicks, 5, NULL, &why));
    HELD("password_validate with no offer and nowhere to say why", (PICLOCK->password_validate)(clicks, 5, NULL, NULL), 0);

    /* What is the caller's mistake is told before text that is not clicks. */
    bad = good;
    bad.text     = spaced;
    bad.text_len = sizeof spaced - 1;
    HELD("password_generate with text that is not clicks", (PICLOCK->password_generate)(&bad, NULL, &cost, out, sizeof out, &len), PICLOCK_ABI_E_CLICK_TEXT);
    REFUSED("password_generate with text that is not clicks and nowhere to write", (PICLOCK->password_generate)(&bad, NULL, &cost, NULL, sizeof out, &len));
    REFUSED("password_generate with text that is not clicks and nowhere for the length", (PICLOCK->password_generate)(&bad, NULL, &cost, out, sizeof out, NULL));
    REFUSED("password_generate with text that is not clicks and room one byte short", (PICLOCK->password_generate)(&bad, NULL, &cost, out, sizeof out - 1, &len));
    EACH_WAY("no hash", bad.image_hash = NULL);
    EACH_WAY("no clicks of either kind", bad.text = NULL);
    EACH_WAY("clicks of both kinds", (bad.clicks = pairs, bad.count = 5));
    EACH_WAY("no width", bad.width = 0);
    EACH_WAY("no height", bad.height = 0);
    EACH_WAY("a width past the longest", bad.width = PICLOCK_ABI_SIDE_MAX + 1);
    EACH_WAY("a height past the longest", bad.height = PICLOCK_ABI_SIDE_MAX + 1);

    HELD("error_message for a number under every one", (PICLOCK->error_message)(-1) != NULL, 1);
    HELD("error_message for a number past every one", (PICLOCK->error_message)(100000) != NULL, 1);
    ST(0) = sv_2mortal(newSViv(made));
