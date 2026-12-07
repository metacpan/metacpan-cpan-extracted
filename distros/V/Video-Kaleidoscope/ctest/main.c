/* The engine's own harness: every check here is made with no perl at all.
 * It prints what a test harness reads, and ends with the count of checks
 * that failed, held to 1.
 *
 * Built plain, the engine has no table of Video::Frames and meets its own
 * table of refusals. Built with -DKALEID_WITH_FRAMES and the sources of
 * Video::Frames beside it, it has a real one. */
#include "kaleid/kaleid.h"
#include "kaleid/frames.h"
#include "kaleid/random.h"
#include "kaleid/fixed.h"
#include "kaleid/fold.h"
#include "kaleid/colour.h"
#include "kaleid/shape.h"
#include "kaleid/scene.h"
#include "kaleid/kaleidoscope.h"

#ifdef KALEID_WITH_FRAMES
#include "vidfrm/vidfrm.h"
#include "vidfrm/file.h"
#include "vidfrm/abi.h"
#include <fcntl.h>
#include <sys/stat.h>
#ifndef _WIN32
#include <unistd.h>
#endif
#endif

#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
    if (held)
        live--;
    free(held);
}

static const kaleid_allocator counting = { counting_take, counting_give };

static void counting_begins(long fail)
{
    fail_after  = fail;
    asked       = 0;
    live        = 0;
    asked_bytes = 0;
    kaleid_set_allocator(&counting);
}

/* A generator of the harness's own. */
static uint64_t drawn_state = UINT64_C(0x20261205);

static uint32_t drawn(uint32_t below)
{
    drawn_state = drawn_state * UINT64_C(6364136223846793005) + UINT64_C(1442695040888963407);
    return below ? (uint32_t)(drawn_state >> 33) % below : 0;
}

/* ---- phase 16: the plumbing --------------------------------------------------- */

