#define PERL_NO_GET_CONTEXT
/* Where perl was built to keep a heap for each interpreter, XSUB.h turns
 * malloc and free into calls that need an interpreter in hand, and the
 * allocator a test installs below has none. What is allocated in this file
 * is freed in this file, so the plain ones are the right ones. */
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "piclock/config.h"
#include "piclock/piclock.h"
#include "piclock/abi.h"
#include "piclock/archive.h"
#include "piclock/argon2id.h"
#include "piclock/base64.h"
#include "piclock/blake2b.h"
#include "piclock/calibrate.h"
#include "piclock/cli.h"
#include "piclock/clicks.h"
#include "piclock/container.h"
#include "piclock/image.h"
#include "piclock/keys.h"
#include "piclock/lz4.h"
#include "piclock/password.h"
#include "piclock/picker.h"
#include "piclock/pixels.h"
#include "piclock/portable.h"
#include "piclock/primitives.h"
#include "piclock/random.h"
#include "piclock/stream.h"
#include "piclock/wipe.h"
#include "piclock/words.h"
#include "piclock/xchacha20poly1305.h"

/* Only where there is openat, which is nowhere that XSUB.h has made macros
 * of the names in these. */
#ifdef PICLOCK_HAVE_OPENAT
#include <signal.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#endif

/* ---- hooks for tests ------------------------------------------------------ */

static int failing_random(void *buf, size_t len)
{
    PERL_UNUSED_ARG(buf);
    PERL_UNUSED_ARG(len);
    return PICLOCK_E_RANDOM;
}

/* A random source that hands out the bytes a test gave it, in order, and
 * fails when they run out, so that a test can say what was drawn and where.
 * Tests only, and not per interpreter. */
static unsigned char *script_bytes = NULL;
static size_t script_len = 0;
static size_t script_at = 0;

static int scripted_random(void *buf, size_t len)
{
    if (len > script_len - script_at)
        return PICLOCK_E_RANDOM;
    if (len)
        memcpy(buf, script_bytes + script_at, len);
    script_at += len;
    return PICLOCK_OK;
}

/* An allocator a test can make fail on the Nth call, and that counts what is
 * still held. Not per interpreter: tests only. What it hands out is filled
 * with a pattern: fresh memory from the system is often all zero, and code
 * that reads what it never wrote, or frees a pointer it never set, then
 * passes by luck. */
static IV hook_fail_after = -1;
static IV hook_calls = 0;
static IV hook_live = 0;

static void *hooked_malloc(size_t size)
{
    void *p;

    hook_calls++;
    if (hook_fail_after == 0)
        return NULL;
    if (hook_fail_after > 0)
        hook_fail_after--;
    p = malloc(size);
    if (p) {
        hook_live++;
        memset(p, 0xA5, size);
    }
    return p;
}

static void *hooked_realloc(void *ptr, size_t size)
{
    void *p;

    hook_calls++;
    if (hook_fail_after == 0)
        return NULL;
    if (hook_fail_after > 0)
        hook_fail_after--;
    p = realloc(ptr, size);
    if (p && !ptr) {
        hook_live++;
        memset(p, 0xA5, size);
    }
    return p;
}

static void hooked_free(void *ptr)
{
    hook_live--;
    free(ptr);
}

static const piclock_allocator hooked_allocator = { hooked_malloc, hooked_realloc, hooked_free };

/* ---- what the engine refuses, by name ------------------------------------- */

/* Every answer the engine has, in the order of its numbers. */
static const struct { int code; const char *name; } error_names[] = {
    { PICLOCK_OK, "PICLOCK_OK" },
    { PICLOCK_E_ARGUMENT, "PICLOCK_E_ARGUMENT" },
    { PICLOCK_E_MEMORY, "PICLOCK_E_MEMORY" },
    { PICLOCK_E_RANDOM, "PICLOCK_E_RANDOM" },
    { PICLOCK_E_NOLOCK, "PICLOCK_E_NOLOCK" },
    { PICLOCK_E_AUTH, "PICLOCK_E_AUTH" },
    { PICLOCK_E_DAMAGED, "PICLOCK_E_DAMAGED" },
    { PICLOCK_E_IMAGE, "PICLOCK_E_IMAGE" },
    { PICLOCK_E_FILE, "PICLOCK_E_FILE" },
    { PICLOCK_E_CLICK_COUNT, "PICLOCK_E_CLICK_COUNT" },
    { PICLOCK_E_CLICK_OUTSIDE, "PICLOCK_E_CLICK_OUTSIDE" },
    { PICLOCK_E_CLICK_PLACES, "PICLOCK_E_CLICK_PLACES" },
    { PICLOCK_E_FORMAT, "PICLOCK_E_FORMAT" },
    { PICLOCK_E_PASSPHRASE, "PICLOCK_E_PASSPHRASE" },
    { PICLOCK_E_UNLOCK, "PICLOCK_E_UNLOCK" },
    { PICLOCK_E_CLICK_TEXT, "PICLOCK_E_CLICK_TEXT" },
    { PICLOCK_E_VERSION, "PICLOCK_E_VERSION" },
    { PICLOCK_E_COST, "PICLOCK_E_COST" },
    { PICLOCK_E_CLICK_NUMBER, "PICLOCK_E_CLICK_NUMBER" },
    { PICLOCK_E_ARCHIVE, "PICLOCK_E_ARCHIVE" },
    { PICLOCK_E_TREE, "PICLOCK_E_TREE" },
    { PICLOCK_E_CHANGED, "PICLOCK_E_CHANGED" },
    { PICLOCK_E_COLLISION, "PICLOCK_E_COLLISION" },
    { PICLOCK_E_STREAM, "PICLOCK_E_STREAM" },
    { PICLOCK_E_EXISTS, "PICLOCK_E_EXISTS" },
    { PICLOCK_E_VERIFY, "PICLOCK_E_VERIFY" },
    { PICLOCK_E_RESTORED, "PICLOCK_E_RESTORED" },
    { PICLOCK_E_BACKUP, "PICLOCK_E_BACKUP" },
    { PICLOCK_E_HOLDS, "PICLOCK_E_HOLDS" },
    { PICLOCK_E_PICTURES, "PICLOCK_E_PICTURES" },
    { PICLOCK_E_INSIDE, "PICLOCK_E_INSIDE" },
    { PICLOCK_E_CLICKS_INSIDE, "PICLOCK_E_CLICKS_INSIDE" },
    { PICLOCK_E_NAME, "PICLOCK_E_NAME" },
    { PICLOCK_E_LINK, "PICLOCK_E_LINK" }
};

/* ---- the two halves of a door --------------------------------------------- *
 *
 * A door reads its arguments in two halves, and the order is the rule.
 *
 * In the FIRST half every argument is read. Reading can run Perl code: the
 * FETCH of a tied scalar or array, an object turning itself into a string or
 * a number, a warning handler when undef or a word is used as a number. That
 * code can change, shrink or free any scalar the caller still owns, the
 * other arguments among them. So in this half nothing is pointed at: a
 * number is turned into a C number at once, clicks are copied out of their
 * arrays, and a byte string is either the caller's own scalar, already plain
 * bytes, or a private copy that no Perl code can reach.
 *
 * In the SECOND half pointers are taken, by bytes_at alone, which looks at
 * a scalar and runs nothing. From the first pointer to the engine's return
 * no Perl code runs. If the first half left a caller's scalar no longer
 * plain bytes, bytes_at says so and the call croaks.
 *
 * settled, text_of and bytes_of are the first half. bytes_at is the second. */

/* A copy made in the first half is this call's own, and nothing is to be
 * hung on it. Under -T a copy of what came from outside is marked as its
 * source was, and before perl 5.18 a marked scalar shows only the private
 * flags of what it holds, so that every test below would take it for
 * nothing at all: a marked byte string was refused as changed, and a marked
 * stored password was no stored password. The mark comes off the copy. The
 * caller's own scalar keeps its own. */
static SV *unmarked(pTHX_ SV *copy)
{
    if (SvMAGICAL(copy))
        sv_unmagic(copy, PERL_MAGIC_taint);
    return copy;
}

/* A scalar whose value is fetched when it is read (a tied one, a capture
 * variable such as $1, a substr, an element of a tied array) is fetched
 * once, here, into a plain copy, and every later read is of the copy. A
 * test of whether such an argument is defined would otherwise see what the
 * read before last left behind, and a key given in $1 would count as no
 * key. From perl 5.18 a scalar whose only magic is the mark of -T is read
 * where it stands: its flags are true, and copying it would double every
 * input of a program run under -T. Before 5.18 its flags do not say what it
 * holds, and it is copied as the rest are. */
static SV *settled(pTHX_ SV *sv)
{
    /* Kept alive for as long as the call lasts, whatever the caller's code
     * does with its own reference meanwhile. */
    sv = sv_2mortal(SvREFCNT_inc_simple_NN(sv));
    if (!SvGMAGICAL(sv))
        return sv;
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 18)
    {
        MAGIC *mg = SvMAGIC(sv);

        if (mg && mg->mg_type == PERL_MAGIC_taint && !mg->mg_moremagic) {
            SvGETMAGIC(sv);
            return sv;
        }
    }
#endif
    return unmarked(aTHX_ sv_mortalcopy(sv));
}

/* The same, and an object that turns itself into a string does that once,
 * here, as well. A reference that does not is refused. Its text would be
 * an address in memory: as a password it is one that can never be given
 * again, and as a message it is nothing its sender meant. */
static SV *text_of(pTHX_ SV *sv)
{
    SV *said, *copy;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv))
        return sv;
    said = SvAMAGIC(sv) ? amagic_call(sv, &PL_sv_undef, string_amg, AMGf_noright | AMGf_unary) : NULL;
    if (!said)
        croak("a reference is not bytes");
    copy = sv_newmortal();
    sv_copypv(copy, said);
    return unmarked(aTHX_ copy);
}

/* An argument read as bytes. What comes back is plain bytes now: the
 * caller's own scalar when it already is, and otherwise a private copy made
 * so. Making it so warns for undef, which becomes no bytes, and croaks for
 * a character above 255, as every byte argument of every door does. */
static SV *bytes_of(pTHX_ SV *sv)
{
    STRLEN len;

    sv = text_of(aTHX_ sv);
    if (SvPOK(sv) && !SvUTF8(sv))
        return sv;
    sv = unmarked(aTHX_ sv_mortalcopy(sv));
    (void)SvPVbyte_force(sv, len);
    return sv;
}

/* The second half: where the bytes of an argument are, and how many. Runs
 * no Perl code and changes nothing. */
static const uint8_t *bytes_at(pTHX_ SV *sv, STRLEN *len)
{
    if (!SvPOK(sv) || SvUTF8(sv))
        croak("an argument was changed while the others were being read");
    *len = SvCUR(sv);
    return (const uint8_t *)SvPVX_const(sv);
}

/* The same without the croak, for a door that has something to wipe first:
 * NULL where bytes_at would croak, and then *len is 0. A door that is given
 * NULL for an argument that was there says changed_meanwhile of it, as
 * bytes_at does, and never that it is of the wrong length: before perl 5.18
 * a scalar that the caller's code tied in the first half shows no bytes at
 * all in the second. */
static const char changed_meanwhile[] = "an argument was changed while the others were being read";

static const uint8_t *bytes_at_or_null(SV *sv, STRLEN *len)
{
    *len = 0;
    if (!sv || !SvPOK(sv) || SvUTF8(sv))
        return NULL;
    *len = SvCUR(sv);
    return (const uint8_t *)SvPVX_const(sv);
}

