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
#include "kaleid/space.h"
#include "kaleid/room.h"
#include "kaleid/solid.h"
#include "kaleid/light.h"
#include "kaleid/scene3.h"
#include "kaleid/threads.h"
#include "kaleid/tube.h"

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
#include <stddef.h>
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
    writer = (vidfrm_abi_writer *)&planes;
    why    = 7;
    code   = (none->writer_begin_with)("nowhere.mp4", &how, NULL, 1, &writer, &why);
    refusals += code == VIDFRM_ABI_E_ARGUMENT && writer == NULL && why == 0;
    check(refusals == 13, "every member of it refuses, and hands back nothing to follow");
    /* With NULL where an answer would be put, a refusal is still one. */
    check((none->writer_begin)("nowhere.mp4", &how, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->reader_open)("nowhere.mp4", 16, NULL, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->player_begin)(&show, NULL) == VIDFRM_ABI_E_ARGUMENT && (none->writer_end)(NULL, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT
          && (none->writer_begin_with)("nowhere.mp4", &how, NULL, 1, NULL, NULL) == VIDFRM_ABI_E_ARGUMENT,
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
        s.how_far   = 256;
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
        s.how_far    = 256;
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
    s.how_far    = 256;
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
    s.how_far = 128;
    s.to  = KALEID_TO_INK;
    kaleid_shape_ready(&ready, &s, &at, 0);
    kaleid_ready_weights(&w, &ready, 0, 42000, 30000, 0, 4);
    wrong += w.of[0] != KALEID_WEIGHTS_SUM / 2 || w.of[2] != KALEID_WEIGHTS_SUM / 2;
    s.how_far    = 999;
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
    s.how_far    = 256;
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
                || scene.shape[s].to > KALEID_TO_INK || scene.shape[s].how_far > 256)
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

/* ---- space: rays, mirrors and the box room --------------------------------------- */

/* Whether a over b is under c over d, for b and d over nought, with the
 * two products worked out in 128 bits from halves of 32: another way to
 * the answer the engine reaches in 64. */
static int under(int64_t a, int64_t b, int64_t c, int64_t d)
{
    uint64_t left[2], right[2], x, y, low, mid_one, mid_two, high;
    int n;

    for (n = 0; n < 2; n++) {
        x = (uint64_t)(n ? c : a);
        y = (uint64_t)(n ? b : d);
        low     = (x & 0xFFFFFFFFu) * (y & 0xFFFFFFFFu);
        mid_one = (x >> 32) * (y & 0xFFFFFFFFu);
        mid_two = (x & 0xFFFFFFFFu) * (y >> 32);
        high    = (x >> 32) * (y >> 32);
        mid_one += low >> 32;
        mid_two += mid_one & 0xFFFFFFFFu;
        (n ? right : left)[0] = (mid_two << 32) | (low & 0xFFFFFFFFu);
        (n ? right : left)[1] = high + (mid_one >> 32) + (mid_two >> 32);
    }
    return left[1] < right[1] || (left[1] == right[1] && left[0] < right[0]);
}

static void space_checks(void)
{
    kaleid_room room;
    kaleid_ray ray, back;
    kaleid_solid ball[KALEID_SOLIDS_MOST + 1];
    kaleid_met met;
    kaleid_sight sight = { 4, 800, 85 };
    kaleid_eye eye;
    kaleid_light light;
    kaleid_colours given, palette;
    kaleid_weights w;
    int32_t at[3], way[3], toward[3];
    int64_t upper = 0, lower = 0;
    uint8_t *frame = malloc(64 * 48 * 4);
    unsigned long wrong = 0;
    uint32_t n, images = 0, sum, i;
    int k, first;

    check(kaleid_near(7, 2) == 4 && kaleid_near(-7, 2) == -4 && kaleid_near(5, 3) == 2 && kaleid_near(0, 9) == 0 && kaleid_near(INT64_C(-4611686018427387904), 3) < 0,
          "the nearest whole number to a fraction, a half going away from nought either side of it");
    check(kaleid_room_box(NULL, 1, 1, 1) == KALEID_E_ARGUMENT && kaleid_room_box(&room, 0, 1, 1) == KALEID_E_ARGUMENT && kaleid_room_box(&room, 1, -1, 1) == KALEID_E_ARGUMENT
          && kaleid_room_box(&room, 1, 1, KALEID_ROOM_MOST + 1) == KALEID_E_ARGUMENT && kaleid_room_box(&room, 70000, 90000, KALEID_ROOM_MOST) == KALEID_OK
          && room.mirrors == 6 && room.dims == 3, "a box has three sizes over nought and no more than a room may be, and six mirrors");
    /* A million rays: the mirror met first is the one a making in 128
     * bits gives, and the image of an image is the ray. */
    kaleid_room_box(&room, 70000, 90000, 110000);
    for (n = 0; n < 1000000; n++) {
        int64_t best_upper = 0, best_lower = 0, this_upper, this_lower;
        int want = -1;
        unsigned m;

        for (k = 0; k < 3; k++) {
            at[k]  = (int32_t)drawn(k == 0 ? 70001 : k == 1 ? 90001 : 110001);
            way[k] = (int32_t)drawn(1u << 28) - (1 << 27);
        }
        if (kaleid_room_ray(&ray, &room, at, way) != KALEID_OK)
            continue;
        for (m = 0; m < 6; m++)
            if (kaleid_ray_meets(&ray, &room.mirror[m], 3, &this_upper, &this_lower) && (want < 0 || under(this_upper, this_lower, best_upper, best_lower))) {
                want       = (int)m;
                best_upper = this_upper;
                best_lower = this_lower;
            }
        first = kaleid_first_of(&ray, room.mirror, 6, 3, &upper, &lower);
        if (first != want || upper != best_upper || lower != best_lower)
            wrong++;
        back = ray;
        kaleid_ray_image(&back, &room.mirror[n % 6], 3);
        kaleid_ray_image(&back, &room.mirror[n % 6], 3);
        if (memcmp(&back, &ray, sizeof ray) != 0)
            wrong++;
    }
    check(wrong == 0, "a million rays in a box: the mirror met first is the one a making in 128 bits gives, and the image of an image is the ray");
    at[0] = at[1] = at[2] = 1000;
    way[0] = way[1] = way[2] = 0;
    check(kaleid_room_ray(&ray, &room, at, way) == KALEID_E_ARGUMENT && kaleid_room_ray(NULL, &room, at, way) == KALEID_E_ARGUMENT
          && kaleid_room_ray(&ray, NULL, at, way) == KALEID_E_ARGUMENT && kaleid_room_ray(&ray, &room, NULL, way) == KALEID_E_ARGUMENT
          && kaleid_room_ray(&ray, &room, at, NULL) == KALEID_E_ARGUMENT, "a ray is not made of nothing, nor of a way of no length");
    way[0] = KALEID_WAY_MOST;
    wrong = kaleid_room_ray(&ray, &room, at, way) != KALEID_E_ARGUMENT;
    way[0] = -KALEID_WAY_MOST;
    wrong += kaleid_room_ray(&ray, &room, at, way) != KALEID_E_ARGUMENT;
    way[0] = 5;
    at[2] = KALEID_EYE_MOST;
    wrong += kaleid_room_ray(&ray, &room, at, way) != KALEID_E_ARGUMENT;
    at[2] = -KALEID_EYE_MOST;
    wrong += kaleid_room_ray(&ray, &room, at, way) != KALEID_E_ARGUMENT;
    check(wrong == 0, "nor of a place or a way further from nought than it may be");

    /* An eye outside the box is brought into it, and one too far outside
     * is refused. */
    at[0] = 70000 + 3000;
    at[1] = -2000;
    at[2] = 1000;
    kaleid_room_ray(&ray, &room, at, way);
    check(kaleid_room_within(&room, &ray, &images) == KALEID_OK && images == 2 && ray.eye.at[0] == 70000 - 3000 && ray.eye.at[1] == 2000 && ray.way.at[0] == -5
          && kaleid_room_within(&room, &ray, NULL) == KALEID_OK && kaleid_room_within(NULL, &ray, &images) == KALEID_E_ARGUMENT
          && kaleid_room_within(&room, NULL, &images) == KALEID_E_ARGUMENT, "an eye past two mirrors of a box is brought into it by two images");
    at[0] = 70000 * 70;
    kaleid_room_ray(&ray, &room, at, way);
    back = ray;
    check(kaleid_room_within(&room, &back, &images) == KALEID_E_FOLD && kaleid_ray_followed(&room, NULL, 0, &ray, &sight, &met) == KALEID_E_FOLD,
          "and one seventy boxes away is refused, since a ray takes no more than 64 images");

    /* Balls, and what is no following. */
    memset(ball, 0, sizeof ball);
    for (n = 0; n <= KALEID_SOLIDS_MOST; n++) {
        ball[n].making = KALEID_BALL;
        ball[n].at[0]  = 10000 + (int32_t)(n % 4) * 15000;
        ball[n].at[1]  = 12000 + (int32_t)(n / 4 % 4) * 20000;
        ball[n].at[2]  = 14000 + (int32_t)(n / 16) * 30000;
        ball[n].reach  = 5000;
        ball[n].colour = n % 3;
    }
    at[0] = 35000;
    at[1] = 45000;
    at[2] = 55000;
    way[0] = 3;
    way[1] = 1;
    way[2] = -2;
    kaleid_room_ray(&ray, &room, at, way);
    wrong = kaleid_ray_followed(NULL, ball, 6, &ray, &sight, &met) != KALEID_E_ARGUMENT || kaleid_ray_followed(&room, ball, 6, NULL, &sight, &met) != KALEID_E_ARGUMENT
         || kaleid_ray_followed(&room, ball, 6, &ray, &sight, NULL) != KALEID_E_ARGUMENT || kaleid_ray_followed(&room, NULL, 6, &ray, &sight, &met) != KALEID_E_ARGUMENT
         || kaleid_ray_followed(&room, ball, 6, &ray, NULL, &met) != KALEID_E_ARGUMENT
         || kaleid_ray_followed(&room, ball, KALEID_SOLIDS_MOST + 1, &ray, &sight, &met) != KALEID_E_ARGUMENT;
    sight.depth = KALEID_DEPTH_MOST + 1;
    wrong += kaleid_ray_followed(&room, ball, 6, &ray, &sight, &met) != KALEID_E_ARGUMENT;
    sight.depth = KALEID_DEPTH_MOST;
    wrong += kaleid_ray_followed(&room, ball, KALEID_SOLIDS_MOST, &ray, &sight, &met) != KALEID_OK;
    sight.depth = 4;
    check(wrong == 0, "a ray is followed in a room, to somewhere, among no more solids and through no more mirrors than may be");
    memset(&back, 0, sizeof back);
    back.eye = ray.eye;
    check(kaleid_ray_followed(&room, ball, 6, &back, &sight, &met) == KALEID_E_ARGUMENT, "and a ray with a way of no length is followed nowhere");
    /* A room with no mirror in a ray's way lets it leave. */
    room.mirrors = 0;
    check(kaleid_ray_followed(&room, NULL, 0, &ray, &sight, &met) == KALEID_OK && met.ended == KALEID_MET_LEFT && met.solid == -1 && met.mirrors == 0,
          "a ray that meets no mirror and no solid leaves");
    room.mirrors = 6;

    /* The eye. */
    toward[0] = 30000;
    toward[1] = 80000;
    toward[2] = 50000;
    check(kaleid_eye_looking(NULL, at, toward, 52000) == KALEID_E_ARGUMENT && kaleid_eye_looking(&eye, NULL, toward, 52000) == KALEID_E_ARGUMENT
          && kaleid_eye_looking(&eye, at, NULL, 52000) == KALEID_E_ARGUMENT && kaleid_eye_looking(&eye, at, toward, 0) == KALEID_E_ARGUMENT
          && kaleid_eye_looking(&eye, at, at, 52000) == KALEID_E_ARGUMENT, "an eye is somewhere, looks somewhere else and has a lens");
    toward[0] = at[0];
    toward[1] = at[1];
    toward[2] = at[2] + 500;
    wrong = kaleid_eye_looking(&eye, at, toward, 52000) != KALEID_E_ARGUMENT;
    toward[0] = 30000;
    toward[1] = 80000;
    toward[2] = 50000;
    wrong += kaleid_eye_looking(&eye, at, toward, 52000) != KALEID_OK;
    {
        /* Its three ways are each of length one and square to each other. */
        int64_t one = (int64_t)KALEID_SINE_ONE * KALEID_SINE_ONE, across = 0, along[3] = { 0, 0, 0 };

        for (k = 0; k < 3; k++) {
            along[0] += (int64_t)eye.ahead[k] * eye.ahead[k];
            along[1] += (int64_t)eye.right[k] * eye.right[k];
            along[2] += (int64_t)eye.up[k] * eye.up[k];
            across   += llabs((int64_t)eye.ahead[k] * eye.right[k]) > 0 ? (int64_t)eye.ahead[k] * eye.right[k] : 0;
        }
        for (k = 0; k < 3; k++)
            wrong += llabs(along[k] - one) > one / 100000;
        wrong += llabs(across) > one / 100000 || eye.up[2] <= 0;
    }
    kaleid_eye_way(way, &eye, 64, 48, 0, 0);
    wrong += kaleid_room_ray(&ray, &room, eye.at, way) != KALEID_OK;
    kaleid_eye_way(way, &eye, 4096, 4096, 4095, 4095);
    wrong += kaleid_room_ray(&ray, &room, eye.at, way) != KALEID_OK;
    eye.lens = 4 * KALEID_ONE;
    kaleid_eye_way(way, &eye, 4096, 4096, 0, 4095);
    wrong += kaleid_room_ray(&ray, &room, eye.at, way) != KALEID_OK || kaleid_eye_grain(&eye, 4096, 16) != 1024;
    eye.lens = 52000;
    check(wrong == 0, "an eye's three ways are of length one and square to each other, and its way through any pixel of any frame is a way a ray may have");

    /* The look, and a frame. */
    memset(&given, 0, sizeof given);
    given.count = 3;
    for (i = 0; i < 3; i++)
        given.rgb[i][i] = 200;
    kaleid_palette(&palette, &given);
    memset(&light, 0, sizeof light);
    light.from[2] = KALEID_SINE_ONE;
    light.lit     = 96;
    light.shade   = 120;
    light.outline = 800;
    light.dim     = 22;
    wrong = 0;
    for (n = 0; n < 20000; n++) {
        for (k = 0; k < 3; k++)
            way[k] = (int32_t)drawn(1u << 20) - (1 << 19);
        sight.depth = n % 9;
        if (kaleid_room_ray(&ray, &room, at, way) != KALEID_OK || kaleid_ray_followed(&room, ball, 20, &ray, &sight, &met) != KALEID_OK)
            continue;
        kaleid_lit(&w, &light, ball, &met, palette.count, 85);
        for (i = 0, sum = 0; i < palette.count; i++)
            sum += w.of[i];
        if (sum != KALEID_WEIGHTS_SUM || (met.ended != KALEID_MET_SOLID && met.nearest == KALEID_FAR_OFF && w.of[3] != KALEID_WEIGHTS_SUM))
            wrong++;
    }
    check(wrong == 0, "what 20,000 rays met, as weights: they sum to 65,536, and a ray that met nothing and passed nothing is all ink");
    check(kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &palette, 6, 64, 48) == KALEID_OK
          && kaleid_space_frame(NULL, &room, ball, 20, &eye, &light, &palette, 6, 64, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, NULL, ball, 20, &eye, &light, &palette, 6, 64, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, NULL, &light, &palette, 6, 64, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, &eye, NULL, &palette, 6, 64, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, &eye, &light, NULL, 6, 64, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &given, 6, 0, 48) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &palette, 6, 64, 0) == KALEID_E_ARGUMENT
          && kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &palette, KALEID_DEPTH_MOST + 1, 64, 48) == KALEID_E_ARGUMENT,
          "a frame of a room is drawn somewhere, of a room, from an eye, in a light and a palette, and to no more depth than may be");
    /* An eye further off than an eye may be has no ray to follow. */
    eye.at[1] = KALEID_EYE_MOST;
    check(kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &palette, 6, 64, 48) == KALEID_E_ARGUMENT, "nor from an eye further off than an eye may be");
    eye.at[1] = at[1];
    given.count = 2;
    check(kaleid_space_frame(frame, &room, ball, 20, &eye, &light, &given, 6, 64, 48) == KALEID_E_ARGUMENT && kaleid_solid_look() == KALEID_SOLID_LOOK,
          "and a palette has ink and light beside one colour at the least");
    free(frame);
}