static void plumbing_checks(void)
{
    const vidfrm_abi *none;
    vidfrm_abi_planes planes;
    vidfrm_abi_how how;
    vidfrm_abi_info info;
    vidfrm_abi_written written;
    vidfrm_abi_show show;
    vidfrm_abi_writer *writer = (vidfrm_abi_writer *)&how;
    vidfrm_abi_reader *reader = (vidfrm_abi_reader *)&how;
    vidfrm_abi_player *player = (vidfrm_abi_player *)&how;
    uint8_t pixel[4] = { 1, 2, 3, 4 };
    uint32_t wide = 7, high = 7;
    int code, why = -1, key = -1, refusals = 0, same = 0, i, j;
    void *held;

    for (i = 0; i < KALEID_E_COUNT; i++) {
        const char *said = kaleid_error_message(i);

        if (!said || !said[0])
            same++;
        for (j = 0; j < i; j++)
            if (strcmp(said, kaleid_error_message(j)) == 0)
                same++;
    }
    check(same == 0, "there are words for every answer, and no two answers share them");
    check(kaleid_error_message(-1) && kaleid_error_message(KALEID_E_COUNT) && kaleid_error_message(INT_MAX)
          && strcmp(kaleid_error_message(-1), kaleid_error_message(INT_MAX)) == 0, "and words for a number that is no answer");

    counting_begins(-1);
    held = kaleid_take(100);
    check(held && asked == 1 && live == 1 && ((unsigned char *)held)[99] == 0xA5, "an allocator put in the engine's place is the one asked");
    kaleid_give(held);
    kaleid_give(NULL);
    check(live == 0, "and the one given back to");
    counting_begins(0);
    check(kaleid_take(100) == NULL && asked == 1, "one that fails is seen to fail");
    kaleid_set_allocator(NULL);
    asked = 0;
    held = kaleid_take(100);
    check(held && asked == 0, "and with the C library's put back it is not asked again");
    kaleid_give(held);

    /* The table of refusals: what a program meets that went on after this
     * module could not have Video::Frames. Every member refuses, and
     * leaves nothing for a caller to follow. */
    kaleid_set_frames(NULL);
    none = kaleid_frames();
    check(none != NULL && !kaleid_frames_had(), "with no table of Video::Frames there is a table of refusals");
    check(none->abi_version == VIDFRM_ABI_VERSION && none->size == sizeof(vidfrm_abi), "of this version and size");
    check((none->error_message)(VIDFRM_ABI_E_ARGUMENT) && (none->error_message)(999), "it has words for an answer");
    memset(&planes, 0x55, sizeof planes);
    code = (none->planes_from_rgba)(pixel, 2, 2, &planes);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && planes.y == NULL && planes.cb == NULL && planes.cr == NULL;
    memset(&planes, 0, sizeof planes);
    refusals += (none->rgba_from_planes)(&planes, pixel) == VIDFRM_ABI_E_ARGUMENT;
    (none->free_planes)(&planes);
    memset(&how, 0, sizeof how);
    memset(&planes, 0x55, sizeof planes);
    code = (none->coded)(pixel, &how, &planes);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && planes.y == NULL;
    code = (none->writer_begin)("nowhere.mp4", &how, &writer, &why);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && writer == NULL && why == 0;
    refusals += (none->writer_frame)(NULL, pixel, &why) == VIDFRM_ABI_E_ARGUMENT;
    memset(&written, 0x55, sizeof written);
    code = (none->writer_end)(NULL, &written, &why);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && written.bytes == 0 && written.frames == 0;
    (none->writer_abandon)(NULL);
    memset(&info, 0x55, sizeof info);
    code = (none->reader_open)("nowhere.mp4", 16, &reader, &info, &why);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && reader == NULL && info.frames == 0;
    memset(&planes, 0x55, sizeof planes);
    code = (none->reader_frame)(NULL, 0, &planes);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && planes.y == NULL;
    (none->reader_close)(NULL);
    memset(&show, 0, sizeof show);
    code = (none->player_begin)(&show, &player);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && player == NULL;
    (none->player_size)(NULL, &wide, &high);
    refusals += wide == 0 && high == 0;
    code = (none->player_frame)(NULL, pixel, 1, 1, &key);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && key == 0;
    (none->player_end)(NULL);
    refusals += (none->player_next)(NULL) == 0;
    check(refusals == 12, "every member of it refuses, and hands back nothing to follow");
    /* With NULL where an answer would be put, a refusal is still one. */
    check((none->writer_begin)("nowhere.mp4", &how, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->reader_open)("nowhere.mp4", 16, NULL, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->player_begin)(&show, NULL) == VIDFRM_ABI_E_ARGUMENT && (none->writer_end)(NULL, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT,
          "and with nowhere to put what it hands back");
    check((none->planes_from_rgba)(pixel, 2, 2, NULL) == VIDFRM_ABI_E_ARGUMENT && (none->coded)(pixel, &how, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->writer_frame)(NULL, pixel, NULL) == VIDFRM_ABI_E_ARGUMENT && (none->reader_frame)(NULL, 0, NULL) == VIDFRM_ABI_E_ARGUMENT,
          "for planes, for a frame written and for a frame read as well");
    (none->player_size)(NULL, NULL, NULL);
    (none->player_frame)(NULL, pixel, 1, 1, NULL);
}

/* ---- phase 17: random numbers and fixed point -------------------------------- */

static void random_checks(void)
{
    kaleid_stream a, b;
    FILE *vectors = fopen("t/data/random/vectors.txt", "r");
    uint64_t state;
    unsigned long over = 0, counts[3] = { 0, 0, 0 };
    int i, lines = 0, wrong = 0, least = 0, most = 0;

    if (vectors) {
        char name[32], hex[32];

        while (fscanf(vectors, "%31s %31s", name, hex) == 2) {
            uint64_t seed = strtoull(hex, NULL, 16);
            int split = strcmp(name, "splitmix64") == 0;

            lines++;
            state = seed;
            kaleid_stream_seeded(&a, seed);
            for (i = 0; i < 1000; i++) {
                uint64_t want, got = split ? kaleid_splitmix(&state) : kaleid_stream_next(&a);

                if (fscanf(vectors, "%31s", hex) != 1)
                    break;
                want = strtoull(hex, NULL, 16);
                if (want != got)
                    wrong++;
            }
            if (i != 1000)
                wrong++;
        }
        fclose(vectors);
        check(lines == 16 && wrong == 0, "SplitMix64 and xoshiro256** give their authors' first thousand numbers for eight seeds");
    } else {
        printf("# the vectors of the generators are not here, and are not held to\n");
    }
    check(kaleid_fnv1a(KALEID_FNV_BEGIN, (const uint8_t *)"", 0) == UINT64_C(0xcbf29ce484222325)
          && kaleid_fnv1a(KALEID_FNV_BEGIN, (const uint8_t *)"a", 1) == UINT64_C(0xaf63dc4c8601ec8c)
          && kaleid_fnv1a(KALEID_FNV_BEGIN, (const uint8_t *)"foobar", 6) == UINT64_C(0x85944171f73967e8), "FNV-1a gives its published vectors");
    kaleid_stream_begin(&a, "ab", (const uint8_t *)"c", 1);
    kaleid_stream_begin(&b, "a", (const uint8_t *)"bc", 2);
    check(kaleid_stream_next(&a) != kaleid_stream_next(&b), "the name ab with the seed c is another stream than a with bc");
    kaleid_stream_begin(&a, "shapes", NULL, 0);
    kaleid_stream_begin(&b, "shapes", (const uint8_t *)"", 0);
    check(kaleid_stream_next(&a) == kaleid_stream_next(&b), "a seed of no bytes is a seed, given as NULL or not");
    kaleid_stream_begin(&a, "below", (const uint8_t *)"seed", 4);
    for (i = 0; i < 1000000; i++) {
        uint32_t value = kaleid_stream_below(&a, 3);

        if (value >= 3)
            over++;
        else
            counts[value]++;
    }
    check(over == 0 && counts[0] > 330000 && counts[0] < 336667 && counts[1] > 330000 && counts[1] < 336667 && counts[2] > 330000 && counts[2] < 336667,
          "a million numbers below 3 are below it, and each comes up a third of the time");
    check(kaleid_stream_below(&a, 0) == 0 && kaleid_stream_below(&a, 1) == 0 && kaleid_stream_below(&a, UINT32_MAX) < UINT32_MAX, "below 0, 1 and the largest number");
    check(!kaleid_below_kept(UINT64_MAX, 3) && kaleid_below_kept(UINT64_MAX - 1, 3) && kaleid_below_kept(UINT64_MAX, 16)
          && !kaleid_below_kept(UINT64_MAX - 5, 10) && kaleid_below_kept(UINT64_MAX - 6, 10) && kaleid_below_kept(0, 0),
          "64 bits at and above the largest multiple of n are thrown away");
    for (i = 0; i < 100000; i++) {
        int32_t value = kaleid_stream_between(&a, INT32_MIN, INT32_MAX);

        if (!i || value < least)
            least = value;
        if (!i || value > most)
            most = value;
    }
    check(least < -2000000000 && most > 2000000000 && kaleid_stream_between(&a, 9, 2) == 9 && kaleid_stream_between(&a, -5, -5) == -5
          && kaleid_stream_between(&a, INT32_MAX - 1, INT32_MAX) >= INT32_MAX - 1 && kaleid_stream_between(&a, INT32_MIN, INT32_MIN + 1) <= INT32_MIN + 1,
          "a number between two, across all of 32 bits and at each end of them");
}

static void fixed_checks(void)
{
    int i, wrong = 0;
    uint32_t last;

    check(kaleid_sin(0) == 0 && kaleid_sin(0x40000000u) == KALEID_SINE_ONE && kaleid_sin(0x80000000u) == 0 && kaleid_sin(0xC0000000u) == -KALEID_SINE_ONE
          && kaleid_cos(0) == KALEID_SINE_ONE && kaleid_cos(0x40000000u) == 0, "the sine and cosine at each quarter of a turn");
    for (i = 0; i < 10000; i++) {
        uint32_t turn = drawn(0x80000000u) * 2 + drawn(2);

        if (kaleid_sin(turn) != -kaleid_sin(turn + 0x80000000u) || kaleid_sin(turn) != -kaleid_sin(0u - turn)
            || kaleid_cos(turn) != kaleid_sin(turn + 0x40000000u) || kaleid_sin(turn) > KALEID_SINE_ONE || kaleid_sin(turn) < -KALEID_SINE_ONE)
            wrong++;
    }
    check(wrong == 0, "the sine of a turn and of that turn and a half are each other's negative, for 10,000 turns");
    check(kaleid_sine_table(0) == 0 && kaleid_sine_table(1024) == KALEID_SINE_ONE && kaleid_sine_table(1025) == 0 && kaleid_sine_table(512) == 759250125,
          "the table's ends and its middle");
    check(kaleid_mul(98304, 131072) == 196608 && kaleid_mul(1, 32768) == 1 && kaleid_mul(-1, 32768) == 0 && kaleid_mul(INT32_MAX, INT32_MAX) == INT32_MAX
          && kaleid_mul(INT32_MIN, INT32_MAX) == INT32_MIN && kaleid_mul(INT32_MIN, INT32_MIN) == INT32_MAX && kaleid_mul(INT32_MIN, 65536) == INT32_MIN,
          "multiplying, rounded half up and held to 32 bits at the extremes");
    check(kaleid_div(65536, 196608) == 21845 && kaleid_div(1, 131072) == 1 && kaleid_div(-1, 131072) == 0 && kaleid_div(5, 0) == 0
          && kaleid_div(INT32_MAX, 1) == INT32_MAX && kaleid_div(INT32_MIN, 1) == INT32_MIN && kaleid_div(INT32_MIN, -1) == INT32_MAX
          && kaleid_div(INT32_MIN, INT32_MIN) == 65536 && kaleid_div(INT32_MAX, INT32_MIN) == -65536 && kaleid_div(1, INT32_MIN) == 0,
          "dividing, rounded half up, by nought and at the extremes");
    check(kaleid_by_sine(65536, KALEID_SINE_ONE) == 65536 && kaleid_by_sine(INT32_MIN, -KALEID_SINE_ONE) == INT32_MAX && kaleid_by_sine(INT32_MAX, INT32_MAX) == INT32_MAX
          && kaleid_by_sine(INT32_MIN, INT32_MAX) == INT32_MIN, "a length times a sine");
    wrong = 0;
    for (i = 0; i < 10000; i++) {
        uint64_t n = (uint64_t)drawn(0x80000000u) * 2 + drawn(2), square = n * n;

        if (kaleid_root(square) != n || (n && kaleid_root(square - 1) != n - 1) || kaleid_root(square + 1) != (n ? n : 1))
            wrong++;
    }
    check(wrong == 0 && kaleid_root(0) == 0 && kaleid_root(UINT64_MAX) == UINT32_MAX && kaleid_root(UINT64_C(18446744065119617024)) == UINT32_MAX - 1,
          "the root of a square, of one less and one more, of nought and of the largest 64 bits hold");
    wrong = 0;
    last = 0;
    for (i = 0; i < 301; i++) {
        uint32_t phase = kaleid_phase((uint32_t)i, 301);

        if (i && phase <= last)
            wrong++;
        last = phase;
    }
    check(wrong == 0 && kaleid_phase(0, 30) == 0 && kaleid_phase(15, 30) == 0x80000000u && kaleid_phase(30, 30) == 0 && kaleid_phase(37, 30) == kaleid_phase(7, 30)
          && kaleid_phase(5, 0) == 0 && kaleid_phase(UINT32_MAX, UINT32_MAX) == 0 && kaleid_phase(UINT32_MAX - 1, UINT32_MAX) > 0xFFFFFFF0u,
          "the phase of a frame rises through a loop and begins again after it");
}

/* ---- phases 18 and 19: the fold ------------------------------------------------- */

/* P20 and P21 for every pixel of a frame. Answers how many pixels were
 * out of order in any way, and counts the folds refused. */
static unsigned long folds_wrong(const kaleid_arrangement *a, uint32_t side, unsigned long *refused, uint32_t *longest)
{
    unsigned long wrong = 0;
    uint32_t i, j, images;
    unsigned wall;

    for (j = 0; j < side; j++)
        for (i = 0; i < side; i++) {
            kaleid_point p, folded, again;
            int said;

            kaleid_point_of_pixel(&p, a, side, i, j);
            folded = p;
            if (kaleid_fold(&folded, a, &images) != KALEID_OK) {
                (*refused)++;
                continue;
            }
            if (longest && images > *longest)
                *longest = images;
            again = folded;
            if (kaleid_fold(&again, a, &images) != KALEID_OK || images || !kaleid_point_same(a->ring, &again, &folded))
                wrong++;
            for (wall = 0; wall < a->walls; wall++) {
                kaleid_point image;

                if (kaleid_side(&said, a, wall, &folded) != KALEID_OK || said < 0)
                    wrong++;
                kaleid_image(&image, a, wall, &p);
                if (kaleid_fold(&image, a, NULL) != KALEID_OK)
                    (*refused)++;
                else if (!kaleid_point_same(a->ring, &image, &folded))
                    wrong++;
            }
        }
    return wrong;
}

static void fold_checks(void)
{
    kaleid_arrangement a, moved;
    kaleid_point p, q;
    unsigned long wrong = 0, refused = 0, control = 0, made = 0;
    int64_t largest = 0, near_high = 0, near_low = 0;
    uint32_t n, turn, longest = 0, side;
    int measured, said;

    for (n = 2; n <= 12; n++) {
        uint32_t ring = n % 4 == 0 ? n : n % 2 == 0 ? 2 * n : 4 * n;
        uint32_t turns[3];

        turns[0] = 0;
        turns[1] = ring / 4;
        turns[2] = ring - 1;
        for (turn = 0; turn < 3; turn++)
            for (side = 45; side <= 180; side += 135) {
                if (kaleid_rosette(&a, n, turns[turn]) != KALEID_OK || kaleid_arrangement_sized(&a, side) != KALEID_OK)
                    continue;
                made++;
                wrong += folds_wrong(&a, side, &refused, &longest);
            }
    }
    check(made == 66 && wrong == 0 && refused == 0, "every rosette from 2 to 12, at three turns and two sizes: every pixel's image in each wall folds to the pixel's own fold");
    check(longest <= 12, "and no fold takes more images than a rosette has mirrors' worth");
    measured = kaleid_fold_measured(&largest, &near_high, &near_low);
    if (measured) {
        printf("# the largest whole number met is %lld, and the nearest any point not on a wall came to one is %lld * 2^30 + %lld parts in 2^60 of a unit\n",
               (long long)largest, (long long)near_high, (long long)near_low);
        check(largest < INT32_MAX / 64 && near_high > 1000, "which 32 bits hold with room, and which is far past what a wide sine is rounded by");
    }

    /* The control: with a wall moved, the images are not the mirrors'. */
    kaleid_rosette(&a, 5, 3);
    kaleid_arrangement_sized(&a, 64);
    moved = a;
    kaleid_wall_moved(&moved, 1, 120);
    {
        uint32_t i, j;

        for (j = 0; j < 64; j++)
            for (i = 0; i < 64; i++) {
                kaleid_point_of_pixel(&p, &a, 64, i, j);
                kaleid_image(&q, &moved, 1, &p);
                if (kaleid_fold(&p, &a, NULL) == KALEID_OK && kaleid_fold(&q, &a, NULL) == KALEID_OK && !kaleid_point_same(a.ring, &p, &q))
                    control++;
            }
    }
    check(control > 1000, "the control: with a wall moved by a pixel, the folds no longer agree");
    kaleid_wall_moved(&moved, 9, 120);
    check(kaleid_rosette(NULL, 5, 0) == KALEID_E_ARGUMENT && kaleid_rosette(&a, 1, 0) == KALEID_E_ARGUMENT && kaleid_rosette(&a, 13, 0) == KALEID_E_ARGUMENT
          && kaleid_rosette(&a, 5, 20) == KALEID_E_ARGUMENT && kaleid_ring_of(6) == NULL && kaleid_arrangement_sized(NULL, 64) == KALEID_E_ARGUMENT,
          "what is no rosette is refused");
    kaleid_rosette(&a, 5, 3);
    check(kaleid_arrangement_sized(&a, 1) == KALEID_E_ARGUMENT && kaleid_arrangement_sized(&a, 4097) == KALEID_E_ARGUMENT && kaleid_side(&said, &a, 2, &p) == KALEID_E_ARGUMENT,
          "and a frame of no size, and a wall it has not got");

    /* With the wide sines cut short, a point near a wall is refused. */
    kaleid_set_sine_bits(8);
    refused = 0;
    wrong = 0;
    for (n = 5; n <= 11; n += 2) {
        kaleid_rosette(&a, n, 0);
        kaleid_arrangement_sized(&a, 180);
        wrong += folds_wrong(&a, 180, &refused, NULL);
    }
    kaleid_set_sine_bits(0);
    check(refused > 0 && wrong == 0, "with sines of 8 bits folds are refused, and none is guessed wrong");
    kaleid_fold_measured(&largest, &near_high, &near_low);
}

static void chamber_checks(void)
{
    kaleid_arrangement a;
    unsigned long wrong = 0, refused = 0, bounded = 0, made = 0;
    uint32_t longest = 0, most = 0, corner, turn;
    int kind;

    for (kind = KALEID_RECTANGLE; kind <= KALEID_TRIANGLE_30; kind++) {
        uint32_t ring = kind <= KALEID_TRIANGLE_45 ? 4 : 12, corners = kind == KALEID_RECTANGLE ? 4 : 3;
        uint32_t lengths[3] = { 720, 1440, 7200 }, l;

        for (l = 0; l < 3; l++)
            for (corner = 0; corner < corners; corner++) {
                int code;

                turn = 2 * drawn(ring);
                switch (kind) {
                case KALEID_RECTANGLE:   code = kaleid_rectangle(&a, lengths[l], lengths[l] == 720 ? 720 : lengths[l] / 3 * 2, turn, corner); break;
                case KALEID_TRIANGLE_45: code = kaleid_triangle_45(&a, lengths[l], turn, corner); break;
                case KALEID_TRIANGLE_60: code = kaleid_triangle_60(&a, lengths[l], turn, corner); break;
                default:                 code = kaleid_triangle_30(&a, lengths[l], turn, corner); break;
                }
                if (code != KALEID_OK || kaleid_arrangement_sized(&a, 96) != KALEID_OK)
                    continue;
                made++;
                wrong += folds_wrong(&a, 96, &refused, &longest);
                if (a.most > most)
                    most = a.most;
            }
    }
    check(made == 39 && wrong == 0 && refused == 0, "all four chambers, at three lengths and every corner: every pixel has a fold, and its image in each wall folds to it");
    check(longest * 2 < most, "and no fold comes near the most images it may take");
    kaleid_triangle_30(&a, 720, 0, 0);
    kaleid_arrangement_sized(&a, 96);
    a.most = 2;
    folds_wrong(&a, 96, &bounded, NULL);
    check(bounded > 0, "a fold that may take two images is refused, and does not go round for ever");
    check(kaleid_rectangle(&a, 700, 720, 0, 0) == KALEID_E_ARGUMENT && kaleid_rectangle(&a, 720, 600, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_triangle_60(&a, 840, 0, 0) == KALEID_E_ARGUMENT && kaleid_triangle_30(&a, 840, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_triangle_45(&a, 1200, 1, 0) == KALEID_E_ARGUMENT && kaleid_triangle_45(&a, 1200, 8, 0) == KALEID_E_ARGUMENT
          && kaleid_triangle_45(&a, 1200, 0, 3) == KALEID_E_ARGUMENT && kaleid_triangle_45(NULL, 1200, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_rectangle(NULL, 720, 720, 0, 0) == KALEID_E_ARGUMENT && kaleid_triangle_60(NULL, 720, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_triangle_30(NULL, 720, 0, 0) == KALEID_E_ARGUMENT && kaleid_triangle_45(&a, 0x800000, 0, 0) == KALEID_E_ARGUMENT,
          "a length that makes no exact corner, an odd turn and a corner that is not there are refused");
    check(kaleid_length_near(KALEID_TRIANGLE_60, 1080, 1, 3) == 43200 && kaleid_length_near(KALEID_RECTANGLE, 16, 1, 6) == 720
          && kaleid_length_near(KALEID_RECTANGLE, 16, 1, 0) == 720 && kaleid_length_near(KALEID_TRIANGLE_30, 4096, 1000, 1) % 360 == 0
          && kaleid_length_near(KALEID_TRIANGLE_30, 4096, 1000, 1) <= 0x7FFFFF, "a length is brought to the nearest that is allowed, and kept to what a point holds");
}

/* ---- phase 20: colours ------------------------------------------------------------ */

static void colour_checks(void)
{
    static const uint32_t counts[4] = { 2, 3, 8, 16 };
    kaleid_weights w, over;
    kaleid_colours colours;
    uint8_t rgb[3], rgba[4];
    unsigned long wrong = 0, mixes = 0;
    uint32_t c, i, sum;
    int n;

    check(kaleid_colour_read(rgb, "#FFAA00", 7) && rgb[0] == 255 && rgb[1] == 170 && rgb[2] == 0 && kaleid_colour_read(rgb, "1a2", 3) && rgb[0] == 17 && rgb[1] == 170 && rgb[2] == 34,
          "a colour of six digits and one of three are read");
    check(!kaleid_colour_read(rgb, "", 0) && !kaleid_colour_read(rgb, "#", 1) && !kaleid_colour_read(rgb, "#ffff", 5) && !kaleid_colour_read(rgb, "gggggg", 6)
          && !kaleid_colour_read(rgb, "fff ", 4) && !kaleid_colour_read(NULL, "fff", 3) && !kaleid_colour_read(rgb, NULL, 3) && !kaleid_colour_read(rgb, "##fff", 5),
          "and what is no colour is not");
    for (c = 0; c < 4; c++) {
        uint32_t count = counts[c];

        memset(&w, 0, sizeof w);
        w.of[0] = KALEID_WEIGHTS_SUM;
        for (n = 0; n < 250000; n++) {
            uint32_t cover = drawn(257);

            if (n % 3 == 0) {
                kaleid_weights_between(&over, count, drawn(count), drawn(count), drawn(257));
            } else {
                /* Weights of any kind that sum to the whole. */
                uint32_t left = KALEID_WEIGHTS_SUM;

                memset(&over, 0, sizeof over);
                for (i = 0; i + 1 < count; i++) {
                    over.of[i] = drawn(left + 1);
                    left -= over.of[i];
                }
                over.of[count - 1] = left;
            }
            kaleid_weights_mix(&w, &over, cover, count);
            mixes++;
            for (i = 0, sum = 0; i < count; i++) {
                sum += w.of[i];
                if (w.of[i] > KALEID_WEIGHTS_SUM)
                    wrong++;
            }
            if (sum != KALEID_WEIGHTS_SUM)
                wrong++;
        }
    }
    check(mixes == 1000000 && wrong == 0, "a million mixes at 2, 3, 8 and 16 colours: the sum is 65,536 after every one, and no weight is over it");
    memset(&colours, 0, sizeof colours);
    colours.count = 16;
    memset(colours.rgb, 255, sizeof colours.rgb);
    memset(&w, 0, sizeof w);
    w.of[15] = KALEID_WEIGHTS_SUM;
    kaleid_weights_pixel(rgba, &w, &colours);
    check(rgba[0] == 255 && rgba[1] == 255 && rgba[2] == 255 && rgba[3] == 255, "all of the weight on white is white, and the largest sum a byte is made from is held");
    for (i = 0; i < 16; i++)
        w.of[i] = KALEID_WEIGHTS_SUM / 16;
    kaleid_weights_pixel(rgba, &w, &colours);
    check(rgba[0] == 255 && rgba[3] == 255, "and so are sixteen equal parts of it");
    kaleid_weights_between(&w, 4, 9, 9, 999);
    check(w.of[0] == KALEID_WEIGHTS_SUM, "a colour that is not there is the first, and a part past the whole is the whole");
}

/* ---- phase 21: shapes ------------------------------------------------------------- */

static void shape_checks(void)
{
    kaleid_shape s;
    kaleid_placed at;
    kaleid_ready ready;
    kaleid_weights w;
    unsigned long wrong = 0;
    int kind, i, rises = 0;
    uint32_t last = 256;

    for (kind = 0; kind < KALEID_SHAPES; kind++) {
        memset(&s, 0, sizeof s);
        s.kind  = kind;
        s.size  = 12000;
        s.other = kind == KALEID_PETAL || kind == KALEID_STAR || kind == KALEID_RHOMBUS ? 6000 : kind == KALEID_FLOWER ? 4000 : kind == KALEID_DROP ? 24000 : 3000;
        s.sides = 5;
        s.second = 1;
        s.solid = 256;
        s.far   = 256;
        at.x = at.y = 30000;
        at.turn  = 0x12345678u;
        at.swell = 0;
        /* The middle of a ring and of an arc is on its circle, a
         * crescent's is in what was bitten out of it, and a pie is cut
         * from its own. */
        if (kaleid_shape_distance(&s, &at, 30000, 30000) >= 0 && kind != KALEID_RING && kind != KALEID_CRESCENT && kind != KALEID_ARC && kind != KALEID_PIE)
            wrong++;
        if (kaleid_shape_distance(&s, &at, 300000, -90000) < 100000)
            wrong++;
        kaleid_shape_ready(&ready, &s, &at, 600);
        if (kaleid_ready_beyond(&ready, 30000, 30000) || !kaleid_ready_beyond(&ready, 300000, -90000))
            wrong++;
        /* Every point that is beyond a shape's reach is covered by none
         * of it, so that skipping the distance there changes nothing. */
        for (i = 0; i < 20000; i++) {
            int32_t u = (int32_t)drawn(131072) - 32768, v = (int32_t)drawn(131072) - 32768;

            if (kaleid_ready_beyond(&ready, u, v) && kaleid_cover(kaleid_ready_distance(&ready, u, v), 600, 256) != 0)
                wrong++;
        }
        /* The extremes of what 32 bits hold, for the arithmetic alone. */
        s.size = INT32_MAX;
        s.other = INT32_MAX;
        at.x = INT32_MIN;
        at.y = INT32_MAX;
        at.swell = INT32_MAX;
        (void)kaleid_shape_distance(&s, &at, INT32_MAX, INT32_MIN);
        (void)kaleid_shape_distance(&s, &at, INT32_MIN, INT32_MIN);
        kaleid_shape_ready(&ready, &s, &at, INT32_MAX);
        (void)kaleid_ready_beyond(&ready, INT32_MAX, INT32_MIN);
        (void)kaleid_shape_depth(&s);
        kaleid_shape_weights(&w, &s, INT32_MIN, 2);
        s.size = s.other = INT32_MIN;
        at.swell = INT32_MIN;
        (void)kaleid_shape_distance(&s, &at, 0, 0);
        (void)kaleid_shape_cover(&s, INT32_MIN, INT32_MIN);
    }
    check(wrong == 0, "each kind of shape is under nought at its middle and far from a point far away, and covers nothing beyond its reach");
    {
        /* A crescent that is not turned: a disc of 12,000 with a disc of
         * 9,000 bitten out of it, 5,400 to the right of its middle. */
        memset(&s, 0, sizeof s);
        s.kind  = KALEID_CRESCENT;
        s.size  = 12000;
        s.other = 9000;
        s.solid = 256;
        at.x = at.y = 30000;
        at.turn  = 0;
        at.swell = 0;
        check(kaleid_shape_distance(&s, &at, 30000 - 8000, 30000) == -4000 && kaleid_shape_distance(&s, &at, 30000, 30000) == 3600
              && kaleid_shape_distance(&s, &at, 30000 - 12000, 30000) == 0 && kaleid_shape_distance(&s, &at, 30000 - 3600, 30000) == 0
              && kaleid_shape_depth(&s) == 4200, "a crescent is the part of its disc that is not bitten out, 8,400 thick where it is thickest");
        /* A cross: the nearer of two bars across each other. */
        s.kind  = KALEID_CROSS;
        s.other = 3000;
        check(kaleid_shape_distance(&s, &at, 30000 + 12000, 30000 + 1500) == 0 && kaleid_shape_distance(&s, &at, 30000 + 1500, 30000 - 12000) == 0
              && kaleid_shape_distance(&s, &at, 30000, 30000) == -1500 && kaleid_shape_distance(&s, &at, 30000 + 6000, 30000 + 6000) == 4500,
              "a cross is two bars across each other, and a point is as far from it as from the nearer");
        /* A rim, and stripes. Colour 0 at the middle, 1 at the edge and 2
         * for the rim, which is 2,000 wide. */
        s.kind   = KALEID_DISC;
        s.second = 1;
        s.third  = 2;
        s.far    = 256;
        s.rim    = 2000;
        kaleid_shape_ready(&ready, &s, &at, 0);
        kaleid_ready_weights(&w, &ready, -1000, 30000 + 11000, 30000, 0, 3);
        wrong = w.of[2] != KALEID_WEIGHTS_SUM;
        kaleid_ready_weights(&w, &ready, -6000, 30000 + 6000, 30000, 0, 3);
        wrong += w.of[2] != 0 || w.of[0] != KALEID_WEIGHTS_SUM / 2 || w.of[1] != KALEID_WEIGHTS_SUM / 2;
        kaleid_ready_weights(&w, &ready, -2000, 30000 + 10000, 30000, 600, 3);
        wrong += w.of[2] == 0 || w.of[2] == KALEID_WEIGHTS_SUM;
        check(wrong == 0, "a shape with a rim is all the rim's colour within its width of the edge, none of it deeper in, and a blend where the two meet");
        s.rim   = 0;
        s.bands = 3;
        kaleid_shape_ready(&ready, &s, &at, 0);
        kaleid_ready_weights(&w, &ready, -12000, 30000, 30000, 0, 3);
        wrong = w.of[0] != KALEID_WEIGHTS_SUM;
        /* Three stripes across 24,000: one is 8,000 from colour to colour
         * and back, so 4,000 along is all the second colour. */
        kaleid_ready_weights(&w, &ready, -8000, 30000 + 4000, 30000, 0, 3);
        wrong += w.of[1] < KALEID_WEIGHTS_SUM - 512;
        kaleid_ready_weights(&w, &ready, -4000, 30000 + 8000, 30000 + 3000, 0, 3);
        wrong += w.of[0] < KALEID_WEIGHTS_SUM - 512;
        kaleid_ready_weights(&w, &ready, -4000, 30000 - 4000, 30000 - 3000, 0, 3);
        wrong += w.of[1] < KALEID_WEIGHTS_SUM - 512;
        kaleid_ready_weights(&w, &ready, INT32_MIN, INT32_MAX, INT32_MIN, INT32_MAX, 3);
        s.rim = INT32_MAX;
        kaleid_shape_ready(&ready, &s, &at, 0);
        kaleid_ready_weights(&w, &ready, INT32_MAX, INT32_MIN, INT32_MAX, INT32_MAX, 3);
        check(wrong == 0, "a shape with three stripes is its first colour at its middle, its second a sixth of the way across, and its first again a third");
    }
    /* What a shape's colour runs to, and how: from side to side, part of
     * the way, to light or to ink, with an outline, and as a band. Two
     * colours are given here, so ink is the third and light the fourth. */
    memset(&s, 0, sizeof s);
    s.kind   = KALEID_DISC;
    s.size   = 12000;
    s.second = 1;
    s.third  = 2;
    s.solid  = 256;
    s.far    = 256;
    s.across = 1;
    at.x = at.y = 30000;
    at.turn  = 0;
    at.swell = 0;
    wrong = 0;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, 0, 18000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -12000, 30000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM / 2 || w.of[1] != KALEID_WEIGHTS_SUM / 2;
    kaleid_ready_weights(&w, &ready, 0, 42000, 30000, 0, 4);
    wrong += w.of[1] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, 9000, 51000, 30000, 0, 4);
    wrong += w.of[1] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, 9000, 9000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    check(wrong == 0, "a shape whose colours run from side to side is its first at one side, half of each at its middle and its second at the other");
    s.far = 128;
    s.to  = KALEID_TO_INK;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, 0, 42000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM / 2 || w.of[2] != KALEID_WEIGHTS_SUM / 2;
    s.far    = 999;
    s.across = 0;
    s.to     = KALEID_TO_LIGHT;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, 0, 42000, 30000, 0, 4);
    wrong += w.of[3] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -12000, 30000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    check(wrong == 0, "one shaded half way to ink is half ink at its far side, and one that glows is light at its rim and its own colour at its middle");
    s.rim = 1000;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, -200, 41800, 30000, 0, 4);
    wrong += w.of[2] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -6000, 36000, 30000, 0, 4);
    wrong += w.of[2] != 0;
    s.rim    = 0;
    s.to     = KALEID_TO_SECOND;
    s.far    = 256;
    s.hollow = 4000;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.deep != 2000 || kaleid_ready_distance(&ready, 40000, 30000) != -2000 || kaleid_ready_distance(&ready, 30000, 30000) != 8000;
    kaleid_ready_weights(&w, &ready, -2000, 40000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    s.hollow = 40000;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.deep != 12000;
    s.hollow = -5;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.hollow != 0 || kaleid_ready_distance(&ready, 30000, 30000) != -12000;
    check(wrong == 0, "an outline is ink as far in as it is wide, and a band along a shape's edge is deepest half way across it");
    /* Stripes that follow its edge: three from the edge to its middle,
     * the first colour at the edge, the second a third of the way in, and
     * the first again at two thirds. */
    s.hollow  = 0;
    s.bands   = 3;
    s.contour = 1;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, 0, 42000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -4000, 38000, 30000, 0, 4);
    wrong += w.of[1] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -8000, 34000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -2000, 40000, 30000, 0, 4);
    /* Half way into a stripe, to the rounding of how fast the stripes turn. */
    wrong += w.of[0] < KALEID_WEIGHTS_SUM / 2 - 2048 || w.of[0] > KALEID_WEIGHTS_SUM / 2 + 2048 || w.of[0] + w.of[1] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, 500, 42500, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    s.size = 0;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, -5, 30000, 30000, 0, 4);
    check(wrong == 0, "stripes that follow a shape's edge are its first colour at the edge, its second a stripe in, and half of each between");
    s.size    = 12000;
    s.bands   = 0;
    s.contour = 0;
    /* A smaller one inside it, half its depth in: the first colour as far
     * in as that, the second from there, and where it has an outline, ink
     * half on each side of where the smaller one begins. */
    s.inset = KALEID_ONE / 2;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.inset != 6000;
    kaleid_ready_weights(&w, &ready, -3000, 39000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -9000, 33000, 30000, 0, 4);
    wrong += w.of[1] != KALEID_WEIGHTS_SUM;
    s.rim = 1000;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, -6200, 35800, 30000, 0, 4);
    wrong += w.of[2] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -5800, 36200, 30000, 0, 4);
    wrong += w.of[2] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -9000, 33000, 30000, 0, 4);
    wrong += w.of[1] != KALEID_WEIGHTS_SUM;
    kaleid_ready_weights(&w, &ready, -400, 41600, 30000, 0, 4);
    wrong += w.of[2] != KALEID_WEIGHTS_SUM;
    s.inset = 5 * KALEID_ONE;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.inset != 12000;
    s.inset = -7;
    kaleid_shape_ready(&ready, &s, &at, 0);
    wrong += ready.inset != 0;
    check(wrong == 0, "a shape with a smaller one inside it is its first colour round the edge and its second within, with an outline between");
    s.inset = 0;
    s.rim   = 0;
    check(kaleid_length(3 * 65536, 4 * 65536) == 5 * 65536 && kaleid_length(0, 0) == 0 && kaleid_length(INT64_MAX, INT64_MIN) == INT32_MAX,
          "a length is the root of two squares, held to what 32 bits hold");
    {
        kaleid_colours given, palette;

        memset(&given, 0, sizeof given);
        given.count = 3;
        given.rgb[2][1] = 77;
        check(kaleid_palette(&palette, &given) == 1 && palette.count == 5 && palette.rgb[2][1] == 77 && palette.rgb[3][0] == 22 && palette.rgb[3][2] == 30
              && palette.rgb[4][0] == 255 && palette.rgb[4][1] == 255 && palette.rgb[4][2] == 255, "a palette is the colours given, then ink, then light");
        given.count = KALEID_COLOURS_MOST;
        wrong = kaleid_palette(&palette, &given) != 1 || palette.count != KALEID_COLOURS_HELD;
        given.count = KALEID_COLOURS_MOST + 1;
        check(wrong == 0 && kaleid_palette(&palette, &given) == 0 && kaleid_palette(NULL, &given) == 0 && kaleid_palette(&palette, NULL) == 0,
              "sixteen colours have room for the two beside them, and seventeen have no palette");
    }
    for (i = -1500; i <= 1500; i++) {
        uint32_t cover = kaleid_cover(i, 2000, 256);

        if (cover > last || cover > 256)
            rises++;
        last = cover;
    }
    check(rises == 0 && kaleid_cover(-5000, 2000, 256) == 256 && kaleid_cover(5000, 2000, 256) == 0 && kaleid_cover(0, 2000, 128) == 64
          && kaleid_cover(-1, 0, 256) == 256 && kaleid_cover(0, 0, 256) == 0 && kaleid_cover(INT32_MIN, INT32_MAX, 999) <= 256 && kaleid_cover(INT32_MAX, INT32_MAX, 256) == 0
          && kaleid_cover(INT32_MIN, 1, 256) == 256, "the cover falls across the edge, with no edge, and at the extremes");
    check(kaleid_rim_part(-12000, 12000) == 0 && kaleid_rim_part(0, 12000) == 256 && kaleid_rim_part(-3000, 12000) == 192 && kaleid_rim_part(-5, 0) == 256
          && kaleid_rim_part(INT32_MIN, INT32_MAX) == 0 && kaleid_rim_part(INT32_MIN, 1) == 0 && kaleid_rim_part(INT32_MAX, INT32_MAX) == 256,
          "a shape's own colour runs from its middle to its rim");
}

