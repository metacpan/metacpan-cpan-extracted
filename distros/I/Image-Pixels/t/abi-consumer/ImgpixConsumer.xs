#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

/* All that this file knows of Image::Pixels. */
#include "imgpix_abi.h"

#include <string.h>

static const imgpix_abi *IMGPIX = NULL;

/* The table as a header of an earlier day would have had it: its head, its
 * first three members and no more. What is compiled against this must go on
 * working when the table has grown. */
typedef struct {
    uint32_t abi_version;
    uint32_t size;
    int  (*decode)(const uint8_t *bytes, size_t len, uint64_t most, imgpix_abi_pixels *out);
    int  (*decode_file)(const char *path, uint64_t most, imgpix_abi_pixels *out, int *why);
    void (*free_pixels)(imgpix_abi_pixels *pixels);
} earlier_abi;

/* The table, asked for as imgpix_abi.h says to ask. */
static const void *asked(pTHX_ unsigned long version, unsigned long size)
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Image::Pixels; Image::Pixels::_abi_ptr(%lu, %lu)", version, size), TRUE);

    return INT2PTR(const void *, SvUV(at));
}

/* A structure that says it holds what it does not, so that one found empty
 * after a call was emptied by the call. */
static void spoil(imgpix_abi_pixels *p)
{
    p->width  = 7;
    p->height = 7;
    p->rgba   = (uint8_t *)p;
    p->format = 77;
}

static int empty(const imgpix_abi_pixels *p)
{
    return p->width == 0 && p->height == 0 && p->rgba == NULL;
}

/* Bytes as a stranger's are handed over: in room of exactly their own
 * length, so that whatever watches memory sees a read past the end of
 * them. */
static uint8_t *alone(pTHX_ SV *bytes, STRLEN *len)
{
    const char *given = SvPVbyte(bytes, *len);
    uint8_t *own;

    Newx(own, *len ? *len : 1, uint8_t);
    Copy(given, own, *len, uint8_t);
    return own;
}

/* What a call left in a structure, pushed as its format, its width, its
 * height and its pixels. Where there are no pixels that is undef, and where
 * a refusal left a pointer behind it is a word that no test expects. Then
 * the pixels are given back, and what that leaves is pushed in words: only
 * "0 0 null 0" is a structure with nothing in it. */
#define PUSH_AND_GIVE_BACK(code, shown) \
    do { \
        EXTEND(SP, 6); \
        mPUSHi(code); \
        mPUSHi((shown).format); \
        mPUSHu((shown).width); \
        mPUSHu((shown).height); \
        if ((code) == IMGPIX_ABI_OK && (shown).rgba) \
            PUSHs(sv_2mortal(newSVpvn((const char *)(shown).rgba, (STRLEN)(shown).width * (shown).height * 4))); \
        else if ((shown).rgba) \
            PUSHs(sv_2mortal(newSVpvs("a pointer was left"))); \
        else \
            PUSHs(&PL_sv_undef); \
        if ((code) == IMGPIX_ABI_OK || !(shown).rgba) \
            (IMGPIX->free_pixels)(&(shown)); \
        PUSHs(sv_2mortal(newSVpvf("%lu %lu %s %ld", (unsigned long)(shown).width, (unsigned long)(shown).height, \
                                  (shown).rgba ? "held" : "null", (long)(shown).format))); \
    } while (0)

