#include "vidfrm/config.h"
#include "vidfrm/file.h"

#include <errno.h>
#include <string.h>

#ifdef _WIN32
#  include <windows.h>
#  include <io.h>
#  include <fcntl.h>
#  include <sys/stat.h>
#else
#  include <fcntl.h>
#  include <stdio.h>
#  include <unistd.h>
#endif

/* ---- the system's own calls ------------------------------------------------- */

#ifdef _WIN32

/* Opened in binary mode, or every byte of 10 would gain a byte of 13. */
static int system_begun(const char *path)
{
    return _open(path, _O_WRONLY | _O_CREAT | _O_EXCL | _O_BINARY, _S_IREAD | _S_IWRITE);
}

static long system_put(int file, const void *bytes, size_t count)
{
    return (long)_write(file, bytes, (unsigned)(count > 0x40000000u ? 0x40000000u : count));
}

static int system_sought(int file, uint32_t place)
{
    return _lseeki64(file, (__int64)place, SEEK_SET) < 0 ? -1 : 0;
}

static int system_sure(int file)
{
    return _commit(file);
}

static int system_ended(int file)
{
    return _close(file);
}

/* A plain rename does not take the place of a file that is there. */
static int system_named(const char *from, const char *to)
{
    if (MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING))
        return 0;
    errno = EACCES;
    return -1;
}

static int system_gone(const char *path)
{
    return _unlink(path);
}

#else

static int system_begun(const char *path)
{
    return open(path, O_WRONLY | O_CREAT | O_EXCL
#ifdef O_CLOEXEC
                | O_CLOEXEC
#endif
                , 0666);
}

static long system_put(int file, const void *bytes, size_t count)
{
    return (long)write(file, bytes, count > 0x40000000u ? 0x40000000u : count);
}

static int system_sought(int file, uint32_t place)
{
    return lseek(file, (off_t)place, SEEK_SET) < 0 ? -1 : 0;
}

static int system_sure(int file)
{
#ifdef VIDFRM_HAVE_FSYNC
    return fsync(file);
#else
    (void)file;
    return 0;
#endif
}

static int system_ended(int file)
{
    return close(file);
}

static int system_named(const char *from, const char *to)
{
    return rename(from, to);
}

static int system_gone(const char *path)
{
    return unlink(path);
}

#endif

static const vidfrm_filing systems = {
    system_begun, system_put, system_sought, system_sure, system_ended, system_named, system_gone
};

static vidfrm_filing filing = {
    system_begun, system_put, system_sought, system_sure, system_ended, system_named, system_gone
};

void vidfrm_set_filing(const vidfrm_filing *calls)
{
    filing = calls ? *calls : systems;
}

/* ---- the file --------------------------------------------------------------- */

/* The longest ending a new file's name is given: ".writing.99". */
/* The most bytes of a file that come before the lengths of its frames. */
#define HEAD_MOST 1200
#define ENDING_ROOM VIDFRM_ENDING_ROOM

struct vidfrm_file {
    vidfrm_how how;
    char *path;             /* where the file will be */
    char *writing;          /* where it is while it is written */
    uint8_t *lengths;       /* four bytes a frame, as the file holds them */
    int handle;             /* under nought once it is closed */
    int spent;              /* the writing was stopped, and the new file is gone */
    uint32_t taken;         /* frames so far */
    uint64_t written;       /* bytes so far */
    uint32_t lengths_at;    /* where in the file the lengths are */
    uint32_t mdat_at;       /* where mdat begins */
    uint32_t level_at[2];   /* the two places the level's byte is */
};

/* A write to a file may take part of what it was given. A write that a
 * signal cut short took nothing, and is tried again: the file is not given
 * up for it. */
static int put_all(vidfrm_file *file, const void *bytes, size_t count)
{
    return vidfrm_file_put(file->handle, bytes, count);
}

/* Where anything stops the writing: the new file is closed and removed,
 * and the system's number for what stopped it is kept through both. */
static int stopped(vidfrm_file *file, int code, int *why)
{
    int number = errno;

    if (file->handle >= 0) {
        filing.ended(file->handle);
        file->handle = -1;
    }
    if (!file->spent)
        filing.gone(file->writing);
    file->spent = 1;
    if (why)
        *why = code == VIDFRM_E_WRITE ? number : 0;
    return code;
}

