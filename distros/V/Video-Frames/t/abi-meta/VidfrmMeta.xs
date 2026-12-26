#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "vidfrm_abi.h"

#include <string.h>

/* A consumer of the members that came with metadata. It knows the
 * installed header and nothing else. Until its BOOT has the table, every
 * member it calls answers that it was given a wrong argument. */
static int no_begin(const char *p, const vidfrm_abi_how *h, const vidfrm_abi_item *i, size_t c, vidfrm_abi_writer **o, int *w) { (void)p; (void)h; (void)i; (void)c; (void)o; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_frame(vidfrm_abi_writer *v, const uint8_t *r, const uint8_t *d, size_t l, int *w) { (void)v; (void)r; (void)d; (void)l; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_open(const char *p, vidfrm_abi_meta **o, int *w) { (void)p; (void)o; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_item(const vidfrm_abi_meta *m, size_t n, vidfrm_abi_item *o) { (void)m; (void)n; (void)o; return VIDFRM_ABI_E_ARGUMENT; }
static void no_close(vidfrm_abi_meta *m) { (void)m; }
static int no_meta(vidfrm_abi_reader *r, vidfrm_abi_meta **o, int *w) { (void)r; (void)o; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_data(vidfrm_abi_reader *r, uint32_t n, unsigned u, uint8_t id[16], const uint8_t **b, size_t *l, int *w) { (void)r; (void)n; (void)u; (void)id; (void)b; (void)l; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_amend(const char *p, const char *t, const vidfrm_abi_item *i, size_t c, unsigned f, vidfrm_abi_amended *a, int *w) { (void)p; (void)t; (void)i; (void)c; (void)f; (void)a; (void)w; return VIDFRM_ABI_E_ARGUMENT; }

static const vidfrm_abi nothing_yet = {
    VIDFRM_ABI_VERSION, (uint32_t)sizeof(vidfrm_abi), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
    NULL, NULL, NULL, NULL, NULL, no_begin, no_frame, no_open, no_item, no_close, no_meta, no_data, no_amend
};

static const vidfrm_abi *VIDFRM = &nothing_yet;

/* What this consumer says of the video it writes: one of each kind. */
static const uint8_t picture[] = "\x89PNG\r\n\x1A\n a cover";

static const vidfrm_abi_item said[] = {
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", NULL, (const uint8_t *)"Tulip", 5, 0, 0 },
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_NUMBER, 0, "season", NULL, NULL, 0, 3, 0 },
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_PAIR, 0, "track", NULL, NULL, 0, 3, 12 },
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_BYTES, 0, "cover", NULL, picture, sizeof picture - 1, 0, 0 },
    { VIDFRM_ABI_ITEM_CODE, VIDFRM_ABI_TYPE_TEXT, 0, "abcd", NULL, (const uint8_t *)"raw", 3, 0, 0 },
    { VIDFRM_ABI_ITEM_OWN, VIDFRM_ABI_TYPE_TEXT, 0, "SEED", "com.apple.iTunes", (const uint8_t *)"tulip", 5, 0, 0 },
    { VIDFRM_ABI_ITEM_KEY, VIDFRM_ABI_TYPE_TEXT, 0, "org.example.seed", NULL, (const uint8_t *)"tulip", 5, 0, 0 },
    { VIDFRM_ABI_ITEM_HEAD, VIDFRM_ABI_TYPE_NUMBER, 0, "made", NULL, NULL, 0, 3880000000u, 0 },
    { VIDFRM_ABI_ITEM_HEAD, VIDFRM_ABI_TYPE_TEXT, 0, "language", NULL, (const uint8_t *)"fra", 3, 0, 0 },
    { VIDFRM_ABI_ITEM_HEAD, VIDFRM_ABI_TYPE_NUMBER, 0, "rotation", NULL, NULL, 0, 90, 0 },
    { VIDFRM_ABI_ITEM_XMP, VIDFRM_ABI_TYPE_BYTES, 0, NULL, NULL, (const uint8_t *)"<x/>", 4, 0, 0 },
    { VIDFRM_ABI_ITEM_CHAPTER, VIDFRM_ABI_TYPE_TEXT, 0, NULL, NULL, (const uint8_t *)"Opening", 7, 0, 0 },
    { VIDFRM_ABI_ITEM_CHAPTER, VIDFRM_ABI_TYPE_TEXT, 0, NULL, NULL, (const uint8_t *)"Later", 5, 2, 0 }
};
#define SAID (sizeof said / sizeof said[0])

/* And what it then changes: a title set, a season removed, a key added. */
static const vidfrm_abi_item changed[] = {
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", NULL, (const uint8_t *)"Rose", 4, 0, 0 },
    { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_NONE, 0, "season", NULL, NULL, 0, 0, 0 },
    { VIDFRM_ABI_ITEM_KEY, VIDFRM_ABI_TYPE_TEXT, 0, "org.example.amended", NULL, (const uint8_t *)"yes", 3, 0, 0 }
};

static int nulls_tried = 0, nulls_refused = 0;

static void refused(int answer)
{
    nulls_tried++;
    if (answer == VIDFRM_ABI_E_ARGUMENT)
        nulls_refused++;
}

/* An item as text a test can hold to another: its numbers, its two names
 * and its bytes. The name of a code is four bytes with nothing after. */
static SV *item_said(pTHX_ const vidfrm_abi_item *item)
{
    SV *made = newSVpvf("%lu|%lu|%lu|", (unsigned long)item->kind, (unsigned long)item->type, (unsigned long)item->from);

    if (item->name && item->kind == VIDFRM_ABI_ITEM_CODE)
        sv_catpvn(made, item->name, 4);
    else if (item->name)
        sv_catpv(made, item->name);
    sv_catpvs(made, "|");
    if (item->space)
        sv_catpv(made, item->space);
    sv_catpvs(made, "|");
    if (item->bytes)
        sv_catpvn(made, (const char *)item->bytes, item->len);
    sv_catpvf(made, "|%.0" NVff "|%.0" NVff, (NV)item->number, (NV)item->second);
    return made;
}

MODULE = VidfrmMeta  PACKAGE = VidfrmMeta

PROTOTYPES: DISABLE

BOOT:
{
    SV *at = eval_pv(Perl_form(aTHX_
        "require Video::Frames; Video::Frames::_abi_ptr(%lu, %lu)",
        (unsigned long)VIDFRM_ABI_VERSION,
        (unsigned long)sizeof(vidfrm_abi)), TRUE);
    VIDFRM = INT2PTR(const vidfrm_abi *, SvUV(at));
}

void
sizes()
  PPCODE:
    EXTEND(SP, 8);
    mPUSHu(VIDFRM->abi_version);
    mPUSHu(VIDFRM->size);
    mPUSHu(sizeof(vidfrm_abi));
    mPUSHu(sizeof(vidfrm_abi_item));
    mPUSHu(sizeof(vidfrm_abi_amended));
    mPUSHu(sizeof(vidfrm_abi_how));
    mPUSHi(VIDFRM_ABI_HAS(VIDFRM, writer_begin_with) ? 1 : 0);
    mPUSHi(VIDFRM_ABI_HAS(VIDFRM, amend) ? 1 : 0);
    XSRETURN(8);

void
write_tagged(path, frames, width, height, with = 1)
    const char *path
    AV *frames
    UV width
    UV height
    IV with
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_written about;
    char data[32];
    SSize_t i, n;
    int code, why = -7;
  PPCODE:
    /* A video written with everything this consumer says of it, and a few
     * bytes of data with each frame. */
    n = av_len(frames) + 1;
    memset(&how, 0, sizeof how);
    how.size       = (uint32_t)sizeof how;
    how.width      = (uint32_t)width;
    how.height     = (uint32_t)height;
    how.frames     = (uint32_t)n;
    how.frame_data = 16;
    memset(&about, 0, sizeof about);
    code = (VIDFRM->writer_begin_with)(path, &how, with ? said : NULL, with ? SAID : 0, &video, &why);
    for (i = 0; i < n && code == VIDFRM_ABI_OK; i++) {
        STRLEN len;
        const char *rgba = SvPV(*av_fetch(frames, i, 0), len);
        int said_len = sprintf(data, "frame %d", (int)i);

        code = len == width * height * 4 ? (VIDFRM->writer_frame_with)(video, (const uint8_t *)rgba, (const uint8_t *)data, (size_t)said_len, &why)
                                         : VIDFRM_ABI_E_ARGUMENT;
    }
    if (code == VIDFRM_ABI_OK)
        code = (VIDFRM->writer_end)(video, &about, &why);
    else
        (VIDFRM->writer_abandon)(video);
    EXTEND(SP, 3);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.bytes);
    XSRETURN(3);

void
write_from(path, frames, width, height, meta)
    const char *path
    AV *frames
    UV width
    UV height
    SV *meta
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_written about;
    const vidfrm_abi_item *items;
    SV *list, **first;
    STRLEN packed;
    SSize_t i, n;
    size_t count;
    int code, why = -7, got;
  PPCODE:
    /* A video written with what a person gave as a hash: the hash is
     * turned into items by Video::Frames' own door, and the items are
     * handed to the table. */
    n = av_len(frames) + 1;
    {
        dSP;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 5);
        mPUSHp("write_from", 10);
        PUSHs(meta);
        mPUSHi((IV)n);
        mPUSHi(30);
        mPUSHi(1);
        PUTBACK;
        got = call_pv("Video::Frames::_abi_items", G_SCALAR);
        SPAGAIN;
        list = got == 1 ? SvREFCNT_inc(POPs) : NULL;
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    /* Perl ran, and may have moved the stack: where to answer is worked
     * out again from its base. */
    SP = PL_stack_base + ax - 1;
    if (!list || !SvROK(list) || SvTYPE(SvRV(list)) != SVt_PVAV)
        croak("write_from: the door gave no list");
    sv_2mortal(list);
    first = av_fetch((AV *)SvRV(list), 0, 0);
    items = (const vidfrm_abi_item *)(const void *)SvPV(*first, packed);
    count = packed / sizeof(vidfrm_abi_item);
    memset(&how, 0, sizeof how);
    how.size   = (uint32_t)sizeof how;
    how.width  = (uint32_t)width;
    how.height = (uint32_t)height;
    how.frames = (uint32_t)n;
    memset(&about, 0, sizeof about);
    code = (VIDFRM->writer_begin_with)(path, &how, count ? items : NULL, count, &video, &why);
    for (i = 0; i < n && code == VIDFRM_ABI_OK; i++) {
        STRLEN len;
        const char *rgba = SvPV(*av_fetch(frames, i, 0), len);

        code = len == width * height * 4 ? (VIDFRM->writer_frame)(video, (const uint8_t *)rgba, &why) : VIDFRM_ABI_E_ARGUMENT;
    }
    if (code == VIDFRM_ABI_OK)
        code = (VIDFRM->writer_end)(video, &about, &why);
    else
        (VIDFRM->writer_abandon)(video);
    EXTEND(SP, 4);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.bytes);
    mPUSHu(count);
    XSRETURN(4);

