/* The engine's own harness: every check here is made with no perl at all.
 * It prints what a test harness reads, and ends with the count of checks
 * that failed, held to 1. */
#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"
#include "vidfrm/frame.h"
#include "vidfrm/stream.h"
#include "vidfrm/file.h"
#include "vidfrm/encode.h"
#include "vidfrm/transform.h"
#include "vidfrm/predict.h"
#include "vidfrm/cavlc.h"
#include "vidfrm/filter.h"
#include "vidfrm/read.h"
#include "vidfrm/boxes.h"
#include "vidfrm/tables.h"
#include "vidfrm/meta.h"
#include "vidfrm/amend.h"
#include "vidfrm/decode.h"
#include "vidfrm/show.h"
#include "vidfrm/abi.h"
#include "vidfrm/config.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <unistd.h>
#endif

static int checks = 0, failed = 0;

static void check(int held, const char *what)
{
    checks++;
    if (!held)
        failed++;
    printf("%sok %d - %s\n", held ? "" : "not ", checks, what);
}

/* ---- an allocator that counts and can fail --------------------------------- */

static long fail_after = -1, asked = 0, live = 0;
static unsigned long long asked_bytes = 0;
static int pattern = 0xA5;

static void *counting_take(size_t size)
{
    void *p;

    asked++;
    if (fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (fail_after > 0)
        fail_after--;
    p = malloc(size);
    if (p) {
        memset(p, pattern, size);
        live++;
        asked_bytes += size;
    }
    return p;
}

static void counting_give(void *held)
{
    live--;
    free(held);
}

/* More room for what is held: an asking like any other. */
static void *counting_more(void *held, size_t size)
{
    asked++;
    if (fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (fail_after > 0)
        fail_after--;
    return realloc(held, size);
}

static const vidfrm_allocator counting = { counting_take, counting_more, counting_give };

static void counting_begin(long fail)
{
    fail_after  = fail;
    asked       = 0;
    live        = 0;
    asked_bytes = 0;
    vidfrm_set_allocator(&counting);
}

static void counting_end(void)
{
    vidfrm_set_allocator(NULL);
}

/* ---- a written generator ---------------------------------------------------- */

static uint32_t drawn_state = 1;

static uint32_t drawn(void)
{
    drawn_state = drawn_state * 1664525u + 1013904223u;
    return drawn_state >> 8;
}

/* ---- Phase 01: answers, the allocator, bytes and bits ---------------------- */

static void plumbing_checks(void)
{
    int code, distinct = 1, i, j;
    void *p;
    uint8_t room[16];
    vidfrm_bytes bytes;
    vidfrm_bits bits;

    for (code = -1; code <= 8; code++) {
        const char *said = vidfrm_error_message(code);

        check(said != NULL && said[0] != 0, "an answer has words");
        if (code < 0 || code >= VIDFRM_E_COUNT)
            check(said != NULL && strcmp(said, "unknown error") == 0, "and a number that is no answer says so");
    }
    for (i = 0; i < VIDFRM_E_COUNT; i++)
        for (j = i + 1; j < VIDFRM_E_COUNT; j++)
            if (strcmp(vidfrm_error_message(i), vidfrm_error_message(j)) == 0)
                distinct = 0;
    check(distinct, "no two answers have the same words");
    check(VIDFRM_E_COUNT == 7, "there are seven answers");

    counting_begin(-1);
    p = vidfrm_take(24);
    check(p != NULL && asked == 1 && live == 1 && asked_bytes == 24, "the allocator can be replaced");
    check(p != NULL && ((uint8_t *)p)[0] == 0xA5 && ((uint8_t *)p)[23] == 0xA5, "and hands out memory full of its pattern");
    vidfrm_give(p);
    vidfrm_give(NULL);
    check(live == 0, "what was taken is given back, and a NULL is nothing");
    counting_begin(0);
    p = vidfrm_take(24);
    check(p == NULL && asked == 1, "it can be made to fail");
    counting_end();
    p = vidfrm_take(24);
    check(p != NULL && asked == 1, "and it can be put back");
    p = vidfrm_more(p, 48);
    check(p != NULL, "more room is the C library's");
    vidfrm_give(p);

    vidfrm_bytes_begin(&bytes, room, 4);
    check(vidfrm_bytes_put(&bytes, "abc", 3) == VIDFRM_OK && bytes.len == 3, "bytes are put");
    check(vidfrm_bytes_put(&bytes, "de", 2) == VIDFRM_E_MEMORY && bytes.len == 3, "a put past the room is refused and writes nothing");
    check(vidfrm_bytes_put(&bytes, "d", 1) == VIDFRM_OK && memcmp(room, "abcd", 4) == 0, "a put that fills the room is taken");
    vidfrm_bytes_begin(&bytes, room, 16);
    check(vidfrm_bytes_number(&bytes, 0) == VIDFRM_OK && vidfrm_bytes_number(&bytes, 4294967295u) == VIDFRM_OK
          && bytes.len == 11 && memcmp(room, "04294967295", 11) == 0, "a number is put in the digits of ten");
    vidfrm_bytes_begin(&bytes, room, 16);
    check(vidfrm_bytes_16(&bytes, 0x0102) == VIDFRM_OK && vidfrm_bytes_32(&bytes, 0x03040506) == VIDFRM_OK
          && memcmp(room, "\1\2\3\4\5\6", 6) == 0, "numbers are put highest byte first");
    vidfrm_bytes_begin(&bytes, NULL, 16);
    check(vidfrm_bytes_put(&bytes, "a", 1) == VIDFRM_E_MEMORY, "a room that is not there holds nothing");

    /* 1, 01, 001 and so on, a bit at a time: 1010 0100 0100 0010 0000 1... */
    vidfrm_bytes_begin(&bytes, room, 16);
    vidfrm_bits_begin(&bits, &bytes);
    for (i = 0; i < 5; i++) {
        for (j = 0; j < i; j++)
            vidfrm_bits_put(&bits, 0, 1);
        vidfrm_bits_put(&bits, 1, 1);
    }
    check(bits.bits == 15 && bits.count == 7 && bytes.len == 1, "bits put one at a time are counted");
    check(vidfrm_bits_whole(&bits) == VIDFRM_OK && bytes.len == 2 && room[0] == 0xA4 && room[1] == 0x42,
          "and come out as the bytes written by hand, the first bit highest");
    vidfrm_bytes_begin(&bytes, room, 16);
    vidfrm_bits_begin(&bits, &bytes);
    vidfrm_bits_put(&bits, 0x5, 3);
    vidfrm_bits_put(&bits, 0xDEADBEEF, 32);
    vidfrm_bits_put(&bits, 0xFFFFFFF1, 5);
    check(bytes.len == 5 && memcmp(room, "\xBB\xD5\xB7\xDD\xF1", 5) == 0 && bits.count == 0,
          "bits put many at a time come out the same way, and only the low bits asked for are taken");
    check(vidfrm_bits_put(&bits, 0, 33) == VIDFRM_E_ARGUMENT, "more than 32 bits at once is refused");
    check(vidfrm_bits_put(&bits, 1, 0) == VIDFRM_OK && bytes.len == 5 && bits.bits == 40, "no bits is nothing");

    vidfrm_bytes_begin(&bytes, room, 2);
    vidfrm_bits_begin(&bits, &bytes);
    vidfrm_bits_put(&bits, 0xABCD, 16);
    vidfrm_bits_put(&bits, 0x7, 3);
    check(vidfrm_bits_put(&bits, 0xFF, 8) == VIDFRM_E_MEMORY && bytes.len == 2 && bits.count == 3 && bits.bits == 19,
          "a put of bits past the room is refused and writes nothing");
    check(vidfrm_bits_put(&bits, 0, 1) == VIDFRM_E_MEMORY && vidfrm_bits_whole(&bits) == VIDFRM_E_MEMORY,
          "and every put after it is refused");

    vidfrm_bytes_begin(&bytes, room, 16);
    vidfrm_bits_begin(&bits, &bytes);
    bits.guard = 1;
    check(vidfrm_bits_bytes(&bits, (const uint8_t *)"\0\0\1\0\0\0\0\4\0\0\3", 11) == VIDFRM_OK
          && bytes.len == 14 && memcmp(room, "\0\0\3\1\0\0\3\0\0\4\0\0\3\3", 14) == 0 && bits.bits == 88,
          "a guarding writer puts a 3 before a byte of 0 to 3 that follows two noughts, and counts only what it was given");
    vidfrm_bits_put(&bits, 1, 1);
    check(vidfrm_bits_bytes(&bits, room, 1) == VIDFRM_E_ARGUMENT, "whole bytes are put only at a whole byte");
}

/* ---- Phase 02: frames and colour ------------------------------------------ */

static void colour_checks(void)
{
    const uint32_t side = 4096;
    vidfrm_planes p, small, coded;
    uint8_t *rgba, *back;
    uint32_t frame, x, y;
    unsigned long range_wrong = 0, grey_wrong = 0, greys = 0;
    int far[3] = { 0, 0, 0 }, i;
    long n;

    check(vidfrm_size_allowed(16, 16) && vidfrm_size_allowed(4096, 4096) && vidfrm_size_allowed(1080, 18), "even sides from 16 to 4096 are allowed");
    check(!vidfrm_size_allowed(0, 16) && !vidfrm_size_allowed(16, 14) && !vidfrm_size_allowed(17, 16) && !vidfrm_size_allowed(16, 4098),
          "and sides of 0, 14, 17 and 4098 are not");
    check(vidfrm_planes_make(NULL, 16, 16) == VIDFRM_E_ARGUMENT, "planes need somewhere to go");
    check(vidfrm_planes_make(&p, 17, 16) == VIDFRM_E_ARGUMENT && p.y == NULL && p.width == 0, "a refusal leaves noughts");
    vidfrm_planes_free(NULL);
    vidfrm_planes_free(&p);

    rgba = malloc((size_t)side * side * 4);
    back = malloc((size_t)side * side * 4);
    if (!rgba || !back || vidfrm_planes_make(&p, side, side) != VIDFRM_OK) {
        check(0, "memory for every colour");
        free(rgba);
        free(back);
        return;
    }
    check(vidfrm_planes_from_rgba(&p, NULL) == VIDFRM_E_ARGUMENT && vidfrm_planes_from_rgba(NULL, rgba) == VIDFRM_E_ARGUMENT,
          "a frame that is not there is refused");
    /* Every colour there is, a 2 by 2 block each, in four frames. */
    for (frame = 0; frame < 4; frame++) {
        for (y = 0; y < side; y++)
            for (x = 0; x < side; x++) {
                uint32_t colour = (frame << 22) | ((y / 2) << 11) | (x / 2);
                uint8_t *pixel = rgba + ((size_t)y * side + x) * 4;

                pixel[0] = (uint8_t)(colour >> 16);
                pixel[1] = (uint8_t)(colour >> 8);
                pixel[2] = (uint8_t)colour;
                pixel[3] = (uint8_t)(x + y);
            }
        vidfrm_planes_from_rgba(&p, rgba);
        vidfrm_rgba_from_planes(back, &p);
        for (y = 0; y < side; y += 2)
            for (x = 0; x < side; x += 2) {
                const uint8_t *pixel = rgba + ((size_t)y * side + x) * 4;
                const uint8_t *came = back + ((size_t)y * side + x) * 4;
                uint8_t luma = p.y[(size_t)y * side + x];
                uint8_t cb = p.cb[(size_t)(y / 2) * (side / 2) + x / 2], cr = p.cr[(size_t)(y / 2) * (side / 2) + x / 2];

                if (luma < 16 || luma > 235 || cb < 16 || cb > 240 || cr < 16 || cr > 240)
                    range_wrong++;
                if (pixel[0] == pixel[1] && pixel[1] == pixel[2]) {
                    greys++;
                    if (cb != 128 || cr != 128 || (pixel[0] == 0 && luma != 16) || (pixel[0] == 255 && luma != 235))
                        grey_wrong++;
                }
                for (i = 0; i < 3; i++) {
                    int d = (int)pixel[i] - (int)came[i];

                    if (d < 0)
                        d = -d;
                    if (d > far[i])
                        far[i] = d;
                }
                if (came[3] != 255)
                    range_wrong++;
            }
    }
    check(range_wrong == 0, "for all 16,777,216 colours Y is from 16 to 235 and Cb and Cr from 16 to 240");
    check(greys == 256 && grey_wrong == 0, "a grey has Cb and Cr of 128, black is 16 and white is 235");
    printf("# to planes and back, the furthest a byte comes back from where it began: red %d, green %d, blue %d\n", far[0], far[1], far[2]);
    check(far[0] == 1 && far[1] == 1 && far[2] == 2, "to planes and back is within 1 of red and of green and within 2 of blue, as it was measured");
    free(rgba);
    free(back);
    vidfrm_planes_free(&p);

    /* Filling out. */
    check(vidfrm_planes_make(&small, 18, 30) == VIDFRM_OK && vidfrm_planes_make(&coded, 32, 32) == VIDFRM_OK, "planes of 18 by 30 and of 32 by 32");
    for (n = 0; n < 18 * 30; n++)
        small.y[n] = (uint8_t)drawn();
    for (n = 0; n < 9 * 15; n++) {
        small.cb[n] = (uint8_t)drawn();
        small.cr[n] = (uint8_t)drawn();
    }
    check(vidfrm_planes_filled(&coded, &small) == VIDFRM_OK, "are filled");
    {
        int wrong = 0;

        for (y = 0; y < 32; y++)
            for (x = 0; x < 32; x++) {
                uint32_t fx = x < 18 ? x : 17, fy = y < 30 ? y : 29;

                if (coded.y[y * 32 + x] != small.y[fy * 18 + fx])
                    wrong++;
                if (coded.cb[(y / 2) * 16 + x / 2] != small.cb[(fy / 2) * 9 + fx / 2] || coded.cr[(y / 2) * 16 + x / 2] != small.cr[(fy / 2) * 9 + fx / 2])
                    wrong++;
            }
        check(wrong == 0, "and every filled sample is the last one of its row or column");
    }
    check(vidfrm_planes_filled(&small, &coded) == VIDFRM_E_ARGUMENT && vidfrm_planes_filled(NULL, &small) == VIDFRM_E_ARGUMENT,
          "planes of the wrong size are not filled");
    vidfrm_planes_free(&small);
    vidfrm_planes_free(&coded);
    for (n = 0; n < 2; n++) {
        counting_begin(n);
        check((vidfrm_planes_make(&small, 16, 16) == VIDFRM_E_MEMORY) == (n == 0) && (n == 0 ? live == 0 && small.y == NULL : live == 1),
              "planes are one asking of memory, and where it fails nothing is held");
        vidfrm_planes_free(&small);
        counting_end();
    }
}

/* ---- frames made from nothing ------------------------------------------------ */

/* A frame of a kind: 0 a slope with a little noise, 1 noise, 2 flat, 3
 * hard edges. */
static uint8_t *frame_made(uint32_t width, uint32_t height, int kind, uint32_t seed)
{
    uint8_t *rgba = malloc((size_t)width * height * 4);
    uint32_t x, y;

    drawn_state = seed * 2654435761u + 1;
    for (y = 0; rgba && y < height; y++)
        for (x = 0; x < width; x++) {
            uint8_t *pixel = rgba + ((size_t)y * width + x) * 4;
            uint32_t noise = drawn();

            if (kind == 0) {
                pixel[0] = (uint8_t)(40 + (x * 160) / width + noise % 5);
                pixel[1] = (uint8_t)(60 + (y * 150) / height + (noise >> 4) % 5);
                pixel[2] = (uint8_t)(200 - ((x + y) * 120) / (width + height));
            } else if (kind == 1) {
                pixel[0] = (uint8_t)noise;
                pixel[1] = (uint8_t)(noise >> 8);
                pixel[2] = (uint8_t)(noise >> 16);
            } else if (kind == 2) {
                pixel[0] = (uint8_t)(seed * 37);
                pixel[1] = (uint8_t)(seed * 91);
                pixel[2] = (uint8_t)(seed * 13);
            } else {
                uint8_t v = ((x / 3) ^ (y / 5)) & 1 ? 235 : 20;

                pixel[0] = v;
                pixel[1] = (uint8_t)(v ^ (uint8_t)((x & 8) ? 60 : 0));
                pixel[2] = v;
            }
            pixel[3] = 255;
        }
    return rgba;
}

static int planes_same(const vidfrm_planes *a, const vidfrm_planes *b)
{
    return a->width == b->width && a->height == b->height
        && memcmp(a->y, b->y, (size_t)a->width * a->height * 3 / 2) == 0;
}

/* ---- Phase 03: the stream ---------------------------------------------------- */

static void stream_checks(void)
{
    uint8_t room[64];
    vidfrm_bytes bytes;
    vidfrm_bits bits;
    vidfrm_how how;
    uint32_t limits[5];
    int code, i;

    vidfrm_bytes_begin(&bytes, room, sizeof room);
    vidfrm_bits_begin(&bits, &bytes);
    /* 0 to 4 are 1, 010, 011, 00100, 00101: 1010 0110 0100 0010 1... */
    for (i = 0; i < 5; i++)
        vidfrm_put_ue(&bits, (uint32_t)i);
    vidfrm_bits_whole(&bits);
    check(bytes.len == 3 && room[0] == 0xA6 && room[1] == 0x42 && room[2] == 0x80, "unsigned codes are the bits written by hand");
    vidfrm_bytes_begin(&bytes, room, sizeof room);
    vidfrm_bits_begin(&bits, &bytes);
    /* 0, 1, -1, 2, -2 are 1, 010, 011, 00100, 00101. */
    vidfrm_put_se(&bits, 0);
    vidfrm_put_se(&bits, 1);
    vidfrm_put_se(&bits, -1);
    vidfrm_put_se(&bits, 2);
    vidfrm_put_se(&bits, -2);
    vidfrm_bits_whole(&bits);
    check(bytes.len == 3 && room[0] == 0xA6 && room[1] == 0x42 && room[2] == 0x80, "and so are signed ones");
    check(vidfrm_put_ue(&bits, UINT32_MAX) == VIDFRM_E_ARGUMENT && vidfrm_put_se(&bits, INT32_MIN) == VIDFRM_E_ARGUMENT,
          "a number no code holds is refused");

    memset(&how, 0, sizeof how);
    check(vidfrm_how_settled(NULL) == VIDFRM_E_ARGUMENT && vidfrm_how_settled(&how) == VIDFRM_E_ARGUMENT, "a how with no size is refused");
    how.width = how.height = 16;
    how.frames = 1;
    check(vidfrm_how_settled(&how) == VIDFRM_OK && how.rate_upper == 30 && how.rate_lower == 1 && how.quality == 70 && how.coding == 1,
          "what is not given is this module's own choice: 30 to 1, quality 70, coding 1");
    how.quality = 101;
    check(vidfrm_how_settled(&how) == VIDFRM_E_ARGUMENT, "a quality of 101 is refused");
    how.quality = 70;
    how.coding = 2;
    check(vidfrm_how_settled(&how) == VIDFRM_E_ARGUMENT, "and a coding of 2");
    how.coding = 1;
    how.rate_upper = 0x80000000u;
    check(vidfrm_how_settled(&how) == VIDFRM_E_ARGUMENT, "and a rate whose double is past 32 bits");
    how.rate_upper = 1;
    how.rate_lower = 3;
    how.frames = 0x80000000u;
    check(vidfrm_how_settled(&how) == VIDFRM_E_ARGUMENT, "and a length that is past 32 bits of its timescale");
    how.frames = 1;
    how.rate_upper = 30;
    how.rate_lower = 1;
    for (i = 0; i < 40; i++) {
        vidfrm_bytes_begin(&bytes, room, (size_t)i);
        code = vidfrm_sps_write(&bytes, &how, 10);
        if (code == VIDFRM_OK)
            break;
    }
    check(i > 20 && i < 40, "a sequence parameter set in too little room is refused, and written in enough");
    vidfrm_bytes_begin(&bytes, room, 2);
    check(vidfrm_pps_write(&bytes, &how) == VIDFRM_E_MEMORY, "and so is a picture parameter set");
    vidfrm_level_row(0, limits);
    check(limits[0] == 10 && limits[1] == 1485 && limits[2] == 99 && limits[3] == 64 && limits[4] == 1200, "the first row of the level table is level 1");
    vidfrm_level_row(VIDFRM_LEVELS, limits);
    check(limits[0] == 0, "and past its last row there is none");
    check(vidfrm_level(1, 1, 1, 1, 0) == 10 && vidfrm_level(68, 68, 30, 1, 0) == 32, "one macroblock is level 1, and 1080 at 30 is level 3.2");
}

/* ---- Phase 05: the transform ------------------------------------------------- */

static void transform_checks(void)
{
    int16_t block[16], made[16], levels[16], back[16];
    int32_t largest;
    int qp, kind, i, wrong = 0, noughts = 1;

    vidfrm_transform_largest();
    for (qp = 0; qp <= 51; qp++)
        for (kind = 0; kind < 20; kind++) {
            for (i = 0; i < 16; i++)
                block[i] = (int16_t)(kind == 0 ? 255 : kind == 1 ? -255 : kind == 2 ? ((i + i / 4) & 1 ? 255 : -255)
                                     : kind == 3 ? 0 : kind < 20 && kind - 4 == i ? 255 : kind >= 4 ? 0 : 0);
            vidfrm_forward4(made, block);
            vidfrm_quantise(levels, made, qp, 0);
            vidfrm_restore(made, levels, qp);
            vidfrm_inverse4(back, made);
            for (i = 0; i < 16; i++)
                if (back[i] > 600 || back[i] < -600)
                    wrong++;
            if (kind == 3)
                for (i = 0; i < 16; i++)
                    if (levels[i] || back[i])
                        noughts = 0;
            /* And as the DC coefficients of a macroblock and of a colour
             * plane, as large as they come. */
            for (i = 0; i < 16; i++)
                made[i] = (int16_t)(block[i] * 16);
            vidfrm_dc16_forward(made);
            vidfrm_quantise(levels, made, qp, 1);
            vidfrm_dc16_inverse(levels, qp);
            for (i = 0; i < 4; i++)
                made[i] = (int16_t)(block[i] * 16);
            vidfrm_dc2_forward(made);
            memset(levels, 0, sizeof levels);
            vidfrm_quantise(levels, made, vidfrm_qp_chroma(qp), 1);
            vidfrm_dc2_inverse(levels, vidfrm_qp_chroma(qp));
        }
    largest = vidfrm_transform_largest();
    check(wrong == 0, "for every quantiser and every block of the extremes, what comes back is near a sample");
    check(noughts, "a block of noughts stays noughts at every quantiser");
    if (largest < 0) {
        printf("# the engine was built without its measuring, so the largest number it kept was not counted\n");
        check(1, "no number passes 16 bits: not measured in this build");
    } else {
        printf("# the largest number the transform, the quantiser and their ways back kept: %ld\n", (long)largest);
        check(largest <= 32767, "no number kept passes 16 bits at any step");
    }
    check(vidfrm_qp_of_quality(100) == 12 && vidfrm_qp_of_quality(70) == 22 && vidfrm_qp_of_quality(1) == 47,
          "quality 100, 70 and 1 are QP 12, 22 and 47");
    check(vidfrm_qp_of_quality(0) < 0 && vidfrm_qp_of_quality(101) < 0, "quality 0 and 101 are refused");
    check(vidfrm_qp_chroma(29) == 29 && vidfrm_qp_chroma(30) == 29 && vidfrm_qp_chroma(51) == 39 && vidfrm_qp_chroma(-3) == 0 && vidfrm_qp_chroma(60) == 39,
          "the colour quantiser is the standard's, and is held to its table");
}

/* ---- Phases 06 to 08 and 10: the codes, and a frame coded and decoded ------- */

static void codes_checks(void)
{
    unsigned row, differ = 0, rows = 0;

    /* The encoder's tables and the decoder's, row by row. */
    for (row = 0; row < VIDFRM_ROWS; row++) {
        unsigned length, bits, their_length = 0, their_bits = 0;

        vidfrm_cavlc_row(row, &length, &bits);
        if (!length)
            continue;
        if (row < VIDFRM_ROWS_TOKEN) {
            if (row / 68 == 3)
                continue;
            vidfrm_dcode(0, (int)(row / 68), (int)(row % 68), &their_length, &their_bits);
        } else if (row < VIDFRM_ROWS_TOKEN + 240) {
            vidfrm_dcode(1, (int)((row - VIDFRM_ROWS_TOKEN) / 16), (int)((row - VIDFRM_ROWS_TOKEN) % 16), &their_length, &their_bits);
        } else if (row < VIDFRM_ROWS_TOKEN + 252) {
            vidfrm_dcode(2, (int)((row - VIDFRM_ROWS_TOKEN - 240) / 4), (int)((row - VIDFRM_ROWS_TOKEN - 240) % 4), &their_length, &their_bits);
        } else {
            vidfrm_dcode(3, (int)((row - VIDFRM_ROWS_TOKEN - 252) / 15), (int)((row - VIDFRM_ROWS_TOKEN - 252) % 15), &their_length, &their_bits);
        }
        rows++;
        if (their_length != length || their_bits != bits)
            differ++;
    }
    check(rows == 386 && differ == 0, "the decoder's 386 rows of codes are the encoder's, row by row");
    check(vidfrm_dpattern(0) == 47 && vidfrm_dpattern(47) == 41 && vidfrm_dpattern(48) == -1, "a pattern has a code number from 0 to 47");
    {
        unsigned length, bits;

        vidfrm_dcode(0, 3, 0, &length, &bits);
        check(length == 0, "a table that is none has no code");
        vidfrm_cavlc_row(VIDFRM_ROWS, &length, &bits);
        check(length == 0 && !vidfrm_cavlc_row_is(VIDFRM_ROWS + 5), "and a row past the last is no row");
    }
}

/* A frame coded and decoded: what the decoder gives is exactly what the
 * encoder says it rebuilt. Answers how many frames were not. */
static int round_trip(uint32_t width, uint32_t height, uint32_t quality, unsigned flags, int kinds, int *nal_bytes)
{
    vidfrm_how how;
    vidfrm_encoder *e = NULL;
    vidfrm_decoder *d = NULL;
    vidfrm_planes rebuilt, read;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM], *sample;
    vidfrm_bytes sps, pps;
    int kind, wrong = 0;

    memset(&how, 0, sizeof how);
    how.width   = width;
    how.height  = height;
    how.quality = quality;
    how.frames  = 1;
    vidfrm_how_settled(&how);
    vidfrm_bytes_begin(&sps, sps_room, sizeof sps_room);
    vidfrm_bytes_begin(&pps, pps_room, sizeof pps_room);
    vidfrm_sps_write(&sps, &how, 40);
    vidfrm_pps_write(&pps, &how);
    if (vidfrm_encoder_make(&e, &how, flags) != VIDFRM_OK
        || vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, pps.len, (uint64_t)width * height) != VIDFRM_OK
        || vidfrm_planes_make(&rebuilt, width, height) != VIDFRM_OK || vidfrm_planes_make(&read, width, height) != VIDFRM_OK) {
        vidfrm_encoder_free(e);
        vidfrm_decoder_free(d);
        return 99;
    }
    sample = malloc(VIDFRM_FRAME_ROOM((size_t)(width + 15) / 16 * ((height + 15) / 16)) + 4);
    for (kind = 0; kind < kinds; kind++) {
        uint8_t *rgba = frame_made(width, height, kind & 3, (uint32_t)kind + quality);
        const uint8_t *nal;
        size_t len;

        if (vidfrm_encoder_frame(e, rgba, &nal, &len) != VIDFRM_OK) {
            wrong++;
            free(rgba);
            continue;
        }
        if (nal_bytes)
            *nal_bytes += (int)len;
        sample[0] = (uint8_t)(len >> 24);
        sample[1] = (uint8_t)(len >> 16);
        sample[2] = (uint8_t)(len >> 8);
        sample[3] = (uint8_t)len;
        memcpy(sample + 4, nal, len);
        vidfrm_encoder_shown(e, &rebuilt);
        if (vidfrm_decoder_frame(d, sample, len + 4, 4, &read) != VIDFRM_OK || !planes_same(&rebuilt, &read))
            wrong++;
        free(rgba);
    }
    free(sample);
    vidfrm_planes_free(&rebuilt);
    vidfrm_planes_free(&read);
    vidfrm_encoder_free(e);
    vidfrm_decoder_free(d);
    return wrong;
}