/* ---- the boxes -------------------------------------------------------------- */

static void box(vidfrm_bytes *b, const char *name, uint32_t length)
{
    vidfrm_bytes_32(b, length);
    vidfrm_bytes_put(b, name, 4);
}

static void noughts(vidfrm_bytes *b, size_t count)
{
    static const uint8_t none[36] = { 0 };

    vidfrm_bytes_put(b, none, count);
}

static void matrix(vidfrm_bytes *b)
{
    static const uint32_t unit[9] = { 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 };
    int i;

    for (i = 0; i < 9; i++)
        vidfrm_bytes_32(b, unit[i]);
}

#define FTYP 32
static void ftyp(vidfrm_bytes *b)
{
    box(b, "ftyp", FTYP);
    vidfrm_bytes_put(b, "isom", 4);
    vidfrm_bytes_32(b, 512);
    vidfrm_bytes_put(b, "isomiso2avc1mp41", 16);
}

/* What the header's own boxes say beside the settings: nothing, unless a
 * list said it. */
typedef struct {
    uint64_t made, changed;     /* seconds from the start of 1904 */
    int wide;                   /* a time needs 64 bits, and the three boxes are version 1 */
    uint32_t language;          /* as mdhd packs it */
    const uint8_t *name;        /* of the track */
    size_t name_len;
    unsigned rotation;
} heading;

#define LANGUAGE_UND 0x55C4

static void heading_of(heading *h, const vidfrm_item *const *ordered, size_t count)
{
    size_t n;

    memset(h, 0, sizeof *h);
    h->language = LANGUAGE_UND;
    for (n = 0; n < count; n++) {
        const vidfrm_item *item = ordered[n];

        if (item->kind != VIDFRM_ITEM_HEAD)
            continue;
        switch (vidfrm_head_named(item->name)) {
        case 0:
            h->made = item->number;
            break;
        case 1:
            h->changed = item->number;
            break;
        case 2:
            h->language = ((uint32_t)(item->bytes[0] - 0x60) << 10) | ((uint32_t)(item->bytes[1] - 0x60) << 5)
                        | (uint32_t)(item->bytes[2] - 0x60);
            break;
        case 3:
            h->name     = item->bytes;
            h->name_len = item->len;
            break;
        default:
            h->rotation = (unsigned)item->number;
        }
    }
    h->wide = h->made > 0xFFFFFFFFu || h->changed > 0xFFFFFFFFu;
}

/* The bytes the three boxes of times are longer by at version 1, each. */
#define WIDE_MORE 12

/* A number of 32 bits, or of 64 where the box is version 1. */
static void sized(vidfrm_bytes *b, const heading *h, uint64_t number)
{
    if (h->wide)
        vidfrm_bytes_32(b, (uint32_t)(number >> 32));
    vidfrm_bytes_32(b, (uint32_t)number);
}

/* The version and flags of a box of times, and its two times. */
static void times(vidfrm_bytes *b, const heading *h, uint32_t flags)
{
    vidfrm_bytes_32(b, (h->wide ? 0x01000000u : 0) | flags);
    sized(b, h, h->made);
    sized(b, h, h->changed);
}

void vidfrm_matrix_turned(uint8_t matrix[36], unsigned rotation, uint32_t width, uint32_t height)
{
    const uint32_t one = 0x10000, less = 0xFFFF0000u;
    uint32_t m[9] = { 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 };
    int i;

    if (rotation == 90) {
        m[0] = 0;
        m[1] = one;
        m[3] = less;
        m[4] = 0;
        m[6] = height;
    } else if (rotation == 180) {
        m[0] = less;
        m[4] = less;
        m[6] = width;
        m[7] = height;
    } else if (rotation == 270) {
        m[0] = 0;
        m[1] = less;
        m[3] = one;
        m[4] = 0;
        m[7] = width;
    }
    for (i = 0; i < 9; i++) {
        matrix[4 * i]     = (uint8_t)(m[i] >> 24);
        matrix[4 * i + 1] = (uint8_t)(m[i] >> 16);
        matrix[4 * i + 2] = (uint8_t)(m[i] >> 8);
        matrix[4 * i + 3] = (uint8_t)m[i];
    }
}

