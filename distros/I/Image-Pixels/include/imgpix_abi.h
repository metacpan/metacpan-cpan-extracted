/* imgpix_abi.h - Image::Pixels from C: the pixels of a PNG, a JPEG, a GIF,
 * a BMP or a WebP, and a picture written as a file, asked for by another
 * extension with no Perl call between.
 *
 * This is the only header of Image::Pixels that is installed, and it stands
 * alone: it needs <stddef.h> and <stdint.h> and nothing of perl's.
 *
 * ---- WHAT IT IS ---------------------------------------------------------
 *
 * One table of function pointers, imgpix_abi, that lives in Image::Pixels'
 * own shared object. Nothing is linked: a consumer names no symbol of
 * Image::Pixels and each of the two builds, installs and upgrades by itself.
 * A consumer finds this header through ExtUtils::Configure,
 *
 *     use ExtUtils::Configure;
 *     WriteMakefile(..., uses => { 'Image::Pixels' => '0.01' });
 *
 * and asks for the table once, when it loads.
 *
 * ---- ASKING FOR THE TABLE -----------------------------------------------
 *
 *     static const imgpix_abi *IMGPIX = NULL;
 *
 *     BOOT:
 *     {
 *         SV *at = eval_pv(Perl_form(aTHX_
 *             "require Image::Pixels; Image::Pixels::_abi_ptr(%lu, %lu)",
 *             (unsigned long)IMGPIX_ABI_VERSION,
 *             (unsigned long)sizeof(imgpix_abi)), TRUE);
 *         IMGPIX = INT2PTR(const imgpix_abi *, SvUV(at));
 *     }
 *
 * The two numbers are the version this header has and the size the table
 * has in it. Image::Pixels croaks, naming its own number beside the one
 * asked, when its table is of an earlier version or is shorter. Any later
 * table is given: a consumer never asks for a version to be equal, since the
 * table only ever grows at its end.
 *
 * With TRUE the consumer does not load where Image::Pixels is missing or too
 * old, and says why. A consumer that would sooner go without passes 0 there
 * and looks at ERRSV before it uses what came back.
 *
 * perl makes every function of an extension callable before its BOOT runs.
 * So where BOOT dies, the functions are still there for a program that
 * caught the death and goes on, and IMGPIX is still NULL. A consumer that
 * may be used so gives IMGPIX a table of its own first, whose every member
 * croaks, and asks for this one after it.
 *
 * A consumer written for this version that can use a member of a later one
 * asks for this version and tests for the member with IMGPIX_ABI_HAS.
 *
 * Calls are written (IMGPIX->decode)(bytes, len, most, &shown). The brackets
 * keep a member's name from being read as a macro of the same name, which
 * XSUB.h makes of a number of ordinary names on some perls. No member here
 * has such a name today. The one that gives pixels back is free_pixels and
 * not free for that reason: free is such a macro on nearly every perl for
 * Windows.
 *
 * ---- WHAT EVERY MEMBER PROMISES -----------------------------------------
 *
 * None takes an interpreter and none calls Perl. None keeps a pointer it was
 * given after it returns. Nothing is printed. A NULL where bytes or a
 * structure are needed is refused and is never followed.
 *
 * Every byte a member is given is read as a stranger's: nothing is looked at
 * past the end of what was given, and what is not a picture of the kind it
 * claims to be is refused and never guessed at.
 *
 * A member that makes something answers IMGPIX_ABI_OK, which is 0, or one of
 * the IMGPIX_ABI_E numbers. What it leaves in the structure it was given is
 * said with each.
 *
 * No member keeps anything between one call and the next, and the table is
 * never written to. */
#ifndef IMGPIX_ABI_H
#define IMGPIX_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* One more for every release that adds a member. */
#define IMGPIX_ABI_VERSION 2

/* The answers. The numbers are fixed. The last is encode_file's alone. */
#define IMGPIX_ABI_OK          0
#define IMGPIX_ABI_E_ARGUMENT  1   /* a NULL where bytes or a structure are needed */
#define IMGPIX_ABI_E_MEMORY    2   /* more pixels than were allowed, or no memory for them */
#define IMGPIX_ABI_E_IMAGE     3   /* not a picture of a kind read here, or not a whole one */
#define IMGPIX_ABI_E_FILE      4   /* the file could not be read */
#define IMGPIX_ABI_E_WRITE     5   /* the file could not be written */

/* The kinds of picture. The numbers are fixed, and a kind added later is
 * numbered after the last. */