/* ---- numbers -------------------------------------------------------------- */

/* A whole number spelt as text: an optional sign and digits, then at most a
 * point with nothing but zeros behind it, with spaces allowed before and
 * after as perl allows them. Nothing else is one: no other fraction and no
 * exponent. Text is judged by what it says and never by the floating point
 * number nearest to it, which would take 411.99999999999999999 for 412 on
 * one perl and not on another. */
static int whole_text(const char *p, STRLEN len, int64_t *out)
{
    const int64_t most = INT64_C(9007199254740992);
    STRLEN at = 0;
    int64_t value = 0;
    int negative = 0;

    while (at < len && isSPACE(p[at]))
        at++;
    if (at < len && (p[at] == '-' || p[at] == '+'))
        negative = p[at++] == '-';
    if (at >= len || !isDIGIT(p[at]))
        return 0;
    for (; at < len && isDIGIT(p[at]); at++) {
        value = value * 10 + (p[at] - '0');
        if (value > most)
            return 0;
    }
    if (at < len && p[at] == '.')
        for (at++; at < len && p[at] == '0'; at++)
            ;
    while (at < len && isSPACE(p[at]))
        at++;
    if (at != len)
        return 0;
    *out = negative ? -value : value;
    return 1;
}

/* A number from Perl is a whole number and nothing else: a fraction is
 * refused, never rounded, since two programs that round differently would
 * be two different keys, and a word or undef is not taken for 0. Nor is a
 * reference, whatever it would turn itself into. The answer is 64 bits wide
 * whatever an integer is on this perl, and is held to 2**53 either way, past
 * which a floating point number no longer holds every whole number: so the
 * same value is a number, or is not one, on every perl alike. A string that
 * has never been used as a number is read as text. Runs no Perl code when sv
 * is plain, as a settled one is. */
static int whole_number(pTHX_ SV *sv, int64_t *out)
{
    const int64_t most = INT64_C(9007199254740992);
    NV nv;

    if (!sv)
        return 0;
    sv = settled(aTHX_ sv);
    if (!SvOK(sv) || SvROK(sv))
        return 0;
    if (SvPOK(sv) && !SvIOKp(sv) && !SvNOKp(sv))
        return whole_text(SvPVX_const(sv), SvCUR(sv), out);
    if (!looks_like_number(sv))
        return 0;
    if (SvIOK(sv) && !SvNOK(sv)) {
        if (!SvIsUV(sv))
            *out = (int64_t)SvIVX(sv);
        else if ((uint64_t)SvUVX(sv) > (uint64_t)most)
            return 0;
        else
            *out = (int64_t)SvUVX(sv);
        return *out >= -most && *out <= most;
    }
    nv = SvNV(sv);
    if (!(nv >= -9007199254740992.0 && nv <= 9007199254740992.0))
        return 0;
    *out = (int64_t)nv;
    return (NV)*out == nv;
}

/* A cost, a length, a side or a radius, by name: a whole number. One that
 * is under zero or too big for 32 bits becomes the largest 32 bit number,
 * which whoever takes it refuses like any other that is out of range. What
 * is not a whole number at all is refused here. */
static uint32_t number_named(pTHX_ const char *door, const char *name, SV *sv)
{
    int64_t value;

    if (!sv)
        croak("%s needs %s", door, name);
    if (!whole_number(aTHX_ sv, &value))
        croak("%s: %s is a whole number", door, name);
    return value < 0 || value > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)value;
}

/* A number that must lie between two others, and says so when it does not. */
static uint32_t number_between(pTHX_ const char *door, const char *name, SV *sv,
                               uint32_t least, uint32_t most)
{
    int64_t value;

    if (!sv)
        croak("%s needs %s", door, name);
    if (!whole_number(aTHX_ sv, &value) || value < (int64_t)least || value > (int64_t)most)
        croak("%s: %s is a whole number from %lu to %lu", door, name,
              (unsigned long)least, (unsigned long)most);
    return (uint32_t)value;
}

/* ---- lists of pairs ------------------------------------------------------- */

/* The numbers of an array of [x, y] pairs, as private scalars: held[2 * i]
 * and held[2 * i + 1] for pair i, room pairs at most. All the Perl code a
 * list can run (a tied array's FETCH and FETCHSIZE) runs in here, with
 * everything it could free kept alive, and nothing of the list is pointed at
 * afterwards. Says how many pairs the list has, or -1 when it is not an
 * array of pairs. */
static IV pairs_held(pTHX_ SV *list, SV **held, IV room)
{
    AV *av, *pair;
    SV **item;
    SV *entry;
    IV given, i, j;

    list = settled(aTHX_ list);
    if (!SvROK(list) || SvTYPE(SvRV(list)) != SVt_PVAV)
        return -1;
    av = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(list)));
    given = av_len(av) + 1;
    for (i = 0; i < given && i < room; i++) {
        item = av_fetch(av, i, 0);
        if (!item)
            return -1;
        entry = settled(aTHX_ sv_2mortal(SvREFCNT_inc(*item)));
        if (!SvROK(entry) || SvTYPE(SvRV(entry)) != SVt_PVAV)
            return -1;
        pair = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(entry)));
        if (av_len(pair) != 1)
            return -1;
        for (j = 0; j < 2; j++) {
            item = av_fetch(pair, j, 0);
            if (!item)
                return -1;
            held[2 * i + j] = settled(aTHX_ sv_2mortal(SvREFCNT_inc(*item)));
        }
    }
    return given;
}

/* The clicks out of an array of [x, y] pairs. Fills no more than one past
 * the most a picture takes and says how many there were, so that too many
 * is the engine's to refuse. Where they are not clicks it returns why, and
 * out is wiped then: a door that holds other secrets wipes those too before
 * it croaks. The list is read whole before a single click is written, so a
 * FETCH that dies leaves no click behind it. */
static const char *clicks_read_into(pTHX_ SV *list, SV **held, piclock_click *out, IV most, size_t *count)
{
    int64_t x, y;
    IV given, i;

    *count = 0;
    given = pairs_held(aTHX_ list, held, most + 1);
    if (given < 0)
        return "clicks are an array of [x, y] pairs";
    for (i = 0; i < given && i <= most; i++) {
        if (!whole_number(aTHX_ held[2 * i], &x) || !whole_number(aTHX_ held[2 * i + 1], &y)) {
            piclock_wipe(out, sizeof(piclock_click) * (size_t)(most + 1));
            return "a click is two whole numbers";
        }
        out[i].x = x;
        out[i].y = y;
    }
    *count = (size_t)given;
    return NULL;
}

static const char *clicks_read(pTHX_ SV *list, piclock_click *out, size_t *count)
{
    SV *held[2 * (PICLOCK_CLICKS_MAX + 1)];

    return clicks_read_into(aTHX_ list, held, out, PICLOCK_CLICKS_MAX, count);
}

/* The same for a door with nothing else to wipe: it croaks. */
static size_t clicks_from(pTHX_ SV *list, piclock_click *out)
{
    size_t count;
    const char *wrong = clicks_read(aTHX_ list, out, &count);

    if (wrong)
        croak("%s", wrong);
    return count;
}

/* ---- names and values ----------------------------------------------------- */

/* A door that takes names and values says which names it knows, and which
 * of them are read as bytes. */
typedef struct {
    const char *name;
    int bytes;
} named;

/* The first half of such a door: its values sorted into slots in the order
 * of its table. A name given twice is taken as a hash would take it, the
 * last one standing, and a value of undef is a name not given: its slot is
 * NULL. A value read as bytes comes back from bytes_of, and any other
 * settled. */
static void named_arguments(pTHX_ const char *door, SV **args, I32 items,
                            const named *known, I32 count, SV **slots)
{
    I32 i, j;

    if (items & 1)
        croak("%s takes name and value pairs", door);
    for (j = 0; j < count; j++)
        slots[j] = NULL;
    for (i = 0; i < items; i += 2) {
        SV *name = bytes_of(aTHX_ args[i]);
        SV *value = settled(aTHX_ args[i + 1]);
        const char *spelt = SvPVX_const(name);
        STRLEN spelt_len = SvCUR(name);

        /* A name is all of what was given, a zero byte in it included. */
        for (j = 0; j < count && !(strlen(known[j].name) == spelt_len && memEQ(known[j].name, spelt, spelt_len)); j++)
            ;
        if (j == count)
            croak("%s does not know '%s'", door, spelt);
        if (!SvOK(value))
            slots[j] = NULL;
        else
            slots[j] = known[j].bytes ? bytes_of(aTHX_ value) : value;
    }
}

/* Second half: the bytes of a named value, which must be of one length. */
static const uint8_t *bytes_exactly(pTHX_ const char *door, const char *name, SV *sv, STRLEN want)
{
    STRLEN len;
    const uint8_t *bytes;

    if (!sv)
        croak("%s needs %s", door, name);
    bytes = bytes_at(aTHX_ sv, &len);
    if (len != want)
        croak("%s: %s is %lu bytes", door, name, (unsigned long)want);
    return bytes;
}

/* What a reader will act on, as seven numbers: the least and the most
 * memory, passes and lanes, and the least number of cells along the longer
 * side of a picture. Not given means the limits of whoever is asked. */
static const piclock_limits *limits_from(pTHX_ const char *door, SV *sv, piclock_limits *out)
{
    SV *held[7];
    AV *av;
    SV **item;
    I32 i;

    if (!sv)
        return NULL;
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV || av_len((AV *)SvRV(sv)) != 6)
        croak("%s: limits are seven numbers, the least and the most memory, passes and lanes, and the least cells", door);
    av = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(sv)));
    for (i = 0; i < 7; i++) {
        item = av_fetch(av, i, 0);
        held[i] = item ? settled(aTHX_ sv_2mortal(SvREFCNT_inc(*item))) : NULL;
    }
    out->memory_min = number_named(aTHX_ door, "a limit", held[0]);
    out->memory_max = number_named(aTHX_ door, "a limit", held[1]);
    out->passes_min = number_named(aTHX_ door, "a limit", held[2]);
    out->passes_max = number_named(aTHX_ door, "a limit", held[3]);
    out->lanes_min  = number_named(aTHX_ door, "a limit", held[4]);
    out->lanes_max  = number_named(aTHX_ door, "a limit", held[5]);
    out->cells      = number_named(aTHX_ door, "a limit", held[6]);
    return out;
}

/* ---- what the key schedule's doors share ---------------------------------- */

/* A picture as a door is given it: its hash, and its width and height where
 * its own header gives them. */
typedef struct {
    uint8_t hash[PICLOCK_HASH_BYTES];
    int sized;
    uint32_t width, height;
} picture;

/* A picture comes as a path, as its bytes or as its hash, and as one of the
 * three only. Which it is, is never guessed from what a string looks like.
 * Croaks for none and for more than one, and reads nothing. */
static void picture_named(pTHX_ const char *door, SV *path, SV *bytes, SV *hash)
{
    if ((path != NULL) + (bytes != NULL) + (hash != NULL) != 1)
        croak("%s takes one of image, image_bytes and image_hash", door);
}

/* Second half: the picture itself, read from its file when it was given as
 * a path. NULL, or why there is none, in words of this call's own making.
 * Runs no Perl code, and croaks for nothing: the caller has secrets in hand
 * to wipe first. */
