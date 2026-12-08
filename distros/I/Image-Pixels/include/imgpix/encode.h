/* encode.h - what a picture's file is written with.
 *
 * Every writer of a file needs somewhere to put bytes that grows, and most
 * need a way to put bits there. Both are here, and the writer for each kind
 * of file is declared here as it comes.
 *
 * All of it is whole numbers, so that the same pixels become the same bytes
 * on every machine. All of it asks for memory through imgpix_malloc and
 * wipes what it held before giving it back: a picture may be somebody's
 * secret, and then so is its file. */
#ifndef IMGPIX_ENCODE_H
#define IMGPIX_ENCODE_H

#include <stddef.h>
#include <stdint.h>

#include "imgpix/meta.h"

/* ---- bytes that grow ------------------------------------------------------ */

/* The bytes of a file as they are made: len of them at at, in room for room.
 * at is NULL until something is put. A caller reads all three, and changes
 * none of them but len, and that only as imgpix_bytes_room says. */
typedef struct {
    uint8_t *at;
    size_t   len, room;
} imgpix_bytes;

/* No bytes and no room. Nothing is asked for until something is put. */
void imgpix_bytes_begin(imgpix_bytes *b);

/* Room for more bytes after the len that are there. When it answers
 * IMGPIX_OK a caller may write that many at at + len and add what it wrote
 * to len. The room is doubled until it is enough, in a new block: at may
 * have moved, and what was at the old one has been wiped.
 *   IMGPIX_E_ARGUMENT  a NULL
 *   IMGPIX_E_MEMORY    no memory, or more bytes than half of what a size can
 *                       count, and for those nothing is asked for
 * When it refuses, at, len, room and the bytes are as they were. */
int imgpix_bytes_room(imgpix_bytes *b, size_t more);

/* n bytes more, copied from from, which is no part of these bytes: they may
 * move. A put of no bytes puts nothing and does not look at from. Answers
 * as imgpix_bytes_room does, and a NULL from with an n is IMGPIX_E_ARGUMENT. */
int imgpix_bytes_put(imgpix_bytes *b, const void *from, size_t n);

/* Wipes the bytes, all of their room, and gives the memory back. What is
 * left has no bytes and no room, so a second call does nothing. */
void imgpix_bytes_free(imgpix_bytes *b);

/* ---- bits ----------------------------------------------------------------- */

/* Bits on their way into bytes. The first bit put is the lowest of its byte,
 * which is the way deflate, GIF and lossless WebP all write. A JPEG writes
 * the other way round and has a writer of its own.
 *
 * held is the bits that do not yet make a byte and count is how many they
 * are, which is never more than 7 between one call and the next. */
typedef struct {
    imgpix_bytes *to;
    uint64_t      held;
    int           count;
} imgpix_bits;

/* No bits held, and to as where whole bytes go. */
void imgpix_bits_begin(imgpix_bits *w, imgpix_bytes *to);

/* The lowest count bits of value, the lowest of them first. count is 0 to
 * 32, and the bits of value above it are not looked at.
 *   IMGPIX_E_ARGUMENT  a NULL, or a count that is not 0 to 32
 *   IMGPIX_E_MEMORY    as imgpix_bytes_room
 * When it refuses nothing was put, neither a byte nor a bit, and the same
 * call can be made again. */
int imgpix_bits_put(imgpix_bits *w, uint32_t value, int count);

/* The bits held, as one byte whose upper bits are 0. Where none is held
 * nothing is written. Answers as imgpix_bits_put does. */
int imgpix_bits_flush(imgpix_bits *w);

/* ---- the two sums --------------------------------------------------------- */

/* The CRC-32 that ends each chunk of a PNG: the sum of len bytes that follow
 * those which gave crc. A sum begins at 0, and the sum of no bytes is what
 * it was given. A NULL is no bytes. */
uint32_t imgpix_crc32(uint32_t crc, const uint8_t *bytes, size_t len);

/* The Adler-32 that ends a zlib stream, taken the same way. It begins at 1. */
uint32_t imgpix_adler32(uint32_t adler, const uint8_t *bytes, size_t len);

/* ---- codes ---------------------------------------------------------------- */

/* The longest a code may be, and the most symbols a table of them may have. */
#define IMGPIX_CODES_LONGEST 15
#define IMGPIX_CODES_MOST    65536

