/* Offsets of 64 bits, where the system has two kinds. */
#define _FILE_OFFSET_BITS 64

#include "vidfrm/config.h"
#include "vidfrm/read.h"

#include <errno.h>
#include <string.h>

#ifdef _WIN32
#  include <io.h>
#  include <fcntl.h>
#  include <stdio.h>
#  include <sys/types.h>
#  include <sys/stat.h>
#else
#  include <fcntl.h>
#  include <sys/types.h>
#  include <sys/stat.h>
#  include <unistd.h>
#endif

/* ---- the system's own calls ------------------------------------------------- */

#ifdef _WIN32

static int system_opened(const char *path)
{
    return _open(path, _O_RDONLY | _O_BINARY);
}

static int64_t system_length(int file)
{
    struct _stati64 said;

    if (_fstati64(file, &said) < 0)
        return -1;
    if (!(said.st_mode & _S_IFREG)) {
        errno = EINVAL;
        return -1;
    }
    return (int64_t)said.st_size;
}

static long system_got(int file, uint64_t place, void *to, size_t count)
{
    if (_lseeki64(file, (__int64)place, SEEK_SET) < 0)
        return -1;
    return (long)_read(file, to, (unsigned)(count > 0x40000000u ? 0x40000000u : count));
}

static int system_ended(int file)
{
    return _close(file);
}

#else

static int system_opened(const char *path)
{
    return open(path, O_RDONLY
#ifdef O_CLOEXEC
                | O_CLOEXEC
#endif
                );
}

static int64_t system_length(int file)
{
    struct stat said;

    /* The system does not refuse to say what an open file is.
     # uncoverable branch true */
    if (fstat(file, &said) < 0)
        return -1; /* # uncoverable statement */
    if (!S_ISREG(said.st_mode)) {
        errno = S_ISDIR(said.st_mode) ? EISDIR : EINVAL;
        return -1;
    }
    return (int64_t)said.st_size;
}

static long system_got(int file, uint64_t place, void *to, size_t count)
{
    /* Only a plain file is read, and a place in one can always be gone to.
     # uncoverable branch true */
    if (lseek(file, (off_t)place, SEEK_SET) < 0)
        return -1; /* # uncoverable statement */
    return (long)read(file, to, count > 0x40000000u ? 0x40000000u : count);
}

static int system_ended(int file)
{
    return close(file);
}

#endif

static const vidfrm_reading systems = { system_opened, system_length, system_got, system_ended };
static vidfrm_reading reading = { system_opened, system_length, system_got, system_ended };

void vidfrm_set_reading(const vidfrm_reading *calls)
{
    reading = calls ? *calls : systems;
}

/* ---- the reader ------------------------------------------------------------- */

struct vidfrm_reader {
    int handle;
    uint64_t length;        /* of the file */
    vidfrm_info info;
    uint8_t *sps, *pps;
    size_t sps_len, pps_len;
    unsigned length_bytes;
    uint64_t *places;       /* where each frame begins */
    uint32_t *sizes;        /* and how long it is */
    uint8_t *room;          /* for the longest of them */
};

/* All of `count` bytes from a place, or under nought. A file that ends
 * before them is one that cannot be read. */
static int got_all(int file, uint64_t place, void *to, size_t count)
{
    uint8_t *at = to;

    while (count) {
        long took = reading.got(file, place, at, count);

        if (took <= 0) {
            /* A read that a signal cut short took nothing, and is asked
             * for again. */
            if (took < 0 && errno == EINTR)
                continue;
            if (took == 0)
                errno = EIO;
            return -1;
        }
        at    += took;
        place += (uint64_t)took;
        count -= (size_t)took;
    }
    return 0;
}

static uint32_t be32(const uint8_t *at)
{
    return ((uint32_t)at[0] << 24) | ((uint32_t)at[1] << 16) | ((uint32_t)at[2] << 8) | at[3];
}

static uint64_t be64(const uint8_t *at)
{
    return ((uint64_t)be32(at) << 32) | be32(at + 4);
}