/* The matrix of a picture turned by a rotation and brought back into
 * view, for one shown at a width and a height. */
static void turned(vidfrm_bytes *b, unsigned rotation, uint32_t width, uint32_t height)
{
    uint8_t m[36];

    vidfrm_matrix_turned(m, rotation, width << 16, height << 16);
    vidfrm_bytes_put(b, m, sizeof m);
}

#define MVHD 108
static void mvhd(vidfrm_bytes *b, const vidfrm_how *how, const heading *h, uint32_t next)
{
    box(b, "mvhd", MVHD + (h->wide ? WIDE_MORE : 0));
    times(b, h, 0);
    vidfrm_bytes_32(b, how->rate_upper);        /* timescale */
    sized(b, h, (uint64_t)how->frames * how->rate_lower);
    vidfrm_bytes_32(b, 0x10000);                /* rate 1.0 */
    vidfrm_bytes_16(b, 0x100);                  /* volume 1.0 */
    noughts(b, 10);
    matrix(b);
    noughts(b, 24);
    vidfrm_bytes_32(b, next);                   /* next track */
}

#define TKHD 92
static void tkhd(vidfrm_bytes *b, const vidfrm_how *how, const heading *h)
{
    box(b, "tkhd", TKHD + (h->wide ? WIDE_MORE : 0));
    times(b, h, 3);                             /* flags: enabled and in the movie */
    vidfrm_bytes_32(b, 1);                      /* track */
    noughts(b, 4);
    sized(b, h, (uint64_t)how->frames * how->rate_lower);
    noughts(b, 16);                             /* reserved, layer, group, volume */
    turned(b, h->rotation, how->width, how->height);
    vidfrm_bytes_32(b, how->width << 16);
    vidfrm_bytes_32(b, how->height << 16);
}

#define MDHD 32
static void mdhd(vidfrm_bytes *b, const vidfrm_how *how, const heading *h)
{
    box(b, "mdhd", MDHD + (h->wide ? WIDE_MORE : 0));
    times(b, h, 0);
    vidfrm_bytes_32(b, how->rate_upper);
    sized(b, h, (uint64_t)how->frames * how->rate_lower);
    vidfrm_bytes_16(b, h->language);
    vidfrm_bytes_16(b, 0);
}

#define HDLR 33
static void hdlr(vidfrm_bytes *b, const heading *h)
{
    box(b, "hdlr", (uint32_t)(HDLR + h->name_len));
    noughts(b, 8);
    vidfrm_bytes_put(b, "vide", 4);
    noughts(b, 12);
    vidfrm_bytes_put(b, h->name, h->name_len);  /* the track's name, and a zero byte */
    noughts(b, 1);
}

#define VMHD 20
static void vmhd(vidfrm_bytes *b)
{
    box(b, "vmhd", VMHD);
    vidfrm_bytes_32(b, 1);
    noughts(b, 8);
}

#define DINF 36
static void dinf(vidfrm_bytes *b)
{
    box(b, "dinf", DINF);
    box(b, "dref", 28);
    vidfrm_bytes_32(b, 0);
    vidfrm_bytes_32(b, 1);
    box(b, "url ", 12);
    vidfrm_bytes_32(b, 1);                      /* the frames are in this file */
}

#define COLR 19
static void colr(vidfrm_bytes *b)
{
    box(b, "colr", COLR);
    vidfrm_bytes_put(b, "nclx", 4);
    vidfrm_bytes_16(b, 1);
    vidfrm_bytes_16(b, 1);
    vidfrm_bytes_16(b, 1);
    noughts(b, 1);                              /* not full range */
}

#define PASP 16
static void pasp(vidfrm_bytes *b)
{
    box(b, "pasp", PASP);
    vidfrm_bytes_32(b, 1);
    vidfrm_bytes_32(b, 1);
}