static SV *picture_tried(pTHX_ const char *door, SV *path, SV *bytes, SV *hash, picture *out)
{
    piclock_image_reader reader;
    piclock_image_info info;
    STRLEN len;
    const uint8_t *given;
    int code, why;

    out->sized  = 0;
    out->width  = 0;
    out->height = 0;
    given = bytes_at_or_null(hash ? hash : bytes ? bytes : path, &len);
    if (!given || (hash && len != PICLOCK_HASH_BYTES) || (path && !bytes && !hash && strlen((const char *)given) != len))
        return sv_2mortal(newSVpvf("%s: %s", door, !given ? "an argument was changed while the others were being read"
                                                 : hash ? "image_hash is 64 bytes" : "a path may not hold a zero byte"));
    if (hash) {
        memcpy(out->hash, given, PICLOCK_HASH_BYTES);
        return NULL;
    }
    if (bytes) {
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, given, len);
        code = piclock_image_end(&reader, out->hash, &info);
    } else {
        code = piclock_image_file((const char *)given, out->hash, &info);
        if (code == PICLOCK_E_MEMORY)
            return sv_2mortal(newSVpvf("%s", piclock_error_message(code)));
        if (code == PICLOCK_E_FILE) {
            why = errno;
            return sv_2mortal(newSVpvf("cannot read %s: %s", (const char *)given, Strerror(why)));
        }
    }
    if (code == PICLOCK_OK) {
        out->sized  = 1;
        out->width  = info.width;
        out->height = info.height;
    }
    return NULL;
}

/* The same for a door with one secret in hand: the clicks in held, when
 * there are any, are wiped before it croaks. */
static void picture_from(pTHX_ const char *door, SV *path, SV *bytes, SV *hash,
                         piclock_click *held, picture *out)
{
    SV *wrong = picture_tried(aTHX_ door, path, bytes, hash, out);

    if (wrong) {
        if (held)
            piclock_wipe(held, sizeof(piclock_click) * (PICLOCK_CLICKS_MAX + 1));
        croak("%" SVf, SVfARG(wrong));
    }
}

/* First half: the width and height a door was given. They go together, and
 * are needed where the picture came as its hash, which says nothing of its
 * size. Says whether they were given. */
static int measures_named(pTHX_ const char *door, SV *width, SV *height, SV *hash,
                          uint32_t *w, uint32_t *h)
{
    if ((width != NULL) != (height != NULL))
        croak("%s: width and height go together", door);
    if (!width) {
        if (hash)
            croak("%s needs width and height with image_hash", door);
        return 0;
    }
    *w = number_named(aTHX_ door, "width", width);
    *h = number_named(aTHX_ door, "height", height);
    return 1;
}

/* Second half: the width and height a door works with, from what it was
 * given and what the picture's own header says. Where both are known they
 * must agree. Returns why there is no size to work with, or NULL. */
static const char *picture_sized(const picture *shown, int given, uint32_t *w, uint32_t *h)
{
    if (!given && !shown->sized)
        return "the size of the image could not be read, so width and height are needed";
    if (given && shown->sized && (shown->width != *w || shown->height != *h))
        return "width and height are not those of the image";
    if (!given) {
        *w = shown->width;
        *h = shown->height;
    }
    if (*w < 1 || *w > PICLOCK_SIDE_MAX || *h < 1 || *h > PICLOCK_SIDE_MAX)
        return "width and height are whole numbers from 1 to 16777216";
    return NULL;
}

/* First half: clicks as a public door takes them, a list of [x, y] pairs or
 * the text that spells them. NULL when they are clicks, else why they are
 * not: out is wiped then AND THERE ARE NONE OF THEM, which is a number no
 * stored string holds, so a door that goes on to validate spends a
 * derivation on it and matches nothing. Text is read as the bytes it is and
 * never croaks: what a login form sent is the user's to get wrong. */
static const char *clicks_given(pTHX_ SV *given, piclock_click *out, size_t *count)
{
    STRLEN len;
    const char *text;

    *count = 0;
    if (!given)
        return "clicks are an array of [x, y] pairs";
    if (SvROK(given))
        return clicks_read(aTHX_ given, out, count);
    if (SvPOK(given)) {
        text = SvPVX_const(given);
        len  = SvCUR(given);
    } else {
        given = sv_mortalcopy(given);
        text  = SvPV_force(given, len);
    }
    return piclock_clicks_parse(text, len, out, PICLOCK_CLICKS_MAX + 1, count) == PICLOCK_OK
        ? NULL : piclock_error_message(PICLOCK_E_CLICK_TEXT);
}

/* First half: the secret of a door that takes a ready hash, as far as its
 * clicks. The hash and the passphrase are pointed at in the second half, by
 * secret_at. A message is returned where the clicks are not clicks. */
static const char *secret_from(pTHX_ const char *door, SV *clicks, piclock_click *held,
                               piclock_secret *out)
{
    if (!clicks)
        croak("%s needs clicks", door);
    out->clicks = held;
    return clicks_read(aTHX_ clicks, held, &out->count);
}

/* Second half: the hash and the passphrase of that secret. Returns why
 * they are not ones, or NULL: the caller has clicks in hand to wipe before
 * it croaks. Runs no Perl code. */
static const char *secret_at(SV *image_hash, SV *passphrase, piclock_secret *out)
{
    STRLEN len;

    out->image_hash = bytes_at_or_null(image_hash, &len);
    if (image_hash && !out->image_hash)
        return changed_meanwhile;
    if (!out->image_hash || len != PICLOCK_HASH_BYTES)
        return "image_hash is 64 bytes";
    out->passphrase     = NULL;
    out->passphrase_len = 0;
    if (passphrase) {
        out->passphrase = bytes_at_or_null(passphrase, &len);
        if (!out->passphrase)
            return changed_meanwhile;
        if (len < 1 || len > PICLOCK_PASSPHRASE_MAX)
            return "a passphrase is 1 to 1024 bytes";
        out->passphrase_len = len;
    }
    return NULL;
}

/* The cost of a password: what the door was given, and for what it was not,
 * the package variables that a test suite makes small. Croaks for a cost a
 * password may not ask. First half. */
static void password_cost_from(pTHX_ const char *door, SV *memory, SV *passes, SV *lanes,
                               piclock_cost *out)
{
    out->memory_kib = memory
        ? number_named(aTHX_ door, "memory", memory)
        : number_named(aTHX_ door, "$Picture::Lock::PASSWORD_MEMORY", get_sv("Picture::Lock::PASSWORD_MEMORY", 0));
    out->passes = passes
        ? number_named(aTHX_ door, "passes", passes)
        : number_named(aTHX_ door, "$Picture::Lock::PASSWORD_PASSES", get_sv("Picture::Lock::PASSWORD_PASSES", 0));
    out->lanes = lanes
        ? number_named(aTHX_ door, "lanes", lanes)
        : number_named(aTHX_ door, "$Picture::Lock::PASSWORD_LANES", get_sv("Picture::Lock::PASSWORD_LANES", 0));
    if (!piclock_cost_fits(out, piclock_password_limits()))
        croak("%s: a password may ask for 1024 to 1048576 KiB of memory, 1 to 16 passes and 1 to 4 lanes", door);
}

/* The croak for a refusal of the key schedule. Memory that could not be had
 * is named by its amount, so that the owner knows what to look for. */
static void keys_refused(pTHX_ int code, uint32_t memory_kib)
{
    if (code == PICLOCK_E_MEMORY)
        croak("%lu KiB of memory is needed and could not be had", (unsigned long)memory_kib);
    croak("%s", piclock_error_message(code));
}

/* ---- what the doors of the tree and of the stream share --------------------- */

/* Where a stream is gathered for a test: memory of this file's own. */
typedef struct {
    uint8_t *bytes;
    size_t   len, room;
} byte_buffer;

static int bytes_append(void *ctx, const uint8_t *bytes, size_t len)
{
    byte_buffer *b = (byte_buffer *)ctx;
    uint8_t *grown;

    if (len > b->room - b->len) {
        size_t room = (b->len + len) * 2 + 4096;

        grown = (uint8_t *)realloc(b->bytes, room);
        if (!grown)
            return PICLOCK_E_MEMORY;
        b->bytes = grown;
        b->room  = room;
    }
    memcpy(b->bytes + b->len, bytes, len);
    b->len += len;
    return PICLOCK_OK;
}

/* The notes as a list of [kind, path, errno], and their memory given back. */
static SV *tree_told(pTHX_ piclock_notes *n)
{
    AV *all = newAV(), *one;
    size_t i;

    for (i = 0; i < n->count; i++) {
        one = newAV();
        av_push(one, newSVpv(piclock_note_kind(n->list[i].kind), 0));
        av_push(one, newSVpvn((const char *)n->list[i].path, n->list[i].len));
        av_push(one, newSViv(n->list[i].why));
        av_push(all, newRV_noinc((SV *)one));
        free(n->list[i].path);
    }
    free(n->list);
    n->list  = NULL;
    n->count = n->room = 0;
    return newRV_noinc((SV *)all);
}

/* For the tests of a tree that changes while it is walked: when the walk is
 * at one path, at one of its three moments, one thing is done to a file. A
 * byte is added to it, or it is cut to one byte, or its time is made now, or
 * something else is moved into its place, or a byte is added and its time
 * put back to what it was. Tests only, and not per interpreter. */
enum { TOUCH_APPEND = 0, TOUCH_CUT, TOUCH_TIME, TOUCH_SWAP, TOUCH_GROW };

static const char *touch_path = NULL;
static size_t touch_len = 0;
static const char *touch_file = NULL;
static const char *touch_with = NULL;
static int touch_stage = PICLOCK_TREE_READ;
static int touch_how = TOUCH_APPEND;

static void tree_touching(const uint8_t *path, size_t len, int stage)
{
#ifdef PICLOCK_HAVE_OPENAT
    struct stat was;
    struct timeval times[2];
#endif
    FILE *file;
    int done = 0;

    if (!touch_file || stage != touch_stage || len != touch_len || memcmp(path, touch_path, len) != 0)
        return;
    switch (touch_how) {
#ifdef PICLOCK_HAVE_OPENAT
    case TOUCH_CUT:
        done = truncate(touch_file, 1);
        break;
    case TOUCH_TIME:
        done = utimes(touch_file, NULL);
        break;
    case TOUCH_GROW:
        file = stat(touch_file, &was) == 0 ? fopen(touch_file, "ab") : NULL;
        if (file) {
            fputc('!', file);
            fclose(file);
            times[0].tv_sec  = was.st_atime;
            times[0].tv_usec = 0;
            times[1].tv_sec  = was.st_mtime;
            times[1].tv_usec = 0;
            done = utimes(touch_file, times);
        }
        break;
#endif
    case TOUCH_SWAP:
        if (touch_with)
            done = rename(touch_with, touch_file);
#ifdef PICLOCK_HAVE_OPENAT
        /* Nothing but a directory is moved over a directory: an empty one
         * is taken away first. */
        if (touch_with && done != 0 && rmdir(touch_file) == 0)
            done = rename(touch_with, touch_file);
#endif
        break;
    default:
        file = fopen(touch_file, "ab");
        if (file) {
            fputc('!', file);
            fclose(file);
        }
        break;
    }
    PERL_UNUSED_VAR(done);
}