void
given()
  PREINIT:
    size_t n;
  PPCODE:
    /* What this consumer says, as text, for the test to hold what is read
     * back to. */
    EXTEND(SP, (SSize_t)SAID);
    for (n = 0; n < SAID; n++)
        mPUSHs(item_said(aTHX_ &said[n]));
    XSRETURN((I32)SAID);

void
read_tagged(path)
    const char *path
  PREINIT:
    vidfrm_abi_meta *meta = (vidfrm_abi_meta *)&meta;
    vidfrm_abi_item item;
    size_t n;
    I32 count = 2;
    int code, why = -7, past;
  PPCODE:
    code = (VIDFRM->meta_open)(path, &meta, &why);
    mXPUSHi(code);
    mXPUSHi(why);
    if (code != VIDFRM_ABI_OK) {
        mXPUSHi(meta == NULL);
        XSRETURN(3);
    }
    for (n = 0; (VIDFRM->meta_item)(meta, n, &item) == VIDFRM_ABI_OK; n++) {
        mXPUSHs(item_said(aTHX_ &item));
        count++;
    }
    /* Past the last: refused, and what was to be filled holds noughts. */
    memset(&item, 0xFF, sizeof item);
    past = (VIDFRM->meta_item)(meta, n, &item);
    mXPUSHi(past == VIDFRM_ABI_E_ARGUMENT && item.kind == 0 && item.name == NULL && item.bytes == NULL && item.len == 0);
    (VIDFRM->meta_close)(meta);
    (VIDFRM->meta_close)(NULL);
    XSRETURN(count + 1);