static void avcc(vidfrm_bytes *b, const uint8_t *sps, size_t sps_len, const uint8_t *pps, size_t pps_len,
                 uint32_t *level_at)
{
    box(b, "avcC", (uint32_t)(8 + 6 + 2 + sps_len + 1 + 2 + pps_len));
    vidfrm_bytes_put(b, "\x01\x42\xC0", 3);     /* version 1, baseline, the two flags */
    level_at[0] = (uint32_t)b->len;
    vidfrm_bytes_put(b, sps + VIDFRM_SPS_LEVEL_AT, 1);
    vidfrm_bytes_put(b, "\xFF\xE1", 2);         /* lengths of 4 bytes, one sequence parameter set */
    vidfrm_bytes_16(b, (uint32_t)sps_len);
    level_at[1] = (uint32_t)b->len + VIDFRM_SPS_LEVEL_AT;
    vidfrm_bytes_put(b, sps, sps_len);
    vidfrm_bytes_put(b, "\x01", 1);             /* one picture parameter set */
    vidfrm_bytes_16(b, (uint32_t)pps_len);
    vidfrm_bytes_put(b, pps, pps_len);
}

static void avc1(vidfrm_bytes *b, const vidfrm_how *how, const uint8_t *sps, size_t sps_len,
                 const uint8_t *pps, size_t pps_len, uint32_t *level_at)
{
    box(b, "avc1", (uint32_t)(86 + 19 + sps_len + pps_len + COLR + PASP));
    noughts(b, 6);
    vidfrm_bytes_16(b, 1);                      /* the one data reference */
    noughts(b, 16);
    vidfrm_bytes_16(b, how->width);
    vidfrm_bytes_16(b, how->height);
    vidfrm_bytes_32(b, 0x480000);               /* 72 dots an inch */
    vidfrm_bytes_32(b, 0x480000);
    noughts(b, 4);
    vidfrm_bytes_16(b, 1);                      /* one frame a sample */
    noughts(b, 32);                             /* the name of no compressor */
    vidfrm_bytes_16(b, 24);                     /* depth */
    vidfrm_bytes_16(b, 0xFFFF);
    avcc(b, sps, sps_len, pps, pps_len, level_at);
    colr(b);
    pasp(b);
}

static void stts(vidfrm_bytes *b, const vidfrm_how *how)
{
    box(b, "stts", 24);
    vidfrm_bytes_32(b, 0);
    vidfrm_bytes_32(b, 1);
    vidfrm_bytes_32(b, how->frames);
    vidfrm_bytes_32(b, how->rate_lower);
}

static void stsc(vidfrm_bytes *b, const vidfrm_how *how)
{
    box(b, "stsc", 28);
    vidfrm_bytes_32(b, 0);
    vidfrm_bytes_32(b, 1);
    vidfrm_bytes_32(b, 1);                      /* from chunk 1 */
    vidfrm_bytes_32(b, how->frames);            /* every frame is in it */
    vidfrm_bytes_32(b, 1);
}

static void stco(vidfrm_bytes *b, uint32_t first)
{
    box(b, "stco", 20);
    vidfrm_bytes_32(b, 0);
    vidfrm_bytes_32(b, 1);
    vidfrm_bytes_32(b, first);
}

/* What a list adds: the boxes of moov that follow the video track, and
 * the boxes between moov and the frames. */
typedef struct {
    const vidfrm_item *const *ordered;
    size_t count;
    const vidfrm_item *const *chapters;     /* the last of them */
    size_t chapter_count;
    vidfrm_chapter_track titles;            /* the track of the chapters, but for its starts */
    heading head;
    size_t udta;        /* udta, whole */
    size_t before;      /* in the boxes that come before the lengths */
    size_t tail;        /* in moov, after stco */
    size_t between;     /* after moov, before mdat */
} added;

/* The number of the track of chapters: the video is track 1. */
#define CHAPTER_TRACK 2