/* ---- solids ----------------------------------------------------------------------- */

static void solid_checks(void)
{
    kaleid_body body;
    kaleid_solid solid;
    kaleid_room room;
    kaleid_ray ray;
    kaleid_met met;
    kaleid_sight sight = { 6, 655, 90 };
    int32_t at[3] = { 30000, 30000, 30000 }, from[3], way[3], place[3], facing[3];
    int64_t how_far = 0, nearest = 0, nearest_far = 0;
    unsigned long wrong = 0;
    int making, kind, k;
    uint32_t n;

    /* Every making of every flat shape, at the extremes of 32 bits, for
     * the arithmetic alone, and then at sizes it may have. */
    for (making = 0; making < KALEID_MAKINGS; making++)
        for (kind = 0; kind < KALEID_SHAPES; kind++) {
            memset(&body, 0, sizeof body);
            body.making       = making;
            body.flat.kind    = kind;
            body.flat.size    = INT32_MAX;
            body.flat.other   = INT32_MAX;
            body.flat.sides   = 5;
            body.flat.how_far = 256;
            body.flat.hollow  = kind % 2 ? INT32_MAX : 0;
            body.size  = INT32_MAX;
            body.thick = INT32_MAX;
            body.round = INT32_MAX;
            for (k = 0; k < 3; k++) {
                place[k] = k == 1 ? INT32_MIN : INT32_MAX;
                way[k]   = k == 2 ? -KALEID_SINE_ONE : 0;
            }
            kaleid_solid_ready(&solid, &body, place, 0xFFFFFFFFu, 0x80000000u, 12345u);
            for (k = 0; k < 3; k++)
                from[k] = k == 1 ? INT32_MAX : INT32_MIN;
            (void)kaleid_solid_distance(&solid, from);
            (void)kaleid_solid_met(&solid, from, way, INT64_C(1) << 40, INT32_MAX, 8, &how_far, &nearest, &nearest_far);
            kaleid_solid_faces(facing, &solid, from);
            body.flat.size = body.flat.other = body.size = body.thick = body.round = INT32_MIN;
            body.flat.hollow = INT32_MIN;
            kaleid_solid_ready(&solid, &body, at, 0, 0, 0);
            if (solid.reach < 0 || solid.thick != 0 || solid.round != 0)
                wrong++;
            (void)kaleid_solid_distance(&solid, from);
            /* A solid 9,000 across at the middle of a box: under nought
             * at a place inside it and over it far away. */
            body.flat.size   = 9000;
            body.flat.other  = kind == KALEID_DROP ? 20000 : 4000;
            body.flat.hollow = 0;
            body.size  = 9000;
            body.thick = 3000;
            body.round = making == KALEID_TURNED ? 9000 : 0;
            kaleid_solid_ready(&solid, &body, at, 0x20000000u, 0x10000000u, 0x30000000u);
            from[0] = 200000;
            from[1] = -90000;
            from[2] = 70000;
            if (kaleid_solid_distance(&solid, from) < 100000 || solid.reach < 9000)
                wrong++;
        }
    check(wrong == 0, "every making of every flat shape: far from a place far away, with nothing left undefined at the extremes of 32 bits");

    /* A coin 12,000 across and 4,000 thick, and rays at it. */
    memset(&body, 0, sizeof body);
    body.making       = KALEID_SLAB;
    body.flat.kind    = KALEID_DISC;
    body.flat.size    = 12000;
    body.flat.how_far = 256;
    body.thick        = 2000;
    kaleid_solid_ready(&solid, &body, at, 0, 0, 0);
    way[0] = way[1] = 0;
    way[2] = KALEID_SINE_ONE;
    from[0] = from[1] = 30000;
    from[2] = 8000;
    wrong = kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) != 1 || how_far < 20000 - 9 || how_far > 20000;
    /* Stopped short of it by what bounds this part of the ray. */
    wrong += kaleid_solid_met(&solid, from, way, 15000, 500, 8, &how_far, &nearest, &nearest_far) != 0;
    /* Begun inside the ball that bounds it, and inside it. */
    from[2] = 25000;
    wrong += kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) != 1 || how_far < 3000 - 9 || how_far > 3000;
    from[2] = 30000;
    wrong += kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) != 1 || how_far != 0;
    /* Passing its ball by, with a margin under nought. */
    from[0] = 60000;
    from[2] = 8000;
    wrong += kaleid_solid_met(&solid, from, way, 60000, -5, 8, &how_far, &nearest, &nearest_far) != 0 || nearest < (INT64_C(1) << 61);
    /* Passing within the margin of its rim, and noted. */
    from[0] = 30000 + 12000 + 300;
    wrong += kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) != 0 || nearest < 290 || nearest > 300 || nearest_far < 19000
          || nearest_far > 26000;
    /* Through its ball and no nearer than the margin: nothing is noted. */
    from[0] = 30000 + 12000 + 900;
    wrong += kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) != 0 || nearest < (INT64_C(1) << 61);
    kaleid_solid_faces(facing, &solid, from);
    check(wrong == 0, "a ray at a coin meets its face, or stops short of it, begins inside it, passes it by, or passes within the margin of its rim and is noted");
    /* A ray that creeps along a face a hair above it takes every step it
     * may and is said to have missed. */
    from[0] = 18500;
    from[1] = 30000;
    from[2] = 32000 + 9;
    way[0] = KALEID_SINE_ONE;
    way[2] = 0;
    check(kaleid_solid_met(&solid, from, way, 60000, 500, 8, &how_far, &nearest, &nearest_far) == 0 && nearest == 9,
          "a ray that runs a hair above a face for longer than its steps reach has missed it, and came that near");

    /* A million places and a thousand rays among six solids of every
     * making in a box: a ray and its image in a mirror meet the same. */
    kaleid_room_box(&room, 65536, 65536, 65536);
    {
        kaleid_solid six[6];
        static const int makings[6] = { 1, 2, 1, 2, 0, 1 }, kinds[6] = { 7, 0, 8, 4, 0, 1 };

        for (n = 0; n < 6; n++) {
            memset(&body, 0, sizeof body);
            body.making       = makings[n];
            body.flat.kind    = kinds[n];
            body.flat.size    = 7000 + 500 * (int32_t)n;
            body.flat.other   = 3500;
            body.flat.sides   = 5;
            body.flat.how_far = 256;
            body.size  = 6000;
            body.thick = 2000;
            body.round = makings[n] == KALEID_TURNED ? 5000 : 0;
            place[0] = 14000 + (int32_t)(n % 3) * 18000;
            place[1] = 16000 + (int32_t)(n / 3) * 30000;
            place[2] = 20000 + (int32_t)(n * 7 % 4) * 9000;
            kaleid_solid_ready(&six[n], &body, place, n * 0x1F000000u, n * 0x0B000000u, n * 0x25000000u);
        }
        wrong = 0;
        for (n = 0; n < 3000; n++) {
            kaleid_met other;
            kaleid_ray image;

            from[0] = 33000;
            from[1] = 5000;
            from[2] = 36000;
            for (k = 0; k < 3; k++)
                way[k] = (int32_t)drawn(1u << 20) - (1 << 19);
            if (kaleid_room_ray(&ray, &room, from, way) != KALEID_OK)
                continue;
            if (kaleid_ray_followed(&room, six, 6, &ray, &sight, &met) != KALEID_OK)
                wrong++;
            image = ray;
            kaleid_ray_image(&image, &room.mirror[n % 6], 3);
            if (kaleid_ray_followed(&room, six, 6, &image, &sight, &other) != KALEID_OK || memcmp(&met, &other, sizeof met) != 0)
                wrong++;
        }
        check(wrong == 0, "3,000 rays among six solids of every making: each meets what its image in a mirror meets, to the last number");
    }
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