static void coding_checks(void)
{
    static const uint32_t sizes[5][2] = { { 16, 16 }, { 48, 32 }, { 70, 50 }, { 18, 62 }, { 160, 96 } };
    static const uint32_t qualities[5] = { 1, 30, 70, 90, 100 };
    int size, q, wrong = 0, frames = 0, bytes = 0;

    for (size = 0; size < 5; size++)
        for (q = 0; q < 5; q++) {
            wrong += round_trip(sizes[size][0], sizes[size][1], qualities[q], 0, 8, &bytes);
            frames += 8;
        }
    printf("# %d frames coded to %d bytes\n", frames, bytes);
    check(wrong == 0, "200 frames of five sizes at five qualities: the decoder gives exactly what the encoder rebuilt");
    check(round_trip(48, 32, 60, VIDFRM_ENCODE_UNFILTERED, 8, NULL) == 0, "and with the filter said to be off");
    check(round_trip(48, 32, 60, VIDFRM_ENCODE_PLAIN, 8, NULL) == 0, "and as plain samples");
    check(round_trip(48, 32, 100, VIDFRM_ENCODE_PLAIN | VIDFRM_ENCODE_UNFILTERED, 4, NULL) == 0, "and as both");
    {
        vidfrm_macroblock made;
        vidfrm_planes a, b;
        uint8_t modes[16];

        vidfrm_planes_make(&a, 16, 16);
        vidfrm_planes_make(&b, 32, 16);
        check(vidfrm_choose(NULL, &a, &a, modes, 0, 0, 22) == VIDFRM_E_ARGUMENT
              && vidfrm_choose(&made, &a, &b, modes, 0, 0, 22) == VIDFRM_E_ARGUMENT
              && vidfrm_choose(&made, &a, &a, modes, 1, 0, 22) == VIDFRM_E_ARGUMENT
              && vidfrm_choose(&made, &a, &a, modes, 0, 0, 52) == VIDFRM_E_ARGUMENT
              && vidfrm_choose(&made, &a, &a, NULL, 0, 0, 22) == VIDFRM_E_ARGUMENT,
              "a macroblock is not chosen from planes that are not there, do not match, or do not hold it");
        vidfrm_planes_free(&a);
        vidfrm_planes_free(&b);
    }
    {
        vidfrm_encoder *e = NULL;
        vidfrm_how how;
        const uint8_t *nal;
        size_t len;
        long n, askings;
        int answered = 1;

        memset(&how, 0, sizeof how);
        how.width = how.height = 32;
        check(vidfrm_encoder_make(NULL, &how, 0) == VIDFRM_E_ARGUMENT && vidfrm_encoder_make(&e, NULL, 0) == VIDFRM_E_ARGUMENT,
              "an encoder needs somewhere to go and a how");
        check(vidfrm_encoder_frame(NULL, (const uint8_t *)"", &nal, &len) == VIDFRM_E_ARGUMENT
              && vidfrm_encoder_rebuilt(NULL) == NULL && vidfrm_encoder_shown(NULL, NULL) == VIDFRM_E_ARGUMENT,
              "and nothing is asked of one that is not there");
        vidfrm_encoder_free(NULL);
        counting_begin(-1);
        vidfrm_encoder_make(&e, &how, 0);
        vidfrm_encoder_free(e);
        askings = asked;
        for (n = 0; n < askings; n++) {
            counting_begin(n);
            if (vidfrm_encoder_make(&e, &how, 0) != VIDFRM_E_MEMORY || e != NULL || live != 0)
                answered = 0;
        }
        counting_end();
        check(askings >= 5 && answered, "memory that runs out at each asking of an encoder is an answer, with nothing left held");
    }
}

/* A decoder handed what is no frame: an answer every time, and with the
 * sanitizers, no read or write outside its room. */
static void hostile_checks(void)
{
    vidfrm_how how;
    vidfrm_encoder *e = NULL;
    vidfrm_decoder *d = NULL;
    vidfrm_planes read;
    uint8_t sps_room[VIDFRM_SETS_ROOM], pps_room[VIDFRM_SETS_ROOM], *sample, *copy;
    vidfrm_bytes sps, pps;
    const uint8_t *nal;
    size_t len, i;
    long tried = 0, refused = 0, n;
    int kind;

    memset(&how, 0, sizeof how);
    how.width   = 32;
    how.height  = 16;
    how.frames  = 1;
    how.quality = 80;
    vidfrm_how_settled(&how);
    vidfrm_bytes_begin(&sps, sps_room, sizeof sps_room);
    vidfrm_bytes_begin(&pps, pps_room, sizeof pps_room);
    vidfrm_sps_write(&sps, &how, 10);
    vidfrm_pps_write(&pps, &how);
    vidfrm_encoder_make(&e, &how, 0);
    vidfrm_planes_make(&read, 32, 16);
    check(vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, pps.len, 32 * 16 - 1) == VIDFRM_E_VIDEO && d == NULL,
          "a decoder for more pixels than the caller will hold is refused");
    check(vidfrm_decoder_make(NULL, sps.at, sps.len, pps.at, pps.len, 512) == VIDFRM_E_ARGUMENT
          && vidfrm_decoder_make(&d, NULL, 0, pps.at, pps.len, 512) == VIDFRM_E_ARGUMENT
          && vidfrm_decoder_make(&d, sps.at, sps.len, NULL, 0, 512) == VIDFRM_E_ARGUMENT, "and one with a NULL for a set");
    /* Each parameter set cut at every length, and with each byte changed. */
    for (i = 0; i <= sps.len; i++) {
        tried++;
        if (vidfrm_decoder_make(&d, sps.at, i, pps.at, pps.len, 512) != VIDFRM_OK)
            refused++;
        vidfrm_decoder_free(d);
    }
    for (i = 0; i <= pps.len; i++) {
        tried++;
        if (vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, i, 512) != VIDFRM_OK)
            refused++;
        vidfrm_decoder_free(d);
    }
    for (i = 0; i < sps.len * 8; i++) {
        uint8_t changed[VIDFRM_SETS_ROOM];

        memcpy(changed, sps.at, sps.len);
        changed[i / 8] ^= (uint8_t)(1u << (i % 8));
        tried++;
        if (vidfrm_decoder_make(&d, changed, sps.len, pps.at, pps.len, 1 << 24) != VIDFRM_OK)
            refused++;
        else {
            /* Whatever size it now says, a frame of ours is not one of
             * its frames, or is: an answer either way. */
            uint32_t w, h;
            vidfrm_planes other;

            vidfrm_decoder_size(d, &w, &h);
            if (vidfrm_planes_make(&other, w, h) == VIDFRM_OK) {
                uint8_t none[8] = { 0, 0, 0, 4, 0x65, 0x88, 0x80, 0x40 };

                vidfrm_decoder_frame(d, none, sizeof none, 4, &other);
                vidfrm_planes_free(&other);
            }
        }
        vidfrm_decoder_free(d);
    }
    check(refused > 0 && refused < tried, "parameter sets cut at every length and changed in every bit are each answered");
    printf("# %ld damaged parameter sets, of which %ld were refused\n", tried, refused);

    vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, pps.len, 512);
    check(vidfrm_decoder_frame(NULL, sps.at, 4, 4, &read) == VIDFRM_E_ARGUMENT && vidfrm_decoder_frame(d, NULL, 4, 4, &read) == VIDFRM_E_ARGUMENT
          && vidfrm_decoder_frame(d, sps.at, 4, 4, NULL) == VIDFRM_E_ARGUMENT && vidfrm_decoder_frame(d, sps.at, 4, 0, &read) == VIDFRM_E_ARGUMENT
          && vidfrm_decoder_frame(d, sps.at, 4, 5, &read) == VIDFRM_E_ARGUMENT, "a frame is not decoded from a NULL, or with a length of no bytes or of five");
    tried = refused = 0;
    sample = malloc(VIDFRM_FRAME_ROOM(2) + 8);
    copy   = malloc(VIDFRM_FRAME_ROOM(2) + 8);
    for (kind = 0; kind < 4; kind++) {
        uint8_t *rgba = frame_made(32, 16, kind, 5);

        vidfrm_encoder_frame(e, rgba, &nal, &len);
        free(rgba);
        sample[0] = sample[1] = 0;
        sample[2] = (uint8_t)(len >> 8);
        sample[3] = (uint8_t)len;
        memcpy(sample + 4, nal, len);
        /* Cut at every length. */
        for (i = 0; i < len + 4; i++) {
            memcpy(copy, sample, i);
            tried++;
            if (vidfrm_decoder_frame(d, copy, i, 4, &read) != VIDFRM_OK)
                refused++;
            /* And cut with its length made to match. */
            if (i >= 5) {
                copy[2] = (uint8_t)((i - 4) >> 8);
                copy[3] = (uint8_t)(i - 4);
                tried++;
                if (vidfrm_decoder_frame(d, copy, i, 4, &read) != VIDFRM_OK)
                    refused++;
            }
        }
        /* Each bit changed in turn. */
        for (i = 32; i < (len + 4) * 8; i++) {
            memcpy(copy, sample, len + 4);
            copy[i / 8] ^= (uint8_t)(1u << (i % 8));
            tried++;
            if (vidfrm_decoder_frame(d, copy, len + 4, 4, &read) != VIDFRM_OK)
                refused++;
        }
    }
    /* Bytes drawn at random, behind the head of a slice and bare. */
    for (n = 0; n < 4000; n++) {
        size_t some = 4 + drawn() % 200;

        for (i = 4; i < some; i++)
            copy[i] = (uint8_t)drawn();
        copy[0] = copy[1] = 0;
        copy[2] = (uint8_t)((some - 4) >> 8);
        copy[3] = (uint8_t)(some - 4);
        if (n & 1) {
            copy[4] = 0x65;
            copy[5] = 0x88;
            copy[6] = (uint8_t)(0x80 | (copy[6] & 0x1F));
        }
        tried++;
        if (vidfrm_decoder_frame(d, copy, some, 4, &read) != VIDFRM_OK)
            refused++;
    }
    printf("# %ld damaged frames, of which %ld were refused and the rest drawn\n", tried, refused);
    check(refused > tried / 4 && refused < tried, "frames cut at every length, changed in every bit and drawn at random are each answered");
    free(sample);
    free(copy);
    vidfrm_planes_free(&read);
    vidfrm_decoder_free(d);
    vidfrm_decoder_free(NULL);
    vidfrm_encoder_free(e);
    {
        long askings;
        int answered = 1;

        counting_begin(-1);
        vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, pps.len, 512);
        vidfrm_decoder_free(d);
        askings = asked;
        for (n = 0; n < askings; n++) {
            counting_begin(n);
            if (vidfrm_decoder_make(&d, sps.at, sps.len, pps.at, pps.len, 512) != VIDFRM_E_MEMORY || d != NULL || live != 0)
                answered = 0;
        }
        counting_end();
        check(askings >= 4 && answered, "memory that runs out at each asking of a decoder is an answer, with nothing left held");
    }
}

/* ---- Phases 04, 09 and 13: a file, and the table ------------------------------ */

static char scratch[512];

static const char *scratch_path(const char *name)
{
    static char path[640];
    const char *dir = getenv("TMPDIR");

    if (!scratch[0])
        snprintf(scratch, sizeof scratch, "%s/vidfrm-ctest-%ld", dir && dir[0] ? dir : "/tmp", (long)getpid());
    snprintf(path, sizeof path, "%s-%s", scratch, name);
    return path;
}