static void measured(added *more, const vidfrm_how *how, const vidfrm_item *const *ordered, size_t count)
{
    size_t first, inside;

    more->ordered = ordered;
    more->count   = count;
    for (first = 0; first < count && ordered[first]->kind != VIDFRM_ITEM_CHAPTER; first++)
        ;
    more->chapters      = ordered + first;
    more->chapter_count = count - first;
    heading_of(&more->head, ordered, count);
    memset(&more->titles, 0, sizeof more->titles);
    more->titles.track          = CHAPTER_TRACK;
    more->titles.timescale      = how->rate_upper;
    more->titles.duration       = (uint64_t)how->frames * how->rate_lower;
    more->titles.movie_duration = more->titles.duration;
    more->titles.made           = more->head.made;
    more->titles.changed        = more->head.changed;
    more->titles.wide           = more->head.wide;
    inside        = vidfrm_tags_length(ordered, count) + vidfrm_chpl_length(more->chapters, more->chapter_count);
    more->udta    = inside ? 8 + inside : 0;
    more->before  = (more->head.wide ? 3 * WIDE_MORE : 0) + more->head.name_len + (more->chapter_count ? VIDFRM_TREF_LENGTH : 0);
    more->tail    = vidfrm_chapter_track_length(more->chapter_count, &more->titles) + vidfrm_keys_length(ordered, count) + more->udta;
    more->between = vidfrm_xmp_length(ordered, count) + vidfrm_chapter_text_length(more->chapters, more->chapter_count);
}

uint64_t vidfrm_file_added(const vidfrm_how *how, const vidfrm_item *const *ordered, size_t count)
{
    added more;

    measured(&more, how, ordered, count);
    return (uint64_t)more.before + more.tail + more.between;
}

/* The bytes of `after` that are there whatever a list adds: the box of the
 * one chunk's place, and the head of mdat. */
#define AFTER_LEAST 28

/* Everything before the first frame but the lengths of the frames, which
 * lie between the two parts made here: all that comes before them, and
 * the box of the one chunk's place, what a list adds, and the head of
 * mdat after it. */
static void head(vidfrm_file *file, vidfrm_bytes *before, vidfrm_bytes *after, const added *more)
{
    const vidfrm_how *how = &file->how;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM];
    vidfrm_bytes sps, pps;
    uint32_t across = VIDFRM_SIDE_CODED(how->width) / 16, down = VIDFRM_SIDE_CODED(how->height) / 16;
    uint64_t lengths = (uint64_t)how->frames * 4;
    const heading *h = &more->head;
    uint64_t starts[VIDFRM_CHAPTERS_MOST];
    vidfrm_chapter_track titles;
    size_t n;
    uint64_t wider = h->wide ? WIDE_MORE : 0;
    uint64_t stsd, stbl, minf, mdia, trak, moov;

    vidfrm_bytes_begin(&sps, sps_room, sizeof sps_room);
    vidfrm_bytes_begin(&pps, pps_room, sizeof pps_room);
    /* Settings that are settled, into rooms the two sets fit: neither is
     * refused. */
    (void)vidfrm_sps_write(&sps, how, vidfrm_level(across, down, how->rate_upper, how->rate_lower, 0));
    (void)vidfrm_pps_write(&pps, how);
    stsd = 16 + 86 + 19 + sps.len + pps.len + COLR + PASP;
    stbl = 8 + stsd + 24 + 28 + 20 + lengths + 20;
    minf = 8 + VMHD + DINF + stbl;
    mdia = 8 + MDHD + wider + HDLR + h->name_len + minf;
    trak = 8 + TKHD + wider + (more->chapter_count ? VIDFRM_TREF_LENGTH : 0) + mdia;
    moov = 8 + MVHD + wider + trak + more->tail;
    ftyp(before);
    box(before, "moov", (uint32_t)moov);
    mvhd(before, how, h, more->chapter_count ? CHAPTER_TRACK + 1 : CHAPTER_TRACK);
    box(before, "trak", (uint32_t)trak);
    tkhd(before, how, h);
    if (more->chapter_count)
        vidfrm_tref_build(before, CHAPTER_TRACK);
    box(before, "mdia", (uint32_t)mdia);
    mdhd(before, how, h);
    hdlr(before, h);
    box(before, "minf", (uint32_t)minf);
    vmhd(before);
    dinf(before);
    box(before, "stbl", (uint32_t)stbl);
    box(before, "stsd", (uint32_t)stsd);
    vidfrm_bytes_32(before, 0);
    vidfrm_bytes_32(before, 1);
    avc1(before, how, sps.at, sps.len, pps.at, pps.len, file->level_at);
    stts(before, how);
    stsc(before, how);
    box(before, "stsz", (uint32_t)(20 + lengths));
    vidfrm_bytes_32(before, 0);
    vidfrm_bytes_32(before, 0);                 /* no one size for all */
    vidfrm_bytes_32(before, how->frames);
    file->lengths_at = (uint32_t)before->len;
    file->mdat_at    = (uint32_t)(FTYP + moov + more->between);
    stco(after, file->mdat_at + 8);
    /* The chapters: each begins at its frame, in the ticks of the rate. The
     * titles lie in an mdat of their own, the last thing before the frames. */
    for (n = 0; n < more->chapter_count; n++)
        starts[n] = more->chapters[n]->number * how->rate_lower;
    titles         = more->titles;
    titles.starts  = starts;
    titles.text_at = (uint64_t)file->mdat_at - vidfrm_chapter_text_length(more->chapters, more->chapter_count) + 8;
    vidfrm_chapter_track_build(after, more->chapters, more->chapter_count, &titles);
    vidfrm_keys_build(after, more->ordered, more->count);
    if (more->udta)
        box(after, "udta", (uint32_t)more->udta);
    vidfrm_tags_build(after, more->ordered, more->count);
    vidfrm_chpl_build(after, more->chapters, more->chapter_count, starts, how->rate_upper);
    vidfrm_xmp_build(after, more->ordered, more->count);
    vidfrm_chapter_text_build(after, more->chapters, more->chapter_count);
    box(after, "mdat", 0);
}