/* For has: the name of a member that a table of some size holds. */
#define NAMED_IF_THERE(member) \
    if (IMGPIX_ABI_HAS(&shorter, member)) XPUSHs(sv_2mortal(newSVpv(#member, 0)))

/* For numbers: a name and what this file was compiled to take it for. */
#define NUMBERED(name) \
    do { \
        mXPUSHp(#name, sizeof(#name) - 1); \
        mXPUSHu((UV)(name)); \
    } while (0)

/* For misuse: one check, counted, and a line pushed when it went another
 * way. They are here and not in the function because a line that starts at
 * the margin after an empty one ends a function in this kind of file. */
#define HELD(what, got, want) \
    do { \
        long had = (long)(got); \
        made++; \
        if (had != (long)(want)) \
            XPUSHs(sv_2mortal(newSVpvf("%s answered %ld and not %ld", what, had, (long)(want)))); \
    } while (0)
#define TRUE_THAT(what, so) HELD(what, (so) ? 1 : 0, 1)
#define REFUSED(what, call) HELD(what, call, IMGPIX_ABI_E_ARGUMENT)
#define NOTHING_LEFT(what, shown) \
    TRUE_THAT(what " leaves no width, no height, no pointer and no kind", \
              empty(&(shown)) && (shown).format == IMGPIX_ABI_UNKNOWN)

/* Pixels that are kept from one call to the next, so that a test can see
 * whose memory they are. */
static imgpix_abi_pixels kept = { 0, 0, NULL, 0 };

/* The bytes of a file, kept the same way. */
static imgpix_abi_bytes kept_bytes = { NULL, 0 };

/* What a structure of bytes holds, in words: only "null 0" is one with
 * nothing in it. */
#define BYTES_LEFT(made) \
    sv_2mortal(newSVpvf("%s %lu", (made).bytes ? "held" : "null", (unsigned long)(made).len))

/* A structure of bytes that says it holds what it does not. */
static void spoil_bytes(imgpix_abi_bytes *b)
{
    b->bytes = (uint8_t *)b;
    b->len   = 77;
}

/* ---- what a file says beside its pixels ----------------------------------- */

/* What meta and meta_file gave, kept from one call to the next as the
 * pixels and the bytes are. */
static imgpix_abi_meta kept_meta = { NULL, 0, NULL, 0, NULL, 0, NULL, 0 };

/* A structure of it that says it holds what it does not. */
static void spoil_meta(imgpix_abi_meta *m)
{
    m->exif     = (const uint8_t *)m;
    m->exif_len = 77;
    m->icc      = (const uint8_t *)m;
    m->icc_len  = 77;
    m->xmp      = (const uint8_t *)m;
    m->xmp_len  = 77;
    m->text     = (const imgpix_abi_text *)(const void *)m;
    m->texts    = 77;
}

static int nothing_said(const imgpix_abi_meta *m)
{
    return !m->exif && !m->exif_len && !m->icc && !m->icc_len && !m->xmp && !m->xmp_len && !m->text && !m->texts;
}

/* What a structure of it holds, as the hash Image::Pixels::metadata gives:
 * a name for each thing that is there, and text as a list of hashes. */
static SV *said_as_hash(pTHX_ const imgpix_abi_meta *m)
{
    HV *said = newHV(), *piece;
    AV *list;
    const imgpix_abi_text *t;
    size_t i;

    if (m->exif)
        (void)hv_stores(said, "exif", newSVpvn((const char *)m->exif, m->exif_len));
    if (m->icc)
        (void)hv_stores(said, "icc", newSVpvn((const char *)m->icc, m->icc_len));
    if (m->xmp)
        (void)hv_stores(said, "xmp", newSVpvn((const char *)m->xmp, m->xmp_len));
    if (m->texts) {
        list = newAV();
        (void)hv_stores(said, "text", newRV_noinc((SV *)list));
        for (i = 0; i < m->texts; i++) {
            t     = &m->text[i];
            piece = newHV();
            av_push(list, newRV_noinc((SV *)piece));
            (void)hv_stores(piece, "keyword", newSVpvn((const char *)t->keyword, t->keyword_len));
            (void)hv_stores(piece, "text", newSVpvn((const char *)t->text, t->text_len));
            if (t->language_len)
                (void)hv_stores(piece, "language", newSVpvn((const char *)t->language, t->language_len));
            if (t->translated_len)
                (void)hv_stores(piece, "translated", newSVpvn((const char *)t->translated, t->translated_len));
        }
    }
    return sv_2mortal(newRV_noinc((SV *)said));
}

/* One part of what is to be said, out of a hash from Perl: the bytes under
 * a name, in room of exactly their own length, or NULL and no length where
 * the name is not there or is undef. */
static const uint8_t *part_of(pTHX_ HV *from, const char *name, size_t *len)
{
    SV **found = hv_fetch(from, name, (I32)strlen(name), 0);
    STRLEN n;
    uint8_t *own;

    *len = 0;
    if (!found || !SvOK(*found))
        return NULL;
    own  = alone(aTHX_ *found, &n);
    *len = n;
    return own;
}

/* A structure of what is to be said, out of a hash as metadata gives one.
 * Every part is a block of the consumer's own, and said_unmade gives them
 * back. A piece of text with no keyword has none here: what it is filed
 * under is for whoever makes the structure to say. */
static void said_made(pTHX_ SV *given, imgpix_abi_meta *m, imgpix_abi_text **list)
{
    HV *from = (HV *)SvRV(given), *piece;
    SV **found;
    AV *pieces;
    imgpix_abi_text *t;
    SSize_t i, last;

    memset(m, 0, sizeof *m);
    *list   = NULL;
    m->exif = part_of(aTHX_ from, "exif", &m->exif_len);
    m->icc  = part_of(aTHX_ from, "icc", &m->icc_len);
    m->xmp  = part_of(aTHX_ from, "xmp", &m->xmp_len);
    found   = hv_fetchs(from, "text", 0);
    if (!found || !SvROK(*found))
        return;
    pieces = (AV *)SvRV(*found);
    last   = av_len(pieces);
    if (last < 0)
        return;
    Newxz(*list, last + 1, imgpix_abi_text);
    m->text  = *list;
    m->texts = (size_t)last + 1;
    for (i = 0; i <= last; i++) {
        piece = (HV *)SvRV(*av_fetch(pieces, i, 0));
        t     = &(*list)[i];
        t->keyword    = part_of(aTHX_ piece, "keyword", &t->keyword_len);
        t->text       = part_of(aTHX_ piece, "text", &t->text_len);
        t->language   = part_of(aTHX_ piece, "language", &t->language_len);
        t->translated = part_of(aTHX_ piece, "translated", &t->translated_len);
    }
}

static void said_unmade(imgpix_abi_meta *m, imgpix_abi_text *list)
{
    size_t i;

    Safefree(m->exif);
    Safefree(m->icc);
    Safefree(m->xmp);
    for (i = 0; i < m->texts; i++) {
        Safefree(list[i].keyword);
        Safefree(list[i].text);
        Safefree(list[i].language);
        Safefree(list[i].translated);
    }
    Safefree(list);
}

/* For exif: a name and the number or the numbers under it. */
#define READ_ONE(name) \
    do { \
        mXPUSHp(#name, sizeof(#name) - 1); \
        mXPUSHu(read.name); \
    } while (0)
#define READ_MANY(name) \
    do { \
        AV *many = newAV(); \
        size_t nth; \
        for (nth = 0; nth < sizeof read.name / sizeof read.name[0]; nth++) \
            av_push(many, newSVuv(read.name[nth])); \
        mXPUSHp(#name, sizeof(#name) - 1); \
        XPUSHs(sv_2mortal(newRV_noinc((SV *)many))); \
    } while (0)

MODULE = ImgpixConsumer  PACKAGE = ImgpixConsumer

PROTOTYPES: DISABLE

BOOT:
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Image::Pixels; Image::Pixels::_abi_ptr(%lu, %lu)",
        (unsigned long)IMGPIX_ABI_VERSION,
        (unsigned long)sizeof(imgpix_abi)), TRUE);
    IMGPIX = INT2PTR(const imgpix_abi *, SvUV(at));
}

void
table()
  PPCODE:
    EXTEND(SP, 4);
    mPUSHu(IMGPIX->abi_version);
    mPUSHu(IMGPIX->size);
    mPUSHu(IMGPIX_ABI_VERSION);
    mPUSHu(sizeof(imgpix_abi));

IV
ask(version, size)
    UV version
    UV size
  CODE:
    RETVAL = asked(aTHX_ (unsigned long)version, (unsigned long)size) == (const void *)IMGPIX;
  OUTPUT:
    RETVAL

void
has(size)
    UV size
  PREINIT:
    imgpix_abi shorter;
  PPCODE:
    shorter = *IMGPIX;
    shorter.size = (uint32_t)size;
    NAMED_IF_THERE(decode);
    NAMED_IF_THERE(decode_file);
    NAMED_IF_THERE(free_pixels);
    NAMED_IF_THERE(info);
    NAMED_IF_THERE(inflate);
    NAMED_IF_THERE(format_name);
    NAMED_IF_THERE(error_message);
    NAMED_IF_THERE(encode);
    NAMED_IF_THERE(encode_file);
    NAMED_IF_THERE(free_bytes);
    NAMED_IF_THERE(meta);
    NAMED_IF_THERE(meta_file);
    NAMED_IF_THERE(free_meta);
    NAMED_IF_THERE(encode_meta);
    NAMED_IF_THERE(encode_file_meta);
    NAMED_IF_THERE(exif);
    NAMED_IF_THERE(exif_turn);

void
numbers()
  PPCODE:
    NUMBERED(IMGPIX_ABI_VERSION);
    NUMBERED(IMGPIX_ABI_OK);
    NUMBERED(IMGPIX_ABI_E_ARGUMENT);
    NUMBERED(IMGPIX_ABI_E_MEMORY);
    NUMBERED(IMGPIX_ABI_E_IMAGE);
    NUMBERED(IMGPIX_ABI_E_FILE);
    NUMBERED(IMGPIX_ABI_E_WRITE);
    NUMBERED(IMGPIX_ABI_UNKNOWN);
    NUMBERED(IMGPIX_ABI_PNG);
    NUMBERED(IMGPIX_ABI_JPEG);
    NUMBERED(IMGPIX_ABI_GIF);
    NUMBERED(IMGPIX_ABI_BMP);
    NUMBERED(IMGPIX_ABI_WEBP);
    NUMBERED(IMGPIX_ABI_MOST);
    NUMBERED(IMGPIX_ABI_HOW_COLOUR_FULL);
    NUMBERED(IMGPIX_ABI_HOW_OVER);
    NUMBERED(IMGPIX_ABI_HOW_FITTING);

void
sizes()
  PPCODE:
    EXTEND(SP, 11);
    mPUSHu(sizeof(imgpix_abi_pixels));
    mPUSHu(offsetof(imgpix_abi_pixels, width));
    mPUSHu(offsetof(imgpix_abi_pixels, height));
    mPUSHu(offsetof(imgpix_abi_pixels, rgba));
    mPUSHu(offsetof(imgpix_abi_pixels, format));
    mPUSHu(sizeof(imgpix_abi_info));
    mPUSHu(offsetof(imgpix_abi_info, format));
    mPUSHu(offsetof(imgpix_abi_info, width));
    mPUSHu(offsetof(imgpix_abi_info, height));
    mPUSHu(offsetof(imgpix_abi_info, turned));
    mPUSHu(sizeof(earlier_abi));

void
decode(bytes, most)
    SV *bytes
    SV *most
  PREINIT:
    STRLEN len;
    uint8_t *own;
    imgpix_abi_pixels shown;
    int code;
  PPCODE:
    own = alone(aTHX_ bytes, &len);
    spoil(&shown);
    code = (IMGPIX->decode)(own, len, SvOK(most) ? (uint64_t)SvUV(most) : IMGPIX_ABI_MOST, &shown);
    Safefree(own);
    PUSH_AND_GIVE_BACK(code, shown);

void
decode_file(path, most)
    const char *path
    SV *most
  PREINIT:
    imgpix_abi_pixels shown;
    int code, why = -1;
  PPCODE:
    spoil(&shown);
    code = (IMGPIX->decode_file)(path, SvOK(most) ? (uint64_t)SvUV(most) : IMGPIX_ABI_MOST, &shown, &why);
    PUSH_AND_GIVE_BACK(code, shown);
    mXPUSHi(why);

void
earlier(bytes)
    SV *bytes
  PREINIT:
    const earlier_abi *old;
    STRLEN len;
    uint8_t *own;
    imgpix_abi_pixels shown;
    int code;
  PPCODE:
    /* Asked for by its own size, which is shorter than the table there is,
     * and called through its own declaration and no other. */
    old = (const earlier_abi *)asked(aTHX_ 1, (unsigned long)sizeof(earlier_abi));
    own = alone(aTHX_ bytes, &len);
    spoil(&shown);
    code = (old->decode)(own, len, IMGPIX_ABI_MOST, &shown);
    Safefree(own);
    EXTEND(SP, 5);
    mPUSHu(sizeof(earlier_abi));
    mPUSHi(code);
    mPUSHu(shown.width);
    mPUSHu(shown.height);
    if (code == IMGPIX_ABI_OK && shown.rgba) {
        PUSHs(sv_2mortal(newSVpvn((const char *)shown.rgba, (STRLEN)shown.width * shown.height * 4)));
        (old->free_pixels)(&shown);
    } else {
        PUSHs(&PL_sv_undef);
    }

void
info(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    uint8_t *own;
    imgpix_abi_info about;
    int code;
  PPCODE:
    own = alone(aTHX_ bytes, &len);
    memset(&about, 0x5A, sizeof about);
    code = (IMGPIX->info)(own, len, &about);
    Safefree(own);
    EXTEND(SP, 5);
    mPUSHi(code);
    mPUSHi(about.format);
    mPUSHu(about.width);
    mPUSHu(about.height);
    mPUSHi(about.turned);

void
inflate(bytes, length)
    SV *bytes
    UV length
  PREINIT:
    STRLEN len;
    uint8_t *own, *out;
    size_t i, spoilt = 0;
    int code;
  PPCODE:
    if (length > 1048576)
        croak("this test unpacks no more than a megabyte");
    own = alone(aTHX_ bytes, &len);
    /* Sixteen bytes after the room that was asked for, to see that nothing
     * is written there. */
    Newx(out, (size_t)length + 16, uint8_t);
    memset(out, 0xA5, (size_t)length + 16);
    code = (IMGPIX->inflate)(own, len, out, (size_t)length);
    for (i = 0; i < 16; i++)
        spoilt += out[(size_t)length + i] != 0xA5;
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)out, (STRLEN)length)));
    PUSHs(sv_2mortal(newSVpv(spoilt ? "written past its end" : "kept to its room", 0)));
    Safefree(own);
    Safefree(out);