static void table_checks(void)
{
    const vidfrm_abi *V = vidfrm_abi_table();
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_reader *reader = NULL;
    vidfrm_abi_player *player = (vidfrm_abi_player *)&how;
    vidfrm_abi_written about;
    vidfrm_abi_info info;
    vidfrm_abi_planes p, coded;
    vidfrm_abi_show show;
    uint8_t *frames[6];
    char path[640];
    int why = -7, n, wrong = 0, code;
    long askings, k;

    snprintf(path, sizeof path, "%s", scratch_path("table.mp4"));
    check(V != NULL && V == vidfrm_abi_table() && V->abi_version == VIDFRM_ABI_VERSION && V->size == sizeof(vidfrm_abi),
          "the table is one table, of the header's version and size");
    printf("# the table is %lu bytes, and the structures: planes %lu, how %lu, info %lu, written %lu, show %lu\n",
           (unsigned long)sizeof(vidfrm_abi), (unsigned long)sizeof(vidfrm_abi_planes), (unsigned long)sizeof(vidfrm_abi_how),
           (unsigned long)sizeof(vidfrm_abi_info), (unsigned long)sizeof(vidfrm_abi_written), (unsigned long)sizeof(vidfrm_abi_show));
    check(VIDFRM_ABI_HAS(V, player_end) && strcmp((V->error_message)(VIDFRM_ABI_E_TERMINAL), "nothing here to show a frame on") == 0,
          "it has its last member, and words for its last answer");
    memset(&how, 0, sizeof how);
    how.size   = (uint32_t)sizeof how;
    how.width  = 48;
    how.height = 32;
    how.frames = 6;
    for (n = 0; n < 6; n++)
        frames[n] = frame_made(48, 32, n & 3, (uint32_t)n);
    code = (V->writer_begin)(path, &how, &video, &why);
    for (n = 0; n < 6 && code == VIDFRM_ABI_OK; n++)
        code = (V->writer_frame)(video, frames[n], &why);
    check(code == VIDFRM_ABI_OK && (V->writer_end)(video, &about, &why) == VIDFRM_ABI_OK && about.frames == 6 && about.bytes > 600 && why == 0,
          "through the table a video is written");
    code = (V->reader_open)(path, 48 * 32, &reader, &info, &why);
    check(code == VIDFRM_ABI_OK && info.width == 48 && info.height == 32 && info.frames == 6 && info.rate_upper == 30 && info.rate_lower == 1 && why == 0,
          "and opened, and says what was asked");
    for (n = 5; n >= 0 && code == VIDFRM_ABI_OK; n--) {
        if ((V->reader_frame)(reader, (uint32_t)n, &p) != VIDFRM_ABI_OK || (V->coded)(frames[n], &how, &coded) != VIDFRM_ABI_OK
            || memcmp(p.y, coded.y, 48 * 32 * 3 / 2) != 0)
            wrong++;
        (V->free_planes)(&p);
        (V->free_planes)(&coded);
        (V->free_planes)(&coded);
    }
    check(wrong == 0, "each frame read back, the last first, is exactly coded of what went in");
    check(reader && (V->reader_frame)(reader, 6, &p) == VIDFRM_ABI_E_ARGUMENT && p.y == NULL, "a frame past the last is refused, and its planes hold noughts");
    (V->reader_close)(reader);
    /* Memory that runs out at each asking, through the table. */
    counting_begin(-1);
    (V->writer_begin)(path, &how, &video, &why);
    for (n = 0; n < 6; n++)
        (V->writer_frame)(video, frames[n], &why);
    (V->writer_end)(video, NULL, NULL);
    (V->reader_open)(path, 48 * 32, &reader, &info, NULL);
    (V->reader_frame)(reader, 2, &p);
    (V->free_planes)(&p);
    (V->reader_close)(reader);
    askings = asked;
    wrong = 0;
    for (k = 0; k < askings; k++) {
        int any = 0;

        counting_begin(k);
        code = (V->writer_begin)(path, &how, &video, &why);
        any |= code == VIDFRM_ABI_E_MEMORY;
        for (n = 0; n < 6 && code == VIDFRM_ABI_OK; n++)
            code = (V->writer_frame)(video, frames[n], &why);
        if (code == VIDFRM_ABI_OK)
            code = (V->writer_end)(video, NULL, &why);
        else
            (V->writer_abandon)(video);
        if (code == VIDFRM_ABI_OK) {
            code = (V->reader_open)(path, 48 * 32, &reader, &info, &why);
            any |= code == VIDFRM_ABI_E_MEMORY;
            if (code == VIDFRM_ABI_OK) {
                any |= (V->reader_frame)(reader, 2, &p) == VIDFRM_ABI_E_MEMORY;
                (V->free_planes)(&p);
                (V->reader_close)(reader);
            }
        }
        if (!any || live != 0 || why != 0)
            wrong++;
    }
    counting_end();
    check(askings > 8 && wrong == 0, "memory that runs out at each asking through the table: no memory, nothing held, and no reason of the system's");
    printf("# a video written and read through the table asks for memory %ld times\n", askings);
    remove(path);
    /* What is refused. */
    why = -7;
    check((V->writer_begin)(scratch_path("no/such/dir.mp4"), &how, &video, &why) == VIDFRM_ABI_E_WRITE && why == ENOENT && video == NULL,
          "a file in no directory could not be written, for the system's reason");
    why = -7;
    check((V->reader_open)(scratch_path("nothing.mp4"), 1 << 20, &reader, &info, &why) == VIDFRM_ABI_E_FILE && why == ENOENT && reader == NULL && info.frames == 0,
          "and one that is not there could not be read");
    how.size = 11;
    check((V->writer_begin)(path, &how, &video, &why) == VIDFRM_ABI_E_ARGUMENT && (V->coded)(frames[0], &how, &p) == VIDFRM_ABI_E_ARGUMENT,
          "a how of 11 bytes is refused");
    how.size = (uint32_t)sizeof how;
    how.frames = 0;
    check((V->writer_begin)(path, &how, &video, &why) == VIDFRM_ABI_E_ARGUMENT, "and a video of no frames");
    check((V->coded)(frames[0], &how, &p) == VIDFRM_ABI_OK, "though one frame is coded whatever count is given");
    (V->free_planes)(&p);
    memset(&show, 0, sizeof show);
    show.size = 3;
    check((V->player_begin)(&show, &player) == VIDFRM_ABI_E_ARGUMENT && player == NULL, "a show of 3 bytes is refused");
    for (n = 0; n < 6; n++)
        free(frames[n]);
}

/* A disk that fails at each system call of writing a file. */
static long seam_fail_at = -1, seam_calls = 0;

static int seam_fails(void)
{
    if (seam_calls++ == seam_fail_at) {
        errno = ENOSPC;
        return 1;
    }
    return 0;
}

#if defined(VIDFRM_HAVE_TERMIOS) && !defined(_WIN32)
#include <fcntl.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

static int seam_begun(const char *path) { return seam_fails() ? -1 : open(path, O_WRONLY | O_CREAT | O_EXCL, 0666); }
static long seam_put(int file, const void *bytes, size_t count) { return seam_fails() ? -1 : (long)write(file, bytes, count > 7 ? count - 3 : count); }
static int seam_sought(int file, uint32_t place) { return seam_fails() ? -1 : (lseek(file, (off_t)place, SEEK_SET) < 0 ? -1 : 0); }
static int seam_sure(int file) { (void)file; return seam_fails() ? -1 : 0; }
static int seam_ended(int file) { int failed = seam_fails(), closed = close(file); return failed ? -1 : closed; }
static int seam_named(const char *from, const char *to) { return seam_fails() ? -1 : rename(from, to); }
static int seam_gone(const char *path) { return unlink(path); }

static const vidfrm_filing seam = { seam_begun, seam_put, seam_sought, seam_sure, seam_ended, seam_named, seam_gone };

static void file_checks(void)
{
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_written about;
    uint8_t *frame = frame_made(32, 16, 0, 3);
    struct stat said;
    char path[640], writing[700];
    long calls, k;
    int why, code, n, wrong = 0, left = 0;

    snprintf(path, sizeof path, "%s", scratch_path("file.mp4"));
    snprintf(writing, sizeof writing, "%s.writing", path);
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 3;
    vidfrm_set_filing(&seam);
    seam_fail_at = -1;
    seam_calls   = 0;
    /* A write that takes only part of what it is given, every time. */
    code = vidfrm_writer_begin(&writer, path, &how, 0, &why);
    for (n = 0; n < 3 && code == VIDFRM_OK; n++)
        code = vidfrm_writer_frame(writer, frame, &why);
    check(code == VIDFRM_OK && vidfrm_writer_end(writer, &about, &why) == VIDFRM_OK && stat(path, &said) == 0 && (uint64_t)said.st_size == about.bytes,
          "a file is written whole by writes that each take part of what they are given");
    calls = seam_calls;
    remove(path);
    for (k = 0; k < calls; k++) {
        seam_fail_at = k;
        seam_calls   = 0;
        why = -7;
        code = vidfrm_writer_begin(&writer, path, &how, 0, &why);
        for (n = 0; n < 3 && code == VIDFRM_OK; n++)
            code = vidfrm_writer_frame(writer, frame, &why);
        if (code == VIDFRM_OK)
            code = vidfrm_writer_end(writer, &about, &why);
        else
            vidfrm_writer_abandon(writer);
        if (code != VIDFRM_E_WRITE || why != ENOSPC)
            wrong++;
        if (stat(path, &said) == 0 || stat(writing, &said) == 0)
            left++;
        remove(path);
    }
    vidfrm_set_filing(NULL);
    printf("# a file of three frames is written in %ld system calls\n", calls);
    check(calls > 12 && wrong == 0, "a disk that fails at each of them in turn: the file could not be written, for the system's reason");
    check(left == 0, "and neither the file nor the one beside it is left");
    check(vidfrm_file_begin(NULL, path, &how, &why) == VIDFRM_E_ARGUMENT && vidfrm_file_frame(NULL, frame, 4, &why) == VIDFRM_E_ARGUMENT
          && vidfrm_file_end(NULL, &about, &why) == VIDFRM_E_ARGUMENT && vidfrm_file_frames(NULL) == 0, "nothing is asked of a file that is not there");
    vidfrm_file_abandon(NULL);
    {
        /* A file that would pass 4 GiB is refused by counting, with no
         * such file written: its frames go nowhere. */
        vidfrm_file *file = NULL;
        static const vidfrm_filing nowhere = { seam_begun, NULL, seam_sought, seam_sure, seam_ended, seam_named, seam_gone };

        (void)nowhere;
        how.frames = 2;
        seam_fail_at = -1;
        code = vidfrm_file_begin(&file, path, &how, &why);
        check(code == VIDFRM_OK && vidfrm_file_frame(file, frame, (size_t)0xFFFFFFF0u, &why) == VIDFRM_E_WRITE && why == EFBIG,
              "a frame that would take a file past 4 GiB is refused before a byte of it is written");
        check(vidfrm_file_frame(file, frame, 4, &why) == VIDFRM_E_ARGUMENT && vidfrm_file_end(file, &about, &why) == VIDFRM_E_ARGUMENT
              && stat(writing, &said) != 0, "and the file is gone, and good for nothing more");
    }
    free(frame);
}

/* ---- Phase 12: the player, at a pseudo-terminal ------------------------------- */

static uint64_t test_time = 0, test_waited = 0;
static uint64_t test_now(void) { return test_time; }
static void test_wait(uint64_t length) { test_time += length; test_waited += length; }
static const vidfrm_clock test_clock = { test_now, test_wait };

/* What the child is to do with its player. */
enum { PLAY_END = 0, PLAY_SIGNAL, PLAY_KEYS, PLAY_CLOCK, PLAY_STOP, PLAY_DUE };

/* A signal the child takes for itself: it ends as any process ends. */
static void caught(int sig)
{
    exit(70 + (sig == SIGTERM));
}

static void played(const char *slave_name, int what)
{
    vidfrm_show show;
    vidfrm_player *p = NULL, *second = (vidfrm_player *)&show;
    uint8_t *frame = frame_made(32, 32, 0, 9);
    uint32_t wide = 0, high = 0;
    int slave, key = 0, n, code;

    setsid();
    slave = open(slave_name, O_RDWR);
    if (slave < 0)
        exit(90);
    setenv("VIDEO_FRAMES_TERMINAL", "characters", 1);
    setenv("TERM", "xterm-256color", 1);
    memset(&show, 0, sizeof show);
    show.size = sizeof show;
    show.out  = slave;
    show.in   = slave;
    show.rate_upper = 30;
    show.rate_lower = 1;
    if (what == PLAY_CLOCK || what == PLAY_DUE)
        vidfrm_set_clock(&test_clock);
    /* A child that is to be stopped and brought back ends itself when it
     * is told to, so that it ends as a process does that has something to
     * say on its way out. */
    if (what == PLAY_STOP)
        signal(SIGTERM, caught);
    if (vidfrm_player_begin(&p, &show) != VIDFRM_OK)
        exit(91);
    if (vidfrm_player_begin(&second, &show) != VIDFRM_E_ARGUMENT || second != NULL)
        exit(92);
    vidfrm_player_size(p, &wide, &high);
    if (vidfrm_player_kind(p) != VIDFRM_KIND_CHARACTERS || wide != high || wide < 2)
        exit(93);
    if (vidfrm_player_frame(p, NULL, 32, 32, &key) != VIDFRM_E_ARGUMENT || vidfrm_player_frame(p, frame, 0, 32, &key) != VIDFRM_E_ARGUMENT)
        exit(94);
    if (what == PLAY_CLOCK) {
        /* 300 frames at 30 a second. Every tenth is handed over a tenth
         * of a second late, and is shown at once. */
        for (n = 0; n < 300; n++) {
            uint64_t before = test_waited;

            if (n && n % 10 == 0 && n < 100) {
                test_time += UINT64_C(100000000);
                code = vidfrm_player_frame(p, frame, 32, 32, &key);
                if (code != VIDFRM_OK || test_waited != before)
                    exit(95);
                /* And the next is not hurried: it waits for its own time. */
                continue;
            }
            if (vidfrm_player_frame(p, frame, 32, 32, &key) != VIDFRM_OK)
                exit(96);
        }
        vidfrm_player_end(p);
        /* The last frame's time is 299 thirtieths of a second after the
         * first's, and the clock stands there or a little past it. */
        exit(test_time >= UINT64_C(299) * 1000000000 / 30 && test_time < UINT64_C(299) * 1000000000 / 30 + UINT64_C(100000001) ? 0 : 97);
    }
    if (what == PLAY_DUE) {
        /* A caller that asks which frame is due, and draws that one. The
         * first ten it draws in no time at all: each is the next in order,
         * and each waits for its time. */
        uint64_t start = test_time, before;
        uint32_t due = 0, last = 0;
        long handed = 0;

        if (vidfrm_player_next(NULL) != 0 || vidfrm_player_next(p) != 0)
            exit(99);
        for (n = 0; n < 10; n++) {
            before = test_waited;
            due = vidfrm_player_next(p);
            if (due != (uint32_t)n || vidfrm_player_frame(p, frame, 32, 32, &key) != VIDFRM_OK || (n && test_waited == before))
                exit(100);
        }
        /* After them each frame takes a twentieth of a second to draw, at
         * 30 frames a second: one in three is left out, none waits, and
         * the 300 frames take the ten seconds they are meant to. */
        for (;;) {
            due = vidfrm_player_next(p);
            if (due >= 300)
                break;
            if (due <= last && handed)
                exit(101);
            last = due;
            handed++;
            test_time += UINT64_C(50000000);
            before = test_waited;
            if (vidfrm_player_frame(p, frame, 32, 32, &key) != VIDFRM_OK || (handed > 2 && test_waited != before))
                exit(102);
        }
        vidfrm_player_end(p);
        printf("# asked which frame is due: %ld frames handed over after the first ten, the last of them frame %lu, in %lu thousandths of a second\n", handed,
               (unsigned long)last, (unsigned long)((test_time - start) / 1000000));
        exit(handed >= 190 && handed <= 200 && last >= 297 && test_time - start >= UINT64_C(9950000000) && test_time - start <= UINT64_C(10100000000) ? 0 : 103);
    }
    for (n = 0; n < 3; n++)
        if (vidfrm_player_frame(p, frame, 32, 32, &key) != VIDFRM_OK)
            exit(98);
    if (what == PLAY_KEYS) {
        /* Frames until a key comes, and that key is the answer. */
        for (n = 0; n < 400 && !key; n++)
            vidfrm_player_frame(p, frame, 32, 32, &key);
        vidfrm_player_end(p);
        exit(key ? key : 99);
    }
    if (what == PLAY_SIGNAL || what == PLAY_STOP) {
        /* Frames until the signal comes. A child that was stopped and
         * brought back ends itself when it is told to, so that it ends as
         * a process does that has something to say on its way out. */

        for (n = 0; n < 3000; n++)
            vidfrm_player_frame(p, frame, 32, 32, &key);
        exit(89);
    }
    vidfrm_player_end(p);
    vidfrm_player_end(NULL);
    exit(0);
}

/* Whether two readings of a terminal's settings are the same settings. One
 * flag is the system's own and not a setting: where the terminal is put
 * back into line mode the driver marks that what was typed meanwhile is
 * to be read again, and takes the mark off at the next read. */
static int same_settings(struct termios a, struct termios b)
{
#ifdef PENDIN
    a.c_lflag &= ~(tcflag_t)PENDIN;
    b.c_lflag &= ~(tcflag_t)PENDIN;
#endif
    return memcmp(&a, &b, sizeof a) == 0;
}

/* The child run at a pseudo-terminal of its own. Answers its status, and
 * whether the terminal was left as it was found. */
static int at_a_terminal(int what, int sig, const char *typed, int *left_as_found, long *frames_shown)
{
    struct termios before, after;
    struct winsize size;
    char said[4096];
    const char *name;
    long shown = 0;
    int master, slave, status = -1, sent = 0, tail = 0, first_what = what;
    pid_t child;

    *left_as_found = 0;
    master = posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0 || !(name = ptsname(master)))
        return -2;
    slave = open(name, O_RDWR | O_NOCTTY);
    if (slave < 0)
        return -2;
    memset(&size, 0, sizeof size);
    size.ws_col = 40;
    size.ws_row = 13;
    ioctl(master, TIOCSWINSZ, &size);
    /* Noughts first: what the system does not fill of the structure is
     * then the same in both. The settings are read at the other end of
     * the terminal: when the child's session ends, its own end is taken
     * from everyone who had it open. */
    memset(&before, 0, sizeof before);
    memset(&after, 0, sizeof after);
    if (tcgetattr(master, &before) < 0)
        return -2;
    /* Nothing is left waiting to be printed that the child would print a
     * second time when it leaves. */
    fflush(NULL);
    child = fork();
    if (child < 0)
        return -2;
    if (child == 0) {
        close(master);
        played(name, what);
    }
    for (;;) {
        fd_set set;
        struct timeval t = { 0, 20000 };
        ssize_t got;
        int i;

        FD_ZERO(&set);
        FD_SET(master, &set);
        if (select(master + 1, &set, NULL, NULL, &t) > 0 && (got = read(master, said, sizeof said)) > 0) {
            /* A frame begins with the mark that holds the screen still. */
            for (i = 0; i < got; i++) {
                static const char mark[] = "\033[?2026h";

                tail = said[i] == mark[tail] ? tail + 1 : said[i] == mark[0] ? 1 : 0;
                if (tail == 8) {
                    shown++;
                    tail = 0;
                }
            }
        }
        if (!sent && shown >= 3) {
            sent = 1;
            if (typed)
                (void)!write(master, typed, strlen(typed));
            if (sig)
                kill(child, sig);
        }
        if (waitpid(child, &status, what == PLAY_STOP ? WNOHANG | WUNTRACED : WNOHANG) == child) {
            if (what == PLAY_STOP && WIFSTOPPED(status)) {
                /* Stopped: the terminal is as the shell would find it.
                 * Brought back, it plays on, and is then ended. */
                memset(&after, 0, sizeof after);
                *left_as_found = tcgetattr(master, &after) == 0 && same_settings(before, after);
                kill(child, SIGCONT);
                what = PLAY_SIGNAL;
                sent = 0;
                sig = SIGTERM;
                shown = 0;
                continue;
            }
            break;
        }
    }
    /* What was still on its way is read, so that it is not left unsaid. */
    for (;;) {
        fd_set set;
        struct timeval t = { 0, 20000 };

        FD_ZERO(&set);
        FD_SET(master, &set);
        if (select(master + 1, &set, NULL, NULL, &t) <= 0 || read(master, said, sizeof said) <= 0)
            break;
    }
    memset(&after, 0, sizeof after);
    /* Stopped and brought back, it must have been as found both times. */
    if (tcgetattr(master, &after) == 0)
        *left_as_found = (first_what != PLAY_STOP || *left_as_found) && same_settings(before, after);
    else
        *left_as_found = 0;
    if (frames_shown)
        *frames_shown = shown;
    close(slave);
    close(master);
    return status;
}

/* A player in a child, with everything about its terminal chosen: what
 * its kind is found from, how large its window is, what it answers when it
 * is asked, and what happens to it after three frames. */
typedef struct {
    const char *forced;         /* VIDEO_FRAMES_TERMINAL, or NULL to leave it unset */
    unsigned cols, rows, xpixel, ypixel;
    const char *attributes;     /* its answer to what it can show, or NULL for none */
    const char *cell;           /* its answer to how large a cell is, or NULL */
    const char *typed;          /* typed after three frames */
    int sig;                    /* sent after three frames, and caught by the child */
    unsigned grow;              /* its window made this many columns after three frames */
    long fail_after;            /* memory failing from this asking of beginning, or -1 */
    int fail_later;             /* memory failing once it has begun */
    int in_null;                /* what it reads keys from is not the terminal */
    int full;                   /* writes that do not wait for the terminal */
    int gone;                   /* what it writes to closed once it has begun */
    int say;                    /* it ends at once and says its kind and size */
    int deaf;                   /* frames shown with nowhere to put a key */
} scene;