int vidfrm_file_beside(const char *path, char *writing)
{
    size_t path_len = strlen(path);
    unsigned attempt;
    int handle = -1;

    /* PATH.writing, and where that name is taken PATH.writing.1 to .99. A
     * name is never taken from a file that is there. */
    for (attempt = 0; attempt < 100 && handle < 0; attempt++) {
        vidfrm_bytes name;

        vidfrm_bytes_begin(&name, (uint8_t *)writing, path_len + ENDING_ROOM + 1);
        vidfrm_bytes_put(&name, path, path_len);
        vidfrm_bytes_text(&name, ".writing");
        if (attempt) {
            vidfrm_bytes_text(&name, ".");
            vidfrm_bytes_number(&name, attempt);
        }
        vidfrm_bytes_put(&name, "", 1);
        errno = 0;
        handle = filing.begun(writing);
        if (handle < 0 && errno != EEXIST)
            break;
    }
    return handle;
}

int vidfrm_file_put(int handle, const void *bytes, size_t count)
{
    const uint8_t *at = bytes;

    while (count) {
        long took = filing.put(handle, at, count);

        if (took <= 0) {
            if (took < 0 && errno == EINTR)
                continue;
            if (took == 0)
                errno = EIO;
            return -1;
        }
        at    += took;
        count -= (size_t)took;
    }
    return 0;
}

const vidfrm_filing *vidfrm_filing_now(void)
{
    return &filing;
}

int vidfrm_file_begin(vidfrm_file **out, const char *path, const vidfrm_how *given, int *why)
{
    return vidfrm_file_begin_with(out, path, given, NULL, 0, why);
}

/* What begin holds only until it returns. */
static int begun(int code, vidfrm_file *file, const vidfrm_item **ordered, uint8_t *after_room)
{
    vidfrm_give(ordered);
    vidfrm_give(after_room);
    if (code != VIDFRM_OK)
        vidfrm_give(file);
    return code;
}

