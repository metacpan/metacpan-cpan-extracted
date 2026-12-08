/* meta.h - what a picture's file says beside its pixels: the block a camera
 * writes (Exif), a colour profile (ICC), a packet of XMP, and text.
 *
 * None of it is understood here but for the few fields exif.h reads out of
 * an Exif block. It is found, taken out of whatever the kind of file wraps
 * it in, and handed on as bytes, and a writer wraps the same bytes again
 * for its own kind. So what one kind of file said can be said again in
 * another.
 *
 * Every byte is read as a stranger's. What is not sound is passed over and
 * never guessed at, and it is passed over quietly: a picture is not refused
 * for what is said beside it. */
#ifndef IMGPIX_META_H
#define IMGPIX_META_H

#include <stddef.h>
#include <stdint.h>

#include "imgpix/pixels.h"

/* The most bytes that are unpacked out of one file, over all the text and
 * the profile that it keeps packed: 16 MiB. What would pass it is passed
 * over. Nothing else needs a bound, since everything else that is kept is a
 * piece of the file itself, copied once. */
#define IMGPIX_META_UNPACKED ((size_t)1 << 24)

/* The most pieces of text that are kept from one file. A GIF can hold an
 * empty comment in three bytes, and each one kept costs far more. */
#define IMGPIX_META_TEXTS 1024

/* A piece of text, and the word it is filed under. A PNG has all four. A
 * comment of a JPEG or of a GIF has only its text, and is filed here under
 * "Comment", which is the word a PNG has for one.
 *
 * All four are bytes, and none ends with a zero byte that is not counted.
 * text is UTF-8 wherever the file said what its letters were: a PNG's older
 * chunks hold Latin-1, which is turned into UTF-8 as it is read. A comment
 * of a JPEG or a GIF is as it was stored, since nothing says what it is.
 * language and translated are NULL where there is none. */
typedef struct {
    uint8_t *keyword;    size_t keyword_len;
    uint8_t *text;       size_t text_len;
    uint8_t *language;   size_t language_len;
    uint8_t *translated; size_t translated_len;
} imgpix_text;

/* All of it. A kind that is not there is NULL and 0. exif begins at its
 * byte order mark, the header of a TIFF, with the six bytes "Exif\0\0" that
 * a JPEG puts before it taken off.
 *
 * What a reader fills is this module's memory, each part a block of its
 * own, and goes back through imgpix_meta_free. What a writer is handed is
 * the caller's, and is read and not kept. */
typedef struct {
    uint8_t *exif; size_t exif_len;
    uint8_t *icc;  size_t icc_len;
    uint8_t *xmp;  size_t xmp_len;
    imgpix_text *text; size_t texts;
} imgpix_meta;

/* What the bytes of a file say beside their pixels, with no pixel drawn.
 *   IMGPIX_E_ARGUMENT  a NULL
 *   IMGPIX_E_IMAGE     bytes that begin as none of the five kinds
 *   IMGPIX_E_MEMORY    no memory for it
 * A file of one of the five kinds is IMGPIX_OK however little of it is
 * sound, with whatever was found before the reading stopped, which may be
 * nothing. So this answers for a file that imgpix_pixels_decode refuses.
 * When it refuses, out holds nothing. */
int imgpix_meta_read(const uint8_t *bytes, size_t len, imgpix_meta *out);

/* The same for a file, read whole. IMGPIX_E_FILE when it cannot be read,
 * with errno as the system left it. What was read is wiped before this
 * returns. */
int imgpix_meta_file(const char *path, imgpix_meta *out);

/* The pixels and what is said beside them, from one reading. The pixels are
 * drawn first, and answer as imgpix_pixels_decode does. Where they are
 * refused nothing is looked for, and meta holds nothing. Where there is no
 * memory for what is said beside them the pixels are given back too. */
int imgpix_pixels_decode_meta(const uint8_t *bytes, size_t len, uint64_t most, imgpix_pixels *out, imgpix_meta *meta);

