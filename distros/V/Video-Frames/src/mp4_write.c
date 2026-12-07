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
#define HEAD_MOST 800
#define ENDING_ROOM 12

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

/* A write to a file may take part of what it was given. */
static int put_all(vidfrm_file *file, const void *bytes, size_t count)
{
    const uint8_t *at = bytes;

    while (count) {
        long took = filing.put(file->handle, at, count);

        if (took <= 0) {
            /* A write that a signal cut short took nothing, and is tried
             * again: the file is not given up for it. */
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

#define MVHD 108
static void mvhd(vidfrm_bytes *b, const vidfrm_how *how)
{
    box(b, "mvhd", MVHD);
    noughts(b, 12);                             /* version, flags, made, changed */
    vidfrm_bytes_32(b, how->rate_upper);        /* timescale */
    vidfrm_bytes_32(b, how->frames * how->rate_lower);
    vidfrm_bytes_32(b, 0x10000);                /* rate 1.0 */
    vidfrm_bytes_16(b, 0x100);                  /* volume 1.0 */
    noughts(b, 10);
    matrix(b);
    noughts(b, 24);
    vidfrm_bytes_32(b, 2);                      /* next track */
}

#define TKHD 92
static void tkhd(vidfrm_bytes *b, const vidfrm_how *how)
{
    box(b, "tkhd", TKHD);
    vidfrm_bytes_32(b, 3);                      /* version 0, flags: enabled and in the movie */
    noughts(b, 8);
    vidfrm_bytes_32(b, 1);                      /* track */
    noughts(b, 4);
    vidfrm_bytes_32(b, how->frames * how->rate_lower);
    noughts(b, 16);                             /* reserved, layer, group, volume */
    matrix(b);
    vidfrm_bytes_32(b, how->width << 16);
    vidfrm_bytes_32(b, how->height << 16);
}

#define MDHD 32
static void mdhd(vidfrm_bytes *b, const vidfrm_how *how)
{
    box(b, "mdhd", MDHD);
    noughts(b, 12);
    vidfrm_bytes_32(b, how->rate_upper);
    vidfrm_bytes_32(b, how->frames * how->rate_lower);
    vidfrm_bytes_16(b, 0x55C4);                 /* und */
    vidfrm_bytes_16(b, 0);
}

#define HDLR 33
static void hdlr(vidfrm_bytes *b)
{
    box(b, "hdlr", HDLR);
    noughts(b, 8);
    vidfrm_bytes_put(b, "vide", 4);
    noughts(b, 13);                             /* reserved, and a name of one zero byte */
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

/* Everything before the first frame but the lengths of the frames, which
 * lie between the two parts made here: all that comes before them, and
 * the box of the one chunk's place with the head of mdat after it. */
static void head(vidfrm_file *file, vidfrm_bytes *before, vidfrm_bytes *after)
{
    const vidfrm_how *how = &file->how;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM];
    vidfrm_bytes sps, pps;
    uint32_t across = VIDFRM_SIDE_CODED(how->width) / 16, down = VIDFRM_SIDE_CODED(how->height) / 16;
    uint64_t lengths = (uint64_t)how->frames * 4;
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
    mdia = 8 + MDHD + HDLR + minf;
    trak = 8 + TKHD + mdia;
    moov = 8 + MVHD + trak;
    ftyp(before);
    box(before, "moov", (uint32_t)moov);
    mvhd(before, how);
    box(before, "trak", (uint32_t)trak);
    tkhd(before, how);
    box(before, "mdia", (uint32_t)mdia);
    mdhd(before, how);
    hdlr(before);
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
    file->mdat_at    = (uint32_t)(FTYP + moov);
    stco(after, file->mdat_at + 8);
    box(after, "mdat", 0);
}

int vidfrm_file_begin(vidfrm_file **out, const char *path, const vidfrm_how *given, int *why)
{
    vidfrm_file *file;
    vidfrm_how how;
    uint8_t before_room[HEAD_MOST], after_room[28];
    vidfrm_bytes before, after;
    size_t path_len, lengths;
    unsigned attempt;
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
    path_len = strlen(path);
    /* Four bytes a frame, which a file under 4 GiB must have room for, and
     * this machine's memory a number for. */
    if ((uint64_t)how.frames * 4 + HEAD_MOST > VIDFRM_FILE_MOST || (uint64_t)how.frames * 4 > (uint64_t)((size_t)-1) / 2)
        return VIDFRM_E_ARGUMENT;
    lengths = (size_t)how.frames * 4;
    file = vidfrm_take(sizeof *file + 2 * path_len + ENDING_ROOM + 2 + lengths);
    if (!file)
        return VIDFRM_E_MEMORY;
    memset(file, 0, sizeof *file);
    file->how     = how;
    file->handle  = -1;
    file->path    = (char *)(file + 1);
    file->writing = file->path + path_len + 1;
    file->lengths = (uint8_t *)file->writing + path_len + ENDING_ROOM + 1;
    memcpy(file->path, path, path_len + 1);
    memset(file->lengths, 0, lengths);

    vidfrm_bytes_begin(&before, before_room, sizeof before_room);
    vidfrm_bytes_begin(&after, after_room, sizeof after_room);
    head(file, &before, &after);
    /* PATH.writing, and where that name is taken PATH.writing.1 to .99. A
     * name is never taken from a file that is there. */
    for (attempt = 0; attempt < 100 && file->handle < 0; attempt++) {
        vidfrm_bytes name;

        vidfrm_bytes_begin(&name, (uint8_t *)file->writing, path_len + ENDING_ROOM + 1);
        vidfrm_bytes_put(&name, path, path_len);
        vidfrm_bytes_text(&name, ".writing");
        if (attempt) {
            vidfrm_bytes_text(&name, ".");
            vidfrm_bytes_number(&name, attempt);
        }
        vidfrm_bytes_put(&name, "", 1);
        errno = 0;
        file->handle = filing.begun(file->writing);
        if (file->handle < 0 && errno != EEXIST)
            break;
    }
    if (file->handle < 0) {
        if (why)
            *why = errno;
        vidfrm_give(file);
        return VIDFRM_E_WRITE;
    }
    if (put_all(file, before.at, before.len) < 0 || put_all(file, file->lengths, lengths) < 0
        || put_all(file, after.at, after.len) < 0) {
        code = stopped(file, VIDFRM_E_WRITE, why);
        vidfrm_give(file);
        return code;
    }
    file->written = (uint64_t)file->mdat_at + 8;
    *out = file;
    return VIDFRM_OK;
}

uint32_t vidfrm_file_frames(const vidfrm_file *file)
{
    return file ? file->taken : 0;
}

int vidfrm_file_frame(vidfrm_file *file, const uint8_t *nal, size_t len, int *why)
{
    uint8_t length[4];

    if (why)
        *why = 0;
    if (!file || !nal || !len || file->spent)
        return VIDFRM_E_ARGUMENT;
    if (file->taken >= file->how.frames)
        return stopped(file, VIDFRM_E_ARGUMENT, why);
    if ((uint64_t)len + 4 > VIDFRM_FILE_MOST - file->written) {
        errno = EFBIG;
        return stopped(file, VIDFRM_E_WRITE, why);
    }
    length[0] = (uint8_t)(len >> 24);
    length[1] = (uint8_t)(len >> 16);
    length[2] = (uint8_t)(len >> 8);
    length[3] = (uint8_t)len;
    if (put_all(file, length, 4) < 0 || put_all(file, nal, len) < 0)
        return stopped(file, VIDFRM_E_WRITE, why);
    len += 4;
    file->lengths[4 * (size_t)file->taken]     = (uint8_t)(len >> 24);
    file->lengths[4 * (size_t)file->taken + 1] = (uint8_t)(len >> 16);
    file->lengths[4 * (size_t)file->taken + 2] = (uint8_t)(len >> 8);
    file->lengths[4 * (size_t)file->taken + 3] = (uint8_t)len;
    file->taken++;
    file->written += len;
    return VIDFRM_OK;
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