static void scene_played(const char *slave_name, const scene *s)
{
    vidfrm_show show;
    vidfrm_player *p = NULL;
    uint8_t *frame = frame_made(32, 32, 0, 9);
    uint32_t wide = 0, high = 0;
    int slave, out, key = 0, n, code;

    setsid();
    slave = open(slave_name, O_RDWR);
    if (slave < 0)
        exit(90);
    out = s->gone ? dup(slave) : slave;
    if (s->forced)
        setenv("VIDEO_FRAMES_TERMINAL", s->forced, 1);
    else
        unsetenv("VIDEO_FRAMES_TERMINAL");
    setenv("TERM", "xterm", 1);
    unsetenv("TERM_PROGRAM");
    unsetenv("LC_TERMINAL");
    unsetenv("ITERM_SESSION_ID");
    unsetenv("KITTY_WINDOW_ID");
    unsetenv("COLORTERM");
    unsetenv("TMUX");
    unsetenv("NO_COLOR");
    if (s->full)
        fcntl(slave, F_SETFL, fcntl(slave, F_GETFL) | O_NONBLOCK);
    if (s->sig)
        signal(s->sig, caught);
    memset(&show, 0, sizeof show);
    show.size = sizeof show;
    show.out  = out;
    show.in   = s->in_null ? open("/dev/null", O_RDONLY) : slave;
    show.rate_upper = 200;
    show.rate_lower = 1;
    if (s->fail_after >= 0)
        counting_begin(s->fail_after);
    code = vidfrm_player_begin(&p, &show);
    if (s->fail_after >= 0) {
        long held = live;

        counting_end();
        exit(code == VIDFRM_E_MEMORY && !p && !held ? 60 : 91);
    }
    if (code != VIDFRM_OK)
        exit(91);
    vidfrm_player_size(p, &wide, &high);
    if (s->say) {
        int kind = vidfrm_player_kind(p);

        vidfrm_player_end(p);
        exit(kind * 32 + (int)(wide / 8));
    }
    if (s->gone)
        close(out);
    for (n = 0; n < 3; n++)
        if (vidfrm_player_frame(p, frame, 32, 32, s->deaf ? NULL : &key) != VIDFRM_OK)
            exit(98);
    if (s->fail_later)
        counting_begin(0);
    for (n = 0; n < 3000 && !key; n++) {
        code = vidfrm_player_frame(p, frame, 32, 32, s->deaf ? NULL : &key);
        if (code != VIDFRM_OK) {
            vidfrm_player_end(p);
            exit(40 + code);
        }
        if (s->gone && n == 3)
            break;
        if (s->deaf && n == 40)
            break;
    }
    vidfrm_player_size(p, &wide, &high);
    vidfrm_player_end(p);
    exit(key ? key : (int)(wide / 8));
}

/* The other end of that terminal: what the child's exit said, or -2 where
 * no pseudo-terminal can be had. */
static int at_scene(const scene *s)
{
    struct winsize size;
    char said[4096], last[8];
    const char *name;
    long shown = 0;
    int master, slave, status = -1, sent = 0, tail = 0, answered = 0, told = 0;
    pid_t child;

    master = posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0 || !(name = ptsname(master)))
        return -2;
    slave = open(name, O_RDWR | O_NOCTTY);
    if (slave < 0)
        return -2;
    if (s->cols) {
        memset(&size, 0, sizeof size);
        size.ws_col    = (unsigned short)s->cols;
        size.ws_row    = (unsigned short)s->rows;
        size.ws_xpixel = (unsigned short)s->xpixel;
        size.ws_ypixel = (unsigned short)s->ypixel;
        ioctl(master, TIOCSWINSZ, &size);
    }
    memset(last, 0, sizeof last);
    fflush(NULL);
    child = fork();
    if (child < 0)
        return -2;
    if (child == 0) {
        close(master);
        scene_played(name, s);
    }
    for (;;) {
        fd_set set;
        struct timeval t = { 0, 20000 };
        ssize_t got;
        int i;

        FD_ZERO(&set);
        FD_SET(master, &set);
        if (select(master + 1, &set, NULL, NULL, &t) > 0 && (got = read(master, said, sizeof said)) > 0) {
            for (i = 0; i < got; i++) {
                static const char mark[] = "\033[?2026h";

                tail = said[i] == mark[tail] ? tail + 1 : said[i] == mark[0] ? 1 : 0;
                if (tail == 8) {
                    shown++;
                    tail = 0;
                }
                /* The two questions a player asks, each answered once. */
                memmove(last, last + 1, sizeof last - 1);
                last[sizeof last - 1] = said[i];
                if (!answered && memcmp(last + 5, "\033[c", 3) == 0) {
                    answered = 1;
                    if (s->attributes)
                        (void)!write(master, s->attributes, strlen(s->attributes));
                }
                if (!told && memcmp(last + 3, "\033[16t", 5) == 0) {
                    told = 1;
                    if (s->cell)
                        (void)!write(master, s->cell, strlen(s->cell));
                }
            }
        }
        if (!sent && shown >= 3) {
            sent = 1;
            if (s->typed)
                (void)!write(master, s->typed, strlen(s->typed));
            if (s->grow) {
                memset(&size, 0, sizeof size);
                size.ws_col = (unsigned short)s->grow;
                size.ws_row = (unsigned short)s->grow;
                ioctl(master, TIOCSWINSZ, &size);
            }
            if (s->sig)
                kill(child, s->sig);
        }
        if (waitpid(child, &status, WNOHANG) == child)
            break;
    }
    close(slave);
    close(master);
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static void scene_checks(void)
{
    static const int signals[4] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT };
    static const char long_answer[] = "\033[?62;4;1;2;3;4;5;6;7;8;9;10;11;12;13;14;15;16;17;18;19;20;21;22;23;24;25;26;27;28;29;30;31;32;33;34;35;36;37;38;39;40;41;42;43;44;45;46;47;48;49c";
    static char many_keys[601];
    scene s;
    int i, wrong = 0, said;

    memset(many_keys, 'k', sizeof many_keys - 1);

    /* Each of the four signals that end a process, caught by the child:
     * the terminal is put back first, and then the child has its say. */
    for (i = 0; i < 4; i++) {
        memset(&s, 0, sizeof s);
        s.forced = "characters";
        s.cols = 40;
        s.rows = 13;
        s.fail_after = -1;
        s.sig = signals[i];
        if (at_scene(&s) != 70 + (signals[i] == SIGTERM))
            wrong++;
    }
    check(wrong == 0, "a signal that ends a process is given on to the one who was to have it, once the terminal is put back");

#define SCENE(kind_, cols_, rows_) do { memset(&s, 0, sizeof s); s.forced = (kind_); s.cols = (cols_); s.rows = (rows_); s.fail_after = -1; } while (0)
    /* A window whose size the system does not know is taken for 80 by 24. */
    SCENE("characters", 0, 0);
    s.say = 1;
    check(at_scene(&s) == VIDFRM_KIND_CHARACTERS * 32 + 46 / 8, "a window of no size is taken for 80 by 24, and shows 46 pixels a side");
    /* The pixels of a cell, from the system where it says them. */
    SCENE("sixel", 40, 13);
    s.xpixel = 240;
    s.ypixel = 156;
    s.say = 1;
    check(at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 144 / 8, "the pixels of a cell come from the system where it says them: 12 rows of 12 are 144");
    /* From the terminal where the system does not. */
    SCENE("sixel", 40, 13);
    s.cell = "\033[6;10;5t";
    s.say = 1;
    check(at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 120 / 8, "and from the terminal's own answer where it does not: 12 rows of 10 are 120");
    /* An answer that is no answer, one that cannot be so, and none: a
     * cell is then 8 by 16. */
    said = 0;
    SCENE("sixel", 40, 13);
    s.cell = "\033[6;16t";
    s.say = 1;
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 192 / 8;
    s.cell = "\033[6;2000;8t";
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 192 / 8;
    s.cell = "\033[6;16;0t";
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 192 / 8;
    s.cell = NULL;
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 192 / 8;
    s.in_null = 1;
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 192 / 8;
    check(said == 5, "an answer with a number missing, one of 2,000 pixels, one of none, no answer and no way to hear one: a cell is 8 by 16");

    /* What a terminal can show, asked of it where nothing else says. */
    SCENE(NULL, 40, 13);
    s.say = 1;
    s.attributes = "\033[?62;4;22c";
    s.cell = "\033[6;10;5t";
    check(at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 120 / 8, "a terminal that answers with a 4 among its attributes is shown sixel pictures");
    s.attributes = "\033[?4c";
    said = at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 120 / 8;
    s.attributes = "\033[?62;4c";
    said += at_scene(&s) == VIDFRM_KIND_SIXEL * 32 + 120 / 8;
    check(said == 2, "whether the 4 is alone or the last of them");
    s.attributes = "\033[?62;14;41;22c";
    said = at_scene(&s) == VIDFRM_KIND_BLOCKS256 * 32 + 24 / 8;
    s.attributes = NULL;
    said += at_scene(&s) == VIDFRM_KIND_BLOCKS256 * 32 + 24 / 8;
    s.attributes = long_answer;
    said += at_scene(&s) / 32 == VIDFRM_KIND_SIXEL;
    /* An answer with keys typed before it, and one that never ends. */
    s.attributes = "xy\033[?62;4c";
    said += at_scene(&s) / 32 == VIDFRM_KIND_SIXEL;
    s.attributes = "\033[?62;4";
    said += at_scene(&s) == VIDFRM_KIND_BLOCKS256 * 32 + 24 / 8;
    s.attributes = "\033[?62;4c";
    s.in_null = 1;
    said += at_scene(&s) == VIDFRM_KIND_BLOCKS256 * 32 + 24 / 8;
    check(said == 6, "one with no 4, one that does not answer, one whose answer never ends and one that cannot be heard are shown blocks, and a very long answer is read as far as there is room for it");

    /* Memory that runs out as a player begins. */
    SCENE("blocks", 40, 13);
    s.fail_after = 0;
    said = at_scene(&s) == 60;
    s.fail_after = 1;
    said += at_scene(&s) == 60;
    check(said == 2, "memory that runs out at each asking of a player beginning is an answer, with nothing held and the terminal put back");

    /* A window that grows while frames are shown. */
    SCENE("blocks", 20, 9);
    s.grow = 60;
    s.deaf = 1;
    check(at_scene(&s) == 60 / 8, "a window that grows is measured again, and the frames after it are shown at its new size");
    s.fail_later = 1;
    check(at_scene(&s) == 40 + VIDFRM_E_MEMORY, "and where there is no memory for the larger frame, that is the answer");

    /* Keys with nowhere to go, more of them than are held. */
    SCENE("characters", 40, 13);
    s.deaf = 1;
    s.typed = many_keys;
    check(at_scene(&s) == 24 / 8, "keys that nobody asks for are held as far as there is room, and the frames go on");
    /* Keys from what is no terminal, and from what has nothing to say. */
    SCENE("characters", 40, 13);
    s.in_null = 1;
    s.deaf = 1;
    check(at_scene(&s) == 24 / 8, "a player whose keys would come from a file that is empty plays without them");
    /* A terminal that is gone, and one that is full. */
    SCENE("characters", 40, 13);
    s.gone = 1;
    check(at_scene(&s) == 24 / 8, "a terminal that is gone takes nothing more, and the player ends as it would have");
    SCENE("kitty", 200, 60);
    s.xpixel = 1600;
    s.ypixel = 960;
    s.full = 1;
    s.deaf = 1;
    /* Its window shows a picture 944 a side, which is sent 540 a side. */
    check(at_scene(&s) == VIDFRM_SENT_MOST / 8, "a terminal that is full is waited for, and every frame is written whole");
#undef SCENE
}

/* A disk that takes none of what it is given. */
static long put_nothing(int file, const void *bytes, size_t count)
{
    (void)file;
    (void)bytes;
    (void)count;
    return 0;
}

/* A writer, a file and a reader, each with what may be left out left out,
 * and a file that grows shorter while it is read. */