/* ---- phase 22: scenes ---------------------------------------------------------------- */

static void scene_checks(void)
{
    kaleid_scene scene, again, extra;
    kaleid_placed first, wrapped;
    kaleid_slid now;
    kaleid_weights w;
    unsigned long wrong = 0, kinds[KALEID_KINDS] = { 0, 0, 0, 0, 0 };
    uint32_t seed, s, colours, i, sum;
    char text[32];

    for (seed = 0; seed < 10000; seed++) {
        colours = 2 + seed % 15;
        snprintf(text, sizeof text, "seed %lu", (unsigned long)seed);
        if (kaleid_scene_make(&scene, (const uint8_t *)text, strlen(text), colours) != KALEID_OK) {
            wrong++;
            continue;
        }
        kinds[scene.choice.kind]++;
        if (scene.shapes < KALEID_SHAPES_LEAST || scene.shapes > KALEID_SHAPES_MOST || scene.ground.count != colours)
            wrong++;
        for (s = 0; s < scene.shapes; s++) {
            const kaleid_path *p = &scene.path[s];

            if ((!p->times_x && !p->times_y) || scene.shape[s].first >= colours || scene.shape[s].second >= colours
                || scene.shape[s].kind < 0 || scene.shape[s].kind >= KALEID_SHAPES || scene.shape[s].solid < 170 || scene.shape[s].solid > 256 || scene.shape[s].third != colours
                || scene.shape[s].to > KALEID_TO_INK || scene.shape[s].far > 256)
                wrong++;
            /* A whole loop on, every shape is where it began, and so is
             * the plane they lie on. */
            kaleid_slide_at(&now, &scene.slide, 0, KALEID_ONE, KALEID_ONE / 2);
            kaleid_path_at(&first, p, &now, 0);
            kaleid_slide_at(&now, &scene.slide, kaleid_phase(300, 300), KALEID_ONE, KALEID_ONE / 2);
            kaleid_path_at(&wrapped, p, &now, kaleid_phase(300, 300));
            if (memcmp(&first, &wrapped, sizeof first) != 0)
                wrong++;
        }
        {
            kaleid_ground_ready ground;

            kaleid_ground_at(&ground, &scene.ground, kaleid_phase(seed, 300), KALEID_ONE, KALEID_ONE / 2);
            kaleid_ground_weights(&w, &ground, (int32_t)drawn(65536), (int32_t)drawn(32768));
            if (seed == 0) {
                /* And at the far corners of what 32 bits hold. */
                kaleid_weights far;

                kaleid_ground_weights(&far, &ground, INT32_MAX, INT32_MIN);
                kaleid_ground_weights(&far, &ground, INT32_MIN, INT32_MAX);
            }
        }
        /* The ground is the colours given and light, and no ink. */
        for (i = 0, sum = 0; i < colours + 2; i++)
            sum += w.of[i];
        if (sum != KALEID_WEIGHTS_SUM || w.of[colours] != 0 || w.of[colours + 1] < KALEID_WEIGHTS_SUM / 16)
            wrong++;
    }
    check(wrong == 0, "10,000 seeds: every scene has shapes that move and colours that were given, and is at frame N where it was at frame 0");
    check(kinds[0] > 4500 && kinds[0] < 5500 && kinds[1] > 1125 && kinds[1] < 1375 && kinds[2] > 1125 && kinds[2] < 1375
          && kinds[3] > 1125 && kinds[3] < 1375 && kinds[4] > 1125 && kinds[4] < 1375, "a rosette for 4 seeds of 8 and each chamber for 1");
    kaleid_scene_make(&scene, (const uint8_t *)"tulip", 5, 3);
    kaleid_scene_make(&again, (const uint8_t *)"tulip", 5, 3);
    kaleid_scene_make_with(&extra, (const uint8_t *)"tulip", 5, 3, 1);
    check(memcmp(&scene, &again, sizeof scene) == 0, "one seed gives one scene");
    check(memcmp(&scene.choice, &extra.choice, sizeof scene.choice) == 0 && memcmp(&scene.ground, &extra.ground, sizeof scene.ground) == 0
          && memcmp(scene.shape, extra.shape, sizeof scene.shape) == 0 && memcmp(scene.path, extra.path, sizeof scene.path) != 0
          && memcmp(&scene.slide, &extra.slide, sizeof scene.slide) == 0,
          "and a draw more from one stream moves nothing of the others");
    check(kaleid_scene_make(NULL, (const uint8_t *)"x", 1, 3) == KALEID_E_ARGUMENT && kaleid_scene_make(&scene, NULL, 1, 3) == KALEID_E_ARGUMENT
          && kaleid_scene_make(&scene, (const uint8_t *)"x", 1, 1) == KALEID_E_ARGUMENT && kaleid_scene_make(&scene, (const uint8_t *)"x", 1, 17) == KALEID_E_ARGUMENT
          && kaleid_scene_make(&scene, NULL, 0, 2) == KALEID_OK, "what is no scene is refused, and a seed of no bytes is a seed");
    check(strcmp(kaleid_kind_name(KALEID_ROSETTE), "rosette") == 0 && strcmp(kaleid_kind_name(KALEID_TRIANGLE_30), "30-60-90") == 0
          && kaleid_kind_name(-1) && kaleid_kind_name(99), "every kind of mirrors has a name, and what is none has one too");
    check(kaleid_ranges_count == 45 && kaleid_choice_arranged(NULL, &scene.choice, 64) == KALEID_E_ARGUMENT, "the ranges are one table of 45 rows");
}