/* A run of bytes inside what was read of the file. */
typedef struct {
    const uint8_t *at;
    size_t len;
} span;

/* The first box of a name among the boxes that fill `in`, after `skip` of
 * that name: what it holds, past its head. A length of 0 runs to the end
 * of `in`, a length of 1 says 64 bits follow, and a length shorter than
 * its own head, or longer than what is left, is no box at all: the walk
 * stops there and nothing is found. */
static int child(span in, const char *name, unsigned skip, span *out)
{
    while (in.len >= 8) {
        uint64_t length = be32(in.at);
        size_t head = 8;

        if (length == 1) {
            if (in.len < 16)
                return 0;
            length = be64(in.at + 8);
            head = 16;
        } else if (length == 0) {
            length = in.len;
        }
        if (length < head || length > in.len)
            return 0;
        if (memcmp(in.at + 4, name, 4) == 0 && !skip--) {
            out->at  = in.at + head;
            out->len = (size_t)length - head;
            return 1;
        }
        in.at  += length;
        in.len -= (size_t)length;
    }
    return 0;
}

/* What was found of a track before its frames are placed. */
typedef struct {
    span stsz, stsc, chunks;
    int chunks_wide;        /* a chunk's place is 64 bits */
    uint32_t frames, one_size, runs, chunk_count;
    uint32_t longest;
} tables;

/* A table that says it has `count` entries of `each` bytes after `head`
 * bytes: held to the room its box has, by dividing. */
static int holds(span box, size_t head, uint32_t count, size_t each)
{
    return box.len >= head && count <= (box.len - head) / each;
}

/* The video track of a moov: its size, its rate, its parameter sets and
 * the four tables that place its frames. */