/* Rows shared among threads. */
static uint8_t rows_done[1000];

static int rows_marked(void *with, uint32_t from, uint32_t to)
{
    const uint32_t *fails_at = with;
    uint32_t row;
    int code = KALEID_OK;

    for (row = from; row < to; row++) {
        rows_done[row]++;
        /* Two rows cannot be done, each for another reason. */
        if (fails_at && (row == *fails_at || row == *fails_at + 300))
            code = row == *fails_at ? KALEID_E_FOLD : KALEID_E_MEMORY;
    }
    return code;
}

static void thread_checks(void)
{
    static const unsigned counts[7] = { 0, 1, 2, 3, 7, 64, 1000 };
    unsigned long wrong = 0;
    uint32_t fails_at = 400, row, rows;
    unsigned n;
    int code;

    check(kaleid_threads_here() >= 1, "a machine runs one thread at once at the least");
    for (n = 0; n < 7; n++)
        for (rows = 0; rows <= 1000; rows += rows < 3 ? 1 : 331) {
            memset(rows_done, 0, sizeof rows_done);
            if (kaleid_rows_shared(counts[n], rows, rows_marked, NULL) != KALEID_OK || kaleid_threads_started() >= KALEID_THREADS_MOST)
                wrong++;
            for (row = 0; row < 1000; row++)
                if (rows_done[row] != (row < rows))
                    wrong++;
        }
    check(wrong == 0, "on any number of threads every row is done once and no other, whether there are no rows, fewer rows than threads or a thousand");
    wrong = 0;
    for (n = 0; n < 7; n++) {
        memset(rows_done, 0, sizeof rows_done);
        code = kaleid_rows_shared(counts[n], 1000, rows_marked, &fails_at);
        if (code != KALEID_E_FOLD)
            wrong++;
        for (row = 0; row < 1000; row++)
            if (rows_done[row] != 1)
                wrong++;
    }
    check(wrong == 0, "where rows cannot be done, every row is tried all the same, and the answer is that of the lowest of them");
    check(kaleid_rows_shared(4, 10, NULL, NULL) == KALEID_E_ARGUMENT, "and no work is no work");
    kaleid_threads_refused(0);
    memset(rows_done, 0, sizeof rows_done);
    code = kaleid_rows_shared(8, 1000, rows_marked, NULL);
    for (wrong = 0, row = 0; row < 1000; row++)
        wrong += rows_done[row] != 1;
    check(code == KALEID_OK && wrong == 0 && kaleid_threads_started() == 0, "with no thread to be had the caller's own does every row");
    kaleid_threads_refused(3);
    memset(rows_done, 0, sizeof rows_done);
    code = kaleid_rows_shared(8, 1000, rows_marked, NULL);
    for (wrong = 0, row = 0; row < 1000; row++)
        wrong += rows_done[row] != 1;
    check(code == KALEID_OK && wrong == 0 && kaleid_threads_started() <= 3, "and with three to be had, three and the caller's own");
    kaleid_threads_refused(UINT_MAX);
}