void
reader_side(path)
    const char *path
  PREINIT:
    vidfrm_abi_reader *reader = NULL;
    vidfrm_abi_meta *meta = NULL;
    vidfrm_abi_info info;
    vidfrm_abi_item item;
    const uint8_t *bytes;
    uint8_t id[16];
    size_t len, n = 0;
    uint32_t frame;
    I32 count = 2;
    int code, why = -7;
  PPCODE:
    /* Through a reader: how many items its file has, and the data of each
     * frame behind its id. */
    code = (VIDFRM->reader_open)(path, 1 << 20, &reader, &info, &why);
    if (code == VIDFRM_ABI_OK)
        code = (VIDFRM->reader_meta)(reader, &meta, &why);
    while (code == VIDFRM_ABI_OK && (VIDFRM->meta_item)(meta, n, &item) == VIDFRM_ABI_OK)
        n++;
    (VIDFRM->meta_close)(meta);
    mXPUSHi(code);
    mXPUSHu((UV)n);
    for (frame = 0; code == VIDFRM_ABI_OK && frame < info.frames; frame++) {
        code = (VIDFRM->reader_frame_data)(reader, frame, 0, id, &bytes, &len, &why);
        if (code == VIDFRM_ABI_OK && bytes) {
            SV *one = newSVpvn((const char *)id, 16);

            sv_catpvn(one, (const char *)bytes, len);
            mXPUSHs(one);
            count++;
        }
    }
    /* A second unit of the first frame: none, and that is no failure. */
    if (code == VIDFRM_ABI_OK) {
        code = (VIDFRM->reader_frame_data)(reader, 0, 1, id, &bytes, &len, &why);
        mXPUSHi(code == VIDFRM_ABI_OK && bytes == NULL && len == 0);
        count++;
    }
    (VIDFRM->reader_close)(reader);
    XSRETURN(count);