static int track(span moov, uint64_t most, vidfrm_reader *r, span *sps, span *pps, tables *t)
{
    span trak, mdia, hdlr, mdhd, minf, stbl, stsd, entry, inside, avcc, stts, found;
    unsigned n, video = 0;
    size_t at;

    for (n = 0; !video; n++) {
        if (!child(moov, "trak", n, &trak))
            return VIDFRM_E_VIDEO;
        video = child(trak, "mdia", 0, &mdia) && child(mdia, "hdlr", 0, &hdlr)
             && hdlr.len >= 12 && memcmp(hdlr.at + 8, "vide", 4) == 0;
    }
    if (!child(mdia, "mdhd", 0, &mdhd) || mdhd.len < 1)
        return VIDFRM_E_VIDEO;
    at = mdhd.at[0] == 1 ? 20 : 12;
    if (mdhd.len < at + 4)
        return VIDFRM_E_VIDEO;
    r->info.rate_upper = be32(mdhd.at + at);
    if (!child(mdia, "minf", 0, &minf) || !child(minf, "stbl", 0, &stbl)
        || !child(stbl, "stsd", 0, &stsd) || stsd.len < 8 || be32(stsd.at + 4) < 1)
        return VIDFRM_E_VIDEO;
    stsd.at  += 8;
    stsd.len -= 8;
    /* The first way the frames are described is the one read, and it is
     * H.264 with its parameter sets beside it, or the file is refused. */
    if (stsd.len < 8 || memcmp(stsd.at + 4, "avc1", 4) != 0 || !child(stsd, "avc1", 0, &entry) || entry.len < 78)
        return VIDFRM_E_VIDEO;
    r->info.width  = ((uint32_t)entry.at[24] << 8) | entry.at[25];
    r->info.height = ((uint32_t)entry.at[26] << 8) | entry.at[27];
    if (!r->info.width || !r->info.height || (uint64_t)r->info.width * r->info.height > most)
        return VIDFRM_E_VIDEO;
    inside.at  = entry.at + 78;
    inside.len = entry.len - 78;
    if (!child(inside, "avcC", 0, &avcc) || avcc.len < 8 || avcc.at[0] != 1 || (avcc.at[5] & 31) < 1)
        return VIDFRM_E_VIDEO;
    r->length_bytes = (avcc.at[4] & 3u) + 1;
    at = 6;
    sps->len = ((size_t)avcc.at[at] << 8) | avcc.at[at + 1];
    sps->at  = avcc.at + at + 2;
    if (!sps->len || sps->len > avcc.len - at - 2)
        return VIDFRM_E_VIDEO;
    /* Any further sequence parameter sets are stepped over. */
    for (n = avcc.at[5] & 31u; n; n--) {
        size_t len;

        if (avcc.len - at < 2)
            return VIDFRM_E_VIDEO;
        len = ((size_t)avcc.at[at] << 8) | avcc.at[at + 1];
        if (len > avcc.len - at - 2)
            return VIDFRM_E_VIDEO;
        at += 2 + len;
    }
    if (avcc.len - at < 3 || avcc.at[at] < 1)
        return VIDFRM_E_VIDEO;
    pps->len = ((size_t)avcc.at[at + 1] << 8) | avcc.at[at + 2];
    pps->at  = avcc.at + at + 3;
    if (!pps->len || pps->len > avcc.len - at - 3)
        return VIDFRM_E_VIDEO;

    /* The rate: the timescale over the first frame's length in it. */
    if (!child(stbl, "stts", 0, &stts) || stts.len < 16 || be32(stts.at + 4) < 1)
        return VIDFRM_E_VIDEO;
    r->info.rate_lower = be32(stts.at + 12);
    if (!r->info.rate_upper || !r->info.rate_lower)
        return VIDFRM_E_VIDEO;
    /* Frames shown in another order than they are stored are of a kind
     * that is not read here. */
    if (child(stbl, "ctts", 0, &found))
        return VIDFRM_E_VIDEO;
    if (!child(stbl, "stsz", 0, &t->stsz) || t->stsz.len < 12)
        return VIDFRM_E_VIDEO;
    t->one_size = be32(t->stsz.at + 4);
    t->frames   = be32(t->stsz.at + 8);
    if (!t->frames || (!t->one_size && !holds(t->stsz, 12, t->frames, 4)))
        return VIDFRM_E_VIDEO;
    if (!child(stbl, "stsc", 0, &t->stsc) || t->stsc.len < 8)
        return VIDFRM_E_VIDEO;
    t->runs = be32(t->stsc.at + 4);
    if (!t->runs || !holds(t->stsc, 8, t->runs, 12))
        return VIDFRM_E_VIDEO;
    if (child(stbl, "stco", 0, &t->chunks)) {
        t->chunks_wide = 0;
    } else if (child(stbl, "co64", 0, &t->chunks)) {
        t->chunks_wide = 1;
    } else {
        return VIDFRM_E_VIDEO;
    }
    if (t->chunks.len < 8)
        return VIDFRM_E_VIDEO;
    t->chunk_count = be32(t->chunks.at + 4);
    if (!t->chunk_count || !holds(t->chunks, 8, t->chunk_count, t->chunks_wide ? 8 : 4))
        return VIDFRM_E_VIDEO;
    return VIDFRM_OK;
}

static uint32_t size_of(const tables *t, uint32_t frame)
{
    return t->one_size ? t->one_size : be32(t->stsz.at + 12 + 4 * (size_t)frame);
}

/* The bytes of the index that a frame takes: where it is and how long. */
#define INDEX_EACH 12

/* How many frames there are and how long the longest is, with every
 * frame at least a byte, all of them together no longer than the file,
 * and no more of them than the file is long enough to index: a file
 * cannot ask for more memory than it has bytes, for its frames or for
 * the index of them. A frame this module writes is nine bytes at the
 * least and four more where its length is kept, so no file of its own
 * is refused. */
static int measured(tables *t, uint64_t length)
{
    uint64_t sum = 0;
    uint32_t frame;

    t->longest = 0;
    if (t->frames > length / INDEX_EACH)
        return VIDFRM_E_VIDEO;
    if (t->one_size) {
        if (t->frames > length / t->one_size)
            return VIDFRM_E_VIDEO;
        t->longest = t->one_size;
        return VIDFRM_OK;
    }
    for (frame = 0; frame < t->frames; frame++) {
        uint32_t size = size_of(t, frame);

        if (!size || size > length - sum)
            return VIDFRM_E_VIDEO;
        sum += size;
        if (size > t->longest)
            t->longest = size;
    }
    return VIDFRM_OK;
}