/* ---- phase 23: a frame and check one ------------------------------------------------ */

static void colours_given(kaleid_colours *colours)
{
    memset(colours, 0, sizeof *colours);
    colours->count = 3;
    kaleid_colour_read(colours->rgb[0], "ff0044", 6);
    kaleid_colour_read(colours->rgb[1], "ffd400", 6);
    kaleid_colour_read(colours->rgb[2], "0b3d91", 6);
}

static void how_given(kaleid_how *how, uint32_t side, uint32_t seconds)
{
    memset(how, 0, sizeof *how);
    how->size    = (uint32_t)sizeof *how;
    how->side    = side;
    how->seconds = seconds;
}

static const kaleid_choice choices[6] = {
    { KALEID_ROSETTE, 5, 3, 0, 0, 0, 0, 0, 0 },
    { KALEID_ROSETTE, 12, 7, 0, 0, 0, 0, 0, 0 },
    { KALEID_RECTANGLE, 0, 2, 1, 4, 2, 3, 1, 2 },
    { KALEID_TRIANGLE_45, 0, 6, 1, 3, 1, 1, 0, 1 },
    { KALEID_TRIANGLE_60, 0, 10, 1, 4, 1, 1, 0, 2 },
    { KALEID_TRIANGLE_30, 0, 14, 2, 5, 1, 1, 0, 1 }
};