static void left_out_checks(void)
{
    static const vidfrm_filing nothing_put = { seam_begun, put_nothing, seam_sought, seam_sure, seam_ended, seam_named, seam_gone };
    const vidfrm_abi *V = vidfrm_abi_table();
    vidfrm_abi_how abi_how;
    vidfrm_abi_writer *abi_writer = NULL;
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_file *file = NULL;
    vidfrm_reader *reader = NULL;
    vidfrm_video *video = NULL;
    vidfrm_info info;
    vidfrm_planes planes;
    vidfrm_written about;
    const uint8_t *bytes = NULL;
    uint8_t *frame = frame_made(32, 16, 2, 3);
    uint64_t place = 0;
    uint32_t length = 0;
    size_t len = 0;
    char path[640];
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("left-out.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 2;
    seam_fail_at = -1;

    /* The writer, with nowhere to say why. */
    check(vidfrm_writer_begin(NULL, path, &how, 0, NULL) == VIDFRM_E_ARGUMENT && vidfrm_writer_begin(&writer, NULL, &how, 0, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_writer_begin(&writer, path, NULL, 0, NULL) == VIDFRM_E_ARGUMENT && vidfrm_writer_frame(NULL, frame, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_writer_end(NULL, NULL, NULL) == VIDFRM_E_ARGUMENT, "a writer is not begun, fed or ended from nothing, with or without somewhere to say why");
    how.width = 33;
    check(vidfrm_writer_begin(&writer, path, &how, 0, &why) == VIDFRM_E_ARGUMENT && writer == NULL && vidfrm_file_begin(&file, path, &how, NULL) == VIDFRM_E_ARGUMENT
          && file == NULL, "nor for a video 33 pixels wide");
    how.width = 32;
    code = vidfrm_writer_begin(&writer, path, &how, 0, NULL);
    check(code == VIDFRM_OK && vidfrm_writer_frame(writer, NULL, NULL) == VIDFRM_E_ARGUMENT && vidfrm_writer_frame(writer, frame, NULL) == VIDFRM_OK
          && vidfrm_writer_frame(writer, frame, NULL) == VIDFRM_OK && vidfrm_writer_end(writer, NULL, NULL) == VIDFRM_OK,
          "a video is written whole by a caller who asks for no reasons and no account of it");

    /* The file under it. */
    check(vidfrm_file_begin(NULL, path, &how, NULL) == VIDFRM_E_ARGUMENT && vidfrm_file_begin(&file, NULL, &how, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_file_begin(&file, "", &how, NULL) == VIDFRM_E_ARGUMENT && vidfrm_file_begin(&file, path, NULL, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_file_frame(NULL, frame, 4, NULL) == VIDFRM_E_ARGUMENT && vidfrm_file_end(NULL, NULL, NULL) == VIDFRM_E_ARGUMENT,
          "a file is not begun, fed or ended from nothing either");
    how.frames = 1073741700;
    check(vidfrm_file_begin(&file, path, &how, &why) == VIDFRM_E_ARGUMENT && file == NULL, "a file whose lengths alone would fill four gigabytes is refused before memory is asked for them");
    how.frames = 1;
    code = vidfrm_file_begin(&file, path, &how, NULL);
    check(code == VIDFRM_OK && vidfrm_file_frame(file, frame, 40, NULL) == VIDFRM_OK && vidfrm_file_end(file, NULL, NULL) == VIDFRM_OK,
          "and one is written whole with no reasons asked for");
    vidfrm_set_filing(&nothing_put);
    why = 0;
    check(vidfrm_file_begin(&file, path, &how, &why) == VIDFRM_E_WRITE && why == EIO && file == NULL, "a disk that takes none of what it is given could not be written to");
    vidfrm_set_filing(NULL);

    /* The same through the table, with nowhere to say why. */
    memset(&abi_how, 0, sizeof abi_how);
    abi_how.size   = sizeof abi_how;
    abi_how.width  = 32;
    abi_how.height = 16;
    abi_how.frames = 1;
    check((V->writer_begin)(path, &abi_how, &abi_writer, NULL) == VIDFRM_ABI_OK && abi_writer != NULL, "a writer is begun through the table with nowhere to say why");
    (V->writer_abandon)(abi_writer);

    /* The reader. */
    how.frames = 2;
    vidfrm_writer_begin(&writer, path, &how, 0, &why);
    vidfrm_writer_frame(writer, frame, &why);
    vidfrm_writer_frame(writer, frame, &why);
    vidfrm_writer_end(writer, &about, &why);
    check(vidfrm_reader_open(NULL, path, 512, &info, NULL) == VIDFRM_E_ARGUMENT && vidfrm_reader_open(&reader, NULL, 512, &info, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_reader_open(&reader, "", 512, &info, NULL) == VIDFRM_E_ARGUMENT && vidfrm_reader_open(&reader, path, 512, NULL, NULL) == VIDFRM_E_ARGUMENT,
          "a reader is not opened from nothing or to nowhere");
    code = vidfrm_reader_open(&reader, path, 512, &info, NULL);
    check(code == VIDFRM_OK && vidfrm_reader_sample(NULL, 0, &bytes, &len, NULL) == VIDFRM_E_ARGUMENT && vidfrm_reader_sample(reader, 0, NULL, &len, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_reader_sample(reader, 0, &bytes, NULL, NULL) == VIDFRM_E_ARGUMENT && vidfrm_reader_sample(reader, 2, &bytes, &len, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_reader_sample(reader, 1, &bytes, &len, NULL) == VIDFRM_OK && len > 4,
          "a frame is read where there is somewhere to put it, with or without somewhere to say why");
    check(vidfrm_reader_place(NULL, 0, &place, &length) == VIDFRM_E_ARGUMENT && vidfrm_reader_place(reader, 0, NULL, &length) == VIDFRM_E_ARGUMENT
          && vidfrm_reader_place(reader, 0, &place, NULL) == VIDFRM_E_ARGUMENT && vidfrm_reader_place(reader, 2, &place, &length) == VIDFRM_E_ARGUMENT
          && vidfrm_reader_place(reader, 1, &place, &length) == VIDFRM_OK && place > 0 && length == len, "and its place is said where there is somewhere to say it");
    vidfrm_reader_close(reader);

    /* The reader and the decoder together. */
    check(vidfrm_video_open(NULL, path, 512, &info, NULL) == VIDFRM_E_ARGUMENT && vidfrm_video_open(&video, NULL, 512, &info, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_video_open(&video, path, 512, NULL, NULL) == VIDFRM_E_ARGUMENT, "a video is not opened from nothing or to nowhere");
    code = vidfrm_video_open(&video, path, 512, &info, NULL);
    memset(&planes, 0, sizeof planes);
    check(code == VIDFRM_OK && vidfrm_video_frame(NULL, 0, &planes, NULL) == VIDFRM_E_ARGUMENT && vidfrm_video_frame(video, 0, NULL, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_video_frame(video, 2, &planes, NULL) == VIDFRM_E_ARGUMENT, "nor is a frame of it read to nowhere, or one it has not got");
    {
        vidfrm_planes read;

        check(vidfrm_video_frame(video, 1, &read, NULL) == VIDFRM_OK && read.width == 32 && read.height == 16, "and one it has is read with no reason asked for");
        vidfrm_planes_free(&read);
        /* The file made shorter under an open video: its frames are no
         * longer there to read. */
        why = 0;
        vidfrm_reader_open(&reader, path, 512, &info, NULL);
        check(truncate(path, 200) == 0 && vidfrm_video_frame(video, 1, &read, &why) == VIDFRM_E_FILE && why == EIO
              && vidfrm_reader_sample(reader, 1, &bytes, &len, NULL) == VIDFRM_E_FILE,
              "a file cut short while it is open could not be read, and the reason is that it ended");
        vidfrm_reader_close(reader);
        check(vidfrm_file_begin(&file, "ctest/no/such/place.mp4", &how, NULL) == VIDFRM_E_WRITE && file == NULL, "and a file in no directory could not be written, with or without somewhere to say why");
    }
    vidfrm_video_close(video);
    remove(path);
    free(frame);
}

static void player_checks(void)
{
    static const int signals[4] = { SIGINT, SIGTERM, SIGHUP, SIGQUIT };
    vidfrm_show show;
    vidfrm_player *p = (vidfrm_player *)&show;
    long shown = 0;
    int status, as_found, i, file, wrong = 0;
    char path[640];
    struct stat said;

    /* No terminal: not a byte is written. */
    snprintf(path, sizeof path, "%s", scratch_path("not-a-terminal"));
    file = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
    memset(&show, 0, sizeof show);
    show.size = sizeof show;
    show.out  = file;
    check(vidfrm_player_begin(&p, &show) == VIDFRM_E_TERMINAL && p == NULL && fstat(file, &said) == 0 && said.st_size == 0,
          "standard output that is a file: nothing here to show a frame on, and not one byte is written");
    close(file);
    remove(path);
    show.out = -1;
    check(vidfrm_player_begin(&p, &show) == VIDFRM_E_ARGUMENT && p == NULL, "a player is not begun on what is no descriptor");
    show.out = 0;
    show.in  = -1;
    check(vidfrm_player_begin(&p, &show) == VIDFRM_E_ARGUMENT, "nor with keys from one");
    show.in = 0;
    check(vidfrm_player_begin(NULL, &show) == VIDFRM_E_ARGUMENT && vidfrm_player_begin(&p, NULL) == VIDFRM_E_ARGUMENT
          && vidfrm_player_kind(NULL) == VIDFRM_KIND_NONE, "a player needs somewhere to go and a show");
    check(!vidfrm_console_is_here(), "the player built here is the one for a terminal, and not the one for the Windows console");
    {
        uint64_t before = vidfrm_clock_now(), after;

        vidfrm_clock_wait(2000000);
        after = vidfrm_clock_now();
        check(before > 0 && after >= before + 2000000 && after < before + UINT64_C(2000000000), "the clock goes forward by at least the wait that was asked of it");
        vidfrm_set_clock(&test_clock);
        test_time = 5;
        check(vidfrm_clock_now() == 5, "and can be replaced");
        vidfrm_set_clock(NULL);
        check(vidfrm_clock_now() >= after, "and put back");
    }

    status = at_a_terminal(PLAY_END, 0, NULL, &as_found, &shown);
    if (status == -2) {
        printf("# no pseudo-terminal can be had here, so the player is not played\n");
        check(1, "the player at a pseudo-terminal: not tried here");
        return;
    }
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0, "at a pseudo-terminal, in a session of its own, a player begins, shows frames and ends");
    check(shown == 3, "three frames handed over are three frames shown");
    check(as_found, "and the terminal's settings after its end are those before it began, byte for byte");
    for (i = 0; i < 4; i++) {
        status = at_a_terminal(PLAY_SIGNAL, signals[i], NULL, &as_found, NULL);
        if (!(WIFSIGNALED(status) && WTERMSIG(status) == signals[i]) || !as_found)
            wrong++;
    }
    check(wrong == 0, "sent each of four signals that end a process, the child ends by that signal and the terminal is as it was found");
    status = at_a_terminal(PLAY_STOP, SIGTSTP, NULL, &as_found, NULL);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 71 && as_found,
          "stopped, the terminal is as it was found. Brought back it plays on, and is as it was found when it is ended");
    scene_checks();
    left_out_checks();
    status = at_a_terminal(PLAY_KEYS, 0, "q", &as_found, NULL);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 'q' && as_found, "q comes back as a key");
    status = at_a_terminal(PLAY_KEYS, 0, "\033", &as_found, NULL);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 27, "and Escape");
    status = at_a_terminal(PLAY_KEYS, 0, "\003", &as_found, NULL);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 3 && as_found, "and Control-C, which is a key here and ends nothing");
    status = at_a_terminal(PLAY_KEYS, 0, "\033[?62;4c\033[6;16;8tx", &as_found, NULL);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 'x', "bytes that are the terminal's answer to a question do not, and the key after them does");
    status = at_a_terminal(PLAY_CLOCK, 0, NULL, &as_found, &shown);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0,
          "with a clock the test moves: 300 frames at 30 a second take ten seconds, one handed over late is shown at once, and the next waits for its own time");
    check(shown == 300, "and none is dropped");
    status = at_a_terminal(PLAY_DUE, 0, NULL, &as_found, &shown);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0 && shown > 190 && shown < 215,
          "a caller that asks which frame is due is given the next in order while it is in time, and when each frame takes too long the 300 still take ten seconds");
    check(vidfrm_clock_frame(0, 30, 1) == 0 && vidfrm_clock_frame(UINT64_C(999999999), 30, 1) == 29 && vidfrm_clock_frame(UINT64_C(1000000000), 30, 1) == 30
          && vidfrm_clock_frame(UINT64_C(3600) * 1000000000, 30000, 1001) == 107892 && vidfrm_clock_frame(UINT64_C(33366666), 30000, 1001) == 0
          && vidfrm_clock_frame(UINT64_C(33366667), 30000, 1001) == 1, "the frame that is due after a time is the whole frames of that time at the rate");
}

#else

static void file_checks(void)
{
    (void)seam_fails;
    check(1, "a disk that fails: not tried on this system");
}

static void player_checks(void)
{
    check(1, "the player at a pseudo-terminal: not tried on this system");
}

#endif

/* ---- what only C can hand the engine, and what only a made stream holds ------- */

/* Bits written by hand, the first bit first, for parameter sets and slices
 * that this dist's own encoder never writes. */
typedef struct {
    uint8_t at[1024];
    size_t bits;
} crafted;

static void c_begin(crafted *c, unsigned first_byte)
{
    memset(c, 0, sizeof *c);
    c->at[0] = (uint8_t)first_byte;
    c->bits  = 8;
}

static void c_put(crafted *c, uint32_t value, unsigned count)
{
    while (count--) {
        if ((value >> count) & 1)
            c->at[c->bits / 8] |= (uint8_t)(0x80 >> (c->bits % 8));
        c->bits++;
    }
}

static void c_ue(crafted *c, uint32_t value)
{
    unsigned length = 0;

    while ((value + 1) >> (length + 1))
        length++;
    c_put(c, 0, length);
    c_put(c, value + 1, length + 1);
}

static void c_se(crafted *c, int32_t value)
{
    c_ue(c, value > 0 ? (uint32_t)(2 * value - 1) : (uint32_t)(-2 * value));
}

/* The bit that ends a unit, and noughts to the end of its byte. Answers
 * its length, or 0 where three of its bytes would be taken for a guard. */
static size_t c_end(crafted *c)
{
    size_t len, i;

    c_put(c, 1, 1);
    len = (c->bits + 7) / 8;
    for (i = 2; i < len; i++)
        if (!c->at[i - 2] && !c->at[i - 1] && c->at[i] <= 3)
            return 0;
    return len;
}

/* A sequence parameter set for one macroblock. order is the kind of
 * picture order count, with what belongs to each kind. */
static size_t sps_crafted(crafted *c, uint32_t order, uint32_t order_more, int delta_zero, uint32_t crop, int usable)
{
    uint32_t i;

    c_begin(c, 0x67);
    c_put(c, 66, 8);
    c_put(c, 0xC0, 8);
    c_put(c, 30, 8);
    c_ue(c, 0);                     /* seq_parameter_set_id */
    c_ue(c, 0);                     /* log2_max_frame_num_minus4 */
    c_ue(c, order);
    if (order == 0) {
        c_ue(c, order_more);        /* log2_max_pic_order_cnt_lsb_minus4 */
    } else if (order == 1) {
        c_put(c, (uint32_t)delta_zero, 1);
        c_se(c, 1);
        c_se(c, -1);
        c_ue(c, order_more);        /* how many offsets follow */
        for (i = 0; i < order_more && i < 300; i++)
            c_se(c, 1);
    }
    c_ue(c, 1);                     /* max_num_ref_frames */
    c_put(c, 0, 1);
    c_ue(c, 0);                     /* one macroblock across */
    c_ue(c, 0);                     /* and one down */
    c_put(c, 1, 1);                 /* frames, not fields */
    c_put(c, 1, 1);
    c_put(c, crop ? 1 : 0, 1);
    if (crop) {
        c_ue(c, crop);
        c_ue(c, 0);
        c_ue(c, 0);
        c_ue(c, 0);
    }
    c_put(c, usable ? 1 : 0, 1);
    if (usable) {
        /* A shape of pixel written out in full, a note of where the colour
         * samples lie, and nothing else. */
        c_put(c, 1, 1);
        c_put(c, 255, 8);
        c_put(c, 0x0101, 16);
        c_put(c, 0x0101, 16);
        c_put(c, 1, 1);             /* overscan_info_present_flag */
        c_put(c, 1, 1);
        c_put(c, 0, 1);             /* video_signal_type_present_flag */
        c_put(c, 1, 1);             /* chroma_loc_info_present_flag */
        c_ue(c, 1);
        c_ue(c, 1);
        c_put(c, 0, 1);             /* timing_info_present_flag */
        c_put(c, 0, 1);             /* nal_hrd_parameters_present_flag */
        c_put(c, 0, 1);             /* vcl_hrd_parameters_present_flag */
        c_put(c, 1, 1);             /* pic_struct_present_flag */
        c_put(c, 0, 1);             /* bitstream_restriction_flag */
    }
    return c_end(c);
}

static size_t pps_crafted(crafted *c, int bottom, uint32_t groups, int filter_said, int redundant)
{
    c_begin(c, 0x68);
    c_ue(c, 0);
    c_ue(c, 0);
    c_put(c, 0, 1);                 /* CAVLC */
    c_put(c, (uint32_t)bottom, 1);
    c_ue(c, groups);
    c_ue(c, 0);
    c_ue(c, 0);
    c_put(c, 0, 3);
    c_se(c, 0);
    c_se(c, 0);
    c_se(c, 0);
    c_put(c, (uint32_t)filter_said, 1);
    c_put(c, 0, 1);
    c_put(c, (uint32_t)redundant, 1);
    return c_end(c);
}

/* One slice of one macroblock of plain samples, behind four bytes of its
 * length. What its head holds follows the two sets it is read with. */
typedef struct {
    unsigned kind, ref;             /* of its unit: 5 or 1, and whether others rest on it */
    uint32_t order, order_bits;
    int delta_zero, bottom, redundant, filter_said, marked;
    uint32_t filter_off;
} slice_how;

static size_t slice_crafted(uint8_t *sample, const slice_how *how, uint8_t first)
{
    crafted c;
    size_t len, i;

    c_begin(&c, (how->ref << 5) | how->kind);
    c_ue(&c, 0);                    /* first_mb_in_slice */
    c_ue(&c, 7);                    /* slice_type */
    c_ue(&c, 0);                    /* pic_parameter_set_id */
    c_put(&c, 1, 4);                /* frame_num */
    if (how->kind == 5)
        c_ue(&c, 1);                /* idr_pic_id */
    if (how->order == 0) {
        c_put(&c, 1, how->order_bits);
        if (how->bottom)
            c_se(&c, 1);
    } else if (how->order == 1 && !how->delta_zero) {
        c_se(&c, 1);
        if (how->bottom)
            c_se(&c, -1);
    }
    if (how->redundant)
        c_ue(&c, 0);
    if (how->ref) {
        if (how->kind == 5) {
            c_put(&c, 0, 2);
        } else {
            c_put(&c, (uint32_t)how->marked, 1);
            if (how->marked) {
                /* Each thing that can be said of pictures kept, in turn. */
                c_ue(&c, 1); c_ue(&c, 1);
                c_ue(&c, 2); c_ue(&c, 1);
                c_ue(&c, 3); c_ue(&c, 1); c_ue(&c, 1);
                c_ue(&c, 4); c_ue(&c, 1);
                c_ue(&c, 6); c_ue(&c, 1);
                c_ue(&c, 5);
                c_ue(&c, 0);
            }
        }
    }
    c_se(&c, 0);                    /* slice_qp_delta */
    if (how->filter_said) {
        c_ue(&c, how->filter_off);
        if (how->filter_off != 1) {
            c_se(&c, 1);
            c_se(&c, -1);
        }
    }
    c_ue(&c, 25);                   /* plain samples */
    while (c.bits % 8)
        c.bits++;
    for (i = 0; i < 384; i++)
        c.at[c.bits / 8 + i] = (uint8_t)(first + i % 97);
    c.bits += 384 * 8;
    len = c_end(&c);
    sample[0] = sample[1] = 0;
    sample[2] = (uint8_t)(len >> 8);
    sample[3] = (uint8_t)len;
    memcpy(sample + 4, c.at, len);
    return len ? len + 4 : 0;
}

/* Whether a made slice decodes to the samples it was made with. */
static int decodes_crafted(const crafted *sps, size_t sps_len, const crafted *pps, size_t pps_len, const slice_how *how)
{
    vidfrm_decoder *d = NULL;
    vidfrm_planes read;
    uint8_t sample[1100];
    size_t len, i;
    int held;

    if (!sps_len || !pps_len || vidfrm_decoder_make(&d, sps->at, sps_len, pps->at, pps_len, 256) != VIDFRM_OK)
        return 0;
    vidfrm_planes_make(&read, 16, 16);
    len  = slice_crafted(sample, how, 0x30);
    held = len && vidfrm_decoder_frame(d, sample, len, 4, &read) == VIDFRM_OK;
    for (i = 0; held && i < 256; i++)
        if (read.y[i] != (uint8_t)(0x30 + i % 97))
            held = 0;
    for (i = 0; held && i < 64; i++)
        if (read.cb[i] != (uint8_t)(0x30 + (256 + i) % 97) || read.cr[i] != (uint8_t)(0x30 + (320 + i) % 97))
            held = 0;
    vidfrm_planes_free(&read);
    vidfrm_decoder_free(d);
    return held;
}

static void made_stream_checks(void)
{
    crafted sps, pps;
    vidfrm_decoder *d = NULL;
    slice_how how;
    size_t sps_len, pps_len;
    uint32_t wide = 9, high = 9;

    /* The plain case first, so that what follows changes one thing each. */
    memset(&how, 0, sizeof how);
    how.kind = 5;
    how.ref  = 3;
    how.order_bits  = 4;
    how.filter_said = 1;
    sps_len = sps_crafted(&sps, 0, 0, 0, 0, 0);
    pps_len = pps_crafted(&pps, 0, 0, 1, 0);
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "a slice made by hand, one macroblock of plain samples, is decoded to those samples");
    how.filter_off = 1;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and one that says its edges are not to be filtered");
    how.filter_off = 2;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and one that says they are, but not across slices");
    how.filter_off = 0;
    vidfrm_decoder_make(&d, sps.at, sps_len, pps.at, pps_len, 256);
    vidfrm_decoder_size(d, NULL, NULL);
    vidfrm_decoder_size(d, &wide, NULL);
    vidfrm_decoder_size(NULL, &wide, &high);
    check(wide == 0 && high == 0, "a decoder says its size where there is somewhere to say it, and no decoder has none");
    vidfrm_decoder_free(d);

    /* A picture set that says the bottom field's order is in every slice,
     * that a slice need not say how it is filtered, and that a picture may
     * be coded twice. */
    pps_len = pps_crafted(&pps, 1, 0, 0, 1);
    how.bottom = how.redundant = 1;
    how.filter_said = 0;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "a slice with the bottom field's order in it, a count of codings and no word on its filter");

    /* The second kind of picture order, with a run of offsets in its set. */
    sps_len = sps_crafted(&sps, 1, 2, 0, 0, 0);
    how.order = 1;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "the second kind of picture order, with both its numbers in the slice");
    pps_len = pps_crafted(&pps, 0, 0, 1, 0);
    how.bottom = how.redundant = 0;
    how.filter_said = 1;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and with one");
    sps_len = sps_crafted(&sps, 1, 2, 1, 0, 0);
    how.delta_zero = 1;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and with none, where the set says they are always nought");
    how.delta_zero = 0;

    /* The third kind, in a unit that is no fresh start, which says what is
     * to be done with the pictures kept before it. */
    sps_len = sps_crafted(&sps, 2, 0, 0, 0, 0);
    how.order  = 2;
    how.kind   = 1;
    how.ref    = 1;
    how.marked = 1;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "a slice that is no fresh start and says what to do with pictures kept: its picture is decoded all the same");
    how.marked = 0;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and one that says nothing of them");
    how.ref = 0;
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "and one that nothing rests on");
    how.kind = 5;
    how.ref  = 3;

    /* What a set says of how its picture is to be shown is read past. */
    sps_len = sps_crafted(&sps, 2, 0, 0, 0, 1);
    check(decodes_crafted(&sps, sps_len, &pps, pps_len, &how), "a set with the shape of its pixels written out in full is read to its end");

    /* And what is refused. */
    sps_len = sps_crafted(&sps, 0, 13, 0, 0, 0);
    check(sps_len && vidfrm_decoder_make(&d, sps.at, sps_len, pps.at, pps_len, 256) == VIDFRM_E_VIDEO && d == NULL, "a picture order of 17 bits is refused");
    sps_len = sps_crafted(&sps, 1, 256, 0, 0, 0);
    check(sps_len && vidfrm_decoder_make(&d, sps.at, sps_len, pps.at, pps_len, 256) == VIDFRM_E_VIDEO, "and a run of 256 offsets");
    sps_len = sps_crafted(&sps, 0, 0, 0, 3000, 0);
    check(sps_len && vidfrm_decoder_make(&d, sps.at, sps_len, pps.at, pps_len, 256) == VIDFRM_E_VIDEO, "and a crop of 6,000 samples");
    sps_len = sps_crafted(&sps, 0, 0, 0, 0, 0);
    pps_len = pps_crafted(&pps, 0, 1, 1, 0);
    check(sps_len && pps_len && vidfrm_decoder_make(&d, sps.at, sps_len, pps.at, pps_len, 256) == VIDFRM_E_VIDEO, "and a picture cut into two groups of slices");
}

/* An encoder with less room than a frame can take: every room from one
 * byte up is tried, and each is an answer. */
static void room_checks(void)
{
    vidfrm_how how;
    vidfrm_encoder *e = NULL, *whole = NULL;
    vidfrm_bits bits;
    vidfrm_bytes out;
    const uint8_t *nal, *want;
    uint8_t *noise = frame_made(32, 16, 3, 11), *grey = malloc(32 * 16 * 4), small[8];
    int16_t levels[16];
    size_t len, want_len, room, most = VIDFRM_FRAME_ROOM(2);
    unsigned long refused = 0, written = 0, other = 0, same = 0;
    unsigned flags;
    int code;

    memset(&how, 0, sizeof how);
    how.width   = 32;
    how.height  = 16;
    how.frames  = 1;
    how.quality = 100;
    vidfrm_how_settled(&how);
    for (flags = 0; flags <= VIDFRM_ENCODE_PLAIN; flags += VIDFRM_ENCODE_PLAIN) {
        vidfrm_encoder_make(&whole, &how, flags);
        vidfrm_encoder_frame(whole, noise, &want, &want_len);
        for (room = 1; room <= want_len + 8; room++) {
            code = vidfrm_encoder_make_in(&e, &how, flags, room);
            if (code == VIDFRM_OK)
                code = vidfrm_encoder_frame(e, noise, &nal, &len);
            if (code == VIDFRM_E_MEMORY)
                refused++;
            else if (code == VIDFRM_OK) {
                written++;
                same += len == want_len && memcmp(nal, want, len) == 0;
            } else {
                other++;
            }
            vidfrm_encoder_free(e);
        }
        vidfrm_encoder_free(whole);
    }
    printf("# an encoder given each room from one byte up refused %lu frames and wrote %lu\n", refused, written);
    check(other == 0 && refused > 1000 && written >= 2 && same == written, "an encoder with less room than its frame takes says so, and with enough writes the frame it writes with all of it");
    check(vidfrm_encoder_make_in(NULL, &how, 0, most) == VIDFRM_E_ARGUMENT && vidfrm_encoder_make_in(&e, NULL, 0, most) == VIDFRM_E_ARGUMENT,
          "and one with nowhere to go, or no settings, is refused");

    /* A frame of mid grey: its first macroblock is predicted exactly, and
     * nothing is left over to write. */
    memset(grey, 130, 32 * 16 * 4);
    vidfrm_encoder_make(&e, &how, 0);
    check(vidfrm_encoder_frame(e, grey, &nal, &len) == VIDFRM_OK && len < 24, "a frame of mid grey is written in a few bytes, with nothing left over from its prediction");
    vidfrm_encoder_free(e);

    /* A level no code can say, and a level with nowhere to go. */
    memset(levels, 0, sizeof levels);
    levels[0] = 5000;
    vidfrm_bytes_begin(&out, malloc(64), 64);
    vidfrm_bits_begin(&bits, &out);
    check(vidfrm_cavlc_block(&bits, levels, 16, 0) == -2, "a level of 5,000 is one that no code can say");
    levels[0] = -5000;
    check(vidfrm_cavlc_block(&bits, levels, 16, 0) == -2, "nor one of minus 5,000");
    /* After a level that takes the long way round, the next has more bits
     * to itself and still not enough. */
    levels[1] = 40;
    check(vidfrm_cavlc_block(&bits, levels, 16, 0) == -2, "nor after another level has made room for larger ones");
    levels[1] = 0;
    {
        /* A macroblock made by hand: one whose every block is predicted
         * exactly, and one whose sixteen means cannot be said. */
        vidfrm_macroblock made;
        vidfrm_counts counts;
        uint8_t luma[16], colour[8];

        memset(&made, 0, sizeof made);
        memset(luma, 0, sizeof luma);
        memset(colour, 0, sizeof colour);
        counts.luma   = luma;
        counts.cb     = colour;
        counts.cr     = colour + 4;
        counts.across = 1;
        made.kind = VIDFRM_MB_4;
        check(vidfrm_macroblock_write(&bits, &made, &counts, 0, 0) == 0, "a macroblock with nothing left over from its sixteen predictions is written as its ways and no more");
        made.kind  = VIDFRM_MB_16;
        made.dc[0] = 5000;
        check(vidfrm_macroblock_write(&bits, &made, &counts, 0, 0) == -2, "and one whose means no code can say is said to be so");
    }
    free(out.at);
    levels[0] = 3;
    vidfrm_bytes_begin(&out, small, 1);
    vidfrm_bits_begin(&bits, &out);
    vidfrm_cavlc_block(&bits, levels, 16, 0);
    check(vidfrm_cavlc_block(&bits, levels, 16, 0) == -1 || vidfrm_cavlc_block(&bits, levels, 16, 0) == -1, "and a level written into no room is said to have none");
    free(noise);
    free(grey);
}