/* The same for a file, which is read once. */
int imgpix_pixels_file_meta(const char *path, uint64_t most, imgpix_pixels *out, imgpix_meta *meta);

/* Wipes every part and gives its memory back. What is left holds nothing,
 * so a second call does nothing. It is for what a reader filled, and never
 * for what a caller made to hand to a writer. */
void imgpix_meta_free(imgpix_meta *m);

/* ---- what a kind of file can hold ------------------------------------------ */

/* The four things, numbered, and the reasons one of them does not fit a
 * kind of file. */
enum {
    IMGPIX_META_EXIF = 1,
    IMGPIX_META_ICC,
    IMGPIX_META_XMP,
    IMGPIX_META_TEXT
};

enum {
    IMGPIX_FITS = 0,
    IMGPIX_UNFIT_KIND,      /* the kind of file has nowhere to put such a thing */
    IMGPIX_UNFIT_LONG,      /* it is longer than the place for it */
    IMGPIX_UNFIT_KEYWORD,   /* text under a keyword that the kind cannot file it under */
    IMGPIX_UNFIT_ZERO,      /* a zero byte in it, where the place for it ends at one */
    IMGPIX_UNFIT_PROFILE,   /* a profile that does not begin as a profile does */
    IMGPIX_UNFIT_COLOUR     /* a profile that is not one of red, green and blue */
};

/* The most a JPEG holds of each thing: a segment is no longer than 65,535
 * bytes, its own length counted, and a profile is cut into 255 at most. */
#define IMGPIX_JPEG_EXIF_MOST    65527
#define IMGPIX_JPEG_XMP_MOST     65504
#define IMGPIX_JPEG_ICC_PIECE    65519
#define IMGPIX_JPEG_ICC_MOST     (255 * (size_t)IMGPIX_JPEG_ICC_PIECE)
#define IMGPIX_JPEG_COMMENT_MOST 65533

/* Whether one thing fits a kind of file, one of the kinds of image.h: one
 * of the reasons above, and IMGPIX_FITS where it does. what is one of the
 * four, and entry says which piece of text. A thing that is not there fits
 * everything.
 *
 * This is the whole of what each kind can hold:
 *
 *            Exif block     profile          packet          text
 *   PNG      yes            yes              no zero byte    a keyword a PNG may have,
 *                                                            and no zero byte
 *   JPEG     to 65,527      to 16,707,345    to 65,504       filed under Comment,
 *                                                            to 65,533
 *   GIF      no             yes              no zero byte    filed under Comment
 *   WebP     yes            yes              yes             no
 *   BMP      no             no               no              no
 *
 * A profile is one of red, green and blue wherever it goes, since the
 * pixels written beside it are. A keyword a PNG may have is 1 to 79 bytes
 * of Latin-1 that can be printed, with no space at either end and no two
 * together. */
int imgpix_meta_fit(int format, const imgpix_meta *m, int what, size_t entry);

/* The first thing that does not fit, in the order exif, icc, xmp and then
 * each piece of text: its reason, with what it is in what and, for text,
 * which piece in entry, where those are not NULL. IMGPIX_FITS where all of
 * it fits, and for a NULL. */
int imgpix_meta_unfit(int format, const imgpix_meta *m, int *what, size_t *entry);

/* Whether a piece of text goes into a PNG as a tEXt chunk, which holds
 * Latin-1, and not as an iTXt chunk, which holds UTF-8 and has a language.
 * It does where it has no language and no keyword translated, and its text
 * is ASCII or is not UTF-8 at all: bytes that are not UTF-8 are taken for
 * the Latin-1 they may well be, and are written as they are. */
int imgpix_text_latin(const imgpix_text *t);

/* Whether a profile that is there and fits says its colours are red, green
 * and blue, which every profile that fits does. It is for a writer that
 * would otherwise write a picture of greys with no colour at all. */
int imgpix_meta_coloured(int format, const imgpix_meta *m);

#endif