/* How long the code of each of n symbols is to be, from how often each is
 * used, with none longer than limit bits. No other lengths within the limit
 * pack the same counts into fewer bits.
 *
 * THE RULE, said so that a second program written from it gives the same
 * lengths. A symbol that is never used has a length of 0. Where one symbol
 * is used its length is 1. Otherwise the symbols that are used are put in
 * order, the least used first, and of two used alike the one with the higher
 * number first: these are the leaves, each as heavy as its count. Then limit
 * rows are made. The first row is the leaves. Each later row is the leaves
 * together with the packages of the row before it, in order of weight, and
 * where a leaf and a package weigh the same the leaf comes first. The
 * packages of a row are its first two things as one, its next two as one and
 * so on, each as heavy as the two together, and a thing left over at the end
 * is in none. Of the last row the first 2m - 2 things are taken, m being how
 * many symbols are used. A leaf that is taken adds 1 to the length of its
 * symbol. For every package among the things taken of a row, its two things
 * of the row before are taken in the same way: when p packages are taken,
 * they are the first 2p things of the row before.
 *
 * So of two symbols used alike the one with the lower number has the
 * shorter code, or one as long.
 *   IMGPIX_E_ARGUMENT  a NULL, no symbols or more than IMGPIX_CODES_MOST, a
 *                       limit that is not 1 to IMGPIX_CODES_LONGEST, or more
 *                       symbols used than codes of that length can tell apart
 *   IMGPIX_E_MEMORY    no memory for the rows */
int imgpix_codes_lengths(const uint32_t *counts, size_t n, int limit, uint8_t *lengths);

/* The codes that go with those lengths, as the formats give them out: in
 * order of length, and in order of symbol among codes of one length. Each
 * is turned end for end, so that putting codes[s] with imgpix_bits_put in
 * lengths[s] bits writes its first bit first. A symbol with no length has a
 * code of 0.
 *   IMGPIX_E_ARGUMENT  a NULL, no symbols or too many, a length above
 *                       IMGPIX_CODES_LONGEST, or lengths that no code has */
int imgpix_codes_made(const uint8_t *lengths, size_t n, uint16_t *codes);

/* ---- deflate -------------------------------------------------------------- */

/* The three ways a block is written, numbered as the format numbers them. */
#define IMGPIX_DEFLATE_STORED 0
#define IMGPIX_DEFLATE_FIXED  1
#define IMGPIX_DEFLATE_BUILT  2

/* How many blocks of each kind a stream was written in. */
typedef struct {
    uint32_t stored, fixed, built;
} imgpix_deflate_seen;

/* What a test is shown of each block as it is written: its kind, the bytes
 * of input it holds, and how often each of the 286 symbols for a literal,
 * the end or a length, and each of the 30 for a distance, is used in it.
 * The counts are the same whichever way the block was then written, and
 * they are the engine's own memory, gone when the call returns. */
typedef void (*imgpix_deflate_watch)(void *ctx, int kind, size_t bytes,
                                     const uint32_t *lengths, const uint32_t *distances);

/* len bytes as a zlib stream, added to what out holds: the two bytes that
 * begin one, blocks, and the Adler-32 of the bytes. in is no part of out's
 * own bytes.
 *
 * A block is the next 65,535 bytes of in, or what is left of it, and is
 * written the way that takes the fewest bits: stored, with the fixed codes,
 * or with codes built for it. Where two ways take the same, the earlier of
 * those three is the one written. So a stream is never longer than its bytes
 * stored would be. No bytes at all are one block of the fixed codes that
 * holds only its end.
 *
 * seen may be NULL. Where it is not, it is told how many blocks of each
 * kind were written.
 *   IMGPIX_E_ARGUMENT  a NULL out, or a NULL in with a length
 *   IMGPIX_E_MEMORY    no memory for the work or for the stream
 * When it refuses, out holds what it held before and nothing more. */
int imgpix_deflate(const uint8_t *in, size_t len, imgpix_bytes *out, imgpix_deflate_seen *seen);

/* The same, with each block shown to watch as it is written. */
int imgpix_deflate_watched(const uint8_t *in, size_t len, imgpix_bytes *out, imgpix_deflate_seen *seen,
                           imgpix_deflate_watch watch, void *ctx);

/* ---- a picture's file ----------------------------------------------------- */

