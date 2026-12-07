#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "vidfrm_abi.h"

#include <string.h>

/* A consumer of Video::Frames that knows the installed header and nothing
 * else. Until its BOOT has the table, every member answers that it was
 * given a wrong argument. */
static const char *no_words(int code) { (void)code; return "no table yet"; }
static int no_planes(const uint8_t *r, uint32_t w, uint32_t h, vidfrm_abi_planes *o) { (void)r; (void)w; (void)h; (void)o; return VIDFRM_ABI_E_ARGUMENT; }
static int no_rgba(const vidfrm_abi_planes *p, uint8_t *r) { (void)p; (void)r; return VIDFRM_ABI_E_ARGUMENT; }
static void no_free(vidfrm_abi_planes *p) { (void)p; }
static int no_coded(const uint8_t *r, const vidfrm_abi_how *h, vidfrm_abi_planes *o) { (void)r; (void)h; (void)o; return VIDFRM_ABI_E_ARGUMENT; }
static int no_begin(const char *p, const vidfrm_abi_how *h, vidfrm_abi_writer **o, int *w) { (void)p; (void)h; (void)o; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_frame(vidfrm_abi_writer *v, const uint8_t *r, int *w) { (void)v; (void)r; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_end(vidfrm_abi_writer *v, vidfrm_abi_written *a, int *w) { (void)v; (void)a; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static void no_abandon(vidfrm_abi_writer *v) { (void)v; }
static int no_open(const char *p, uint64_t m, vidfrm_abi_reader **o, vidfrm_abi_info *i, int *w) { (void)p; (void)m; (void)o; (void)i; (void)w; return VIDFRM_ABI_E_ARGUMENT; }
static int no_read(vidfrm_abi_reader *r, uint32_t n, vidfrm_abi_planes *o) { (void)r; (void)n; (void)o; return VIDFRM_ABI_E_ARGUMENT; }
static void no_close(vidfrm_abi_reader *r) { (void)r; }
static int no_player(const vidfrm_abi_show *s, vidfrm_abi_player **o) { (void)s; (void)o; return VIDFRM_ABI_E_ARGUMENT; }
static void no_size(const vidfrm_abi_player *p, uint32_t *w, uint32_t *h) { (void)p; (void)w; (void)h; }
static int no_show(vidfrm_abi_player *p, const uint8_t *r, uint32_t w, uint32_t h, int *k) { (void)p; (void)r; (void)w; (void)h; (void)k; return VIDFRM_ABI_E_ARGUMENT; }
static void no_stop(vidfrm_abi_player *p) { (void)p; }

static const vidfrm_abi nothing_yet = {
    VIDFRM_ABI_VERSION, (uint32_t)sizeof(vidfrm_abi), no_words, no_planes, no_rgba, no_free, no_coded,
    no_begin, no_frame, no_end, no_abandon, no_open, no_read, no_close, no_player, no_size, no_show, no_stop
};

static const vidfrm_abi *VIDFRM = &nothing_yet;

/* How many places a pointer goes that were handed a NULL and refused it. */
static int nulls_tried = 0, nulls_refused = 0;

static void refused(int answer)
{
    nulls_tried++;
    if (answer == VIDFRM_ABI_E_ARGUMENT)
        nulls_refused++;
}

static int all_noughts(const void *at, size_t count)
{
    const unsigned char *bytes = at;
    size_t i;

    for (i = 0; i < count; i++)
        if (bytes[i])
            return 0;
    return 1;
}

MODULE = VidfrmConsumer  PACKAGE = VidfrmConsumer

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
table()
  PPCODE:
    /* Its version, its size, the size this consumer was compiled with,
     * and the sizes of the five structures. */
    EXTEND(SP, 8);
    mPUSHu(VIDFRM->abi_version);
    mPUSHu(VIDFRM->size);
    mPUSHu(sizeof(vidfrm_abi));
    mPUSHu(sizeof(vidfrm_abi_planes));
    mPUSHu(sizeof(vidfrm_abi_how));
    mPUSHu(sizeof(vidfrm_abi_info));
    mPUSHu(sizeof(vidfrm_abi_written));
    mPUSHu(sizeof(vidfrm_abi_show));
    XSRETURN(8);

int
has_last()
  CODE:
    RETVAL = VIDFRM_ABI_HAS(VIDFRM, player_next) && VIDFRM_ABI_HAS(VIDFRM, error_message);
  OUTPUT:
    RETVAL

const char *
words(code)
    int code
  CODE:
    RETVAL = (VIDFRM->error_message)(code);
  OUTPUT:
    RETVAL

void
write_video(path, frames, width, height, quality, count = 0)
    const char *path
    AV *frames
    UV width
    UV height
    UV quality
    UV count
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_written about;
    SSize_t i, n;
    int code, why = -7;
  PPCODE:
    /* A video written through the table: every frame handed over where
     * it lies in perl's own memory. */
    n = av_len(frames) + 1;
    memset(&how, 0, sizeof how);
    how.size    = (uint32_t)sizeof how;
    how.width   = (uint32_t)width;
    how.height  = (uint32_t)height;
    how.frames  = (uint32_t)(count ? count : (UV)n);
    how.quality = (uint32_t)quality;
    memset(&about, 0, sizeof about);
    code = (VIDFRM->writer_begin)(path, &how, &video, &why);
    for (i = 0; i < n && code == VIDFRM_ABI_OK; i++) {
        STRLEN len;
        const char *rgba = SvPV(*av_fetch(frames, i, 0), len);

        code = len == width * height * 4 ? (VIDFRM->writer_frame)(video, (const uint8_t *)rgba, &why) : VIDFRM_ABI_E_ARGUMENT;
    }
    if (code == VIDFRM_ABI_OK)
        code = (VIDFRM->writer_end)(video, &about, &why);
    else
        (VIDFRM->writer_abandon)(video);
    EXTEND(SP, 5);
    mPUSHi(code);
    mPUSHi(why);
    mPUSHn((NV)about.bytes);
    mPUSHu(about.frames);
    mPUSHu(about.level);
    XSRETURN(5);

void
read_video(path, most = 16777216)
    const char *path
    UV most
  PREINIT:
    vidfrm_abi_reader *video = NULL;
    vidfrm_abi_info info;
    uint32_t n;
    int code, why = -7;
  PPCODE:
    /* The info, and then every frame's planes joined together. */
    memset(&info, 0xEE, sizeof info);
    code = (VIDFRM->reader_open)(path, (uint64_t)most, &video, &info, &why);
    mXPUSHi(code);
    mXPUSHi(why);
    mXPUSHu(info.width);
    mXPUSHu(info.height);
    mXPUSHu(info.rate_upper);
    mXPUSHu(info.rate_lower);
    mXPUSHu(info.frames);
    for (n = 0; code == VIDFRM_ABI_OK && n < info.frames; n++) {
        vidfrm_abi_planes p;

        code = (VIDFRM->reader_frame)(video, n, &p);
        if (code != VIDFRM_ABI_OK)
            break;
        mXPUSHp((const char *)p.y, (STRLEN)p.width * p.height * 3 / 2);
        (VIDFRM->free_planes)(&p);
        (VIDFRM->free_planes)(&p);
    }
    mXPUSHi(code);
    (VIDFRM->reader_close)(video);
    PUTBACK;
    return;

void
coded(rgba, width, height, quality, size = sizeof(vidfrm_abi_how))
    SV *rgba
    UV width
    UV height
    UV quality
    UV size
  PREINIT:
    vidfrm_abi_how how;
    vidfrm_abi_planes p;
    int code;
  PPCODE:
    memset(&how, 0, sizeof how);
    how.size    = (uint32_t)size;
    how.width   = (uint32_t)width;
    how.height  = (uint32_t)height;
    how.quality = (uint32_t)quality;
    code = (VIDFRM->coded)((const uint8_t *)SvPV_nolen(rgba), &how, &p);
    EXTEND(SP, 2);
    mPUSHi(code);
    if (code == VIDFRM_ABI_OK)
        mPUSHp((const char *)p.y, (STRLEN)p.width * p.height * 3 / 2);
    else
        mPUSHi(p.y == NULL && p.cb == NULL && p.cr == NULL && p.width == 0 && p.height == 0);
    (VIDFRM->free_planes)(&p);
    XSRETURN(2);

void
colour(rgba, width, height)
    SV *rgba
    UV width
    UV height
  PREINIT:
    vidfrm_abi_planes p;
    SV *back;
    int code;
  PPCODE:
    /* A frame to planes, and the planes back to a frame. */
    code = (VIDFRM->planes_from_rgba)((const uint8_t *)SvPV_nolen(rgba), (uint32_t)width, (uint32_t)height, &p);
    mXPUSHi(code);
    if (code != VIDFRM_ABI_OK) {
        mXPUSHi(p.y == NULL && p.width == 0);
        XSRETURN(2);
    }
    mXPUSHp((const char *)p.y, (STRLEN)width * height * 3 / 2);
    back = sv_2mortal(newSV(width * height * 4 + 1));
    SvPOK_only(back);
    SvCUR_set(back, width * height * 4);
    mXPUSHi((VIDFRM->rgba_from_planes)(&p, (uint8_t *)SvPVX(back)));
    XPUSHs(back);
    (VIDFRM->free_planes)(&p);
    mXPUSHi(p.y == NULL && p.cb == NULL && p.cr == NULL);
    XSRETURN(5);

void
how_of_size(rgba, size)
    SV *rgba
    UV size
  PREINIT:
    /* A how in a room of exactly `size` bytes, so that a read past what it
     * says it has is a read past the room. Every member is set: quality 1,
     * which a frame coded at shows, and a coding that is none, which is
     * refused where it is read. */
    vidfrm_abi_how whole;
    vidfrm_abi_planes p;
    char *room;
    size_t room_size;
    int code;
  PPCODE:
    memset(&whole, 0, sizeof whole);
    whole.size    = (uint32_t)size;
    whole.width   = 16;
    whole.height  = 16;
    whole.rate_upper = 30;
    whole.rate_lower = 1;
    whole.frames  = 1;
    whole.quality = 1;
    whole.coding  = 9;
    /* The room is exactly what the how says it has, and never less than
     * the four bytes that say it. */
    room_size = size < sizeof whole.size ? sizeof whole.size : size;
    Newx(room, room_size, char);
    SAVEFREEPV(room);
    memcpy(room, &whole, room_size < sizeof whole ? room_size : sizeof whole);
    code = (VIDFRM->coded)((const uint8_t *)SvPV_nolen(rgba), (const vidfrm_abi_how *)(void *)room, &p);
    EXTEND(SP, 2);
    mPUSHi(code);
    if (code == VIDFRM_ABI_OK)
        mPUSHp((const char *)p.y, 384);
    (VIDFRM->free_planes)(&p);
    XSRETURN(code == VIDFRM_ABI_OK ? 2 : 1);

void
nulls(path, rgba)
    const char *path
    SV *rgba
  PREINIT:
    const uint8_t *frame = (const uint8_t *)SvPV_nolen(rgba);
    vidfrm_abi_how how;
    vidfrm_abi_planes p, q;
    vidfrm_abi_writer *video = (vidfrm_abi_writer *)&how;
    vidfrm_abi_reader *reader = (vidfrm_abi_reader *)&how;
    vidfrm_abi_player *player = (vidfrm_abi_player *)&how;
    vidfrm_abi_info info;
    vidfrm_abi_written about;
    vidfrm_abi_show show;
    uint8_t back[16 * 16 * 4];
    uint32_t wide = 7, high = 7;
    int why = -7, key = -7, filled = 1;
  PPCODE:
    /* Every member with a NULL in each place a pointer goes: refused, and
     * what it was to fill holds noughts. */
    nulls_tried = nulls_refused = 0;
    memset(&how, 0, sizeof how);
    how.size   = (uint32_t)sizeof how;
    how.width  = 16;
    how.height = 16;
    how.frames = 1;
    memset(&show, 0, sizeof show);
    show.size = (uint32_t)sizeof show;

    memset(&p, 0xEE, sizeof p);
    refused((VIDFRM->planes_from_rgba)(NULL, 16, 16, &p));
    filled &= all_noughts(&p, sizeof p);
    refused((VIDFRM->planes_from_rgba)(frame, 16, 16, NULL));

    (VIDFRM->planes_from_rgba)(frame, 16, 16, &q);
    refused((VIDFRM->rgba_from_planes)(NULL, back));
    refused((VIDFRM->rgba_from_planes)(&q, NULL));
    p = q;
    p.y = NULL;
    refused((VIDFRM->rgba_from_planes)(&p, back));
    p = q;
    p.cb = NULL;
    refused((VIDFRM->rgba_from_planes)(&p, back));
    p = q;
    p.cr = NULL;
    refused((VIDFRM->rgba_from_planes)(&p, back));
    (VIDFRM->free_planes)(&q);
    (VIDFRM->free_planes)(NULL);

    memset(&p, 0xEE, sizeof p);
    refused((VIDFRM->coded)(NULL, &how, &p));
    filled &= all_noughts(&p, sizeof p);
    memset(&p, 0xEE, sizeof p);
    refused((VIDFRM->coded)(frame, NULL, &p));
    filled &= all_noughts(&p, sizeof p);
    refused((VIDFRM->coded)(frame, &how, NULL));

    why = -7;
    refused((VIDFRM->writer_begin)(NULL, &how, &video, &why));
    filled &= video == NULL && why == 0;
    video = (vidfrm_abi_writer *)&how;
    why = -7;
    refused((VIDFRM->writer_begin)(path, NULL, &video, &why));
    filled &= video == NULL && why == 0;
    refused((VIDFRM->writer_begin)(path, &how, NULL, &why));
    refused((VIDFRM->writer_begin)(path, &how, NULL, NULL));
    why = -7;
    refused((VIDFRM->writer_frame)(NULL, frame, &why));
    filled &= why == 0;
    refused((VIDFRM->writer_frame)(NULL, frame, NULL));
    memset(&about, 0xEE, sizeof about);
    why = -7;
    refused((VIDFRM->writer_end)(NULL, &about, &why));
    filled &= all_noughts(&about, sizeof about) && why == 0;
    refused((VIDFRM->writer_end)(NULL, NULL, NULL));
    (VIDFRM->writer_abandon)(NULL);
    /* A writer that is there, and a frame that is not. */
    if ((VIDFRM->writer_begin)(path, &how, &video, &why) == VIDFRM_ABI_OK) {
        why = -7;
        refused((VIDFRM->writer_frame)(video, NULL, &why));
        filled &= why == 0;
        (VIDFRM->writer_abandon)(video);
    }

    memset(&info, 0xEE, sizeof info);
    why = -7;
    refused((VIDFRM->reader_open)(NULL, 1000000, &reader, &info, &why));
    filled &= reader == NULL && all_noughts(&info, sizeof info) && why == 0;
    refused((VIDFRM->reader_open)(path, 1000000, NULL, &info, &why));
    reader = (vidfrm_abi_reader *)&how;
    refused((VIDFRM->reader_open)(path, 1000000, &reader, NULL, &why));
    filled &= reader == NULL;
    memset(&p, 0xEE, sizeof p);
    refused((VIDFRM->reader_frame)(NULL, 0, &p));
    filled &= all_noughts(&p, sizeof p);
    refused((VIDFRM->reader_frame)(NULL, 0, NULL));
    (VIDFRM->reader_close)(NULL);

    refused((VIDFRM->player_begin)(NULL, &player));
    filled &= player == NULL;
    refused((VIDFRM->player_begin)(&show, NULL));
    (VIDFRM->player_size)(NULL, &wide, &high);
    filled &= wide == 0 && high == 0;
    (VIDFRM->player_size)(NULL, NULL, NULL);
    refused((VIDFRM->player_frame)(NULL, frame, 16, 16, &key));
    filled &= key == 0;
    refused((VIDFRM->player_frame)(NULL, frame, 16, 16, NULL));
    (VIDFRM->player_end)(NULL);

    EXTEND(SP, 3);
    mPUSHi(nulls_tried);
    mPUSHi(nulls_refused);
    mPUSHi(filled);
    XSRETURN(3);

void
player()
  PREINIT:
    vidfrm_abi_show show;
    vidfrm_abi_player *player = (vidfrm_abi_player *)&show;
    int code;
  PPCODE:
    /* With no terminal: the answer says so. */
    memset(&show, 0, sizeof show);
    show.size = (uint32_t)sizeof show;
    code = (VIDFRM->player_begin)(&show, &player);
    if (code == VIDFRM_ABI_OK)
        (VIDFRM->player_end)(player);
    EXTEND(SP, 3);
    mPUSHi(code);
    mPUSHi(player == NULL);
    /* And of no player the first frame is the one that is due. */
    mPUSHu((VIDFRM->player_next)(player));
    XSRETURN(3);