/* Which of a few words an argument is: its place in the list, or -1. */
static int word_among(SV *sv, const char *const *words, int count)
{
    STRLEN len;
    const uint8_t *bytes = bytes_at_or_null(sv, &len);
    int i;

    for (i = 0; bytes && i < count; i++)
        if (strlen(words[i]) == len && memcmp(words[i], bytes, len) == 0)
            return i;
    return -1;
}

/* What a reader of a stream tells, gathered as a list of
 * [type, path, mode, seconds, nanoseconds, size, target or data]. */
typedef struct {
    AV *all;
    SV *data;
} tree_listing;

static int tree_listed(void *ctx, const piclock_tree_entry *e)
{
    dTHX;
    tree_listing *l = (tree_listing *)ctx;
    AV *one = newAV();
    char type = (char)e->type;

    av_push(one, newSVpvn(&type, 1));
    av_push(one, newSVpvn((const char *)e->path, e->path_len));
    av_push(one, newSVuv(e->mode));
    av_push(one, newSVnv((NV)e->seconds));
    av_push(one, newSVuv(e->nanoseconds));
    av_push(one, newSVnv((NV)e->size));
    if (e->type == PICLOCK_TREE_LINK) {
        av_push(one, newSVpvn((const char *)e->target, e->target_len));
    } else if (e->type == PICLOCK_TREE_FILE) {
        l->data = newSVpvn("", 0);
        av_push(one, l->data);
    }
    av_push(l->all, newRV_noinc((SV *)one));
    return PICLOCK_OK;
}

static int tree_listed_data(void *ctx, const uint8_t *bytes, size_t len)
{
    dTHX;
    tree_listing *l = (tree_listing *)ctx;

    sv_catpvn(l->data, (const char *)bytes, len);
    return PICLOCK_OK;
}

static const piclock_tree_events tree_listing_events = { tree_listed, tree_listed_data, NULL };

/* A path for the system out of an argument that is already plain bytes: the
 * bytes themselves, which perl keeps ended with a zero byte, and NULL where
 * one of them is a zero byte. */
static const char *path_at(pTHX_ SV *sv)
{
    STRLEN len;
    const uint8_t *bytes = bytes_at(aTHX_ sv, &len);

    return strlen((const char *)bytes) == len ? (const char *)bytes : NULL;
}

/* ---- what the doors of a locked file share ---------------------------------- */

/* A picture, some clicks and perhaps a passphrase, as a caller offered them:
 * the arguments, and what they came to. */
typedef struct {
    SV *path, *bytes, *hash, *width, *height, *clicks, *passphrase;
    picture shown;
    piclock_click held[PICLOCK_CLICKS_MAX + 1];
    piclock_secret secret;
    uint32_t width_px, height_px;
    int sized;
} offered;

/* First half, the part that holds no secret yet: which picture, and its
 * measures where they were given. Croaks. */
static void offered_named(pTHX_ const char *door, offered *o)
{
    picture_named(aTHX_ door, o->path, o->bytes, o->hash);
    o->sized = measures_named(aTHX_ door, o->width, o->height, o->hash, &o->width_px, &o->height_px);
    if (!o->clicks)
        croak("%s needs clicks", door);
}

/* First half, the clicks. NULL, or why they are not clicks, and then they
 * are wiped. Does not croak: a caller may hold another's clicks. */
static const char *offered_clicks(pTHX_ offered *o)
{
    const char *wrong = clicks_given(aTHX_ o->clicks, o->held, &o->secret.count);

    o->secret.clicks = o->held;
    if (wrong)
        piclock_wipe(o->held, sizeof o->held);
    return wrong;
}

/* Second half: the picture, its size, the passphrase. NULL, or why not, in
 * words of this call's own making. Runs no Perl code and does not croak. */
static SV *offered_at(pTHX_ const char *door, offered *o)
{
    SV *wrong = picture_tried(aTHX_ door, o->path, o->bytes, o->hash, &o->shown);
    const char *why;
    STRLEN len;

    if (wrong)
        return wrong;
    why = picture_sized(&o->shown, o->sized, &o->width_px, &o->height_px);
    if (why)
        return sv_2mortal(newSVpvf("%s: %s", door, why));
    o->secret.image_hash     = o->shown.hash;
    o->secret.passphrase     = NULL;
    o->secret.passphrase_len = 0;
    if (o->passphrase) {
        o->secret.passphrase = bytes_at_or_null(o->passphrase, &len);
        if (!o->secret.passphrase)
            return sv_2mortal(newSVpvf("%s: %s", door, changed_meanwhile));
        if (len < 1 || len > PICLOCK_PASSPHRASE_MAX)
            return sv_2mortal(newSVpvf("%s: a passphrase is 1 to 1024 bytes", door));
        o->secret.passphrase_len = len;
    }
    return NULL;
}

static void offered_wiped(offered *o)
{
    piclock_wipe(o->held, sizeof o->held);
    piclock_wipe(&o->shown, sizeof o->shown);
}

/* The cost of a new header: what the door was given, and for what it was
 * not, the package variables that a test suite makes small. alone is for a
 * file that will have its pictures inside and no passphrase: its clicks are
 * then all that keep it shut, and the memory it asks by default is more.
 * First half. */
static void container_cost_from(pTHX_ const char *door, SV *memory, SV *passes, SV *lanes,
                                int alone, piclock_cost *out)
{
    out->memory_kib = memory
        ? number_named(aTHX_ door, "memory", memory)
        : alone
        ? number_named(aTHX_ door, "$Picture::Lock::MEMORY_INSIDE", get_sv("Picture::Lock::MEMORY_INSIDE", 0))
        : number_named(aTHX_ door, "$Picture::Lock::MEMORY", get_sv("Picture::Lock::MEMORY", 0));
    out->passes = passes
        ? number_named(aTHX_ door, "passes", passes)
        : number_named(aTHX_ door, "$Picture::Lock::PASSES", get_sv("Picture::Lock::PASSES", 0));
    out->lanes = lanes
        ? number_named(aTHX_ door, "lanes", lanes)
        : number_named(aTHX_ door, "$Picture::Lock::LANES", get_sv("Picture::Lock::LANES", 0));
    if (!piclock_cost_fits(out, piclock_container_limits()))
        croak("%s: a locked file may ask for 8192 to 4194304 KiB of memory, 1 to 64 passes and 1 to 16 lanes", door);
}

/* What a walk told of, as a list of [kind, path], and its memory given
 * back. */
static SV *notes_told(pTHX_ piclock_notes *n)
{
    AV *all = newAV(), *one;
    size_t i;

    for (i = 0; i < n->count; i++) {
        one = newAV();
        av_push(one, newSVpv(piclock_note_kind(n->list[i].kind), 0));
        av_push(one, newSVpvn((const char *)n->list[i].path, n->list[i].len));
        av_push(all, newRV_noinc((SV *)one));
    }
    piclock_notes_free(n);
    return newRV_noinc((SV *)all);
}

/* A refusal of lock, unlock, verify, list or rekey, in words, with the name
 * it is about. The notes are given back and it croaks. source, file and to
 * are the paths the door was given, where it was given them. */
static void container_refused(pTHX_ const char *door, int code, int why, const piclock_report *report,
                              piclock_notes *notes, const char *source, const char *file, const char *to,
                              unsigned long memory_kib)
{
    piclock_text sentence;
    SV *said;

    PERL_UNUSED_ARG(door);
    piclock_text_begin(&sentence);
    piclock_refusal_says(&sentence, code, why, Strerror(why), report, notes, source, file, to, memory_kib);
    said = sv_2mortal(newSVpvn(sentence.text, sentence.len));
    piclock_text_free(&sentence);
    piclock_notes_free(notes);
    croak("%" SVf, SVfARG(said));
}

/* What list tells of an entry: a hash of this call's own making, and none
 * of a file's bytes. */
static int entry_listed(void *ctx, const piclock_tree_entry *e)
{
    dTHX;
    AV *all = (AV *)ctx;
    HV *one = newHV();
    const char *kind = e->type == PICLOCK_TREE_DIRECTORY ? "directory"
                     : e->type == PICLOCK_TREE_FILE ? "file" : "link";

    (void)hv_stores(one, "type", newSVpv(kind, 0));
    (void)hv_stores(one, "path", newSVpvn((const char *)e->path, e->path_len));
    (void)hv_stores(one, "mode", newSVuv(e->mode));
    (void)hv_stores(one, "mtime", newSVnv((NV)e->seconds));
    (void)hv_stores(one, "nanoseconds", newSVuv(e->nanoseconds));
    (void)hv_stores(one, "size", newSVnv((NV)e->size));
    if (e->type == PICLOCK_TREE_LINK)
        (void)hv_stores(one, "target", newSVpvn((const char *)e->target, e->target_len));
    av_push(all, newRV_noinc((SV *)one));
    return PICLOCK_OK;
}

static const piclock_tree_events entries_listed = { entry_listed, NULL, NULL };

/* An entry handed to what looks at it for another system's sake. */
static int entry_carried(void *ctx, const piclock_tree_entry *e)
{
    return piclock_portable_entry((piclock_portable *)ctx, e);
}

static const piclock_tree_events entries_carried = { entry_carried, NULL, NULL };

/* What was found, as Perl is given it: a list of [word, path], and for two
 * names that are one, [word, path, the other]. The list is freed. */
static SV *carried_told(pTHX_ piclock_carried *found)
{
    AV *all = newAV(), *one;
    size_t i;

    for (i = 0; i < found->count; i++) {
        one = newAV();
        av_push(one, newSVpv(piclock_portable_word(found->list[i].kind), 0));
        av_push(one, newSVpvn((const char *)found->list[i].path, found->list[i].len));
        if (found->list[i].other)
            av_push(one, newSVpvn((const char *)found->list[i].other, found->list[i].other_len));
        av_push(all, newRV_noinc((SV *)one));
    }
    piclock_carried_free(found);
    return newRV_noinc((SV *)all);
}

/* ---- a set of pictures, as a door is given it -------------------------------- */

/* The most clicks a set takes, and so the most a run of them holds. */
#define SET_CLICKS_MOST (PICLOCK_PICTURES_MAX * PICLOCK_CLICKS_MAX)

#define SET_NOT_A_LIST "%s: pictures are an array of 1 to 8 hashes, each with an image and its clicks"

/* One to eight pictures, each with its clicks, and what they came to. Where
 * a door that opens was given clicks and no picture, the pictures are the
 * file's own: alone is 1, and the clicks are a list for each picture or one
 * run for all of them. Every secret a door of sets holds is in here, and
 * set_done wipes it when the door is left, by a croak as by a return. */
typedef struct {
    offered         one[PICLOCK_PICTURES_MAX];
    SV             *radius_given[PICLOCK_PICTURES_MAX];
    uint32_t        radius[PICLOCK_PICTURES_MAX];
    size_t          count;
    SV             *passphrase, *run_given;
    int             alone, bake;
    piclock_click   run[SET_CLICKS_MOST + 1];
    size_t          run_count;
    uint8_t        *read[PICLOCK_PICTURES_MAX];
    const uint8_t  *inside[PICLOCK_PICTURES_MAX];
    piclock_picture pictures[PICLOCK_PICTURES_MAX];
    piclock_set     set;
} offered_set;

static void set_done(pTHX_ void *held)
{
    offered_set *s = (offered_set *)held;
    size_t i;

    for (i = 0; i < PICLOCK_PICTURES_MAX; i++)
        if (s->read[i])
            piclock_free(s->read[i]);
    piclock_wipe(s, sizeof *s);
    Safefree(s);
}