/* Every frame given its place: chunk by chunk, each chunk holding as many
 * frames as the run it falls in says, one after another. A frame that
 * would lie outside the file is refused, by taking away. */
static int placed(vidfrm_reader *r, const tables *t)
{
    uint32_t frame = 0, chunk, run = 0;

    if (be32(t->stsc.at + 8) != 1)
        return VIDFRM_E_VIDEO;
    for (chunk = 0; chunk < t->chunk_count && frame < t->frames; chunk++) {
        const uint8_t *at = t->chunks.at + 8;
        uint64_t place = t->chunks_wide ? be64(at + 8 * (size_t)chunk) : be32(at + 4 * (size_t)chunk);
        uint32_t held, n;

        while (run + 1 < t->runs && be32(t->stsc.at + 8 + 12 * (size_t)(run + 1)) <= chunk + 1) {
            if (be32(t->stsc.at + 8 + 12 * (size_t)(run + 1)) <= be32(t->stsc.at + 8 + 12 * (size_t)run))
                return VIDFRM_E_VIDEO;
            run++;
        }
        held = be32(t->stsc.at + 8 + 12 * (size_t)run + 4);
        for (n = 0; n < held && frame < t->frames; n++, frame++) {
            uint32_t size = size_of(t, frame);

            if (place > r->length || size > r->length - place)
                return VIDFRM_E_VIDEO;
            r->places[frame] = place;
            r->sizes[frame]  = size;
            place += size;
        }
    }
    return frame == t->frames ? VIDFRM_OK : VIDFRM_E_VIDEO;
}

/* The most boxes looked at before a file's moov is given up on. */
#define TOP_MOST 1024

static int opened(vidfrm_reader *r, const char *path, uint64_t most, uint8_t **moov_room)
{
    uint8_t head[16];
    uint64_t place = 0, moov_at = 0, moov_len = 0;
    int64_t length;
    span moov, sps, pps;
    tables t;
    unsigned n;
    size_t sets, index;
    int code;

    r->handle = reading.opened(path);
    if (r->handle < 0)
        return VIDFRM_E_FILE;
    length = reading.length(r->handle);
    if (length < 0)
        return VIDFRM_E_FILE;
    r->length = (uint64_t)length;
    /* The boxes at the top of the file, until the one that is moov. */
    for (n = 0; !moov_at; n++) {
        uint64_t box;
        size_t head_len = 8;

        if (n >= TOP_MOST || r->length - place < 8)
            return VIDFRM_E_VIDEO;
        if (got_all(r->handle, place, head, 8) < 0)
            return VIDFRM_E_FILE;
        box = be32(head);
        if (box == 1) {
            if (r->length - place < 16)
                return VIDFRM_E_VIDEO;
            if (got_all(r->handle, place + 8, head + 8, 8) < 0)
                return VIDFRM_E_FILE;
            box = be64(head + 8);
            head_len = 16;
        } else if (box == 0) {
            box = r->length - place;
        }
        if (box < head_len || box > r->length - place)
            return VIDFRM_E_VIDEO;
        if (memcmp(head + 4, "moov", 4) == 0) {
            moov_at  = place + head_len;
            moov_len = box - head_len;
        }
        place += box;
    }
    if (moov_len > (uint64_t)((size_t)-1) / 2 || !moov_len)
        return VIDFRM_E_VIDEO;
    *moov_room = vidfrm_take((size_t)moov_len);
    if (!*moov_room)
        return VIDFRM_E_MEMORY;
    if (got_all(r->handle, moov_at, *moov_room, (size_t)moov_len) < 0)
        return VIDFRM_E_FILE;
    moov.at  = *moov_room;
    moov.len = (size_t)moov_len;
    memset(&t, 0, sizeof t);
    code = track(moov, most, r, &sps, &pps, &t);
    if (code == VIDFRM_OK)
        code = measured(&t, r->length);
    if (code != VIDFRM_OK)
        return code;
    /* One block: the two parameter sets, then twelve bytes a frame. */
    sets  = (sps.len + pps.len + 7) & ~(size_t)7;
    index = (size_t)t.frames * INDEX_EACH;
    /* Where memory is counted in 32 bits the index of a great many frames
     * has no number. Where it is counted in 64 it always has.
     # uncoverable branch true */
    if (index / INDEX_EACH != t.frames)
        return VIDFRM_E_MEMORY; /* # uncoverable statement */
    r->sps = vidfrm_take(sets + index);
    if (!r->sps)
        return VIDFRM_E_MEMORY;
    r->pps     = r->sps + sps.len;
    r->sps_len = sps.len;
    r->pps_len = pps.len;
    memcpy(r->sps, sps.at, sps.len);
    memcpy(r->pps, pps.at, pps.len);
    r->places = (uint64_t *)(void *)(r->sps + sets);
    r->sizes  = (uint32_t *)(void *)(r->sps + sets + (size_t)t.frames * 8);
    code = placed(r, &t);
    if (code != VIDFRM_OK)
        return code;
    r->info.frames = t.frames;
    r->room = vidfrm_take(t.longest);
    return r->room ? VIDFRM_OK : VIDFRM_E_MEMORY;
}