/* Realms inside realms. */
static void zoom_checks(void)
{
    kaleid_zoomed z, next;
    kaleid_colours colours;
    kaleid_how how;
    kaleid_link links[3];
    kaleid *k = NULL;
    const kaleid_scene *scene = NULL;
    uint8_t *one = malloc(48 * 48 * 4);
    uint32_t ring = 0, realm = 0, inked = 0, n;
    unsigned long wrong = 0;
    unsigned bits, r;
    int32_t x = 0, y = 0;
    int code;

    check(kaleid_power(0) == UINT32_C(1) << 30 && kaleid_power(65536) == UINT32_C(1) << 31 && kaleid_power(UINT32_MAX) == UINT32_C(1) << 31
          && kaleid_power(32768) == 1518500250u && kaleid_power(1) > kaleid_power(0), "2 to the power of a part of one runs from one to two, and no further");
    /* Every ratio, at the corners of what a frame may be, at every sixth
     * of a realm's time: a place anywhere in the frame is in a ring. */
    for (bits = 1; bits <= 3; bits++)
        for (n = 0; n < 6; n++) {
            uint32_t wide = n % 2 ? 4096 : 16, high = n % 3 ? 4096 : 16, part = n * 13107;

            if (kaleid_zoom_at(&z, wide, high, bits, part) != KALEID_OK || z.rings < 1 || z.rings > KALEID_RINGS_MOST) {
                wrong++;
                continue;
            }
            for (r = 0; r < 400; r++) {
                int32_t across = (int32_t)drawn(2 * wide) - (int32_t)wide, up = (int32_t)drawn(2 * high) - (int32_t)high;

                ring = kaleid_zoom_ring(&z, across, up, &x, &y, &inked);
                if (ring >= z.rings || inked > 256)
                    wrong++;
            }
            ring = kaleid_zoom_ring(&z, 0, 0, &x, &y, &inked);
            if (ring != z.rings - 1 || x || y)
                wrong++;
        }
    check(wrong == 0, "at every ratio, in the smallest frame and the largest, a place is in a ring of those told apart, and the middle is in the last of them");
    kaleid_zoom_at(&z, 1080, 1080, 2, 65535);
    kaleid_zoom_at(&next, 1080, 1080, 2, 0);
    for (wrong = 0, r = 0; r + 1 < KALEID_RINGS_MOST; r++)
        wrong += z.out[r + 1] > next.out[r] || next.out[r] - z.out[r + 1] > next.out[r] / 10000 + 1;
    check(wrong == 0 && next.within[0] == UINT64_MAX, "when a realm's time is up each ring is where the ring outside it was, and the first has no edge in the frame");
    check(kaleid_zoom_at(NULL, 48, 48, 2, 0) == KALEID_E_ARGUMENT && kaleid_zoom_at(&z, 0, 48, 2, 0) == KALEID_E_ARGUMENT && kaleid_zoom_at(&z, 48, 0, 2, 0) == KALEID_E_ARGUMENT
          && kaleid_zoom_at(&z, 4097, 48, 2, 0) == KALEID_E_ARGUMENT && kaleid_zoom_at(&z, 48, 4097, 2, 0) == KALEID_E_ARGUMENT && kaleid_zoom_at(&z, 48, 48, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_zoom_at(&z, 48, 48, 4, 0) == KALEID_E_ARGUMENT && kaleid_zoom_at(&z, 48, 48, 2, 65536) == KALEID_E_ARGUMENT, "there are no rings of nothing, of no frame, at no ratio or past a realm's time");
    /* A kaleidoscope that zooms in. */
    colours_given(&colours);
    how_given(&how, 48, 1);
    how.zoom = 4;
    memset(links, 0, sizeof links);
    links[0].seed = (const uint8_t *)"tulip";
    links[1].seed = (const uint8_t *)"amber";
    links[2].seed = (const uint8_t *)"glass";
    links[0].len  = links[1].len = links[2].len = 5;
    code = kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_part_realm(k, 2, &scene) && scene && kaleid_part_realm(k, 0, NULL) && !kaleid_part_realm(k, 3, NULL) && !kaleid_part_realm(NULL, 0, NULL)
          && !kaleid_part_tube(k, 0, NULL, NULL, NULL) && !kaleid_part_solid(k, 0, NULL, NULL) && kaleid_blend_seconds_of(k) == 0,
          "a kaleidoscope that zooms in has a realm for each seed, and no blend");
    check(kaleid_frame(k, 7, 0, one) == KALEID_OK && kaleid_ring_at(k, 7, 0, 24, 24, &ring, &realm, &x, &y, &inked) == KALEID_OK && ring > 0 && realm < 3
          && kaleid_ring_at(k, 7, 0, 0, 0, &ring, &realm, &x, &y, &inked) == KALEID_OK && ring == 0 && realm == 0
          && kaleid_ring_at(NULL, 7, 0, 0, 0, &ring, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT && kaleid_ring_at(k, 7, 0, 0, 0, NULL, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT
          && kaleid_ring_at(k, 7, 0, 0, 0, &ring, NULL, &x, &y, &inked) == KALEID_E_ARGUMENT && kaleid_ring_at(k, 7, 0, 0, 0, &ring, &realm, NULL, &y, &inked) == KALEID_E_ARGUMENT
          && kaleid_ring_at(k, 7, 0, 0, 0, &ring, &realm, &x, NULL, &inked) == KALEID_E_ARGUMENT && kaleid_ring_at(k, 7, 0, 0, 0, &ring, &realm, &x, &y, NULL) == KALEID_E_ARGUMENT
          && kaleid_ring_at(k, 7, 0, 48, 0, &ring, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT && kaleid_ring_at(k, 7, 0, 0, 48, &ring, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT
          && kaleid_ring_at(k, 7, 17, 0, 0, &ring, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT,
          "a frame of it is drawn, its corner is in the realm whose time it is and its middle in a ring inside, and nothing is in no ring");
    kaleid_free(k);
    k = NULL;
    how.zoom = 3;
    code = kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL);
    how.zoom = 4;
    links[1].solid = 1;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL, "there is no zoom at a ratio of 3, and none with a solid seed in it");
    links[1].solid = 0;
    links[2].tube  = 1;
    check(kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL, "nor with a seed seen down a tube");
    how.zoom = 0;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_ring_at(k, 0, 0, 1, 1, &ring, &realm, &x, &y, &inked) == KALEID_E_ARGUMENT && !kaleid_part_realm(k, 0, NULL),
          "and a kaleidoscope that does not zoom has no rings and no realms");
    kaleid_free(k);
    free(one);
}

/* A tube of mirrors seen down its length. */
static void tube_checks(void)
{
    static const int kinds[5] = { KALEID_ROSETTE, KALEID_RECTANGLE, KALEID_TRIANGLE_45, KALEID_TRIANGLE_60, KALEID_TRIANGLE_30 };
    kaleid_arrangement a;
    kaleid_tube tube;
    kaleid_tube_choice choice;
    kaleid_arrived arrived;
    kaleid_reached reached;
    kaleid_eye eye;
    kaleid_colours colours;
    kaleid_how how;
    kaleid_link links[2];
    kaleid *k = NULL;
    const kaleid_scene *scene = NULL;
    const kaleid_tube *had = NULL;
    uint32_t length = 0, n, phase;
    unsigned long wrong = 0, outside = 0;
    int32_t at[3], way[3];
    int kind, code, i;

    /* A tube of each kind of flat mirrors, as long as one may be: rays
     * of any way from inside it and from far outside, and their images
     * in walls moved as far as a number goes. */
    for (kind = 0; kind < 5; kind++) {
        memset(&a, 0, sizeof a);
        a.kind       = kinds[kind];
        a.copies     = 2 * (2 + 5 * (unsigned)kind % 11);
        a.box_along  = 92682;
        a.box_across = 40000 + 6000 * kind;
        if (kaleid_tube_made(&tube, &a, KALEID_TUBE_MOST * (KALEID_ONE / 100)) != KALEID_OK) {
            wrong++;
            continue;
        }
        for (n = 0; n < 3000; n++) {
            for (i = 0; i < 3; i++) {
                at[i]  = (int32_t)drawn(n % 2 ? 2 * KALEID_ROOM_MOST : KALEID_ONE / 2) - (n % 2 ? KALEID_ROOM_MOST : 0);
                way[i] = (int32_t)drawn(2 * KALEID_WAY_MOST - 1) - (KALEID_WAY_MOST - 1);
            }
            way[0] |= 1;
            code = kaleid_tube_seen(&tube, at, way, n % 3 ? -1 : (int)(n % tube.room.mirrors), n % 5 ? 0 : (int32_t)n - 1500, n % 33, 90, &arrived);
            if (code != KALEID_OK || arrived.dark > 128)
                wrong++;
            code = kaleid_tube_seen(&tube, at, way, (int)(n % tube.room.mirrors), n % 2 ? INT32_MAX : INT32_MIN, 8, 90, &arrived);
            if (code != KALEID_OK && code != KALEID_E_FOLD)
                wrong++;
        }
        /* Its eye is in the tube all the way round the loop, and looks
         * down it. */
        kaleid_tube_chosen(&choice, (const uint8_t *)"tulip", 5);
        for (phase = 0; phase < 16; phase++) {
            kaleid_tube_eye(&eye, &tube, &choice, phase << 28);
            if (eye.at[2] < 0 || eye.at[2] > tube.length || eye.ahead[2] < KALEID_SINE_ONE / 2)
                outside++;
        }
    }
    check(wrong == 0, "down a tube of each kind of flat mirrors, a ray of any way from inside it or out arrives or does not, and nothing worse");
    check(outside == 0, "and its eye is within its length all round the loop, looking down it");
    memset(&a, 0, sizeof a);
    a.kind       = KALEID_RECTANGLE;
    a.box_across = 50000;
    check(kaleid_tube_made(NULL, &a, KALEID_ONE) == KALEID_E_ARGUMENT && kaleid_tube_made(&tube, NULL, KALEID_ONE) == KALEID_E_ARGUMENT
          && kaleid_tube_made(&tube, &a, 0) == KALEID_E_ARGUMENT && kaleid_tube_made(&tube, &a, 9 * KALEID_ONE) == KALEID_E_ARGUMENT
          && kaleid_tube_made(&tube, &a, 3 * KALEID_ONE) == KALEID_OK && tube.room.mirrors == 4,
          "a tube is made of mirrors, from one to eight lengths long, and of a rectangle it has four walls");
    a.box_across = 0;
    check(kaleid_tube_made(&tube, &a, 3 * KALEID_ONE) == KALEID_E_ARGUMENT, "and not of a cell that is no way across");
    a.box_across = 50000;
    kaleid_tube_made(&tube, &a, 3 * KALEID_ONE);
    at[0] = at[1] = 20000;
    at[2] = 0;
    way[0] = way[1] = 0;
    way[2] = 1;
    check(kaleid_tube_seen(NULL, at, way, -1, 0, 8, 90, &arrived) == KALEID_E_ARGUMENT && kaleid_tube_seen(&tube, at, way, -1, 0, 8, 90, NULL) == KALEID_E_ARGUMENT
          && kaleid_room_reached(&tube.room, at, way, -1, 0, 8, KALEID_ONE, NULL) == KALEID_E_ARGUMENT
          && kaleid_tube_seen(&tube, at, way, -1, 0, 8, 90, &arrived) == KALEID_OK && arrived.ended == KALEID_MET_SOLID && arrived.u == 20000 && arrived.v == 20000
          && arrived.walls == 0 && arrived.dark == 0
          && kaleid_room_reached(&tube.room, at, way, -1, 0, 8, KALEID_ONE, &reached) == KALEID_OK && reached.how_far == KALEID_ONE,
          "a ray straight down a tube arrives where it set out from, through no wall, and nothing arrives nowhere");
    /* A kaleidoscope seen down a tube. */
    colours_given(&colours);
    how_given(&how, 48, 1);
    memset(links, 0, sizeof links);
    links[0].seed = links[1].seed = (const uint8_t *)"tulip";
    links[0].len  = links[1].len  = 5;
    links[0].tube = 1;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_part_tube(k, 0, &scene, &had, &length) && scene && had && length >= 250 && length <= 430
          && kaleid_part_tube(k, 0, NULL, NULL, NULL) && !kaleid_part_tube(k, 1, NULL, NULL, NULL) && !kaleid_part_tube(NULL, 0, NULL, NULL, NULL)
          && !kaleid_part_solid(k, 0, NULL, NULL), "a kaleidoscope seen down a tube has a flat scene and a tube from two and a half to four and three tenths cells long, and is not solid");
    {
        kaleid_arrived at_pixel;

        check(kaleid_arrived_at(k, 0, 0, 24, 24, &at_pixel) == KALEID_OK && at_pixel.ended == KALEID_MET_SOLID && kaleid_arrived_at(NULL, 0, 0, 1, 1, &at_pixel) == KALEID_E_ARGUMENT
              && kaleid_arrived_at(k, 0, 0, 1, 1, NULL) == KALEID_E_ARGUMENT && kaleid_arrived_at(k, 0, 0, 48, 1, &at_pixel) == KALEID_E_ARGUMENT
              && kaleid_arrived_at(k, 0, 0, 1, 48, &at_pixel) == KALEID_E_ARGUMENT && kaleid_arrived_at(k, 0, 17, 1, 1, &at_pixel) == KALEID_E_ARGUMENT,
              "the ray of a pixel of it arrives at the end of the tube, and there is no such ray of nothing or of a pixel the frame has not got");
    }
    kaleid_free(k);
    k = NULL;
    links[0].solid = 1;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    links[0].solid  = 0;
    links[0].length = KALEID_TUBE_MOST + 1;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL,
          "a seed both solid and down a tube is refused, and so is a tube longer than one may be");
    /* What a caller says in a seed's place, out of its range. */
    {
        kaleid_scene flat;
        kaleid_scene3 space;
        uint32_t motion = 9, still = 9, lens = 9;
        kaleid *said = NULL;
        kaleid_link one;
        unsigned long refused = 0;

        check(kaleid_scene_make_said(&flat, (const uint8_t *)"x", 1, 3, 0, 0, 0, KALEID_SHAPES_SAID_LEAST - 1) == KALEID_E_ARGUMENT
              && kaleid_scene_make_said(&flat, (const uint8_t *)"x", 1, 3, 0, 0, 0, KALEID_SHAPES_HELD + 1) == KALEID_E_ARGUMENT
              && kaleid_scene_make_said(&flat, (const uint8_t *)"x", 1, 3, 0, 0, 0, KALEID_SHAPES_HELD) == KALEID_OK && flat.shapes == KALEID_SHAPES_HELD
              && kaleid_scene_make_said(&flat, (const uint8_t *)"x", 1, 3, 0, 0, 0, KALEID_SHAPES_SAID_LEAST) == KALEID_OK && flat.shapes == KALEID_SHAPES_SAID_LEAST,
              "a flat scene is made with from 6 to 40 shapes said, and no fewer or more");
        check(kaleid_scene3_make_said(&space, (const uint8_t *)"x", 1, 3, -1, 0, 0, KALEID_BODIES_HELD + 1, 0) == KALEID_E_ARGUMENT
              && kaleid_scene3_make_said(&space, (const uint8_t *)"x", 1, 3, -1, 0, 0, 0, KALEID_LENS_LEAST - 1) == KALEID_E_ARGUMENT
              && kaleid_scene3_make_said(&space, (const uint8_t *)"x", 1, 3, -1, 0, 0, 0, KALEID_LENS_MOST + 1) == KALEID_E_ARGUMENT
              && kaleid_scene3_make_said(&space, (const uint8_t *)"x", 1, 3, -1, 0, 0, KALEID_BODIES_HELD, KALEID_LENS_MOST) == KALEID_OK
              && space.solids == KALEID_BODIES_HELD && space.lens_said == KALEID_LENS_MOST && space.lens == 4 * 65536
              && kaleid_scene3_make_said(&space, (const uint8_t *)"x", 1, 3, -1, 0, 0, 1, KALEID_LENS_LEAST) == KALEID_OK && space.solids == 1,
              "a scene in space is made with from 1 to 16 solids said and a lens from 30 to 400, and no other");
        for (n = 0; n < 6; n++) {
            memset(&one, 0, sizeof one);
            one.seed = (const uint8_t *)"tulip";
            one.len  = 5;
            one.tube = n >= 4;
            if (n == 0)
                one.motion = KALEID_MOTION_MOST + 2;
            if (n == 1)
                one.eye = KALEID_EYE_ROUND + 1;
            if (n == 2)
                one.shapes = KALEID_SHAPES_HELD + 1;
            if (n == 3) {
                one.solid  = 1;
                one.solids = KALEID_BODIES_HELD + 1;
            }
            if (n == 4)
                one.lens = KALEID_LENS_MOST + 1;
            if (n == 5)
                one.lens = KALEID_LENS_LEAST - 1;
            refused += kaleid_make_chain(&said, &colours, &one, 1, 1, &how, NULL) == KALEID_E_ARGUMENT && said == NULL;
        }
        check(refused == 6, "and a kaleidoscope is not made with motion, an eye, shapes, solids or a lens out of its range");
        memset(&one, 0, sizeof one);
        one.seed   = (const uint8_t *)"tulip";
        one.len    = 5;
        one.tube   = 1;
        one.motion = 1;
        one.eye    = KALEID_EYE_STILL;
        one.lens   = 123;
        code = kaleid_make_chain(&said, &colours, &one, 1, 1, &how, NULL);
        check(code == KALEID_OK && kaleid_part_moves(said, 0, &motion, &still, &lens) && motion == 0 && still == 1 && lens == 123
              && !kaleid_part_moves(said, 1, &motion, &still, &lens) && !kaleid_part_moves(NULL, 0, &motion, &still, &lens)
              && !kaleid_part_moves(said, 0, NULL, &still, &lens) && !kaleid_part_moves(said, 0, &motion, NULL, &lens) && !kaleid_part_moves(said, 0, &motion, &still, NULL),
              "what is said in a seed's place is what the seed then has: no motion, an eye that stays and a lens of 123");
        kaleid_free(said);
    }
    links[0].length = KALEID_TUBE_LEAST - 1;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    links[0].length = KALEID_TUBE_LEAST;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) == KALEID_OK && kaleid_part_tube(k, 0, NULL, NULL, &length) && length == KALEID_TUBE_LEAST,
          "and one shorter, while one of the least length is made");
    kaleid_free(k);
}