/* A set to fill. It is wiped and given back when the scope it was begun in
 * is left, so a door begins one between ENTER and LEAVE. */
static offered_set *set_begun(pTHX)
{
    offered_set *s;

    Newxz(s, 1, offered_set);
    SAVEDESTRUCTOR_X(set_done, s);
    return s;
}

/* The names and values of one picture of a list, read as a door's own are:
 * once each, kept alive, and sorted into slots by named_arguments. */
static void picture_arguments(pTHX_ const char *door, SV *entry, const named *known, I32 count, SV **slots)
{
    SV *pairs[16];
    HV *hv;
    HE *he;
    I32 n = 0;

    entry = settled(aTHX_ entry);
    if (!SvROK(entry) || SvTYPE(SvRV(entry)) != SVt_PVHV)
        croak(SET_NOT_A_LIST, door);
    hv = (HV *)sv_2mortal(SvREFCNT_inc(SvRV(entry)));
    (void)hv_iterinit(hv);
    while ((he = hv_iternext(hv)) != NULL) {
        /* A hash of more names than a picture has holds one that is not a
         * picture's, and the first of them that is come to is named. */
        if (n == 16)
            croak(SET_NOT_A_LIST, door);
        pairs[n++] = sv_mortalcopy(hv_iterkeysv(he));
        pairs[n++] = sv_2mortal(SvREFCNT_inc(hv_iterval(hv, he)));
    }
    named_arguments(aTHX_ door, pairs, n, known, count, slots);
}

/* First half of a door that takes a set: which pictures, by what names, and
 * the numbers that go with them. No secret is read yet. top is the door's
 * own image, image_bytes, image_hash, width, height and clicks, which are a
 * set of one, and list is its pictures. A door that opens takes clicks with
 * no image as well, and the pictures are then the file's own. Croaks. */
static void set_named(pTHX_ const char *door, offered_set *s, SV **top, SV *top_radius, SV *list,
                      SV *passphrase, int opens)
{
    static const named known[] = {
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "width", 0 }, { "height", 0 },
        { "clicks", 0 }, { "radius", 0 }
    };
    SV *slot[7];
    SV **item;
    AV *av;
    offered *o;
    IV given, i;
    size_t with = 0;

    s->passphrase = passphrase;
    if (list) {
        if (top[0] || top[1] || top[2] || top[3] || top[4] || top[5] || top_radius)
            croak("%s takes a list of pictures, or one image and its clicks, and not both", door);
        if (!SvROK(list) || SvTYPE(SvRV(list)) != SVt_PVAV)
            croak(SET_NOT_A_LIST, door);
        av    = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(list)));
        given = av_len(av) + 1;
        if (given < 1 || given > PICLOCK_PICTURES_MAX)
            croak(SET_NOT_A_LIST, door);
        for (i = 0; i < given; i++) {
            item = av_fetch(av, i, 0);
            if (!item)
                croak(SET_NOT_A_LIST, door);
            slot[6] = NULL;
            picture_arguments(aTHX_ door, sv_2mortal(SvREFCNT_inc(*item)), known, opens ? 6 : 7, slot);
            o = s->one + i;
            o->path = slot[0]; o->bytes = slot[1]; o->hash = slot[2]; o->width = slot[3]; o->height = slot[4];
            o->clicks = slot[5];
            s->radius_given[i] = slot[6];
            with += slot[0] || slot[1] || slot[2];
        }
        s->count = (size_t)given;
    } else {
        o = s->one;
        o->path = top[0]; o->bytes = top[1]; o->hash = top[2]; o->width = top[3]; o->height = top[4];
        o->clicks = top[5];
        s->radius_given[0] = top_radius;
        s->count = 1;
        with = top[0] || top[1] || top[2];
    }
    if (opens && !with && (list || s->one[0].clicks)) {
        s->alone = 1;
        for (i = 0; i < (IV)s->count; i++) {
            if (s->one[i].width || s->one[i].height)
                croak("%s: width and height go with an image", door);
            if (!s->one[i].clicks)
                croak("%s needs clicks", door);
        }
        if (!list)
            s->run_given = s->one[0].clicks;
        return;
    }
    if (opens && list && with != s->count)
        croak("%s: every picture of a list comes with its image, or none of them does", door);
    for (i = 0; i < (IV)s->count; i++) {
        offered_named(aTHX_ door, s->one + i);
        if (s->radius_given[i])
            s->radius[i] = number_named(aTHX_ door, "radius", s->radius_given[i]);
    }
}

/* First half, the clicks: a list for each picture, or one run for all of
 * them where the pictures are the file's own. Text is taken as a list is.
 * Croaks where they are not clicks, and what was read is wiped as the door
 * is left. */
static void set_clicks(pTHX_ const char *door, offered_set *s)
{
    SV *held[2 * (SET_CLICKS_MOST + 1)];
    const char *wrong = NULL, *text;
    SV *given = s->run_given;
    STRLEN len;
    size_t i;

    if (!given) {
        for (i = 0; !wrong && i < s->count; i++)
            wrong = offered_clicks(aTHX_ s->one + i);
    } else if (SvROK(given)) {
        wrong = clicks_read_into(aTHX_ given, held, s->run, SET_CLICKS_MOST, &s->run_count);
    } else {
        if (SvPOK(given)) {
            text = SvPVX_const(given);
            len  = SvCUR(given);
        } else {
            given = sv_mortalcopy(given);
            text  = SvPV_force(given, len);
        }
        if (piclock_clicks_parse(text, len, s->run, SET_CLICKS_MOST + 1, &s->run_count) != PICLOCK_OK)
            wrong = piclock_error_message(PICLOCK_E_CLICK_TEXT);
    }
    if (wrong)
        croak("%s: %s", door, wrong);
}

/* A picture that is bytes in memory: its hash, and its size where its own
 * header gives it. */
static void picture_of_bytes(const uint8_t *given, size_t len, picture *out)
{
    piclock_image_reader reader;
    piclock_image_info info;

    out->sized  = 0;
    out->width  = 0;
    out->height = 0;
    piclock_image_begin(&reader);
    piclock_image_feed(&reader, given, len);
    if (piclock_image_end(&reader, out->hash, &info) == PICLOCK_OK) {
        out->sized  = 1;
        out->width  = info.width;
        out->height = info.height;
    }
}

/* Second half: the passphrase of a set. NULL, or why it is not one. */
static SV *set_passphrase_at(pTHX_ const char *door, offered_set *s)
{
    STRLEN len;

    s->set.passphrase     = NULL;
    s->set.passphrase_len = 0;
    if (s->passphrase) {
        s->set.passphrase = bytes_at_or_null(s->passphrase, &len);
        if (!s->set.passphrase)
            return sv_2mortal(newSVpvf("%s: %s", door, changed_meanwhile));
        if (len < 1 || len > PICLOCK_PASSPHRASE_MAX)
            return sv_2mortal(newSVpvf("%s: a passphrase is 1 to 1024 bytes", door));
        s->set.passphrase_len = len;
    }
    return NULL;
}

/* Second half: every picture read, measured and pointed at, and the set as
 * the engine takes it. A picture that is to go inside is read from its file
 * once, and what is hashed is what goes in. NULL, or why there is no set,
 * in words of this call's own making. Runs no Perl code. */
static SV *set_at(pTHX_ const char *door, offered_set *s)
{
    static const uint8_t nothing[PICLOCK_HASH_BYTES];
    offered *o;
    piclock_picture *p;
    SV *wrong;
    const uint8_t *given;
    const char *why;
    STRLEN len;
    size_t read_len, i;
    int code, failed;

    s->set.pictures = s->pictures;
    s->set.count    = s->count;
    s->set.holds    = PICLOCK_HOLDS_ANY;
    s->set.inside   = s->alone || s->bake;
    s->set.run      = 0;
    wrong = set_passphrase_at(aTHX_ door, s);
    if (wrong)
        return wrong;
    if (s->alone) {
        for (i = 0; i < s->count; i++) {
            p = s->pictures + i;
            p->image_hash = nothing;
            p->clicks     = s->one[i].held;
            p->count      = s->one[i].secret.count;
            p->width      = 1;
            p->height     = 1;
        }
        if (s->run_given) {
            s->set.run         = 1;
            s->pictures->clicks = s->run;
            s->pictures->count  = s->run_count;
        }
        return NULL;
    }
    for (i = 0; i < s->count; i++) {
        o = s->one + i;
        p = s->pictures + i;
        if (s->bake && o->path) {
            given = bytes_at_or_null(o->path, &len);
            if (!given || strlen((const char *)given) != len)
                return sv_2mortal(newSVpvf("%s: %s", door, !given ? "an argument was changed while the others were being read"
                                                                 : "a path may not hold a zero byte"));
            code   = piclock_inside_file((const char *)given, &s->read[i], &read_len);
            failed = errno;
            if (code == PICLOCK_E_FILE)
                return sv_2mortal(newSVpvf("cannot read %s: %s", (const char *)given, Strerror(failed)));
            if (code == PICLOCK_E_INSIDE)
                return sv_2mortal(newSVpvf("%s: %s is not a picture that can go inside: one is 1 byte to 32 MiB", door, (const char *)given));
            if (code == PICLOCK_E_CHANGED)
                return sv_2mortal(newSVpvf("%s: %s changed while it was being read", door, (const char *)given));
            if (code != PICLOCK_OK)
                return sv_2mortal(newSVpvf("%s", piclock_error_message(code)));
            picture_of_bytes(s->read[i], read_len, &o->shown);
            why = picture_sized(&o->shown, o->sized, &o->width_px, &o->height_px);
            if (why)
                return sv_2mortal(newSVpvf("%s: %s", door, why));
            s->inside[i] = s->read[i];
            p->inside    = (uint32_t)read_len;
        } else {
            wrong = offered_at(aTHX_ door, o);
            if (wrong)
                return wrong;
            if (s->bake) {
                /* Whoever opens the file has the picture's bytes and
                 * nothing said beside them. */
                if (!o->shown.sized)
                    return sv_2mortal(newSVpvf("%s: a picture that goes inside is one whose size can be read from its own bytes", door));
                given = bytes_at_or_null(o->bytes, &len);
                if (!given)
                    return sv_2mortal(newSVpvf("%s: an argument was changed while the others were being read", door));
                if (len > PICLOCK_INSIDE_ONE_MAX)
                    return sv_2mortal(newSVpvf("%s: a picture that goes inside is 1 byte to 32 MiB", door));
                s->inside[i] = given;
                p->inside    = (uint32_t)len;
            }
        }
        p->image_hash = o->shown.hash;
        p->clicks     = o->held;
        p->count      = o->secret.count;
        p->width      = o->width_px;
        p->height     = o->height_px;
        p->radius     = s->radius_given[i] ? s->radius[i] : piclock_clicks_default_radius(o->width_px, o->height_px);
    }
    return NULL;
}

/* Second half, for a rekey that keeps the pictures a file has inside it and
 * was told of no others: they are read out of the file, which anyone may
 * do, and are the new set's pictures, with the clicks that were offered for
 * the old. Where the file has none inside, or cannot be read, or was
 * offered clicks that are not as many as it takes, the new set is one that
 * holds nothing: the engine refuses the old set for what is wrong with it
 * before it looks at the new. */