/* How a picture is to be written. format is one of the kinds of image.h.
 * The next four are a JPEG's, and are 0 for every other kind: quality from
 * 1 to 100, or 0 for the writer's own choice. Whether its colour is stored
 * whole. And the colour that pixels not wholly solid are laid on, where one
 * is given. A setting the kind has no use for is the caller's mistake.
 *
 * meta is what the file is to say beside its pixels, as meta.h has it, and
 * NULL for nothing. It is read and is not kept. What of it the kind cannot
 * hold is the caller's mistake too, unless fitting is set: then what does
 * not fit is left out and the rest is written. A file that is to say
 * nothing is byte for byte the file that is written with no meta at all. */
typedef struct {
    int     format;
    int     quality;
    int     colour_full;
    int     over_given;
    uint8_t over[3];
    const imgpix_meta *meta;
    int     fitting;
} imgpix_how;

/* Whether this is a kind that is written here. */
int imgpix_format_written(int format);

/* The kind that a name of len letters is: png, jpeg, gif, bmp or webp, as
 * they are spelt and no other way. IMGPIX_IMAGE_UNKNOWN for any other, jpg
 * among them, which is an ending and not a name. */
int imgpix_format_named(const char *name, size_t len);

/* The kind that the ending of a path names: .png, .jpg, .jpeg, .gif, .bmp
 * or .webp, with no regard to whether an ASCII letter is large or small.
 * IMGPIX_IMAGE_UNKNOWN for another ending, or none. */
int imgpix_format_of_path(const char *path);

/* The bytes of a file of the kind how names, added to what out holds, from
 * width * height * 4 bytes of pixels as pixels.h gives them. The caller
 * promises that many are there. rgba is read and is not kept.
 *   IMGPIX_E_ARGUMENT  a NULL, a side of 0, a picture larger than the kind
 *                       can hold, a kind that is not written, or a setting
 *                       the kind has no use for
 *   IMGPIX_E_MEMORY    no memory for the work or for the bytes
 *   IMGPIX_E_ARGUMENT  as well for something in meta that the kind cannot
 *                       hold, where how does not say to leave such out
 * When it refuses, out holds what it held before and nothing more. */
int imgpix_pixels_encode(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how, imgpix_bytes *out);

/* The same, written to a file. A how that names no kind takes the kind the
 * ending of the path names. The picture is packed whole first, then written
 * to a new file beside the path, which is renamed to the path when all of
 * it is there: what was at the path is replaced, and where a link was there
 * it is the link that is replaced. Where anything stops the writing the new
 * file is removed and the path is as it was.
 *   IMGPIX_E_WRITE     it could not be made, written or renamed, with errno
 *                       as the system left it
 * and the answers of imgpix_pixels_encode. The bytes are wiped whether or
 * not they were written. */
int imgpix_pixels_write(const char *path, const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how);

/* The five things the writing of a file asks of the system: a new file made
 * under a name, which fails where the name is taken, bytes put into it, the
 * file shut, the file moved to another name, and a file taken away. Each
 * answers as the system's own call does and leaves errno as it does: made
 * gives the file or less than 0, put how many bytes it took or less than 0,
 * shut and moved 0 or not. */
typedef struct {
    int  (*made)(const char *name);
    long (*put)(int file, const uint8_t *bytes, size_t len);
    int  (*shut)(int file);
    int  (*moved)(const char *from, const char *to);
    void (*removed)(const char *name);
} imgpix_filing;

/* Puts five others in their place, and with NULL the system's own back. It
 * is for a test, which makes one of them fail as a disk can and looks at
 * what is left: no test can fill a disk or stop a write half way otherwise.
 * It is not for two threads at once. */
void imgpix_set_filing(const imgpix_filing *with);

/* ---- the parts, each a writer for one kind of file ------------------------ */

/* A PNG that keeps every pixel as it is, in the form that takes the fewest
 * bits a pixel: grey, a palette, grey and how solid, colour, or colour and
 * how solid. Never interlaced and never 16 bits a sample. A side is no
 * longer than 2,147,483,647. */
int imgpix_png_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out);

/* The same, saying what meta holds beside the pixels, whatever of it a PNG
 * can hold, and leaving the rest out: a profile in an iCCP chunk, packed,
 * before the palette. Then, before the pixels, an Exif block in an eXIf
 * chunk, a packet in an iTXt chunk filed under XML:com.adobe.xmp, and each
 * piece of text in a tEXt chunk or an iTXt one, as imgpix_text_latin says.
 * Nothing of it is packed but the profile, which has to be. With a profile
 * the picture is written with colour even where every pixel is grey, since
 * a profile of red, green and blue is no profile for a picture of greys. A
 * meta that is NULL, or of which nothing fits, gives the file above. */