const char *
format_name(format)
    IV format
  CODE:
    RETVAL = (IMGPIX->format_name)((int)format);
  OUTPUT:
    RETVAL

const char *
error_message(code)
    IV code
  CODE:
    RETVAL = (IMGPIX->error_message)((int)code);
  OUTPUT:
    RETVAL

void
hold(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    uint8_t *own;
    int code;
  PPCODE:
    (IMGPIX->free_pixels)(&kept);
    own = alone(aTHX_ bytes, &len);
    code = (IMGPIX->decode)(own, len, IMGPIX_ABI_MOST, &kept);
    Safefree(own);
    EXTEND(SP, 2);
    mPUSHi(code);
    mPUSHu((UV)kept.width * kept.height * 4);

void
held()
  PPCODE:
    /* The pixels that hold kept, read after the bytes they came from have
     * gone: they are no part of those bytes. */
    if (kept.rgba)
        XPUSHs(sv_2mortal(newSVpvn((const char *)kept.rgba, (STRLEN)kept.width * kept.height * 4)));
    else
        XPUSHs(&PL_sv_undef);

void
let_go()
  PPCODE:
    (IMGPIX->free_pixels)(&kept);
    XPUSHs(sv_2mortal(newSVpvf("%lu %lu %s %ld", (unsigned long)kept.width, (unsigned long)kept.height,
                               kept.rgba ? "held" : "null", (long)kept.format)));

void
misuse(picture, jpeg, stream, nothing, absent)
    SV *picture
    SV *jpeg
    SV *stream
    SV *nothing
    const char *absent
  PREINIT:
    STRLEN len, jpeg_len, stream_len, nothing_len;
    const uint8_t *bytes, *begun, *packed, *none;
    imgpix_abi_pixels shown;
    imgpix_abi_info about;
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    imgpix_abi_how how;
    imgpix_abi_bytes file;
    uint8_t out[8];
    const char *said;
    int made = 0, why, n, fine;
  PPCODE:
    /* What no value handed over from Perl can spell: a NULL where bytes or
     * a structure are needed, and what each refusal leaves behind. picture
     * is one that is drawn, jpeg one that begins as a JPEG and is not one,
     * stream holds the three letters abc, nothing is a stream that holds
     * none, and absent names no file. */
    bytes  = (const uint8_t *)SvPVbyte(picture, len);
    begun  = (const uint8_t *)SvPVbyte(jpeg, jpeg_len);
    packed = (const uint8_t *)SvPVbyte(stream, stream_len);
    none   = (const uint8_t *)SvPVbyte(nothing, nothing_len);

    spoil(&shown);
    REFUSED("decode with no bytes and no length", (IMGPIX->decode)(NULL, 0, IMGPIX_ABI_MOST, &shown));
    NOTHING_LEFT("which", shown);
    spoil(&shown);
    REFUSED("decode with no bytes and a length", (IMGPIX->decode)(NULL, len, IMGPIX_ABI_MOST, &shown));
    NOTHING_LEFT("which", shown);
    REFUSED("decode with nowhere to put the pixels", (IMGPIX->decode)(bytes, len, IMGPIX_ABI_MOST, NULL));

    spoil(&shown);
    HELD("decode of what begins as a JPEG and is not one", (IMGPIX->decode)(begun, jpeg_len, IMGPIX_ABI_MOST, &shown), IMGPIX_ABI_E_IMAGE);
    TRUE_THAT("which leaves no pixels", empty(&shown));
    HELD("and the kind it was taken for", shown.format, IMGPIX_ABI_JPEG);
    spoil(&shown);
    HELD("decode with leave for no pixels", (IMGPIX->decode)(bytes, len, 0, &shown), IMGPIX_ABI_E_MEMORY);
    TRUE_THAT("which leaves no pixels", empty(&shown));
    TRUE_THAT("and a kind, since it was told apart before it was refused", shown.format != IMGPIX_ABI_UNKNOWN);
    spoil(&shown);
    HELD("decode of a stream that is no picture, with leave for none", (IMGPIX->decode)(packed, stream_len, 0, &shown), IMGPIX_ABI_E_IMAGE);
    NOTHING_LEFT("which", shown);

    spoil(&shown);
    why = -1;
    REFUSED("decode_file with no path", (IMGPIX->decode_file)(NULL, IMGPIX_ABI_MOST, &shown, &why));
    NOTHING_LEFT("which", shown);
    HELD("and no reason of the system's", why, 0);
    why = -1;
    REFUSED("decode_file with nowhere to put the pixels", (IMGPIX->decode_file)(absent, IMGPIX_ABI_MOST, NULL, &why));
    HELD("which still writes its reason, and has none", why, 0);
    REFUSED("decode_file with nowhere to put anything", (IMGPIX->decode_file)(absent, IMGPIX_ABI_MOST, NULL, NULL));
    spoil(&shown);
    HELD("decode_file of a file that is not there, with nowhere to say why",
         (IMGPIX->decode_file)(absent, IMGPIX_ABI_MOST, &shown, NULL), IMGPIX_ABI_E_FILE);
    NOTHING_LEFT("which", shown);
    spoil(&shown);
    why = -1;
    HELD("decode_file of a file that is not there", (IMGPIX->decode_file)(absent, IMGPIX_ABI_MOST, &shown, &why), IMGPIX_ABI_E_FILE);
    NOTHING_LEFT("which", shown);
    /* Not nought, and not what why held before the call. There are systems
     * whose numbers for a reason are under nought. */
    TRUE_THAT("and a reason of the system's, which is a number that is not nought", why != 0 && why != -1);

    (IMGPIX->free_pixels)(NULL);
    TRUE_THAT("free_pixels of a NULL does nothing", 1);
    shown.width  = 0;
    shown.height = 0;
    shown.rgba   = NULL;
    shown.format = IMGPIX_ABI_GIF;
    (IMGPIX->free_pixels)(&shown);
    NOTHING_LEFT("free_pixels of a structure with no pixels in it", shown);

    HELD("decode of a picture", (IMGPIX->decode)(bytes, len, IMGPIX_ABI_MOST, &shown), IMGPIX_ABI_OK);
    TRUE_THAT("which gives pixels", shown.rgba != NULL && shown.width > 0 && shown.height > 0);
    (IMGPIX->free_pixels)(&shown);
    NOTHING_LEFT("free_pixels of them", shown);
    (IMGPIX->free_pixels)(&shown);
    NOTHING_LEFT("and a second time", shown);

    memset(&about, 0x5A, sizeof about);
    REFUSED("info with no bytes and no length", (IMGPIX->info)(NULL, 0, &about));
    TRUE_THAT("which says nothing of them", about.format == IMGPIX_ABI_UNKNOWN && !about.width && !about.height && !about.turned);
    memset(&about, 0x5A, sizeof about);
    REFUSED("info with no bytes and a length", (IMGPIX->info)(NULL, len, &about));
    TRUE_THAT("which says nothing of them", about.format == IMGPIX_ABI_UNKNOWN && !about.width && !about.height && !about.turned);
    REFUSED("info with nowhere to put a size", (IMGPIX->info)(bytes, len, NULL));
    memset(&about, 0x5A, sizeof about);
    HELD("info of what begins as a JPEG and has no size", (IMGPIX->info)(begun, jpeg_len, &about), IMGPIX_ABI_E_IMAGE);
    TRUE_THAT("which is still called a JPEG, with nothing else said", about.format == IMGPIX_ABI_JPEG && !about.width && !about.height && !about.turned);

    memset(out, 0xA5, sizeof out);
    REFUSED("inflate with no stream and no length", (IMGPIX->inflate)(NULL, 0, out, 3));
    REFUSED("inflate with no stream and a length", (IMGPIX->inflate)(NULL, stream_len, out, 3));
    REFUSED("inflate with nowhere to put three bytes", (IMGPIX->inflate)(packed, stream_len, NULL, 3));
    TRUE_THAT("and none of those wrote anything", out[0] == 0xA5 && out[7] == 0xA5);
    HELD("inflate of a stream that holds nothing, with nowhere to put it", (IMGPIX->inflate)(none, nothing_len, NULL, 0), IMGPIX_ABI_OK);
    HELD("inflate of three letters with nowhere to put them and room for none", (IMGPIX->inflate)(packed, stream_len, NULL, 0), IMGPIX_ABI_E_IMAGE);
    HELD("inflate of three letters", (IMGPIX->inflate)(packed, stream_len, out, 3), IMGPIX_ABI_OK);
    TRUE_THAT("which are abc, and nothing after them", memcmp(out, "abc", 3) == 0 && out[3] == 0xA5 && out[7] == 0xA5);

    fine = 1;
    for (n = -300; n <= 300; n++) {
        said = (IMGPIX->format_name)(n);
        fine &= said != NULL && said[0] != '\0';
        said = (IMGPIX->error_message)(n);
        fine &= said != NULL && said[0] != '\0';
    }
    TRUE_THAT("format_name and error_message have words for every number from 300 under to 300 over", fine);

    /* Writing. two is a picture of two pixels, and absent ends as a PNG
     * does, in a directory that is there. */
    how.size    = sizeof how;
    how.format  = IMGPIX_ABI_PNG;
    how.quality = 0;
    how.flags   = 0;
    memset(how.over, 0, sizeof how.over);
    spoil_bytes(&file);
    REFUSED("encode with no pixels", (IMGPIX->encode)(NULL, 2, 1, &how, &file));
    TRUE_THAT("which leaves no bytes and no length", !file.bytes && !file.len);
    spoil_bytes(&file);
    REFUSED("encode with nothing said of how", (IMGPIX->encode)(two, 2, 1, NULL, &file));
    TRUE_THAT("which leaves no bytes and no length", !file.bytes && !file.len);
    REFUSED("encode with nowhere to put the bytes", (IMGPIX->encode)(two, 2, 1, &how, NULL));
    why = -1;
    REFUSED("encode_file with no path", (IMGPIX->encode_file)(NULL, two, 2, 1, &how, &why));
    HELD("and no reason of the system's", why, 0);
    why = -1;
    REFUSED("encode_file with no pixels", (IMGPIX->encode_file)(absent, NULL, 2, 1, &how, &why));
    HELD("and no reason of the system's", why, 0);
    why = -1;
    REFUSED("encode_file with nothing said of how", (IMGPIX->encode_file)(absent, two, 2, 1, NULL, &why));
    HELD("which still writes its reason, and has none", why, 0);
    REFUSED("encode_file with no path and nowhere to say why", (IMGPIX->encode_file)(NULL, two, 2, 1, &how, NULL));

    (IMGPIX->free_bytes)(NULL);
    TRUE_THAT("free_bytes of a NULL does nothing", 1);
    file.bytes = NULL;
    file.len   = 0;
    (IMGPIX->free_bytes)(&file);
    TRUE_THAT("free_bytes of a structure with no bytes in it leaves it so", !file.bytes && !file.len);
    HELD("encode of two pixels", (IMGPIX->encode)(two, 2, 1, &how, &file), IMGPIX_ABI_OK);
    TRUE_THAT("which gives bytes that begin as a PNG does", file.bytes != NULL && file.len > 8 && memcmp(file.bytes, "\x89PNG", 4) == 0);
    (IMGPIX->free_bytes)(&file);
    TRUE_THAT("free_bytes of them leaves a NULL and no length", !file.bytes && !file.len);
    (IMGPIX->free_bytes)(&file);
    TRUE_THAT("and a second time", !file.bytes && !file.len);

    XPUSHs(sv_2mortal(newSViv(made)));

void
written_sizes()
  PPCODE:
    EXTEND(SP, 9);
    mPUSHu(sizeof(imgpix_abi_bytes));
    mPUSHu(offsetof(imgpix_abi_bytes, bytes));
    mPUSHu(offsetof(imgpix_abi_bytes, len));
    mPUSHu(sizeof(imgpix_abi_how));
    mPUSHu(offsetof(imgpix_abi_how, size));
    mPUSHu(offsetof(imgpix_abi_how, format));
    mPUSHu(offsetof(imgpix_abi_how, quality));
    mPUSHu(offsetof(imgpix_abi_how, flags));
    mPUSHu(offsetof(imgpix_abi_how, over));

void
encode(rgba, width, height, how)
    SV *rgba
    UV width
    UV height
    SV *how
  PREINIT:
    STRLEN len, how_len;
    uint8_t *pixels, *given = NULL;
    imgpix_abi_bytes made;
    int code;
  PPCODE:
    /* how is the bytes of a structure as the test packed them, handed over
     * in room of exactly their own length: a read past what its size says
     * is there is then a read out of bounds, which whatever watches memory
     * sees. undef is no structure at all. */
    pixels = alone(aTHX_ rgba, &len);
    if (SvOK(how))
        given = alone(aTHX_ how, &how_len);
    spoil_bytes(&made);
    code = (IMGPIX->encode)(pixels, (uint32_t)width, (uint32_t)height, (const imgpix_abi_how *)given, &made);
    Safefree(pixels);
    if (given)
        Safefree(given);
    EXTEND(SP, 3);
    mPUSHi(code);
    if (code == IMGPIX_ABI_OK && made.bytes)
        PUSHs(sv_2mortal(newSVpvn((const char *)made.bytes, (STRLEN)made.len)));
    else if (made.bytes || made.len)
        PUSHs(sv_2mortal(newSVpvs("something was left")));
    else
        PUSHs(&PL_sv_undef);
    if (code == IMGPIX_ABI_OK || !made.bytes)
        (IMGPIX->free_bytes)(&made);
    PUSHs(BYTES_LEFT(made));

void
encode_file(path, rgba, width, height, how, with_why)
    SV *path
    SV *rgba
    UV width
    UV height
    SV *how
    IV with_why
  PREINIT:
    STRLEN len, how_len;
    uint8_t *pixels, *given = NULL;
    int code, why = -1;
  PPCODE:
    pixels = alone(aTHX_ rgba, &len);
    if (SvOK(how))
        given = alone(aTHX_ how, &how_len);
    code = (IMGPIX->encode_file)(SvOK(path) ? SvPVbyte_nolen(path) : NULL, pixels, (uint32_t)width, (uint32_t)height,
                                 (const imgpix_abi_how *)given, with_why ? &why : NULL);
    Safefree(pixels);
    if (given)
        Safefree(given);
    EXTEND(SP, 2);
    mPUSHi(code);
    mPUSHi(why);

void
hold_bytes(rgba, width, height)
    SV *rgba
    UV width
    UV height
  PREINIT:
    STRLEN len;
    uint8_t *pixels;
    imgpix_abi_how how;
    int code;
  PPCODE:
    (IMGPIX->free_bytes)(&kept_bytes);
    memset(&how, 0, sizeof how);
    how.size   = sizeof how;
    how.format = IMGPIX_ABI_PNG;
    pixels = alone(aTHX_ rgba, &len);
    code = (IMGPIX->encode)(pixels, (uint32_t)width, (uint32_t)height, &how, &kept_bytes);
    Safefree(pixels);
    EXTEND(SP, 2);
    mPUSHi(code);
    mPUSHu((UV)kept_bytes.len);

void
held_bytes()
  PPCODE:
    /* The bytes that hold_bytes kept, read after the pixels they were made
     * from have gone. */
    if (kept_bytes.bytes)
        XPUSHs(sv_2mortal(newSVpvn((const char *)kept_bytes.bytes, (STRLEN)kept_bytes.len)));
    else
        XPUSHs(&PL_sv_undef);

void
let_bytes_go()
  PPCODE:
    (IMGPIX->free_bytes)(&kept_bytes);
    XPUSHs(BYTES_LEFT(kept_bytes));

void
meta_sizes()
  PPCODE:
    EXTEND(SP, 21);
    mPUSHu(sizeof(imgpix_abi_text));
    mPUSHu(offsetof(imgpix_abi_text, keyword));
    mPUSHu(offsetof(imgpix_abi_text, keyword_len));
    mPUSHu(offsetof(imgpix_abi_text, text));
    mPUSHu(offsetof(imgpix_abi_text, text_len));
    mPUSHu(offsetof(imgpix_abi_text, language));
    mPUSHu(offsetof(imgpix_abi_text, language_len));
    mPUSHu(offsetof(imgpix_abi_text, translated));
    mPUSHu(offsetof(imgpix_abi_text, translated_len));
    mPUSHu(sizeof(imgpix_abi_meta));
    mPUSHu(offsetof(imgpix_abi_meta, exif));
    mPUSHu(offsetof(imgpix_abi_meta, exif_len));
    mPUSHu(offsetof(imgpix_abi_meta, icc));
    mPUSHu(offsetof(imgpix_abi_meta, icc_len));
    mPUSHu(offsetof(imgpix_abi_meta, xmp));
    mPUSHu(offsetof(imgpix_abi_meta, xmp_len));
    mPUSHu(offsetof(imgpix_abi_meta, text));
    mPUSHu(offsetof(imgpix_abi_meta, texts));
    mPUSHu(sizeof(imgpix_abi_exif));
    mPUSHu(offsetof(imgpix_abi_exif, x_resolution));
    mPUSHu(offsetof(imgpix_abi_exif, lens));

void
meta(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    uint8_t *own;
    imgpix_abi_meta said;
    int code;
  PPCODE:
    /* The answer, what was said as a hash or undef, and whether giving it
     * back left a structure of nothing. */
    own = alone(aTHX_ bytes, &len);
    spoil_meta(&said);
    code = (IMGPIX->meta)(own, len, &said);
    Safefree(own);
    EXTEND(SP, 3);
    mPUSHi(code);
    if (code == IMGPIX_ABI_OK) {
        PUSHs(said_as_hash(aTHX_ &said));
        (IMGPIX->free_meta)(&said);
    } else {
        PUSHs(&PL_sv_undef);
    }
    PUSHs(nothing_said(&said) ? &PL_sv_yes : &PL_sv_no);

void
meta_file(path, with_why)
    SV *path
    IV with_why
  PREINIT:
    imgpix_abi_meta said;
    int code, why = -1;
  PPCODE:
    spoil_meta(&said);
    code = (IMGPIX->meta_file)(SvOK(path) ? SvPVbyte_nolen(path) : NULL, &said, with_why ? &why : NULL);
    EXTEND(SP, 4);
    mPUSHi(code);
    if (code == IMGPIX_ABI_OK) {
        PUSHs(said_as_hash(aTHX_ &said));
        (IMGPIX->free_meta)(&said);
    } else {
        PUSHs(&PL_sv_undef);
    }
    PUSHs(nothing_said(&said) ? &PL_sv_yes : &PL_sv_no);
    mPUSHi(why);

void
hold_meta(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    uint8_t *own;
    int code;
  PPCODE:
    (IMGPIX->free_meta)(&kept_meta);
    own  = alone(aTHX_ bytes, &len);
    code = (IMGPIX->meta)(own, len, &kept_meta);
    Safefree(own);
    XPUSHs(sv_2mortal(newSViv(code)));

void
held_meta()
  PPCODE:
    /* What hold_meta kept, read after the bytes it came from have gone. */
    XPUSHs(said_as_hash(aTHX_ &kept_meta));

void
let_meta_go()
  PPCODE:
    (IMGPIX->free_meta)(&kept_meta);
    XPUSHs(nothing_said(&kept_meta) ? &PL_sv_yes : &PL_sv_no);

void
encode_meta(rgba, width, height, how, said)
    SV *rgba
    UV width
    UV height
    SV *how
    SV *said
  PREINIT:
    STRLEN len, how_len;
    uint8_t *pixels, *given = NULL;
    imgpix_abi_meta beside;
    imgpix_abi_text *list = NULL;
    imgpix_abi_bytes made;
    int code;
  PPCODE:
    /* said is a hash as metadata gives one, or undef for nothing said at
     * all, which is a NULL. Each part of it is handed over in room of
     * exactly its own length. */
    pixels = alone(aTHX_ rgba, &len);
    if (SvOK(how))
        given = alone(aTHX_ how, &how_len);
    if (SvOK(said))
        said_made(aTHX_ said, &beside, &list);
    spoil_bytes(&made);
    code = (IMGPIX->encode_meta)(pixels, (uint32_t)width, (uint32_t)height, (const imgpix_abi_how *)given,
                                 SvOK(said) ? &beside : NULL, &made);
    Safefree(pixels);
    if (given)
        Safefree(given);
    if (SvOK(said))
        said_unmade(&beside, list);
    EXTEND(SP, 3);
    mPUSHi(code);
    if (code == IMGPIX_ABI_OK && made.bytes)
        PUSHs(sv_2mortal(newSVpvn((const char *)made.bytes, (STRLEN)made.len)));
    else if (made.bytes || made.len)
        PUSHs(sv_2mortal(newSVpvs("something was left")));
    else
        PUSHs(&PL_sv_undef);
    if (code == IMGPIX_ABI_OK || !made.bytes)
        (IMGPIX->free_bytes)(&made);
    PUSHs(BYTES_LEFT(made));

void
encode_file_meta(path, rgba, width, height, how, said, with_why)
    SV *path
    SV *rgba
    UV width
    UV height
    SV *how
    SV *said
    IV with_why
  PREINIT:
    STRLEN len, how_len;
    uint8_t *pixels, *given = NULL;
    imgpix_abi_meta beside;
    imgpix_abi_text *list = NULL;
    int code, why = -1;
  PPCODE:
    pixels = alone(aTHX_ rgba, &len);
    if (SvOK(how))
        given = alone(aTHX_ how, &how_len);
    if (SvOK(said))
        said_made(aTHX_ said, &beside, &list);
    code = (IMGPIX->encode_file_meta)(SvOK(path) ? SvPVbyte_nolen(path) : NULL, pixels, (uint32_t)width, (uint32_t)height,
                                      (const imgpix_abi_how *)given, SvOK(said) ? &beside : NULL, with_why ? &why : NULL);
    Safefree(pixels);
    if (given)
        Safefree(given);
    if (SvOK(said))
        said_unmade(&beside, list);
    EXTEND(SP, 2);
    mPUSHi(code);
    mPUSHi(why);

void
exif(bytes)
    SV *bytes
  PREINIT:
    STRLEN len;
    uint8_t *own;
    imgpix_abi_exif read;
    int code;
  PPCODE:
    /* The answer, and then each thing of the structure by its name: a
     * number, or a list of the numbers under it. */
    own = alone(aTHX_ bytes, &len);
    memset(&read, 0x5A, sizeof read);
    code = (IMGPIX->exif)(own, len, &read);
    Safefree(own);
    mXPUSHi(code);
    READ_ONE(orientation);
    READ_ONE(resolution_unit);
    READ_ONE(iso);
    READ_ONE(pixel_width);
    READ_ONE(pixel_height);
    READ_MANY(x_resolution);
    READ_MANY(y_resolution);
    READ_MANY(exposure_time);
    READ_MANY(f_number);
    READ_MANY(focal_length);
    READ_MANY(altitude);
    READ_MANY(latitude);
    READ_MANY(longitude);
    READ_ONE(south);
    READ_ONE(west);
    READ_ONE(below);
    READ_MANY(make);
    READ_MANY(model);
    READ_MANY(software);
    READ_MANY(date);
    READ_MANY(date_original);
    READ_MANY(date_digitized);
    READ_MANY(artist);
    READ_MANY(copyright);
    READ_MANY(description);
    READ_MANY(lens);

void
exif_turn(bytes, turned, with_found)
    SV *bytes
    UV turned
    IV with_found
  PREINIT:
    STRLEN len;
    uint8_t *own;
    int code, found = -1;
  PPCODE:
    /* The answer, the block as the call left it, and whether an entry was
     * found, which is -1 where the call was given nowhere to say. */
    own  = alone(aTHX_ bytes, &len);
    code = (IMGPIX->exif_turn)(own, len, (uint32_t)turned, with_found ? &found : NULL);
    EXTEND(SP, 3);
    mPUSHi(code);
    PUSHs(sv_2mortal(newSVpvn((const char *)own, len)));
    mPUSHi(found);
    Safefree(own);

void
misuse_meta(png, block)
    SV *png
    SV *block
  PREINIT:
    STRLEN png_len, block_len;
    uint8_t *file, *exif_block;
    imgpix_abi_meta said, wrong;
    imgpix_abi_text piece;
    imgpix_abi_exif read;
    imgpix_abi_how how;
    imgpix_abi_bytes written;
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    int made = 0, found, why;
  PPCODE:
    /* Every NULL the seven members of version 2 can be handed, where no
     * value from Perl can reach. What comes back is a line for each check
     * that went another way, and then how many checks were made. */
    file       = alone(aTHX_ png, &png_len);
    exif_block = alone(aTHX_ block, &block_len);
    memset(&how, 0, sizeof how);
    how.size   = sizeof how;
    how.format = IMGPIX_ABI_PNG;

    REFUSED("meta with nowhere to put what is said", (IMGPIX->meta)(file, png_len, NULL));
    spoil_meta(&said);
    REFUSED("meta with no bytes", (IMGPIX->meta)(NULL, png_len, &said));
    TRUE_THAT("which leaves a structure of nothing", nothing_said(&said));
    spoil_meta(&said);
    REFUSED("meta with no bytes and no length", (IMGPIX->meta)(NULL, 0, &said));
    TRUE_THAT("which leaves a structure of nothing", nothing_said(&said));
    spoil_meta(&said);
    HELD("meta of no bytes that are somewhere", (IMGPIX->meta)(file, 0, &said), IMGPIX_ABI_E_IMAGE);
    TRUE_THAT("which leaves a structure of nothing", nothing_said(&said));

    why = -1;
    REFUSED("meta_file with no path", (IMGPIX->meta_file)(NULL, &said, &why));
    HELD("and no reason of the system's", why, 0);
    why = -1;
    REFUSED("meta_file with nowhere to put what is said", (IMGPIX->meta_file)("t/data/smoke/smoke.png", NULL, &why));
    HELD("and no reason of the system's", why, 0);
    REFUSED("meta_file with neither and nowhere to say why", (IMGPIX->meta_file)(NULL, NULL, NULL));

    (IMGPIX->free_meta)(NULL);
    TRUE_THAT("free_meta of a NULL does nothing", 1);
    memset(&said, 0, sizeof said);
    (IMGPIX->free_meta)(&said);
    TRUE_THAT("free_meta of a structure of nothing leaves it so", nothing_said(&said));

    spoil_bytes(&written);
    HELD("encode_meta with nothing to say, which is a NULL", (IMGPIX->encode_meta)(two, 2, 1, &how, NULL, &written), IMGPIX_ABI_OK);
    TRUE_THAT("which gives bytes that begin as a PNG does", written.bytes != NULL && written.len > 8 && memcmp(written.bytes, "\x89PNG", 4) == 0);
    (IMGPIX->free_bytes)(&written);
    REFUSED("encode_meta with nowhere to put the bytes", (IMGPIX->encode_meta)(two, 2, 1, &how, NULL, NULL));
    memset(&wrong, 0, sizeof wrong);
    spoil_bytes(&written);
    HELD("encode_meta with a structure of nothing", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written), IMGPIX_ABI_OK);
    (IMGPIX->free_bytes)(&written);
    wrong.exif_len = 5;
    spoil_bytes(&written);
    REFUSED("encode_meta with an Exif block that is nowhere and has a length", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    TRUE_THAT("which leaves no bytes and no length", !written.bytes && !written.len);
    memset(&wrong, 0, sizeof wrong);
    wrong.icc_len = 5;
    REFUSED("or a profile that is", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    memset(&wrong, 0, sizeof wrong);
    wrong.xmp_len = 5;
    REFUSED("or a packet", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    memset(&wrong, 0, sizeof wrong);
    wrong.texts = 1;
    REFUSED("or text that is nowhere and has a count", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    memset(&piece, 0, sizeof piece);
    piece.keyword     = (const uint8_t *)"Title";
    piece.keyword_len = 5;
    piece.text_len    = 3;
    wrong.text = &piece;
    REFUSED("or a piece of text whose words are nowhere and have a length", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    piece.text_len = 0;
    spoil_bytes(&written);
    HELD("a piece of text of no words, which are nowhere, is a piece of text", (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written), IMGPIX_ABI_OK);
    (IMGPIX->free_bytes)(&written);
    wrong.texts = 1025;
    REFUSED("and 1025 pieces of text are more than there may be, which is said before the second is looked at",
            (IMGPIX->encode_meta)(two, 2, 1, &how, &wrong, &written));
    why = -1;
    memset(&wrong, 0, sizeof wrong);
    wrong.exif_len = 5;
    REFUSED("encode_file_meta with an Exif block that is nowhere and has a length",
            (IMGPIX->encode_file_meta)("t/abi-build-no-such-file.png", two, 2, 1, &how, &wrong, &why));
    HELD("and no reason of the system's", why, 0);
    REFUSED("encode_file_meta with no path", (IMGPIX->encode_file_meta)(NULL, two, 2, 1, &how, NULL, NULL));

    REFUSED("exif with nowhere to put what is read", (IMGPIX->exif)(exif_block, block_len, NULL));
    memset(&read, 0x5A, sizeof read);
    REFUSED("exif with no bytes", (IMGPIX->exif)(NULL, block_len, &read));
    TRUE_THAT("which leaves a structure of noughts", read.orientation == 0 && read.lens[1] == 0);
    memset(&read, 0x5A, sizeof read);
    HELD("exif of bytes that are no block", (IMGPIX->exif)(file, png_len, &read), IMGPIX_ABI_E_IMAGE);
    TRUE_THAT("which leaves a structure of noughts", read.orientation == 0 && read.lens[1] == 0);

    found = -1;
    REFUSED("exif_turn with no bytes", (IMGPIX->exif_turn)(NULL, block_len, 1, &found));
    HELD("which found nothing", found, 0);
    REFUSED("exif_turn to a way that is nought", (IMGPIX->exif_turn)(exif_block, block_len, 0, &found));
    REFUSED("or to a way that is nine", (IMGPIX->exif_turn)(exif_block, block_len, 9, &found));
    HELD("exif_turn with nowhere to say whether it found an entry", (IMGPIX->exif_turn)(exif_block, block_len, 3, NULL), IMGPIX_ABI_OK);
    (void)(IMGPIX->exif)(exif_block, block_len, &read);
    HELD("which wrote the way all the same", read.orientation, 3);
    found = -1;
    HELD("exif_turn of bytes that are no block", (IMGPIX->exif_turn)(file, png_len, 1, &found), IMGPIX_ABI_E_IMAGE);
    HELD("which found nothing", found, 0);
    Safefree(file);
    Safefree(exif_block);
    XPUSHs(sv_2mortal(newSViv(made)));