/* What a seed chooses in space, and a kaleidoscope that is solid. */
static void room_checks(void)
{
    static const char *const seeds[4] = { "tulip", "amber", "glass", "" };
    kaleid_colours colours;
    kaleid_how how;
    kaleid_held held;
    kaleid_link links[3];
    kaleid_scene3 scene, again;
    kaleid_room room;
    kaleid_solid solid[KALEID_BODIES_MOST];
    kaleid_eye eye, eye_again;
    kaleid_light light;
    kaleid_weights w;
    kaleid_point p;
    const kaleid_scene3 *seen = NULL;
    const kaleid_room *in = NULL;
    const kaleid_scene *flat = NULL;
    const kaleid_arrangement *a = NULL;
    kaleid *k = NULL, *alone = NULL;
    uint8_t *one = malloc(48 * 48 * 4), *two = malloc(48 * 48 * 4), rgba[4];
    unsigned long wrong = 0, inside = 0, moved = 0;
    int32_t u = 0, v = 0;
    uint32_t i, n, sum;
    int kind, code;

    /* Every room for four seeds at 16 places of the loop: the scene is
     * made, the eye is outside every solid, and one turn of the loop on
     * it is where it was. */
    for (kind = -1; kind < KALEID_ROOMS; kind++)
        for (n = 0; n < 4; n++) {
            uint32_t colours_given_it = 2 + (uint32_t)(kind + 1 + (int)n * 5) % 15;

            if (kaleid_scene3_make(&scene, (const uint8_t *)seeds[n], strlen(seeds[n]), colours_given_it, kind, kind >= KALEID_ROOM_ROSETTE ? 2 + 10 * (n % 2) : 0, 0) != KALEID_OK
                || kaleid_scene3_room(&room, &scene) != KALEID_OK || (kind >= 0 && scene.room != kind)
                || scene.solids < KALEID_BODIES_LEAST || scene.solids > KALEID_BODIES_MOST) {
                wrong++;
                continue;
            }
            for (i = 0; i < 16; i++) {
                uint32_t phase = kaleid_phase(i, 16), s;

                if (kaleid_scene3_at(&scene, &room, phase, solid, &eye, &light) != KALEID_OK) {
                    wrong++;
                    continue;
                }
                for (s = 0; s < scene.solids; s++)
                    if (kaleid_solid_distance(&solid[s], eye.at) <= 0)
                        inside++;
                (void)kaleid_scene3_at(&scene, &room, kaleid_phase(i + 16, 16), solid, &eye_again, &light);
                if (memcmp(&eye, &eye_again, sizeof eye))
                    moved++;
            }
        }
    check(wrong == 0, "a scene in space is made in each of the rooms and stands at every place of its loop");
    check(inside == 0, "its eye is inside no solid");
    check(moved == 0, "and a turn of the loop on, the eye is where it was");
    memset(&scene, 1, sizeof scene);
    memset(&again, 2, sizeof again);
    kaleid_scene3_make(&scene, (const uint8_t *)"tulip", 5, 3, -1, 0, 0);
    kaleid_scene3_make(&again, (const uint8_t *)"tulip", 5, 3, -1, 0, 0);
    check(memcmp(&scene, &again, sizeof scene) == 0, "one seed gives one scene in space, to the last byte of it");
    check(kaleid_scene3_make(NULL, (const uint8_t *)"x", 1, 3, -1, 0, 0) == KALEID_E_ARGUMENT && kaleid_scene3_make(&again, NULL, 1, 3, -1, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 1, -1, 0, 0) == KALEID_E_ARGUMENT && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 17, -1, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 3, KALEID_ROOMS, 0, 0) == KALEID_E_ARGUMENT
          && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 3, KALEID_ROOM_BOX, 5, 0) == KALEID_E_ARGUMENT
          && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 3, KALEID_ROOM_ROSETTE, 1, 0) == KALEID_E_ARGUMENT
          && kaleid_scene3_make(&again, (const uint8_t *)"x", 1, 3, KALEID_ROOM_ROSETTE_FLOOR, 13, 0) == KALEID_E_ARGUMENT && kaleid_scene3_room(NULL, &scene) == KALEID_E_ARGUMENT
          && kaleid_scene3_room(&room, NULL) == KALEID_E_ARGUMENT,
          "what is no scene in space is refused");
    kaleid_scene3_room(&room, &scene);
    check(kaleid_scene3_at(NULL, &room, 0, solid, &eye, &light) == KALEID_E_ARGUMENT && kaleid_scene3_at(&scene, NULL, 0, solid, &eye, &light) == KALEID_E_ARGUMENT
          && kaleid_scene3_at(&scene, &room, 0, NULL, &eye, &light) == KALEID_E_ARGUMENT && kaleid_scene3_at(&scene, &room, 0, solid, NULL, &light) == KALEID_E_ARGUMENT
          && kaleid_scene3_at(&scene, &room, 0, solid, &eye, NULL) == KALEID_E_ARGUMENT,
          "and so is a scene asked to stand nowhere");
    check(kaleid_solid_look() == KALEID_SOLID_LOOK && kaleid_ranges3_count == 26, "the look of a solid kaleidoscope is 1, and its ranges are 26");

    /* Each room at the largest it may be: a ray from each corner's
     * neighbourhood, and from outside, is brought in and followed. */
    wrong = 0;
    for (kind = 0; kind < KALEID_ROOMS + 2; kind++) {
        kaleid_sight sight = { KALEID_DEPTH_MOST, 655, 90 };
        kaleid_met met;
        int32_t at[3], way[3];

        /* A rosette of two and of twelve, each on a floor and not. */
        code = kind < KALEID_ROOM_ROSETTE ? kaleid_room_made(&room, kind, KALEID_ROOM_MOST, KALEID_ROOM_MOST)
                                          : kaleid_room_rosette(&room, kind < KALEID_ROOMS ? 2 : 12, kind % 2, KALEID_ROOM_MOST, KALEID_ROOM_MOST);
        if (code != KALEID_OK || strcmp(kaleid_room_name(room.kind), "unknown") == 0) {
            wrong++;
            continue;
        }
        for (n = 0; n < 2000; n++) {
            for (i = 0; i < 3; i++) {
                at[i]  = (int32_t)(drawn(n % 2 ? 2 * KALEID_ROOM_MOST : KALEID_ROOM_MOST / 4)) - (n % 2 ? KALEID_ROOM_MOST : 0);
                way[i] = (int32_t)drawn(2 * KALEID_WAY_MOST - 1) - (KALEID_WAY_MOST - 1);
            }
            way[0] |= 1;
            code = kaleid_room_seen(&room, NULL, 0, at, way, n % 3 ? -1 : (int)(n % room.mirrors), n % 5 ? 0 : (int32_t)n - 1000, &sight, &met);
            if (code != KALEID_OK || (room.closed && met.ended != KALEID_MET_DEPTH) || (!room.closed && met.ended != KALEID_MET_LEFT))
                wrong++;
            /* A mirror moved as far as a number goes is a refusal, or a
             * ray followed all the same, and nothing worse. */
            code = kaleid_room_seen(&room, NULL, 0, at, way, (int)(n % room.mirrors), n % 2 ? INT32_MAX : INT32_MIN, &sight, &met);
            if (code != KALEID_OK && code != KALEID_E_FOLD)
                wrong++;
        }
    }
    check(wrong == 0, "in each room at the largest a room may be, a ray of any way from inside or out is followed to its depth, or out where the room does not close");
    {
        kaleid_met met;
        kaleid_sight sight = { 4, 655, 90 };
        int32_t at[3] = { 1, 1, 1 }, none[3] = { 0, 0, 0 }, way[3] = { 1, 2, 3 };

        kaleid_room_made(&room, KALEID_ROOM_TETRAHEDRON_1, 65536, 0);
        memset(&met, 9, sizeof met);
        code = kaleid_room_seen(&room, NULL, 0, at, none, -1, 0, &sight, &met);
        check(code == KALEID_E_ARGUMENT && met.ended == KALEID_MET_LEFT && met.solid == -1 && kaleid_room_seen(&room, NULL, 0, at, way, -1, 0, &sight, &met) == KALEID_OK,
              "a way of no length is no ray: it is refused, and has met nothing");
        check(kaleid_room_made(NULL, KALEID_ROOM_TETRAHEDRON_1, 65536, 0) == KALEID_E_ARGUMENT && kaleid_room_made(&room, -1, 65536, 0) == KALEID_E_ARGUMENT
              && kaleid_room_made(&room, KALEID_ROOMS, 65536, 0) == KALEID_E_ARGUMENT && kaleid_room_made(&room, KALEID_ROOM_ROSETTE, 65536, 65536) == KALEID_E_ARGUMENT
              && kaleid_room_made(&room, KALEID_ROOM_PRISM_60, 65536, 0) == KALEID_E_ARGUMENT && kaleid_room_made(&room, KALEID_ROOM_PRISM_30, 65536, KALEID_ROOM_MOST + 1) == KALEID_E_ARGUMENT
              && kaleid_room_rosette(NULL, 5, 0, 65536, 65536) == KALEID_E_ARGUMENT && kaleid_room_rosette(&room, 1, 0, 65536, 65536) == KALEID_E_ARGUMENT
              && kaleid_room_rosette(&room, 13, 1, 65536, 65536) == KALEID_E_ARGUMENT && kaleid_room_rosette(&room, 5, 0, 0, 65536) == KALEID_E_ARGUMENT
              && kaleid_room_rosette(&room, 5, 0, KALEID_ROOM_MOST + 1, 65536) == KALEID_E_ARGUMENT && kaleid_room_rosette(&room, 5, 1, 65536, 0) == KALEID_E_ARGUMENT
              && kaleid_room_rosette(&room, 5, 1, 65536, KALEID_ROOM_MOST + 1) == KALEID_E_ARGUMENT && kaleid_room_made(&room, KALEID_ROOM_JEWEL_8, 0, 0) == KALEID_E_ARGUMENT
              && kaleid_room_made(&room, KALEID_ROOM_JEWEL_4, KALEID_ROOM_MOST + 1, 0) == KALEID_E_ARGUMENT && kaleid_room_made(&room, KALEID_ROOM_PRISM_45, 65536, 0) == KALEID_E_ARGUMENT
              && kaleid_room_made(&room, KALEID_ROOM_PRISM_45, 65536, KALEID_ROOM_MOST + 1) == KALEID_E_ARGUMENT && kaleid_room_made(&room, KALEID_ROOM_BOX, 65536, 0) == KALEID_OK
              && room.mirrors == 6 && strcmp(kaleid_room_name(-1), "unknown") == 0 && strcmp(kaleid_room_name(KALEID_ROOMS), "unknown") == 0,
              "a room of no kind, of no length or of too much, a prism of no height and a rosette of one or of thirteen are refused, and kind 0 is a box");
    }
    {
        int32_t at[3] = { 3, 2, 1 }, in[3];
        uint32_t images = 0;

        kaleid_room_made(&room, KALEID_ROOM_JEWEL_20, 65536, 0);
        check(kaleid_room_brought(&room, at, NULL, &images) == KALEID_E_ARGUMENT && kaleid_room_brought(&room, at, in, NULL) == KALEID_E_ARGUMENT
              && kaleid_room_brought(NULL, at, in, &images) == KALEID_E_ARGUMENT && kaleid_room_brought(&room, at, in, &images) == KALEID_OK && room.turns == 120 && room.planes == 15,
              "a place is brought into a room that is one, and the mirrors of an icosahedron have 120 images of their cell in 15 planes");
    }

    /* A solid kaleidoscope in each room: a frame of it, the weights of a
     * pixel, and check one, which a moved mirror fails. */
    colours_given(&colours);
    how_given(&how, 48, 1);
    wrong = 0;
    for (kind = 0; kind < KALEID_ROOMS; kind++) {
        memset(links, 0, sizeof links);
        links[0].seed  = (const uint8_t *)"tulip";
        links[0].len   = 5;
        links[0].solid = 1;
        links[0].named = (uint32_t)kind + 1;
        links[0].copies = kind == KALEID_ROOM_ROSETTE ? 7 : 0;
        if (kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) != KALEID_OK) {
            wrong++;
            continue;
        }
        if (!kaleid_part_solid(k, 0, &seen, &in) || seen->room != kind || in->kind != kind || kaleid_part_solid(k, 1, NULL, NULL))
            wrong++;
        if (kaleid_frame(k, 5, 0, one) != KALEID_OK || kaleid_frame(k, 5, 0, two) != KALEID_OK || memcmp(one, two, 48 * 48 * 4))
            wrong++;
        if (kaleid_weights_at(k, 5, 0, 20, 30, &w) != KALEID_OK)
            wrong++;
        for (sum = 0, i = 0; i < colours.count + 2; i++)
            sum += w.of[i];
        if (sum != 65536)
            wrong++;
        if (kaleid_mirrors_hold(k, 5, 0, &held) != KALEID_OK || held.differ || held.walls != in->mirrors || held.compared != (uint64_t)in->mirrors * 48 * 48)
            wrong++;
        if (kaleid_mirrors_hold(k, 5, 32, &held) != KALEID_OK || held.differ)
            wrong++;
        kaleid_check_wall_moved(k, 0, 9000);
        if (kaleid_mirrors_hold(k, 5, 0, &held) != KALEID_OK || !held.differ || held.first_wall != 0)
            wrong++;
        kaleid_check_wall_moved(k, 0, 0);
        /* Nothing of a plane is to be had of it. */
        memset(&p, 0, sizeof p);
        if (kaleid_colour_at(k, 5, 0, &p, rgba) != KALEID_E_ARGUMENT || kaleid_fold_of(k, 0, 1, 1, &u, &v) != KALEID_E_ARGUMENT
            || kaleid_arrangement_of(k, 0, &a) != KALEID_E_ARGUMENT || kaleid_part_of(k, 0, 0, &flat, &a, NULL, NULL) != KALEID_OK || flat || a)
            wrong++;
        kaleid_free(k);
        k = NULL;
    }
    check(wrong == 0, "a solid kaleidoscope in each room draws a frame, has weights that sum to the whole, holds check one and fails it with a mirror moved");
    check(kaleid_part_solid(NULL, 0, NULL, NULL) == 0, "and nothing is no solid seed");
    memset(links, 0, sizeof links);
    links[0].seed  = (const uint8_t *)"tulip";
    links[0].len   = 5;
    links[0].solid = 1;
    links[0].named = KALEID_ROOMS + 1;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    links[0].solid = 0;
    links[0].named = KALEID_KINDS + 1;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL, "a room or mirrors named past the last are refused");
    links[0].named  = KALEID_ROSETTE + 1;
    links[0].copies = 13;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    links[0].named  = KALEID_RECTANGLE + 1;
    links[0].copies = 4;
    check(code == KALEID_E_ARGUMENT && kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL, "and so is a rosette of thirteen, or an n for a chamber");
    how.depth = KALEID_DEPTH_MOST + 1;
    links[0].copies = 0;
    check(kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL) == KALEID_E_ARGUMENT && k == NULL, "and a depth past the deepest");

    /* A flat seed, a solid one and a flat one in a chain, at a rate that
     * puts a frame in each blend. */
    how_given(&how, 48, 2);
    how.rate_upper = 10;
    how.rate_lower = 1;
    memset(links, 0, sizeof links);
    for (i = 0; i < 3; i++) {
        links[i].seed = (const uint8_t *)seeds[i];
        links[i].len  = 5;
    }
    links[1].solid = 1;
    wrong = 0;
    if (kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL) == KALEID_OK && kaleid_make_chain(&alone, &colours, &links[1], 1, 1, &how, NULL) == KALEID_OK) {
        if (kaleid_how_of(k)->depth != KALEID_DEPTH_DEFAULT || kaleid_how_of(k)->side != 48)
            wrong++;
        if (kaleid_frame(k, 24, 0, one) != KALEID_OK || kaleid_frame(alone, 4, 0, two) != KALEID_OK || memcmp(one, two, 48 * 48 * 4))
            wrong++;
        for (n = 0; n < 60; n += 5) {
            if (kaleid_frame(k, n, 0, one) != KALEID_OK || kaleid_mirrors_hold(k, n, 0, &held) != KALEID_OK || held.differ)
                wrong++;
            if (kaleid_weights_at(k, n, 0, 7, 9, &w) != KALEID_OK)
                wrong++;
            for (sum = 0, i = 0; i < colours.count + 2; i++)
                sum += w.of[i];
            if (sum != 65536)
                wrong++;
        }
        if (kaleid_frame(k, 15, 32, one) != KALEID_OK || kaleid_mirrors_hold(k, 15, 32, &held) != KALEID_OK || held.differ)
            wrong++;
    } else {
        wrong++;
    }
    kaleid_free(k);
    kaleid_free(alone);
    check(wrong == 0, "a chain of a flat seed, a solid one and a flat one draws every frame, the solid seed's own outside a blend, and holds check one throughout");
    /* A frame drawn rough: less deep where that is asked, and never
     * deeper than the kaleidoscope's own. */
    how_given(&how, 48, 1);
    how.depth = 6;
    memset(links, 0, sizeof links);
    links[0].seed  = (const uint8_t *)"tulip";
    links[0].len   = 5;
    links[0].solid = 1;
    links[0].named = KALEID_ROOM_BOX + 1;
    k = NULL;
    code = kaleid_make_chain(&k, &colours, links, 1, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_frame(k, 3, 0, one) == KALEID_OK && kaleid_frame_rough(k, 3, 0, 0, two) == KALEID_OK && memcmp(one, two, 48 * 48 * 4) == 0
          && kaleid_frame_rough(k, 3, 0, 9, two) == KALEID_OK && memcmp(one, two, 48 * 48 * 4) == 0 && kaleid_frame_rough(k, 3, 0, 6, two) == KALEID_OK
          && memcmp(one, two, 48 * 48 * 4) == 0,
          "a frame drawn rough at no depth, at the kaleidoscope's own or at one deeper is the frame itself");
    /* What has no tile. */
    {
        uint32_t wide = 9, high = 9;

        check(kaleid_tile_of(NULL, 0, &wide, &high) == KALEID_E_ARGUMENT && wide == 0 && high == 0 && kaleid_tile_of(k, 0, NULL, &high) == KALEID_E_ARGUMENT
              && kaleid_tile_of(k, 0, &wide, NULL) == KALEID_E_ARGUMENT && kaleid_tile_of(k, 0, &wide, &high) == KALEID_E_ARGUMENT,
              "there is no tile of nothing, none with nowhere to say its size, and none of a solid kaleidoscope");
    }
    check(kaleid_frame_rough(k, 3, 0, 1, two) == KALEID_OK && memcmp(one, two, 48 * 48 * 4) != 0 && kaleid_how_of(k)->depth == 6
          && kaleid_frame(k, 3, 0, two) == KALEID_OK && memcmp(one, two, 48 * 48 * 4) == 0 && kaleid_frame_rough(NULL, 3, 0, 1, two) == KALEID_E_ARGUMENT
          && kaleid_frame_rough(k, 3, 0, 1, NULL) == KALEID_E_ARGUMENT && kaleid_how_of(k)->depth == 6,
          "at a depth of one it is another picture, and the kaleidoscope is left as deep as it was");
    kaleid_free(k);
    how_given(&how, 0, 1);
    k = NULL;
    code = kaleid_make_chain(&k, &colours, links, 3, 1, &how, NULL);
    check(code == KALEID_OK && kaleid_how_of(k)->side == KALEID_SOLID_SIDE_DEFAULT, "with no size given, a chain with a solid seed in it is 720 a side");
    kaleid_free(k);
    free(one);
    free(two);
}