static void frame_checks(void)
{
    kaleid_colours colours;
    kaleid_how how;
    kaleid_held held;
    kaleid *k = NULL;
    const kaleid_arrangement *a = NULL;
    kaleid_weights w;
    kaleid_point p;
    uint8_t *one, *two, rgba[4];
    unsigned long wrong = 0, controls = 0;
    unsigned long long bytes_short = 0, bytes_long = 0;
    long askings, n;
    uint32_t c, f, i, j;
    int32_t u, v;
    int code;

    colours_given(&colours);
    how_given(&how, 64, 1);
    one = malloc(180 * 180 * 4);
    two = malloc(180 * 180 * 4);
    if (!one || !two) {
        check(0, "memory for the harness's own frames");
        free(one);
        free(two);
        return;
    }
    for (c = 0; c < 6; c++) {
        if (kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &choices[c]) != KALEID_OK) {
            wrong++;
            continue;
        }
        for (f = 0; f < 30; f += 7) {
            if (kaleid_frame(k, f, 0, one) != KALEID_OK || kaleid_frame(k, f, 0, two) != KALEID_OK || memcmp(one, two, 64 * 64 * 4) != 0)
                wrong++;
            if (kaleid_mirrors_hold(k, f, 0, &held) != KALEID_OK || held.differ || held.compared != (uint64_t)held.walls * 64 * 64)
                wrong++;
            if (kaleid_mirrors_hold(k, f, 180, &held) != KALEID_OK || held.differ || held.compared != (uint64_t)held.walls * 180 * 180)
                wrong++;
        }
        /* Every pixel is the bytes of its weights, and is the picture at
         * its own centre. */
        kaleid_frame(k, 11, 0, one);
        kaleid_arrangement_of(k, 0, &a);
        for (j = 0; j < 64; j += 3)
            for (i = 0; i < 64; i += 3) {
                uint32_t sum = 0, n3;

                if (kaleid_weights_at(k, 11, 0, i, j, &w) != KALEID_OK)
                    wrong++;
                kaleid_colours palette;

                /* Three colours given, and ink and light. */
                kaleid_palette(&palette, &colours);
                for (n3 = 0; n3 < 5; n3++)
                    sum += w.of[n3];
                kaleid_weights_pixel(rgba, &w, &palette);
                if (sum != KALEID_WEIGHTS_SUM || memcmp(rgba, one + (j * 64 + i) * 4, 4) != 0)
                    wrong++;
                kaleid_point_of_pixel(&p, a, 64, i, j);
                if (kaleid_colour_at(k, 11, 0, &p, rgba) != KALEID_OK || memcmp(rgba, one + (j * 64 + i) * 4, 4) != 0)
                    wrong++;
                if (kaleid_fold_of(k, 0, i, j, &u, &v) != KALEID_OK)
                    wrong++;
            }
        /* The control: each wall moved in turn. */
        kaleid_mirrors_hold(k, 3, 0, &held);
        for (i = 0; i < held.walls; i++) {
            kaleid_held moved;

            kaleid_check_wall_moved(k, i, 120);
            if (kaleid_mirrors_hold(k, 3, 0, &moved) == KALEID_OK && moved.differ > 0 && moved.first_wall == i)
                controls++;
            kaleid_check_wall_moved(k, i, 0);
        }
        if (kaleid_mirrors_hold(k, 3, 0, &held) != KALEID_OK || held.differ)
            wrong++;
        kaleid_free(k);
    }
    check(wrong == 0, "a frame of each arrangement is the same drawn twice, is the bytes of its weights, and check one holds at two sizes");
    check(controls == 2 + 2 + 4 + 3 + 3 + 3, "the control: with each wall moved in turn, check one reports pixels that differ in that wall");

    /* What is refused. */
    code = kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how);
    check(code == KALEID_OK && kaleid_frame(k, 0, 17, one) == KALEID_E_ARGUMENT && kaleid_frame(k, 0, 14, one) == KALEID_E_ARGUMENT
          && kaleid_frame(k, 0, 0, NULL) == KALEID_E_ARGUMENT && kaleid_frame(NULL, 0, 0, one) == KALEID_E_ARGUMENT
          && kaleid_mirrors_hold(k, 0, 0, NULL) == KALEID_E_ARGUMENT && kaleid_mirrors_hold(NULL, 0, 0, &held) == KALEID_E_ARGUMENT
          && kaleid_weights_at(k, 0, 0, 64, 0, &w) == KALEID_E_ARGUMENT && kaleid_fold_of(k, 0, 0, 64, &u, &v) == KALEID_E_ARGUMENT
          && kaleid_colour_at(k, 0, 0, NULL, rgba) == KALEID_E_ARGUMENT && kaleid_arrangement_of(k, 0, NULL) == KALEID_E_ARGUMENT,
          "a size that is odd or too small, a pixel off the frame and nowhere to put an answer are refused");
    /* In the engine a frame's number goes round the loop: frame N is
     * frame 0. It is the Perl surface that refuses a number past the last. */
    kaleid_frame(k, 7, 0, one);
    check(kaleid_frame(k, 37, 0, two) == KALEID_OK && memcmp(one, two, 64 * 64 * 4) == 0 && kaleid_frame(k, 30 * 1000 + 7, 0, two) == KALEID_OK
          && memcmp(one, two, 64 * 64 * 4) == 0, "frame n + N is frame n, byte for byte");
    kaleid_free(k);
    kaleid_free(NULL);
    how.side = 17;
    check(kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT && k == NULL, "and a kaleidoscope of an odd size");
    how_given(&how, 64, 3601);
    check(kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT && kaleid_make(NULL, &colours, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT
          && kaleid_make(&k, NULL, (const uint8_t *)"tulip", 5, NULL) == KALEID_E_ARGUMENT && kaleid_frames_of(NULL) == 0 && kaleid_how_of(NULL) == NULL,
          "and one of more than an hour, or of no colours");
    {
        /* More colours than may be given have no room for ink and light
         * beside them. */
        kaleid_colours many = colours;

        how_given(&how, 64, 1);
        many.count = KALEID_COLOURS_MOST + 1;
        check(kaleid_make(&k, &many, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT && k == NULL, "nor one of seventeen colours");
    }
    {
        /* A frame that is wider than it is high, and one that is higher
         * than it is wide: every arrangement is drawn and its mirrors
         * hold, at its own size and at half of it. */
        static const uint32_t shapes[2][2] = { { 96, 64 }, { 64, 96 } };
        uint8_t *wide_frame = malloc(96 * 96 * 4), *again = malloc(96 * 96 * 4);
        unsigned long shaped_wrong = 0;
        uint32_t across = 0, down = 0, shape;

        for (shape = 0; shape < 2; shape++) {
            how_given(&how, 0, 1);
            how.wide = shapes[shape][0];
            how.tall = shapes[shape][1];
            for (c = 0; c < 6; c++) {
                if (kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &choices[c]) != KALEID_OK) {
                    shaped_wrong++;
                    continue;
                }
                if (kaleid_size_of(k, 0, &across, &down) != KALEID_OK || across != shapes[shape][0] || down != shapes[shape][1]
                    || kaleid_how_of(k)->side != 64 || kaleid_size_of(k, 32, &across, &down) != KALEID_OK || across != shapes[shape][0] / 2
                    || down != shapes[shape][1] / 2 || kaleid_size_of(k, 22, &across, &down) != KALEID_OK || (across < down ? down : across) != 34
                    || kaleid_size_of(k, 64, NULL, NULL) != KALEID_OK || kaleid_size_of(k, 33, &across, &down) != KALEID_E_ARGUMENT
                    || kaleid_size_of(k, 2800, &across, &down) != KALEID_E_ARGUMENT)
                    shaped_wrong++;
                if (kaleid_frame(k, 7, 0, wide_frame) != KALEID_OK || kaleid_frame(k, 7, 0, again) != KALEID_OK || memcmp(wide_frame, again, 96 * 64 * 4) != 0)
                    shaped_wrong++;
                if (kaleid_mirrors_hold(k, 7, 0, &held) != KALEID_OK || held.differ || held.compared != (uint64_t)held.walls * 96 * 64)
                    shaped_wrong++;
                if (kaleid_mirrors_hold(k, 7, 32, &held) != KALEID_OK || held.differ || held.compared != (uint64_t)held.walls * 48 * 32)
                    shaped_wrong++;
                if (kaleid_frame(k, 7, 2800, wide_frame) != KALEID_E_ARGUMENT || kaleid_weights_at(k, 7, 0, shapes[shape][0], 0, &w) != KALEID_E_ARGUMENT
                    || kaleid_weights_at(k, 7, 0, 0, shapes[shape][1], &w) != KALEID_E_ARGUMENT
                    || kaleid_weights_at(k, 7, 0, shapes[shape][0] - 1, shapes[shape][1] - 1, &w) != KALEID_OK)
                    shaped_wrong++;
                kaleid_free(k);
                k = NULL;
            }
        }
        check(shaped_wrong == 0, "a frame 96 by 64 and one 64 by 96: every arrangement is drawn, its mirrors hold at its own size and at half, and a size too long is refused");
        how_given(&how, 64, 1);
        how.wide = 96;
        check(kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how) == KALEID_OK && kaleid_how_of(k)->wide == 96 && kaleid_how_of(k)->tall == 64
              && kaleid_how_of(k)->side == 64 && kaleid_size_of(NULL, 0, &across, &down) == KALEID_E_ARGUMENT,
              "a width beside a side is that wide and the side high, and nothing has no size");
        kaleid_free(k);
        k = NULL;
        how_given(&how, 64, 1);
        how.tall = 33;
        shaped_wrong = kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how) != KALEID_E_ARGUMENT;
        how.tall = 0;
        how.wide = 4098;
        check(shaped_wrong == 0 && kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT && k == NULL,
              "a height that is odd and a width over 4096 are refused");
        {
            /* The arrangement's own sizing: a frame's longer side is held
             * to 4096, and a rosette's shapes reach the corner of a frame
             * of any shape, which for a square is the root of two. */
            kaleid_arrangement shaped;

            kaleid_rosette(&shaped, 6, 0);
            check(kaleid_arrangement_framed(&shaped, 64, 64) == KALEID_OK && shaped.box_along == KALEID_ROSETTE_LONG
                  && kaleid_arrangement_framed(&shaped, 192, 64) == KALEID_OK && shaped.box_along > 3 * KALEID_ONE && shaped.box_along < 3 * KALEID_ONE + KALEID_ONE / 4
                  && shaped.length == 60 * 64 && kaleid_arrangement_framed(&shaped, 64, 4098) == KALEID_E_ARGUMENT
                  && kaleid_arrangement_framed(&shaped, 1, 64) == KALEID_E_ARGUMENT && kaleid_arrangement_framed(NULL, 64, 64) == KALEID_E_ARGUMENT
                  && kaleid_choice_framed(NULL, &choices[0], 96, 64) == KALEID_E_ARGUMENT,
                  "a rosette's cell is half the shorter side long, and its shapes are laid out to the corner of a frame of any shape");
        }
        free(wide_frame);
        free(again);
        how_given(&how, 64, 1);
    }
    /* Mirrors that are no mirrors, and colours that are too few. */
    {
        static const kaleid_choice no_kind = { 9, 0, 0, 1, 4, 1, 1, 0, 0 }, no_shape = { KALEID_RECTANGLE, 0, 0, 1, 4, 1, 0, 0, 0 },
                                   no_rosette = { KALEID_ROSETTE, 13, 0, 0, 0, 0, 0, 0, 0 }, low = { KALEID_RECTANGLE, 0, 0, 1, 6, 1, 2, 0, 0 };
        kaleid_colours one = colours;
        const kaleid_arrangement *low_made = NULL;

        how_given(&how, 64, 1);
        check(kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &no_kind) == KALEID_E_ARGUMENT && k == NULL
              && kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &no_shape) == KALEID_E_ARGUMENT
              && kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &no_rosette) == KALEID_E_ARGUMENT, "mirrors of no kind, of no shape and of thirteen are refused");
        one.count = 1;
        check(kaleid_make(&k, &one, (const uint8_t *)"tulip", 5, &how) == KALEID_E_ARGUMENT && k == NULL, "and so is one colour");
        /* A rectangle half as high as six pixels is six pixels high. */
        how_given(&how, 16, 1);
        code = kaleid_make_with(&k, &colours, (const uint8_t *)"tulip", 5, &how, &low);
        check(code == KALEID_OK && kaleid_arrangement_of(k, 0, &low_made) == KALEID_OK && low_made->wide == 720 && low_made->high == 720
              && kaleid_colours_of(k)->count == 3 && kaleid_colours_of(NULL) == NULL && kaleid_scene_of(NULL) == NULL,
              "a rectangle of the least length is as high as the least length too");
        /* A point far from the frame takes more images than a fold may,
         * and a wall moved far away sends every pixel that far. */
        memset(&p, 0, sizeof p);
        p.whole[0] = 100000000;
        check(kaleid_colour_at(k, 0, 0, &p, rgba) == KALEID_E_FOLD, "the picture at a point a hundred million units away is refused, and not folded for ever");
        kaleid_check_wall_moved(k, 0, 100000000);
        check(kaleid_mirrors_hold(k, 0, 0, &held) == KALEID_E_FOLD && kaleid_mirrors_hold(k, 0, 32, &held) == KALEID_E_FOLD, "and so is check one with a wall moved that far");
        kaleid_check_wall_moved(k, 0, 0);
        kaleid_check_wall_moved(NULL, 0, 5);
        check(kaleid_mirrors_hold(k, 0, 0, &held) == KALEID_OK && held.differ == 0 && kaleid_arrangement_of(k, 17, &low_made) == KALEID_E_ARGUMENT
              && kaleid_arrangement_of(NULL, 0, &low_made) == KALEID_E_ARGUMENT && kaleid_fold_of(NULL, 0, 0, 0, &u, &v) == KALEID_E_ARGUMENT
              && kaleid_fold_of(k, 0, 0, 0, NULL, &v) == KALEID_E_ARGUMENT && kaleid_fold_of(k, 0, 0, 0, &u, NULL) == KALEID_E_ARGUMENT
              && kaleid_fold_of(k, 17, 0, 0, &u, &v) == KALEID_E_ARGUMENT && kaleid_weights_at(NULL, 0, 0, 0, 0, &w) == KALEID_E_ARGUMENT
              && kaleid_weights_at(k, 0, 0, 0, 0, NULL) == KALEID_E_ARGUMENT && kaleid_weights_at(k, 0, 17, 0, 0, &w) == KALEID_E_ARGUMENT
              && kaleid_weights_at(k, 0, 0, 0, 16, &w) == KALEID_E_ARGUMENT && kaleid_colour_at(k, 0, 17, &p, rgba) == KALEID_E_ARGUMENT
              && kaleid_colour_at(NULL, 0, 0, &p, rgba) == KALEID_E_ARGUMENT && kaleid_colour_at(k, 0, 0, &p, NULL) == KALEID_E_ARGUMENT
              && kaleid_mirrors_hold(k, 0, 17, &held) == KALEID_E_ARGUMENT,
              "and with the wall put back it holds, and nothing is answered for a size that is odd or a place to put it that is not there");
        kaleid_free(k);
        how_given(&how, 64, 1);
    }
    /* A how that is shorter than this build's, as an older caller's is. */
    memset(&how, 0, sizeof how);
    how.size = 8;
    how.side = 32;
    how.seconds = 99;
    code = kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how);
    check(code == KALEID_OK && kaleid_how_of(k)->side == 32 && kaleid_how_of(k)->seconds == KALEID_SECONDS_DEFAULT && kaleid_frames_of(k) == 300,
          "a how of 8 bytes is read for 8 bytes, and the rest is this module's own choice");
    kaleid_free(k);
    code = kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, NULL);
    check(code == KALEID_OK && kaleid_how_of(k)->side == KALEID_SIDE_DEFAULT && kaleid_how_of(k)->quality == KALEID_QUALITY_DEFAULT, "and no how at all is all of it");
    kaleid_free(k);

    /* Memory: the same bytes for a loop of any length, and at every
     * asking that fails, the answer and nothing left held. */
    how_given(&how, 64, 1);
    counting_begins(-1);
    kaleid_make(&k, &colours, (const uint8_t *)"amber", 5, &how);
    kaleid_frame(k, 29, 0, one);
    kaleid_frame(k, 3, 32, one);
    kaleid_mirrors_hold(k, 0, 180, &held);
    kaleid_free(k);
    bytes_short = asked_bytes;
    askings = asked;
    check(live == 0 && askings >= 4, "a kaleidoscope gives back all it took");
    how_given(&how, 64, 10);
    counting_begins(-1);
    kaleid_make(&k, &colours, (const uint8_t *)"amber", 5, &how);
    kaleid_frame(k, 299, 0, one);
    kaleid_frame(k, 3, 32, one);
    kaleid_mirrors_hold(k, 0, 180, &held);
    kaleid_free(k);
    bytes_long = asked_bytes;
    check(bytes_long == bytes_short, "and takes the same bytes for 300 frames as for 30");
    wrong = 0;
    for (n = 0; n < askings; n++) {
        counting_begins(n);
        k = NULL;
        code = kaleid_make(&k, &colours, (const uint8_t *)"amber", 5, &how);
        if (code == KALEID_OK)
            code = kaleid_frame(k, 299, 0, one);
        if (code == KALEID_OK)
            code = kaleid_frame(k, 3, 32, one);
        if (code == KALEID_OK)
            code = kaleid_mirrors_hold(k, 0, 180, &held);
        if (code != KALEID_E_MEMORY)
            wrong++;
        /* What failed leaves the kaleidoscope good for what it had. */
        fail_after = -1;
        if (k && kaleid_frame(k, 0, 0, two) != KALEID_OK)
            wrong++;
        kaleid_free(k);
        if (live != 0)
            wrong++;
    }
    kaleid_set_allocator(NULL);
    printf("# a kaleidoscope, a frame at another size and a check at a third ask for memory %ld times\n", askings);
    check(wrong == 0, "with each asking failing in turn: no memory is the answer, nothing is left held, and what was made still draws");
    free(one);
    free(two);
}