int imgpix_png_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out);

/* A BMP that keeps every pixel as it is, with nothing packed. Where every
 * pixel is solid it has 24 bits a pixel. Otherwise it has 32, and masks
 * that say where red, green, blue and how solid a pixel is are kept. Its
 * file is no longer than 4,294,967,295 bytes, and one that would be is the
 * caller's mistake, as a side too long is for any other kind. */
int imgpix_bmp_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out);

/* How long the file of a BMP of these sides is: in the form of 24 bits
 * where solid is not 0, and in the form of 32 where it is. 0 for a side of
 * 0, and for sides whose file would be longer than a BMP can be. It looks
 * at no pixel and asks for no memory. */
uint64_t imgpix_bmp_size(uint32_t width, uint32_t height, int solid);

/* A JPEG: the baseline kind, at 8 bits a sample, in one scan, with the
 * tables of codes the standard gives. It is the one kind here that does not
 * keep every pixel as it is. how gives its quality, from 1 to 100 and 0 for
 * 85. Whether its colour is stored whole, where it is otherwise stored at
 * half size both ways. And the colour that a pixel which is not solid is
 * laid on, which is white where none is given, since a JPEG has no pixel
 * that is not solid. A picture that is grey in every pixel, once laid, is
 * written with brightness alone. Every step is whole numbers, and is the
 * arithmetic of the common JPEG library. A side is no longer than 65,535.
 *
 * What of how's meta a JPEG can hold is said after the block that says what
 * kind of JPEG this is, each thing in a segment of its own: an Exif block,
 * a packet, a profile, cut into pieces where it is longer than a segment,
 * and each piece of text that is filed under Comment. With a profile the
 * picture is written with colour even where every pixel is grey.
 *   IMGPIX_E_ARGUMENT  a NULL, a side of 0 or over 65,535, or a quality
 *                       that is neither 0 nor from 1 to 100
 *   IMGPIX_E_MEMORY    no memory for the work or for the bytes
 * When it refuses, out holds what it held before and nothing more. */
int imgpix_jpeg_write(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how, imgpix_bytes *out);

/* The three ways a WebP is written here, in the order in which one is kept
 * before another where their files are as long. */
#define IMGPIX_WEBP_TABLE   0   /* a table of the picture's colours, and a number for each pixel */
#define IMGPIX_WEBP_PLAIN   1   /* green taken from red and from blue, and no pixel guessed */
#define IMGPIX_WEBP_GUESSED 2   /* the same, and then every pixel guessed from its neighbours */

/* A WebP of the lossless kind, which keeps every pixel as it is, the colour
 * of a pixel that is wholly clear among them. There are three ways of
 * writing one here. With a table, which a picture of 256 colours or fewer
 * has, all four bytes counted: the colours in the order they are first
 * met, and a number for each pixel. Plain: green is taken from red and from
 * blue. Guessed: the same, and then each pixel is written as what it
 * differs by from a guess made out of its neighbours, in blocks of 16 by 16
 * that each have the way of guessing which leaves the least.
 *
 * A picture of 16 colours or fewer is written with its table. One of 17 to
 * 256 is written in all three ways, and one of more in the two that need no
 * table. The one that makes the shortest file is the one given, and of two
 * whose files are as long, the earlier in the order above. Whichever it is,
 * pixels that were written before are pointed back at, and the codes are
 * made for the picture. A side is no longer than 16,384.
 *   IMGPIX_E_ARGUMENT  a NULL, or a side of 0 or over 16,384
 *   IMGPIX_E_MEMORY    no memory for the work or for the bytes
 * When it refuses, out holds what it held before and nothing more. */
int imgpix_webp_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out);

/* The same, saying what of meta a WebP can hold: all but text. Where there
 * is any of it the file is of the long form, which begins with a chunk
 * that says how large the picture is and which of these things are there:
 * then a profile, the picture as it is written above, an Exif block and a
 * packet. Where there is none, it is the file above, of the short form. */
int imgpix_webp_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out);

/* The same with the choice taken out of it: the picture written in the one
 * way that is named, whatever its colours. A table asked of a picture with
 * more than 256 colours is a way that picture has not: the answer is
 * IMGPIX_OK and nothing is put. A way that is none of the three is
 * IMGPIX_E_ARGUMENT. It is for a test, which holds the choice to what the
 * three come to. */