void
amend_it(path, to = NULL, flags = 0, size = sizeof(vidfrm_abi_amended))
    const char *path
    SV *to
    UV flags
    UV size
  PREINIT:
    vidfrm_abi_amended about;
    int code, why = -7;
  PPCODE:
    /* No second path, or one that is undef, is the file's own place. */
    memset(&about, 0xEE, sizeof about);
    about.size = (uint32_t)size;
    code = (VIDFRM->amend)(path, to && SvOK(to) ? SvPV_nolen(to) : NULL, changed, 3, (unsigned)flags, &about, &why);
    EXTEND(SP, 4);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.reason);
    mPUSHn((NV)about.bytes);
    XSRETURN(4);

void
old_how(path, rgba)
    const char *path
    SV *rgba
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    int begun, without, with, why = -7;
  PPCODE:
    /* A how of the size it had before a frame could have data: a frame is
     * written, and data offered with one is refused. */
    memset(&how, 0, sizeof how);
    how.size       = 32;
    how.width      = 16;
    how.height     = 16;
    how.frames     = 2;
    how.frame_data = 16;
    begun   = (VIDFRM->writer_begin_with)(path, &how, NULL, 0, &video, &why);
    without = (VIDFRM->writer_frame_with)(video, (const uint8_t *)SvPV_nolen(rgba), NULL, 0, &why);
    with    = (VIDFRM->writer_frame_with)(video, (const uint8_t *)SvPV_nolen(rgba), (const uint8_t *)"x", 1, &why);
    (VIDFRM->writer_abandon)(video);
    EXTEND(SP, 3);
    mPUSHi(begun);
    mPUSHi(without);
    mPUSHi(with);
    XSRETURN(3);