#ifdef KALEID_WITH_FRAMES

/* Whether two files hold the same bytes. */
static int same_files(const char *one, const char *other)
{
    FILE *a = fopen(one, "rb"), *b = fopen(other, "rb");
    int same = a && b, x = 0, y = 0;

    while (same && x != EOF) {
        x = fgetc(a);
        y = fgetc(b);
        same = x == y;
    }
    if (a)
        fclose(a);
    if (b)
        fclose(b);
    return same;
}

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
    /* With what the video says of itself: a list of items, given on to
     * the table, read back through it. */
    {
        static const char with_path[] = "ctest/kaleid_ctest_with.mp4";
        vidfrm_abi_item said[3], item;
        vidfrm_abi_meta *meta = NULL;
        vidfrm_abi older;
        kaleid_written plain = written, tagged;
        int titled = 0, chapters = 0;
        size_t at;

        memset(said, 0, sizeof said);
        said[0].kind  = VIDFRM_ABI_ITEM_TAG;
        said[0].type  = VIDFRM_ABI_TYPE_TEXT;
        said[0].name  = "title";
        said[0].bytes = (const uint8_t *)"Tulip";
        said[0].len   = 5;
        said[1].kind  = VIDFRM_ABI_ITEM_CHAPTER;
        said[1].type  = VIDFRM_ABI_TYPE_TEXT;
        said[1].bytes = (const uint8_t *)"Opening";
        said[1].len   = 7;
        said[2]        = said[1];
        said[2].bytes  = (const uint8_t *)"Return";
        said[2].len    = 6;
        said[2].number = 15;
        remove(with_path);
        code = kaleid_write_with(k, with_path, said, 3, NULL, NULL, &tagged, &why);
        check(code == KALEID_OK && tagged.frames == 30 && tagged.bytes > plain.bytes && there(with_path), "a video is written with a title and two chapters");
        if ((vidfrm_abi_table()->meta_open)(with_path, &meta, &why) == VIDFRM_ABI_OK) {
            for (at = 0; (vidfrm_abi_table()->meta_item)(meta, at, &item) == VIDFRM_ABI_OK; at++) {
                titled   += item.kind == VIDFRM_ABI_ITEM_TAG && item.len == 5 && memcmp(item.bytes, "Tulip", 5) == 0;
                chapters += item.kind == VIDFRM_ABI_ITEM_CHAPTER;
            }
            (vidfrm_abi_table()->meta_close)(meta);
        }
        check(titled == 1 && chapters == 2, "which the table reads back from the file");
        code = kaleid_decodes(k, with_path, NULL, NULL, &read, &why);
        check(code == KALEID_OK && read.ok && read.exact == 30, "and whose frames are those of the video that says nothing");
        code = kaleid_write_with(k, with_path, NULL, 0, NULL, NULL, &tagged, &why);
        check(code == KALEID_OK && tagged.bytes == plain.bytes && same_files(with_path, path), "with no list it is the file kaleid_write writes, byte for byte");
        remove(with_path);
        said[2].number = 30;
        code = kaleid_write_with(k, with_path, said, 3, NULL, NULL, &tagged, &why);
        check(code == KALEID_E_FRAMES && kaleid_frames_answer(k) == VIDFRM_ABI_E_ARGUMENT && !there(with_path) && tagged.frames == 0,
              "a list the table refuses is refused with its answer kept, and nothing is at the path");
        check(kaleid_write_with(k, with_path, NULL, 3, NULL, NULL, &tagged, &why) == KALEID_E_FRAMES && !there(with_path), "and so is a count of items with no items");
        /* A table from before lists of items: seventeen members. */
        said[2].number = 15;
        older      = *vidfrm_abi_table();
        older.size = (uint32_t)(offsetof(vidfrm_abi, writer_begin_with));
        kaleid_set_frames(&older);
        check(kaleid_write_with(k, with_path, said, 3, NULL, NULL, &tagged, &why) == KALEID_E_FRAMES && kaleid_frames_answer(k) == VIDFRM_ABI_E_ARGUMENT && !there(with_path),
              "a table that came before lists of items refuses one");
        check(kaleid_write_with(k, with_path, NULL, 0, NULL, NULL, &tagged, &why) == KALEID_OK && same_files(with_path, path), "and still writes a video that says nothing");
        kaleid_set_frames(NULL);
        remove(with_path);
        check(kaleid_write_with(k, with_path, said, 3, NULL, NULL, &tagged, &why) == KALEID_E_FRAMES && !there(with_path), "with no table at all a list is refused as a video is");
        kaleid_set_frames(vidfrm_abi_table());
        remove(with_path);
    }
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
    space_checks();
    solid_checks();
    thread_checks();
    zoom_checks();
    tube_checks();
    room_checks();
    video_checks();
    printf("1..%d\n", checks);
    if (failed)
        printf("# %d of %d checks failed\n", failed, checks);
    return failed ? 1 : 0;
}