/* ---- a chain of seeds --------------------------------------------------------------- */

static void chain_checks(void)
{
    kaleid_colours colours;
    kaleid_how how;
    kaleid_held held;
    kaleid_link links[KALEID_LINKS_MOST + 1];
    kaleid *chain = NULL, *first = NULL;
    const kaleid_scene *scene = NULL;
    const kaleid_arrangement *a = NULL;
    kaleid_weights w;
    kaleid_point p;
    uint8_t *one = malloc(64 * 64 * 4), *two = malloc(64 * 64 * 4), rgba[4], alone[4];
    uint32_t frames = 0, begins = 0, i, sum;
    unsigned long wrong = 0;
    long askings, n;
    int code;

    colours_given(&colours);
    how_given(&how, 64, 1);
    memset(links, 0, sizeof links);
    for (i = 0; i <= KALEID_LINKS_MOST; i++) {
        links[i].seed = (const uint8_t *)"tulip amber glass" + 6 * (i % 3);
        links[i].len  = 5;
    }
    links[1].seconds = 2;
    check(kaleid_make_chain(NULL, &colours, links, 2, 1, &how, NULL) == KALEID_E_ARGUMENT && kaleid_make_chain(&chain, NULL, links, 2, 1, &how, NULL) == KALEID_E_ARGUMENT
          && kaleid_make_chain(&chain, &colours, NULL, 2, 1, &how, NULL) == KALEID_E_ARGUMENT && kaleid_make_chain(&chain, &colours, links, 0, 1, &how, NULL) == KALEID_E_ARGUMENT
          && kaleid_make_chain(&chain, &colours, links, KALEID_LINKS_MOST + 1, 1, &how, NULL) == KALEID_E_ARGUMENT && chain == NULL,
          "a chain is not made from nothing, of no seeds or of 65");
    links[2].seed = NULL;
    code = kaleid_make_chain(&chain, &colours, links, 3, 1, &how, NULL);
    links[2].seed = (const uint8_t *)"glass";
    links[2].seconds = 3601;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&chain, &colours, links, 3, 1, &how, NULL) == KALEID_E_ARGUMENT && chain == NULL,
          "nor with a seed that has a length and no bytes, or one that plays for more than an hour");
    links[2].seconds = 0;
    check(kaleid_make_chain(&chain, &colours, links, 3, 2, &how, NULL) == KALEID_E_ARGUMENT && chain == NULL, "nor with a transition longer than its shortest seed plays");

    /* Three seeds of one, two and one seconds, and a second of each
     * blended into the next. */
    code = kaleid_make_chain(&chain, &colours, links, 3, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_parts_of(chain) == 3 && kaleid_frames_of(chain) == 120 && kaleid_seconds_of(chain) == 4 && kaleid_blend_of(chain) == 30
          && kaleid_blend_seconds_of(chain) == 1 && kaleid_parts_of(NULL) == 0 && kaleid_seconds_of(NULL) == 0 && kaleid_blend_of(NULL) == 0
          && kaleid_blend_seconds_of(NULL) == 0, "a chain of three seeds is as long as the three together");
    check(kaleid_part_of(chain, 1, 0, &scene, &a, &frames, &begins) == KALEID_OK && frames == 60 && begins == 30 && scene && a
          && kaleid_part_of(chain, 2, 0, NULL, NULL, NULL, NULL) == KALEID_OK && kaleid_part_of(chain, 3, 0, &scene, &a, &frames, &begins) == KALEID_E_ARGUMENT
          && kaleid_part_of(NULL, 0, 0, &scene, &a, &frames, &begins) == KALEID_E_ARGUMENT && kaleid_part_of(chain, 0, 17, &scene, &a, &frames, &begins) == KALEID_E_ARGUMENT,
          "each seed of it says where it begins and how long it plays, and a fourth there is none of");
    /* The second seed alone, for its first second, which nothing blends into. */
    how_given(&how, 64, 2);
    kaleid_make(&first, &colours, (const uint8_t *)"amber", 5, &how);
    kaleid_frame(chain, 40, 0, one);
    kaleid_frame(first, 10, 0, two);
    check(memcmp(one, two, 64 * 64 * 4) == 0, "a frame of the chain outside a transition is the frame of its seed alone");
    kaleid_frame(chain, 75, 0, one);
    kaleid_frame(first, 45, 0, two);
    kaleid_weights_at(chain, 75, 0, 20, 31, &w);
    for (i = 0, sum = 0; i < 5; i++)
        sum += w.of[i];
    kaleid_part_of(chain, 1, 0, NULL, &a, NULL, NULL);
    kaleid_point_of_pixel(&p, a, 64, 20, 31);
    kaleid_colour_at(chain, 75, 0, &p, rgba);
    kaleid_colour_at(first, 45, 0, &p, alone);
    check(memcmp(one, two, 64 * 64 * 4) != 0 && sum == KALEID_WEIGHTS_SUM && memcmp(rgba, alone, 4) == 0,
          "within one it is a blend whose weights are whole, and the picture at a point is the first seed's own");
    check(kaleid_mirrors_hold(chain, 75, 0, &held) == KALEID_OK && held.differ == 0 && held.walls > 3 && kaleid_mirrors_hold(chain, 75, 32, &held) == KALEID_OK
          && held.differ == 0, "and check one holds there for each of its two seeds, at its own size and at another");
    kaleid_check_wall_moved(chain, 0, 100000000);
    check(kaleid_mirrors_hold(chain, 75, 0, &held) == KALEID_E_FOLD, "a wall moved out of reach is refused there as anywhere");
    kaleid_check_wall_moved(chain, 0, 0);
    kaleid_free(first);
    kaleid_free(chain);

    /* Memory failing at each asking of a chain, of a frame of two seeds at
     * another size and of a check there. */
    how_given(&how, 64, 1);
    counting_begins(-1);
    kaleid_make_chain(&chain, &colours, links, 3, 1, &how, NULL);
    kaleid_frame(chain, 75, 32, one);
    kaleid_mirrors_hold(chain, 75, 32, &held);
    kaleid_free(chain);
    askings = asked;
    for (n = 0; n < askings; n++) {
        counting_begins(n);
        chain = NULL;
        code = kaleid_make_chain(&chain, &colours, links, 3, 1, &how, NULL);
        if (code == KALEID_OK)
            code = kaleid_frame(chain, 75, 32, one);
        if (code == KALEID_OK)
            code = kaleid_mirrors_hold(chain, 75, 32, &held);
        if (code != KALEID_E_MEMORY)
            wrong++;
        kaleid_free(chain);
        if (live != 0)
            wrong++;
    }
    kaleid_set_allocator(NULL);
    printf("# a chain of three seeds, a frame of two of them at another size and a check there ask for memory %ld times\n", askings);
    check(askings >= 8 && wrong == 0, "with each asking failing in turn: no memory is the answer, and nothing is left held");
    free(one);
    free(two);
}

