/* fuzz_image.c - the reader of a picture's size and hash.
 *
 * It is fed whole, and fed again in pieces whose length the first byte of
 * the input chooses. How a file is cut into pieces must not change what is
 * said of it: the same answer, the same size, kind and turn, the same
 * hash. */
#include "fuzz.h"

#include "piclock/image.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    piclock_image_reader whole, pieces;
    piclock_image_info one, other;
    uint8_t hash_one[PICLOCK_IMAGE_HASH], hash_other[PICLOCK_IMAGE_HASH];
    size_t piece = (size_t)fuzz_byte(data, size, 0) % 61 + 1, at, take;
    const uint8_t *file = size ? data + 1 : data;
    size_t len = size ? size - 1 : 0;
    int code_one, code_other;

    fuzz_ready();
    memset(&one, 0, sizeof one);
    memset(&other, 0, sizeof other);
    piclock_image_begin(&whole);
    piclock_image_feed(&whole, file, len);
    code_one = piclock_image_end(&whole, hash_one, &one);

    piclock_image_begin(&pieces);
    for (at = 0; at < len; at += take) {
        take = len - at < piece ? len - at : piece;
        piclock_image_feed(&pieces, file + at, take);
    }
    code_other = piclock_image_end(&pieces, hash_other, &other);

    if (code_one != code_other)
        fuzz_broken("a picture fed whole and fed in pieces is answered two ways");
    if (memcmp(hash_one, hash_other, sizeof hash_one) != 0)
        fuzz_broken("a picture fed whole and fed in pieces has two hashes");
    if (one.format != other.format || one.width != other.width || one.height != other.height
        || one.orientation != other.orientation)
        fuzz_broken("a picture fed whole and fed in pieces has two sizes, kinds or turns");
    if (code_one == PICLOCK_OK && (one.width < 1 || one.width > PICLOCK_IMAGE_MAX_SIDE
                                   || one.height < 1 || one.height > PICLOCK_IMAGE_MAX_SIDE))
        fuzz_broken("a picture was given a size no picture has");
    if (code_one != PICLOCK_OK && code_one != PICLOCK_E_IMAGE)
        fuzz_broken("the reader answered something other than done or no size");
    return 0;
}

#ifndef FUZZ_ENGINE

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    /* A piece length, and then the start of a file of each kind. The files
     * of t/data/images and t/data/pixels are put beside these by whoever
     * runs the driver. */
    static const uint8_t png[] = { 7, 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
                                   0, 0, 7, 128, 0, 0, 4, 56, 8, 6, 0, 0, 0 };
    static const uint8_t gif[] = { 3, 'G', 'I', 'F', '8', '9', 'a', 0x80, 0x07, 0x38, 0x04, 0, 0, 0 };
    static const uint8_t bmp[] = { 5, 'B', 'M', 0, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0,
                                   0x80, 0x07, 0, 0, 0x38, 0x04, 0, 0, 1, 0, 24, 0 };
    static const uint8_t jpeg[] = { 2, 0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0,
                                    0xFF, 0xC0, 0, 11, 8, 4, 56, 7, 128, 1, 1, 0x11, 0 };
    static const uint8_t webp[] = { 9, 'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'X',
                                    10, 0, 0, 0, 0, 0, 0, 0, 0x7F, 0x07, 0, 0x37, 0x04, 0 };

    emit(png, sizeof png);
    emit(gif, sizeof gif);
    emit(bmp, sizeof bmp);
    emit(jpeg, sizeof jpeg);
    emit(webp, sizeof webp);
}

#endif