int vidfrm_file_begin_with(vidfrm_file **out, const char *path, const vidfrm_how *given,
                           const vidfrm_item *items, size_t count, int *why)
{
    vidfrm_file *file;
    vidfrm_how how;
    uint8_t before_room[HEAD_MOST], after_least[AFTER_LEAST], *after_room = NULL;
    const vidfrm_item **ordered = NULL;
    vidfrm_bytes before, after;
    added more;
    size_t path_len, lengths;
    int code;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (!out || !path || !path[0] || !given)
        return VIDFRM_E_ARGUMENT;
    how  = *given;
    code = vidfrm_how_settled(&how);
    if (code != VIDFRM_OK)
        return code;
    if (vidfrm_items_held(items, count, how.frames, 0, NULL) != VIDFRM_OK)
        return VIDFRM_E_ARGUMENT;
    if (count) {
        ordered = vidfrm_take(count * sizeof *ordered);
        if (!ordered)
            return VIDFRM_E_MEMORY;
        vidfrm_items_ordered(items, count, ordered);
    }
    measured(&more, &how, ordered, count);
    path_len = strlen(path);
    /* What a list adds is held to its own bound. Then four bytes a frame,
     * which a file under 4 GiB must have room for, and this machine's
     * memory a number for. */
    if ((uint64_t)more.before + more.tail + more.between > VIDFRM_BEFORE_MOST
        || (uint64_t)how.frames * 4 + HEAD_MOST + more.tail + more.between > VIDFRM_FILE_MOST
        || (uint64_t)how.frames * 4 > (uint64_t)((size_t)-1) / 2)
        return begun(VIDFRM_E_ARGUMENT, NULL, ordered, NULL);
    lengths = (size_t)how.frames * 4;
    file = vidfrm_take(sizeof *file + 2 * path_len + ENDING_ROOM + 2 + lengths);
    if (!file)
        return begun(VIDFRM_E_MEMORY, NULL, ordered, NULL);
    memset(file, 0, sizeof *file);
    file->how     = how;
    file->handle  = -1;
    file->path    = (char *)(file + 1);
    file->writing = file->path + path_len + 1;
    file->lengths = (uint8_t *)file->writing + path_len + ENDING_ROOM + 1;
    memcpy(file->path, path, path_len + 1);
    memset(file->lengths, 0, lengths);

    vidfrm_bytes_begin(&before, before_room, sizeof before_room);
    vidfrm_bytes_begin(&after, after_least, sizeof after_least);
    /* What a list adds does not fit beside the rest: it is built in room
     * asked for here, written, and given back before this returns. */
    if (more.tail + more.between) {
        after_room = vidfrm_take(AFTER_LEAST + more.tail + more.between);
        if (!after_room)
            return begun(VIDFRM_E_MEMORY, file, ordered, NULL);
        vidfrm_bytes_begin(&after, after_room, AFTER_LEAST + more.tail + more.between);
    }
    head(file, &before, &after, &more);
    file->handle = vidfrm_file_beside(path, file->writing);
    if (file->handle < 0) {
        if (why)
            *why = errno;
        return begun(VIDFRM_E_WRITE, file, ordered, after_room);
    }
    if (put_all(file, before.at, before.len) < 0 || put_all(file, file->lengths, lengths) < 0
        || put_all(file, after.at, after.len) < 0)
        return begun(stopped(file, VIDFRM_E_WRITE, why), file, ordered, after_room);
    file->written = (uint64_t)file->mdat_at + 8;
    *out = file;
    return begun(VIDFRM_OK, file, ordered, after_room);
}

uint32_t vidfrm_file_frames(const vidfrm_file *file)
{
    return file ? file->taken : 0;
}

/* One unit behind the four bytes of its length. */
static int unit_put(vidfrm_file *file, const uint8_t *unit, size_t len)
{
    uint8_t length[4];

    length[0] = (uint8_t)(len >> 24);
    length[1] = (uint8_t)(len >> 16);
    length[2] = (uint8_t)(len >> 8);
    length[3] = (uint8_t)len;
    return put_all(file, length, 4) < 0 || put_all(file, unit, len) < 0 ? -1 : 0;
}

int vidfrm_file_frame(vidfrm_file *file, const uint8_t *nal, size_t len, int *why)
{
    return vidfrm_file_frame_with(file, NULL, 0, nal, len, why);
}

int vidfrm_file_frame_with(vidfrm_file *file, const uint8_t *first, size_t first_len, const uint8_t *nal, size_t len, int *why)
{
    uint64_t whole;

    if (why)
        *why = 0;
    if (!file || !nal || !len || file->spent || (first_len && !first))
        return VIDFRM_E_ARGUMENT;
    if (file->taken >= file->how.frames)
        return stopped(file, VIDFRM_E_ARGUMENT, why);
    whole = (uint64_t)len + 4 + (first_len ? (uint64_t)first_len + 4 : 0);
    if (whole > VIDFRM_FILE_MOST - file->written) {
        errno = EFBIG;
        return stopped(file, VIDFRM_E_WRITE, why);
    }
    if ((first_len && unit_put(file, first, first_len) < 0) || unit_put(file, nal, len) < 0)
        return stopped(file, VIDFRM_E_WRITE, why);
    file->lengths[4 * (size_t)file->taken]     = (uint8_t)(whole >> 24);
    file->lengths[4 * (size_t)file->taken + 1] = (uint8_t)(whole >> 16);
    file->lengths[4 * (size_t)file->taken + 2] = (uint8_t)(whole >> 8);
    file->lengths[4 * (size_t)file->taken + 3] = (uint8_t)whole;
    file->taken++;
    file->written += whole;
    return VIDFRM_OK;
}