void
nulls(path, rgba)
    const char *path
    SV *rgba
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_reader *reader = NULL;
    vidfrm_abi_meta *meta = NULL;
    vidfrm_abi_info info;
    vidfrm_abi_item item;
    const uint8_t *bytes, *frame = (const uint8_t *)SvPV_nolen(rgba);
    uint8_t id[16];
    size_t len;
    int why = -7;
  PPCODE:
    /* Each place a pointer goes, handed a NULL in turn. */
    nulls_tried = nulls_refused = 0;
    memset(&how, 0, sizeof how);
    how.size   = (uint32_t)sizeof how;
    how.width  = 16;
    how.height = 16;
    how.frames = 1;
    refused((VIDFRM->writer_begin_with)(NULL, &how, said, SAID, &video, &why));
    refused((VIDFRM->writer_begin_with)(path, NULL, said, SAID, &video, &why));
    refused((VIDFRM->writer_begin_with)(path, &how, NULL, SAID, &video, &why));
    refused((VIDFRM->writer_begin_with)(path, &how, said, SAID, NULL, &why));
    refused((VIDFRM->writer_frame_with)(NULL, frame, NULL, 0, &why));
    refused((VIDFRM->meta_open)(NULL, &meta, &why));
    refused((VIDFRM->meta_open)(path, NULL, &why));
    refused((VIDFRM->meta_item)(NULL, 0, &item));
    refused((VIDFRM->reader_meta)(NULL, &meta, &why));
    refused((VIDFRM->reader_frame_data)(NULL, 0, 0, id, &bytes, &len, &why));
    refused((VIDFRM->amend)(NULL, NULL, changed, 3, 0, NULL, &why));
    refused((VIDFRM->amend)(path, NULL, NULL, 3, 0, NULL, &why));
    /* And with a video and a reader to hand. */
    if ((VIDFRM->writer_begin_with)(path, &how, NULL, 0, &video, NULL) == VIDFRM_ABI_OK) {
        refused((VIDFRM->writer_frame_with)(video, NULL, NULL, 0, &why));
        (VIDFRM->writer_abandon)(video);
    }
    if ((VIDFRM->writer_begin)(path, &how, &video, NULL) == VIDFRM_ABI_OK) {
        (VIDFRM->writer_frame)(video, frame, NULL);
        (VIDFRM->writer_end)(video, NULL, NULL);
    }
    if ((VIDFRM->reader_open)(path, 1 << 20, &reader, &info, NULL) == VIDFRM_ABI_OK) {
        refused((VIDFRM->reader_meta)(reader, NULL, &why));
        refused((VIDFRM->reader_frame_data)(reader, 0, 0, NULL, &bytes, &len, &why));
        refused((VIDFRM->reader_frame_data)(reader, 0, 0, id, NULL, &len, &why));
        refused((VIDFRM->reader_frame_data)(reader, 0, 0, id, &bytes, NULL, &why));
        if ((VIDFRM->reader_meta)(reader, &meta, NULL) == VIDFRM_ABI_OK) {
            refused((VIDFRM->meta_item)(meta, 0, NULL));
            (VIDFRM->meta_close)(meta);
        }
        (VIDFRM->reader_close)(reader);
    }
    EXTEND(SP, 2);
    mPUSHi(nulls_tried);
    mPUSHi(nulls_refused);
    XSRETURN(2);
