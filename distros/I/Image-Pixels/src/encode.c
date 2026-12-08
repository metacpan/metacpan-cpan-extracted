#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include "imgpix/encode.h"

#include "imgpix/imgpix.h"
#include "imgpix/image.h"
#include "imgpix/wipe.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#if defined(_WIN32)
#include <fcntl.h>
#include <io.h>
#include <sys/stat.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#endif

/* A picture written: which kind of file, the bytes of it, and the file
 * itself. The writer of each kind is a file of its own, and a kind is added
 * here when its writer comes. */

int imgpix_format_written(int format)
{
    return format == IMGPIX_IMAGE_PNG || format == IMGPIX_IMAGE_BMP || format == IMGPIX_IMAGE_JPEG || format == IMGPIX_IMAGE_GIF
        || format == IMGPIX_IMAGE_WEBP;
}

/* An ASCII letter as its small one. Nothing here asks the system what a
 * letter is, since that changes with where a program is run. */
static int small(int c)
{
    return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;
}

int imgpix_format_named(const char *name, size_t len)
{
    int format;

    if (!name)
        return IMGPIX_IMAGE_UNKNOWN;
    for (format = IMGPIX_IMAGE_PNG; format <= IMGPIX_IMAGE_WEBP; format++)
        if (strlen(imgpix_image_format_name(format)) == len && memcmp(imgpix_image_format_name(format), name, len) == 0)
            return format;
    return IMGPIX_IMAGE_UNKNOWN;
}

int imgpix_format_of_path(const char *path)
{
    static const struct {
        const char *ending;
        int format;
    } endings[6] = { { "png", IMGPIX_IMAGE_PNG }, { "jpg", IMGPIX_IMAGE_JPEG }, { "jpeg", IMGPIX_IMAGE_JPEG },
                     { "gif", IMGPIX_IMAGE_GIF }, { "bmp", IMGPIX_IMAGE_BMP },  { "webp", IMGPIX_IMAGE_WEBP } };
    const char *dot = NULL, *p;
    size_t i, k;

    if (!path)
        return IMGPIX_IMAGE_UNKNOWN;
    /* The ending is what follows the last dot of the last name in the path. */
    for (p = path; *p; p++) {
#if defined(_WIN32)
        if (*p == '/' || *p == '\\')
#else
        if (*p == '/')
#endif
            dot = NULL;
        else if (*p == '.')
            dot = p;
    }
    if (!dot)
        return IMGPIX_IMAGE_UNKNOWN;
    for (i = 0; i < 6; i++) {
        for (k = 0; endings[i].ending[k] && small((unsigned char)dot[1 + k]) == endings[i].ending[k]; k++)
            ;
        if (!endings[i].ending[k] && !dot[1 + k])
            return endings[i].format;
    }
    return IMGPIX_IMAGE_UNKNOWN;
}

int imgpix_pixels_encode(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how, imgpix_bytes *out)
{
    if (!rgba || !how || !out || !width || !height)
        return IMGPIX_E_ARGUMENT;
    /* The settings are a JPEG's. Every other kind has nothing to choose, and
     * a setting handed in with one is the caller's mistake. */
    if (how->format != IMGPIX_IMAGE_JPEG && (how->quality || how->colour_full || how->over_given))
        return IMGPIX_E_ARGUMENT;
    /* So is something to be said beside the pixels that the kind cannot
     * hold, unless the caller has said that such things are to be left
     * out. Each writer writes what fits and no more, so there is nothing
     * else to do about it here. */
    if (!how->fitting && imgpix_format_written(how->format) && imgpix_meta_unfit(how->format, how->meta, NULL, NULL) != IMGPIX_FITS)
        return IMGPIX_E_ARGUMENT;
    switch (how->format) {
    case IMGPIX_IMAGE_PNG:
        return imgpix_png_write_meta(rgba, width, height, how->meta, out);
    /* A BMP has nowhere to say any of it. */
    case IMGPIX_IMAGE_BMP:
        return imgpix_bmp_write(rgba, width, height, out);
    case IMGPIX_IMAGE_JPEG:
        return imgpix_jpeg_write(rgba, width, height, how, out);
    case IMGPIX_IMAGE_GIF:
        return imgpix_gif_write_meta(rgba, width, height, how->meta, out);
    case IMGPIX_IMAGE_WEBP:
        return imgpix_webp_write_meta(rgba, width, height, how->meta, out);
    default:
        return IMGPIX_E_ARGUMENT;
    }
}

/* ---- the file ------------------------------------------------------------- */

/* How many names are tried for the new file before it is given up. */
#define NAMES 100
/* The most that is handed to the system in one go. */
#define PIECE ((size_t)1 << 20)