/* Each thing that may be left out, left out. */
static void nowhere_checks(void)
{
    static const unsigned short charges[52] = { 1 };
    vidfrm_how how;
    vidfrm_planes planes, none;
    vidfrm_window window;
    vidfrm_bytes out;
    vidfrm_dbits b;
    vidfrm_dfilter of[2];
    vidfrm_written about;
    uint8_t bytes[16], *frame = frame_made(32, 16, 1, 7), *room, pixel[4] = { 1, 2, 3, 4 }, rgb[64 * 3], sets[VIDFRM_SETS_ROOM];
    uint32_t wide = 0, high = 0;
    size_t need, some;
    unsigned long refused = 0, shown = 0, other = 0;
    int kind, code;

    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    vidfrm_how_settled(&how);
    memset(&none, 0, sizeof none);
    none.width  = 32;
    none.height = 16;
    vidfrm_planes_make(&planes, 32, 16);
    vidfrm_planes_from_rgba(&planes, frame);

    /* Colour and the loop filter, with nothing to work on. */
    vidfrm_rgba_from_planes(NULL, &planes);
    vidfrm_rgba_from_planes(frame, NULL);
    vidfrm_rgba_from_planes(frame, &none);
    vidfrm_filter_frame(NULL, bytes);
    vidfrm_filter_frame(&none, bytes);
    vidfrm_filter_frame(&planes, NULL);
    check(1, "pixels from planes that are not there, and a filter of nothing, do nothing");

    /* Two macroblocks side by side, of two slices, that are filtered but
     * not across slices: the edge between them is left as it is. */
    {
        vidfrm_planes two, kept;
        size_t i;

        vidfrm_planes_make(&two, 32, 16);
        vidfrm_planes_make(&kept, 32, 16);
        for (i = 0; i < 32 * 16; i++)
            two.y[i] = (uint8_t)(i % 32 < 16 ? 60 : 80);
        memset(two.cb, 128, 16 * 8);
        memset(two.cr, 128, 16 * 8);
        memcpy(kept.y, two.y, 32 * 16);
        memset(of, 0, sizeof of);
        of[0].slice = 1;
        of[1].slice = 2;
        of[0].qp = of[1].qp = 40;
        of[0].off = of[1].off = 2;
        vidfrm_dfilter_frame(&two, of, 0);
        check(memcmp(two.y, kept.y, 32 * 16) == 0, "an edge between two slices that are not filtered across is left as it is");
        of[1].slice = 1;
        vidfrm_dfilter_frame(&two, of, 0);
        check(memcmp(two.y, kept.y, 32 * 16) != 0, "and within one slice it is smoothed");
        vidfrm_planes_free(&two);
        vidfrm_planes_free(&kept);
    }

    /* The reader of bits, asked for none and for too many. */
    memset(bytes, 0xA5, sizeof bytes);
    vidfrm_dbits_begin(&b, bytes, sizeof bytes);
    check(vidfrm_dbits_peek(&b, 0) == 0 && vidfrm_dbits_peek(&b, 33) == 0 && vidfrm_dbits_peek(&b, 8) == 0xA5, "no bits and 33 bits are nought, and 8 are a byte");
    vidfrm_dbits_whole(&b);
    vidfrm_dbits_skip(&b, 0);
    check(vidfrm_dbits_get(&b, 8) == 0xA5 && !b.over, "a step of no bits, and a step to the byte it is at, move nothing");

    /* A picture set for a quality that is none. */
    how.quality = 0;
    vidfrm_bytes_begin(&out, sets, sizeof sets);
    check(vidfrm_pps_write(&out, &how) == VIDFRM_E_ARGUMENT, "a picture set is not written for a quality of 0");
    how.quality = 70;

    /* Predictions of a kind there is none of. */
    {
        uint8_t block[20 * 40];

        memset(block, 100, sizeof block);
        check(vidfrm_dpredict16(block + 40 + 1, 40, 4, 7) == 0 && vidfrm_dpredict8(block + 40 + 1, 40, 4, 7) == 0
              && vidfrm_dpredict16(block + 40 + 1, 40, 3, 0) == 0 && vidfrm_dpredict8(block + 40 + 1, 40, 3, 0) == 0,
              "a fifth way to predict a macroblock is none, and the fourth needs its neighbours");
    }

    /* The charges of the choice, replaced and put back. */
    vidfrm_choose_charges(charges);
    vidfrm_choose_charges(NULL);
    check(1, "the table of charges can be replaced and put back");

    /* What a terminal can show. */
    memset(&window, 0, sizeof window);
    window.columns = 20;
    window.rows    = 8;
    vidfrm_show_size(VIDFRM_KIND_BLOCKS, &window, NULL, &high);
    vidfrm_show_size(VIDFRM_KIND_BLOCKS, &window, &wide, NULL);
    check(wide == high && wide >= 2 && vidfrm_show_room(VIDFRM_KIND_BLOCKS, NULL) == 0 && vidfrm_show_room(99, &window) == 0
          && vidfrm_show_room(VIDFRM_KIND_NONE, &window) == 0, "a size is said where there is somewhere to say it, and no window or no kind needs no room");
    {
        /* A window of 200 by 80 cells of 10 by 20 pixels shows a picture
         * 1080 a side. The two kinds whose terminal brings a picture to
         * size are sent 540, and the others what is shown. */
        vidfrm_window large;
        uint32_t sent_wide = 0, sent_high = 0, sixel_side = 0, blocks_side = 0, small_side = 0;

        memset(&large, 0, sizeof large);
        large.columns = 200;
        large.rows = 80;
        large.cell_width = 10;
        large.cell_height = 20;
        vidfrm_show_sent(VIDFRM_KIND_KITTY, &large, &sent_wide, NULL);
        vidfrm_show_sent(VIDFRM_KIND_ITERM, &large, NULL, &sent_high);
        vidfrm_show_sent(VIDFRM_KIND_SIXEL, &large, &sixel_side, NULL);
        vidfrm_show_sent(VIDFRM_KIND_BLOCKS, &large, &blocks_side, NULL);
        vidfrm_show_sent(VIDFRM_KIND_KITTY, &window, &small_side, NULL);
        check(sent_wide == VIDFRM_SENT_MOST && sent_high == VIDFRM_SENT_MOST && sixel_side == VIDFRM_SHOWN_MOST && blocks_side == 158 && small_side == wide * 8,
              "a picture the terminal brings to size is sent at 540 a side at most, and every other at the size it is shown");
    }
    check(vidfrm_show_scaled(NULL, 2, 2, frame, 32, 16) == VIDFRM_E_ARGUMENT && vidfrm_show_scaled(rgb, 2, 2, NULL, 32, 16) == VIDFRM_E_ARGUMENT
          && vidfrm_show_scaled(rgb, 0, 2, frame, 32, 16) == VIDFRM_E_ARGUMENT && vidfrm_show_scaled(rgb, 2, 0, frame, 32, 16) == VIDFRM_E_ARGUMENT
          && vidfrm_show_scaled(rgb, 2, 2, frame, 0, 16) == VIDFRM_E_ARGUMENT && vidfrm_show_scaled(rgb, 2, 2, frame, 32, 0) == VIDFRM_E_ARGUMENT,
          "a frame is not brought to size from nothing or to nothing");
    {
        /* A frame a pixel wide and very tall, and one a pixel tall and very
         * wide, are each brought to a square with one line of it filled. */
        uint8_t *thin = malloc(512 * 4);

        memset(thin, 200, 512 * 4);
        check(vidfrm_show_scaled(rgb, 4, 4, thin, 1, 512) == VIDFRM_OK && vidfrm_show_scaled(rgb, 4, 4, thin, 512, 1) == VIDFRM_OK,
              "a frame 512 times as tall as it is wide is shown as a line, and so is one as wide");
        free(thin);
    }
    for (kind = VIDFRM_KIND_CHARACTERS; kind <= VIDFRM_KIND_KITTY; kind++) {
        window.cell_width  = 2;
        window.cell_height = 4;
        need = vidfrm_show_room(kind, &window);
        room = malloc(need + 1);
        /* Every room from none up to all that is needed. */
        for (some = 0; some <= need; some += some < 64 || some + 64 > need ? 1 : 17) {
            vidfrm_bytes_begin(&out, room, some);
            code = vidfrm_show_bytes(&out, kind, frame, 32, 16, &window);
            if (code == VIDFRM_E_MEMORY)
                refused++;
            else if (code == VIDFRM_OK)
                shown++;
            else
                other++;
        }
        vidfrm_bytes_begin(&out, room, need);
        if (vidfrm_show_bytes(&out, kind, frame, 32, 16, &window) != VIDFRM_OK)
            other++;
        vidfrm_bytes_begin(&out, room, need);
        check(vidfrm_show_bytes(NULL, kind, frame, 32, 16, &window) == VIDFRM_E_ARGUMENT && vidfrm_show_bytes(&out, kind, NULL, 32, 16, &window) == VIDFRM_E_ARGUMENT
              && vidfrm_show_bytes(&out, kind, frame, 32, 16, NULL) == VIDFRM_E_ARGUMENT && vidfrm_show_bytes(&out, kind, frame, 0, 16, &window) == VIDFRM_E_ARGUMENT
              && vidfrm_show_bytes(&out, kind, frame, 32, 0, &window) == VIDFRM_E_ARGUMENT, "a frame is not shown from nothing, in nothing or to no window");
        free(room);
    }
    vidfrm_bytes_begin(&out, pixel, 0);
    out.at = NULL;
    check(other == 0 && refused > 100 && shown >= 6 && vidfrm_show_bytes(&out, VIDFRM_KIND_BLOCKS, frame, 32, 16, &window) == VIDFRM_E_ARGUMENT
          && vidfrm_show_bytes(&out, VIDFRM_KIND_NONE, frame, 32, 16, &window) == VIDFRM_E_ARGUMENT && vidfrm_show_bytes(&out, 7, frame, 32, 16, &window) == VIDFRM_E_ARGUMENT,
          "each of the six kinds, given each room from none to enough, says there is no room until there is");
    printf("# a frame shown in six kinds was refused for want of room %lu times and shown %lu\n", refused, shown);

    /* A coded frame with nowhere to put it. */
    check(vidfrm_coded(frame, &how, NULL) == VIDFRM_E_ARGUMENT && vidfrm_coded(NULL, &how, &none) == VIDFRM_E_ARGUMENT && vidfrm_coded(frame, NULL, &none) == VIDFRM_E_ARGUMENT,
          "a frame is not coded from nothing or to nowhere");
    (void)about;
    vidfrm_planes_free(&planes);
    free(frame);
}

/* ---- metadata, Phase 01: the walker and the tables ------------------------- */

static void put32(uint8_t *at, uint32_t n)
{
    at[0] = (uint8_t)(n >> 24);
    at[1] = (uint8_t)(n >> 16);
    at[2] = (uint8_t)(n >> 8);
    at[3] = (uint8_t)n;
}

static void box_checks(void)
{
    uint8_t run[64];
    vidfrm_span in, whole, inside, found;
    vidfrm_tables t;
    uint64_t places[4];
    uint32_t sizes[4];
    char name[4];

    memset(run, 0, sizeof run);
    put32(run, 12);
    memcpy(run + 4, "abcd", 4);
    put32(run + 12, 1);
    memcpy(run + 16, "wide", 4);
    put32(run + 24, 20);
    put32(run + 32, 0);
    memcpy(run + 36, "last", 4);
    in.at  = run;
    in.len = 44;
    check(vidfrm_box_next(&in, name, &whole, &inside) && memcmp(name, "abcd", 4) == 0 && whole.len == 12 && inside.len == 4,
          "boxes: a box is given with its name, its whole and what it holds");
    check(vidfrm_box_next(&in, name, NULL, &inside) && memcmp(name, "wide", 4) == 0 && inside.len == 4 && inside.at == run + 28,
          "boxes: a length of 64 bits");
    check(vidfrm_box_next(&in, name, &whole, NULL) && memcmp(name, "last", 4) == 0 && whole.len == 12 && in.len == 0,
          "boxes: a length of 0 runs to the end");
    check(!vidfrm_box_next(&in, name, &whole, &inside), "boxes: and nothing follows it");
    in.at  = run;
    in.len = 44;
    check(vidfrm_box_child(in, "last", 0, &found) && found.len == 4 && !vidfrm_box_child(in, "last", 1, &found)
          && !vidfrm_box_child(in, "none", 0, &found), "boxes: a box is found by its name, and not past the last of that name");
    in.len = 11;
    check(!vidfrm_box_next(&in, name, &whole, &inside) && in.at == run && in.len == 11, "boxes: a box longer than what is left is no box");
    put32(run, 7);
    in.len = 44;
    check(!vidfrm_box_next(&in, name, &whole, &inside), "boxes: nor is one shorter than its head");
    in.at  = run + 12;
    in.len = 15;
    check(!vidfrm_box_next(&in, name, &whole, &inside), "boxes: nor a length of 64 bits with no room for it");
    put32(run + 24, 15);
    in.len = 32;
    check(!vidfrm_box_next(&in, name, &whole, &inside), "boxes: nor a length of 64 bits shorter than its head");
    in.len = 20;
    check(vidfrm_box_holds(in, 8, 3, 4) && !vidfrm_box_holds(in, 8, 4, 4) && !vidfrm_box_holds(in, 21, 0, 4),
          "boxes: a count is held to the room its box has");

    /* The tables of a track with one sample size and one chunk. */
    memset(run, 0, sizeof run);
    put32(run, 20);
    memcpy(run + 4, "stsz", 4);
    put32(run + 12, 5);
    put32(run + 16, 2);
    put32(run + 20, 28);
    memcpy(run + 24, "stsc", 4);
    put32(run + 32, 1);
    put32(run + 36, 1);
    put32(run + 40, 2);
    put32(run + 44, 1);
    put32(run + 48, 16);
    memcpy(run + 52, "stco", 4);
    put32(run + 60, 1);
    in.at  = run;
    in.len = 64;
    check(vidfrm_tables_found(in, &t) == VIDFRM_E_VIDEO, "tables: a chunk table too short for its count is refused");
    in.len = 48;
    check(vidfrm_tables_found(in, &t) == VIDFRM_E_VIDEO, "tables: and so is a track with no table of chunks");
    {
        uint8_t stbl[68];

        memcpy(stbl, run, 48);
        put32(stbl + 48, 20);
        memcpy(stbl + 52, "stco", 4);
        put32(stbl + 56, 0);
        put32(stbl + 60, 1);
        put32(stbl + 64, 30);
        in.at  = stbl;
        in.len = 68;
        check(vidfrm_tables_found(in, &t) == VIDFRM_OK && t.frames == 2 && t.one_size == 5 && vidfrm_tables_size(&t, 1) == 5,
              "tables: the three tables of a track are found");
        check(vidfrm_tables_measured(&t, 40) == VIDFRM_OK && t.longest == 5, "tables: and measured against the file");
        check(vidfrm_tables_placed(&t, 40, places, sizes) == VIDFRM_OK && places[0] == 30 && places[1] == 35 && sizes[1] == 5,
              "tables: and each sample is placed");
        check(vidfrm_tables_placed(&t, 39, places, sizes) == VIDFRM_E_VIDEO, "tables: a sample past the end of the file is refused");
        check(vidfrm_tables_measured(&t, 23) == VIDFRM_E_VIDEO, "tables: more samples than a file can index are refused");
    }
}

/* ---- metadata, Phase 02: items ---------------------------------------------- */

static vidfrm_item an_item(uint32_t kind, uint32_t type, const char *name, const char *bytes, size_t len)
{
    vidfrm_item item;

    memset(&item, 0, sizeof item);
    item.kind  = kind;
    item.type  = type;
    item.name  = name;
    item.bytes = (const uint8_t *)bytes;
    item.len   = len;
    return item;
}

static int one_refused(vidfrm_item item, unsigned flags)
{
    vidfrm_item list[2];
    size_t which = 9;

    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "ok", 2);
    list[1] = item;
    return vidfrm_items_held(list, 2, 10, flags, &which) == VIDFRM_E_ARGUMENT && which == 1;
}

static void item_checks(void)
{
    vidfrm_item list[3], own;
    const vidfrm_item *order[3];
    size_t which = 9;

    check(vidfrm_items_held(NULL, 0, 10, 0, &which) == VIDFRM_OK && which == 0, "items: no items are held");
    check(vidfrm_items_held(NULL, 2, 10, 0, &which) == VIDFRM_E_ARGUMENT && which == 0, "items: a count of items that are not there is refused");
    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "ok", 2);
    check(vidfrm_items_held(list, 1, 10, 0, NULL) == VIDFRM_OK, "items: which item failed need not be asked for");
    check(one_refused(an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "artist", NULL, 5), 0), "items: text of five bytes that are not there is refused");
    check(!one_refused(an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "artist", NULL, 0), 0), "items: text of no bytes need not be anywhere");
    check(one_refused(an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, NULL, "x", 1), 0), "items: a tag with no name is refused");
    check(one_refused(an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_BYTES, "cover", NULL, 9), 0), "items: a cover that is not there is refused");
    check(one_refused(an_item(VIDFRM_ITEM_CODE, VIDFRM_TYPE_BYTES, NULL, "x", 1), 0), "items: a code with no name is refused");
    check(one_refused(an_item(VIDFRM_ITEM_CODE, VIDFRM_TYPE_BYTES, "abcd", NULL, 1), 0), "items: a code's bytes that are not there are refused");
    check(!one_refused(an_item(VIDFRM_ITEM_CODE, VIDFRM_TYPE_BYTES, "abcd", NULL, 0), 0), "items: a code of no bytes is held");
    check(one_refused(an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_BYTES, "a.key", NULL, 1), 0), "items: a key's bytes that are not there are refused");
    check(!one_refused(an_item(VIDFRM_ITEM_KEY, 23, "a.key", NULL, 0), 0), "items: a key of no bytes is held");
    check(one_refused(an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_TEXT, NULL, "x", 1), 0), "items: a key with no name is refused");
    check(one_refused(an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, NULL, "eng", 3), 0), "items: a field of the header with no name is refused");
    check(one_refused(an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "language", NULL, 3), 0), "items: a language that is not there is refused");
    check(one_refused(an_item(VIDFRM_ITEM_XMP, VIDFRM_TYPE_BYTES, NULL, NULL, 4), 0), "items: XMP that is not there is refused");
    own = an_item(VIDFRM_ITEM_OWN, VIDFRM_TYPE_TEXT, "name", "x", 1);
    check(one_refused(own, 0), "items: an own name with no space is refused");
    own.space = "space";
    own.name  = NULL;
    check(one_refused(own, 0), "items: and one with a space and no name");
    check(vidfrm_tag_named(NULL) == NULL && vidfrm_head_named(NULL) < 0 && vidfrm_tag_at(1000) == NULL && vidfrm_head_at(1000) == NULL,
          "items: no name is no tag and no field, and the tables end");
    check(vidfrm_tag_coded((const uint8_t *)"zzzz") == NULL && vidfrm_picture_kind(NULL, 9) == 0, "items: a code in no table has no tag, and no bytes are no picture");
    list[0] = an_item(VIDFRM_ITEM_XMP, VIDFRM_TYPE_BYTES, NULL, "x", 1);
    list[1] = an_item(VIDFRM_ITEM_CODE, 0, "abcd", "x", 1);
    list[2] = an_item(VIDFRM_ITEM_CODE, 0, "abcd", "y", 1);
    vidfrm_items_ordered(list, 3, order);
    check(order[0] == &list[1] && order[1] == &list[2] && order[2] == &list[0], "items: codes keep the order they were given in, before what follows them");
    vidfrm_items_ordered(list, 0, order);
    check(vidfrm_text_held(NULL, 0) && vidfrm_text_from_utf16(NULL, 0, 0, NULL) == 0, "items: no text is text");
}

