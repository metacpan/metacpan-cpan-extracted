#define PERL_NO_GET_CONTEXT
/* Where perl was built to keep a heap for each interpreter, XSUB.h turns
 * malloc, realloc and free into calls that need an interpreter in hand.
 * imgpix.h names the three members of its allocator by those names, and the
 * engine's memory is never perl's. So the plain ones are the right ones. */
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "imgpix/config.h"
#include "imgpix/imgpix.h"
#include "imgpix/abi.h"
#include "imgpix/encode.h"
#include "imgpix/exif.h"
#include "imgpix/image.h"
#include "imgpix/meta.h"
#include "imgpix/pixels.h"
#include "imgpix/wipe.h"

#include <errno.h>
#include <stdint.h>

/* ---- hooks for tests ------------------------------------------------------ */

/* An allocator a test can make fail on the Nth call, and that counts what is
 * still held. Not per interpreter: tests only.
 *
 * New memory is handed out full of a pattern and never of noughts. Memory
 * fresh from the system is noughts more often than not, and a decoder that
 * read what it had not written, or gave back a pointer it had never set,
 * would be right by luck on the machine it was tried on.
 *
 * When it fails it leaves the system's number for no memory behind it, as
 * the system's own does: what answers that there was no memory must not
 * hand that number on as the reason a file could not be read or written. */
static IV hook_fail_after = -1;
static IV hook_calls = 0;
static IV hook_live = 0;