int imgpix_webp_write_one(const uint8_t *rgba, uint32_t width, uint32_t height, int way, imgpix_bytes *out);

/* A GIF, which holds 256 colours and a pixel that is either there or not.
 * A pixel less than half solid is clear and its colour is lost. Every other
 * pixel is solid and keeps its red, green and blue. Where the picture has
 * 256 colours or fewer, clear counted as one, each has an entry of its own.
 * Where it has more they are cut to that many, as imgpix_palette_make cuts
 * them, and no pixel is dithered. One picture, as large as its screen, not
 * interlaced. A side is no longer than 65,535, and a picture with a longer
 * one is refused before any memory is asked for. */
int imgpix_gif_write(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_bytes *out);

/* The same, saying what of meta a GIF can hold, after the table of colours
 * and before anything that is said of the picture: a profile in an
 * application extension named ICCRGBG1012, a packet in one named XMP
 * DataXMP with the 258 bytes after it that part 3 of the XMP specification
 * gives, and each piece of text that is filed under Comment in a comment
 * extension. A GIF has nowhere for an Exif block. */
int imgpix_gif_write_meta(const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_meta *meta, imgpix_bytes *out);

/* ---- the colours of a picture as a table ---------------------------------- */

/* The most entries a table has. */
#define IMGPIX_PALETTE_MOST 256

/* A table of colours for a picture, and the entry each of its pixels is
 * given. table is red, green and blue for each of entries entries, and the
 * rest of it is noughts. clear is 1 where a pixel is clear, and entry 0 is
 * then the clear one and is black. cut is 1 where the picture had more
 * colours than the table holds. entry is one byte a pixel, a row at a time
 * from the top, and is the engine's own memory until imgpix_palette_free. */
typedef struct {
    uint8_t  table[3 * IMGPIX_PALETTE_MOST];
    unsigned entries;
    int      clear, cut;
    uint8_t *entry;
    size_t   pixels;
} imgpix_palette;

/* The table for width * height * 4 bytes of pixels, and the entry of each.
 *
 * THE RULE, said so that a second program written from it gives the same
 * table. A pixel less than half solid, which is under 128, is clear. Every
 * other pixel is solid, and its colour is its red, green and blue.
 *
 * Where the solid colours, and clear as one more where a pixel is clear,
 * are 256 or fewer, each has an entry. Clear is entry 0 where there is one.
 * The colours follow in the order they are first met, reading rows from the
 * top, and every pixel has the entry of its own colour.
 *
 * Where they are more, the solid colours are cut to 256 entries, or to 255
 * where a pixel is clear. Each colour is as heavy as the number of pixels
 * that have it. A box is some of the colours, and its weight is theirs
 * together. Its length along red, along green and along blue is the
 * greatest value its colours have there less the least, and its longest
 * side is the one of the three with the greatest length: of two as long,
 * red before green and green before blue. The first box holds every colour
 * and has the number 0. While there are fewer boxes than entries wanted,
 * one box is cut in two: the one whose weight times the square of the
 * length of its longest side is greatest, and of two alike the one with
 * the lower number. It is cut along its longest side at a value v. Its
 * colours whose value there is v or less stay in it, and the rest are a new
 * box, which takes the next number. v is the least value, from the least
 * the box has there to one under the greatest, for which twice the weight
 * of the colours at v or below is the weight of the box or more. Where no
 * value is, v is one under the greatest.
 *
 * An entry is the mean of its box, every pixel counted: for each of red,
 * green and blue, the values of its colours each times its weight, summed,
 * and divided by the weight of the box, a half rounded up. The entries are
 * the boxes in the order of their numbers, after clear where there is one.
 * A solid pixel has the entry nearest its colour by the sum of the three
 * squares, and of two as near the one with the lower number. The clear
 * entry is no solid pixel's, black though it is.
 *   IMGPIX_E_ARGUMENT  a NULL, a side of 0, or more pixels than 4,294,967,295,
 *                       which is as many as one colour's weight can count
 *   IMGPIX_E_MEMORY    no memory for the work or for the entries
 * When it refuses, out holds no memory. */
int imgpix_palette_make(const uint8_t *rgba, uint32_t width, uint32_t height, imgpix_palette *out);

/* Wipes the table and the entries and gives the memory back. What is left
 * holds none, so a second call does nothing. */
void imgpix_palette_free(imgpix_palette *p);

#endif