int vidfrm_reader_open(vidfrm_reader **out, const char *path, uint64_t most, vidfrm_info *info, int *why)
{
    vidfrm_reader *r;
    uint8_t *moov_room = NULL;
    int code, number;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (info)
        memset(info, 0, sizeof *info);
    if (!out || !path || !path[0] || !info)
        return VIDFRM_E_ARGUMENT;
    r = vidfrm_take(sizeof *r);
    if (!r)
        return VIDFRM_E_MEMORY;
    memset(r, 0, sizeof *r);
    r->handle = -1;
    errno = 0;
    code = opened(r, path, most, &moov_room);
    number = errno;
    vidfrm_give(moov_room);
    if (code != VIDFRM_OK) {
        vidfrm_reader_close(r);
        if (why && code == VIDFRM_E_FILE)
            *why = number;
        return code;
    }
    *info = r->info;
    *out  = r;
    return VIDFRM_OK;
}

int vidfrm_reader_sample(vidfrm_reader *r, uint32_t number, const uint8_t **bytes, size_t *len, int *why)
{
    if (why)
        *why = 0;
    if (bytes)
        *bytes = NULL;
    if (len)
        *len = 0;
    if (!r || !bytes || !len || number >= r->info.frames)
        return VIDFRM_E_ARGUMENT;
    errno = 0;
    if (got_all(r->handle, r->places[number], r->room, r->sizes[number]) < 0) {
        if (why)
            *why = errno;
        return VIDFRM_E_FILE;
    }
    *bytes = r->room;
    *len   = r->sizes[number];
    return VIDFRM_OK;
}

void vidfrm_reader_close(vidfrm_reader *r)
{
    if (!r)
        return;
    if (r->handle >= 0)
        reading.ended(r->handle);
    vidfrm_give(r->sps);
    vidfrm_give(r->room);
    vidfrm_give(r);
}

void vidfrm_reader_sets(const vidfrm_reader *r, const uint8_t **sps, size_t *sps_len,
                        const uint8_t **pps, size_t *pps_len, unsigned *length_bytes)
{
    *sps = r->sps;
    *sps_len = r->sps_len;
    *pps = r->pps;
    *pps_len = r->pps_len;
    *length_bytes = r->length_bytes;
}

int vidfrm_reader_place(const vidfrm_reader *r, uint32_t number, uint64_t *place, uint32_t *len)
{
    if (!r || !place || !len || number >= r->info.frames)
        return VIDFRM_E_ARGUMENT;
    *place = r->places[number];
    *len   = r->sizes[number];
    return VIDFRM_OK;
}