#define IMGPIX_ABI_UNKNOWN 0
#define IMGPIX_ABI_PNG     1
#define IMGPIX_ABI_JPEG    2
#define IMGPIX_ABI_GIF     3
#define IMGPIX_ABI_BMP     4
#define IMGPIX_ABI_WEBP    5

/* The most pixels a picture is drawn with by a caller that names this: 2 to
 * the 26th, which is 256 MiB as they are held. No value of most is special,
 * and 0 refuses every picture. */
#define IMGPIX_ABI_MOST (UINT64_C(1) << 26)

/* A picture as pixels. rgba is width * height * 4 bytes, a row at a time
 * from the top: red, green, blue, and how solid the pixel is, 255 for wholly
 * and 0 for not at all. The colour is as the file stores it and is not
 * multiplied by how solid it is. width and height are the picture AS STORED:
 * one that says it is to be shown turned is not turned.
 *
 * format is the kind of file the bytes were taken for, one of the numbers
 * above. It is the one member that is set when a picture is refused as well:
 * a JPEG of a kind that is not drawn is still a JPEG.
 *
 * rgba is this module's memory. It is given back with free_pixels and in no
 * other way, and the structure is handed to free_pixels as decode left it. */
typedef struct {
    uint32_t width, height;
    uint8_t *rgba;
    int32_t  format;
} imgpix_abi_pixels;

/* What a picture's file says of itself. width and height are each from 1 to
 * 16777216. turned is the number from 1 to 8 that a JPEG's Exif block gives
 * for how it is to be shown, and 0 where the file gives none. */
typedef struct {
    int32_t  format;
    uint32_t width, height;
    int32_t  turned;
} imgpix_abi_info;

/* The bytes of a file. They are this module's memory. They are given back
 * with free_bytes and in no other way. */
typedef struct {
    uint8_t *bytes;
    size_t   len;
} imgpix_abi_bytes;

/* How a picture is to be written. This is the one structure that grows: a
 * member is only ever added at its end, and size, which a caller sets to
 * sizeof(imgpix_abi_how) as it was compiled, says how much of it is there.
 * No more of it is read than that, and a member that is not there is taken
 * as 0. So one that is all noughts but for its size and its format asks for
 * this module's own choice of everything:
 *
 *     imgpix_abi_how how = { sizeof how, IMGPIX_ABI_PNG };
 *
 * A size under 8, which is less than size and format together, is the
 * caller's mistake. So is a setting that the kind has no use for: a quality
 * that is not 0 with anything but a JPEG, and either flag with anything but
 * a JPEG. */
typedef struct {
    uint32_t size;      /* sizeof(imgpix_abi_how) as the caller was compiled */
    int32_t  format;    /* IMGPIX_ABI_PNG or one of the four after it */
    int32_t  quality;   /* a JPEG: 1 to 100, and 0 for this module's own, 85 */
    uint32_t flags;     /* IMGPIX_ABI_HOW_ bits, and every other bit 0 */
    uint8_t  over[4];   /* a JPEG: red, green, blue, and a byte of 0 */
} imgpix_abi_how;

/* The bits of flags. One that has no name here, set, is the caller's
 * mistake, so that a bit given a meaning later was never set by a caller
 * of today. */
#define IMGPIX_ABI_HOW_COLOUR_FULL 1   /* a JPEG stores its colour whole */
#define IMGPIX_ABI_HOW_OVER        2   /* over is given. Without it, white */
#define IMGPIX_ABI_HOW_FITTING     4   /* encode_meta: what the kind cannot hold is left out */

/* ---- what a file says beside its pixels (version 2) -------------------- */

/* A piece of text, and the word it is filed under. A PNG has all four. A
 * comment of a JPEG or of a GIF has only its text, and is filed under
 * "Comment", which is the word a PNG has for one. All four are bytes, and
 * none ends with a zero byte that is not counted. text is UTF-8 wherever
 * the file said what its letters were, and is as it was stored where it did
 * not. language and translated are NULL where there is none. */
typedef struct {
    const uint8_t *keyword;    size_t keyword_len;
    const uint8_t *text;       size_t text_len;
    const uint8_t *language;   size_t language_len;
    const uint8_t *translated; size_t translated_len;
} imgpix_abi_text;

/* All of it: the block a camera writes, a colour profile, a packet of XMP,
 * and the pieces of text in the order the file had them. A thing that is
 * not there is NULL and 0. exif begins at its byte order mark, the header
 * of a TIFF, without the six bytes "Exif\0\0" that a JPEG puts before it.
 * None of it is understood, but for what the member exif reads out of an
 * Exif block: it is found, and handed on as bytes.
 *
 * What meta and meta_file fill is this module's memory, all of it, and is
 * given back with free_meta and in no other way. What a caller makes to
 * hand to encode_meta is the caller's, and is read and not kept. */