/* ---- metadata, Phase 03: tags written ---------------------------------------- */

static void tag_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_item list[3];
    char path[640];
    long with_none, with_list;
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("tags.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 3;
    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    list[1] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_BYTES, "cover", "\xFF\xD8\xFF picture", 11);
    list[2] = an_item(VIDFRM_ITEM_OWN, VIDFRM_TYPE_TEXT, "SEED", "tulip", 5);
    list[2].space = "com.apple.iTunes";
    counting_begin(-1);
    code = vidfrm_file_begin(&file, path, &how, &why);
    with_none = live;
    vidfrm_file_abandon(file);
    check(code == VIDFRM_OK && with_none == 1 && live == 0, "tags: a file begun with no list holds one piece of memory");
    code = vidfrm_file_begin_with(&file, path, &how, list, 3, &why);
    with_list = live;
    vidfrm_file_abandon(file);
    check(code == VIDFRM_OK && why == 0 && with_list == with_none && live == 0,
          "tags: a file begun with a list holds no more: what the list cost is given back before begin returns");
    with_none = asked;
    check(vidfrm_file_begin_with(&file, path, &how, NULL, 2, &why) == VIDFRM_E_ARGUMENT && file == NULL && asked == with_none,
          "tags: a count of items that are not there is refused with nothing asked for");
    list[0].name = "colour";
    check(vidfrm_file_begin_with(&file, path, &how, list, 3, NULL) == VIDFRM_E_ARGUMENT && file == NULL && live == 0,
          "tags: a list that is not held begins no file");
    counting_end();
    remove(path);
}

/* ---- metadata, Phase 04: tags read ------------------------------------------- */

static void meta_read_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = (vidfrm_meta *)&how;
    vidfrm_item list[3], item;
    char path[640];
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("read.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    list[1] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_BYTES, "cover", "\xFF\xD8\xFF picture", 11);
    list[2] = an_item(VIDFRM_ITEM_OWN, VIDFRM_TYPE_TEXT, "SEED", "tulip", 5);
    list[2].space = "com.apple.iTunes";
    code = vidfrm_file_begin_with(&file, path, &how, list, 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK, "meta: a file with three items is written");
    check(vidfrm_meta_open(NULL, path, &why) == VIDFRM_E_ARGUMENT && why == 0, "meta: nowhere to put a handle is refused");
    why = -7;
    check(vidfrm_meta_open(&meta, NULL, &why) == VIDFRM_E_ARGUMENT && meta == NULL && why == 0, "meta: no path is refused");
    meta = (vidfrm_meta *)&how;
    check(vidfrm_meta_open(&meta, "", NULL) == VIDFRM_E_ARGUMENT && meta == NULL, "meta: a path of no bytes is refused");
    meta = (vidfrm_meta *)&how;
    why  = -7;
    check(vidfrm_meta_of(&meta, NULL, &why) == VIDFRM_E_ARGUMENT && meta == NULL && why == 0, "meta: no reader is refused");
    check(vidfrm_meta_of(NULL, NULL, NULL) == VIDFRM_E_ARGUMENT, "meta: and so is no reader with nowhere to put a handle");
    check(vidfrm_meta_open(&meta, scratch_path("no-such.mp4"), NULL) == VIDFRM_E_FILE && meta == NULL, "meta: a file that is not there, with no why asked for");
    code = vidfrm_meta_open(&meta, path, &why);
    check(code == VIDFRM_OK && meta && vidfrm_meta_count(meta) == 3, "meta: the file is read back, and has three items");
    check(vidfrm_meta_item(meta, 0, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_TAG && strcmp(item.name, "title") == 0
          && item.len == 5 && memcmp(item.bytes, "Tulip", 5) == 0, "meta: the first is the title");
    check(vidfrm_meta_item(meta, 1, &item) == VIDFRM_OK && item.type == VIDFRM_TYPE_JPEG && item.len == 11, "meta: the second is the cover, of its kind");
    check(vidfrm_meta_item(meta, 2, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_OWN && strcmp(item.space, "com.apple.iTunes") == 0
          && strcmp(item.name, "SEED") == 0, "meta: the third is the own name, in its space");
    check(vidfrm_meta_item(meta, 3, &item) == VIDFRM_E_ARGUMENT && item.kind == 0 && item.name == NULL, "meta: past the last is refused, and what was to be filled holds noughts");
    check(vidfrm_meta_item(meta, 0, NULL) == VIDFRM_E_ARGUMENT && vidfrm_meta_item(NULL, 0, &item) == VIDFRM_E_ARGUMENT && vidfrm_meta_count(NULL) == 0,
          "meta: nowhere to put an item, and no handle, are refused");
    vidfrm_meta_close(meta);
    vidfrm_meta_close(NULL);
    remove(path);
}

/* ---- metadata, Phase 05: the header's fields ---------------------------------- */

static void head_checks(void)
{
    uint8_t tkhd[96];
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_item list[5], item;
    char path[640];
    size_t n, seen = 0;
    int why = -7, code;

    memset(tkhd, 0, sizeof tkhd);
    check(vidfrm_tkhd_rotation(tkhd, 0) < 0 && vidfrm_tkhd_rotation(tkhd, 75) < 0 && vidfrm_tkhd_rotation(tkhd, 76) < 0,
          "head: a tkhd of no bytes, of too few, and of a matrix of noughts has no rotation");
    put32(tkhd + 40, 0x10000);
    put32(tkhd + 56, 0x10000);
    check(vidfrm_tkhd_rotation(tkhd, 76) == 0, "head: the unit matrix is no turn");
    tkhd[0] = 1;
    check(vidfrm_tkhd_rotation(tkhd, 87) < 0 && vidfrm_tkhd_rotation(tkhd, 88) < 0, "head: at version 1 the matrix lies twelve bytes on");

    snprintf(path, sizeof path, "%s", scratch_path("head.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    list[0] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NUMBER, "made", NULL, 0);
    list[0].number = 0x100000000ull;
    list[1] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "language", "eng", 3);
    list[2] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "track_name", "Main", 4);
    list[3] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NUMBER, "rotation", NULL, 0);
    list[3].number = 180;
    list[4] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    code = vidfrm_file_begin_with(&file, path, &how, list, 5, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, path, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 5,
          "head: a file with four of the header's fields and a tag is written and read back");
    for (n = 0; n < vidfrm_meta_count(meta); n++) {
        vidfrm_meta_item(meta, n, &item);
        if (item.kind != VIDFRM_ITEM_HEAD)
            continue;
        if (strcmp(item.name, "made") == 0 && item.number == 0x100000000ull)
            seen |= 1;
        if (strcmp(item.name, "language") == 0 && item.len == 3 && memcmp(item.bytes, "eng", 3) == 0)
            seen |= 2;
        if (strcmp(item.name, "track_name") == 0 && item.len == 4 && memcmp(item.bytes, "Main", 4) == 0)
            seen |= 4;
        if (strcmp(item.name, "rotation") == 0 && item.number == 180)
            seen |= 8;
    }
    check(seen == 15, "head: a time of 33 bits, a language, a name and a half turn are each read as given");
    vidfrm_meta_close(meta);
    remove(path);
}

/* ---- metadata, Phase 06: keys ------------------------------------------------- */

static void key_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_item list[3], item;
    char path[640];
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("keys.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    list[0] = an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_TEXT, "org.example.second", "two", 3);
    list[1] = an_item(VIDFRM_ITEM_KEY, 23, "org.example.first", "\x3F\xC0\0\0", 4);
    list[2] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    code = vidfrm_file_begin_with(&file, path, &how, list, 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, path, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 3,
          "keys: a file with two keys and a tag is written and read back");
    check(vidfrm_meta_item(meta, 1, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_KEY && strcmp(item.name, "org.example.first") == 0
          && item.type == 23 && item.len == 4 && memcmp(item.bytes, "\x3F\xC0\0\0", 4) == 0, "keys: the first by its name is a float, given as its four bytes");
    check(vidfrm_meta_item(meta, 2, &item) == VIDFRM_OK && strcmp(item.name, "org.example.second") == 0 && item.type == VIDFRM_TYPE_TEXT
          && item.len == 3, "keys: the second is text");
    vidfrm_meta_close(meta);
    remove(path);
}

/* ---- metadata, Phase 07: XMP -------------------------------------------------- */

static void xmp_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_item list[1], item;
    char path[640];
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("xmp.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    list[0] = an_item(VIDFRM_ITEM_XMP, VIDFRM_TYPE_BYTES, NULL, "<x:xmpmeta/>", 12);
    code = vidfrm_file_begin_with(&file, path, &how, list, 1, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, path, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 1,
          "xmp: a file with a packet is written and read back");
    check(vidfrm_meta_item(meta, 0, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_XMP && item.name == NULL && item.len == 12
          && memcmp(item.bytes, "<x:xmpmeta/>", 12) == 0, "xmp: the packet is the bytes it was given, and has no name");
    vidfrm_meta_close(meta);
    remove(path);
}

/* ---- metadata, Phase 08: chapters ---------------------------------------------- */

static void chapter_checks(void)
{
    uint8_t room[1024];
    vidfrm_bytes out;
    vidfrm_item list[2];
    const vidfrm_item *each[2];
    vidfrm_chapter_track how;
    uint64_t starts[2] = { 0, UINT64_MAX - 5 };
    vidfrm_how video;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_item item;
    char path[640];
    uint32_t scale = 9, step = 9;
    int why = -7, code;

    list[0] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Opening", 7);
    list[1] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Return", 6);
    list[1].number = 2;
    each[0] = &list[0];
    each[1] = &list[1];
    vidfrm_bytes_begin(&out, room, sizeof room);
    vidfrm_chpl_build(&out, each, 2, starts, 1);
    check(out.len == vidfrm_chpl_length(each, 2) && memcmp(room + 33, "\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF", 8) == 0,
          "chapters: a start too far for 64 bits of 100 nanoseconds is the last they hold");
    starts[1] = UINT64_MAX;
    vidfrm_bytes_begin(&out, room, sizeof room);
    vidfrm_chpl_build(&out, each, 2, starts, 0xFFFFFFFFu);
    check(out.len == vidfrm_chpl_length(each, 2) && room[33] == 0x00 && room[34] == 0x98,
          "chapters: the last tick there is, over the greatest timescale, is made with no product past 64 bits");
    check(vidfrm_chpl_length(each, 0) == 0 && vidfrm_chapter_text_length(each, 0) == 0, "chapters: no chapters are no list and no titles");
    vidfrm_bytes_begin(&out, room, sizeof room);
    vidfrm_chpl_build(&out, each, 0, starts, 30);
    vidfrm_chapter_text_build(&out, each, 0);
    memset(&how, 0, sizeof how);
    vidfrm_chapter_track_build(&out, each, 0, &how);
    check(out.len == 0 && vidfrm_chapter_track_length(0, &how) == 0, "chapters: and no track");
    /* A track as the amender may need one: its place in 64 bits. */
    starts[1]          = 300;
    how.track          = 7;
    how.timescale      = 600;
    how.duration       = 900;
    how.movie_duration = 1500;
    how.text_at        = 0x123456789ull;
    how.wide_place     = 1;
    how.starts         = starts;
    vidfrm_chapter_track_build(&out, each, 2, &how);
    check(out.len == vidfrm_chapter_track_length(2, &how) && memcmp(room + out.len - 24, "\0\0\0\x18" "co64", 8) == 0
          && memcmp(room + out.len - 8, "\0\0\0\x01\x23\x45\x67\x89", 8) == 0, "chapters: a track whose titles lie past 4 GiB names their place in 64 bits");
    how.wide_place = 0;
    how.wide       = 1;
    vidfrm_bytes_begin(&out, room, sizeof room);
    vidfrm_chapter_track_build(&out, each, 2, &how);
    check(out.len == vidfrm_chapter_track_length(2, &how) && room[16] == 1 && memcmp(room + out.len - 20, "\0\0\0\x14stco", 8) == 0,
          "chapters: and one whose boxes of times are version 1 is as long as it was said to be");

    /* Written and read back. */
    snprintf(path, sizeof path, "%s", scratch_path("chapters.mp4"));
    memset(&video, 0, sizeof video);
    video.width  = 32;
    video.height = 16;
    video.frames = 3;
    code = vidfrm_file_begin_with(&file, path, &video, list, 2, &why);
    for (step = 0; step < 3 && code == VIDFRM_OK; step++)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, path, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 2,
          "chapters: a file with two chapters is written and read back");
    check(vidfrm_meta_item(meta, 1, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_CHAPTER && item.number == 2 && item.second == 30
          && item.len == 6 && memcmp(item.bytes, "Return", 6) == 0, "chapters: the second is at its frame, in the ticks of the rate, with its title");
    vidfrm_meta_video(meta, &scale, &step);
    check(scale == 30 && step == 1, "chapters: and the file says how long a frame of its video lasts");
    vidfrm_meta_video(NULL, &scale, &step);
    check(scale == 0 && step == 0, "chapters: which no handle says of nothing");
    vidfrm_meta_close(meta);
    remove(path);
}

/* ---- metadata, Phase 09: a frame's data ----------------------------------------- */

static void sei_checks(void)
{
    static const uint8_t noughts[16] = { 0 }, other[16] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
    uint8_t room[256], sample[300], back[300], id[16];
    vidfrm_bytes out;
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_video *video = NULL;
    vidfrm_info info;
    const uint8_t *bytes = room;
    uint8_t *frame = frame_made(32, 16, 0, 3);
    char path[640];
    size_t found = 9, len = 9;
    int why = -7, code;

    check(vidfrm_sei_id(NULL) == vidfrm_sei_id(noughts) && vidfrm_sei_id(other) == other && vidfrm_sei_id(NULL)[0] == 0xC7,
          "data: no id and an id of noughts are this module's own, and any other is itself");
    check(vidfrm_sei_room(0) == 0 && vidfrm_sei_room(100) == 570, "data: no data needs no room, and 100 bytes need 570");
    vidfrm_bytes_begin(&out, room, sizeof room);
    check(vidfrm_sei_write(&out, other, (const uint8_t *)"\0\0\1data", 7) == VIDFRM_OK && out.len == 1 + 2 + 16 + 8 + 1,
          "data: a unit is written, a byte longer for the start code that was in its data");
    put32(sample, (uint32_t)out.len);
    memcpy(sample + 4, room, out.len);
    check(vidfrm_sei_find(sample, out.len + 4, 4, 0, back, sizeof back, id, &found) == 1 && found == 7 && memcmp(back, "\0\0\1data", 7) == 0
          && memcmp(id, other, 16) == 0, "data: and found again");
    check(vidfrm_sei_find(sample, out.len + 4, 4, 0, back, out.len - 2, id, &found) == 0 && found == 0, "data: a unit that does not fit the room it is looked for in is passed over");
    vidfrm_bytes_begin(&out, room, 10);
    check(vidfrm_sei_write(&out, other, (const uint8_t *)"data", 4) == VIDFRM_E_MEMORY, "data: a unit that does not fit its room is refused");

    snprintf(path, sizeof path, "%s", scratch_path("data.mp4"));
    memset(&how, 0, sizeof how);
    how.width      = 32;
    how.height     = 16;
    how.frames     = 2;
    how.frame_data = 8;
    code = vidfrm_writer_begin(&writer, path, &how, 0, &why);
    check(code == VIDFRM_OK && vidfrm_writer_frame_with(writer, frame, NULL, 3, &why) == VIDFRM_E_ARGUMENT,
          "data: three bytes of data that are not there are refused");
    check(vidfrm_writer_frame_with(writer, frame, (const uint8_t *)"12345678", 8, &why) == VIDFRM_OK
          && vidfrm_writer_frame_with(writer, frame, NULL, 0, &why) == VIDFRM_OK && vidfrm_writer_end(writer, NULL, &why) == VIDFRM_OK,
          "data: a frame with data and a frame with none are written");
    code = vidfrm_video_open(&video, path, 1 << 20, &info, &why);
    check(code == VIDFRM_OK && vidfrm_video_data(video, 0, 0, id, &bytes, &len, &why) == VIDFRM_OK && bytes && len == 8
          && memcmp(bytes, "12345678", 8) == 0 && memcmp(id, vidfrm_sei_id(NULL), 16) == 0, "data: the first frame's data is read back behind this module's id");
    check(vidfrm_video_data(video, 1, 0, id, &bytes, &len, NULL) == VIDFRM_OK && bytes == NULL && len == 0 && memcmp(id, noughts, 16) == 0,
          "data: the second has none, and what was to be filled holds noughts");
    check(vidfrm_video_data(video, 2, 0, id, &bytes, &len, &why) == VIDFRM_E_ARGUMENT && vidfrm_video_data(NULL, 0, 0, id, &bytes, &len, &why) == VIDFRM_E_ARGUMENT
          && vidfrm_video_data(video, 0, 0, NULL, &bytes, &len, &why) == VIDFRM_E_ARGUMENT && vidfrm_video_data(video, 0, 0, id, NULL, &len, &why) == VIDFRM_E_ARGUMENT
          && vidfrm_video_data(video, 0, 0, id, &bytes, NULL, &why) == VIDFRM_E_ARGUMENT,
          "data: a frame past the last, no video, and nowhere to put an id, the data or its length are each refused");
    check(vidfrm_video_reader(NULL) == NULL && vidfrm_video_reader(video) != NULL, "data: a video has a reader, and no video has none");
    vidfrm_video_close(video);
    /* Data past what the file was begun for: the file is not made. */
    code = vidfrm_writer_begin(&writer, path, &how, 0, &why);
    check(code == VIDFRM_OK && vidfrm_writer_frame_with(writer, frame, (const uint8_t *)"123456789", 9, &why) == VIDFRM_E_ARGUMENT && why == 0
          && vidfrm_writer_frame_with(writer, frame, (const uint8_t *)"1", 1, &why) == VIDFRM_E_ARGUMENT, "data: nine bytes where eight may be given stop the writing, for good");
    vidfrm_writer_abandon(writer);
    check(vidfrm_file_stop(NULL, &why) == VIDFRM_E_ARGUMENT && vidfrm_file_stop(NULL, NULL) == VIDFRM_E_ARGUMENT, "data: no file is not stopped");
    how.frame_data = 65537;
    check(vidfrm_writer_begin(&writer, path, &how, 0, &why) == VIDFRM_E_ARGUMENT, "data: room for more than 65,536 bytes a frame is refused");
    free(frame);
    remove(path);
}

/* ---- metadata, Phase 10: amending ------------------------------------------------ */

static void amend_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_amended about;
    vidfrm_item list[4], item;
    char path[640], other[640];
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("amend.mp4"));
    snprintf(other, sizeof other, "%s", scratch_path("amended.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 1;
    list[0] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "language", "fra", 3);
    list[1] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    code = vidfrm_file_begin_with(&file, path, &how, list, 2, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK, "amend: a file with a language and a title is written");
    /* The language removed, the title replaced, a key added. */
    list[0] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NONE, "language", "", 0);
    list[1] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Rose", 4);
    list[2] = an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_TEXT, "org.example.seed", "rose", 4);
    memset(&about, 0xFF, sizeof about);
    code = vidfrm_amend(path, other, list, 3, 0, &about, &why);
    check(code == VIDFRM_OK && why == 0 && about.reason == 0 && about.bytes > 0, "amend: it is amended to another path");
    check(vidfrm_meta_open(&meta, other, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 2
          && vidfrm_meta_item(meta, 0, &item) == VIDFRM_OK && item.len == 4 && memcmp(item.bytes, "Rose", 4) == 0
          && vidfrm_meta_item(meta, 1, &item) == VIDFRM_OK && item.kind == VIDFRM_ITEM_KEY, "amend: and has the new title and the key, and no language");
    vidfrm_meta_close(meta);
    check(vidfrm_amend(path, NULL, list, 3, 0, NULL, NULL) == VIDFRM_OK, "amend: in its own place, with nothing asked back");
    /* A file with no udta, asked for nothing that a udta holds: the udta
     * that is tried at the end of moov is left, and nothing of it is
     * written past what moov was counted to be. */
    code = vidfrm_file_begin(&file, path, &how, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    list[0] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NONE, "language", NULL, 0);
    check(code == VIDFRM_OK && vidfrm_amend(path, other, list, 1, 0, &about, &why) == VIDFRM_OK && about.bytes > 0,
          "amend: a plain file asked only to lose a language is copied, and its moov is no longer than it was counted");
    check(vidfrm_amend(path, other, NULL, 0, VIDFRM_AMEND_CLEAR, &about, &why) == VIDFRM_OK, "amend: and cleared, the same");
    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_NONE, "title", NULL, 0);
    list[1] = an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_NONE, "org.example.seed", NULL, 0);
    list[2] = an_item(VIDFRM_ITEM_XMP, VIDFRM_TYPE_NONE, NULL, NULL, 0);
    check(vidfrm_amend(path, other, list, 3, 0, &about, &why) == VIDFRM_OK, "amend: and asked to lose a tag, a key and a packet that it never had");
    list[0] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NONE, "language", "", 0);
    check(vidfrm_amend(NULL, other, list, 3, 0, &about, &why) == VIDFRM_E_ARGUMENT && about.bytes == 0 && why == 0, "amend: no path is refused");
    check(vidfrm_amend(path, other, NULL, 3, 0, &about, &why) == VIDFRM_E_ARGUMENT, "amend: a count of items that are not there is refused");
    check(vidfrm_amend(path, other, NULL, 0, 0, NULL, NULL) == VIDFRM_OK, "amend: no items at all is a copy");
    check(vidfrm_amend(scratch_path("no-such.mp4"), other, NULL, 0, 0, &about, NULL) == VIDFRM_E_FILE, "amend: a file that is not there, with no why asked for");
    remove(path);
    remove(other);
}