#if defined(_WIN32)

static int made(const char *name)
{
    return _open(name, _O_WRONLY | _O_CREAT | _O_EXCL | _O_BINARY, _S_IREAD | _S_IWRITE);
}

static long put(int file, const uint8_t *bytes, size_t len)
{
    return (long)_write(file, bytes, (unsigned)len);
}

static int shut(int file)
{
    return _close(file);
}

/* A rename onto a name that is taken fails here, so the system is asked for
 * a move that replaces. */
static int moved(const char *from, const char *to)
{
    if (MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING))
        return 0;
    errno = EACCES;
    return -1;
}

static void removed(const char *name)
{
    _unlink(name);
}

#else

/* The mode is every leave to read and write, less what the process's mask
 * takes away, which is what any new file has. */
static int made(const char *name)
{
    return open(name, O_WRONLY | O_CREAT | O_EXCL, 0666);
}

static long put(int file, const uint8_t *bytes, size_t len)
{
    return (long)write(file, bytes, len);
}

static int shut(int file)
{
    return close(file);
}

static int moved(const char *from, const char *to)
{
    return rename(from, to);
}

static void removed(const char *name)
{
    unlink(name);
}

#endif

/* What written asks of the system, which is the five above unless a test
 * has put others in their place. */
static const imgpix_filing systems = { made, put, shut, moved, removed };
static const imgpix_filing *filing = &systems;

void imgpix_set_filing(const imgpix_filing *with)
{
    filing = with ? with : &systems;
}

/* The bytes of a file put under a path. They go to a new file beside it,
 * made so that the making fails where the name is taken, and then another
 * name is tried. When all of them are written the new file is renamed to
 * the path, which replaces what was there. So no half of a picture is ever
 * under the path, and where anything stops the writing the new file is
 * removed and the path is as it was. Nothing waits for the disk.
 *
 * IMGPIX_E_WRITE with the system's reason in why, or IMGPIX_E_MEMORY. */
static int written(const char *path, const uint8_t *bytes, size_t len, int *why)
{
    size_t room = strlen(path) + 24, at = 0, piece;
    char *beside;
    long got;
    int file = -1, n, failed = 0;

    *why = 0;
    /* No name is no file, and a new file beside no name would be one
     * nobody asked for. */
    if (!*path) {
        *why = ENOENT;
        return IMGPIX_E_WRITE;
    }
    beside = (char *)imgpix_malloc(room);
    if (!beside)
        return IMGPIX_E_MEMORY;
    for (n = 0; n < NAMES && file < 0; n++) {
        if (n)
            snprintf(beside, room, "%s.writing.%d", path, n);
        else
            snprintf(beside, room, "%s.writing", path);
        file = filing->made(beside);
        if (file < 0 && errno != EEXIST)
            break;
    }
    if (file < 0) {
        *why = errno;
        imgpix_wipe(beside, room);
        imgpix_free(beside);
        return IMGPIX_E_WRITE;
    }
    while (!failed && at < len) {
        piece = len - at < PIECE ? len - at : PIECE;
        errno = 0;
        got   = filing->put(file, bytes + at, piece);
        if (got > 0) {
            at += (size_t)got;
        } else if (got < 0 && errno == EINTR) {
            continue;
        } else {
            /* Nothing taken and nothing said is a disk with no more room. */
            *why   = errno ? errno : ENOSPC;
            failed = 1;
        }
    }
    if (filing->shut(file) != 0 && !failed) {
        *why   = errno;
        failed = 1;
    }
    if (!failed && filing->moved(beside, path) != 0) {
        *why   = errno;
        failed = 1;
    }
    if (failed)
        filing->removed(beside);
    imgpix_wipe(beside, room);
    imgpix_free(beside);
    return failed ? IMGPIX_E_WRITE : IMGPIX_OK;
}

int imgpix_pixels_write(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how)
{
    imgpix_how as;
    imgpix_bytes file;
    int code, why = 0;

    if (!path || !how)
        return IMGPIX_E_ARGUMENT;
    /* No kind named is the kind the path's ending names. */
    as = *how;
    if (as.format == IMGPIX_IMAGE_UNKNOWN)
        as.format = imgpix_format_of_path(path);
    /* The picture is packed whole before anything is made on the disk, so
     * one that cannot be packed leaves nothing there. */
    imgpix_bytes_begin(&file);
    code = imgpix_pixels_encode(rgba, width, height, &as, &file);
    if (code == IMGPIX_OK)
        code = written(path, file.at, file.len, &why);
    /* Wiped whether or not they were written. */
    imgpix_bytes_free(&file);
    if (code == IMGPIX_E_WRITE)
        errno = why;
    return code;
}