typedef struct {
    const uint8_t *exif; size_t exif_len;
    const uint8_t *icc;  size_t icc_len;
    const uint8_t *xmp;  size_t xmp_len;
    const imgpix_abi_text *text; size_t texts;
} imgpix_abi_meta;

/* What is read out of an Exif block. Everything in it is a number of 32
 * bits, 52 of them, and what was not there says so by what it holds:
 *
 *   a plain number that is 0 was not there
 *   a pair is one number over another, and one with nothing under it was
 *     not there
 *   a text is where it begins in the bytes that were handed over and how
 *     long it is, and one of no length was not there
 *
 * No text is copied: its two numbers point into the caller's own bytes. */
typedef struct {
    uint32_t orientation;         /* 1 to 8, as turned is in imgpix_abi_info */
    uint32_t resolution_unit;     /* 1 for none, 2 for an inch, 3 for a centimetre */
    uint32_t iso;
    uint32_t pixel_width, pixel_height;
    uint32_t x_resolution[2], y_resolution[2];
    uint32_t exposure_time[2];    /* seconds */
    uint32_t f_number[2];
    uint32_t focal_length[2];     /* millimetres */
    uint32_t altitude[2];         /* metres, and below says which side of the sea */
    /* Degrees, minutes and seconds, each a pair. No degree is more than 90
     * of latitude or 180 of longitude, and no minute or second more than
     * 60. south and west say which way they are counted. */
    uint32_t latitude[6], longitude[6];
    uint32_t south, west, below;
    uint32_t make[2], model[2], software[2];
    uint32_t date[2], date_original[2], date_digitized[2];
    uint32_t artist[2], copyright[2], description[2], lens[2];
} imgpix_abi_exif;

/* The table. It grows at its end and nowhere else: a member is never
 * removed, moved or given another meaning, and no structure above is ever
 * changed but imgpix_abi_how, which says above how it grows. A version
 * that has more to say brings structures of its own, as version 2 did. */