static SV *set_own(pTHX_ const char *door, const offered_set *was, offered_set *now, const char *file,
                   const piclock_front_info *info)
{
    static const uint8_t nothing[PICLOCK_HASH_BYTES];
    uint8_t *bytes[PICLOCK_PICTURES_MAX];
    size_t len[PICLOCK_PICTURES_MAX], count = 0, all = 0, at = 0, i;
    piclock_picture *p;
    SV *wrong;
    int fits;

    now->set.pictures = now->pictures;
    now->set.count    = 1;
    now->set.holds    = PICLOCK_HOLDS_ANY;
    now->set.inside   = 0;
    now->set.run      = 0;
    wrong = set_passphrase_at(aTHX_ door, now);
    if (wrong)
        return wrong;
    memset(bytes, 0, sizeof bytes);
    p = now->pictures;
    p->image_hash = nothing;
    p->clicks     = now->run;
    p->count      = 0;
    p->width      = 1;
    p->height     = 1;
    if (!info || piclock_pictures(file, NULL, 0, NULL, bytes, len, &count) != PICLOCK_OK || !count)
        return NULL;
    for (i = 0; i < count; i++) {
        now->read[i] = bytes[i];
        all += info->clicks[i];
    }
    fits = was->run_given ? all == was->run_count : was->count == count;
    for (i = 0; i < count; i++) {
        p = now->pictures + i;
        picture_of_bytes(bytes[i], len[i], &now->one[i].shown);
        p->image_hash = now->one[i].shown.hash;
        p->width      = now->one[i].shown.sized ? now->one[i].shown.width : 1;
        p->height     = now->one[i].shown.sized ? now->one[i].shown.height : 1;
        p->radius     = piclock_clicks_default_radius(p->width, p->height);
        if (!fits) {
            p->clicks = now->run;
            p->count  = 0;
        } else if (was->run_given) {
            p->clicks = was->run + at;
            p->count  = info->clicks[i];
        } else {
            p->clicks = was->one[i].held;
            p->count  = was->one[i].secret.count;
        }
        at += info->clicks[i];
        if (now->bake) {
            now->inside[i] = bytes[i];
            p->inside      = (uint32_t)len[i];
        }
    }
    now->set.count  = count;
    now->set.inside = now->bake;
    return NULL;
}

/* A word for what a locked file holds. */
static const char *holds_word(int holds)
{
    return holds == PICLOCK_HOLDS_FILE ? "file" : holds == PICLOCK_HOLDS_BYTES ? "bytes" : "directory";
}

/* ---- the doors of a locked file of any kind ---------------------------------- */

#define SET_RADIUS_WORDS "%s: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image"
#define SET_INSIDE_WORDS "%s: a picture that goes inside is 1 byte to 32 MiB, and all of them together are at most 64 MiB"
#define SET_COUNT_WORDS  "%s: a list of pictures takes at least 4 clicks in all, and each picture 1 to 16"
#define SET_NAME_WORDS   "%s: the name kept for a file is 1 to 255 bytes with no / and no zero byte in it, and is neither . nor .."

/* lock, for what is not a directory locked with one picture that stays
 * outside: one file, bytes, a list of pictures, pictures inside. slot is in
 * the order of the door's table. */
static SV *lock_general(pTHX_ const char *door, SV **slot)
{
    offered_set *s;
    piclock_what what;
    piclock_cost cost;
    piclock_lock_options options;
    piclock_report report;
    piclock_notes notes;
    SV *wrong, *answer;
    HV *said;
    const char *to = NULL;
    uint8_t *locked = NULL;
    size_t locked_len = 0, i, last = 0;
    STRLEN len = 0, name_len = 0;
    int code, why, taking;

    if ((slot[0] != NULL) + (slot[14] != NULL) + (slot[15] != NULL) != 1)
        croak("%s takes one of directory, file and data", door);
    if (!slot[1] && !slot[15])
        croak("%s needs to", door);
    if (slot[18] && !slot[14])
        croak("%s: name is for a file", door);
    taking = slot[13] && SvTRUE(slot[13]);
    if (taking && !slot[0])
        croak("%s: remove is for a directory", door);
    ENTER;
    s = set_begun(aTHX);
    s->bake = slot[17] && SvTRUE(slot[17]);
    set_named(aTHX_ door, s, slot + 2, slot[9], slot[16], slot[8], 0);
    for (i = 0; s->bake && i < s->count; i++)
        if (s->one[i].hash)
            croak("%s: a picture that goes inside comes as image or image_bytes, for its hash is not the picture", door);
    container_cost_from(aTHX_ door, slot[10], slot[11], slot[12], s->bake && !slot[8], &cost);
    set_clicks(aTHX_ door, s);
    /* From here no Perl code runs. */
    memset(&what, 0, sizeof what);
    if (slot[15]) {
        what.holds = PICLOCK_HOLDS_BYTES;
        what.bytes = bytes_at(aTHX_ slot[15], &len);
        what.len   = len;
        if (what.len > PICLOCK_BYTES_MAX)
            croak("%s: data is at most 64 MiB", door);
    } else {
        what.holds = slot[0] ? PICLOCK_HOLDS_DIRECTORY : PICLOCK_HOLDS_FILE;
        what.path  = path_at(aTHX_ slot[0] ? slot[0] : slot[14]);
    }
    if (slot[1])
        to = path_at(aTHX_ slot[1]);
    if ((!slot[15] && !what.path) || (slot[1] && !to))
        croak("%s: a path may not hold a zero byte", door);
    /* A file keeps the last part of its path as its name, or the name it
     * is given here. The empty name is no name, and it then keeps none. */
    if (slot[18]) {
        what.name     = bytes_at(aTHX_ slot[18], &name_len);
        what.name_len = name_len;
        what.nameless = name_len == 0;
        if (name_len && !piclock_name_fits(what.name, what.name_len))
            croak(SET_NAME_WORDS, door);
    }
    wrong = set_at(aTHX_ door, s);
    if (wrong)
        croak("%" SVf, SVfARG(wrong));
    memset(&notes, 0, sizeof notes);
    options.note     = piclock_notes_note;
    options.note_ctx = &notes;
    options.remove   = taking;
    code = piclock_lock_set(&what, to, &s->set, s->set.inside ? s->inside : NULL, &cost, NULL, &options,
                            to ? NULL : &locked, to ? NULL : &locked_len, &report);
    why  = errno;
    if (code == PICLOCK_E_ARGUMENT && slot[14] && !slot[18]
        && !piclock_name_fits((const uint8_t *)piclock_name_of(what.path, &last), last)) {
        /* The file was read, and the last part of its path is no name that
         * can be kept. */
        piclock_notes_free(&notes);
        croak(SET_NAME_WORDS, door);
    }
    if (code == PICLOCK_E_ARGUMENT || code == PICLOCK_E_INSIDE || (code == PICLOCK_E_CLICK_COUNT && s->count > 1)) {
        piclock_notes_free(&notes);
        croak(code == PICLOCK_E_ARGUMENT ? SET_RADIUS_WORDS : code == PICLOCK_E_INSIDE ? SET_INSIDE_WORDS : SET_COUNT_WORDS, door);
    }
    if (code != PICLOCK_OK)
        container_refused(aTHX_ door, code, why, &report, &notes, what.path, NULL, to, cost.memory_kib);
    if (!to) {
        /* Bytes in and bytes out: the locked file itself is the answer. */
        answer = newSVpvn((const char *)locked, locked_len);
        piclock_free(locked);
        piclock_notes_free(&notes);
    } else {
        said = newHV();
        (void)hv_stores(said, "records", newSVnv((NV)report.records));
        (void)hv_stores(said, "bytes", newSVnv((NV)report.bytes));
        (void)hv_stores(said, "length", newSVnv((NV)report.length));
        if (taking) {
            (void)hv_stores(said, "removed", newSVnv((NV)report.removed));
            (void)hv_stores(said, "kept", newSVnv((NV)report.kept));
        }
        if (report.named)
            (void)hv_stores(said, "name", newSVpvn((const char *)report.name, report.name_len));
        (void)hv_stores(said, "told", notes_told(aTHX_ &notes));
        answer = newRV_noinc((SV *)said);
    }
    LEAVE;
    return answer;
}

enum { DOOR_UNLOCK = 0, DOOR_VERIFY, DOOR_LIST };

/* The path of a file that an unlock made under its own name, or was about
 * to: in the directory it was given as to, or beside the locked file. A
 * scalar of this call's own making, which outlasts a croak. */
static SV *made_under(pTHX_ const char *from, const char *to, const piclock_report *report)
{
    char *path = to ? piclock_path_under(to, report->name, report->name_len)
                    : piclock_path_beside(from, report->name, report->name_len);
    SV *made;

    if (!path)
        croak("%s", piclock_error_message(PICLOCK_E_MEMORY));
    made = sv_2mortal(newSVpv(path, 0));
    piclock_free(path);
    return made;
}