/* ---- phase 24: the video and check two --------------------------------------------------- */

static int stop_at = 0, called = 0;

static int each_counts(void *with, uint32_t done, uint32_t of)
{
    (void)with;
    (void)of;
    called++;
    return stop_at && done >= (uint32_t)stop_at;
}

#ifdef KALEID_WITH_FRAMES

static int there(const char *path)
{
    struct stat said;

    return stat(path, &said) == 0;
}

static long seam_fail_at = -1, seam_calls = 0;

static int seam_fails(void)
{
    if (seam_calls++ == seam_fail_at) {
        errno = ENOSPC;
        return 1;
    }
    return 0;
}

static int seam_begun(const char *path) { return seam_fails() ? -1 : open(path, O_WRONLY | O_CREAT | O_EXCL, 0666); }
static long seam_put(int file, const void *bytes, size_t count) { return seam_fails() ? -1 : (long)write(file, bytes, count); }
static int seam_sought(int file, uint32_t place) { return seam_fails() ? -1 : (lseek(file, (off_t)place, SEEK_SET) < 0 ? -1 : 0); }
static int seam_sure(int file) { (void)file; return seam_fails() ? -1 : 0; }
static int seam_ended(int file) { int broke = seam_fails(), closed = close(file); return broke ? -1 : closed; }
static int seam_named(const char *from, const char *to) { return seam_fails() ? -1 : rename(from, to); }
static int seam_gone(const char *path) { return unlink(path); }