typedef struct imgpix_abi {
    uint32_t abi_version;   /* IMGPIX_ABI_VERSION as Image::Pixels was built */
    uint32_t size;          /* sizeof(imgpix_abi) as Image::Pixels was built */

    /* ---- version 1 ------------------------------------------------------ */

    /* The pixels of a picture from the bytes of its file: a PNG, a JPEG, a
     * GIF (its first picture, laid on the screen the file says it has), a
     * BMP or a WebP (its first frame, laid on its canvas). most is the most
     * pixels the caller will hold.
     *   IMGPIX_ABI_E_ARGUMENT  out is NULL, or bytes is, whatever len is
     *   IMGPIX_ABI_E_IMAGE     not one of those, or not a whole one, or one
     *                          of a kind that is not drawn: a JPEG that is
     *                          lossless, arithmetic coded or of 12 bits, a
     *                          BMP with a JPEG or a PNG inside it
     *   IMGPIX_ABI_E_MEMORY    more than most pixels, or no memory for them
     * When it refuses, out has no width, no height and a NULL, and nothing
     * is owed back. Its format still says what the bytes were taken for,
     * and is unknown for a NULL. */
    int (*decode)(const uint8_t *bytes, size_t len, uint64_t most, imgpix_abi_pixels *out);

    /* The same for a file, read whole. What was read is wiped before this
     * returns. Only a plain file is read.
     *   IMGPIX_ABI_E_ARGUMENT  out or path is NULL
     *   IMGPIX_ABI_E_FILE      it cannot be opened or read, or is not a
     *                          plain file. out is then of no kind
     * Otherwise as decode. why may be NULL. Where it is not, it is written
     * at every call: the system's own number for what stopped the reading
     * when the answer is IMGPIX_ABI_E_FILE, and 0 for every other answer.
     * errno is not promised to a caller across the table. */
    int (*decode_file)(const char *path, uint64_t most, imgpix_abi_pixels *out, int *why);

    /* Gives back what decode and decode_file gave, and is the only way to.
     * The caller must not hand rgba to an allocator of its own. The pixels
     * are wiped first. The structure is left with no width, no height, no
     * pointer and no format, so a second call does nothing, and nothing is
     * done for a NULL. */
    void (*free_pixels)(imgpix_abi_pixels *pixels);

    /* What kind of picture the bytes are, its width and its height, with
     * nothing decoded and no memory asked for. Only the beginning is looked
     * at: the first 32 bytes of every kind but a JPEG, and of a JPEG as far
     * as its frame header.
     *   IMGPIX_ABI_E_ARGUMENT  out is NULL, or bytes is, whatever len is
     *   IMGPIX_ABI_E_IMAGE     no size can be read. out then holds the
     *                          format the bytes looked like, or unknown,
     *                          and nothing else
     * info may answer for a picture decode refuses. Where both answer, the
     * two give the same kind, width and height, and the kind is the same
     * whatever the bytes are. One difference is known: a JPEG with stray
     * bytes between two of its segments is drawn by decode and has no size
     * by info. */
    int (*info)(const uint8_t *bytes, size_t len, imgpix_abi_info *out);

    /* A zlib stream (RFC 1950 around RFC 1951) into exactly out_len bytes.
     * Nothing is written past them, and no memory is asked for.
     *   IMGPIX_ABI_E_ARGUMENT  in is NULL, or out is and out_len is not 0
     *   IMGPIX_ABI_E_IMAGE     it is not one, it ends early, it holds more
     *                          or fewer bytes than that, or its check does
     *                          not match
     * What out holds after a refusal is not said. What follows the check
     * of a stream is not looked at. */
    int (*inflate)(const uint8_t *in, size_t in_len, uint8_t *out, size_t out_len);

    /* "png", "jpeg", "gif", "bmp" or "webp" for a kind above, and "unknown"
     * for any other number. Never NULL. Not the caller's to free or to
     * change. */
    const char *(*format_name)(int format);

    /* Words for any answer above, and words of its own for any other
     * number. Never NULL. Not the caller's to free or to change. */
    const char *(*error_message)(int code);

    /* The bytes of a file of the kind how names, from width * height * 4
     * bytes of pixels as decode gives them: red, green, blue and how solid,
     * a row at a time from the top. The caller promises that many are
     * there. rgba is read and is not kept. All five kinds are written. A
     * PNG, a BMP and a WebP keep every pixel as it is, and a side of a WebP
     * is no longer than 16,384. A JPEG does not, and a side of one is no
     * longer than 65,535. Nor is a side of a GIF, which holds 256 colours
     * and has the colours of a picture with more cut to that many: a pixel
     * less than half solid is clear in one, and every other is solid.
     *   IMGPIX_ABI_E_ARGUMENT  rgba, how or out is NULL, a side is 0, the
     *                          picture is larger than the kind can hold,
     *                          how is under 8 bytes by its own size, its
     *                          kind is not one that is written, a setting
     *                          is out of its range or is one the kind has
     *                          no use for, or a flag with no name is set
     *   IMGPIX_ABI_E_MEMORY    no memory for the work or for the bytes
     * When it refuses, out holds a NULL and no length, and nothing is owed
     * back. */
    int (*encode)(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *how, imgpix_abi_bytes *out);

    /* The same, written to a file. how may name no kind, IMGPIX_ABI_UNKNOWN,
     * where the ending of the path names one: .png, .jpg, .jpeg, .gif, .bmp
     * or .webp, in letters of either size. The picture is packed whole and
     * then written to a new file beside the path, which is renamed to the
     * path when all of it is there. What was at the path is replaced, and a
     * link there is replaced and not followed. Where anything stops the
     * writing the new file is removed and the path is as it was.
     *   IMGPIX_ABI_E_ARGUMENT  path is NULL, or as encode
     *   IMGPIX_ABI_E_WRITE     it could not be made, written or renamed
     * Otherwise as encode. why may be NULL. Where it is not, it is written
     * at every call: the system's own number for what stopped the writing
     * when the answer is IMGPIX_ABI_E_WRITE, and 0 for every other answer. */
    int (*encode_file)(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *how, int *why);

    /* Gives back what encode gave, and is the only way to. The bytes are
     * wiped first. The structure is left with a NULL and no length, so a
     * second call does nothing, and nothing is done for a NULL. */
    void (*free_bytes)(imgpix_abi_bytes *bytes);

    /* ---- version 2 ------------------------------------------------------ */

    /* What the bytes of a file say beside their pixels, with no pixel
     * drawn: an Exif block, a colour profile, a packet of XMP, and text.
     * The whole file is walked, so this is handed all of it. What is not
     * sound is passed over and is no mistake, and at most 16 MiB is
     * unpacked out of one file and 1024 pieces of text kept.
     *   IMGPIX_ABI_E_ARGUMENT  out is NULL, or bytes is, whatever len is
     *   IMGPIX_ABI_E_IMAGE     the bytes begin as none of the five kinds
     *   IMGPIX_ABI_E_MEMORY    no memory for it
     * A file of one of the five kinds is IMGPIX_ABI_OK however little of
     * it is sound, with whatever was found, which may be nothing: so this
     * answers for a file that decode refuses. When it refuses, out is all
     * noughts and nothing is owed back. */
    int (*meta)(const uint8_t *bytes, size_t len, imgpix_abi_meta *out);

    /* The same for a file, read whole, as decode_file reads one.
     *   IMGPIX_ABI_E_ARGUMENT  out or path is NULL
     *   IMGPIX_ABI_E_FILE      it cannot be opened or read, or is not a
     *                          plain file
     * Otherwise as meta. why is as it is for decode_file. */
    int (*meta_file)(const char *path, imgpix_abi_meta *out, int *why);

    /* Gives back what meta and meta_file gave, and is the only way to.
     * Every part is wiped first. The structure is left all noughts, so a
     * second call does nothing, and nothing is done for a NULL. It is not
     * for a structure the caller made to hand to encode_meta. */
    void (*free_meta)(imgpix_abi_meta *meta);

    /* As encode, saying what meta holds beside the pixels. meta is read and
     * is not kept, and a NULL is nothing to say: the file is then the one
     * encode writes, byte for byte, and so it is where meta holds nothing.
     *
     * What each kind can hold: a PNG all four, its text under a keyword of
     * 1 to 79 printable bytes of Latin-1 and with no zero byte in it, nor
     * in the packet. A JPEG an Exif block to 65,527 bytes, a packet to
     * 65,504, a profile to 16,707,345, and text filed under Comment to
     * 65,533. A GIF a profile, a packet with no zero byte in it, and text
     * filed under Comment. A WebP all but text. A BMP nothing. A profile
     * is one of red, green and blue wherever it goes.
     *
     * What the kind cannot hold is the caller's mistake, unless how has
     * the flag IMGPIX_ABI_HOW_FITTING: then it is left out and the rest
     * is written.
     *   IMGPIX_ABI_E_ARGUMENT  as encode, and for something in meta that
     *                          the kind cannot hold where that flag is not
     *                          set, a part of meta that is NULL and has a
     *                          length, or more than 1024 pieces of text
     * Otherwise as encode. */
    int (*encode_meta)(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_abi_how *how,
                       const imgpix_abi_meta *meta, imgpix_abi_bytes *out);

    /* The same, written to a file, as encode_file writes one. */
    int (*encode_file_meta)(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height,
                            const imgpix_abi_how *how, const imgpix_abi_meta *meta, int *why);

    /* What an Exif block says, of the things imgpix_abi_exif has. The block
     * is as meta gives one, from its byte order mark, and one that still
     * has the six bytes of a JPEG before it is read as well. Three of its
     * directories are read, each once, and no memory is asked for.
     *   IMGPIX_ABI_E_ARGUMENT  out is NULL, or bytes is, whatever len is
     *   IMGPIX_ABI_E_IMAGE     the bytes do not begin as an Exif block does
     * A block that begins as one is IMGPIX_ABI_OK however little of it is
     * sound, with whatever was read. When it refuses, out is all noughts.
     * For a JPEG, orientation is what info gives as turned, but that info
     * looks no further than the frame header for the block. */
    int (*exif)(const uint8_t *bytes, size_t len, imgpix_abi_exif *out);

    /* Writes how the picture is to be turned, a number from 1 to 8, into
     * the entry of an Exif block that says it: two bytes of the caller's
     * own block, in place, and nothing else of it is changed. The pixels
     * decode gives are never turned, and a caller that turns them writes 1
     * here before the block is written again, or the new file says to turn
     * them once more. found may be NULL. Where it is not, it is written at
     * every call: 1 when there was such an entry, and 0 when there was
     * none and nothing was written, since an entry cannot be added without
     * making the block again.
     *   IMGPIX_ABI_E_ARGUMENT  bytes is NULL, or turned is not 1 to 8
     *   IMGPIX_ABI_E_IMAGE     the bytes do not begin as an Exif block does */
    int (*exif_turn)(uint8_t *bytes, size_t len, uint32_t turned, int *found);
} imgpix_abi;

/* Whether a table has a member: for one added after the version a consumer
 * asked for. It is arithmetic on size and reads nothing past it. */
#define IMGPIX_ABI_HAS(table, member) \
    ((table)->size >= offsetof(imgpix_abi, member) + sizeof((table)->member))

#ifdef __cplusplus
}
#endif

#endif