int vidfrm_file_stop(vidfrm_file *file, int *why)
{
    if (why)
        *why = 0;
    return file ? stopped(file, VIDFRM_E_ARGUMENT, why) : VIDFRM_E_ARGUMENT;
}

static uint32_t length_of(const vidfrm_file *file, uint32_t frame)
{
    const uint8_t *at = file->lengths + 4 * (size_t)frame;

    return ((uint32_t)at[0] << 24) | ((uint32_t)at[1] << 16) | ((uint32_t)at[2] << 8) | at[3];
}

/* The most bits that any run of one second's frames took. */
static uint64_t busiest_second(const vidfrm_file *file)
{
    const vidfrm_how *how = &file->how;
    uint32_t span = how->rate_upper / how->rate_lower + (how->rate_upper % how->rate_lower ? 1 : 0);
    uint64_t sum = 0, most = 0;
    uint32_t frame;

    for (frame = 0; frame < file->taken; frame++) {
        sum += ((uint64_t)length_of(file, frame) - 4) * 8;
        if (frame >= span)
            sum -= ((uint64_t)length_of(file, frame - span) - 4) * 8;
        if (sum > most)
            most = sum;
    }
    return most;
}

int vidfrm_file_end(vidfrm_file *file, vidfrm_written *about, int *why)
{
    const vidfrm_how *how;
    uint8_t number[4];
    uint32_t mdat;
    unsigned level;
    int code = VIDFRM_OK, i;

    if (why)
        *why = 0;
    if (about)
        memset(about, 0, sizeof *about);
    if (!file)
        return VIDFRM_E_ARGUMENT;
    how = &file->how;
    if (file->spent || file->taken != how->frames) {
        code = stopped(file, VIDFRM_E_ARGUMENT, why);
        vidfrm_give(file);
        return code;
    }
    level = vidfrm_level(VIDFRM_SIDE_CODED(how->width) / 16, VIDFRM_SIDE_CODED(how->height) / 16,
                         how->rate_upper, how->rate_lower, busiest_second(file));
    mdat = (uint32_t)(file->written - file->mdat_at);
    number[0] = (uint8_t)(mdat >> 24);
    number[1] = (uint8_t)(mdat >> 16);
    number[2] = (uint8_t)(mdat >> 8);
    number[3] = (uint8_t)mdat;
    if (filing.sought(file->handle, file->lengths_at) < 0
        || put_all(file, file->lengths, (size_t)how->frames * 4) < 0
        || filing.sought(file->handle, file->mdat_at) < 0
        || put_all(file, number, 4) < 0)
        code = VIDFRM_E_WRITE;
    number[0] = (uint8_t)level;
    for (i = 0; i < 2 && code == VIDFRM_OK; i++)
        if (filing.sought(file->handle, file->level_at[i]) < 0 || put_all(file, number, 1) < 0)
            code = VIDFRM_E_WRITE;
    if (code == VIDFRM_OK && filing.sure(file->handle) < 0)
        code = VIDFRM_E_WRITE;
    if (code == VIDFRM_OK) {
        int closed = filing.ended(file->handle);

        file->handle = -1;
        if (closed < 0 || filing.named(file->writing, file->path) < 0)
            code = VIDFRM_E_WRITE;
    }
    if (code != VIDFRM_OK) {
        code = stopped(file, code, why);
    } else if (about) {
        about->bytes  = file->written;
        about->frames = file->taken;
        about->level  = level;
    }
    vidfrm_give(file);
    return code;
}

void vidfrm_file_abandon(vidfrm_file *file)
{
    if (!file)
        return;
    stopped(file, VIDFRM_OK, NULL);
    vidfrm_give(file);
}