static const vidfrm_filing seam = { seam_begun, seam_put, seam_sought, seam_sure, seam_ended, seam_named, seam_gone };

static long frames_fail_after = -1, frames_asked = 0, frames_live = 0;

static void *frames_take(size_t size)
{
    void *p;

    frames_asked++;
    if (frames_fail_after == 0)
        return NULL;
    if (frames_fail_after > 0)
        frames_fail_after--;
    p = malloc(size);
    if (p) {
        memset(p, 0x5A, size);
        frames_live++;
    }
    return p;
}

/* More room for what is held: an asking like any other. */
static void *frames_more(void *held, size_t size)
{
    void *p;

    frames_asked++;
    if (frames_fail_after == 0)
        return NULL;
    if (frames_fail_after > 0)
        frames_fail_after--;
    p = realloc(held, size);
    if (p && !held)
        frames_live++;
    return p;
}

static void frames_give(void *held)
{
    if (held)
        frames_live--;
    free(held);
}

static const vidfrm_allocator frames_counting = { frames_take, frames_more, frames_give };

static void video_checks(void)
{
    static const char path[] = "ctest/kaleid_ctest.mp4", writing[] = "ctest/kaleid_ctest.mp4.writing";
    kaleid_colours colours;
    kaleid_how how;
    kaleid_written written;
    kaleid_decoded read;
    kaleid *k = NULL, *other = NULL;
    unsigned long wrong = 0, left = 0;
    long calls, n, askings;
    int code, why = 0;

    kaleid_set_frames(vidfrm_abi_table());
    check(kaleid_frames_had() && kaleid_frames() == vidfrm_abi_table(), "with the sources of Video::Frames beside it the harness has its table");
    kaleid_set_frames(NULL);
    check(!kaleid_frames_had(), "which can be taken away again");
    kaleid_set_frames(vidfrm_abi_table());
    colours_given(&colours);
    how_given(&how, 64, 1);
    kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how);
    remove(path);
    code = kaleid_write(k, path, NULL, NULL, &written, &why);
    check(code == KALEID_OK && written.frames == 30 && written.bytes > 1000 && there(path) && !there(writing), "a video of 30 frames is written");
    code = kaleid_decodes(k, path, each_counts, NULL, &read, &why);
    check(code == KALEID_OK && read.ok && read.said && read.frames == 30 && read.exact == 30 && read.first == -1 && read.largest > 0 && read.largest <= read.bound,
          "check two holds for it: every frame exact and near");
    check(called == 30, "and each was called after every frame");
    kaleid_make(&other, &colours, (const uint8_t *)"amber", 5, &how);
    code = kaleid_decodes(other, path, NULL, NULL, &read, &why);
    check(code == KALEID_OK && !read.ok && read.first == 0 && read.exact == 0, "and fails at the first frame for a kaleidoscope of another seed");
    kaleid_free(other);
    check(kaleid_distance_most(1) == 750000 && kaleid_distance_most(70) == 4500 && kaleid_distance_most(100) == 400 && kaleid_distance_most(0) == 750000
          && kaleid_distance_most(101) == 400 && kaleid_distance_most(60) < kaleid_distance_most(59), "the bound of check two falls as the quality rises");

    /* each stopping the work: nothing is left. */
    remove(path);
    stop_at = 10;
    called  = 0;
    code = kaleid_write(k, path, each_counts, NULL, &written, &why);
    stop_at = 0;
    check(code == KALEID_E_ARGUMENT && called == 10 && !there(path) && !there(writing), "each answering 1 at frame 10 stops the writing, and nothing is left at the path or beside it");

    /* A disk that fails at each system call of writing the file. */
    vidfrm_set_filing(&seam);
    seam_fail_at = -1;
    seam_calls   = 0;
    code  = kaleid_write(k, path, NULL, NULL, &written, &why);
    calls = seam_calls;
    remove(path);
    for (n = 0; n < calls && code == KALEID_OK; n++) {
        seam_fail_at = n;
        seam_calls   = 0;
        why = -7;
        if (kaleid_write(k, path, NULL, NULL, &written, &why) != KALEID_E_FRAMES || why != ENOSPC || kaleid_frames_answer(k) != VIDFRM_ABI_E_WRITE)
            wrong++;
        if (there(path) || there(writing))
            left++;
        remove(path);
    }
    vidfrm_set_filing(NULL);
    printf("# a video of 30 frames is written in %ld system calls\n", calls);
    check(code == KALEID_OK && calls > 30 && wrong == 0, "a disk that fails at each of them in turn: the answer is frames, with Video::Frames' own answer and the system's reason kept");
    check(left == 0, "and no file is left");
    check(kaleid_write(k, "ctest/no/such/x.mp4", NULL, NULL, &written, &why) == KALEID_E_FRAMES && why == ENOENT && kaleid_frames_answer(k) == VIDFRM_ABI_E_WRITE,
          "a path in no directory could not be written, for the system's reason");
    check(kaleid_decodes(k, "ctest/none.mp4", NULL, NULL, &read, &why) == KALEID_E_FRAMES && why == ENOENT && kaleid_frames_answer(k) == VIDFRM_ABI_E_FILE && !read.ok,
          "and a file that is not there could not be read");
    check(kaleid_decodes(k, "ctest/main.c", NULL, NULL, &read, &why) == KALEID_E_FRAMES && kaleid_frames_answer(k) == VIDFRM_ABI_E_VIDEO, "and this file is no video");
    check(kaleid_write(NULL, path, NULL, NULL, &written, &why) == KALEID_E_ARGUMENT && kaleid_write(k, NULL, NULL, NULL, &written, &why) == KALEID_E_ARGUMENT
          && kaleid_write(k, path, NULL, NULL, NULL, &why) == KALEID_E_ARGUMENT
          && kaleid_decodes(k, path, NULL, NULL, NULL, &why) == KALEID_E_ARGUMENT && kaleid_decodes(NULL, path, NULL, NULL, &read, &why) == KALEID_E_ARGUMENT,
          "nothing is written or read for a kaleidoscope or a path that is not there");

    /* Memory in Video::Frames failing at each asking, while a video is
     * written and read back. */
    kaleid_write(k, path, NULL, NULL, &written, NULL);
    vidfrm_set_allocator(&frames_counting);
    frames_fail_after = -1;
    frames_asked = 0;
    code = kaleid_write(k, "ctest/kaleid_ctest_2.mp4", NULL, NULL, &written, &why);
    if (code == KALEID_OK)
        code = kaleid_decodes(k, path, NULL, NULL, &read, &why);
    askings = frames_asked;
    wrong = left = 0;
    for (n = 0; n < askings && n < 400 && code == KALEID_OK; n++) {
        int said;

        frames_fail_after = n;
        said = kaleid_write(k, "ctest/kaleid_ctest_2.mp4", NULL, NULL, &written, &why);
        if (said == KALEID_OK)
            said = kaleid_decodes(k, path, NULL, NULL, &read, &why);
        if (said != KALEID_E_MEMORY)
            wrong++;
        if (frames_live != 0)
            left++;
        remove("ctest/kaleid_ctest_2.mp4");
    }
    vidfrm_set_allocator(NULL);
    remove("ctest/kaleid_ctest_2.mp4");
    printf("# writing a video and reading it back asks Video::Frames for memory %ld times\n", askings);
    check(code == KALEID_OK && wrong == 0 && left == 0, "with each of the first 400 failing in turn: no memory is the answer, and nothing of Video::Frames is left held");
    kaleid_free(k);
    remove(path);
}

#else

static void video_checks(void)
{
    kaleid_colours colours;
    kaleid_how how;
    kaleid_written written;
    kaleid_decoded read;
    kaleid *k = NULL;
    FILE *made;
    int why = -1, wrote, decoded;

    /* With no table, the video meets the table of refusals. */
    kaleid_set_frames(NULL);
    colours_given(&colours);
    how_given(&how, 32, 1);
    kaleid_make(&k, &colours, (const uint8_t *)"tulip", 5, &how);
    wrote = kaleid_write(k, "ctest/kaleid_ctest.mp4", each_counts, NULL, &written, &why);
    check(wrote == KALEID_E_FRAMES && kaleid_frames_answer(k) == VIDFRM_ABI_E_ARGUMENT && why == 0 && written.frames == 0 && called == 0,
          "with no table of Video::Frames a video is refused, and its own refusal is kept");
    made = fopen("ctest/kaleid_ctest.mp4", "rb");
    check(made == NULL, "and no file is made");
    if (made)
        fclose(made);
    decoded = kaleid_decodes(k, "ctest/main.c", NULL, NULL, &read, &why);
    check(decoded == KALEID_E_FRAMES && !read.ok && read.first == -1, "and so is a check of one");
    check(kaleid_write(NULL, "x", NULL, NULL, &written, NULL) == KALEID_E_ARGUMENT && kaleid_decodes(k, NULL, NULL, NULL, &read, NULL) == KALEID_E_ARGUMENT
          && kaleid_write(k, NULL, NULL, NULL, &written, NULL) == KALEID_E_ARGUMENT && kaleid_write(k, "x", NULL, NULL, NULL, NULL) == KALEID_E_ARGUMENT
          && kaleid_decodes(NULL, "x", NULL, NULL, &read, NULL) == KALEID_E_ARGUMENT && kaleid_decodes(k, "x", NULL, NULL, NULL, NULL) == KALEID_E_ARGUMENT
          && kaleid_frames_answer(NULL) == 0, "nothing is written or read for a kaleidoscope, a path or a place for the answer that is not there");
    check(kaleid_write(k, "ctest/kaleid_ctest.mp4", NULL, NULL, &written, NULL) == KALEID_E_FRAMES
          && kaleid_decodes(k, "ctest/main.c", NULL, NULL, &read, NULL) == KALEID_E_FRAMES, "and a refusal is one with nowhere to put its reason");
    check(kaleid_distance_most(1) == 750000 && kaleid_distance_most(70) == 4500 && kaleid_distance_most(100) == 400
          && kaleid_distance_most(0) == 750000 && kaleid_distance_most(101) == 400 && kaleid_distance_most(60) < kaleid_distance_most(59),
          "the bound of check two is what was measured, with room, and falls as the quality rises");
    kaleid_free(k);
}

#endif

int main(void)
{
    plumbing_checks();
    random_checks();
    fixed_checks();
    fold_checks();
    chamber_checks();
    colour_checks();
    shape_checks();
    scene_checks();
    frame_checks();
    chain_checks();
    video_checks();
    printf("1..%d\n", checks);
    if (failed)
        printf("# %d of %d checks failed\n", failed, checks);
    return failed ? 1 : 0;
}