/* unlock, verify and list, whatever the file holds and whatever opens it. */
static SV *opened_general(pTHX_ int which, SV **args, I32 items)
{
    static const named known[] = {
        { "from", 1 }, { "locked", 1 }, { "to", 1 },
        { "image", 1 }, { "image_bytes", 1 }, { "image_hash", 1 }, { "width", 0 }, { "height", 0 },
        { "clicks", 0 }, { "passphrase", 1 }, { "pictures", 0 }, { "portable", 0 }
    };
    const char *door = which == DOOR_UNLOCK ? "unlock" : which == DOOR_VERIFY ? "verify" : "list";
    SV *slot[12], *wrong, *answer, *under = NULL;
    offered_set *s;
    piclock_front_info info;
    piclock_report report;
    piclock_notes notes;
    piclock_carried found;
    piclock_portable *carried = NULL;
    int portable, beside = 0;
    const char *from = NULL, *to = NULL;
    const uint8_t *locked = NULL;
    uint8_t *bytes = NULL;
    size_t bytes_len = 0;
    STRLEN locked_len = 0;
    AV *all = NULL;
    HV *said;
    int code, why;

    named_arguments(aTHX_ door, args, items, known, 12, slot);
    if ((slot[0] != NULL) == (slot[1] != NULL))
        croak("%s takes one of from and locked", door);
    if (which != DOOR_UNLOCK && slot[2])
        croak("%s takes no to", door);
    if (which != DOOR_VERIFY && slot[11])
        croak("%s takes no portable", door);
    portable = slot[11] && SvTRUE(slot[11]);
    ENTER;
    s = set_begun(aTHX);
    set_named(aTHX_ door, s, slot + 3, NULL, slot[10], slot[9], 1);
    set_clicks(aTHX_ door, s);
    /* From here no Perl code runs: what a list tells of is gathered into
     * scalars of this call's own making, and they are given only if the
     * whole of the file proved sound. */
    if (slot[0])
        from = path_at(aTHX_ slot[0]);
    else
        locked = bytes_at(aTHX_ slot[1], &locked_len);
    if (slot[2])
        to = path_at(aTHX_ slot[2]);
    if ((slot[0] && !from) || (slot[2] && !to))
        croak("%s: a path may not hold a zero byte", door);
    wrong = set_at(aTHX_ door, s);
    if (wrong)
        croak("%" SVf, SVfARG(wrong));
    memset(&notes, 0, sizeof notes);
    piclock_carried_begin(&found);
    if (which == DOOR_UNLOCK) {
        /* With nowhere to put it, one file that keeps its name is made
         * under that name beside the locked file, which says to anyone that
         * it is such a file. Of anything else what comes back is bytes, and
         * a file that holds another thing is refused before anything is
         * derived. */
        beside = !to && from && piclock_info_set(from, NULL, 0, NULL, &info, NULL) == PICLOCK_OK
              && info.holds == PICLOCK_HOLDS_FILE && info.named;
        s->set.holds = to || beside ? PICLOCK_HOLDS_ANY : PICLOCK_HOLDS_BYTES;
        if (beside)
            code = piclock_unlock_beside(from, &s->set, NULL, piclock_notes_note, &notes, &report);
        else
            code = piclock_unlock_set(from, locked, locked_len, to, &s->set, NULL, piclock_notes_note, &notes,
                                      to ? NULL : &bytes, to ? NULL : &bytes_len, &report);
    } else if (which == DOOR_LIST) {
        all  = (AV *)sv_2mortal((SV *)newAV());
        code = piclock_verify_set(from, locked, locked_len, &s->set, NULL, &entries_listed, all, &report);
    } else if (portable && piclock_portable_begin(&carried, piclock_carried_note, &found) != PICLOCK_OK) {
        code = PICLOCK_E_MEMORY;
    } else {
        /* With portable every entry is also looked at for what another
         * system would not take as it is, and what is found is kept until
         * the whole of the file has proved sound. */
        code = piclock_verify_set(from, locked, locked_len, &s->set, NULL,
                                  carried ? &entries_carried : NULL, carried, &report);
    }
    why = errno;
    if (carried) {
        if (code == PICLOCK_OK)
            code = piclock_portable_end(carried, NULL);
        /* One file is in no tree: it has a time, and the name it kept. */
        if (code == PICLOCK_OK && report.holds == PICLOCK_HOLDS_FILE)
            code = piclock_portable_file(report.name, report.name_len, report.seconds, piclock_carried_note, &found);
        piclock_portable_free(carried);
        if (code != PICLOCK_OK)
            piclock_carried_free(&found);
    }
    if (code == PICLOCK_E_HOLDS && which == DOOR_UNLOCK && !to && !beside) {
        /* Asked for with nowhere to put it: said as the door's own need. */
        piclock_notes_free(&notes);
        code = piclock_info_set(from, locked, locked_len, NULL, &info, NULL);
        croak("%s needs to: what is locked is %s, and only bytes are handed back", door,
              code == PICLOCK_OK && info.holds == PICLOCK_HOLDS_FILE ? "one file" : "a directory");
    }
    /* A file made under its own name is spoken of by the path that makes. */
    if (which == DOOR_UNLOCK && report.into)
        under = made_under(aTHX_ from, to, &report);
    if (code != PICLOCK_OK)
        container_refused(aTHX_ door, code, why, &report, &notes, NULL, from, under ? SvPVX_const(under) : to, 0);
    if (which == DOOR_UNLOCK && !to && !beside) {
        piclock_notes_free(&notes);
        answer = newSVpvn((const char *)bytes, bytes_len);
        piclock_wipe(bytes, bytes_len);
        piclock_free(bytes);
    } else if (which == DOOR_LIST) {
        piclock_notes_free(&notes);
        /* One file, and bytes, are one entry: a file by the name it kept,
         * or by none. */
        if (report.holds != PICLOCK_HOLDS_DIRECTORY) {
            said = newHV();
            (void)hv_stores(said, "type", newSVpv(holds_word(report.holds), 0));
            (void)hv_stores(said, "path", newSVpvn((const char *)report.name, report.named ? report.name_len : 0));
            if (report.holds == PICLOCK_HOLDS_FILE) {
                (void)hv_stores(said, "mode", newSVuv(report.mode));
                (void)hv_stores(said, "mtime", newSVnv((NV)report.seconds));
                (void)hv_stores(said, "nanoseconds", newSVuv(report.nanoseconds));
            }
            (void)hv_stores(said, "size", newSVnv((NV)report.bytes));
            av_push(all, newRV_noinc((SV *)said));
        }
        answer = newRV_inc((SV *)all);
    } else {
        said = newHV();
        (void)hv_stores(said, "records", newSVnv((NV)report.records));
        (void)hv_stores(said, "bytes", newSVnv((NV)report.bytes));
        (void)hv_stores(said, "holds", newSVpv(holds_word(report.holds), 0));
        if (report.named)
            (void)hv_stores(said, "name", newSVpvn((const char *)report.name, report.name_len));
        if (under)
            (void)hv_stores(said, "to", SvREFCNT_inc_simple_NN(under));
        if (which == DOOR_VERIFY) {
            piclock_notes_free(&notes);
            (void)hv_stores(said, "length", newSVnv((NV)report.length));
            if (portable)
                (void)hv_stores(said, "told", carried_told(aTHX_ &found));
        } else {
            /* What an unlock could not give back as it was: the times this
             * system's clock cannot hold, each by its path. */
            (void)hv_stores(said, "times", newSVnv((NV)report.times));
            (void)hv_stores(said, "told", notes_told(aTHX_ &notes));
        }
        answer = newRV_noinc((SV *)said);
    }
    LEAVE;
    return answer;
}

/* Whether a rekey can be made where the file stands, by a new header over
 * the old: a directory locked with one picture that stays outside. What
 * cannot be read is left to the door that would have had it, which says
 * what is wrong with it. */
static int rekey_in_place(pTHX_ SV *file)
{
    piclock_front_info info;
    const char *path = path_at(aTHX_ file);

    if (!path || piclock_info_set(path, NULL, 0, NULL, &info, NULL) != PICLOCK_OK)
        return 1;
    return info.holds == PICLOCK_HOLDS_DIRECTORY && info.pictures == 1 && !info.inside;
}

/* rekey, for every file and every set that the door in place is not for:
 * a new file is made beside the old and takes its name. slot is in the
 * order of the door's table. */
static SV *rekey_general(pTHX_ const char *door, SV **slot)
{
    offered_set *was, *now;
    piclock_front_info info;
    piclock_cost cost;
    piclock_report report;
    piclock_notes notes;
    SV *top[6], *wrong;
    const char *file;
    size_t i;
    int code, why, known, stated, plainly;

    ENTER;
    was = set_begun(aTHX);
    now = set_begun(aTHX);
    set_named(aTHX_ door, was, slot + 1, NULL, slot[19], slot[7], 1);
    /* The new set is said in full, or is not said and is then the old one:
     * the same pictures and the same clicks. One image and its clicks at
     * the top of the call fall back on the old ones, as they always have,
     * where the old were given that way. A passphrase is not carried over:
     * none named is none. */
    plainly = !slot[19] && !was->alone;
    stated  = slot[20] || slot[8] || slot[9] || slot[10] || slot[13];
    if (slot[20]) {
        if (slot[8] || slot[9] || slot[10] || slot[11] || slot[12] || slot[13] || slot[15])
            croak("%s takes a list of new pictures, or one new image and its clicks, and not both", door);
        memset(top, 0, sizeof top);
        set_named(aTHX_ door, now, top, NULL, slot[20], slot[14], 0);
    } else if (stated) {
        if (slot[8] || slot[9] || slot[10]) {
            top[0] = slot[8]; top[1] = slot[9]; top[2] = slot[10]; top[3] = slot[11]; top[4] = slot[12];
        } else if (!plainly) {
            croak("%s: new clicks for the pictures of a list, or for a file's own, are given in new_pictures", door);
        } else {
            if (slot[11] || slot[12])
                croak("%s: new_width and new_height go with a new picture", door);
            top[0] = slot[1]; top[1] = slot[2]; top[2] = slot[3]; top[3] = slot[4]; top[4] = slot[5];
        }
        top[5] = slot[13] ? slot[13] : plainly ? slot[6] : NULL;
        if (!top[5])
            croak("%s needs new_clicks with a new image", door);
        set_named(aTHX_ door, now, top, slot[15], NULL, slot[14], 0);
    } else {
        if (slot[11] || slot[12])
            croak("%s: new_width and new_height go with a new picture", door);
        if (slot[15] && was->count != 1)
            croak("%s: a radius for each picture of a list is given in new_pictures", door);
        now->passphrase = slot[14];
        if (slot[15])
            now->radius[0] = number_named(aTHX_ door, "radius", slot[15]);
    }
    /* Not said, the pictures stay where they are: inside a file that has
     * them, and outside one that does not. */
    now->bake = slot[21] ? SvTRUE(slot[21]) : !stated && was->alone;
    for (i = 0; now->bake && i < (stated ? now->count : was->count); i++)
        if ((stated ? now : was)->one[i].hash)
            croak("%s: a picture that goes inside comes as image or image_bytes, for its hash is not the picture", door);
    container_cost_from(aTHX_ door, slot[16], slot[17], slot[18], now->bake && !slot[14], &cost);
    set_clicks(aTHX_ door, was);
    if (stated)
        set_clicks(aTHX_ door, now);
    /* From here no Perl code runs. */
    file = path_at(aTHX_ slot[0]);
    if (!file)
        croak("%s: a path may not hold a zero byte", door);
    wrong = set_at(aTHX_ door, was);
    known = piclock_info_set(file, NULL, 0, NULL, &info, NULL) == PICLOCK_OK;
    if (!wrong && stated) {
        wrong = set_at(aTHX_ door, now);
    } else if (!wrong && was->alone) {
        wrong = set_own(aTHX_ door, was, now, file, known ? &info : NULL);
    } else if (!wrong) {
        /* The same pictures, given again as they were, and the clicks that
         * were read for the old. */
        now->count = was->count;
        for (i = 0; i < was->count; i++)
            now->one[i] = was->one[i];
        now->radius_given[0] = slot[15];
        wrong = set_at(aTHX_ door, now);
    }
    if (wrong)
        croak("%" SVf, SVfARG(wrong));
    memset(&notes, 0, sizeof notes);
    code = piclock_rekey_set(file, &was->set, NULL, &now->set, now->set.inside ? now->inside : NULL, &cost, &report);
    why  = errno;
    if (code == PICLOCK_E_ARGUMENT || code == PICLOCK_E_INSIDE || (code == PICLOCK_E_CLICK_COUNT && now->set.count > 1))
        croak(code == PICLOCK_E_ARGUMENT ? SET_RADIUS_WORDS : code == PICLOCK_E_INSIDE ? SET_INSIDE_WORDS : SET_COUNT_WORDS, door);
    if (code != PICLOCK_OK)
        container_refused(aTHX_ door, code, why, &report, &notes, NULL, file, file, cost.memory_kib);
    LEAVE;
    return SvREFCNT_inc_simple_NN(&PL_sv_yes);
}

/* For the tests of what a failure leaves: the steps of one call are
 * counted, and at one of them the step is refused, or the process is ended,
 * or a byte of a file is changed, or a byte is added to one (which makes it
 * if it was not there). Tests only, and not per interpreter. */
enum { STEPS_COUNT = 0, STEPS_FAIL, STEPS_KILL, STEPS_CORRUPT, STEPS_APPEND };

static int   steps_seen[256];
static int   steps_count = 0, steps_at = 0, steps_how = STEPS_COUNT;
static char *steps_file = NULL;