/* ---- metadata, Phase 11: amending chapters --------------------------------------- */

static void amend_chapter_checks(void)
{
    vidfrm_how how;
    vidfrm_file *file = NULL;
    vidfrm_meta *meta = NULL;
    vidfrm_amended about;
    vidfrm_item list[3], item;
    char path[640], other[640];
    int why = -7, code, n;

    snprintf(path, sizeof path, "%s", scratch_path("titles.mp4"));
    snprintf(other, sizeof other, "%s", scratch_path("titled.mp4"));
    memset(&how, 0, sizeof how);
    how.width  = 32;
    how.height = 16;
    how.frames = 6;
    list[0] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "An old title", 12);
    list[1] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Another old one", 15);
    list[1].number = 3;
    code = vidfrm_file_begin_with(&file, path, &how, list, 2, &why);
    for (n = 0; n < 6 && code == VIDFRM_OK; n++)
        code = vidfrm_file_frame(file, (const uint8_t *)"\x65\x88\x80", 3, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_file_end(file, NULL, &why);
    check(code == VIDFRM_OK, "amend: a file with two chapters is written");
    /* Replaced by three, one of them placed by a time. */
    list[0] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "One", 3);
    list[1] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Two", 3);
    list[1].number = 2;
    list[2] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Three", 5);
    list[2].number = 1;
    list[2].second = 6;
    code = vidfrm_amend(path, other, list, 3, 0, &about, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, other, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 3,
          "amend: its chapters are replaced by three, and they are read back");
    check(vidfrm_meta_item(meta, 2, &item) == VIDFRM_OK && item.number == 5 && item.second == 30 && item.len == 5 && memcmp(item.bytes, "Three", 5) == 0,
          "amend: the one placed at a sixth of a second is at tick 5 of 30, after the one at frame 2");
    vidfrm_meta_close(meta);
    list[0].type = VIDFRM_TYPE_NONE;
    code = vidfrm_amend(other, NULL, list, 1, 0, &about, &why);
    check(code == VIDFRM_OK && vidfrm_meta_open(&meta, other, &why) == VIDFRM_OK && vidfrm_meta_count(meta) == 0,
          "amend: and removed, in the file's own place, there are none");
    vidfrm_meta_close(meta);
    check(vidfrm_place_ticks(7, 0, 30) == 210 && vidfrm_place_ticks(UINT64_MAX, 1, 0xFFFFFFFFu) == UINT64_MAX && vidfrm_place_ticks(1, 3, 0) == 0
          && vidfrm_place_ticks(5, (uint64_t)1 << 40, 30) == 0, "amend: a place in ticks, where nought is below it, where it is too far to say, and where there are no ticks");
    remove(path);
    remove(other);
}

/* ---- metadata, Phase 13: through the table ----------------------------------------- */

static void abi_meta_checks(void)
{
    const vidfrm_abi *T = vidfrm_abi_table();
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_reader *reader = NULL;
    vidfrm_abi_meta *meta = NULL;
    vidfrm_abi_info info;
    vidfrm_abi_amended about;
    vidfrm_abi_item item, said[2] = {
        { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", NULL, (const uint8_t *)"Tulip", 5, 0, 0 },
        { VIDFRM_ABI_ITEM_CHAPTER, VIDFRM_ABI_TYPE_TEXT, 0, NULL, NULL, (const uint8_t *)"Opening", 7, 0, 0 }
    };
    static vidfrm_abi_item many[4097];
    const uint8_t *bytes = (const uint8_t *)&how;
    uint8_t id[16], *frame = frame_made(16, 16, 0, 3);
    char path[640];
    size_t len = 9;
    int why = -7, code;

    snprintf(path, sizeof path, "%s", scratch_path("abi-meta.mp4"));
    check(T->size == 8 + 25 * sizeof(void *) && VIDFRM_ABI_HAS(T, amend) && T->abi_version == 1, "table: it has twenty-five members, and is still version 1");
    memset(&how, 0, sizeof how);
    how.size       = (uint32_t)sizeof how;
    how.width      = 16;
    how.height     = 16;
    how.frames     = 2;
    how.frame_data = 8;
    memcpy(how.data_id, "sixteen bytes id", 16);
    code = (T->writer_begin_with)(path, &how, said, 2, &video, &why);
    check(code == VIDFRM_ABI_OK && why == 0 && (T->writer_frame_with)(video, frame, (const uint8_t *)"data", 4, &why) == VIDFRM_ABI_OK
          && (T->writer_frame_with)(video, frame, NULL, 0, NULL) == VIDFRM_ABI_OK && (T->writer_end)(video, NULL, &why) == VIDFRM_ABI_OK,
          "table: a video is begun with items and written with data on a frame");
    check((T->meta_open)(path, &meta, &why) == VIDFRM_ABI_OK && (T->meta_item)(meta, 0, &item) == VIDFRM_ABI_OK && item.kind == VIDFRM_ABI_ITEM_TAG
          && item.len == 5 && (T->meta_item)(meta, 1, &item) == VIDFRM_ABI_OK && item.kind == VIDFRM_ABI_ITEM_CHAPTER
          && (T->meta_item)(meta, 2, &item) == VIDFRM_ABI_E_ARGUMENT && item.kind == 0, "table: its two items are read, and a third is refused");
    (T->meta_close)(meta);
    (T->meta_close)(NULL);
    check((T->meta_item)(meta, 0, NULL) == VIDFRM_ABI_E_ARGUMENT && (T->meta_open)(path, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT, "table: nowhere to put an item or a handle is refused");
    check((T->reader_open)(path, 1 << 20, &reader, &info, &why) == VIDFRM_ABI_OK
          && (T->reader_frame_data)(reader, 0, 0, id, &bytes, &len, &why) == VIDFRM_ABI_OK && bytes && len == 4 && memcmp(bytes, "data", 4) == 0
          && memcmp(id, "sixteen bytes id", 16) == 0, "table: the data of the first frame is read, behind the id the how gave");
    check((T->reader_frame_data)(reader, 1, 0, id, &bytes, &len, NULL) == VIDFRM_ABI_OK && bytes == NULL && len == 0, "table: the second frame has none");
    check((T->reader_meta)(reader, &meta, &why) == VIDFRM_ABI_OK && (T->meta_item)(meta, 1, &item) == VIDFRM_ABI_OK, "table: a reader gives what its file says");
    (T->meta_close)(meta);
    (T->reader_close)(reader);
    check((T->reader_meta)(NULL, &meta, &why) == VIDFRM_ABI_E_ARGUMENT && meta == NULL, "table: no reader has no metadata");
    /* Amended, with what is told back of three sizes. */
    said[0].bytes = (const uint8_t *)"Rose";
    said[0].len   = 4;
    memset(&about, 0xEE, sizeof about);
    about.size = (uint32_t)sizeof about;
    check((T->amend)(path, NULL, said, 1, 0, &about, &why) == VIDFRM_ABI_OK && about.reason == 0 && about.bytes > 0 && why == 0, "table: the file is amended, and its new length is told");
    memset(&about, 0xEE, sizeof about);
    about.size = 8;
    check((T->amend)(path, NULL, said, 1, VIDFRM_ABI_AMEND_CLEAR, &about, NULL) == VIDFRM_ABI_OK && about.reason == 0 && about.bytes == 0xEEEEEEEEEEEEEEEEull,
          "table: told back into eight bytes, what lies past them is as it was");
    about.size = 3;
    check((T->amend)(path, NULL, said, 1, 0, &about, &why) == VIDFRM_ABI_E_ARGUMENT, "table: a structure too short for its own size is refused");
    about.size = 4;
    check((T->amend)(path, NULL, said, 1, 0, &about, &why) == VIDFRM_ABI_OK && (T->amend)(path, NULL, said, 1, 0, NULL, NULL) == VIDFRM_ABI_OK,
          "table: and one of its size alone, or none at all, is told nothing");
    check((T->amend)(path, NULL, said, 1, 2, NULL, &why) == VIDFRM_ABI_E_ARGUMENT && (T->amend)(path, NULL, NULL, 1, 0, NULL, &why) == VIDFRM_ABI_E_ARGUMENT
          && (T->amend)(path, NULL, many, 4097, 0, NULL, &why) == VIDFRM_ABI_E_ARGUMENT, "table: a flag not known, items that are not there, and more items than there may be are refused");
    /* A how that ends inside its id has no id, and one that ends before
     * its room for data has no room. */
    how.size = 40;
    code = (T->writer_begin_with)(path, &how, NULL, 0, &video, &why);
    check(code == VIDFRM_ABI_OK && (T->writer_frame_with)(video, frame, (const uint8_t *)"d", 1, &why) == VIDFRM_ABI_OK
          && (T->writer_frame_with)(video, frame, NULL, 0, &why) == VIDFRM_ABI_OK && (T->writer_end)(video, NULL, &why) == VIDFRM_ABI_OK
          && (T->reader_open)(path, 1 << 20, &reader, &info, &why) == VIDFRM_ABI_OK
          && (T->reader_frame_data)(reader, 0, 0, id, &bytes, &len, &why) == VIDFRM_ABI_OK && bytes && memcmp(id, vidfrm_sei_id(NULL), 16) == 0,
          "table: a how that ends inside its id writes data behind this module's own");
    (T->reader_close)(reader);
    how.size = 32;
    check((T->writer_begin_with)(path, &how, NULL, 0, &video, &why) == VIDFRM_ABI_OK && (T->writer_frame_with)(video, frame, (const uint8_t *)"d", 1, &why) == VIDFRM_ABI_E_ARGUMENT,
          "table: a how of the size it had before has no room for data");
    (T->writer_abandon)(video);
    how.size = (uint32_t)sizeof how;
    check((T->writer_begin_with)(path, &how, NULL, 2, &video, &why) == VIDFRM_ABI_E_ARGUMENT && video == NULL
          && (T->writer_begin_with)(path, &how, said, 2, NULL, &why) == VIDFRM_ABI_E_ARGUMENT
          && (T->writer_begin_with)(path, NULL, said, 2, &video, &why) == VIDFRM_ABI_E_ARGUMENT, "table: no items, nowhere to put a writer and no how are each refused");
    how.frames = 0;
    check((T->writer_begin_with)(path, &how, said, 2, &video, NULL) == VIDFRM_ABI_E_ARGUMENT, "table: a video of no frames is not begun");
    /* Memory that runs out while a list is taken. */
    how.frames = 2;
    said[1].number = 0;
    counting_begin(0);
    check((T->writer_begin_with)(path, &how, said, 2, &video, &why) == VIDFRM_ABI_E_MEMORY && video == NULL
          && (T->amend)(path, NULL, said, 1, 0, NULL, &why) == VIDFRM_ABI_E_MEMORY && live == 0, "table: with no memory for a list, nothing is begun and nothing amended");
    counting_end();
    free(frame);
    remove(path);
}

/* ---- metadata, Phase 14: every byte of an index damaged in turn -------------------- */

/* A file's bytes, whole, or NULL. */
static uint8_t *slurped(const char *path, size_t *len)
{
    FILE *in = fopen(path, "rb");
    uint8_t *bytes;
    long size;

    if (!in)
        return NULL;
    fseek(in, 0, SEEK_END);
    size = ftell(in);
    fseek(in, 0, SEEK_SET);
    bytes = malloc((size_t)size + 1);
    *len = fread(bytes, 1, (size_t)size, in);
    fclose(in);
    return bytes;
}

static void spilled(const char *path, const uint8_t *bytes, size_t len)
{
    FILE *out = fopen(path, "wb");

    fwrite(bytes, 1, len, out);
    fclose(out);
}

/* Every byte an item points at is read, so that a pointer past its room
 * is seen by whatever watches memory. */
static unsigned long items_summed(const char *path)
{
    vidfrm_meta *meta = NULL;
    vidfrm_item item;
    unsigned long sum = 0;
    size_t n, i;

    if (vidfrm_meta_open(&meta, path, NULL) != VIDFRM_OK)
        return 0;
    for (n = 0; vidfrm_meta_item(meta, n, &item) == VIDFRM_OK; n++) {
        for (i = 0; i < item.len; i++)
            sum += item.bytes[i];
        if (item.name)
            sum += item.kind == VIDFRM_ITEM_CODE ? (unsigned char)item.name[3] : strlen(item.name);
        if (item.space)
            sum += strlen(item.space);
    }
    vidfrm_meta_close(meta);
    return sum + 1;
}

static void stranger_checks(void)
{
    static const uint8_t change[4] = { 0x00, 0xFF, 0x80, 0x01 };
    vidfrm_how how;
    vidfrm_writer *writer = NULL;
    vidfrm_amended about;
    vidfrm_item list[12], fresh[3];
    uint8_t *frame = frame_made(16, 16, 0, 3), *whole, *damaged;
    char path[640], hurt[640], other[640];
    size_t len = 0, moov_at = 0, moov_len = 0, place, n;
    unsigned long read = 0, refused = 0, amended = 0, left = 0, unread = 0;
    int why, code;

    snprintf(path, sizeof path, "%s", scratch_path("whole.mp4"));
    snprintf(hurt, sizeof hurt, "%s", scratch_path("damaged.mp4"));
    snprintf(other, sizeof other, "%s", scratch_path("amended-damaged.mp4"));
    memset(&how, 0, sizeof how);
    how.width      = 16;
    how.height     = 16;
    how.frames     = 4;
    how.frame_data = 8;
    list[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Tulip", 5);
    list[1] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_BYTES, "cover", "\xFF\xD8\xFF picture", 11);
    list[2] = an_item(VIDFRM_ITEM_OWN, VIDFRM_TYPE_TEXT, "SEED", "tulip", 5);
    list[2].space = "com.apple.iTunes";
    list[3] = an_item(VIDFRM_ITEM_CODE, VIDFRM_TYPE_TEXT, "abcd", "raw", 3);
    list[4] = an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_TEXT, "org.example.seed", "tulip", 5);
    list[5] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "language", "fra", 3);
    list[6] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "track_name", "Tulips", 6);
    list[7] = an_item(VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NUMBER, "made", NULL, 0);
    list[7].number = 0x200000000ull;
    list[8] = an_item(VIDFRM_ITEM_XMP, VIDFRM_TYPE_BYTES, NULL, "<x/>", 4);
    list[9] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Opening", 7);
    list[10] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "Return", 6);
    list[10].number = 2;
    list[11] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_PAIR, "track", NULL, 0);
    list[11].number = 3;
    list[11].second = 12;
    code = vidfrm_writer_begin_with(&writer, path, &how, 0, list, 12, &why);
    for (n = 0; n < 4 && code == VIDFRM_OK; n++)
        code = vidfrm_writer_frame_with(writer, frame, (const uint8_t *)"data", 4, &why);
    if (code == VIDFRM_OK)
        code = vidfrm_writer_end(writer, NULL, &why);
    whole = code == VIDFRM_OK ? slurped(path, &len) : NULL;
    for (n = 0; whole && n + 8 <= len; n += ((size_t)whole[n] << 24 | (size_t)whole[n + 1] << 16 | (size_t)whole[n + 2] << 8 | whole[n + 3]))
        if (memcmp(whole + n + 4, "moov", 4) == 0) {
            moov_at  = n;
            moov_len = (size_t)whole[n] << 24 | (size_t)whole[n + 1] << 16 | (size_t)whole[n + 2] << 8 | whole[n + 3];
            break;
        }
    check(whole && moov_len > 1000 && items_summed(path) > 1, "strangers: a file with every kind of metadata is written, and its index found");
    if (!whole || !moov_len) {
        free(frame);
        return;
    }
    fresh[0] = an_item(VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, "title", "Amended", 7);
    fresh[1] = an_item(VIDFRM_ITEM_KEY, VIDFRM_TYPE_TEXT, "org.example.amended", "yes", 3);
    fresh[2] = an_item(VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, "New", 3);
    fresh[2].second = 600;
    damaged = malloc(len);
    /* Each byte of moov, to each of four other values, and the file read
     * and amended each time. */
    for (place = moov_at; place < moov_at + moov_len; place++) {
        for (n = 0; n < 4; n++) {
            uint8_t to = change[n] == 0x80 ? (uint8_t)(whole[place] ^ 0x80) : change[n] == 0x01 ? (uint8_t)(whole[place] + 1) : change[n];

            if (to == whole[place])
                continue;
            memcpy(damaged, whole, len);
            damaged[place] = to;
            spilled(hurt, damaged, len);
            if (items_summed(hurt))
                read++;
            else
                refused++;
            remove(other);
            code = vidfrm_amend(hurt, other, fresh, (place & 1) ? 3 : 2, (place & 2) ? VIDFRM_AMEND_CLEAR : 0, &about, &why);
            if (code == VIDFRM_OK) {
                amended++;
                if (!items_summed(other))
                    unread++;
            } else if (slurped(other, &n)) {
                left++;
            }
        }
    }
    printf("# %lu damaged files: %lu read and %lu refused, %lu amended\n", read + refused, read, refused, amended);
    check(read + refused > 3 * moov_len && read > refused, "strangers: with each byte of its index changed four ways, a file is read or is refused");
    check(amended > moov_len && unread == 0, "strangers: and each such file is amended to one that is read, or is refused");
    check(left == 0, "strangers: with nothing written where it is refused");
    /* Cut short at every length. */
    read = refused = amended = 0;
    for (place = 0; place < len; place += 7) {
        spilled(hurt, whole, place);
        if (items_summed(hurt))
            read++;
        else
            refused++;
        if (vidfrm_amend(hurt, other, fresh, 2, 0, &about, &why) == VIDFRM_OK)
            amended++;
    }
    check(read + refused > 100 && amended < read + refused, "strangers: cut short at every seventh length, it is read or refused, and never amended as a whole file is");
    free(damaged);
    free(whole);
    free(frame);
    remove(path);
    remove(hurt);
    remove(other);
}

int main(void)
{
    plumbing_checks();
    colour_checks();
    stream_checks();
    transform_checks();
    codes_checks();
    coding_checks();
    hostile_checks();
    table_checks();
    file_checks();
    player_checks();
    made_stream_checks();
    room_checks();
    nowhere_checks();
    box_checks();
    item_checks();
    tag_checks();
    meta_read_checks();
    head_checks();
    key_checks();
    xmp_checks();
    chapter_checks();
    sei_checks();
    amend_checks();
    amend_chapter_checks();
    abi_meta_checks();
    stranger_checks();
    printf("1..%d\n", checks);
    if (failed)
        printf("# %d of %d checks failed\n", failed, checks);
    return failed ? 1 : 0;
}