static void *hooked_malloc(size_t size)
{
    void *p;

    hook_calls++;
    if (hook_fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (hook_fail_after > 0)
        hook_fail_after--;
    p = malloc(size);
    /* The system itself has always had the memory a test asked it for, so
     * the day it has none is not one a test has seen.
     # uncoverable branch false */
    if (p) {
        memset(p, 0xA5, size);
        hook_live++;
    }
    return p;
}

static void hooked_free(void *ptr)
{
    hook_live--;
    free(ptr);
}

/* More room is never asked for as more room. What outgrows its block is
 * copied to a new one and the old is wiped, since a block that the system
 * moves leaves its bytes lying where nothing wipes them. So the engine
 * calls the second of these three for nothing, and it is the system's own:
 * a hook that no call can reach would be lines that no test can run. */
static const imgpix_allocator hooked_allocator = { hooked_malloc, realloc, hooked_free };

/* Every answer the engine has, in the order of its numbers. */
static const struct { int code; const char *name; } error_names[] = {
    { IMGPIX_OK, "IMGPIX_OK" },
    { IMGPIX_E_ARGUMENT, "IMGPIX_E_ARGUMENT" },
    { IMGPIX_E_MEMORY, "IMGPIX_E_MEMORY" },
    { IMGPIX_E_IMAGE, "IMGPIX_E_IMAGE" },
    { IMGPIX_E_FILE, "IMGPIX_E_FILE" },
    { IMGPIX_E_WRITE, "IMGPIX_E_WRITE" }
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
 * number is turned into a C number at once, and a byte string is either the
 * caller's own scalar, already plain bytes, or a private copy that no Perl
 * code can reach.
 *
 * In the SECOND half pointers are taken, by bytes_at alone, which looks at
 * a scalar and runs nothing. From the first pointer to the engine's return
 * no Perl code runs. If the first half left a caller's scalar no longer
 * plain bytes, bytes_at says so and the call croaks.
 *
 * settled, text_of and bytes_of are the first half. bytes_at is the second. */

/* A private copy with the mark of -T taken off it. In a program run under
 * -T a copy of a marked scalar is marked in its turn, and before perl 5.18
 * a marked scalar does not say in its flags what it holds: it says so only
 * in the ones perl keeps to itself, and bytes_at would take it for a scalar
 * that had been changed. The copy is this call's own and is read for
 * nothing but its bytes or its number, so the mark has nothing to guard on
 * it. The caller's own scalar keeps its mark. */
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
 * read before last left behind. From perl 5.18 a scalar whose only magic
 * is the mark of -T is read where it stands: its flags are true, and
 * copying it would double every input of a program run under -T. Before
 * 5.18 its flags do not say what it holds, and it is copied as the rest
 * are. */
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

        /* A scalar that says its value is fetched has something hung on it,
         * so there is always a first thing here to look at.
         # uncoverable condition right count:1 */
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
 * an address in memory, which is nothing its sender meant. */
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
 * not agree, and a word or undef is not taken for 0. Nor is a reference,
 * whatever it would turn itself into. The answer is 64 bits wide whatever an
 * integer is on this perl, and is held to 2**53 either way, past which a
 * floating point number no longer holds every whole number: so the same
 * value is a number, or is not one, on every perl alike. A string that has
 * never been used as a number is read as text. Runs no Perl code when sv is
 * plain, as a settled one is. */
static int whole_number(pTHX_ SV *sv, int64_t *out)
{
    const int64_t most = INT64_C(9007199254740992);
    NV nv;

    sv = settled(aTHX_ sv);
    if (!SvOK(sv) || SvROK(sv))
        return 0;
    if (SvPOK(sv) && !SvIOKp(sv) && !SvNOKp(sv))
        return whole_text(SvPVX_const(sv), SvCUR(sv), out);
    if (!looks_like_number(sv))
        return 0;
    if (SvIOK(sv) && !SvNOK(sv)) {
        /* An integer held unsigned is past every signed one, and is read as
         * the unsigned one it is. Where an integer is 64 bits that puts it
         * past the most this takes, so it is never read at all and only the
         * refusal is met. Where an integer is 32 bits it is a number from
         * 2**31 to 2**32 - 1, which is one this takes.
         # uncoverable condition right count:2 class:ignore_covered_err */
        if (SvIsUV(sv) && (uint64_t)SvUVX(sv) > (uint64_t)most)
            return 0;
        /*
         # uncoverable condition left class:ignore_covered_err */
        *out = SvIsUV(sv) ? (int64_t)SvUVX(sv) : (int64_t)SvIVX(sv);
        return *out >= -most && *out <= most;
    }
    nv = SvNV(sv);
    if (!(nv >= -9007199254740992.0 && nv <= 9007199254740992.0))
        return 0;
    *out = (int64_t)nv;
    return (NV)*out == nv;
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

/* ---- paths ---------------------------------------------------------------- */

/* A path for the system out of an argument that is already plain bytes: the
 * bytes themselves, which perl keeps ended with a zero byte, and NULL where
 * one of them is a zero byte. */
static const char *path_at(pTHX_ SV *sv)
{
    STRLEN len;
    const uint8_t *bytes = bytes_at(aTHX_ sv, &len);

    return strlen((const char *)bytes) == len ? (const char *)bytes : NULL;
}

/* ---- a picture ------------------------------------------------------------ */

/* The most pixels a caller will hold. Left out, or given as undef, it is
 * what pixels.h allows. One under zero is refused, and in words: taken for
 * a number with no sign it would be the largest there is, which is leave for
 * any picture at all. The most that can be asked for is the largest whole
 * number every perl holds, which is far more than any picture has. */
static uint64_t most_of(pTHX_ const char *door, SV *sv)
{
    int64_t value;

    if (!sv)
        return IMGPIX_PIXELS_MOST;
    if (!whole_number(aTHX_ sv, &value) || value < 0)
        croak("%s: most is a whole number from 0 to 9007199254740992", door);
    return (uint64_t)value;
}

/* What metadata and metadata_file answer with, and what decode puts beside
 * the pixels: a hash of what the file said beside them. A kind of thing
 * that the file did not have has no name in it, so a file that said nothing
 * gives a hash with nothing in it. exif, icc and xmp are bytes. text is a
 * list of the pieces of text in the order the file had them, each a hash of
 * its keyword and its text, and of its language and its keyword translated
 * where it has them.
 *
 * All of it is copied, as the pixels are, and the engine's own is wiped and
 * given back by the caller of this. The reference is the caller's as well,
 * to hand on or to keep in a hash. Nothing here runs Perl code. */
static SV *meta_of(pTHX_ const imgpix_meta *found)
{
    HV *meta = newHV(), *piece;
    SV *answer = newRV_noinc((SV *)meta);
    AV *list;
    const imgpix_text *t;
    size_t i;

    if (found->exif)
        (void)hv_stores(meta, "exif", newSVpvn((const char *)found->exif, found->exif_len));
    if (found->icc)
        (void)hv_stores(meta, "icc", newSVpvn((const char *)found->icc, found->icc_len));
    if (found->xmp)
        (void)hv_stores(meta, "xmp", newSVpvn((const char *)found->xmp, found->xmp_len));
    if (!found->texts)
        return answer;
    list = newAV();
    (void)hv_stores(meta, "text", newRV_noinc((SV *)list));
    av_extend(list, (SSize_t)found->texts - 1);
    for (i = 0; i < found->texts; i++) {
        t     = &found->text[i];
        piece = newHV();
        av_push(list, newRV_noinc((SV *)piece));
        (void)hv_stores(piece, "keyword", newSVpvn((const char *)t->keyword, t->keyword_len));
        (void)hv_stores(piece, "text", newSVpvn((const char *)t->text, t->text_len));
        if (t->language_len)
            (void)hv_stores(piece, "language", newSVpvn((const char *)t->language, t->language_len));
        if (t->translated_len)
            (void)hv_stores(piece, "translated", newSVpvn((const char *)t->translated, t->translated_len));
    }
    return answer;
}

/* What decode and decode_file answer with: a hash of the kind, the sides,
 * the pixels, and what the file said beside them. perl is never handed
 * memory that it did not allocate itself, so the pixels are copied, once,
 * and the engine's own are wiped and given back by the caller of this as
 * soon as it returns. Nothing here runs Perl code or can refuse, so nothing
 * of the engine's is left held. */
static SV *picture_of(pTHX_ const imgpix_pixels *shown, const imgpix_meta *found)
{
    const char *kind = imgpix_image_format_name(shown->format);
    HV *picture = newHV();
    SV *answer = sv_2mortal(newRV_noinc((SV *)picture));

    (void)hv_stores(picture, "format", newSVpvn(kind, strlen(kind)));
    (void)hv_stores(picture, "width", newSVuv(shown->width));
    (void)hv_stores(picture, "height", newSVuv(shown->height));
    (void)hv_stores(picture, "rgba",
                    newSVpvn((const char *)shown->rgba, (STRLEN)shown->width * shown->height * 4));
    (void)hv_stores(picture, "meta", meta_of(aTHX_ found));
    return answer;
}

/* ---- what an Exif block says ---------------------------------------------- */

/* One thing an Exif block said, put into the hash exif answers with under
 * its name, where it was there: a number, one number over another, and
 * text, which is bytes of the block itself. */
static void exif_number(pTHX_ HV *said, const char *name, uint32_t number)
{
    if (number)
        (void)hv_store(said, name, (I32)strlen(name), newSVuv(number), 0);
}

static void exif_pair(pTHX_ HV *said, const char *name, const uint32_t *pair, int under_nought)
{
    if (pair[1])
        (void)hv_store(said, name, (I32)strlen(name), newSVnv((under_nought ? -1.0 : 1.0) * (NV)pair[0] / (NV)pair[1]), 0);
}

static void exif_text(pTHX_ HV *said, const char *name, const uint8_t *block, const uint32_t *text)
{
    if (text[1])
        (void)hv_store(said, name, (I32)strlen(name), newSVpvn((const char *)block + text[0], text[1]), 0);
}

/* A place: degrees, minutes and seconds as one number of degrees, counted
 * the other way where it is south or west. */
static void exif_place(pTHX_ HV *said, const char *name, const uint32_t *three, int other_way)
{
    NV degrees;

    if (!three[1])
        return;
    degrees = (NV)three[0] / (NV)three[1] + (NV)three[2] / (NV)three[3] / 60.0 + (NV)three[4] / (NV)three[5] / 3600.0;
    (void)hv_store(said, name, (I32)strlen(name), newSVnv(other_way ? -degrees : degrees), 0);
}

/* ---- a picture handed in -------------------------------------------------- */

/* The first half of a door that is handed a picture: a hash with a width, a
 * height and the pixels in it, which is what decode gives. Each of the three
 * is fetched once, here, whatever the hash and its values are tied to, and
 * the pixels come back as bytes_of leaves them.
 *
 * A door that writes what a picture says beside its pixels asks for that
 * too, by giving somewhere for it to go: what the hash has under meta is
 * then fetched, once, and handed back as it is, with nothing in it looked
 * at yet. Nothing else in the hash is looked at, its format among it. */
static void picture_given(pTHX_ const char *door, SV *picture, uint32_t *width, uint32_t *height, SV **rgba, SV **carried)
{
    static const char *const names[4] = { "width", "height", "rgba", "meta" };
    HV *hash;
    SV **found, *part[4];
    int i;

    picture = settled(aTHX_ picture);
    if (!SvROK(picture) || SvTYPE(SvRV(picture)) != SVt_PVHV)
        croak("%s: a picture is a hash of width, height and rgba", door);
    hash = (HV *)SvRV(picture);
    for (i = 0; i < (carried ? 4 : 3); i++) {
        found   = hv_fetch(hash, names[i], (I32)strlen(names[i]), 0);
        part[i] = found ? settled(aTHX_ *found) : NULL;
        /* One that is undef is one that is not there. */
        if (part[i] && !SvOK(part[i]))
            part[i] = NULL;
    }
    if (carried)
        *carried = part[3];
    *width  = number_between(aTHX_ door, "width", part[0], 1, 0xFFFFFFFFUL);
    *height = number_between(aTHX_ door, "height", part[1], 1, 0xFFFFFFFFUL);
    /* Pixels that are not there are said to be missing. Read as bytes they
     * would be none, with a warning that names nothing. */
    if (!part[2])
        croak("%s needs rgba", door);
    *rgba = bytes_of(aTHX_ part[2]);
}

/* The second half of it: where the pixels are, once every argument has been
 * read, and that there are four bytes of them for each pixel of the size
 * the picture says it is. */
static const uint8_t *pixels_at(pTHX_ const char *door, SV *rgba, uint32_t width, uint32_t height)
{
    STRLEN len;
    const uint8_t *at = bytes_at(aTHX_ rgba, &len);

    if (len % 4 || (uint64_t)(len / 4) != (uint64_t)width * height)
        croak("%s: rgba is %lu bytes, which is not four for each of %lu by %lu pixels", door,
              (unsigned long)len, (unsigned long)width, (unsigned long)height);
    return at;
}

/* ---- what a picture is to say beside its pixels ---------------------------- */

/* What a door was handed to be said beside the pixels, as its first half
 * leaves it: each thing a scalar of plain bytes, or NULL where there is
 * none. part has four for each piece of text: its keyword, its text, its
 * language and its keyword translated. pieces is room for as many pieces as
 * there are, for the second half to fill. Both lie in memory of perl's own
 * that is given back when the call ends, however it ends. */
typedef struct {
    SV          *thing[3];
    SV         **part;
    imgpix_text *pieces;
    size_t       texts;
} said_beside;

/* The first half. What is handed over is a hash as metadata gives one:
 * exif, icc and xmp, each bytes, and text, a list of hashes that each have
 * a text and may have a keyword, a language and the keyword translated.
 * Every one of them is fetched once, here, whatever any of it is tied to,
 * and nothing is pointed at. One that is undef, or is no bytes, is one that
 * is not there. A name that is none of these is not looked at, as nothing
 * else in a picture is.
 *
 * A piece of text with no keyword is filed under Comment. One with no text
 * is a mistake, and so is anything of another shape than this. */
static void beside_given(pTHX_ const char *door, SV *given, said_beside *said)
{
    static const char *const things[3] = { "exif", "icc", "xmp" };
    static const char *const parts[4]  = { "keyword", "text", "language", "translated" };
    static const char *const shape     = "%s: text is a list of hashes, each with its text";
    HV *hash, *piece;
    AV *list;
    SV **found, *sv, *room;
    SSize_t last, i;
    int k;

    memset(said, 0, sizeof *said);
    if (!SvROK(given) || SvTYPE(SvRV(given)) != SVt_PVHV)
        croak("%s: meta is a hash of exif, icc, xmp and text", door);
    hash = (HV *)SvRV(given);
    for (k = 0; k < 3; k++) {
        found = hv_fetch(hash, things[k], (I32)strlen(things[k]), 0);
        sv    = found ? settled(aTHX_ *found) : NULL;
        if (!sv || !SvOK(sv))
            continue;
        sv = bytes_of(aTHX_ sv);
        if (SvCUR(sv))
            said->thing[k] = sv;
    }
    found = hv_fetch(hash, "text", 4, 0);
    sv    = found ? settled(aTHX_ *found) : NULL;
    if (!sv || !SvOK(sv))
        return;
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV)
        croak(shape, door);
    list = (AV *)SvRV(sv);
    last = av_len(list);
    if (last < 0)
        return;
    if ((size_t)last >= IMGPIX_META_TEXTS)
        croak("%s: text is no more than %d pieces", door, IMGPIX_META_TEXTS);
    room         = sv_2mortal(newSV((STRLEN)(last + 1) * 4 * sizeof(SV *)));
    said->part   = (SV **)(void *)SvPVX(room);
    room         = sv_2mortal(newSV((STRLEN)(last + 1) * sizeof(imgpix_text)));
    said->pieces = (imgpix_text *)(void *)SvPVX(room);
    said->texts  = (size_t)last + 1;
    for (i = 0; i <= last; i++) {
        found = av_fetch(list, i, 0);
        sv    = found ? settled(aTHX_ *found) : NULL;
        if (!sv || !SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVHV)
            croak(shape, door);
        piece = (HV *)SvRV(sv);
        for (k = 0; k < 4; k++) {
            found = hv_fetch(piece, parts[k], (I32)strlen(parts[k]), 0);
            sv    = found ? settled(aTHX_ *found) : NULL;
            said->part[4 * i + k] = sv && SvOK(sv) ? bytes_of(aTHX_ sv) : NULL;
        }
        if (!said->part[4 * i + 1])
            croak(shape, door);
    }
}

/* The second half: where each of those things is, once every argument has
 * been read. Runs no Perl code. The engine reads all of it and keeps none,
 * so that it is handed over as bytes that could be written to is no more
 * than how the engine's own structure is spelt. */
static void beside_at(pTHX_ const said_beside *said, imgpix_meta *to)
{
    static const char comment[] = "Comment";
    imgpix_text *t;
    STRLEN len;
    size_t i;

    memset(to, 0, sizeof *to);
    if (said->thing[0]) {
        to->exif     = (uint8_t *)bytes_at(aTHX_ said->thing[0], &len);
        to->exif_len = len;
    }
    if (said->thing[1]) {
        to->icc     = (uint8_t *)bytes_at(aTHX_ said->thing[1], &len);
        to->icc_len = len;
    }
    if (said->thing[2]) {
        to->xmp     = (uint8_t *)bytes_at(aTHX_ said->thing[2], &len);
        to->xmp_len = len;
    }
    to->text  = said->pieces;
    to->texts = said->texts;
    for (i = 0; i < said->texts; i++) {
        t = &to->text[i];
        memset(t, 0, sizeof *t);
        t->keyword     = (uint8_t *)comment;
        t->keyword_len = sizeof comment - 1;
        if (said->part[4 * i]) {
            t->keyword     = (uint8_t *)bytes_at(aTHX_ said->part[4 * i], &len);
            t->keyword_len = len;
        }
        t->text     = (uint8_t *)bytes_at(aTHX_ said->part[4 * i + 1], &len);
        t->text_len = len;
        if (said->part[4 * i + 2]) {
            t->language     = (uint8_t *)bytes_at(aTHX_ said->part[4 * i + 2], &len);
            t->language_len = len;
        }
        if (said->part[4 * i + 3]) {
            t->translated     = (uint8_t *)bytes_at(aTHX_ said->part[4 * i + 3], &len);
            t->translated_len = len;
        }
    }
}

static void not_fitting(pTHX_ const char *door, int format, const imgpix_meta *said) __attribute__noreturn__;

/* What is said of something that a caller asked by name to have written,
 * and that the kind of file cannot hold. It is asked of the engine before
 * the picture is, so that the words are for the thing that does not fit.
 * What rode along in a picture is never brought here: it is left out, and
 * that is no mistake. */
static void not_fitting(pTHX_ const char *door, int format, const imgpix_meta *said)
{
    static const char *const names[5] = { "", "exif", "icc", "xmp", "text" };
    const char *kind = imgpix_image_format_name(format);
    const imgpix_text *t;
    size_t entry = 0, len;
    int what = IMGPIX_META_EXIF, why = imgpix_meta_unfit(format, said, &what, &entry);

    t   = what == IMGPIX_META_TEXT ? &said->text[entry] : NULL;
    len = what == IMGPIX_META_EXIF ? said->exif_len : what == IMGPIX_META_ICC ? said->icc_len
        : what == IMGPIX_META_XMP ? said->xmp_len : t->text_len;
    switch (why) {
    case IMGPIX_UNFIT_KIND:
        croak("%s: a %s has no use for %s", door, kind, names[what]);
    case IMGPIX_UNFIT_LONG:
        croak("%s: %s of %lu bytes is too long for a %s", door, names[what], (unsigned long)len, kind);
    case IMGPIX_UNFIT_KEYWORD:
        if (format == IMGPIX_IMAGE_PNG)
            croak("%s: '%.*s' is not a keyword a png can hold", door, (int)(t->keyword_len > 100 ? 100 : t->keyword_len), (const char *)t->keyword);
        croak("%s: a %s has no use for text with the keyword '%.*s'", door, kind, (int)(t->keyword_len > 100 ? 100 : t->keyword_len),
              (const char *)t->keyword);
    case IMGPIX_UNFIT_ZERO:
        croak("%s: a %s has no use for %s with a zero byte in it", door, kind, names[what]);
    case IMGPIX_UNFIT_PROFILE:
        croak("%s: icc is not a colour profile", door);
    default:
        croak("%s: icc is a colour profile that is not of red, green and blue", door);
    }
}

/* All of it for a door that writes: the first half, from what the door was
 * given by name, or, where it was given nothing by name, from what the
 * picture has. Which of the two it was is told, since only what was asked
 * for by name is held to what the kind of file can hold. */
static int beside_chosen(pTHX_ const char *door, SV *named, SV *carried, said_beside *said)
{
    memset(said, 0, sizeof *said);
    if (named) {
        beside_given(aTHX_ door, named, said);
        return 1;
    }
    if (carried)
        beside_given(aTHX_ door, carried, said);
    return 0;
}

/* The second half of that: the engine's structure filled, held to what the
 * kind can hold where it was asked for by name, and set into how the
 * picture is written. to must last as long as how does. */
static void beside_set(pTHX_ const char *door, const said_beside *said, int by_name, imgpix_meta *to, imgpix_how *how)
{
    beside_at(aTHX_ said, to);
    if (by_name && imgpix_meta_unfit(how->format, to, NULL, NULL) != IMGPIX_FITS)
        not_fitting(aTHX_ door, how->format, to);
    how->meta    = to;
    how->fitting = !by_name;
}

/* How a picture is to be written, from the values a door was given for
 * format, quality, colour and over, in that order. The kind is the one
 * format names, or the one the ending of the path names where there is a
 * path and no format. Each thing that is wrong is said in words: a kind
 * that is none, and a setting the kind has no use for. Every kind that has
 * a name is written. Runs no Perl code: the values were read already. */
/* The colour that pixels which are not solid are laid on: a list of three
 * whole numbers from 0 to 255. Each is fetched once, here, whatever the
 * list is tied to, and nothing of it is pointed at afterwards. A list that
 * is an object is a list. */
static void over_given(pTHX_ const char *door, SV *sv, imgpix_how *how)
{
    static const char *const words = "%s: over is three whole numbers from 0 to 255: red, green and blue";
    AV *list;
    SV **held;
    int64_t value;
    int i;

    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV)
        croak(words, door);
    list = (AV *)SvRV(sv);
    if (av_len(list) != 2)
        croak(words, door);
    for (i = 0; i < 3; i++) {
        held = av_fetch(list, i, 0);
        if (!held || !whole_number(aTHX_ *held, &value) || value < 0 || value > 255)
            croak(words, door);
        how->over[i] = (uint8_t)value;
    }
    how->over_given = 1;
}

static void how_given(pTHX_ const char *door, SV **slot, const char *path, imgpix_how *how)
{
    static const char *const settings[3] = { "quality", "colour", "over" };
    const char *spelt;
    STRLEN len;
    int i;

    memset(how, 0, sizeof *how);
    if (slot[0]) {
        spelt = (const char *)bytes_at(aTHX_ slot[0], &len);
        how->format = imgpix_format_named(spelt, len);
        if (how->format == IMGPIX_IMAGE_UNKNOWN)
            croak("%s does not know the format '%s'", door, spelt);
    } else if (path) {
        how->format = imgpix_format_of_path(path);
        if (how->format == IMGPIX_IMAGE_UNKNOWN)
            croak("%s: %s does not end as a picture's file does, and no format was given", door, path);
    } else {
        croak("%s needs format", door);
    }
    /* The three settings are a JPEG's. With any other kind each is a
     * mistake, and is said to be before what it holds is looked at. */
    if (how->format != IMGPIX_IMAGE_JPEG) {
        for (i = 0; i < 3; i++)
            if (slot[1 + i])
                croak("%s: a %s has no use for %s", door, imgpix_image_format_name(how->format), settings[i]);
        return;
    }
    if (slot[1])
        how->quality = (int)number_between(aTHX_ door, "quality", slot[1], 1, 100);
    if (slot[2]) {
        spelt = (const char *)bytes_at(aTHX_ slot[2], &len);
        if (len == 4 && memEQ(spelt, "full", 4))
            how->colour_full = 1;
        else if (!(len == 4 && memEQ(spelt, "half", 4)))
            croak("%s: colour is half or full", door);
    }
    if (slot[3])
        over_given(aTHX_ door, slot[3], how);
}

static void not_written(pTHX_ const char *door, int code, uint32_t width, uint32_t height, const imgpix_how *how)
    __attribute__noreturn__;

/* What is said when the engine would not write a picture. Everything else
 * that is the caller's mistake was looked for before it was asked, so what
 * is left of those is a side longer than the kind can hold. */
static void not_written(pTHX_ const char *door, int code, uint32_t width, uint32_t height, const imgpix_how *how)
{
    if (code == IMGPIX_E_ARGUMENT)
        croak("%s: a picture of %lu by %lu is too large to be a %s", door, (unsigned long)width, (unsigned long)height,
              imgpix_image_format_name(how->format));
    croak("%s", imgpix_error_message(code));
}

/* ---- a stream as it is written --------------------------------------------- */

/* What the door _deflate is shown of each block as it is written, added to
 * a string of perl's own that no Perl code can reach: the block's kind, the
 * bytes it holds as two halves, and how often each of its 286 and its 30
 * symbols is used. Each is a number of 32 bits, its highest byte first.
 * Runs no Perl code. */
#define DEFLATE_SHOWN (3 + 286 + 30)

static void deflate_shown(void *ctx, int kind, size_t bytes, const uint32_t *lengths, const uint32_t *distances)
{
    dTHX;
    uint8_t record[4 * DEFLATE_SHOWN];
    uint32_t value;
    int i;

    for (i = 0; i < DEFLATE_SHOWN; i++) {
        value = i == 0 ? (uint32_t)kind
              : i == 1 ? (uint32_t)((uint64_t)bytes >> 32)
              : i == 2 ? (uint32_t)((uint64_t)bytes & UINT32_C(0xFFFFFFFF))
              : i < 3 + 286 ? lengths[i - 3] : distances[i - 3 - 286];
        record[4 * i]     = (uint8_t)(value >> 24);
        record[4 * i + 1] = (uint8_t)(value >> 16);
        record[4 * i + 2] = (uint8_t)(value >> 8);
        record[4 * i + 3] = (uint8_t)value;
    }
    sv_catpvn((SV *)ctx, (const char *)record, sizeof record);
}

MODULE = Image::Pixels  PACKAGE = Image::Pixels

PROTOTYPES: DISABLE

INCLUDE: xs/abi.xs

INCLUDE: xs/allocator.xs

INCLUDE: xs/deflate.xs

INCLUDE: xs/encode.xs

INCLUDE: xs/errors.xs

INCLUDE: xs/inflate.xs

INCLUDE: xs/image.xs

INCLUDE: xs/meta.xs

INCLUDE: xs/pixels.xs