static int container_stepping(void *ctx, int step)
{
    FILE *file;
    int byte;

    PERL_UNUSED_ARG(ctx);
    if (steps_count < 256)
        steps_seen[steps_count] = step;
    steps_count++;
    if (steps_count != steps_at)
        return 0;
    switch (steps_how) {
    case STEPS_FAIL:
        return ENOSPC;
#ifdef PICLOCK_HAVE_OPENAT
    case STEPS_KILL:
        kill(getpid(), SIGKILL);
        return 0;
#endif
    case STEPS_CORRUPT:
        file = steps_file ? fopen(steps_file, "r+b") : NULL;
        if (file) {
            if (fseek(file, 400, SEEK_SET) == 0 && (byte = fgetc(file)) != EOF
                && fseek(file, 400, SEEK_SET) == 0)
                fputc(byte ^ 1, file);
            fclose(file);
        }
        return 0;
    case STEPS_APPEND:
        file = steps_file ? fopen(steps_file, "ab") : NULL;
        if (file) {
            fputc('!', file);
            fclose(file);
        }
        return 0;
    default:
        return 0;
    }
}

static const char *step_name(int step)
{
    switch (step) {
    case PICLOCK_STEP_MAKE:    return "make";
    case PICLOCK_STEP_WRITE:   return "write";
    case PICLOCK_STEP_SYNC:    return "sync";
    case PICLOCK_STEP_CHECK:   return "check";
    case PICLOCK_STEP_PUBLISH: return "publish";
    case PICLOCK_STEP_PIECE:   return "piece";
    case PICLOCK_STEP_BACKUP:  return "backup";
    case PICLOCK_STEP_HEADER:  return "header";
    case PICLOCK_STEP_DONE:    return "done";
    case PICLOCK_STEP_REMOVE:  return "remove";
    default:                   return "?";
    }
}

/* ---- a terminal that is not there, for the tests of the picker ------------ */

enum { STEP_BYTES, STEP_SIZE, STEP_STOP };

/* What such a terminal does next: bytes that come one after another with no
 * wait between them, as the bytes of one key or of one press do, or a change
 * of its size, or the signal that ends a process. */
typedef struct {
    int            kind;
    const uint8_t *bytes;
    size_t         len;
    uint32_t       cols, rows;
} script_step;

typedef struct {
    script_step *steps;
    size_t       count, at, within;
    uint32_t     cols, rows, cell_wide, cell_high;
    uint8_t     *said;
    size_t       said_len, said_room;
    IV           writes;
} scripted_terminal;

static void scripted_size(void *ctx, uint32_t *cols, uint32_t *rows, uint32_t *cell_wide, uint32_t *cell_high)
{
    scripted_terminal *t = (scripted_terminal *)ctx;

    *cols      = t->cols;
    *rows      = t->rows;
    *cell_wide = t->cell_wide;
    *cell_high = t->cell_high;
}

/* After the last byte of a step there is a wait, which is how an escape
 * typed by itself is told from the escape that begins a press. */
static int scripted_read(void *ctx, uint8_t *byte, int wait)
{
    scripted_terminal *t = (scripted_terminal *)ctx;
    script_step *step;

    for (;;) {
        if (t->at >= t->count)
            return PICLOCK_PICKER_ENDED;
        step = &t->steps[t->at];
        if (step->kind == STEP_SIZE) {
            t->cols = step->cols;
            t->rows = step->rows;
            t->at++;
            return PICLOCK_PICKER_RESIZED;
        }
        if (step->kind == STEP_STOP) {
            t->at++;
            return PICLOCK_PICKER_STOPPED;
        }
        if (t->within < step->len) {
            *byte = step->bytes[t->within++];
            return PICLOCK_PICKER_BYTE;
        }
        t->at++;
        t->within = 0;
        if (wait >= 0)
            return PICLOCK_PICKER_QUIET;
    }
}

/* All that is written is kept. writes is how many more times it can be
 * written to before it fails, or under 0 for as many as are asked. */
static int scripted_write(void *ctx, const uint8_t *bytes, size_t len)
{
    scripted_terminal *t = (scripted_terminal *)ctx;
    uint8_t *grown;

    if (t->writes == 0)
        return 0;
    if (t->writes > 0)
        t->writes--;
    if (len > t->said_room - t->said_len) {
        grown = (uint8_t *)realloc(t->said, (t->said_room + len) * 2 + 1024);
        if (!grown)
            return 0;
        t->said      = grown;
        t->said_room = (t->said_room + len) * 2 + 1024;
    }
    memcpy(t->said + t->said_len, bytes, len);
    t->said_len += len;
    return 1;
}

/* A view from the numbers a test gives: the picture's width, height and
 * turn and the cells, which is the whole picture. After those, either the
 * width and height of a cell in pixels, which is the whole picture kept to
 * its shape on such cells, or the place to look nearer at, the radius, and
 * how many columns a click's reach is drawn across. 0 when there is no such
 * view. */
static int view_from(pTHX_ const char *door, SV **args, I32 count, piclock_view *view)
{
    static const char *const names[9] = { "width", "height", "turn", "cols", "rows", "u", "v", "radius", "reach" };
    uint32_t n[9];
    I32 i;

    if (count != 5 && count != 7 && count != 9)
        croak("%s takes a width, a height, a turn, the columns and the rows, and after them nothing, or the size of a cell, or a place, a radius and a reach", door);
    for (i = 0; i < count; i++)
        n[i] = number_named(aTHX_ door, count == 7 && i > 4 ? (i == 5 ? "the width of a cell" : "the height of a cell") : names[i],
                            settled(aTHX_ args[i]));
    if (n[2] > 8)
        n[2] = 0;
    if (count == 9)
        return piclock_view_near(view, n[0], n[1], (int)n[2], n[3], n[4], n[5], n[6], n[7], n[8]);
    return piclock_view_whole(view, n[0], n[1], (int)n[2], n[3], n[4], count == 7 ? n[5] : 0, count == 7 ? n[6] : 0);
}

/* ---- a load that is refused ------------------------------------------------ */

/* The hash, the password hash and the seal are those of
 * Crypt::Symmetric::Primitives, and the engine reaches them through a table
 * that is asked for as this loads. Where the table cannot be had the load
 * croaks. By then perl has been given every function below, and a program
 * that caught the croak can still call one. So that such a call croaks as
 * the load did, where it would follow a pointer that was never set, the
 * engine holds this table until it is given the real one. Every member of
 * it refuses. */
#define NOT_LOADED "Picture::Lock did not load: Crypt::Symmetric::Primitives gave it no table of functions it can use"

/* Each takes what the one it stands in for takes, and uses none of it. */
#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-parameter"
#endif
#define REFUSING(type, name, taking) \
    static type refuse_##name taking { dTHX; croak("%s", NOT_LOADED); return (type)0; }
#define REFUSING_VOID(name, taking) \
    static void refuse_##name taking { dTHX; croak("%s", NOT_LOADED); }

REFUSING(int, blake2b, (void *out, size_t outlen, const void *in, size_t len, const void *key, size_t keylen))
REFUSING(int, blake2b_init, (symprim_abi_blake2b *state, size_t outlen, const void *key, size_t keylen,
                             const uint8_t *salt, const uint8_t *personal))
REFUSING_VOID(blake2b_update, (symprim_abi_blake2b *state, const void *in, size_t len))
REFUSING_VOID(blake2b_final, (symprim_abi_blake2b *state, void *out))
REFUSING(int, argon2id, (const symprim_abi_argon2 *in, uint8_t *tag, size_t tag_len))
REFUSING(int, aead_seal, (uint8_t *out, uint8_t *tag, const uint8_t *in, size_t len,
                          const uint8_t *ad, size_t ad_len, const uint8_t *nonce, const uint8_t *key))
REFUSING(int, aead_open, (uint8_t *out, const uint8_t *in, size_t len, const uint8_t *tag,
                          const uint8_t *ad, size_t ad_len, const uint8_t *nonce, const uint8_t *key))
REFUSING(int, random_bytes, (void *buf, size_t len))
REFUSING_VOID(wipe, (void *buf, size_t len))
REFUSING(int, equal, (const void *a, const void *b, size_t len))
REFUSING(int, lock_memory, (void *buf, size_t len))
REFUSING(int, unlock_memory, (void *buf, size_t len))
REFUSING(const char *, error_message, (int code))

#if defined(__GNUC__) || defined(__clang__)
#pragma GCC diagnostic pop
#endif

static const symprim_abi refusing = {
    SYMPRIM_ABI_VERSION, (uint32_t)sizeof(symprim_abi),
    refuse_blake2b, refuse_blake2b_init, refuse_blake2b_update, refuse_blake2b_final,
    refuse_argon2id, refuse_aead_seal, refuse_aead_open,
    refuse_random_bytes, refuse_wipe, refuse_equal, refuse_lock_memory, refuse_unlock_memory,
    refuse_error_message
};

MODULE = Picture::Lock  PACKAGE = Picture::Lock

PROTOTYPES: DISABLE

BOOT:
{
    /* The table is asked for here, once, as symprim_abi.h says to ask. Where
     * Crypt::Symmetric::Primitives is missing, or its table is of an earlier
     * version or shorter than the one this was compiled against, this does
     * not load and says why, and the engine is left the table that refuses.
     * A new interpreter thread does not come back here and has no need to:
     * the table is one a process and is never written to. An interpreter
     * that loads this for itself does come back, and must not take the
     * table from under another that is using it, so the one that refuses is
     * set only where there is none. */
    SV *at;

    if (!piclock_primitives)
        piclock_set_primitives(&refusing);
    at = eval_pv(Perl_form(aTHX_
        "require Crypt::Symmetric::Primitives;"
        " Crypt::Symmetric::Primitives::_abi_ptr(%lu, %lu)",
        (unsigned long)SYMPRIM_ABI_VERSION,
        (unsigned long)sizeof(symprim_abi)), TRUE);
    if (piclock_set_primitives(INT2PTR(const symprim_abi *, SvUV(at))) != PICLOCK_OK)
        croak("Picture::Lock: Crypt::Symmetric::Primitives handed over no table that can be used");

    /* The decoders are Image::Pixels', and its table is asked for softly.
     * Nothing that locks or unlocks draws a picture. So where that module is
     * missing, or its table is of an earlier version or shorter than the one
     * this was compiled against, this loads all the same and the engine has
     * no decoders: whatever is asked to show a picture then says, in words,
     * that it cannot (pixels.h). A decoder is never between a person and a
     * file they locked. What the asking leaves in $@ is the asking's own and
     * is put back as it was found. A table that is there is never taken
     * away here, so an interpreter that cannot find the module does not take
     * it from another that could. */
    ENTER;
    SAVETMPS;
    save_scalar(PL_errgv);
    at = eval_pv(Perl_form(aTHX_
        "require Image::Pixels;"
        " Image::Pixels::_abi_ptr(%lu, %lu)",
        (unsigned long)IMGPIX_ABI_VERSION,
        (unsigned long)sizeof(imgpix_abi)), FALSE);
    if (!SvTRUE(ERRSV) && SvOK(at) && SvUV(at))
        (void)piclock_set_pixels(INT2PTR(const imgpix_abi *, SvUV(at)));
    FREETMPS;
    LEAVE;
}

INCLUDE: xs/services.xs

INCLUDE: xs/lz4.xs

INCLUDE: xs/image.xs

INCLUDE: xs/clicks.xs

INCLUDE: xs/keys.xs

INCLUDE: xs/password.xs

INCLUDE: xs/tree.xs

INCLUDE: xs/stream.xs

INCLUDE: xs/container.xs

INCLUDE: xs/abi.xs

INCLUDE: xs/pixels.xs

INCLUDE: xs/cli.xs

INCLUDE: xs/picker.xs

INCLUDE: xs/calibrate.xs

INCLUDE: xs/portable.xs
