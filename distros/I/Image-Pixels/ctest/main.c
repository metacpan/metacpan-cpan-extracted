/* The engine built and run with no perl: `make ctest`. It is run from the
 * dist's own directory, where the pictures of t/data are.
 *
 * Every picture is also read cut short and with its bytes changed, by the
 * decoders and by the size reader both. As it comes, that is at 64 places in
 * each picture, which takes a second or two. With IMGPIX_CTEST_SWEEP=all in
 * the environment it is at every place: three quarters of a million
 * readings, a quarter of a minute plain and three quarters of one under the
 * sanitizers. What is changed at random comes from a seed that is printed,
 * and IMGPIX_CTEST_SEED gives another. */
#if !defined(_WIN32) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE 1
#endif

#include "imgpix/config.h"
#include "imgpix/imgpix.h"
#include "imgpix/abi.h"
#include "imgpix/encode.h"
#include "imgpix/exif.h"
#include "imgpix/image.h"
#include "imgpix/meta.h"
#include "imgpix/pixels.h"
#include "imgpix/wipe.h"

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if !defined(_WIN32)
#include <unistd.h>
#endif

static int failed = 0;
static int ran    = 0;

static void check(int ok, const char *name)
{
    ran++;
    if (!ok)
        failed++;
    printf("%s %d - %s\n", ok ? "ok" : "not ok", ran, name);
    /* Now, so that a check that dies of a guard page leaves the lines before
     * it in a log that is a file or a pipe. */
    fflush(stdout);
}

/* An allocator that fails when it has been told to, and counts what it was
 * asked for either way: new memory and more room each by itself, so that one
 * taken for the other is seen. When it fails it leaves the system's number
 * for no memory behind it, as the system's own does. */
static int fail_after = -1;
static int asked      = 0;
static int asked_more = 0;
static int held       = 0;

/* New memory comes full of a pattern and never of noughts, which memory
 * fresh from the system mostly is: a decoder that read what it had not
 * written, or gave back a pointer it had never set, would otherwise be
 * right by luck. */
static void *counting_malloc(size_t size)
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
        memset(p, 0xA5, size);
        held++;
    }
    return p;
}

static void *counting_realloc(void *ptr, size_t size)
{
    void *p;

    asked_more++;
    if (fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (fail_after > 0)
        fail_after--;
    p = realloc(ptr, size);
    if (p && !ptr)
        held++;
    return p;
}

static int freed = 0;

static void counting_free(void *ptr)
{
    freed++;
    held--;
    free(ptr);
}

/* How many of len bytes are not value. */
static size_t others(const unsigned char *p, size_t len, unsigned char value)
{
    size_t i, count = 0;

    for (i = 0; i < len; i++)
        count += p[i] != value;
    return count;
}

static void error_checks(void)
{
    int code, other;
    int alike = 0;

    for (code = -1; code <= IMGPIX_E_COUNT; code++)
        check(imgpix_error_message(code) != NULL
              && imgpix_error_message(code)[0] != '\0', "error has a message");
    check(strcmp(imgpix_error_message(IMGPIX_E_COUNT), "unknown error") == 0,
          "a code past the table is unknown");
    check(strcmp(imgpix_error_message(-1), "unknown error") == 0,
          "a code before the table is unknown");
    check(strcmp(imgpix_error_message(IMGPIX_OK), "ok") == 0, "no error is ok");
    for (code = 0; code < IMGPIX_E_COUNT; code++) {
        alike += strcmp(imgpix_error_message(code), "unknown error") == 0;
        for (other = code + 1; other < IMGPIX_E_COUNT; other++)
            alike += strcmp(imgpix_error_message(code), imgpix_error_message(other)) == 0;
    }
    check(alike == 0, "every code in the table has words of its own");
    check(strstr(imgpix_error_message(IMGPIX_E_ARGUMENT), "argument") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_MEMORY), "memory") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_IMAGE), "picture") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_FILE), "file") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_WRITE), "file") != NULL,
          "and they are words about that code");
    check(strstr(imgpix_error_message(IMGPIX_E_FILE), "read") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_FILE), "written") == NULL
          && strstr(imgpix_error_message(IMGPIX_E_WRITE), "written") != NULL
          && strstr(imgpix_error_message(IMGPIX_E_WRITE), "read") == NULL,
          "a file that could not be read and one that could not be written are told apart");
    check(IMGPIX_OK == 0 && IMGPIX_E_ARGUMENT == 1 && IMGPIX_E_MEMORY == 2
          && IMGPIX_E_IMAGE == 3 && IMGPIX_E_FILE == 4 && IMGPIX_E_WRITE == 5 && IMGPIX_E_COUNT == 6,
          "the codes have the numbers another extension is told");
}

static void wipe_checks(void)
{
    unsigned char a[320];

    memset(a, 0xA5, sizeof a);
    imgpix_wipe(a, sizeof a);
    check(others(a, sizeof a, 0) == 0, "wipe leaves zeros");

    memset(a, 0xA5, sizeof a);
    imgpix_wipe(a + 8, sizeof a - 16);
    check(others(a + 8, sizeof a - 16, 0) == 0, "a part is wiped");
    check(others(a, 8, 0xA5) == 0 && others(a + sizeof a - 8, 8, 0xA5) == 0,
          "and what lies before it and after it is left alone");

    memset(a, 0xA5, sizeof a);
    imgpix_wipe(a, 0);
    check(others(a, sizeof a, 0xA5) == 0, "a wipe of no bytes wipes none");
    imgpix_wipe(a, 1);
    check(a[0] == 0 && others(a + 1, sizeof a - 1, 0xA5) == 0, "a wipe of one byte wipes one");

    imgpix_wipe(NULL, 0);
    imgpix_wipe(NULL, sizeof a);
    check(1, "a NULL is not followed");
}

static void allocator_checks(void)
{
    imgpix_allocator hooked = { counting_malloc, counting_realloc, counting_free };
    unsigned char *p, *q;
    size_t i;
    int same;

    p = (unsigned char *)imgpix_malloc(16);
    check(p != NULL && asked == 0 && asked_more == 0, "memory comes from the C library to begin with");
    imgpix_free(p);
    check(freed == 0, "and goes back to it");

    imgpix_set_allocator(&hooked);
    fail_after = -1;
    p = (unsigned char *)imgpix_malloc(16);
    check(p != NULL && asked == 1 && asked_more == 0, "a replaced allocator is the one asked for memory");
    for (i = 0; p && i < 16; i++)
        p[i] = (unsigned char)(i + 1);
    q = (unsigned char *)imgpix_realloc(p, 4096);
    check(q != NULL && asked == 1 && asked_more == 1, "and the one asked for more room, as more room");
    same = q != NULL;
    for (i = 0; q && i < 16; i++)
        same &= q[i] == (unsigned char)(i + 1);
    check(same, "what was held is still held");
    imgpix_free(q);
    check(freed == 1, "what it gave goes back to it");

    fail_after = 1;
    p = (unsigned char *)imgpix_malloc(16);
    check(p != NULL, "it gives memory until it is told to fail");
    check(imgpix_malloc(16) == NULL && asked == 3, "then it fails");
    check(imgpix_realloc(p, 32) == NULL && asked_more == 2, "and fails to give more room");
    for (i = 0; p && i < 16; i++)
        p[i] = 0x5A;
    check(p != NULL && others(p, 16, 0x5A) == 0, "what was held when it failed is still there");
    imgpix_free(p);
    check(freed == 2, "and can be given back");

    freed = 0;
    imgpix_free(NULL);
    check(freed == 0, "a NULL is not given back to it");

    asked = 0;
    asked_more = 0;
    fail_after = 0;
    imgpix_set_allocator(NULL);
    p = (unsigned char *)imgpix_malloc(16);
    check(p != NULL && asked == 0, "the C library's is back");
    q = (unsigned char *)imgpix_realloc(p, 64);
    check(q != NULL && asked_more == 0, "for more room as well");
    imgpix_free(q);
    check(freed == 0, "and for giving back");
    fail_after = -1;
}

/* ---- the decoders: what they refuse, with no picture to hand --------------- */

static int cleared(const imgpix_pixels *p)
{
    return p->width == 0 && p->height == 0 && p->rgba == NULL;
}

/* Cleared, and of no kind either: what is left when nothing was told apart. */
static int blank(const imgpix_pixels *p)
{
    return cleared(p) && p->format == IMGPIX_IMAGE_UNKNOWN;
}

/* A structure that says it holds what it does not, so that one found cleared
 * afterwards was cleared and was not merely clear to begin with. */
static void spoiled(imgpix_pixels *p)
{
    p->width  = 7;
    p->height = 7;
    p->rgba   = (uint8_t *)p;
    p->format = 77;
}

static void refusal_checks(void)
{
    static const uint8_t junk[] = "this is not a picture of any kind";
    static const uint8_t begun[] = "\xFF\xD8\xFF and then nothing that a JPEG goes on with";
    /* The three letters abc as one stored block of a zlib stream, with the
     * check that ends it. */
    static const uint8_t stored[] = { 0x78, 0x01, 0x01, 0x03, 0x00, 0xFC, 0xFF,
                                      'a', 'b', 'c', 0x02, 0x4D, 0x01, 0x27 };
    uint8_t wrong[sizeof stored];
    uint8_t out[8];
    imgpix_pixels p;
    int code;

    check(imgpix_pixels_decode(junk, sizeof junk - 1, IMGPIX_PIXELS_MOST, NULL) == IMGPIX_E_ARGUMENT,
          "pixels with nowhere to go are refused");
    spoiled(&p);
    check(imgpix_pixels_decode(NULL, 0, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_ARGUMENT && blank(&p),
          "a NULL where bytes are needed is refused, and nothing is left");
    spoiled(&p);
    check(imgpix_pixels_decode(junk, sizeof junk - 1, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && blank(&p),
          "bytes that are no picture are not one, of no kind");
    spoiled(&p);
    check(imgpix_pixels_decode(junk, 0, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && blank(&p),
          "and no bytes are not one either");
    spoiled(&p);
    check(imgpix_pixels_decode(begun, sizeof begun - 1, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p)
          && p.format == IMGPIX_IMAGE_JPEG, "bytes that begin as a JPEG and are not one are refused, and are still called a JPEG");
    spoiled(&p);
    check(imgpix_pixels_decode(begun, 2, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && blank(&p),
          "though the first two of them alone are of no kind yet");

    spoiled(&p);
    check(imgpix_pixels_make(&p, 0, 5, IMGPIX_PIXELS_MOST) == IMGPIX_E_IMAGE && blank(&p),
          "a picture has a width");
    spoiled(&p);
    check(imgpix_pixels_make(&p, 5, 0, IMGPIX_PIXELS_MOST) == IMGPIX_E_IMAGE && blank(&p),
          "and a height");
    spoiled(&p);
    check(imgpix_pixels_make(&p, 4, 4, 15) == IMGPIX_E_MEMORY && blank(&p),
          "sixteen pixels are more than fifteen");
    spoiled(&p);
    code = imgpix_pixels_make(&p, 4, 4, 16);
    check(code == IMGPIX_OK && p.width == 4 && p.height == 4 && p.rgba != NULL
          && others(p.rgba, 64, 0) == 0, "and are sixteen, each of them clear");
    check(p.format == IMGPIX_IMAGE_UNKNOWN, "room that was made is of no kind until whoever told the kinds apart says");
    p.format = IMGPIX_IMAGE_GIF;
    if (code == IMGPIX_OK)
        imgpix_pixels_free(&p);
    check(blank(&p), "pixels that are given back leave nothing, not so much as their kind");
    imgpix_pixels_free(&p);
    check(blank(&p), "and can be given back twice");

    check(imgpix_pixels_file(NULL, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_ARGUMENT,
          "a file with no name is refused");
    check(imgpix_pixels_file("ctest/main.c", IMGPIX_PIXELS_MOST, NULL) == IMGPIX_E_ARGUMENT,
          "and so is one whose pixels have nowhere to go");
    spoiled(&p);
    errno = 0;
    code = imgpix_pixels_file("t/data/smoke/no-such-picture", IMGPIX_PIXELS_MOST, &p);
    check(code == IMGPIX_E_FILE && errno == ENOENT && blank(&p),
          "a file that is not there cannot be read, and the system's reason is kept");
#ifdef IMGPIX_HAVE_FSTAT
    spoiled(&p);
    errno = 0;
    code = imgpix_pixels_file("t/data/smoke", IMGPIX_PIXELS_MOST, &p);
    check(code == IMGPIX_E_FILE && errno == EISDIR && blank(&p), "a directory is not a file");
#endif
    spoiled(&p);
    check(imgpix_pixels_file("ctest/main.c", IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && blank(&p),
          "a file that is read whole and is no picture is not one");

    memset(out, 0xA5, sizeof out);
    check(imgpix_inflate(stored, sizeof stored, out, 3) == IMGPIX_OK && memcmp(out, "abc", 3) == 0
          && others(out + 3, sizeof out - 3, 0xA5) == 0, "a stored block is unpacked into the room it was given");
    check(imgpix_inflate(stored, sizeof stored, out, 2) == IMGPIX_E_IMAGE, "into less room than it holds it is refused");
    check(imgpix_inflate(stored, sizeof stored, out, 4) == IMGPIX_E_IMAGE, "and into more");
    check(imgpix_inflate(stored, sizeof stored - 1, out, 3) == IMGPIX_E_IMAGE, "one cut short is not a whole one");
    memcpy(wrong, stored, sizeof stored);
    wrong[sizeof wrong - 1] ^= 1;
    check(imgpix_inflate(wrong, sizeof wrong, out, 3) == IMGPIX_E_IMAGE, "and its check is held against it");

    /* The same stream only measured, as one is whose length nothing gives. */
    {
        size_t holds = 77;

        check(imgpix_inflate_length(stored, sizeof stored, 3, &holds) == IMGPIX_OK && holds == 3,
              "a stream is measured as the bytes it holds, where that many are allowed");
        holds = 77;
        check(imgpix_inflate_length(stored, sizeof stored, 2, &holds) == IMGPIX_E_IMAGE && holds == 77,
              "and is refused where fewer are, with nothing said of its length");
        check(imgpix_inflate_length(stored, sizeof stored - 1, 3, &holds) == IMGPIX_E_IMAGE && holds == 77,
              "one cut short has no room left for its check");
        check(imgpix_inflate_length(wrong, sizeof wrong, 3, &holds) == IMGPIX_OK && holds == 3,
              "one whose check is wrong is measured all the same, since the check is the reading's to look at");
        check(imgpix_inflate_length(NULL, sizeof stored, 3, &holds) == IMGPIX_E_IMAGE
              && imgpix_inflate_length(stored, sizeof stored, 3, NULL) == IMGPIX_E_IMAGE
              && imgpix_inflate_length(stored, 5, 3, &holds) == IMGPIX_E_IMAGE,
              "no stream, nowhere to say its length, and five bytes are each refused");
    }
}

/* ---- the decoders: six small pictures -------------------------------------- */

static int hex_digit(int c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    return -1;
}

/* Each picture of t/data/smoke, read from its file and held to the pixels
 * that manifest.txt says a tool from outside this dist reads out of it. */
static void smoke_checks(void)
{
    FILE *list = fopen("t/data/smoke/manifest.txt", "r");
    char line[1024], name[64], kind[16], path[128], said[160];
    uint8_t want[256];
    unsigned wide, high;
    size_t count, i;
    int at, code, pictures = 0, whole;
    const char *hex;
    imgpix_pixels p;

    check(list != NULL, "the list of small pictures is here, which it is in the dist's own directory");
    if (!list)
        return;
    while (fgets(line, sizeof line, list)) {
        if (line[0] == '#')
            continue;
        at = 0;
        if (sscanf(line, "%63s %15s %u %u %n", name, kind, &wide, &high, &at) < 4 || !at) {
            check(0, "a line of the list is a name, a kind, a width and a height");
            continue;
        }
        hex   = line + at;
        count = (size_t)wide * high * 4;
        whole = count <= sizeof want;
        for (i = 0; whole && i < count; i++) {
            if (hex_digit(hex[2 * i]) < 0 || hex_digit(hex[2 * i + 1]) < 0)
                whole = 0;
            else
                want[i] = (uint8_t)(hex_digit(hex[2 * i]) * 16 + hex_digit(hex[2 * i + 1]));
        }
        whole = whole && hex[2 * count] == '\n';
        snprintf(said, sizeof said, "the list gives every pixel of %s", name);
        check(whole, said);
        if (!whole)
            continue;
        snprintf(path, sizeof path, "t/data/smoke/%s", name);
        code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
        snprintf(said, sizeof said, "%s is read as the %u by %u it is", name, wide, high);
        check(code == IMGPIX_OK && p.width == wide && p.height == high, said);
        check(code == IMGPIX_OK && p.width == wide && p.height == high
              && memcmp(p.rgba, want, count) == 0, "and its pixels are the ones a tool from outside reads");
        check(code == IMGPIX_OK && strcmp(imgpix_image_format_name(p.format), kind) == 0, "and it is of the kind the list gives");
        if (code == IMGPIX_OK)
            imgpix_pixels_free(&p);
        code = imgpix_pixels_file(path, count / 4 - 1, &p);
        check(code == IMGPIX_E_MEMORY && cleared(&p) && strcmp(imgpix_image_format_name(p.format), kind) == 0,
              "and are too many when one fewer is allowed, though it is still of that kind");
        pictures++;
    }
    fclose(list);
    check(pictures == 6, "six pictures were read");
}

/* ---- the decoders: every picture of t/data/pictures and of t/data/pixels ---- */

/* There are two lists of pictures, each written by a tool of its own. They
 * are written alike, and each of the three sections below that reads a list
 * reads both. What each must hold at the
 * least: pictures that are drawn, pictures that are refused, pictures in
 * all, and times that memory ran out over the whole of it. */
typedef struct {
    const char *dir;
    int  drawn, refused, pictures;
    long ran_out;
} listed;

static const listed lists[2] = { { "t/data/pictures", 150, 6, 200, 1500 }, { "t/data/pixels", 150, 3, 180, 1000 } };

static FILE *list_of(const listed *of)
{
    char path[160];

    snprintf(path, sizeof path, "%s/manifest.txt", of->dir);
    return fopen(path, "r");
}

/* The next line of the two lists, the second list after the first, and
 * which list it is of. NULL when both have been read. */
static char *listed_line(FILE **list, int *which, char *line, int room)
{
    for (;;) {
        if (*list && fgets(line, room, *list))
            return line;
        if (*list)
            fclose(*list);
        *list = NULL;
        if (*which != 0)
            return NULL;
        *which = 1;
        *list  = list_of(&lists[1]);
        if (!*list)
            return NULL;
    }
}

/* Each picture of a list is read from its file. One the list says is
 * drawn must come out at the size the list gives, and one it says is refused
 * must be refused as no picture and leave nothing. Which pixels come out is
 * for t/20-decode.t and t/23-pixels.t, which have the digests: this is every
 * decoder run over every picture with no perl, so that it can be run under
 * the sanitizers. */
static void corpus_of(const listed *of)
{
    FILE *list = list_of(of);
    char line[512], name[96], kind[16], verdict[16], path[160], said[200];
    unsigned wide, high;
    int code, fine, drawn = 0, refused = 0, wrong = 0, kinds = 0;
    imgpix_pixels p;

    check(list != NULL, "the list of pictures is here, which it is in the dist's own directory");
    if (!list)
        return;
    while (fgets(line, sizeof line, list)) {
        if (line[0] == '#')
            continue;
        wide = high = 0;
        if (sscanf(line, "%95s %15s %15s %u %u", name, kind, verdict, &wide, &high) < 3) {
            check(0, "a line of the list is a name, a kind and what becomes of it");
            wrong++;
            continue;
        }
        snprintf(path, sizeof path, "%s/%s", of->dir, name);
        spoiled(&p);
        code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
        if (strcmp(verdict, "refused") == 0) {
            fine = code == IMGPIX_E_IMAGE && cleared(&p);
            refused++;
        } else {
            fine = code == IMGPIX_OK && p.width == wide && p.height == high && p.rgba != NULL;
            drawn++;
        }
        /* Drawn or refused, it was taken for the kind the list gives. */
        if (strcmp(imgpix_image_format_name(p.format), kind) != 0)
            kinds++;
        if (!fine) {
            snprintf(said, sizeof said, "%s is %s as the list says (it answered %d, %u by %u)",
                     name, verdict, code, (unsigned)p.width, (unsigned)p.height);
            check(0, said);
            wrong++;
        }
        if (code == IMGPIX_OK)
            imgpix_pixels_free(&p);
    }
    fclose(list);
    check(wrong == 0, "every picture of the list is drawn at its size, or refused, as the list says");
    check(kinds == 0, "and every one, drawn or refused, was taken for the kind the list gives");
    snprintf(said, sizeof said, "and there are enough of each in %s: %d drawn and %d refused", of->dir, drawn, refused);
    check(drawn >= of->drawn && refused >= of->refused, said);
}

static void corpus_checks(void)
{
    corpus_of(&lists[0]);
    corpus_of(&lists[1]);
}

/* ---- the decoders: memory that runs out ------------------------------------- */

/* Each picture of the list is read with memory that runs out: at the first
 * thing that is asked for, then at the second, and so on to the last. An
 * allocator that has failed once fails from then on, as one with nothing
 * left does. Each time the answer must be that there was no memory, with
 * nothing left in what was to be filled and nothing still held. */
static void memory_of(const listed *of)
{
    imgpix_allocator hooked = { counting_malloc, counting_realloc, counting_free };
    FILE *list = list_of(of);
    char line[512], name[96], path[160], said[200];
    long ran_out = 0;
    int code, calls, room, pictures = 0, wrong = 0, kept = 0;
    imgpix_pixels p;

    if (!list)
        return;
    while (fgets(line, sizeof line, list)) {
        if (line[0] == '#' || sscanf(line, "%95s", name) != 1)
            continue;
        snprintf(path, sizeof path, "%s/%s", of->dir, name);
        imgpix_set_allocator(&hooked);
        fail_after = -1;
        asked = asked_more = held = 0;
        spoiled(&p);
        code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
        if (code == IMGPIX_OK)
            imgpix_pixels_free(&p);
        calls = asked + asked_more;
        if (held != 0)
            kept++;
        for (room = 0; room < calls; room++) {
            fail_after = room;
            held = 0;
            spoiled(&p);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            ran_out++;
            if (code != IMGPIX_E_MEMORY || !cleared(&p)) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s with memory for %d of its %d askings answers that there was none (it answered %d)",
                             name, room, calls, code);
                    check(0, said);
                }
                wrong++;
                if (code == IMGPIX_OK)
                    imgpix_pixels_free(&p);
            }
            if (held != 0)
                kept++;
        }
        fail_after = -1;
        imgpix_set_allocator(NULL);
        pictures++;
    }
    fclose(list);
    asked = asked_more = freed = held = 0;
    check(pictures >= of->pictures, "every picture of the list was read with memory that ran out");
    snprintf(said, sizeof said, "memory ran out %ld times over %s, and each time the answer was that there was none", ran_out, of->dir);
    check(wrong == 0 && ran_out > of->ran_out, said);
    check(kept == 0, "and each time all that had been given was given back");
}

static void memory_checks(void)
{
    memory_of(&lists[0]);
    memory_of(&lists[1]);
}

/* ---- the decoders: pictures cut short, changed, and made of nothing --------- */

/* No reading here may ask for more than a megabyte of pixels, whatever a
 * changed header claims. The largest picture of the list is far smaller. */
#define HOSTILE_MOST (UINT64_C(1) << 18)

static long   hostile_answers[4];
static double hostile_slowest = 0;
static long   hostile_kinds_apart = 0;
static long   hostile_sizes_apart = 0;
static long   hostile_drawn_unsized = 0;
static long   hostile_sized = 0;

static uint32_t hostile_state;

/* Numbers in no order, the same on every machine for the same seed. */
static uint32_t hostile_number(void)
{
    hostile_state = hostile_state * UINT32_C(1664525) + UINT32_C(1013904223);
    return hostile_state >> 8;
}

/* One reading of bytes that may be anything. They are handed over in room
 * of exactly their own length, so that a decoder which looks past the end
 * of them is caught by whatever watches memory. The answer must be pixels,
 * or that this is no picture, or that it is too many pixels.
 *
 * The size reader is given the same bytes in the same room. Whatever they
 * are, it must take them for the kind the decoders took them for, and where
 * it reads a size and they draw, it must be the size they drew. */
static void hostile(const uint8_t *bytes, size_t len)
{
    uint8_t *own = (uint8_t *)malloc(len ? len : 1);
    imgpix_pixels p;
    imgpix_image_info about;
    clock_t began;
    double took;
    int code, sized;

    if (!own)
        return;
    memcpy(own, bytes, len);
    spoiled(&p);
    began = clock();
    code  = imgpix_pixels_decode(own, len, HOSTILE_MOST, &p);
    took  = (double)(clock() - began) / CLOCKS_PER_SEC;
    if (took > hostile_slowest)
        hostile_slowest = took;
    memset(&about, 0x5A, sizeof about);
    sized = imgpix_image_read(own, len, &about);
    if (about.format != p.format)
        hostile_kinds_apart++;
    if (sized == IMGPIX_OK) {
        hostile_sized++;
        if (code == IMGPIX_OK && (about.width != p.width || about.height != p.height))
            hostile_sizes_apart++;
    } else if (code == IMGPIX_OK) {
        hostile_drawn_unsized++;
    }
    if (code == IMGPIX_OK && p.rgba != NULL && p.width && p.height && (uint64_t)p.width * p.height <= HOSTILE_MOST)
        hostile_answers[0]++;
    else if (code == IMGPIX_E_IMAGE && cleared(&p))
        hostile_answers[1]++;
    else if (code == IMGPIX_E_MEMORY && cleared(&p))
        hostile_answers[2]++;
    else
        hostile_answers[3]++;
    if (code == IMGPIX_OK)
        imgpix_pixels_free(&p);
    free(own);
}

static void hostile_checks(void)
{
    static const uint8_t changes[3] = { 0xFF, 0x01, 0x80 };
    static const struct { const char *bytes; size_t len; } begins[8] = {
        { "\x89PNG\r\n\x1a\n", 8 }, { "\xFF\xD8\xFF", 3 }, { "GIF89a", 6 }, { "GIF87a", 6 }, { "BM", 2 },
        { "RIFF\x40\0\0\0WEBPVP8 ", 16 }, { "RIFF\x40\0\0\0WEBPVP8L", 16 }, { "RIFF\x40\0\0\0WEBPVP8X", 16 }
    };
    const char *sweep = getenv("IMGPIX_CTEST_SWEEP"), *seed = getenv("IMGPIX_CTEST_SEED");
    int all = sweep != NULL && strcmp(sweep, "all") == 0;
    FILE *list = list_of(&lists[0]), *file;
    char line[512], name[96], path[160], said[240];
    uint8_t *bytes, *changed, tail[320];
    size_t n, at, step, i;
    long total;
    int files = 0, k, m, which = 0;

    if (!list)
        return;
    hostile_state = seed ? (uint32_t)strtoul(seed, NULL, 10) : UINT32_C(20261129);
    printf("# pictures cut and changed: at %s place of each, with what is random drawn from the seed %lu\n",
           all ? "every" : "every 64th", (unsigned long)hostile_state);
    bytes   = (uint8_t *)malloc(1 << 20);
    changed = (uint8_t *)malloc(1 << 20);
    while (bytes && changed && listed_line(&list, &which, line, (int)sizeof line)) {
        if (line[0] == '#' || sscanf(line, "%95s", name) != 1)
            continue;
        snprintf(path, sizeof path, "%s/%s", lists[which].dir, name);
        file = fopen(path, "rb");
        if (!file)
            continue;
        n = fread(bytes, 1, 1 << 20, file);
        fclose(file);
        files++;
        step = all ? 1 : (n + 63) / 64;
        if (!step)
            step = 1;
        /* Cut at each length, the whole of it included, and no bytes at all. */
        hostile(bytes, 0);
        for (at = all ? 1 : 1 + (size_t)files % step; at <= n; at += step)
            hostile(bytes, at);
        /* One byte changed: every bit of it, its lowest, and its highest. */
        memcpy(changed, bytes, n);
        for (at = all ? 0 : (size_t)files % step; at < n; at += step)
            for (m = 0; m < 3; m++) {
                changed[at] = (uint8_t)(bytes[at] ^ changes[m]);
                hostile(changed, n);
                changed[at] = bytes[at];
            }
        /* One to four bytes, anywhere, given any value. */
        for (k = 0; n && k < 48; k++) {
            memcpy(changed, bytes, n);
            for (m = 1 + (int)(hostile_number() % 4); m > 0; m--)
                changed[hostile_number() % n] = (uint8_t)hostile_number();
            hostile(changed, n);
        }
    }
    if (list)
        fclose(list);
    free(bytes);
    free(changed);

    /* How a picture of each kind begins, with nothing behind it that was
     * ever a picture. */
    for (i = 0; i < sizeof begins / sizeof begins[0]; i++)
        for (k = 0; k < 250; k++) {
            n = begins[i].len + hostile_number() % 300;
            memcpy(tail, begins[i].bytes, begins[i].len);
            for (at = begins[i].len; at < n; at++)
                tail[at] = (uint8_t)hostile_number();
            hostile(tail, n);
        }

    total = hostile_answers[0] + hostile_answers[1] + hostile_answers[2] + hostile_answers[3];
    check(files >= lists[0].pictures + lists[1].pictures, "every picture of both lists was cut and changed");
    snprintf(said, sizeof said, "each of %ld readings of what may be anything gave pixels (%ld), no picture (%ld) or too many pixels (%ld)",
             total, hostile_answers[0], hostile_answers[1], hostile_answers[2]);
    check(hostile_answers[3] == 0 && total >= 40000, said);
    check(hostile_answers[0] > 1000 && hostile_answers[1] > 1000,
          "and enough of each of the two that the changes were not all of one sort");
    snprintf(said, sizeof said, "none of them took long: the slowest took %.3f of a second", hostile_slowest);
    check(hostile_slowest < 10.0, said);
    check(hostile_kinds_apart == 0, "the size reader took every one of them for the kind the decoders took it for");
    snprintf(said, sizeof said, "and wherever it read a size (%ld) and they drew, it was the size they drew", hostile_sized);
    check(hostile_sizes_apart == 0 && hostile_sized > 1000, said);
    printf("# pixels were drawn from %ld of them that the size reader read no size from\n", hostile_drawn_unsized);
}

/* ---- the size reader: every file of t/data/images --------------------------- */

static int same_info(const imgpix_image_info *a, const imgpix_image_info *b)
{
    return a->format == b->format && a->width == b->width && a->height == b->height
        && a->orientation == b->orientation;
}

/* Of a kind, and nothing else known of it. */
static int only_kind(const imgpix_image_info *a, int format)
{
    return a->format == format && a->width == 0 && a->height == 0 && a->orientation == 0;
}

/* The next field of a line whose fields are parted by tabs, ended where it
 * stands. NULL when the line has no more. */
static char *field(char **at)
{
    char *start = *at, *end;

    if (!start)
        return NULL;
    end = strpbrk(start, "\t\n");
    if (end) {
        *at = *end == '\t' ? end + 1 : NULL;
        *end = '\0';
    } else {
        *at = NULL;
    }
    return start;
}

/* Each file of the list is read whole and must be what the list says: its
 * kind, whether a size is read from it, and then the size and the turning.
 * The list was written from the contract and never from the reader. Then it
 * is read in pieces, since however the bytes are cut the answer is the same:
 * in two, cut at each place, and a byte at a time. And then the decoders are
 * given it, since they must take it for the same kind. */
static void size_checks(void)
{
    static const char *const names[6] = { "unknown", "png", "jpeg", "gif", "bmp", "webp" };
    static const uint8_t gif[10] = { 'G', 'I', 'F', '8', '9', 'a', 5, 0, 3, 0 };
    static char line[16384];
    FILE *list = fopen("t/data/images/manifest.txt", "r"), *file;
    char path[200], said[240], *at, *name, *format, *read, *wide, *high, *turned;
    uint8_t *bytes;
    imgpix_image_info whole, parts;
    imgpix_image_reader reader;
    imgpix_pixels p;
    size_t n, cut, i;
    long cuts = 0;
    int code, again, fine, files = 0, sized = 0, wrong = 0, in_two = 0, bytewise = 0, in_sevens = 0;
    int kinds = 0, sizes = 0, drawn = 0, drawn_unsized = 0;

    fine = 1;
    for (i = 0; i < 6; i++)
        fine &= strcmp(imgpix_image_format_name((int)i), names[i]) == 0;
    check(fine, "each kind of picture has its name");
    check(strcmp(imgpix_image_format_name(6), "unknown") == 0 && strcmp(imgpix_image_format_name(-1), "unknown") == 0,
          "and a number that is no kind is unknown");
    check(IMGPIX_IMAGE_UNKNOWN == 0 && IMGPIX_IMAGE_PNG == 1 && IMGPIX_IMAGE_JPEG == 2 && IMGPIX_IMAGE_GIF == 3
          && IMGPIX_IMAGE_BMP == 4 && IMGPIX_IMAGE_WEBP == 5, "the kinds have the numbers another extension will be told");

    memset(&whole, 0x5A, sizeof whole);
    check(imgpix_image_read(NULL, 0, &whole) == IMGPIX_E_ARGUMENT && only_kind(&whole, IMGPIX_IMAGE_UNKNOWN),
          "a NULL where bytes are needed is refused, and nothing is said of it");
    check(imgpix_image_read(gif, sizeof gif, NULL) == IMGPIX_E_ARGUMENT, "and so is a size with nowhere to go");
    memset(&whole, 0x5A, sizeof whole);
    check(imgpix_image_read(gif, 0, &whole) == IMGPIX_E_IMAGE && only_kind(&whole, IMGPIX_IMAGE_UNKNOWN),
          "no bytes have no size and are of no kind");
    memset(&whole, 0x5A, sizeof whole);
    check(imgpix_image_read(gif, 9, &whole) == IMGPIX_E_IMAGE && only_kind(&whole, IMGPIX_IMAGE_GIF),
          "a GIF that stops a byte before its size has none, and is still called a GIF");
    memset(&whole, 0x5A, sizeof whole);
    check(imgpix_image_read(gif, sizeof gif, &whole) == IMGPIX_OK && whole.format == IMGPIX_IMAGE_GIF
          && whole.width == 5 && whole.height == 3 && whole.orientation == 0, "and with that byte it is 5 by 3");

    /* A reader that was ended is as one that was just begun. */
    imgpix_image_begin(&reader);
    imgpix_image_feed(&reader, gif, sizeof gif);
    code = imgpix_image_end(&reader, &whole);
    check(code == IMGPIX_OK && whole.width == 5 && whole.height == 3, "a reader that is begun, fed and ended gives the same");
    check(others((const unsigned char *)&reader, sizeof reader, 0) == 0, "and is wiped when it is ended");
    memset(&parts, 0x5A, sizeof parts);
    check(imgpix_image_end(&reader, &parts) == IMGPIX_E_IMAGE && only_kind(&parts, IMGPIX_IMAGE_UNKNOWN),
          "ended again, it has been fed nothing");
    imgpix_image_feed(&reader, gif, sizeof gif);
    check(imgpix_image_end(&reader, &parts) == IMGPIX_OK && same_info(&parts, &whole),
          "and it can be fed again without being begun again");
    imgpix_image_begin(&reader);
    imgpix_image_feed(&reader, gif, 0);
    imgpix_image_feed(&reader, NULL, 0);
    imgpix_image_feed(&reader, gif, sizeof gif);
    imgpix_image_feed(&reader, NULL, 0);
    check(imgpix_image_end(&reader, &parts) == IMGPIX_OK && same_info(&parts, &whole),
          "a piece of no bytes, wherever it comes, is nothing");

    check(list != NULL, "the list of the size reader's files is here, which it is in the dist's own directory");
    bytes = (uint8_t *)malloc(1 << 20);
    if (!list || !bytes) {
        if (list)
            fclose(list);
        free(bytes);
        return;
    }
    while (fgets(line, sizeof line, list)) {
        if (line[0] == '#' || line[0] == '\n')
            continue;
        at     = line;
        name   = field(&at);
        (void)field(&at);
        format = field(&at);
        read   = field(&at);
        wide   = field(&at);
        high   = field(&at);
        turned = field(&at);
        if (!turned) {
            check(0, "a line of the list is a name, where it came from, a kind, whether it is read, a width, a height and a turning");
            wrong++;
            continue;
        }
        snprintf(path, sizeof path, "t/data/images/%s", name);
        file = fopen(path, "rb");
        if (!file) {
            snprintf(said, sizeof said, "%s is here", name);
            check(0, said);
            wrong++;
            continue;
        }
        n = fread(bytes, 1, 1 << 20, file);
        fclose(file);
        files++;

        memset(&whole, 0x5A, sizeof whole);
        code = imgpix_image_read(bytes, n, &whole);
        fine = code == (strcmp(read, "yes") == 0 ? IMGPIX_OK : IMGPIX_E_IMAGE)
            && strcmp(imgpix_image_format_name(whole.format), format) == 0
            && whole.width == (uint32_t)strtoul(wide, NULL, 10) && whole.height == (uint32_t)strtoul(high, NULL, 10)
            && whole.orientation == (int)strtol(turned, NULL, 10);
        if (!fine) {
            if (!wrong) {
                snprintf(said, sizeof said, "%s is read as the list says (it answered %d: %s, %lu by %lu, turned %d)", name, code,
                         imgpix_image_format_name(whole.format), (unsigned long)whole.width, (unsigned long)whole.height, whole.orientation);
                check(0, said);
            }
            wrong++;
        }
        sized += code == IMGPIX_OK;

        /* In two pieces: at every place near the beginning, where the size
         * is, at one place in 97 after that, and at the very end. */
        for (cut = 0; cut <= n; cut++) {
            if (cut > 400 && cut % 97 != 0 && cut != n)
                continue;
            memset(&parts, 0x5A, sizeof parts);
            imgpix_image_begin(&reader);
            imgpix_image_feed(&reader, bytes, cut);
            imgpix_image_feed(&reader, bytes + cut, n - cut);
            again = imgpix_image_end(&reader, &parts);
            cuts++;
            if (again != code || !same_info(&parts, &whole)) {
                in_two++;
                break;
            }
        }
        /* A byte at a time. */
        memset(&parts, 0x5A, sizeof parts);
        imgpix_image_begin(&reader);
        for (i = 0; i < n; i++)
            imgpix_image_feed(&reader, bytes + i, 1);
        again = imgpix_image_end(&reader, &parts);
        if (again != code || !same_info(&parts, &whole))
            bytewise++;
        /* Seven at a time, with a piece of none between each. */
        memset(&parts, 0x5A, sizeof parts);
        imgpix_image_begin(&reader);
        for (i = 0; i < n; i += 7) {
            imgpix_image_feed(&reader, bytes + i, n - i < 7 ? n - i : 7);
            imgpix_image_feed(&reader, bytes + i, 0);
        }
        again = imgpix_image_end(&reader, &parts);
        if (again != code || !same_info(&parts, &whole))
            in_sevens++;

        /* The decoders must take it for the same kind, whatever they then
         * make of it, and where both give a size it is the same one. */
        spoiled(&p);
        again = imgpix_pixels_decode(bytes, n, HOSTILE_MOST, &p);
        if (p.format != whole.format)
            kinds++;
        if (again == IMGPIX_OK) {
            drawn++;
            if (code != IMGPIX_OK)
                drawn_unsized++;
            else if (p.width != whole.width || p.height != whole.height)
                sizes++;
            imgpix_pixels_free(&p);
        }
    }
    fclose(list);
    free(bytes);

    snprintf(said, sizeof said, "every one of the %d files of the list is read as the list says, %d of them with a size", files, sized);
    check(wrong == 0 && files == 261 && sized >= 100 && files - sized >= 80, said);
    snprintf(said, sizeof said, "each is read the same in two pieces, cut at %ld places in all", cuts);
    check(in_two == 0 && cuts > 40000, said);
    check(bytewise == 0, "and a byte at a time");
    check(in_sevens == 0, "and seven at a time with a piece of nothing between each");
    check(kinds == 0, "the decoders take every one of them for the kind the size reader does");
    snprintf(said, sizeof said, "and of the %d they draw, each that has a size is that size", drawn);
    check(sizes == 0 && drawn >= 80, said);
    check(drawn_unsized == 3, "three are drawn that the size reader reads no size from, which are the three known");
}

/* ---- the table another extension is given ---------------------------------- */

static int abi_empty(const imgpix_abi_pixels *p)
{
    return p->width == 0 && p->height == 0 && p->rgba == NULL;
}

static int abi_blank(const imgpix_abi_pixels *p)
{
    return abi_empty(p) && p->format == IMGPIX_ABI_UNKNOWN;
}

static void abi_spoiled(imgpix_abi_pixels *p)
{
    p->width  = 7;
    p->height = 7;
    p->rgba   = (uint8_t *)p;
    p->format = 77;
}

/* The table is what a consumer calls, and it is called here with no perl and
 * no consumer, so that it can be run under the sanitizers: every picture of
 * the list through each member that takes one, held to what the engine's own
 * function gives, then what each member refuses, and then memory that runs
 * out under it. */
static void abi_checks(void)
{
    static const uint8_t stored[] = { 0x78, 0x01, 0x01, 0x03, 0x00, 0xFC, 0xFF,
                                      'a', 'b', 'c', 0x02, 0x4D, 0x01, 0x27 };
    static const uint8_t nothing[] = { 0x78, 0xDA, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01 };
    static const uint8_t begun[] = "\xFF\xD8\xFF and then nothing that a JPEG goes on with";
    imgpix_allocator hooked = { counting_malloc, counting_realloc, counting_free };
    const imgpix_abi *t = imgpix_abi_table();
    imgpix_abi shorter;
    FILE *list, *file;
    char line[512], name[96], path[160], said[240];
    uint8_t *bytes, *own, *room;
    imgpix_abi_pixels a, b;
    imgpix_abi_info about;
    imgpix_image_info read;
    imgpix_pixels p;
    size_t n;
    long ran_out = 0;
    int code, theirs, sized, why, fine, calls, at, i;
    int pictures = 0, differ = 0, files = 0, infos = 0, left = 0, wrong = 0, kept = 0;

    check(t != NULL && t == imgpix_abi_table(), "the table is there, and at the same place each time it is asked for");
    if (!t)
        return;
    check(t->abi_version == IMGPIX_ABI_VERSION && t->abi_version == 2, "it is at version 2");
    check(t->size == sizeof(imgpix_abi) && t->size == 8 + 17 * sizeof(void (*)(void)),
          "its size is its two numbers and seventeen pointers");
    check(t->decode && t->decode_file && t->free_pixels && t->info && t->inflate && t->format_name && t->error_message
          && t->encode && t->encode_file && t->free_bytes, "none of the ten of version 1 is missing");
    check(t->meta && t->meta_file && t->free_meta && t->encode_meta && t->encode_file_meta && t->exif && t->exif_turn,
          "nor any of the seven that version 2 brought");
    shorter = *t;
    check(IMGPIX_ABI_HAS(&shorter, decode) && IMGPIX_ABI_HAS(&shorter, exif_turn), "a table of its whole size has its first member and its last");
    shorter.size = t->size - 1;
    check(IMGPIX_ABI_HAS(&shorter, exif) && !IMGPIX_ABI_HAS(&shorter, exif_turn), "one a byte shorter has not its last");
    shorter.size = (uint32_t)(8 + 10 * sizeof(void (*)(void)));
    check(IMGPIX_ABI_HAS(&shorter, free_bytes) && !IMGPIX_ABI_HAS(&shorter, meta),
          "one as long as it was at version 1 has the ten, and nothing of what version 2 brought");
    shorter.size = (uint32_t)(8 + 7 * sizeof(void (*)(void)));
    check(IMGPIX_ABI_HAS(&shorter, error_message) && !IMGPIX_ABI_HAS(&shorter, encode),
          "one as long as it was with seven members has the seven, and nothing of what was added after them");
    shorter.size = 8;
    check(!IMGPIX_ABI_HAS(&shorter, decode), "and one of two numbers has none");

    /* Every picture, through the table and through the engine. */
    list  = fopen("t/data/pictures/manifest.txt", "r");
    bytes = (uint8_t *)malloc(1 << 20);
    while (list && bytes && fgets(line, sizeof line, list)) {
        if (line[0] == '#' || sscanf(line, "%95s", name) != 1)
            continue;
        snprintf(path, sizeof path, "t/data/pictures/%s", name);
        file = fopen(path, "rb");
        if (!file)
            continue;
        n = fread(bytes, 1, 1 << 20, file);
        fclose(file);
        own = (uint8_t *)malloc(n ? n : 1);
        if (!own)
            continue;
        memcpy(own, bytes, n);
        pictures++;

        spoiled(&p);
        code = imgpix_pixels_decode(own, n, IMGPIX_PIXELS_MOST, &p);
        abi_spoiled(&a);
        theirs = (t->decode)(own, n, IMGPIX_ABI_MOST, &a);
        fine = theirs == code && a.width == p.width && a.height == p.height && a.format == p.format
            && (a.rgba != NULL) == (p.rgba != NULL)
            && (!a.rgba || memcmp(a.rgba, p.rgba, (size_t)a.width * a.height * 4) == 0);
        abi_spoiled(&b);
        why    = -1;
        theirs = (t->decode_file)(path, IMGPIX_ABI_MOST, &b, &why);
        files += theirs == code && why == 0 && b.width == p.width && b.height == p.height && b.format == p.format
              && (b.rgba != NULL) == (p.rgba != NULL)
              && (!b.rgba || memcmp(b.rgba, p.rgba, (size_t)b.width * b.height * 4) == 0);
        if (!fine)
            differ++;
        (t->free_pixels)(&a);
        (t->free_pixels)(&b);
        left += !abi_blank(&a) || !abi_blank(&b);
        (t->free_pixels)(&a);
        left += !abi_blank(&a);
        if (code == IMGPIX_OK)
            imgpix_pixels_free(&p);

        memset(&read, 0x5A, sizeof read);
        sized = imgpix_image_read(own, n, &read);
        memset(&about, 0x5A, sizeof about);
        infos += (t->info)(own, n, &about) == sized && about.format == read.format && about.width == read.width
              && about.height == read.height && about.turned == read.orientation;
        free(own);
    }
    if (list)
        fclose(list);
    snprintf(said, sizeof said, "decode gives of each of %d pictures what the engine gives: its answer, its kind, its size and its pixels", pictures);
    check(pictures >= 200 && differ == 0, said);
    check(files == pictures, "decode_file gives the same of the file of each, with no reason of the system's");
    check(infos == pictures, "and info gives of each what the size reader gives");
    check(left == 0, "pixels given back leave a structure with nothing in it, and can be given back twice");

    /* What each member refuses, and what it leaves. */
    abi_spoiled(&a);
    check((t->decode)(NULL, 0, IMGPIX_ABI_MOST, &a) == IMGPIX_ABI_E_ARGUMENT && abi_blank(&a), "decode refuses a NULL where bytes are needed");
    abi_spoiled(&a);
    check((t->decode)(NULL, 9, IMGPIX_ABI_MOST, &a) == IMGPIX_ABI_E_ARGUMENT && abi_blank(&a), "whatever length is given with it");
    check((t->decode)(begun, sizeof begun - 1, IMGPIX_ABI_MOST, NULL) == IMGPIX_ABI_E_ARGUMENT, "and nowhere to put the pixels");
    abi_spoiled(&a);
    check((t->decode)(begun, sizeof begun - 1, IMGPIX_ABI_MOST, &a) == IMGPIX_ABI_E_IMAGE && abi_empty(&a)
          && a.format == IMGPIX_ABI_JPEG, "what begins as a JPEG and is not one is refused, and is still called a JPEG");
    abi_spoiled(&a);
    why = -1;
    check((t->decode_file)(NULL, IMGPIX_ABI_MOST, &a, &why) == IMGPIX_ABI_E_ARGUMENT && abi_blank(&a) && why == 0,
          "decode_file refuses no path, and writes that the system gave no reason");
    why = -1;
    check((t->decode_file)("ctest/main.c", IMGPIX_ABI_MOST, NULL, &why) == IMGPIX_ABI_E_ARGUMENT && why == 0, "and nowhere to put the pixels");
    check((t->decode_file)("ctest/main.c", IMGPIX_ABI_MOST, NULL, NULL) == IMGPIX_ABI_E_ARGUMENT, "and nowhere to put anything at all");
    abi_spoiled(&a);
    why = -1;
    check((t->decode_file)("t/data/smoke/no-such-picture", IMGPIX_ABI_MOST, &a, &why) == IMGPIX_ABI_E_FILE && abi_blank(&a)
          && why == ENOENT, "a file that is not there could not be read, and the system's number for that is written");
    abi_spoiled(&a);
    check((t->decode_file)("t/data/smoke/no-such-picture", IMGPIX_ABI_MOST, &a, NULL) == IMGPIX_ABI_E_FILE && abi_blank(&a),
          "or is not, where there is nowhere to write it");
#ifdef IMGPIX_HAVE_FSTAT
    abi_spoiled(&a);
    why = -1;
    check((t->decode_file)("t/data/smoke", IMGPIX_ABI_MOST, &a, &why) == IMGPIX_ABI_E_FILE && abi_blank(&a) && why == EISDIR,
          "a directory could not be read, for the reason that it is one");
#endif
    abi_spoiled(&a);
    why = -1;
    check((t->decode_file)("ctest/main.c", IMGPIX_ABI_MOST, &a, &why) == IMGPIX_ABI_E_IMAGE && abi_blank(&a) && why == 0,
          "a file that is read and is no picture is not one, which is no reason of the system's");
    (t->free_pixels)(NULL);
    check(1, "free_pixels does nothing for a NULL");

    memset(&about, 0x5A, sizeof about);
    check((t->info)(NULL, 0, &about) == IMGPIX_ABI_E_ARGUMENT && about.format == IMGPIX_ABI_UNKNOWN
          && !about.width && !about.height && !about.turned, "info refuses a NULL where bytes are needed, and says nothing of them");
    check((t->info)(begun, sizeof begun - 1, NULL) == IMGPIX_ABI_E_ARGUMENT, "and nowhere to put a size");
    memset(&about, 0x5A, sizeof about);
    check((t->info)(begun, sizeof begun - 1, &about) == IMGPIX_ABI_E_IMAGE && about.format == IMGPIX_ABI_JPEG
          && !about.width && !about.height && !about.turned, "what begins as a JPEG and has no size is a JPEG with none");

    /* Room of exactly three bytes, so that a fourth written is seen. */
    room = (uint8_t *)malloc(3);
    check(room != NULL && (t->inflate)(stored, sizeof stored, room, 3) == IMGPIX_ABI_OK && memcmp(room, "abc", 3) == 0,
          "inflate unpacks three letters into room for three");
    check(room != NULL && (t->inflate)(stored, sizeof stored, room, 2) == IMGPIX_ABI_E_IMAGE, "and not into room for two");
    check((t->inflate)(NULL, sizeof stored, room, 3) == IMGPIX_ABI_E_ARGUMENT, "it refuses a NULL where a stream is needed");
    check((t->inflate)(NULL, 0, room, 3) == IMGPIX_ABI_E_ARGUMENT, "whatever length is given with it");
    check((t->inflate)(stored, sizeof stored, NULL, 3) == IMGPIX_ABI_E_ARGUMENT, "and nowhere to put three bytes");
    check((t->inflate)(nothing, sizeof nothing, NULL, 0) == IMGPIX_ABI_OK, "though nowhere is where a stream that holds nothing can go");
    check((t->inflate)(stored, sizeof stored, NULL, 0) == IMGPIX_ABI_E_IMAGE, "and three letters cannot");
    free(room);

    fine = 1;
    for (i = -300; i <= 300; i++)
        fine &= (t->format_name)(i) == imgpix_image_format_name(i) && (t->error_message)(i) == imgpix_error_message(i)
             && (t->format_name)(i)[0] != '\0' && (t->error_message)(i)[0] != '\0';
    check(fine, "format_name and error_message have the engine's words for every number from 300 under to 300 over");
    check(strcmp((t->format_name)(IMGPIX_ABI_WEBP), "webp") == 0 && strcmp((t->format_name)(6), "unknown") == 0
          && strcmp((t->error_message)(IMGPIX_ABI_E_FILE), "the file could not be read") == 0
          && strcmp((t->error_message)(IMGPIX_ABI_E_WRITE), "the file could not be written") == 0, "which are words");

    /* Memory that runs out under the table: each small picture, from its
     * file, with room for none of what is asked for, then for one, and so
     * on. */
    list = fopen("t/data/smoke/manifest.txt", "r");
    while (list && fgets(line, sizeof line, list)) {
        if (line[0] == '#' || sscanf(line, "%95s", name) != 1)
            continue;
        snprintf(path, sizeof path, "t/data/smoke/%s", name);
        imgpix_set_allocator(&hooked);
        fail_after = -1;
        asked = asked_more = held = 0;
        code = (t->decode_file)(path, IMGPIX_ABI_MOST, &a, &why);
        if (code == IMGPIX_ABI_OK && held != 1)
            kept++;
        (t->free_pixels)(&a);
        calls = asked + asked_more;
        if (code != IMGPIX_ABI_OK || held != 0)
            kept++;
        for (at = 0; at < calls; at++) {
            fail_after = at;
            held = 0;
            abi_spoiled(&a);
            why  = -1;
            code = (t->decode_file)(path, IMGPIX_ABI_MOST, &a, &why);
            ran_out++;
            if (code != IMGPIX_ABI_E_MEMORY || !abi_empty(&a) || why != 0)
                wrong++;
            if (held != 0)
                kept++;
            if (code == IMGPIX_ABI_OK)
                (t->free_pixels)(&a);
        }
        fail_after = -1;
        imgpix_set_allocator(NULL);
    }
    if (list)
        fclose(list);
    free(bytes);
    asked = asked_more = freed = held = 0;
    snprintf(said, sizeof said, "under the table memory ran out %ld times, and each time the answer was that there was none, with no reason of the system's", ran_out);
    check(wrong == 0 && ran_out >= 12, said);
    check(kept == 0, "pixels that were given are one piece of this module's memory, and each time all of it was given back");
}

/* ---- what a file is written into: bytes that grow, and bits ---------------- */

/* An allocator that knows how long each block it gave is, and so can look
 * at a block as it comes back. Every block the writers give back must have
 * been wiped over all of its length: one that comes back holding a byte that
 * is not 0 is counted. New memory comes full of a pattern, as above, so a
 * block that was never wiped, or was wiped only as far as it had been
 * written, is counted too. It fails when it has been told to. And it has no
 * memory at all for a block longer than anything here could come to need,
 * which it says without asking the system. */
typedef union {
    size_t      size;
    long double widest;
    void       *pointer;
} sized_head;

#define SIZED_MOST ((size_t)1 << 26)

static int unwiped = 0;

static void *sized_malloc(size_t size)
{
    sized_head *head;

    asked++;
    if (fail_after == 0 || size > SIZED_MOST) {
        errno = ENOMEM;
        return NULL;
    }
    if (fail_after > 0)
        fail_after--;
    head = (sized_head *)malloc(sizeof *head + size);
    if (!head)
        return NULL;
    head->size = size;
    memset(head + 1, 0xA5, size);
    held++;
    return head + 1;
}

/* More room is never to be asked for as more room. It is counted, and there
 * is none. */
static void *sized_realloc(void *ptr, size_t size)
{
    (void)ptr;
    (void)size;
    asked_more++;
    errno = ENOMEM;
    return NULL;
}

static void sized_free(void *ptr)
{
    sized_head *head = (sized_head *)ptr - 1;

    freed++;
    held--;
    unwiped += others((const unsigned char *)ptr, head->size, 0) != 0;
    free(head);
}

/* The byte that is put at place i of every run of bytes below. It is never
 * 0, so a block that still holds one of them is not a block that was wiped. */
static uint8_t put_byte(size_t i)
{
    return (uint8_t)(i % 251 + 1);
}

/* Whether what is held is the first len of those bytes and nothing else. */
static int holds(const imgpix_bytes *b, size_t len)
{
    size_t i;

    if (b->len != len || b->len > b->room || (len && !b->at))
        return 0;
    for (i = 0; i < len; i++)
        if (b->at[i] != put_byte(i))
            return 0;
    return 1;
}

/* The next n of those bytes, put in one call. scratch has room for n. */
static int put_next(imgpix_bytes *b, uint8_t *scratch, size_t n)
{
    size_t i;

    for (i = 0; i < n; i++)
        scratch[i] = put_byte(b->len + i);
    return imgpix_bytes_put(b, scratch, n);
}

/* count bits from the bit numbered *at on, read the way they are meant to
 * have been put: the lowest bit of a byte first, and the first bit read the
 * lowest of the number. This is the reader of a second hand: it shares no
 * line with the writer. */
static uint32_t bits_back(const uint8_t *bytes, size_t *at, int count)
{
    uint32_t value = 0;
    int i;

    for (i = 0; i < count; i++, (*at)++)
        value |= (uint32_t)((bytes[*at >> 3] >> (*at & 7)) & 1u) << i;
    return value;
}

static uint32_t lowest(uint32_t value, int count)
{
    return count >= 32 ? value : value & ((UINT32_C(1) << count) - 1);
}

/* Numbers in no order with all 32 of their bits in play, the same on every
 * machine. */
static uint32_t bits_state;

static uint32_t bits_number(void)
{
    bits_state ^= bits_state << 13;
    bits_state ^= bits_state >> 17;
    bits_state ^= bits_state << 5;
    return bits_state;
}

#define BITS_SEED UINT32_C(0x9E3779B9)
#define BITS_PUTS 4000
#define SCRATCH   65536

static void bytes_checks(void)
{
    static const size_t runs[] = { 1, 255, 1, 700, 0, 3000, 5000 };
    const size_t run_count = sizeof runs / sizeof runs[0];
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_bytes b, was;
    imgpix_bits w, was_w, nowhere, odd;
    uint8_t *scratch, *reference = NULL, *block;
    size_t first, at, i, total, reference_len = 0;
    uint32_t value = 0;
    int code, calls, room, lead, count = 0, wrong, ran_out, cases, before, fine;
    char said[240];
    void *p;

    scratch = (uint8_t *)malloc(SCRATCH);
    if (!scratch) {
        check(0, "memory for the bytes these checks put");
        return;
    }
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* The allocator that watches is watched first: it sees a block that
     * comes back as it went out, and one wiped all but a byte, and passes
     * one that was wiped whole. Without this the checks of wiping below
     * could pass with nothing looking. */
    p = imgpix_malloc(64);
    imgpix_free(p);
    check(p != NULL && unwiped == 1, "the allocator of these checks sees a block that comes back unwiped");
    p = imgpix_malloc(64);
    if (p)
        imgpix_wipe(p, 63);
    imgpix_free(p);
    check(p != NULL && unwiped == 2, "and one that was wiped all but its last byte");
    p = imgpix_malloc(64);
    if (p)
        imgpix_wipe(p, 64);
    imgpix_free(p);
    check(p != NULL && unwiped == 2 && held == 0, "and passes one that was wiped whole");
    asked = freed = unwiped = 0;

    /* Nothing put. */
    memset(&b, 0x5A, sizeof b);
    imgpix_bytes_begin(&b);
    check(b.at == NULL && b.len == 0 && b.room == 0 && asked == 0, "bytes begin as none, in no room, with nothing asked for");
    check(imgpix_bytes_put(&b, scratch, 0) == IMGPIX_OK && imgpix_bytes_put(&b, NULL, 0) == IMGPIX_OK
          && imgpix_bytes_room(&b, 0) == IMGPIX_OK && b.at == NULL && b.room == 0 && asked == 0,
          "a put of nothing and room for nothing ask for nothing");
    imgpix_bytes_free(&b);
    check(b.at == NULL && b.len == 0 && b.room == 0 && freed == 0, "and bytes that were never put are given back as nothing");

    /* One byte, a put that lands exactly on the room, one byte more, and a
     * put that needs the room doubled twice. */
    code  = put_next(&b, scratch, 1);
    first = b.room;
    check(code == IMGPIX_OK && holds(&b, 1) && asked == 1 && first > 1 && first <= SCRATCH / 8,
          "one byte is put in a block asked for once, with room for more");
    if (first < 2 || first > SCRATCH / 8) {
        imgpix_bytes_free(&b);
        imgpix_set_allocator(NULL);
        asked = asked_more = freed = held = 0;
        free(scratch);
        return;
    }
    block = b.at;
    code  = put_next(&b, scratch, first - 1);
    check(code == IMGPIX_OK && holds(&b, first) && b.room == first && b.at == block && asked == 1,
          "a put that lands exactly on the room asks for no more");
    code = put_next(&b, scratch, 1);
    check(code == IMGPIX_OK && holds(&b, first + 1) && b.room == 2 * first && asked == 2,
          "one byte more doubles the room, in a new block");
    check(freed == 1 && unwiped == 0 && held == 1, "and the block that was outgrown is wiped over all of its room before it is given back");
    code = put_next(&b, scratch, 4 * first);
    check(code == IMGPIX_OK && holds(&b, 5 * first + 1) && b.room == 8 * first && asked == 3,
          "a put that needs the room doubled twice gets it in one asking");
    check(freed == 2 && unwiped == 0 && held == 1, "with the block before it wiped and given back");

    /* Room asked for and written into by the caller, as a writer does a
     * byte at a time. Then bytes written past the end that are never
     * counted, which is what a writer leaves when it stops half way. */
    code = imgpix_bytes_room(&b, 3);
    if (code == IMGPIX_OK) {
        for (i = 0; i < 3; i++)
            b.at[b.len + i] = put_byte(b.len + i);
        b.len += 3;
    }
    check(code == IMGPIX_OK && holds(&b, 5 * first + 4) && asked == 3,
          "room that is there already is given with no asking, and what a caller writes into it is held");
    code = imgpix_bytes_room(&b, 40);
    if (code == IMGPIX_OK)
        memset(b.at + b.len, 0x77, 40);
    total = b.room + 1;
    if (code == IMGPIX_OK)
        code = put_next(&b, scratch, total - b.len);
    check(code == IMGPIX_OK && holds(&b, total) && asked == 4 && freed == 3 && unwiped == 0,
          "bytes a caller wrote past the end and never counted are wiped with the rest when the block is outgrown");

    imgpix_bytes_free(&b);
    check(b.at == NULL && b.len == 0 && b.room == 0 && held == 0 && freed == 4 && unwiped == 0,
          "a free wipes the bytes, gives them back and leaves none");
    imgpix_bytes_free(&b);
    imgpix_bytes_free(NULL);
    imgpix_bytes_begin(NULL);
    check(freed == 4, "a second free does nothing, and a NULL is not followed");

    /* What is refused. */
    imgpix_bytes_begin(&b);
    asked = 0;
    check(imgpix_bytes_put(NULL, scratch, 1) == IMGPIX_E_ARGUMENT && imgpix_bytes_room(NULL, 1) == IMGPIX_E_ARGUMENT
          && imgpix_bytes_put(&b, NULL, 1) == IMGPIX_E_ARGUMENT && b.at == NULL && asked == 0,
          "a NULL where bytes are needed is refused, and nothing is asked for");
    check(imgpix_bytes_room(&b, SIZE_MAX / 2 + 1) == IMGPIX_E_MEMORY && imgpix_bytes_room(&b, SIZE_MAX) == IMGPIX_E_MEMORY
          && imgpix_bytes_put(&b, scratch, SIZE_MAX) == IMGPIX_E_MEMORY && b.at == NULL && asked == 0,
          "more bytes than half of what a size can count are refused, and nothing is asked for");
    check(imgpix_bytes_room(&b, SIZE_MAX / 2) == IMGPIX_E_MEMORY && asked == 1 && b.at == NULL && b.room == 0,
          "half of it is asked for, and there is no such memory");
    code   = put_next(&b, scratch, 10);
    before = asked;
    check(code == IMGPIX_OK && imgpix_bytes_room(&b, SIZE_MAX / 2 - 9) == IMGPIX_E_MEMORY
          && imgpix_bytes_room(&b, SIZE_MAX - 5) == IMGPIX_E_MEMORY && asked == before && holds(&b, 10),
          "with ten bytes held, ten fewer are the most that can be asked for, and the ten are whole");
    check(imgpix_bytes_room(&b, SIZE_MAX / 2 - 10) == IMGPIX_E_MEMORY && asked == before + 1 && holds(&b, 10),
          "which are asked for and are not to be had, with the ten still whole");
    imgpix_bytes_free(&b);

    /* A run of puts that outgrows its room four times: first with memory to
     * be had, to count its askings, then with memory for none of them, then
     * for one, and so on. The put that is refused is made again with memory
     * to be had, and the run goes on. */
    total = 0;
    for (i = 0; i < run_count; i++)
        total += runs[i];
    imgpix_bytes_begin(&b);
    asked = 0;
    fine  = 1;
    for (i = 0; i < run_count; i++)
        fine &= put_next(&b, scratch, runs[i]) == IMGPIX_OK;
    calls = asked;
    check(fine && holds(&b, total) && calls == 5, "a run of seven puts is held whole, in five askings");
    imgpix_bytes_free(&b);
    wrong = ran_out = 0;
    for (room = 0; room < calls; room++) {
        imgpix_bytes_begin(&b);
        fail_after = room;
        for (i = 0; i < run_count; i++) {
            was  = b;
            code = put_next(&b, scratch, runs[i]);
            if (code == IMGPIX_E_MEMORY) {
                ran_out++;
                if (b.at != was.at || b.room != was.room || !holds(&b, was.len))
                    wrong++;
                fail_after = -1;
                code = put_next(&b, scratch, runs[i]);
            }
            if (code != IMGPIX_OK)
                wrong++;
        }
        fail_after = -1;
        if (!holds(&b, total))
            wrong++;
        imgpix_bytes_free(&b);
        if (held != 0)
            wrong++;
    }
    snprintf(said, sizeof said, "memory ran out at each of the %d askings of that run in turn: each time the answer was that there was none, "
             "what had been put was still there and whole, and the put could be made again", calls);
    check(wrong == 0 && ran_out == calls, said);
    check(held == 0 && unwiped == 0, "and when each run was given back nothing was held, and no block came back unwiped");

    /* ---- bits ---- */

    /* A value of each length, at each place in a byte. Three values: every
     * bit set, so that bits above the count are seen if they are kept. Bits
     * in no order. And the highest and the lowest bit of the count alone,
     * so that a count taken one short or one long is seen. Five bits follow
     * each, so that what it leaves behind for the next is seen too. */
    wrong = cases = 0;
    bits_state = BITS_SEED;
    for (lead = 0; lead < 8; lead++) {
        for (count = 1; count <= 32; count++) {
            for (i = 0; i < 3; i++) {
                value = i == 0 ? UINT32_C(0xFFFFFFFF) : i == 1 ? bits_number() : ((UINT32_C(1) << (count - 1)) | 1u);
                imgpix_bytes_begin(&b);
                imgpix_bits_begin(&w, &b);
                code = imgpix_bits_put(&w, 0x55, lead);
                if (code == IMGPIX_OK)
                    code = imgpix_bits_put(&w, value, count);
                if (code == IMGPIX_OK)
                    code = imgpix_bits_put(&w, 0x15, 5);
                if (code == IMGPIX_OK)
                    code = imgpix_bits_flush(&w);
                total = (size_t)(lead + count + 5);
                at    = 0;
                if (code != IMGPIX_OK || b.len != (total + 7) / 8
                    || bits_back(b.at, &at, lead) != lowest(0x55, lead)
                    || bits_back(b.at, &at, count) != lowest(value, count)
                    || bits_back(b.at, &at, 5) != 0x15
                    || bits_back(b.at, &at, (int)(b.len * 8 - total)) != 0
                    || w.count != 0 || w.held != 0)
                    wrong++;
                cases++;
                imgpix_bytes_free(&b);
            }
        }
    }
    snprintf(said, sizeof said, "a value of 1 to 32 bits is put at every place in a byte and read back by a second reader, in %d cases", cases);
    check(wrong == 0 && cases == 768, said);

    /* Bytes known beforehand: one bit, two, five, and then 32 on a whole
     * byte. */
    imgpix_bytes_begin(&b);
    imgpix_bits_begin(&w, &b);
    fine  = imgpix_bits_put(&w, 1, 1) == IMGPIX_OK;
    fine &= imgpix_bits_put(&w, 2, 2) == IMGPIX_OK;
    fine &= imgpix_bits_put(&w, 0x1F, 5) == IMGPIX_OK;
    fine &= imgpix_bits_put(&w, UINT32_C(0x12345678), 32) == IMGPIX_OK;
    check(fine && b.len == 5 && w.count == 0 && memcmp(b.at, "\xFD\x78\x56\x34\x12", 5) == 0,
          "the first bit put is the lowest of its byte, and 32 bits on a whole byte are four bytes, the lowest first");
    check(imgpix_bits_flush(&w) == IMGPIX_OK && b.len == 5, "a flush on a whole byte writes nothing");
    fine  = imgpix_bits_put(&w, 5, 3) == IMGPIX_OK && b.len == 5 && w.count == 3;
    fine &= imgpix_bits_flush(&w) == IMGPIX_OK && b.len == 6 && b.at[5] == 0x05 && w.count == 0 && w.held == 0;
    check(fine, "a flush on part of a byte writes it, with noughts above the bits");
    check(imgpix_bits_flush(&w) == IMGPIX_OK && b.len == 6, "and a second flush writes nothing");

    check(imgpix_bits_put(&w, 1, -1) == IMGPIX_E_ARGUMENT && imgpix_bits_put(&w, 1, 33) == IMGPIX_E_ARGUMENT
          && imgpix_bits_put(NULL, 1, 1) == IMGPIX_E_ARGUMENT && imgpix_bits_flush(NULL) == IMGPIX_E_ARGUMENT
          && imgpix_bits_put(&w, UINT32_C(0xFFFFFFFF), 0) == IMGPIX_OK && b.len == 6 && w.count == 0 && w.held == 0,
          "a count that is not 0 to 32 and a NULL are refused, a count of 0 puts nothing, and nothing has changed");
    imgpix_bits_begin(&nowhere, NULL);
    imgpix_bits_begin(NULL, &b);
    check(imgpix_bits_put(&nowhere, 1, 1) == IMGPIX_E_ARGUMENT && imgpix_bits_flush(&nowhere) == IMGPIX_E_ARGUMENT,
          "bits with nowhere to go are refused");
    odd = w;
    odd.count = 8;
    fine = imgpix_bits_put(&odd, 1, 1) == IMGPIX_E_ARGUMENT && imgpix_bits_flush(&odd) == IMGPIX_E_ARGUMENT;
    odd.count = -1;
    fine &= imgpix_bits_put(&odd, 1, 1) == IMGPIX_E_ARGUMENT && imgpix_bits_flush(&odd) == IMGPIX_E_ARGUMENT;
    check(fine && b.len == 6, "a writer whose count is none it could have come to is refused before anything is shifted by it");
    imgpix_bytes_free(&b);

    /* A long run of bits in no order: 4,000 puts of 0 to 32 bits. First with
     * memory to be had. What it wrote is read back, and is kept. */
    bits_state = BITS_SEED;
    imgpix_bytes_begin(&b);
    imgpix_bits_begin(&w, &b);
    asked = 0;
    total = 0;
    fine  = 1;
    for (i = 0; i < BITS_PUTS; i++) {
        count = (int)(bits_number() % 33);
        value = bits_number();
        fine &= imgpix_bits_put(&w, value, count) == IMGPIX_OK;
        total += (size_t)count;
    }
    fine &= imgpix_bits_flush(&w) == IMGPIX_OK;
    calls = asked;
    bits_state = BITS_SEED;
    at = 0;
    for (i = 0; fine && i < BITS_PUTS; i++) {
        count = (int)(bits_number() % 33);
        value = bits_number();
        fine &= bits_back(b.at, &at, count) == lowest(value, count);
    }
    if (fine)
        fine = b.len == (total + 7) / 8 && at == total && bits_back(b.at, &at, (int)(b.len * 8 - total)) == 0;
    if (fine) {
        reference = (uint8_t *)malloc(b.len);
        if (reference) {
            memcpy(reference, b.at, b.len);
            reference_len = b.len;
        }
    }
    snprintf(said, sizeof said, "%d puts of 0 to 32 bits in no order are %lu bytes, and are read back bit for bit", BITS_PUTS, (unsigned long)b.len);
    check(fine && reference != NULL && calls >= 5 && total > 32000, said);
    imgpix_bytes_free(&b);

    /* Then with memory running out at each asking in turn. The put that is
     * refused must have changed nothing, neither a byte nor a bit held, and
     * is made again. What is written in the end is what was written
     * before. */
    wrong = ran_out = 0;
    for (room = 0; reference && room < calls; room++) {
        bits_state = BITS_SEED;
        imgpix_bytes_begin(&b);
        imgpix_bits_begin(&w, &b);
        fail_after = room;
        for (i = 0; i <= BITS_PUTS; i++) {
            if (i < BITS_PUTS) {
                count = (int)(bits_number() % 33);
                value = bits_number();
            }
            was   = b;
            was_w = w;
            code  = i < BITS_PUTS ? imgpix_bits_put(&w, value, count) : imgpix_bits_flush(&w);
            if (code == IMGPIX_E_MEMORY) {
                ran_out++;
                if (b.at != was.at || b.len != was.len || b.room != was.room || w.held != was_w.held || w.count != was_w.count)
                    wrong++;
                fail_after = -1;
                code = i < BITS_PUTS ? imgpix_bits_put(&w, value, count) : imgpix_bits_flush(&w);
            }
            if (code != IMGPIX_OK)
                wrong++;
        }
        fail_after = -1;
        if (b.len != reference_len || memcmp(b.at, reference, reference_len) != 0)
            wrong++;
        imgpix_bytes_free(&b);
        if (held != 0)
            wrong++;
    }
    snprintf(said, sizeof said, "memory ran out at each of the %d askings of those puts in turn: the put that was refused had put nothing, "
             "was made again, and the bytes in the end were the same", calls);
    check(reference != NULL && wrong == 0 && ran_out == calls, said);

    check(asked_more == 0, "in all of it more room was never asked for as more room");
    check(held == 0 && unwiped == 0, "nothing is still held, and every block that came back had been wiped");

    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(reference);
    free(scratch);
}

/* ---- how long a code is, and the codes ------------------------------------ */

/* What a table of lengths comes to: a sum that any one length changes, what
 * the counts take in codes of those lengths, the longest of them, and how
 * much of the room there is for codes of 15 bits they fill, which is 32768
 * for a whole code. */
typedef struct {
    uint32_t sum;
    uint64_t cost;
    unsigned longest;
    uint32_t filled;
} codes_told;

static codes_told codes_tell(const uint32_t *counts, const uint8_t *lengths, size_t n)
{
    codes_told told = { 0, 0, 0, 0 };
    size_t i;

    for (i = 0; i < n; i++) {
        told.sum   = told.sum * 31 + lengths[i];
        told.cost += (uint64_t)counts[i] * lengths[i];
        if (lengths[i] > told.longest)
            told.longest = lengths[i];
        if (lengths[i] && lengths[i] <= 15)
            told.filled += UINT32_C(1) << (15 - lengths[i]);
    }
    return told;
}

/* Whether lengths are what can be said of them whatever the counts are: no
 * code for a symbol that is never used, none longer than the limit, a whole
 * code where two symbols or more are used, never a longer code for the
 * symbol used more, and of two used alike never a longer one for the lower
 * number. */
static int codes_sound(const uint32_t *counts, const uint8_t *lengths, size_t n, int limit)
{
    size_t i, j, used = 0;

    for (i = 0; i < n; i++) {
        if (!counts[i] != !lengths[i] || lengths[i] > limit)
            return 0;
        used += counts[i] != 0;
    }
    if (used >= 2 && codes_tell(counts, lengths, n).filled != 32768)
        return 0;
    for (i = 0; i < n; i++)
        for (j = i + 1; counts[i] && j < n; j++) {
            if (!counts[j])
                continue;
            if (counts[i] >= counts[j] ? lengths[i] > lengths[j] : lengths[i] < lengths[j])
                return 0;
        }
    return 1;
}

/* What the counts take in the best codes there are when a code may be any
 * length: the classic making, the two lightest put together until one thing
 * is left, and the cost the sum of every such two. It shares nothing with
 * the rows of codes.c. */
static uint64_t codes_unlimited(const uint32_t *counts, size_t n)
{
    static uint64_t weight[2400];
    uint64_t cost = 0, both;
    size_t i, m = 0, least, next;

    for (i = 0; i < n && m < 2400; i++)
        if (counts[i])
            weight[m++] = counts[i];
    if (m == 1)
        return weight[0];
    while (m > 1) {
        least = weight[0] <= weight[1] ? 0 : 1;
        next  = 1 - least;
        for (i = 2; i < m; i++) {
            if (weight[i] < weight[least]) {
                next  = least;
                least = i;
            } else if (weight[i] < weight[next]) {
                next = i;
            }
        }
        both  = weight[least] + weight[next];
        cost += both;
        weight[least < next ? least : next] = both;
        weight[least < next ? next : least] = weight[--m];
    }
    return cost;
}

#define CODES_MOST 2328

static void codes_checks(void)
{
    static const uint8_t doubled[20] = { 15, 15, 15, 15, 15, 15, 14, 13, 13, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1 };
    static const uint8_t rfc_lengths[8] = { 3, 3, 3, 3, 3, 2, 4, 4 };
    static const uint16_t rfc_codes[8]  = { 2, 6, 1, 5, 3, 0, 7, 15 };
    /* What a second making of the lengths, in Perl and from the words of
     * the rule, gives for the six tables of counts made below. */
    static const struct { size_t n; int limit; uint32_t sum; uint64_t cost; unsigned longest; } second[6] = {
        { 286,  15, UINT32_C(0x073368F8), UINT64_C(4830304),   14 },
        { 30,   15, UINT32_C(0x2E39A2B3), UINT64_C(10852),     8  },
        { 19,   7,  UINT32_C(0xC0C62C9C), UINT64_C(2494),      7  },
        { 286,  15, UINT32_C(0x09DAC7A2), UINT64_C(6292450),   15 },
        { 40,   15, UINT32_C(0x91D5ECFF), UINT64_C(701418067), 15 },
        { 2328, 15, UINT32_C(0xD514835B), UINT64_C(799100862), 15 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    static uint32_t counts[CODES_MOST], table[6][CODES_MOST];
    static uint8_t lengths[CODES_MOST];
    static uint16_t codes[CODES_MOST];
    codes_told told;
    uint32_t r;
    size_t i, j;
    int fine, code, t, loose = 0, bound = 0;
    char said[240];

    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* None used, one, and two: nothing is asked for memory. */
    memset(counts, 0, sizeof counts);
    memset(lengths, 9, sizeof lengths);
    code = imgpix_codes_lengths(counts, 286, 15, lengths);
    check(code == IMGPIX_OK && others(lengths, 286, 0) == 0 && lengths[286] == 9 && asked == 0,
          "symbols that are never used have no codes, and nothing past them is written");
    counts[77] = 5;
    code = imgpix_codes_lengths(counts, 286, 15, lengths);
    check(code == IMGPIX_OK && lengths[77] == 1 && codes_tell(counts, lengths, 286).filled == 16384 && asked == 0,
          "one symbol used has a code of one bit, and it is the only code");
    counts[200] = 900;
    code = imgpix_codes_lengths(counts, 286, 15, lengths);
    check(code == IMGPIX_OK && lengths[77] == 1 && lengths[200] == 1 && codes_sound(counts, lengths, 286, 15) && asked == 1,
          "two used have a bit each, however unequally they are used");
    check(freed == 1 && held == 0 && unwiped == 0, "and the rows they were worked out in are wiped before they are given back");

    for (i = 0; i < 5; i++)
        counts[i] = 7;
    code = imgpix_codes_lengths(counts, 5, 15, lengths);
    check(code == IMGPIX_OK && lengths[0] == 2 && lengths[1] == 2 && lengths[2] == 2 && lengths[3] == 3 && lengths[4] == 3,
          "of five symbols used alike the three with the lower numbers have the shorter codes");

    /* Counts that double each time: with no limit the rarest would have a
     * code of 19 bits. */
    for (i = 0; i < 20; i++)
        counts[i] = UINT32_C(1) << i;
    code = imgpix_codes_lengths(counts, 20, 15, lengths);
    told = codes_tell(counts, lengths, 20);
    check(code == IMGPIX_OK && memcmp(lengths, doubled, 20) == 0 && told.cost == UINT64_C(2097329),
          "twenty counts that double each time are held to 15 bits, in the lengths a second making gives");
    check(codes_sound(counts, lengths, 20, 15) && told.longest == 15 && told.cost > codes_unlimited(counts, 20),
          "which are a whole code, and take more than codes of any length would");
    code = imgpix_codes_lengths(counts, 19, 7, lengths);
    told = codes_tell(counts, lengths, 19);
    check(code == IMGPIX_OK && codes_sound(counts, lengths, 19, 7) && told.longest == 7
          && told.sum == UINT32_C(0xE0A753A5) && told.cost == UINT64_C(1130489),
          "nineteen of them are held to 7 bits, as a whole code, in the lengths a second making gives");

    /* Six tables of counts, three in no order and three that no code of 15
     * bits is long enough for. The numbers that fill them are drawn in this
     * order here and in the second making alike. */
    bits_state = BITS_SEED;
    memset(table, 0, sizeof table);
    for (i = 0; i < 286; i++) {
        r = bits_number();
        table[0][i] = r % 7 == 0 ? 0 : (r >> 8) % 5000 + 1;
    }
    for (i = 0; i < 30; i++) {
        r = bits_number();
        table[1][i] = r % 4 == 0 ? 0 : (r >> 8) % 300 + 1;
    }
    for (i = 0; i < 19; i++)
        table[2][i] = (bits_number() >> 8) % 60;
    for (i = 0; i < 40; i++)
        table[3][i] = UINT32_C(1) << (i / 2);
    table[4][0] = table[4][1] = 1;
    for (i = 2; i < 40; i++)
        table[4][i] = table[4][i - 1] + table[4][i - 2];
    for (i = 0; i < 2328; i++) {
        r = bits_number();
        table[5][i] = r % 3 == 0 ? 0 : (r >> 8) % 100000 + 1;
    }
    for (t = 0; t < 6; t++) {
        code = imgpix_codes_lengths(table[t], second[t].n, second[t].limit, lengths);
        told = codes_tell(table[t], lengths, second[t].n);
        snprintf(said, sizeof said, "a table of %lu counts held to %d bits has the lengths a second making gives, and they are a whole code",
                 (unsigned long)second[t].n, second[t].limit);
        check(code == IMGPIX_OK && codes_sound(table[t], lengths, second[t].n, second[t].limit)
              && told.sum == second[t].sum && told.cost == second[t].cost && told.longest == second[t].longest, said);
        /* Where no code came to the limit, nothing was given up for it. The
         * fourth and fifth tables are made so that the limit is in the way. */
        if (told.longest < (unsigned)second[t].limit)
            loose += told.cost == codes_unlimited(table[t], second[t].n);
        else
            bound += told.cost >= codes_unlimited(table[t], second[t].n);
        if (t == 3 || t == 4)
            bound += told.cost > codes_unlimited(table[t], second[t].n);
    }
    check(loose == 2, "where the limit is never reached the lengths take what the best codes of any length take");
    check(bound == 6, "where it is reached they take no less, and more for the two tables whose best codes of any length are longer");

    /* The codes themselves, for the table of 286. */
    code = imgpix_codes_lengths(table[0], 286, 15, lengths);
    fine = code == IMGPIX_OK && imgpix_codes_made(lengths, 286, codes) == IMGPIX_OK;
    for (i = 0; fine && i < 286; i++)
        for (j = 0; lengths[i] && j < 286; j++)
            if (j != i && lengths[j] >= lengths[i] && (codes[j] & ((1u << lengths[i]) - 1)) == codes[i])
                fine = 0;
    check(fine, "the codes made for a table of 286 lengths are told apart: none begins another");
    check(imgpix_codes_made(rfc_lengths, 8, codes) == IMGPIX_OK && memcmp(codes, rfc_codes, sizeof rfc_codes) == 0,
          "the eight lengths the format's own paper gives have the codes it gives, each turned end for end");
    memset(lengths, 0, 4);
    lengths[1] = 1;
    check(imgpix_codes_made(lengths, 4, codes) == IMGPIX_OK && codes[0] == 0 && codes[1] == 0 && codes[2] == 0,
          "one code of one bit is a code, and a symbol with no length has a code of 0");
    lengths[0] = lengths[2] = 1;
    check(imgpix_codes_made(lengths, 4, codes) == IMGPIX_E_ARGUMENT, "three codes of one bit are no code, and are refused");
    lengths[0] = 16;
    lengths[2] = 0;
    check(imgpix_codes_made(lengths, 4, codes) == IMGPIX_E_ARGUMENT, "and so is a length of 16");
    check(imgpix_codes_made(NULL, 4, codes) == IMGPIX_E_ARGUMENT && imgpix_codes_made(lengths, 4, NULL) == IMGPIX_E_ARGUMENT
          && imgpix_codes_made(lengths, 0, codes) == IMGPIX_E_ARGUMENT
          && imgpix_codes_made(lengths, IMGPIX_CODES_MOST + 1, codes) == IMGPIX_E_ARGUMENT,
          "a NULL, no symbols and too many are refused");

    /* What is refused of lengths. */
    for (i = 0; i < 5; i++)
        counts[i] = (uint32_t)i + 1;
    asked = 0;
    check(imgpix_codes_lengths(NULL, 5, 15, lengths) == IMGPIX_E_ARGUMENT && imgpix_codes_lengths(counts, 5, 15, NULL) == IMGPIX_E_ARGUMENT
          && imgpix_codes_lengths(counts, 0, 15, lengths) == IMGPIX_E_ARGUMENT
          && imgpix_codes_lengths(counts, IMGPIX_CODES_MOST + 1, 15, lengths) == IMGPIX_E_ARGUMENT
          && imgpix_codes_lengths(counts, 5, 0, lengths) == IMGPIX_E_ARGUMENT
          && imgpix_codes_lengths(counts, 5, 16, lengths) == IMGPIX_E_ARGUMENT && asked == 0,
          "a NULL, no symbols, too many, and a limit that is not 1 to 15 are refused, and nothing is asked for");
    check(imgpix_codes_lengths(counts, 5, 2, lengths) == IMGPIX_E_ARGUMENT && asked == 0,
          "five symbols cannot be told apart in two bits, and are refused");
    code = imgpix_codes_lengths(counts, 4, 2, lengths);
    check(code == IMGPIX_OK && lengths[0] == 2 && lengths[1] == 2 && lengths[2] == 2 && lengths[3] == 2,
          "four can, and have two bits each");

    /* Memory that is not to be had. */
    asked = 0;
    fail_after = 0;
    memset(lengths, 9, 8);
    code = imgpix_codes_lengths(counts, 5, 15, lengths);
    fail_after = -1;
    check(code == IMGPIX_E_MEMORY && asked == 1 && held == 0, "with no memory for the rows the answer is that there was none, and nothing is held");

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
}

/* ---- deflate -------------------------------------------------------------- */

/* Words in no order, for the packer to find again. */
static void text_filled(uint8_t *to, size_t n)
{
    static const char *const words[20] = { "the", "of", "and", "a", "to", "in", "is", "that", "it", "was", "for", "on",
                                            "are", "as", "with", "picture", "pixel", "row", "stream", "bytes" };
    const char *word;
    size_t at = 0, i;

    while (at < n) {
        word = words[(bits_number() >> 7) % 20];
        for (i = 0; word[i] && at < n; i++)
            to[at++] = (uint8_t)word[i];
        if (at < n)
            to[at++] = (uint8_t)((bits_number() >> 5) % 9 ? ' ' : '\n');
    }
}

/* Bytes in no order, which nothing can pack. */
static void noise_filled(uint8_t *to, size_t n)
{
    size_t i;

    for (i = 0; i < n; i++)
        to[i] = (uint8_t)(bits_number() >> 11);
}

typedef struct {
    unsigned long blocks, bytes, wrong;
    uint32_t kinds[3];
} deflate_shown_all;

static void deflate_watcher(void *ctx, int kind, size_t bytes, const uint32_t *lengths, const uint32_t *distances)
{
    deflate_shown_all *all = (deflate_shown_all *)ctx;

    (void)distances;
    all->blocks++;
    all->bytes += (unsigned long)bytes;
    if (kind < 0 || kind > 2 || lengths[256] != 1 || bytes > 65535)
        all->wrong++;
    else
        all->kinds[kind]++;
}

/* One input packed, and read back by the reader of src/inflate.c. 0 when it
 * comes back as it went in, is no longer than it would be stored, and was
 * shown block by block as what it then was. The kinds of block and the
 * bytes written are added to what the caller keeps. */
static int deflate_round(const uint8_t *in, size_t len, imgpix_deflate_seen *kinds, unsigned long *written)
{
    imgpix_bytes out;
    imgpix_deflate_seen seen;
    deflate_shown_all all;
    uint8_t *back;
    size_t pieces = len ? (len + 65534) / 65535 : 1;
    int wrong = 0;

    memset(&all, 0, sizeof all);
    imgpix_bytes_begin(&out);
    if (imgpix_deflate_watched(in, len, &out, &seen, deflate_watcher, &all) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        return 1;
    }
    back = (uint8_t *)malloc(len ? len : 1);
    if (!back || imgpix_inflate(out.at, out.len, back, len) != IMGPIX_OK || (len && memcmp(back, in, len) != 0))
        wrong |= 2;
    if (out.len > len + 5 * pieces + 6 || out.at[0] != 0x78 || out.at[1] != 0x9C)
        wrong |= 4;
    if (all.wrong || all.blocks != pieces || all.bytes != len || seen.stored != all.kinds[0]
        || seen.fixed != all.kinds[1] || seen.built != all.kinds[2])
        wrong |= 8;
    kinds->stored += seen.stored;
    kinds->fixed  += seen.fixed;
    kinds->built  += seen.built;
    *written += (unsigned long)out.len;
    free(back);
    imgpix_bytes_free(&out);
    return wrong;
}

#define DEFLATE_ROOM 240000

static void deflate_checks(void)
{
    static const uint8_t nothing[8] = { 0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01 };
    static const size_t sizes[] = { 1, 2, 3, 100, 10000, 65535, 65536, 65537, 200000 };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_deflate_seen seen, kinds = { 0, 0, 0 };
    imgpix_bytes out, again;
    imgpix_pixels p;
    FILE *list;
    uint8_t *in, *back;
    unsigned long written = 0, read = 0;
    size_t i, len;
    int code, calls, room, wrong, ran_out, pictures = 0, fine;
    char line[512], name[96], verdict[16], path[160], said[240];

    in = (uint8_t *)malloc(DEFLATE_ROOM);
    back = (uint8_t *)malloc(DEFLATE_ROOM);
    if (!in || !back) {
        check(0, "memory for the bytes these checks pack");
        free(in);
        free(back);
        return;
    }
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;
    bits_state = BITS_SEED;

    /* No bytes at all. */
    imgpix_bytes_begin(&out);
    code = imgpix_deflate(NULL, 0, &out, &seen);
    check(code == IMGPIX_OK && out.len == sizeof nothing && memcmp(out.at, nothing, sizeof nothing) == 0,
          "no bytes at all are packed as the two bytes that begin a stream, one block that holds only its end, and the sum of nothing");
    check(seen.stored == 0 && seen.fixed == 1 && seen.built == 0, "which is one block in the fixed codes");
    imgpix_bytes_free(&out);
    check(held == 0 && unwiped == 0, "and all that it was worked out in is wiped and given back");

    /* Words, of lengths on each side of a block's end. */
    wrong = 0;
    text_filled(in, DEFLATE_ROOM);
    for (i = 0; i < sizeof sizes / sizeof sizes[0]; i++)
        wrong += deflate_round(in, sizes[i], &kinds, &written) != 0;
    check(wrong == 0, "words of nine lengths, from one byte to three blocks and a part, are each read back as they went in, no longer than stored");
    check(kinds.built >= 8 && kinds.fixed >= 3, "in blocks with codes built for them, and in the fixed codes where there is little to pack");

    /* One byte many times. */
    wrong = 0;
    memset(in, 'z', DEFLATE_ROOM);
    wrong += deflate_round(in, 3, &kinds, &written) != 0;
    wrong += deflate_round(in, 258, &kinds, &written) != 0;
    wrong += deflate_round(in, 259, &kinds, &written) != 0;
    written = 0;
    wrong += deflate_round(in, 100000, &kinds, &written) != 0;
    check(wrong == 0 && written < 200, "one byte 3, 258, 259 and 100,000 times is read back, and the last is under 200 bytes");

    /* Bytes that nothing can pack are stored, at exactly what storing takes. */
    wrong = 0;
    noise_filled(in, DEFLATE_ROOM);
    kinds.stored = 0;
    written = 0;
    wrong += deflate_round(in, 1000, &kinds, &written) != 0;
    wrong += deflate_round(in, 65535, &kinds, &written) != 0;
    wrong += deflate_round(in, 200000, &kinds, &written) != 0;
    check(wrong == 0 && kinds.stored == 6 && written == 266535 + 5 * 6 + 6 * 3,
          "bytes that nothing can pack are stored, in 65,535 a block, at five bytes a block and six a stream over what went in");

    /* Words, then such bytes, then words: each block its own way. */
    text_filled(in, 65535);
    text_filled(in + 131070, 30000);
    kinds.stored = kinds.fixed = kinds.built = 0;
    wrong = deflate_round(in, 161070, &kinds, &written);
    check(wrong == 0 && kinds.stored == 1 && kinds.built == 2 && kinds.fixed == 0,
          "a block of words, a block of such bytes and a block of words are written with codes, stored, and with codes");

    /* The same bytes twice are the same stream twice, and a stream is added
     * to what was there before it. */
    imgpix_bytes_begin(&out);
    imgpix_bytes_begin(&again);
    fine  = imgpix_bytes_put(&again, "abc", 3) == IMGPIX_OK;
    fine &= imgpix_deflate(in, 161070, &out, NULL) == IMGPIX_OK && imgpix_deflate(in, 161070, &again, &seen) == IMGPIX_OK;
    check(fine && again.len == out.len + 3 && memcmp(again.at, "abc", 3) == 0 && memcmp(again.at + 3, out.at, out.len) == 0,
          "packed a second time the stream is the same bytes, and it follows what was there before it");
    check(fine && imgpix_inflate(again.at + 3, again.len - 3, back, 161070) == IMGPIX_OK && memcmp(back, in, 161070) == 0,
          "and is read back from where it begins");
    imgpix_bytes_free(&out);

    /* What is refused. The bytes that were there are still there. */
    len = again.len;
    seen.stored = seen.fixed = seen.built = 99;
    check(imgpix_deflate(in, 100, NULL, &seen) == IMGPIX_E_ARGUMENT && seen.stored + seen.fixed + seen.built == 0
          && imgpix_deflate(NULL, 100, &again, NULL) == IMGPIX_E_ARGUMENT && again.len == len && memcmp(again.at, "abc", 3) == 0,
          "nowhere to put a stream, and no bytes where a length says there are some, are refused, and nothing is counted or put");
    imgpix_bytes_free(&again);

    /* Memory that runs out at every asking in turn. What was there before
     * is all that is there after, and nothing of the work is left held. */
    text_filled(in, 70000);
    memset(in + 70000, 'q', 70000);
    for (len = 20000; len <= 140000; len += 120000) {
        imgpix_bytes_begin(&out);
        fine  = imgpix_bytes_put(&out, "abc", 3) == IMGPIX_OK;
        asked = 0;
        fine &= imgpix_deflate(in, len, &out, NULL) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&out);
        wrong = ran_out = 0;
        for (room = 0; fine && room < calls; room++) {
            imgpix_bytes_begin(&out);
            if (imgpix_bytes_put(&out, "abc", 3) != IMGPIX_OK)
                wrong++;
            fail_after = room;
            code = imgpix_deflate(in, len, &out, &seen);
            fail_after = -1;
            ran_out++;
            if (code != IMGPIX_E_MEMORY || out.len != 3 || !out.at || memcmp(out.at, "abc", 3) != 0 || held != 1)
                wrong++;
            imgpix_bytes_free(&out);
            if (held != 0)
                wrong++;
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of %lu bytes in turn: each time the answer was that there was none, "
                 "the bytes that were there before were all that was there, and nothing of the work was held", calls, (unsigned long)len);
        check(fine && wrong == 0 && ran_out == calls && calls >= 8, said);
    }
    check(unwiped == 0 && asked_more == 0, "every block the packer gave back had been wiped, and it never asked for more room as more room");

    /* The rows of every picture that is drawn. The decoders have the C
     * library's memory and the packer the allocator that watches. */
    list = fopen("t/data/pictures/manifest.txt", "r");
    wrong = 0;
    written = 0;
    kinds.stored = kinds.fixed = kinds.built = 0;
    while (list && fgets(line, sizeof line, list)) {
        if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
            continue;
        snprintf(path, sizeof path, "t/data/pictures/%s", name);
        imgpix_set_allocator(NULL);
        code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
        imgpix_set_allocator(&sized);
        if (code != IMGPIX_OK) {
            wrong++;
            continue;
        }
        len = (size_t)p.width * p.height * 4;
        if (deflate_round(p.rgba, len, &kinds, &written) != 0) {
            if (!wrong) {
                snprintf(said, sizeof said, "the rows of %s are read back as they went in", name);
                check(0, said);
            }
            wrong++;
        }
        read += (unsigned long)len;
        pictures++;
        imgpix_set_allocator(NULL);
        imgpix_pixels_free(&p);
        imgpix_set_allocator(&sized);
    }
    if (list)
        fclose(list);
    snprintf(said, sizeof said, "the rows of %d pictures, %lu bytes, are packed into %lu and each is read back as it went in, no longer than stored",
             pictures, read, written);
    check(wrong == 0 && pictures >= 200 && written < read, said);

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(in);
    free(back);
}

/* ---- a PNG written -------------------------------------------------------- */

/* The check that ends a chunk, made a second way: from a table, where the
 * engine works a bit at a time. */
static uint32_t crc_again(const uint8_t *bytes, size_t len)
{
    static uint32_t table[256];
    uint32_t crc = UINT32_C(0xFFFFFFFF), c;
    size_t i;
    int k;

    if (!table[1])
        for (i = 0; i < 256; i++) {
            for (c = (uint32_t)i, k = 0; k < 8; k++)
                c = c & 1 ? UINT32_C(0xEDB88320) ^ (c >> 1) : c >> 1;
            table[i] = c;
        }
    for (i = 0; i < len; i++)
        crc = table[(crc ^ bytes[i]) & 0xFF] ^ (crc >> 8);
    return crc ^ UINT32_C(0xFFFFFFFF);
}

static uint32_t four_of(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

/* What a written PNG is found to be when its chunks are walked. */
typedef struct {
    int      kind, depth;
    unsigned colours, clear;
    uint32_t width, height;
} png_found;

/* Walks the chunks of a written PNG. 0 when it is the eight bytes, then a
 * header, a palette only where the header says there is one, how solid its
 * entries are only after a palette, one chunk of rows, the end, and nothing
 * else, each with its check right by the second making of it. */
static int png_walked(const uint8_t *png, size_t len, png_found *found)
{
    static const uint8_t begins[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
    static const char *const order[5] = { "IHDR", "PLTE", "tRNS", "IDAT", "IEND" };
    size_t at = 8, size;
    int stage = 0, k, rows = 0;

    memset(found, 0, sizeof *found);
    if (len < 8 || memcmp(png, begins, 8) != 0)
        return 1;
    while (at < len) {
        if (len - at < 12)
            return 2;
        size = four_of(png + at);
        if (size > len - at - 12)
            return 3;
        if (four_of(png + at + 8 + size) != crc_again(png + at + 4, size + 4))
            return 4;
        for (k = stage; k < 5 && memcmp(png + at + 4, order[k], 4) != 0; k++)
            ;
        if (k == 5 || (stage == 0 && k != 0))
            return 5;
        if (k == 0) {
            if (size != 13 || png[at + 18] || png[at + 19] || png[at + 20])
                return 6;
            found->width  = four_of(png + at + 8);
            found->height = four_of(png + at + 12);
            found->depth  = png[at + 16];
            found->kind   = png[at + 17];
        } else if (k == 1) {
            if (found->kind != 3 || size % 3 || !size || size > 768)
                return 7;
            found->colours = (unsigned)(size / 3);
        } else if (k == 2) {
            if (!found->colours || !size || size > found->colours)
                return 8;
            found->clear = (unsigned)size;
        } else if (k == 3) {
            rows++;
        } else if (size) {
            return 9;
        }
        stage = k + 1;
        at += 12 + size;
    }
    if (stage != 5 || rows != 1 || (found->kind == 3) != (found->colours != 0))
        return 10;
    return 0;
}

/* One picture written as a PNG under the allocator that watches, walked,
 * and read back by src/png.c with the C library's memory. 0 when the chunks
 * are sound, the size is the picture's, and the pixels that come back are
 * the pixels that went in, every byte. */
static int png_round(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height,
                     png_found *found, unsigned long *written)
{
    imgpix_bytes out;
    imgpix_pixels back;
    int wrong;

    imgpix_bytes_begin(&out);
    if (imgpix_png_write(rgba, width, height, &out) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        memset(found, 0, sizeof *found);
        return 100;
    }
    wrong = png_walked(out.at, out.len, found);
    if (!wrong && (found->width != width || found->height != height))
        wrong = 20;
    imgpix_set_allocator(NULL);
    if (!wrong && (imgpix_pixels_decode(out.at, out.len, IMGPIX_PIXELS_MOST, &back) != IMGPIX_OK
                   || back.width != width || back.height != height
                   || memcmp(back.rgba, rgba, (size_t)width * height * 4) != 0))
        wrong = 21;
    if (!wrong || wrong == 21)
        imgpix_pixels_free(&back);
    imgpix_set_allocator(watching);
    if (written)
        *written += (unsigned long)out.len;
    imgpix_bytes_free(&out);
    return wrong;
}

/* A picture of n colours, the same n whatever its size: pixel i has colour
 * i % n. A colour is three bytes made from its number, so that no two of
 * the first 70,000 are alike, and is solid unless clear says how many of
 * the first colours are not. */
static void coloured(uint8_t *rgba, size_t pixels, unsigned n, unsigned clear, int grey)
{
    size_t i;
    unsigned c;

    for (i = 0; i < pixels; i++) {
        c = (unsigned)(i % n);
        rgba[4 * i]     = (uint8_t)(grey ? c : c * 7 + 3);
        rgba[4 * i + 1] = (uint8_t)(grey ? c : c >> 8);
        rgba[4 * i + 2] = (uint8_t)(grey ? c : c * 13);
        rgba[4 * i + 3] = (uint8_t)(c < clear ? c % 250 : 255);
    }
}

#if !defined(_WIN32)
#include <dirent.h>
#include <sys/stat.h>

/* How many things are in a directory, itself and the one above it left out. */
static int things_in(const char *dir)
{
    DIR *open = opendir(dir);
    struct dirent *one;
    int count = 0;

    if (!open)
        return -1;
    while ((one = readdir(open)) != NULL)
        count += strcmp(one->d_name, ".") != 0 && strcmp(one->d_name, "..") != 0;
    closedir(open);
    return count;
}
#endif

#define PNG_SIDE 64

static void png_write_checks(void)
{
    static const struct {
        const char *path;
        int format;
    } endings[] = {
        { "a.png", IMGPIX_IMAGE_PNG }, { "A.PNG", IMGPIX_IMAGE_PNG }, { "dir/sub/a.PnG", IMGPIX_IMAGE_PNG }, { ".png", IMGPIX_IMAGE_PNG },
        { "a.jpg", IMGPIX_IMAGE_JPEG }, { "a.jpeg", IMGPIX_IMAGE_JPEG }, { "a.JPEG", IMGPIX_IMAGE_JPEG }, { "a.gif", IMGPIX_IMAGE_GIF },
        { "a.bmp", IMGPIX_IMAGE_BMP }, { "a.tar.webp", IMGPIX_IMAGE_WEBP }, { "a", IMGPIX_IMAGE_UNKNOWN }, { "", IMGPIX_IMAGE_UNKNOWN },
        { "a.", IMGPIX_IMAGE_UNKNOWN }, { "a.png.txt", IMGPIX_IMAGE_UNKNOWN }, { "a.pngx", IMGPIX_IMAGE_UNKNOWN }, { "a.pn", IMGPIX_IMAGE_UNKNOWN },
        { "dir.png/a", IMGPIX_IMAGE_UNKNOWN }, { "apng", IMGPIX_IMAGE_UNKNOWN }, { "a.png/", IMGPIX_IMAGE_UNKNOWN }, { "a.tiff", IMGPIX_IMAGE_UNKNOWN },
    };
    /* A form to be found, from so many colours: the kind, the bits, and for
     * a palette how many of its entries are not solid. */
    static const struct {
        const char *what;
        unsigned colours, clear;
        int grey, kind, depth;
    } forms[] = {
        { "two colours are a palette of 1 bit", 2, 0, 0, 3, 1 },
        { "three are a palette of 2 bits", 3, 0, 0, 3, 2 },
        { "four are still 2 bits", 4, 0, 0, 3, 2 },
        { "five are a palette of 4 bits", 5, 0, 0, 3, 4 },
        { "sixteen are still 4 bits", 16, 0, 0, 3, 4 },
        { "seventeen are a palette of 8 bits", 17, 0, 0, 3, 8 },
        { "256 are still a palette", 256, 0, 0, 3, 8 },
        { "257 are colour at 24 bits", 257, 0, 0, 2, 8 },
        { "sixteen of which five are not solid are a palette that says how solid the five are", 16, 5, 0, 3, 4 },
        { "256 of which one is not solid are a palette that says so of the one", 256, 1, 0, 3, 8 },
        { "257 of which some are not solid are colour and how solid", 257, 9, 0, 6, 8 },
        { "200 greys are grey at 8 bits, which a palette would only equal", 200, 0, 1, 0, 8 },
        { "257 greys of which some are not solid are grey and how solid", 257, 9, 1, 4, 8 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how, with;
    imgpix_bytes out;
    imgpix_pixels p;
    png_found found;
    FILE *list;
    uint8_t *rgba;
    unsigned long written = 0, read = 0;
    size_t i, pixels = (size_t)PNG_SIDE * PNG_SIDE, len;
    unsigned kinds_seen = 0;
    int code, wrong, fine, pictures = 0, calls, room, ran_out;
    char line[512], name[96], verdict[16], path[200], said[260];

    rgba = (uint8_t *)malloc(pixels * 4 + 4000);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    memset(&how, 0, sizeof how);
    how.format = IMGPIX_IMAGE_PNG;
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn, of all five kinds, written
     * as a PNG and read again. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = png_round(&sized, p.rgba, p.width, p.height, &found, &written);
            if (code) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s comes back from a PNG as it went in (%d)", path, code);
                    check(0, said);
                }
                wrong++;
            }
            kinds_seen |= 1u << found.kind;
            read += (unsigned long)p.width * p.height * 4;
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds, %lu bytes of pixels, are each written as a PNG of sound chunks, %lu bytes in all, and come back every byte",
             pictures, read, written);
    check(wrong == 0 && pictures >= 380, said);
    /* Grey with how solid is in neither list at more than a palette holds.
     * It is among the forms made below. */
    check((kinds_seen & 77u) == 77u, "in grey, in colour, in a palette, and in colour with how solid");
    check(held == 0 && unwiped == 0, "and everything they were worked out in is wiped and given back");

    /* The form that takes the fewest bits, on each side of each line
     * between two forms. */
    for (i = 0; i < sizeof forms / sizeof forms[0]; i++) {
        coloured(rgba, pixels, forms[i].colours, forms[i].clear, forms[i].grey);
        code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
        /* The first colour of those that are not solid has a solidness of
         * 0 % 250, which is none, and the rest are theirs: all are entries
         * that are not solid. */
        check(code == 0 && found.kind == forms[i].kind && found.depth == forms[i].depth
              && found.clear == (forms[i].kind == 3 ? forms[i].clear : 0)
              && found.colours == (forms[i].kind == 3 ? forms[i].colours : 0), forms[i].what);
    }
    /* Greys by what their values are multiples of. */
    for (i = 0; i < pixels; i++) {
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)(i % 2 ? 255 : 0);
        rgba[4 * i + 3] = 255;
    }
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 0 && found.depth == 1, "black and white are grey at 1 bit, which a palette would only equal");
    for (i = 0; i < pixels; i++)
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)(85 * (i % 4));
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 0 && found.depth == 2, "four greys that are multiples of 85 are grey at 2 bits");
    for (i = 0; i < pixels; i++)
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)(17 * (i % 16));
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 0 && found.depth == 4, "sixteen greys that are multiples of 17 are grey at 4 bits");
    rgba[0] = rgba[1] = rgba[2] = 1;
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 0 && found.depth == 8, "all but one of them, and one that is not, are grey at 8 bits");
    for (i = 0; i < pixels; i++)
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)(i % 2 ? 34 : 17);
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 3 && found.depth == 1 && found.colours == 2,
          "two greys that are neither black nor white are a palette of 1 bit, which is fewer than the 4 that grey would take");

    /* A pixel that is wholly clear keeps the colour under it. */
    for (i = 0; i < pixels; i++) {
        rgba[4 * i]     = (uint8_t)(i * 3);
        rgba[4 * i + 1] = (uint8_t)(i >> 4);
        rgba[4 * i + 2] = (uint8_t)(i * 5 + 1);
        rgba[4 * i + 3] = 0;
    }
    code = png_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &found, NULL);
    check(code == 0 && found.kind == 6, "pixels that are wholly clear, each with a colour of its own, come back with their colours");

    /* Sides of one, and sides that are no whole number of bytes at 1 bit. */
    wrong = 0;
    coloured(rgba, 1000, 2, 0, 0);
    wrong += png_round(&sized, rgba, 1, 1, &found, NULL) != 0 || found.depth != 1;
    wrong += png_round(&sized, rgba, 1, 1000, &found, NULL) != 0;
    wrong += png_round(&sized, rgba, 1000, 1, &found, NULL) != 0;
    wrong += png_round(&sized, rgba, 7, 5, &found, NULL) != 0;
    coloured(rgba, 1000, 300, 20, 0);
    wrong += png_round(&sized, rgba, 1, 1000, &found, NULL) != 0 || found.kind != 6;
    wrong += png_round(&sized, rgba, 1000, 1, &found, NULL) != 0;
    wrong += png_round(&sized, rgba, 7, 5, &found, NULL) != 0;
    check(wrong == 0, "pictures of 1 by 1, 1 by 1,000, 1,000 by 1 and 7 by 5 come back, in a palette of 1 bit and in colour");

    /* The same pixels twice are the same bytes, added to what was there. */
    imgpix_bytes_begin(&out);
    fine  = imgpix_bytes_put(&out, "abc", 3) == IMGPIX_OK;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &how, &out) == IMGPIX_OK;
    len   = out.len;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &how, &out) == IMGPIX_OK;
    check(fine && out.len == 2 * len - 3 && memcmp(out.at, "abc", 3) == 0 && memcmp(out.at + 3, out.at + len, len - 3) == 0,
          "the same pixels written twice are the same bytes twice, each after what was there before it");

    /* What is refused, and that nothing is put when it is. */
    len  = out.len;
    with = how;
    fine = imgpix_pixels_encode(NULL, 7, 5, &how, &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(rgba, 7, 5, NULL, &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(rgba, 7, 5, &how, NULL) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(rgba, 0, 5, &how, &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(rgba, 7, 0, &how, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len, "a NULL and a side of nothing are refused, and nothing is put");
    fine = imgpix_pixels_encode(rgba, UINT32_C(2147483648), 1, &how, &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(rgba, 1, UINT32_C(4294967295), &how, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked_more == 0, "a side longer than a PNG can have is refused before a pixel is looked at");
    /* Each kind that has a writer is in this list, and is added to it when
     * its writer comes. Every other number is refused, and is said not to
     * be written. */
    fine = 1;
    for (code = -1; code <= 7; code++) {
        static const int written[] = { IMGPIX_IMAGE_PNG, IMGPIX_IMAGE_BMP, IMGPIX_IMAGE_JPEG, IMGPIX_IMAGE_GIF, IMGPIX_IMAGE_WEBP };
        int has = 0;

        for (i = 0; i < sizeof written / sizeof written[0]; i++)
            has |= written[i] == code;
        with.format = code;
        if (has)
            fine &= imgpix_format_written(code);
        else
            fine &= imgpix_pixels_encode(rgba, 7, 5, &with, &out) == IMGPIX_E_ARGUMENT && !imgpix_format_written(code);
    }
    check(fine && out.len == len, "each kind that has a writer is said to be written, and every other number is refused and is said not to be");
    with = how;
    with.quality = 85;
    fine = imgpix_pixels_encode(rgba, 7, 5, &with, &out) == IMGPIX_E_ARGUMENT;
    with = how;
    with.colour_full = 1;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &with, &out) == IMGPIX_E_ARGUMENT;
    with = how;
    with.over_given = 1;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &with, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len, "a PNG has no use for a quality, for colour stored whole or for a colour to lay pixels on, and each is refused");
    imgpix_bytes_free(&out);

    /* Memory that runs out at every asking in turn, for a picture in a
     * palette and one in colour, whose rows are filtered. */
    for (room = 0; room < 2; room++) {
        coloured(rgba, pixels, room ? 3000 : 9, 0, 0);
        imgpix_bytes_begin(&out);
        fine  = imgpix_bytes_put(&out, "abc", 3) == IMGPIX_OK;
        asked = 0;
        fine &= imgpix_pixels_encode(rgba, PNG_SIDE, PNG_SIDE, &how, &out) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&out);
        wrong = ran_out = 0;
        for (code = 0; fine && code < calls; code++) {
            imgpix_bytes_begin(&out);
            if (imgpix_bytes_put(&out, "abc", 3) != IMGPIX_OK)
                wrong++;
            fail_after = code;
            if (imgpix_pixels_encode(rgba, PNG_SIDE, PNG_SIDE, &how, &out) != IMGPIX_E_MEMORY
                || out.len != 3 || memcmp(out.at, "abc", 3) != 0 || held != 1)
                wrong++;
            fail_after = -1;
            ran_out++;
            imgpix_bytes_free(&out);
            if (held != 0)
                wrong++;
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there was none, "
                 "what was there before was all that was there, and nothing of the work was held", calls, room ? "in colour" : "in a palette");
        check(fine && wrong == 0 && ran_out == calls && calls >= 4, said);
    }
    check(unwiped == 0 && asked_more == 0, "every block the writer gave back had been wiped, and it never asked for more room as more room");

    /* The kind a path's ending names, and the kind a name is. */
    wrong = 0;
    for (i = 0; i < sizeof endings / sizeof endings[0]; i++)
        wrong += imgpix_format_of_path(endings[i].path) != endings[i].format;
    check(wrong == 0 && imgpix_format_of_path(NULL) == IMGPIX_IMAGE_UNKNOWN,
          "a path's ending names its kind whatever the size of its letters, and an ending of some other name, or none, names no kind");
    check(imgpix_format_named("png", 3) == IMGPIX_IMAGE_PNG && imgpix_format_named("jpeg", 4) == IMGPIX_IMAGE_JPEG
          && imgpix_format_named("gif", 3) == IMGPIX_IMAGE_GIF && imgpix_format_named("bmp", 3) == IMGPIX_IMAGE_BMP
          && imgpix_format_named("webp", 4) == IMGPIX_IMAGE_WEBP && imgpix_format_named("jpg", 3) == IMGPIX_IMAGE_UNKNOWN
          && imgpix_format_named("PNG", 3) == IMGPIX_IMAGE_UNKNOWN && imgpix_format_named("png ", 4) == IMGPIX_IMAGE_UNKNOWN
          && imgpix_format_named("unknown", 7) == IMGPIX_IMAGE_UNKNOWN && imgpix_format_named("", 0) == IMGPIX_IMAGE_UNKNOWN
          && imgpix_format_named(NULL, 3) == IMGPIX_IMAGE_UNKNOWN,
          "a kind is named by its five names as they are spelt, and jpg, which is an ending, is no name");

#if !defined(_WIN32)
    /* A file. All of it is in a directory made for it, which is taken away
     * at the end. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200], other[200], beside[220];
        imgpix_pixels back;
        struct stat about;
        int here;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            coloured(rgba, pixels, 300, 20, 0);
            snprintf(file, sizeof file, "%s/a.png", dir);
            code = imgpix_pixels_write(file, rgba, PNG_SIDE, PNG_SIDE, &how);
            imgpix_set_allocator(NULL);
            fine = code == IMGPIX_OK && imgpix_pixels_file(file, IMGPIX_PIXELS_MOST, &back) == IMGPIX_OK
                && back.width == PNG_SIDE && back.height == PNG_SIDE && memcmp(back.rgba, rgba, pixels * 4) == 0;
            if (fine)
                imgpix_pixels_free(&back);
            imgpix_set_allocator(&sized);
            check(fine && things_in(dir) == 1, "a picture is written to a file, which reads back as it, and nothing else is left beside it");

            coloured(rgba, pixels, 7, 0, 0);
            code = imgpix_pixels_write(file, rgba, 20, 10, &how);
            imgpix_set_allocator(NULL);
            fine = code == IMGPIX_OK && imgpix_pixels_file(file, IMGPIX_PIXELS_MOST, &back) == IMGPIX_OK
                && back.width == 20 && back.height == 10 && memcmp(back.rgba, rgba, 800) == 0;
            if (fine)
                imgpix_pixels_free(&back);
            imgpix_set_allocator(&sized);
            check(fine && things_in(dir) == 1, "written again, the file that was there is replaced by the new picture");

            /* The kind by the ending, where no kind is named. */
            with = how;
            with.format = IMGPIX_IMAGE_UNKNOWN;
            snprintf(other, sizeof other, "%s/b.PNG", dir);
            code = imgpix_pixels_write(other, rgba, 20, 10, &with);
            check(code == IMGPIX_OK && stat(other, &about) == 0 && about.st_size > 50 && things_in(dir) == 2,
                  "with no kind named, the ending of the path names it");
            snprintf(other, sizeof other, "%s/c.dat", dir);
            code = imgpix_pixels_write(other, rgba, 20, 10, &with);
            check(code == IMGPIX_E_ARGUMENT && things_in(dir) == 2, "and a path whose ending names none is refused, with nothing made");
            code = imgpix_pixels_write(other, rgba, 20, 10, &how);
            check(code == IMGPIX_OK && things_in(dir) == 3, "which a kind that is named puts right");

            /* What stops a file being written, each with the system's
             * reason, and each leaving the directory as it was. */
            snprintf(other, sizeof other, "%s/none/a.png", dir);
            errno = 0;
            code  = imgpix_pixels_write(other, rgba, 20, 10, &how);
            check(code == IMGPIX_E_WRITE && errno == ENOENT && things_in(dir) == 3,
                  "a directory that is not there cannot be written in, and the system's reason is that it is not there");
            errno = 0;
            code  = imgpix_pixels_write(dir, rgba, 20, 10, &how);
            snprintf(beside, sizeof beside, "%s.writing", dir);
            check(code == IMGPIX_E_WRITE && errno != 0 && things_in(dir) == 3 && stat(beside, &about) != 0,
                  "a path that is a directory is not written over, and the new file made beside it is taken away");
            errno = 0;
            code  = imgpix_pixels_write("", rgba, 20, 10, &how);
            check(code == IMGPIX_E_WRITE && errno == ENOENT, "no path at all names no file");
            check(imgpix_pixels_write(NULL, rgba, 20, 10, &how) == IMGPIX_E_ARGUMENT && imgpix_pixels_write(file, rgba, 20, 10, NULL) == IMGPIX_E_ARGUMENT
                  && imgpix_pixels_write(file, NULL, 20, 10, &how) == IMGPIX_E_ARGUMENT && things_in(dir) == 3,
                  "and a NULL is refused with nothing made");

            /* The name the new file would have is taken: another is tried,
             * and what had the first is left alone. */
            snprintf(beside, sizeof beside, "%s/d.png.writing", dir);
            list = fopen(beside, "w");
            if (list) {
                fputs("left by a writer that never finished", list);
                fclose(list);
            }
            snprintf(other, sizeof other, "%s/d.png", dir);
            code = imgpix_pixels_write(other, rgba, 20, 10, &how);
            check(list != NULL && code == IMGPIX_OK && things_in(dir) == 5 && stat(beside, &about) == 0 && about.st_size == 36,
                  "where the new file's name is taken another is tried, and what had the name is left as it was");

            /* Memory that runs out at every asking in turn: no file. */
            snprintf(other, sizeof other, "%s/e.png", dir);
            asked = 0;
            fine  = imgpix_pixels_write(other, rgba, 20, 10, &how) == IMGPIX_OK && remove(other) == 0;
            calls = asked;
            here  = things_in(dir);
            wrong = ran_out = 0;
            for (room = 0; fine && room < calls; room++) {
                fail_after = room;
                if (imgpix_pixels_write(other, rgba, 20, 10, &how) != IMGPIX_E_MEMORY || held != 0 || things_in(dir) != here)
                    wrong++;
                fail_after = -1;
                ran_out++;
            }
            snprintf(said, sizeof said, "memory ran out at each of the %d askings of a file being written in turn: each time the answer was that "
                     "there was none, nothing was held and no file was left", calls);
            check(fine && wrong == 0 && ran_out == calls && calls >= 5, said);

            /* The directory and all that was put in it are taken away. */
            snprintf(other, sizeof other, "%s/a.png", dir);
            remove(other);
            snprintf(other, sizeof other, "%s/b.PNG", dir);
            remove(other);
            snprintf(other, sizeof other, "%s/c.dat", dir);
            remove(other);
            snprintf(other, sizeof other, "%s/d.png", dir);
            remove(other);
            remove(beside);
            check(rmdir(dir) == 0, "and the directory, with all that was put in it taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- a BMP written --------------------------------------------------------- */

static uint32_t low_two(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8);
}

static uint32_t low_four(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* A written BMP read number by number and byte by byte, and held to the
 * picture it was written from. Nothing in a BMP is packed and its writer
 * chooses nothing but its form, so what every byte must be is known. 0 when
 * the headers are those of the form the pixels call for, every size in them
 * is the size that is there, nothing is said of a resolution, of a count of
 * colours or of what the colours are, every pixel is in its place from the
 * bottom row up, and every row is filled out with noughts. bits is the form
 * it was found in. */
static int bmp_walked(const uint8_t *bmp, size_t len, const uint8_t *rgba, uint32_t width, uint32_t height, int *bits)
{
    size_t pixels = (size_t)width * height, head, row, fill, i;
    const uint8_t *at, *from;
    uint32_t x, y;
    int solid = 1;

    *bits = len >= 30 ? (int)low_two(bmp + 28) : 0;
    for (i = 0; i < pixels; i++)
        solid &= rgba[4 * i + 3] == 255;
    head = solid ? 54 : 122;
    row  = solid ? (((size_t)width * 3 + 3) / 4) * 4 : (size_t)width * 4;
    if (len != head + row * height)
        return 1;
    if (bmp[0] != 'B' || bmp[1] != 'M' || low_four(bmp + 2) != len || low_four(bmp + 6) != 0 || low_four(bmp + 10) != head)
        return 2;
    if (low_four(bmp + 14) != head - 14 || low_four(bmp + 18) != width || low_four(bmp + 22) != height || low_two(bmp + 26) != 1)
        return 3;
    if (low_two(bmp + 28) != (solid ? 24u : 32u) || low_four(bmp + 30) != (solid ? 0u : 3u) || low_four(bmp + 34) != row * height)
        return 4;
    for (i = 38; i < 54; i++)
        if (bmp[i])
            return 5;
    if (!solid) {
        if (low_four(bmp + 54) != UINT32_C(0x00FF0000) || low_four(bmp + 58) != UINT32_C(0x0000FF00)
            || low_four(bmp + 62) != UINT32_C(0x000000FF) || low_four(bmp + 66) != UINT32_C(0xFF000000))
            return 6;
        for (i = 70; i < 122; i++)
            if (bmp[i])
                return 7;
    }
    at   = bmp + head;
    fill = solid ? row - (size_t)width * 3 : 0;
    for (y = 0; y < height; y++) {
        from = rgba + (size_t)(height - 1 - y) * width * 4;
        for (x = 0; x < width; x++, from += 4) {
            if (at[0] != from[2] || at[1] != from[1] || at[2] != from[0])
                return 8;
            at += 3;
            if (!solid && *at++ != from[3])
                return 9;
        }
        for (i = 0; i < fill; i++)
            if (*at++)
                return 10;
    }
    return 0;
}

/* One picture written as a BMP under the allocator that watches, walked,
 * and read back by src/bmp.c with the C library's memory. 0 when the file
 * is what the walk says it must be and the pixels that come back are the
 * pixels that went in, every byte. */
static int bmp_round(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height, int *bits,
                     unsigned long *written)
{
    imgpix_bytes out;
    imgpix_pixels back;
    int wrong;

    imgpix_bytes_begin(&out);
    if (imgpix_bmp_write(rgba, width, height, &out) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        *bits = 0;
        return 100;
    }
    wrong = bmp_walked(out.at, out.len, rgba, width, height, bits);
    imgpix_set_allocator(NULL);
    if (!wrong) {
        if (imgpix_pixels_decode(out.at, out.len, IMGPIX_PIXELS_MOST, &back) != IMGPIX_OK) {
            wrong = 20;
        } else {
            if (back.format != IMGPIX_IMAGE_BMP || back.width != width || back.height != height
                || memcmp(back.rgba, rgba, (size_t)width * height * 4) != 0)
                wrong = 21;
            imgpix_pixels_free(&back);
        }
    }
    imgpix_set_allocator(watching);
    if (written)
        *written += (unsigned long)out.len;
    imgpix_bytes_free(&out);
    return wrong;
}

static void bmp_write_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    /* How long a file is, from its sides alone: what was worked out by hand
     * for each side of each line there is. */
    static const struct {
        const char *what;
        uint32_t width, height;
        uint64_t solid, masked;
    } sizes[] = {
        { "one pixel is 58 bytes, or 126 with masks", 1, 1, 58, 126 },
        { "6 by 4 is 134, or 218", 6, 4, 134, 218 },
        { "no width is no file", 0, 5, 0, 0 },
        { "nor is no height", 5, 0, 0, 0 },
        { "a row of 1,431,655,746 solid pixels is the longest file there is", UINT32_C(1431655746), 1, UINT64_C(4294967294), 0 },
        { "and a pixel more is no file", UINT32_C(1431655747), 1, 0, 0 },
        { "a row of 1,073,741,793 is the longest with masks", UINT32_C(1073741793), 1, UINT64_C(3221225434), UINT64_C(4294967294) },
        { "and a pixel more is a file only without them", UINT32_C(1073741794), 1, UINT64_C(3221225438), 0 },
        { "a column of 1,073,741,810 solid pixels is as long a file as there is", 1, UINT32_C(1073741810), UINT64_C(4294967294), 0 },
        { "and a row more is no file", 1, UINT32_C(1073741811), 0, 0 },
        { "a side one over what a header can say is no file", UINT32_C(2147483648), 1, 0, 0 },
        { "whichever side it is", 1, UINT32_C(2147483648), 0, 0 },
        { "nor are the longest sides that 32 bits can say", UINT32_C(4294967295), UINT32_C(4294967295), 0, 0 },
        { "nor is 65,536 by 65,536, whose pixels alone are more than a file can be", UINT32_C(65536), UINT32_C(65536), 0, 0 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how;
    imgpix_bytes out, other;
    imgpix_pixels p;
    FILE *list;
    uint8_t *rgba;
    unsigned long written = 0, read = 0;
    size_t i, len, pixels = (size_t)PNG_SIDE * PNG_SIDE;
    uint32_t wide, high;
    int code, bits, wrong, fine, pictures = 0, plain = 0, masked = 0, calls, room;
    char line[512], name[96], verdict[16], path[200], said[260];

    rgba = (uint8_t *)malloc(pixels * 4);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    memset(&how, 0, sizeof how);
    how.format = IMGPIX_IMAGE_BMP;
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn, written as a BMP, walked
     * and read again. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = bmp_round(&sized, p.rgba, p.width, p.height, &bits, &written);
            if (code) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s comes back from a BMP as it went in (%d)", path, code);
                    check(0, said);
                }
                wrong++;
            }
            plain  += bits == 24;
            masked += bits == 32;
            read   += (unsigned long)p.width * p.height * 4;
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds, %lu bytes of pixels, are each written as a BMP that is what its pixels say it must be, "
             "%lu bytes in all, and come back every byte", pictures, read, written);
    check(wrong == 0 && pictures >= 380, said);
    snprintf(said, sizeof said, "%d of them at 24 bits a pixel, every pixel being solid, and %d at 32 with masks", plain, masked);
    check(plain >= 100 && masked >= 30 && plain + masked == pictures, said);
    check(held == 0 && unwiped == 0, "and the bytes of every one were wiped before their memory was given back");

    /* Which form: one pixel a little less than solid, at each place in a
     * picture in turn. */
    coloured(rgba, 24, 24, 0, 0);
    code = bmp_round(&sized, rgba, 6, 4, &bits, NULL);
    check(code == 0 && bits == 24, "a picture with every pixel solid is written at 24 bits a pixel");
    wrong = 0;
    for (i = 0; i < 24; i++) {
        rgba[4 * i + 3] = 254;
        wrong += bmp_round(&sized, rgba, 6, 4, &bits, NULL) != 0 || bits != 32;
        rgba[4 * i + 3] = 255;
    }
    check(wrong == 0, "with one pixel 254 solid, wherever it is, it is written at 32 bits with masks, and that pixel comes back 254 solid");
    for (i = 0; i < 24; i++)
        rgba[4 * i + 3] = 0;
    code = bmp_round(&sized, rgba, 6, 4, &bits, NULL);
    check(code == 0 && bits == 32, "a picture in which no pixel is solid at all keeps the colour of every one");

    /* How a row is filled out. The memory comes full of a pattern, so a
     * byte the writer left alone is not a nought by luck. */
    wrong = 0;
    for (wide = 1; wide <= 9; wide++)
        for (high = 1; high <= 3; high++) {
            coloured(rgba, (size_t)wide * high, 300, 0, 0);
            wrong += bmp_round(&sized, rgba, wide, high, &bits, NULL) != 0 || bits != 24;
            coloured(rgba, (size_t)wide * high, 300, 300, 0);
            wrong += bmp_round(&sized, rgba, wide, high, &bits, NULL) != 0 || bits != 32;
        }
    check(wrong == 0, "pictures of 1 to 9 across and 1 to 3 down are written in both forms, and at 24 bits every row is filled out to four bytes with noughts");
    coloured(rgba, pixels, 300, 0, 0);
    code = bmp_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &bits, NULL);
    check(code == 0 && bits == 24, "and so is one of 64 by 64, whose rows need no filling");

    /* How long a file is, from the sides alone. */
    for (i = 0; i < sizeof sizes / sizeof sizes[0]; i++)
        check(imgpix_bmp_size(sizes[i].width, sizes[i].height, 1) == sizes[i].solid
              && imgpix_bmp_size(sizes[i].width, sizes[i].height, 0) == sizes[i].masked
              && imgpix_bmp_size(sizes[i].width, sizes[i].height, 77) == sizes[i].solid, sizes[i].what);

    /* What is refused, and that nothing is put and nothing asked for when
     * it is. two is all the pixels there are: a picture that is refused for
     * its sides has none of them looked at. */
    imgpix_bytes_begin(&out);
    fine  = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
    len   = out.len;
    asked = 0;
    fine &= imgpix_bmp_write(NULL, 2, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_bmp_write(two, 2, 1, NULL) == IMGPIX_E_ARGUMENT
         && imgpix_bmp_write(two, 0, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_bmp_write(two, 2, 0, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a NULL and a side of nothing are refused, and nothing is put");
    fine = imgpix_bmp_write(two, UINT32_C(1431655747), 1, &out) == IMGPIX_E_ARGUMENT
        && imgpix_bmp_write(two, 1, UINT32_C(1073741811), &out) == IMGPIX_E_ARGUMENT
        && imgpix_bmp_write(two, UINT32_C(65536), UINT32_C(65536), &out) == IMGPIX_E_ARGUMENT
        && imgpix_bmp_write(two, UINT32_C(2147483648), 1, &out) == IMGPIX_E_ARGUMENT
        && imgpix_bmp_write(two, UINT32_C(4294967295), UINT32_C(4294967295), &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0 && memcmp(out.at, "abc", 3) == 0,
          "a picture whose file would be longer than a BMP can be is refused from its sides, before a pixel is looked at or any memory asked for");
    fine = imgpix_pixels_encode(two, UINT32_C(1431655747), 1, &how, &out) == IMGPIX_E_ARGUMENT && out.len == len && asked == 0;
    check(fine, "and so it is when it is asked for by its kind");

    /* Written after what was there, and the same bytes each time. */
    coloured(rgba, 35, 300, 9, 0);
    fine = imgpix_bmp_write(rgba, 7, 5, &out) == IMGPIX_OK && out.len == len + 122 + 140 && memcmp(out.at, "abc", 3) == 0
        && bmp_walked(out.at + len, out.len - len, rgba, 7, 5, &bits) == 0 && bits == 32;
    check(fine, "a BMP is added after what the bytes held, which is as it was");
    imgpix_bytes_begin(&other);
    fine = imgpix_pixels_encode(rgba, 7, 5, &how, &other) == IMGPIX_OK && other.len == out.len - len
        && memcmp(other.at, out.at + len, other.len) == 0;
    check(fine, "asked for by its kind, the same picture is the same bytes");
    imgpix_bytes_free(&other);
    how.quality = 85;
    fine = imgpix_pixels_encode(rgba, 7, 5, &how, &out) == IMGPIX_E_ARGUMENT;
    how.quality     = 0;
    how.colour_full = 1;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &how, &out) == IMGPIX_E_ARGUMENT;
    how.colour_full = 0;
    how.over_given  = 1;
    fine &= imgpix_pixels_encode(rgba, 7, 5, &how, &out) == IMGPIX_E_ARGUMENT;
    how.over_given = 0;
    check(fine && out.len == len + 262, "a BMP has no use for a quality, for colour stored whole or for a colour to lay pixels on, and each is refused");
    imgpix_bytes_free(&out);

    /* Memory that runs out at every asking in turn, in each form. */
    for (i = 0; i < 2; i++) {
        coloured(rgba, pixels, 300, i ? 20 : 0, 0);
        imgpix_bytes_begin(&out);
        fine  = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
        len   = out.len;
        asked = 0;
        imgpix_bytes_begin(&other);
        fine &= imgpix_bmp_write(rgba, PNG_SIDE, PNG_SIDE, &other) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&other);
        wrong = 0;
        for (room = 0; fine && room < calls; room++) {
            fail_after = room;
            if (imgpix_bmp_write(rgba, PNG_SIDE, PNG_SIDE, &out) != IMGPIX_E_MEMORY || out.len != len || memcmp(out.at, "abc", 3) != 0
                || held != 1)
                wrong++;
            fail_after = -1;
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there "
                 "was none, and what was there before was all that was there", calls, i ? "with masks" : "at 24 bits");
        check(fine && wrong == 0 && calls >= 1, said);
        imgpix_bytes_free(&out);
    }

#if !defined(_WIN32)
    /* A file, named by its ending. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200];
        imgpix_pixels back;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            coloured(rgba, pixels, 300, 20, 0);
            how.format = IMGPIX_IMAGE_UNKNOWN;
            snprintf(file, sizeof file, "%s/a.BMP", dir);
            code = imgpix_pixels_write(file, rgba, PNG_SIDE, PNG_SIDE, &how);
            imgpix_set_allocator(NULL);
            fine = code == IMGPIX_OK && imgpix_pixels_file(file, IMGPIX_PIXELS_MOST, &back) == IMGPIX_OK;
            if (fine) {
                fine = back.format == IMGPIX_IMAGE_BMP && back.width == PNG_SIDE && back.height == PNG_SIDE
                    && memcmp(back.rgba, rgba, pixels * 4) == 0;
                imgpix_pixels_free(&back);
            }
            imgpix_set_allocator(&sized);
            check(fine && things_in(dir) == 1, "with no kind named, a path that ends as a BMP does is written as one, and reads back as the picture");
            remove(file);
            check(rmdir(dir) == 0, "and the directory, with that taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- a JPEG written -------------------------------------------------------- */

/* What the frame of a written JPEG says: its sides, how many components it
 * has, and how many blocks of the first there are to a unit, across and
 * down in one byte. */
typedef struct {
    uint32_t width, height;
    int      parts, first;
} jpeg_found;

/* Walks the marks of a written JPEG. 0 when it begins as one does, then has
 * the block that names its kind, one table of divisors for a grey picture
 * or two, a frame, two tables of codes or four, and a scan with no mark in
 * it but the one that ends the file: those and no other, in that order. */
static int jpeg_walked(const uint8_t *jpeg, size_t len, jpeg_found *found)
{
    static const uint8_t named[14] = { 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0 };
    static const int after[5] = { 0xE0, 0xDB, 0xC0, 0xC4, 0xDA };
    size_t at = 2, size, i;
    int stage = 0, which = 0, divisors = 0, codes = 0;

    memset(found, 0, sizeof *found);
    if (len < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8)
        return 1;
    while (which != 0xDA) {
        if (len - at < 4 || jpeg[at] != 0xFF)
            return 2;
        which = jpeg[at + 1];
        size  = ((size_t)jpeg[at + 2] << 8) | jpeg[at + 3];
        if (size < 2 || size > len - at - 2)
            return 3;
        /* A mark is of the kind this place in the order has, or of the
         * kind the next place has. */
        if (stage < 4 && which == after[stage + 1])
            stage++;
        if (which != after[stage] || (at == 2 && which != 0xE0))
            return 4;
        if (which == 0xE0 && (size != 16 || memcmp(jpeg + at + 4, named, sizeof named) != 0))
            return 5;
        if (which == 0xDB && (size != 67 || jpeg[at + 4] != divisors++))
            return 6;
        if (which == 0xC0) {
            if (size < 11 || jpeg[at + 4] != 8)
                return 7;
            found->height = ((uint32_t)jpeg[at + 5] << 8) | jpeg[at + 6];
            found->width  = ((uint32_t)jpeg[at + 7] << 8) | jpeg[at + 8];
            found->parts  = jpeg[at + 9];
            found->first  = jpeg[at + 11];
            if (size != 8 + 3 * (size_t)found->parts)
                return 7;
        }
        if (which == 0xC4)
            codes++;
        at += 2 + size;
    }
    if ((found->parts != 1 && found->parts != 3) || divisors != (found->parts == 1 ? 1 : 2) || codes != 2 * divisors)
        return 8;
    if (len - at < 3 || jpeg[len - 2] != 0xFF || jpeg[len - 1] != 0xD9)
        return 9;
    for (i = at; i < len - 2; i++)
        if (jpeg[i] == 0xFF && (i + 1 >= len - 2 || jpeg[++i] != 0))
            return 10;
    return 0;
}

/* One of red, green and blue laid on the same of a colour, as the writer is
 * to lay it. */
static unsigned jpeg_laid(unsigned value, unsigned solid, unsigned beneath)
{
    return (value * solid + beneath * (255 - solid) + 127) / 255;
}

/* One picture written as a JPEG under the allocator that watches, walked,
 * and read back by src/jpeg.c with the C library's memory. 0 when the marks
 * are sound and what comes back is a JPEG of the sides that went in. far is
 * then the greatest distance of a sample from the one that went in, once
 * laid on the colour, and sum the sum of them all. */
static int jpeg_round(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height, const imgpix_how *how,
                      jpeg_found *found, unsigned *far, unsigned long *sum)
{
    imgpix_bytes out;
    imgpix_pixels back;
    size_t i, k, pixels = (size_t)width * height;
    unsigned was, off;
    int wrong;

    *far = 0;
    *sum = 0;
    imgpix_bytes_begin(&out);
    if (imgpix_jpeg_write(rgba, width, height, how, &out) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        memset(found, 0, sizeof *found);
        return 100;
    }
    wrong = jpeg_walked(out.at, out.len, found);
    if (!wrong && (found->width != width || found->height != height))
        wrong = 20;
    imgpix_set_allocator(NULL);
    if (!wrong) {
        if (imgpix_pixels_decode(out.at, out.len, IMGPIX_PIXELS_MOST, &back) != IMGPIX_OK) {
            wrong = 21;
        } else {
            if (back.format != IMGPIX_IMAGE_JPEG || back.width != width || back.height != height)
                wrong = 22;
            for (i = 0; !wrong && i < pixels; i++)
                for (k = 0; k < 3; k++) {
                    was = rgba[4 * i + 3] == 255 ? rgba[4 * i + k]
                        : jpeg_laid(rgba[4 * i + k], rgba[4 * i + 3], how->over_given ? how->over[k] : 255);
                    off = was > back.rgba[4 * i + k] ? was - back.rgba[4 * i + k] : back.rgba[4 * i + k] - was;
                    *sum += off;
                    if (off > *far)
                        *far = off;
                }
            imgpix_pixels_free(&back);
        }
    }
    imgpix_set_allocator(watching);
    imgpix_bytes_free(&out);
    return wrong;
}

/* A slope of colour: red rises across, green down, and blue with both. A
 * JPEG holds such a picture well, so one that came back far from it was
 * written wrongly. */
static void sloped(uint8_t *rgba, uint32_t width, uint32_t height)
{
    uint32_t x, y;

    for (y = 0; y < height; y++)
        for (x = 0; x < width; x++, rgba += 4) {
            rgba[0] = (uint8_t)(40 + x * 5);
            rgba[1] = (uint8_t)(60 + y * 5);
            rgba[2] = (uint8_t)(100 + (x + y) * 2);
            rgba[3] = 255;
        }
}

static void jpeg_write_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    static const uint32_t sides[8] = { 1, 7, 8, 9, 15, 16, 17, 33 };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how, with;
    imgpix_bytes out, other;
    imgpix_pixels p;
    jpeg_found found;
    FILE *list;
    uint8_t *rgba;
    unsigned long sum, worst_mean = 0;
    size_t i, k, len, pixels = (size_t)PNG_SIDE * PNG_SIDE;
    unsigned far;
    int code, wrong, fine, pictures = 0, grey = 0, colour = 0, calls, room, full;
    char line[512], name[96], verdict[16], path[200], said[260];

    rgba = (uint8_t *)malloc(pixels * 4);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    memset(&how, 0, sizeof how);
    how.format = IMGPIX_IMAGE_JPEG;
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn, written as a JPEG, walked
     * and read again. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = jpeg_round(&sized, p.rgba, p.width, p.height, &how, &found, &far, &sum);
            if (code) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s is written as a JPEG that is read again at its size (%d)", path, code);
                    check(0, said);
                }
                wrong++;
            }
            grey   += found.parts == 1;
            colour += found.parts == 3 && found.first == 0x22;
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds are each written as a JPEG whose marks are those the rules give and no other, "
             "and each is read again at its own size", pictures);
    check(wrong == 0 && pictures >= 380, said);
    snprintf(said, sizeof said, "%d of them grey, with brightness alone, and %d with colour at half size", grey, colour);
    check(grey >= 30 && colour >= 100 && grey + colour == pictures, said);
    check(held == 0 && unwiped == 0, "and everything they were worked out in is wiped and given back");

    /* Near what went in. With colour whole and nothing divided by more than
     * 1, no sample is far off. */
    sloped(rgba, PNG_SIDE, PNG_SIDE);
    with = how;
    with.quality     = 100;
    with.colour_full = 1;
    code = jpeg_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &with, &found, &far, &sum);
    snprintf(said, sizeof said, "a slope of colour at a quality of 100, with colour whole, comes back with no sample more than %u from what went in", far);
    check(code == 0 && found.parts == 3 && found.first == 0x11 && far <= 5, said);
    code = jpeg_round(&sized, rgba, PNG_SIDE, PNG_SIDE, &how, &found, &far, &sum);
    snprintf(said, sizeof said, "and as it is written when nothing is asked, a mean of %lu hundredths from it", sum * 100 / (pixels * 3));
    check(code == 0 && found.parts == 3 && found.first == 0x22 && sum * 100 / (pixels * 3) <= 400, said);

    /* The edges: sides that end inside a block, and inside a unit of four
     * blocks, each way round, with colour halved and whole. */
    wrong = 0;
    for (i = 0; i < 8; i++)
        for (k = 0; k < 8; k++)
            for (full = 0; full < 2; full++) {
                sloped(rgba, sides[i], sides[k]);
                with = how;
                with.colour_full = full;
                code = jpeg_round(&sized, rgba, sides[i], sides[k], &with, &found, &far, &sum);
                sum  = sum * 100 / ((unsigned long)sides[i] * sides[k] * 3);
                if (sum > worst_mean)
                    worst_mean = sum;
                wrong += code != 0 || found.first != (full ? 0x11 : 0x22) || sum > 300;
            }
    snprintf(said, sizeof said, "128 pictures with sides of 1, 7, 8, 9, 15, 16, 17 and 33 are each read again near what went in: "
             "the furthest is a mean of %lu hundredths", worst_mean);
    check(wrong == 0, said);

    /* One component or three. */
    for (i = 0; i < 240; i++) {
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)(i * 7);
        rgba[4 * i + 3] = 255;
    }
    code = jpeg_round(&sized, rgba, 20, 12, &how, &found, &far, &sum);
    check(code == 0 && found.parts == 1 && found.first == 0x11, "a picture that is grey in every pixel has one component");
    rgba[4 * 239 + 2] ^= 1;
    code = jpeg_round(&sized, rgba, 20, 12, &how, &found, &far, &sum);
    check(code == 0 && found.parts == 3 && found.first == 0x22, "with the blue of its last pixel off by one it has three, and four blocks of brightness to one of each colour");
    rgba[4 * 239 + 2] ^= 1;

    /* What a pixel that is not solid is laid on. A picture that is wholly
     * clear is the colour beneath it, and a grey one comes back exactly. */
    for (i = 0; i < 256; i++) {
        rgba[4 * i]     = (uint8_t)(i * 3);
        rgba[4 * i + 1] = (uint8_t)(i * 5);
        rgba[4 * i + 2] = (uint8_t)(i * 7);
        rgba[4 * i + 3] = 0;
    }
    with = how;
    with.quality = 100;
    code = jpeg_round(&sized, rgba, 16, 16, &with, &found, &far, &sum);
    check(code == 0 && found.parts == 1 && far == 0, "a picture that is wholly clear is the white it is laid on, exactly, where no colour is given");
    with.over_given = 1;
    with.over[0] = with.over[1] = with.over[2] = 77;
    code = jpeg_round(&sized, rgba, 16, 16, &with, &found, &far, &sum);
    check(code == 0 && found.parts == 1 && far == 0, "and the grey it is laid on, where one is");
    with.over[0] = 10;
    with.over[1] = 200;
    with.over[2] = 90;
    code = jpeg_round(&sized, rgba, 16, 16, &with, &found, &far, &sum);
    check(code == 0 && found.parts == 3 && far <= 2, "and a colour, within 2 of it");

    /* The same bytes whatever the memory is filled with, and each time. */
    sloped(rgba, 33, 17);
    imgpix_bytes_begin(&out);
    imgpix_bytes_begin(&other);
    fine = imgpix_jpeg_write(rgba, 33, 17, &how, &out) == IMGPIX_OK;
    imgpix_set_allocator(NULL);
    fine &= imgpix_jpeg_write(rgba, 33, 17, &how, &other) == IMGPIX_OK && other.len == out.len && memcmp(other.at, out.at, out.len) == 0;
    imgpix_bytes_free(&other);
    imgpix_set_allocator(&sized);
    check(fine, "a picture is the same bytes in memory that comes full of a pattern as in the system's own: nothing is read that was not written");
    len  = out.len;
    fine = imgpix_jpeg_write(rgba, 33, 17, &how, &out) == IMGPIX_OK && out.len == 2 * len && memcmp(out.at, out.at + len, len) == 0;
    check(fine, "written again after itself, it is the same bytes twice");
    imgpix_bytes_begin(&other);
    fine = imgpix_pixels_encode(rgba, 33, 17, &how, &other) == IMGPIX_OK && other.len == len && memcmp(other.at, out.at, len) == 0;
    check(fine, "and asked for by its kind, the same again");
    imgpix_bytes_free(&other);

    /* What is refused, and that nothing is put and nothing asked for when
     * it is. */
    len   = out.len;
    asked = 0;
    fine  = imgpix_jpeg_write(NULL, 2, 1, &how, &out) == IMGPIX_E_ARGUMENT && imgpix_jpeg_write(two, 2, 1, NULL, &out) == IMGPIX_E_ARGUMENT
         && imgpix_jpeg_write(two, 2, 1, &how, NULL) == IMGPIX_E_ARGUMENT && imgpix_jpeg_write(two, 0, 1, &how, &out) == IMGPIX_E_ARGUMENT
         && imgpix_jpeg_write(two, 2, 0, &how, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a NULL and a side of nothing are refused, and nothing is put");
    fine = imgpix_jpeg_write(two, 65536, 1, &how, &out) == IMGPIX_E_ARGUMENT && imgpix_jpeg_write(two, 1, 65536, &how, &out) == IMGPIX_E_ARGUMENT
        && imgpix_jpeg_write(two, UINT32_C(4294967295), UINT32_C(4294967295), &how, &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(two, 65536, 1, &how, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a side of 65,536 is longer than a JPEG has, and is refused before a pixel is looked at or any memory asked for");
    with = how;
    with.quality = 101;
    fine = imgpix_jpeg_write(two, 2, 1, &with, &out) == IMGPIX_E_ARGUMENT && imgpix_pixels_encode(two, 2, 1, &with, &out) == IMGPIX_E_ARGUMENT;
    with.quality = -1;
    fine &= imgpix_jpeg_write(two, 2, 1, &with, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "and so is a quality of 101, or of one under nought");
    with.quality = 1;
    fine = imgpix_jpeg_write(two, 2, 1, &with, &out) == IMGPIX_OK && out.len > len;
    with.quality = 100;
    fine &= imgpix_jpeg_write(two, 2, 1, &with, &out) == IMGPIX_OK;
    check(fine, "a quality of 1 and one of 100 are each written");
    imgpix_bytes_free(&out);

    /* Memory that runs out at every asking in turn, in colour halved, in
     * colour whole and in grey. */
    for (k = 0; k < 3; k++) {
        sloped(rgba, PNG_SIDE, PNG_SIDE);
        if (k == 2)
            for (i = 0; i < pixels; i++)
                rgba[4 * i + 1] = rgba[4 * i + 2] = rgba[4 * i];
        with = how;
        with.colour_full = k == 1;
        /* The bytes begin the same way each time, with three letters in
         * them: how often they must grow turns on the room they have, and
         * bytes that grew before a refusal keep that room. */
        imgpix_bytes_begin(&other);
        fine  = imgpix_bytes_put(&other, (const uint8_t *)"abc", 3) == IMGPIX_OK;
        asked = 0;
        fine &= imgpix_jpeg_write(rgba, PNG_SIDE, PNG_SIDE, &with, &other) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&other);
        wrong = 0;
        for (room = 0; fine && room < calls; room++) {
            imgpix_bytes_begin(&out);
            if (imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) != IMGPIX_OK)
                wrong++;
            fail_after = room;
            if (imgpix_jpeg_write(rgba, PNG_SIDE, PNG_SIDE, &with, &out) != IMGPIX_E_MEMORY || out.len != 3 || memcmp(out.at, "abc", 3) != 0
                || held != 1)
                wrong++;
            fail_after = -1;
            imgpix_bytes_free(&out);
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there "
                 "was none, what was there before was all that was there, and nothing of the work was held",
                 calls, k == 0 ? "in colour" : k == 1 ? "with colour whole" : "in grey");
        check(fine && wrong == 0 && calls >= 3, said);
    }

#if !defined(_WIN32)
    /* A file, named by its ending. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200];
        imgpix_pixels back;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            sloped(rgba, PNG_SIDE, PNG_SIDE);
            with = how;
            with.format = IMGPIX_IMAGE_UNKNOWN;
            snprintf(file, sizeof file, "%s/a.JPG", dir);
            code = imgpix_pixels_write(file, rgba, PNG_SIDE, PNG_SIDE, &with);
            imgpix_set_allocator(NULL);
            fine = code == IMGPIX_OK && imgpix_pixels_file(file, IMGPIX_PIXELS_MOST, &back) == IMGPIX_OK;
            if (fine) {
                fine = back.format == IMGPIX_IMAGE_JPEG && back.width == PNG_SIDE && back.height == PNG_SIDE;
                imgpix_pixels_free(&back);
            }
            imgpix_set_allocator(&sized);
            check(fine && things_in(dir) == 1, "with no kind named, a path that ends as a JPEG does is written as one, and is read again as one");
            remove(file);
            check(rmdir(dir) == 0, "and the directory, with that taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- a WebP written -------------------------------------------------------- */

/* What the wrapper and the header of a written WebP say: its sides, whether
 * it says a pixel is not solid, how long the picture inside the wrapper is,
 * and the change that was made to its pixels before they were written, with
 * the colours of the table where that was the change, and where it was not,
 * whether each pixel was then guessed from its neighbours. */
typedef struct {
    uint32_t width, height;
    int      clear, change, entries, guessed;
    size_t   inside;
} webp_found;

/* Walks a written WebP as far as its header goes. 0 when it is the wrapper
 * and one chunk and nothing else, both lengths are what is there, the whole
 * is an even length with a byte of nought after a picture of an odd one,
 * the picture begins as a lossless one does, with three bits of nought
 * after its sides, and where its pixels are guessed a block that has one
 * way of guessing is 16 pixels a side. */
static int webp_walked(const uint8_t *webp, size_t len, webp_found *found)
{
    uint32_t bits;
    size_t inside;

    memset(found, 0, sizeof *found);
    if (len < 28 || memcmp(webp, "RIFF", 4) != 0 || memcmp(webp + 8, "WEBPVP8L", 8) != 0)
        return 1;
    inside = low_four(webp + 16);
    if (len & 1)
        return 2;
    if (low_four(webp + 4) != len - 8)
        return 3;
    if (inside + (inside & 1) != len - 20)
        return 4;
    if ((inside & 1) && webp[len - 1] != 0)
        return 5;
    if (webp[20] != 0x2F)
        return 6;
    bits = low_four(webp + 21);
    if (bits >> 29)
        return 7;
    found->width   = (bits & 0x3FFF) + 1;
    found->height  = ((bits >> 14) & 0x3FFF) + 1;
    found->clear   = (int)((bits >> 28) & 1);
    found->inside  = inside;
    found->change  = webp[25] & 1 ? (webp[25] >> 1) & 3 : -1;
    found->entries = found->change == 3 ? (((webp[25] >> 3) | (webp[26] << 5)) & 255) + 1 : 0;
    /* After green is taken from red and blue: a bit that says one change
     * more follows, two bits that say it is the guessing of pixels, and in
     * three bits how large a block is, as the power of two less two. */
    found->guessed = found->change == 2 && ((webp[25] >> 3) & 1);
    if (found->guessed && (((webp[25] >> 4) & 3) != 0 || (((webp[25] >> 6) | (webp[26] << 2)) & 7) != 2))
        return 8;
    return 0;
}

/* One picture written as a WebP under the allocator that watches, walked,
 * and read back by src/webp.c and src/vp8l.c with the C library's memory.
 * way is one of the three ways of imgpix/encode.h, or less than 0 for the
 * one the writer chooses. 0 when the wrapper is sound, the header says what
 * the picture is, a way that was asked for is the way that was written,
 * and the pixels that come back are the pixels that went in, all four
 * bytes of every one. -1 where the way is one the picture has not, which
 * is a table of more colours than one holds, and nothing was written. */
static int webp_round(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height, int way,
                      webp_found *found, unsigned long *written)
{
    imgpix_bytes out;
    imgpix_pixels back;
    size_t i, pixels = (size_t)width * height;
    int wrong, clear = 0;

    imgpix_bytes_begin(&out);
    if ((way < 0 ? imgpix_webp_write(rgba, width, height, &out) : imgpix_webp_write_one(rgba, width, height, way, &out)) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        memset(found, 0, sizeof *found);
        return 100;
    }
    if (way >= 0 && !out.len) {
        imgpix_bytes_free(&out);
        memset(found, 0, sizeof *found);
        return -1;
    }
    for (i = 0; i < pixels; i++)
        clear |= rgba[4 * i + 3] != 255;
    wrong = webp_walked(out.at, out.len, found);
    if (!wrong && (found->width != width || found->height != height))
        wrong = 20;
    if (!wrong && found->clear != clear)
        wrong = 23;
    if (!wrong && way >= 0 && (found->change != (way == IMGPIX_WEBP_TABLE ? 3 : 2) || found->guessed != (way == IMGPIX_WEBP_GUESSED)))
        wrong = 24;
    imgpix_set_allocator(NULL);
    if (!wrong) {
        if (imgpix_pixels_decode(out.at, out.len, IMGPIX_PIXELS_MOST, &back) != IMGPIX_OK) {
            wrong = 21;
        } else {
            if (back.format != IMGPIX_IMAGE_WEBP || back.width != width || back.height != height
                || memcmp(back.rgba, rgba, pixels * 4) != 0)
                wrong = 22;
            imgpix_pixels_free(&back);
        }
    }
    imgpix_set_allocator(watching);
    if (written)
        *written += (unsigned long)out.len;
    imgpix_bytes_free(&out);
    return wrong;
}

/* The three ways a picture can be written, each asked for by itself,
 * beside what the writer gives when it is left to choose: whether the
 * picture has each way, how long each file is, how long the picture inside
 * each wrapper is, how many colours the table holds where there is one,
 * and which was kept. */
typedef struct {
    size_t len[3], inside[3];
    int    has[3], entries, kept;
} webp_ways;

/* 0 when what the writer chooses is, byte for byte, the way the rule
 * gives. A picture whose table holds 16 colours or fewer is written with
 * it. Any other is written in every way it has, and the one that makes the
 * shortest file is kept: of two whose files are as long, the one with the
 * lower number. */
static int webp_chosen(const uint8_t *rgba, uint32_t width, uint32_t height, webp_ways *ways)
{
    imgpix_bytes chosen, way[3];
    webp_found found;
    int wrong = 0, i;

    memset(ways, 0, sizeof *ways);
    ways->kept = -1;
    imgpix_bytes_begin(&chosen);
    for (i = 0; i < 3; i++)
        imgpix_bytes_begin(&way[i]);
    if (imgpix_webp_write(rgba, width, height, &chosen) != IMGPIX_OK)
        wrong = 1;
    for (i = 0; i < 3 && !wrong; i++) {
        if (imgpix_webp_write_one(rgba, width, height, i, &way[i]) != IMGPIX_OK) {
            wrong = 1;
        } else if (way[i].len) {
            if (webp_walked(way[i].at, way[i].len, &found) != 0) {
                wrong = 3;
                break;
            }
            ways->has[i]    = 1;
            ways->len[i]    = way[i].len;
            ways->inside[i] = found.inside;
            if (i == IMGPIX_WEBP_TABLE)
                ways->entries = found.entries;
        }
    }
    if (!wrong && (!ways->has[IMGPIX_WEBP_PLAIN] || !ways->has[IMGPIX_WEBP_GUESSED]))
        wrong = 4;
    if (!wrong) {
        if (ways->has[IMGPIX_WEBP_TABLE] && ways->entries <= 16)
            ways->kept = IMGPIX_WEBP_TABLE;
        else
            for (i = 0; i < 3; i++)
                if (ways->has[i] && (ways->kept < 0 || ways->len[i] < ways->len[ways->kept]))
                    ways->kept = i;
        if (chosen.len != way[ways->kept].len || memcmp(chosen.at, way[ways->kept].at, chosen.len) != 0)
            wrong = 2;
    }
    for (i = 0; i < 3; i++)
        imgpix_bytes_free(&way[i]);
    imgpix_bytes_free(&chosen);
    return wrong;
}

/* The way a walked file was written in. */
static int webp_way_of(const webp_found *found)
{
    return found->change == 3 ? IMGPIX_WEBP_TABLE : found->guessed ? IMGPIX_WEBP_GUESSED : IMGPIX_WEBP_PLAIN;
}

/* A picture written in each of its ways by itself and as the writer
 * chooses, each walked and read again. 0 when all of them come back and
 * the choice is the rule's. */
static int webp_every_way(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height, webp_ways *ways,
                          webp_found *found, unsigned long *written)
{
    webp_found one;
    int code, way;

    code = webp_round(watching, rgba, width, height, -1, found, written);
    for (way = 0; way < 3 && !code; way++) {
        code = webp_round(watching, rgba, width, height, way, &one, NULL);
        if (code == -1)
            code = way == IMGPIX_WEBP_TABLE ? 0 : 400;
        else if (code)
            code += 1000 * (way + 1);
    }
    if (!code && webp_chosen(rgba, width, height, ways) != 0)
        code = 500;
    if (!code && ways->kept != webp_way_of(found))
        code = 501;
    return code;
}

static void webp_write_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    /* How many colours, and what is to be found of a table for them. */
    static const struct {
        const char *what;
        unsigned colours;
    } lines[] = {
        { "one colour has a table of one, and is written with it", 1 },
        { "two have a table of two", 2 },
        { "four have a table of four", 4 },
        { "five have a table of five", 5 },
        { "sixteen have a table of sixteen, and are the most that are written with their table whatever the other ways come to", 16 },
        { "seventeen have a table of seventeen, and are written in all three ways", 17 },
        { "256 still have a table", 256 },
        { "257 have none: a table asked for is no way of theirs, and nothing is written", 257 },
        { "nor have 4,096, which is every pixel a colour of its own", 4096 },
    };
    static const struct {
        const char *what;
        unsigned colours;
    } starved[] = {
        { "with a table of 9, which is written the one way", 9 },
        { "with a table of 40, which is written three ways", 40 },
        { "of 300 colours, which is written two ways", 300 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how;
    imgpix_bytes out, other, png;
    imgpix_pixels p;
    webp_found found, one;
    webp_ways ways;
    FILE *list;
    uint8_t *rgba;
    unsigned long written = 0, as_png = 0, read = 0;
    uint32_t drawn;
    size_t i, len, pixels = (size_t)PNG_SIDE * PNG_SIDE;
    int code, wrong, fine, pictures = 0, clear = 0, kept[3] = { 0, 0, 0 }, tables = 0, few = 0, left = 0, odd = 0, even = 0, calls, room, way;
    char line[512], name[96], verdict[16], path[200], said[400];

    rgba = (uint8_t *)malloc(16384 * 4 > pixels * 4 ? 16384 * 4 : pixels * 4);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    memset(&how, 0, sizeof how);
    how.format = IMGPIX_IMAGE_WEBP;
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn, written as a WebP, walked
     * and read again, and beside it how long the same picture is as a PNG.
     * Each is also written in each of the ways it has by itself, and each
     * of those is walked and read again: the reader of src/vp8l.c is handed
     * a table, pixels that are guessed and pixels that are not from this
     * writer, whichever the writer would have kept. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = webp_every_way(&sized, p.rgba, p.width, p.height, &ways, &found, &written);
            if (code) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s comes back from a WebP as it went in, written each way, and the way kept is the rule's (%d)", path, code);
                    check(0, said);
                }
                wrong++;
            } else {
                kept[ways.kept]++;
                tables += ways.has[IMGPIX_WEBP_TABLE];
                few    += ways.has[IMGPIX_WEBP_TABLE] && ways.entries <= 16;
                left   += ways.has[IMGPIX_WEBP_TABLE] && ways.kept != IMGPIX_WEBP_TABLE;
            }
            imgpix_bytes_begin(&png);
            if (imgpix_png_write(p.rgba, p.width, p.height, &png) == IMGPIX_OK)
                as_png += (unsigned long)png.len;
            imgpix_bytes_free(&png);
            clear += found.clear;
            odd   += (int)(found.inside & 1);
            even  += !(found.inside & 1);
            read  += (unsigned long)p.width * p.height * 4;
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds, %lu bytes of pixels, are each written as a WebP whose wrapper is sound, %lu bytes "
             "in all where they are %lu as PNGs, and come back every byte", pictures, read, written, as_png);
    check(wrong == 0 && pictures >= 380, said);
    check(wrong == 0, "written in each of the ways it has by itself, every one of them comes back every byte as well");
    check(wrong == 0, "and what the writer gives is the way the rule gives: its table for 16 colours or fewer, and for any other the way that "
          "makes the shortest file, the earlier of two as long");
    snprintf(said, sizeof said, "%d of them say a pixel is not solid, and have one, and the rest say none is", clear);
    check(clear >= 30 && clear < pictures, said);
    snprintf(said, sizeof said, "%d are kept with a table of colours, %d with green taken from red and blue and no pixel guessed, and %d with "
             "every pixel guessed from its neighbours", kept[IMGPIX_WEBP_TABLE], kept[IMGPIX_WEBP_PLAIN], kept[IMGPIX_WEBP_GUESSED]);
    check(kept[IMGPIX_WEBP_TABLE] >= 80 && kept[IMGPIX_WEBP_PLAIN] >= 1 && kept[IMGPIX_WEBP_GUESSED] >= 100, said);
    snprintf(said, sizeof said, "%d have 256 colours or fewer, %d of those 16 or fewer, and %d are kept in another way than their table, "
             "which made the longer file", tables, few, left);
    check(tables >= 150 && few >= 50 && left >= 20 && left <= tables - few, said);
    snprintf(said, sizeof said, "%d of the pictures inside are an odd length and are followed by a byte of nought, and %d are even and are not", odd, even);
    check(odd >= 50 && even >= 50, said);
    check(held == 0 && unwiped == 0, "and everything they were worked out in is wiped and given back");

    /* A table of colours for 256 colours or fewer and none for more: each
     * side of that line, of the lines at which the numbers of a table share
     * a pixel, and of the line under which the table is the one way. The
     * table is looked at where it is asked for by itself, since what the
     * writer keeps of 17 colours or more is whichever is shortest. */
    for (i = 0; i < sizeof lines / sizeof lines[0]; i++) {
        coloured(rgba, pixels, lines[i].colours, lines[i].colours > 6 ? 3 : 0, 0);
        code = webp_round(&sized, rgba, PNG_SIDE, PNG_SIDE, IMGPIX_WEBP_TABLE, &one, NULL);
        fine = lines[i].colours <= 256 ? code == 0 && one.change == 3 && one.entries == (int)lines[i].colours : code == -1;
        fine &= webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0
             && ways.has[IMGPIX_WEBP_TABLE] == (lines[i].colours <= 256) && (lines[i].colours > 16 || ways.kept == IMGPIX_WEBP_TABLE)
             && (lines[i].colours <= 256 || found.change == 2);
        check(fine, lines[i].what);
    }

    /* Two pixels: with 16 colours or fewer the table is the way, though
     * here it is not the shortest of the three. The rule gives up a few
     * bytes of a very small picture so that a large one of few colours is
     * not written three times over. */
    fine = webp_every_way(&sized, two, 2, 1, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "a picture of two pixels is %lu bytes with its table, %lu with no pixel guessed and %lu with every one, and is "
             "written with its table", (unsigned long)ways.len[IMGPIX_WEBP_TABLE], (unsigned long)ways.len[IMGPIX_WEBP_PLAIN],
             (unsigned long)ways.len[IMGPIX_WEBP_GUESSED]);
    check(fine && ways.kept == IMGPIX_WEBP_TABLE && found.change == 3 && found.entries == 2, said);

    /* Guessing. A slope of colour, where a pixel is nearly what its
     * neighbours say, is far shorter with its pixels guessed, and that is
     * the one kept. Pixels that have nothing to do with their neighbours
     * are no shorter, and are kept as they are. Each comes back from both. */
    for (i = 0; i < pixels; i++) {
        rgba[4 * i]     = (uint8_t)((i % PNG_SIDE) * 3);
        rgba[4 * i + 1] = (uint8_t)((i / PNG_SIDE) * 3);
        rgba[4 * i + 2] = (uint8_t)(i % PNG_SIDE + i / PNG_SIDE);
        rgba[4 * i + 3] = 255;
    }
    fine = webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "a slope of colour of 64 by 64, every pixel a colour of its own, is %lu bytes with each pixel guessed from "
             "its neighbours and %lu with none, and the first is the one kept",
             (unsigned long)ways.len[IMGPIX_WEBP_GUESSED], (unsigned long)ways.len[IMGPIX_WEBP_PLAIN]);
    check(fine && !ways.has[IMGPIX_WEBP_TABLE] && ways.kept == IMGPIX_WEBP_GUESSED && ways.len[IMGPIX_WEBP_GUESSED] * 4 < ways.len[IMGPIX_WEBP_PLAIN], said);
    drawn = UINT32_C(20261203);
    for (i = 0; i < pixels * 4; i++) {
        drawn   = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
        rgba[i] = (uint8_t)((i & 3) == 3 ? 255 : drawn >> 16);
    }
    fine = webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "noise of the same size is %lu bytes with no pixel guessed and %lu with every one, and the first is the one kept",
             (unsigned long)ways.len[IMGPIX_WEBP_PLAIN], (unsigned long)ways.len[IMGPIX_WEBP_GUESSED]);
    check(fine && !ways.has[IMGPIX_WEBP_TABLE] && ways.kept == IMGPIX_WEBP_PLAIN && ways.len[IMGPIX_WEBP_PLAIN] <= ways.len[IMGPIX_WEBP_GUESSED], said);

    /* A slope of grey. Its 190 greys are few enough for a table, and a
     * table of them in the order they are met says nothing of which grey
     * lies beside which. Guessed from its neighbours it is far shorter,
     * and that is the one kept: a picture is not written with its table
     * only because it has one. */
    for (i = 0; i < pixels; i++) {
        rgba[4 * i] = rgba[4 * i + 1] = rgba[4 * i + 2] = (uint8_t)((i % PNG_SIDE) * 2 + i / PNG_SIDE);
        rgba[4 * i + 3] = 255;
    }
    fine = webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "a slope of %d greys is %lu bytes with its table, %lu with no pixel guessed and %lu with every one, and the "
             "last is the one kept", ways.entries, (unsigned long)ways.len[IMGPIX_WEBP_TABLE], (unsigned long)ways.len[IMGPIX_WEBP_PLAIN],
             (unsigned long)ways.len[IMGPIX_WEBP_GUESSED]);
    check(fine && ways.entries == 190 && ways.kept == IMGPIX_WEBP_GUESSED && ways.len[IMGPIX_WEBP_GUESSED] * 2 < ways.len[IMGPIX_WEBP_TABLE], said);
    /* And 40 colours that come in no order at all are shortest in their
     * table. */
    drawn = UINT32_C(20261204);
    for (i = 0; i < pixels; i++) {
        drawn = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
        rgba[4 * i]     = (uint8_t)(((drawn >> 16) % 40) * 6);
        rgba[4 * i + 1] = (uint8_t)(((drawn >> 16) % 40) * 37);
        rgba[4 * i + 2] = (uint8_t)(((drawn >> 16) % 40) * 101);
        rgba[4 * i + 3] = 255;
    }
    fine = webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "%d colours in no order are %lu bytes with their table, %lu with no pixel guessed and %lu with every one, and "
             "the first is the one kept", ways.entries, (unsigned long)ways.len[IMGPIX_WEBP_TABLE], (unsigned long)ways.len[IMGPIX_WEBP_PLAIN],
             (unsigned long)ways.len[IMGPIX_WEBP_GUESSED]);
    check(fine && ways.entries == 40 && ways.kept == IMGPIX_WEBP_TABLE && ways.len[IMGPIX_WEBP_TABLE] < ways.len[IMGPIX_WEBP_PLAIN], said);

    /* Two files of one length. A slope under noise, of 18 by 18, drawn from
     * a number that was looked for until it made this: the picture inside
     * the wrapper is a byte shorter with its pixels guessed, and an odd
     * length, so the byte that fills it makes the two files as long as each
     * other. It is the files that are held beside each other, and the one
     * with no pixel guessed is kept. */
    drawn = UINT32_C(3800215801);
    for (i = 0; i < 18 * 18 * 4; i++) {
        size_t x = (i / 4) % 18, y = (i / 4) / 18;

        if ((i & 3) == 3) {
            rgba[i] = 255;
            continue;
        }
        drawn   = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
        rgba[i] = (uint8_t)(((i & 3) == 0 ? x : (i & 3) == 1 ? y : x + y) * 8 + (drawn >> 16) % 118);
    }
    fine = webp_every_way(&sized, rgba, 18, 18, &ways, &found, NULL) == 0;
    snprintf(said, sizeof said, "a picture that is %lu bytes inside its wrapper with no pixel guessed and %lu with every one makes two files "
             "of %lu and %lu, and of two as long as each other the one with no pixel guessed is kept",
             (unsigned long)ways.inside[IMGPIX_WEBP_PLAIN], (unsigned long)ways.inside[IMGPIX_WEBP_GUESSED],
             (unsigned long)ways.len[IMGPIX_WEBP_PLAIN], (unsigned long)ways.len[IMGPIX_WEBP_GUESSED]);
    check(fine && !ways.has[IMGPIX_WEBP_TABLE] && ways.inside[IMGPIX_WEBP_GUESSED] + 1 == ways.inside[IMGPIX_WEBP_PLAIN]
          && ways.len[IMGPIX_WEBP_PLAIN] == ways.len[IMGPIX_WEBP_GUESSED] && ways.kept == IMGPIX_WEBP_PLAIN, said);

    /* How small. One colour is a file of a few bytes. Rows that are all the
     * same row are nearly all pointing back. */
    coloured(rgba, pixels, 1, 0, 0);
    imgpix_bytes_begin(&out);
    code = imgpix_webp_write(rgba, PNG_SIDE, PNG_SIDE, &out);
    snprintf(said, sizeof said, "a picture of 64 by 64 in one colour is %lu bytes", (unsigned long)out.len);
    check(code == IMGPIX_OK && out.len <= 64, said);
    imgpix_bytes_free(&out);
    for (i = 0; i < pixels; i++) {
        rgba[4 * i]     = (uint8_t)((i % PNG_SIDE) * 37 + 11);
        rgba[4 * i + 1] = (uint8_t)(((i % PNG_SIDE) * (i % PNG_SIDE)) + 5);
        rgba[4 * i + 2] = (uint8_t)((i % PNG_SIDE) * 101);
        rgba[4 * i + 3] = 255;
    }
    imgpix_bytes_begin(&out);
    code = imgpix_webp_write(rgba, PNG_SIDE, PNG_SIDE, &out);
    snprintf(said, sizeof said, "and one of 64 rows that are all the same row of 64 colours is %lu bytes, where one such row is 256 as pixels",
             (unsigned long)out.len);
    check(code == IMGPIX_OK && out.len <= 400 && webp_every_way(&sized, rgba, PNG_SIDE, PNG_SIDE, &ways, &found, NULL) == 0, said);
    imgpix_bytes_free(&out);

    /* The longest sides, and one past them. */
    coloured(rgba, 16384, 300, 20, 0);
    check(webp_round(&sized, rgba, 16384, 1, -1, &found, NULL) == 0, "a picture of 16,384 across, which is the longest side a WebP has, is written and comes back");
    check(webp_round(&sized, rgba, 1, 16384, -1, &found, NULL) == 0, "and so does one of 16,384 down");
    fine = webp_every_way(&sized, rgba, 16384, 1, &ways, &found, NULL) == 0 && !ways.has[IMGPIX_WEBP_TABLE]
        && webp_every_way(&sized, rgba, 1, 16384, &ways, &found, NULL) == 0 && !ways.has[IMGPIX_WEBP_TABLE];
    coloured(rgba, 16384, 200, 20, 0);
    fine &= webp_every_way(&sized, rgba, 16384, 1, &ways, &found, NULL) == 0 && ways.entries == 200
         && webp_every_way(&sized, rgba, 1, 16384, &ways, &found, NULL) == 0 && ways.entries == 200;
    check(fine, "each of them in each way by itself, of 300 colours and of 200 with their table, and the one kept is the rule's");
    check(webp_every_way(&sized, two, 1, 1, &ways, &found, NULL) == 0 && webp_round(&sized, two, 2, 1, -1, &found, NULL) == 0 && found.clear == 1,
          "and one of a single pixel, and of two of which one is not solid");

    /* Further back than can be pointed at. A picture of 1,100 by 1,000,
     * which is more pixels than the places that are kept of where a run was
     * last seen, and more than the format can point back over. Its first
     * row comes again as its last, and no run of three pixels in between
     * is like one of that row. So when the last row is looked up, the one
     * place it was seen is too far back to be pointed at, and the places
     * kept have gone round once and been written over. It is its own
     * memory, since no other check here needs so much. */
    {
        uint32_t wide = 1100, high = 1000, x, y;
        uint8_t *far = (uint8_t *)malloc((size_t)wide * high * 4), *at;

        if (!far) {
            check(0, "memory for a picture of 1,100 by 1,000");
        } else {
            drawn = UINT32_C(20261205);
            for (y = 0, at = far; y < high; y++)
                for (x = 0; x < wide; x++, at += 4) {
                    if (y == 0) {
                        drawn = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
                        at[0] = (uint8_t)(drawn >> 8);
                        at[1] = (uint8_t)(drawn >> 16);
                        at[2] = (uint8_t)(drawn >> 24);
                    } else if (y == high - 1) {
                        memcpy(at, far + (size_t)x * 4, 3);
                    } else {
                        at[0] = (uint8_t)(x * 7 + y);
                        at[1] = (uint8_t)(y * 3);
                        at[2] = (uint8_t)(x ^ y);
                    }
                    at[3] = 255;
                }
            code = webp_round(&sized, far, wide, high, IMGPIX_WEBP_PLAIN, &one, NULL);
            fine = webp_round(&sized, far, wide, high, -1, &found, NULL) == 0;
            snprintf(said, sizeof said, "a picture of 1,100,000 pixels whose first row comes again as its last, further back than a WebP can "
                     "point, is written and comes back, with no pixel guessed and as the writer chooses (%d)", code);
            check(code == 0 && fine, said);
            free(far);
        }
    }

    /* What is refused, and that nothing is put and nothing asked for when
     * it is. */
    imgpix_bytes_begin(&out);
    fine  = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
    len   = out.len;
    asked = 0;
    fine &= imgpix_webp_write(NULL, 2, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write(two, 2, 1, NULL) == IMGPIX_E_ARGUMENT
         && imgpix_webp_write(two, 0, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write(two, 2, 0, &out) == IMGPIX_E_ARGUMENT;
    for (way = 0; way < 3; way++)
        fine &= imgpix_webp_write_one(NULL, 2, 1, way, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write_one(two, 2, 1, way, NULL) == IMGPIX_E_ARGUMENT
             && imgpix_webp_write_one(two, 0, 1, way, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write_one(two, 2, 0, way, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a NULL and a side of nothing are refused, whichever way is asked for, and nothing is put");
    fine = imgpix_webp_write_one(two, 2, 1, 3, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write_one(two, 2, 1, -1, &out) == IMGPIX_E_ARGUMENT
        && imgpix_webp_write_one(two, 2, 1, 2147483647, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a way that is none of the three is refused as well");
    fine = imgpix_webp_write(two, 16385, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write(two, 1, 16385, &out) == IMGPIX_E_ARGUMENT
        && imgpix_webp_write(two, UINT32_C(4294967295), UINT32_C(4294967295), &out) == IMGPIX_E_ARGUMENT
        && imgpix_pixels_encode(two, 16385, 1, &how, &out) == IMGPIX_E_ARGUMENT;
    for (way = 0; way < 3; way++)
        fine &= imgpix_webp_write_one(two, 16385, 1, way, &out) == IMGPIX_E_ARGUMENT && imgpix_webp_write_one(two, 1, 16385, way, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a side of 16,385 is longer than a WebP has, and is refused before a pixel is looked at or any memory asked for");
    how.quality = 85;
    fine = imgpix_pixels_encode(two, 2, 1, &how, &out) == IMGPIX_E_ARGUMENT;
    how.quality     = 0;
    how.colour_full = 1;
    fine &= imgpix_pixels_encode(two, 2, 1, &how, &out) == IMGPIX_E_ARGUMENT;
    how.colour_full = 0;
    how.over_given  = 1;
    fine &= imgpix_pixels_encode(two, 2, 1, &how, &out) == IMGPIX_E_ARGUMENT;
    how.over_given = 0;
    check(fine && out.len == len && asked == 0, "a WebP has no use for a quality, for colour stored whole or for a colour to lay pixels on, and each is refused");
    /* A table asked of a picture with more colours than one holds is no
     * mistake and no file: nothing is put, and nothing of the work is held. */
    coloured(rgba, pixels, 257, 0, 0);
    fine = imgpix_webp_write_one(rgba, PNG_SIDE, PNG_SIDE, IMGPIX_WEBP_TABLE, &out) == IMGPIX_OK;
    check(fine && out.len == len && memcmp(out.at, "abc", 3) == 0 && held == 1,
          "a table asked of a picture of 257 colours is answered with no file and no refusal: what was there is all that is there");

    /* Written after what was there, the same bytes each time, and the same
     * whatever the memory is filled with. */
    coloured(rgba, 33 * 17, 300, 9, 0);
    fine = imgpix_webp_write(rgba, 33, 17, &out) == IMGPIX_OK && out.len > len && memcmp(out.at, "abc", 3) == 0
        && webp_walked(out.at + len, out.len - len, &found) == 0 && found.width == 33 && found.height == 17 && found.clear == 1;
    check(fine, "a WebP is added after what the bytes held, which is as it was, and its lengths are its own");
    imgpix_bytes_begin(&other);
    fine = imgpix_pixels_encode(rgba, 33, 17, &how, &other) == IMGPIX_OK && other.len == out.len - len
        && memcmp(other.at, out.at + len, other.len) == 0;
    check(fine, "asked for by its kind, the same picture is the same bytes");
    imgpix_bytes_free(&other);
    imgpix_bytes_begin(&other);
    imgpix_set_allocator(NULL);
    fine = imgpix_webp_write(rgba, 33, 17, &other) == IMGPIX_OK && other.len == out.len - len && memcmp(other.at, out.at + len, other.len) == 0;
    imgpix_bytes_free(&other);
    imgpix_set_allocator(&sized);
    check(fine, "and in the system's own memory as in memory that comes full of a pattern: nothing is read that was not written");
    imgpix_bytes_free(&out);

    /* Memory that runs out at every asking in turn, for a picture written
     * the one way, three ways and two, where each way has bytes of its own.
     * The bytes begin the same way each time, since bytes that grew before
     * a refusal keep their room. */
    for (i = 0; i < sizeof starved / sizeof starved[0]; i++) {
        coloured(rgba, pixels, starved[i].colours, 9, 0);
        imgpix_bytes_begin(&other);
        fine  = imgpix_bytes_put(&other, (const uint8_t *)"abc", 3) == IMGPIX_OK;
        asked = 0;
        fine &= imgpix_webp_write(rgba, PNG_SIDE, PNG_SIDE, &other) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&other);
        wrong = 0;
        for (room = 0; fine && room < calls; room++) {
            imgpix_bytes_begin(&out);
            if (imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) != IMGPIX_OK)
                wrong++;
            fail_after = room;
            if (imgpix_webp_write(rgba, PNG_SIDE, PNG_SIDE, &out) != IMGPIX_E_MEMORY || out.len != 3 || memcmp(out.at, "abc", 3) != 0
                || held != 1)
                wrong++;
            fail_after = -1;
            imgpix_bytes_free(&out);
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there "
                 "was none, what was there before was all that was there, and nothing of the work was held", calls, starved[i].what);
        check(fine && wrong == 0 && calls >= 3, said);
    }

#if !defined(_WIN32)
    /* A file, named by its ending. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200];
        imgpix_pixels back;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            coloured(rgba, pixels, 300, 20, 0);
            how.format = IMGPIX_IMAGE_UNKNOWN;
            snprintf(file, sizeof file, "%s/a.WebP", dir);
            code = imgpix_pixels_write(file, rgba, PNG_SIDE, PNG_SIDE, &how);
            imgpix_set_allocator(NULL);
            fine = code == IMGPIX_OK && imgpix_pixels_file(file, IMGPIX_PIXELS_MOST, &back) == IMGPIX_OK;
            if (fine) {
                fine = back.format == IMGPIX_IMAGE_WEBP && back.width == PNG_SIDE && back.height == PNG_SIDE
                    && memcmp(back.rgba, rgba, pixels * 4) == 0;
                imgpix_pixels_free(&back);
            }
            imgpix_set_allocator(&sized);
            check(fine && things_in(dir) == 1, "with no kind named, a path that ends as a WebP does is written as one, and reads back as the picture");
            remove(file);
            check(rmdir(dir) == 0, "and the directory, with that taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- a table of colours ----------------------------------------------------- */

/* Numbers that are the same wherever this is run, and the same that
 * t/75-gif-write.t draws from the same beginning. */
static uint32_t palette_state;

static uint32_t palette_number(uint32_t under)
{
    palette_state = palette_state * UINT32_C(1664525) + UINT32_C(1013904223);
    return (palette_state >> 16) % under;
}

/* Pixels in no order: each of red, green and blue under spread, and solid,
 * unless clear is not 0, when one pixel in clear is not solid at all. */
static void palette_noise(uint8_t *rgba, size_t pixels, uint32_t begin, uint32_t spread, uint32_t clear)
{
    size_t i;

    palette_state = begin;
    for (i = 0; i < pixels; i++) {
        rgba[4 * i]     = (uint8_t)palette_number(spread);
        rgba[4 * i + 1] = (uint8_t)palette_number(spread);
        rgba[4 * i + 2] = (uint8_t)palette_number(spread);
        rgba[4 * i + 3] = 255;
        if (clear && palette_number(clear) == 0)
            rgba[4 * i + 3] = 0;
    }
}

/* What is wrong with the table made for a picture, worked out from the
 * pixels and the table and from nothing the engine keeps. 0 when nothing
 * is: the colours were counted right, by a bit for each of the sixteen
 * million there are, which is what seen has room for. The table has an
 * entry for clear where a pixel is clear, and noughts past its last entry.
 * Where the colours were few enough, each pixel has the entry that is its
 * own colour, no two entries are alike, and the entries are in the order
 * their colours are first met. Where they were cut, no pixel has an entry
 * that is further from it than another, or as far as one with a lower
 * number: every entry is tried for every pixel, which is not how the engine
 * finds it. */
static int palette_held(const imgpix_palette *p, const uint8_t *rgba, size_t pixels, uint8_t *seen)
{
    size_t i, colours = 0;
    unsigned n, k, own, next, clear = 0;
    uint32_t colour, far, best;
    int off[3];

    memset(seen, 0, (size_t)1 << 21);
    for (i = 0; i < pixels; i++) {
        if (rgba[4 * i + 3] < 128) {
            clear = 1;
            continue;
        }
        colour = ((uint32_t)rgba[4 * i] << 16) | ((uint32_t)rgba[4 * i + 1] << 8) | rgba[4 * i + 2];
        if (!(seen[colour >> 3] & (1u << (colour & 7)))) {
            seen[colour >> 3] |= (uint8_t)(1u << (colour & 7));
            colours++;
        }
    }
    if (!p->entry || p->pixels != pixels)
        return 1;
    if ((unsigned)p->clear != clear)
        return 2;
    if (p->cut != (colours + clear > 256))
        return 3;
    if (p->entries != (p->cut ? 256 : (unsigned)colours + clear))
        return 4;
    for (n = 3 * p->entries; n < 3 * IMGPIX_PALETTE_MOST; n++)
        if (p->table[n])
            return 5;
    if (clear && (p->table[0] || p->table[1] || p->table[2]))
        return 6;
    if (!p->cut) {
        for (n = clear; n < p->entries; n++)
            for (k = n + 1; k < p->entries; k++)
                if (memcmp(p->table + 3 * n, p->table + 3 * k, 3) == 0)
                    return 7;
        next = clear;
        for (i = 0; i < pixels; i++) {
            own = p->entry[i];
            if (rgba[4 * i + 3] < 128) {
                if (own != 0)
                    return 8;
                continue;
            }
            if (own < clear || own >= p->entries || memcmp(p->table + 3 * own, rgba + 4 * i, 3) != 0)
                return 9;
            if (own > next)
                return 10;
            next += own == next;
        }
        return next == p->entries ? 0 : 11;
    }
    for (i = 0; i < pixels; i++) {
        own = p->entry[i];
        if (rgba[4 * i + 3] < 128) {
            if (own != 0)
                return 12;
            continue;
        }
        if (own < clear)
            return 13;
        for (k = 0; k < 3; k++)
            off[k] = (int)rgba[4 * i + k] - (int)p->table[3 * own + k];
        best = (uint32_t)(off[0] * off[0] + off[1] * off[1] + off[2] * off[2]);
        for (n = clear; n < IMGPIX_PALETTE_MOST; n++) {
            for (k = 0; k < 3; k++)
                off[k] = (int)rgba[4 * i + k] - (int)p->table[3 * n + k];
            far = (uint32_t)(off[0] * off[0] + off[1] * off[1] + off[2] * off[2]);
            if (far < best || (far == best && n < own))
                return 14;
        }
    }
    return 0;
}

static int palette_blank(const imgpix_palette *p)
{
    return p->entry == NULL && p->pixels == 0 && p->entries == 0 && p->clear == 0 && p->cut == 0
        && others(p->table, sizeof p->table, 0) == 0;
}

#define PALETTE_PIXELS 100000

static void palette_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_palette p, again;
    imgpix_pixels drawn;
    FILE *list;
    uint8_t *rgba, *seen;
    size_t i;
    unsigned n;
    int code, wrong, fine, calls, room, pictures = 0, cut = 0, few = 0, set;
    char line[512], name[96], verdict[16], path[200], said[260];

    rgba = (uint8_t *)malloc((size_t)PALETTE_PIXELS * 4);
    seen = (uint8_t *)malloc((size_t)1 << 21);
    if (!rgba || !seen) {
        check(0, "memory for the pictures these checks count the colours of");
        free(rgba);
        free(seen);
        return;
    }
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* What is refused, and that nothing is asked for and nothing is left. */
    memset(&p, 0x5A, sizeof p);
    fine  = imgpix_palette_make(NULL, 2, 1, &p) == IMGPIX_E_ARGUMENT && palette_blank(&p);
    memset(&p, 0x5A, sizeof p);
    fine &= imgpix_palette_make(two, 0, 1, &p) == IMGPIX_E_ARGUMENT && palette_blank(&p);
    memset(&p, 0x5A, sizeof p);
    fine &= imgpix_palette_make(two, 2, 0, &p) == IMGPIX_E_ARGUMENT && palette_blank(&p);
    fine &= imgpix_palette_make(two, 2, 1, NULL) == IMGPIX_E_ARGUMENT;
    check(fine && asked == 0, "a NULL and a side of nothing are refused, nothing is asked for, and what was to hold the table holds nothing");
    memset(&p, 0x5A, sizeof p);
    fine  = imgpix_palette_make(two, UINT32_C(65536), UINT32_C(65536), &p) == IMGPIX_E_ARGUMENT && palette_blank(&p);
    fine &= imgpix_palette_make(two, UINT32_C(4294967295), UINT32_C(4294967295), &p) == IMGPIX_E_ARGUMENT && palette_blank(&p);
    check(fine && asked == 0, "more pixels than one colour's weight can count are refused from the sides, before a pixel is looked at");

    /* Two pixels, the second half solid: both solid, each with its entry. */
    code = imgpix_palette_make(two, 2, 1, &p);
    fine = code == IMGPIX_OK && p.entries == 2 && !p.clear && !p.cut && p.pixels == 2 && p.entry[0] == 0 && p.entry[1] == 1
        && memcmp(p.table, "\x10\x20\x30\x40\x50\x60", 6) == 0 && others(p.table + 6, sizeof p.table - 6, 0) == 0;
    check(fine, "two pixels of two colours have a table of the two, in the order they are met, and noughts after them");
    imgpix_palette_free(&p);
    check(palette_blank(&p) && held == 0, "given back, it holds nothing");
    imgpix_palette_free(&p);
    imgpix_palette_free(NULL);
    check(palette_blank(&p) && held == 0, "and giving it back again, or giving back nothing, does nothing");

    /* Every number of colours a table holds, with nothing clear and with
     * one pixel clear, and one colour more than it holds. */
    wrong = 0;
    for (n = 1; n <= 257; n++) {
        coloured(rgba, 600, n, 0, 0);
        code = imgpix_palette_make(rgba, 600, 1, &p);
        if (code != IMGPIX_OK || palette_held(&p, rgba, 600, seen) != 0 || p.cut != (n > 256) || p.entries != (n > 256 ? 256 : n))
            wrong++;
        imgpix_palette_free(&p);
        rgba[4 * 599 + 3] = 127;
        code = imgpix_palette_make(rgba, 600, 1, &p);
        if (code != IMGPIX_OK || palette_held(&p, rgba, 600, seen) != 0 || !p.clear || p.cut != (n > 255) || p.entry[599] != 0)
            wrong++;
        imgpix_palette_free(&p);
    }
    check(wrong == 0, "pictures of 1 to 257 colours, with no pixel clear and with one: to 256 colours, clear counted as one, each has an entry "
                      "of its own in the order they are met, and past that they are cut");
    coloured(rgba, 600, 5, 0, 0);
    for (i = 0; i < 600; i++)
        rgba[4 * i + 3] = (uint8_t)(i % 128);
    code = imgpix_palette_make(rgba, 30, 20, &p);
    check(code == IMGPIX_OK && p.entries == 1 && p.clear && !p.cut && others(p.entry, 600, 0) == 0 && others(p.table, sizeof p.table, 0) == 0,
          "a picture in which every pixel is less than half solid has one entry, which is clear and black");
    imgpix_palette_free(&p);

    /* Colours in no order, more than a table holds, in many shapes. */
    wrong = 0;
    for (set = 0; set < 12; set++) {
        static const struct {
            uint32_t pixels, spread, clear;
        } made[12] = { { 400, 256, 0 },  { 400, 256, 7 },   { 2000, 256, 0 }, { 2000, 16, 0 },  { 2000, 12, 3 },   { 5000, 256, 50 },
                       { 5000, 40, 0 },  { 20000, 256, 0 }, { 20000, 9, 0 },  { 20000, 64, 2 }, { 100000, 256, 0 }, { 100000, 256, 1000 } };

        palette_noise(rgba, made[set].pixels, 100 + (uint32_t)set, made[set].spread, made[set].clear);
        code = imgpix_palette_make(rgba, made[set].pixels / 100, 100, &p);
        if (code != IMGPIX_OK || !p.cut || palette_held(&p, rgba, made[set].pixels, seen) != 0) {
            if (!wrong) {
                snprintf(said, sizeof said, "the colours of picture %d in no order are cut to a table that holds (%d)", set,
                         code == IMGPIX_OK ? palette_held(&p, rgba, made[set].pixels, seen) : -code);
                check(0, said);
            }
            wrong++;
        }
        imgpix_palette_free(&p);
    }
    check(wrong == 0, "twelve pictures of 400 to 100,000 pixels in no order, each of many more colours than a table holds, some with clear pixels, are each cut to "
                      "256 entries, and no pixel of any has an entry that is further from it than another, or as far as one with a lower number");

    /* 65,536 colours, each on one pixel: the places they are counted in
     * are doubled seven times. */
    for (i = 0; i < 65536; i++) {
        rgba[4 * i]     = (uint8_t)i;
        rgba[4 * i + 1] = (uint8_t)(i >> 8);
        rgba[4 * i + 2] = (uint8_t)(i * 7);
        rgba[4 * i + 3] = 255;
    }
    asked = 0;
    code  = imgpix_palette_make(rgba, 256, 256, &p);
    check(code == IMGPIX_OK && p.cut && palette_held(&p, rgba, 65536, seen) == 0 && asked >= 11,
          "65,536 colours, each on one pixel, are counted in room that is doubled as they come, and cut");
    imgpix_palette_free(&p);

    /* What is counted is pixels and not colours. */
    palette_noise(rgba, 3000, 5, 256, 0);
    for (i = 0; i < 3000; i += 2) {
        rgba[4 * i]     = 100;
        rgba[4 * i + 1] = 150;
        rgba[4 * i + 2] = 200;
    }
    code = imgpix_palette_make(rgba, 60, 50, &p);
    fine = code == IMGPIX_OK && p.cut && palette_held(&p, rgba, 3000, seen) == 0;
    for (n = 0, wrong = 0; fine && n < 256; n++)
        wrong += memcmp(p.table + 3 * n, "\x64\x96\xC8", 3) == 0;
    check(fine && wrong == 1 && memcmp(p.table + 3 * p.entry[0], "\x64\x96\xC8", 3) == 0,
          "a colour on half the pixels of a picture of 1,500 others has an entry that is that colour, and no other entry is");
    imgpix_palette_free(&p);

    /* Every picture of both lists that is drawn. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &drawn);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = imgpix_palette_make(drawn.rgba, drawn.width, drawn.height, &p);
            room = code == IMGPIX_OK ? palette_held(&p, drawn.rgba, (size_t)drawn.width * drawn.height, seen) : -code;
            if (room) {
                if (!wrong) {
                    snprintf(said, sizeof said, "the table made for %s holds (%d)", path, room);
                    check(0, said);
                }
                wrong++;
            }
            cut += code == IMGPIX_OK && p.cut;
            few += code == IMGPIX_OK && !p.cut;
            pictures++;
            imgpix_palette_free(&p);
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&drawn);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds each have a table that holds: %d of 256 colours or fewer, each colour with its own entry, "
             "and %d cut, with every pixel at its nearest entry", pictures, few, cut);
    check(wrong == 0 && pictures >= 380 && few >= 200 && cut >= 150, said);

    /* The same pixels are the same table, in memory that comes full of a
     * pattern. */
    palette_noise(rgba, 5000, 9, 256, 11);
    fine = imgpix_palette_make(rgba, 100, 50, &p) == IMGPIX_OK && imgpix_palette_make(rgba, 100, 50, &again) == IMGPIX_OK
        && p.entries == again.entries && p.clear == again.clear && p.cut == again.cut
        && memcmp(p.table, again.table, sizeof p.table) == 0 && memcmp(p.entry, again.entry, 5000) == 0;
    check(fine, "the same pixels are cut to the same table and the same entries each time");
    imgpix_palette_free(&p);
    imgpix_palette_free(&again);

    /* Memory that runs out at every asking in turn: where the colours are
     * few, where they are cut, and where the room they are counted in has
     * to grow. */
    for (set = 0; set < 3; set++) {
        static const char *const what[3] = { "of few colours", "whose colours are cut", "of 5,000 colours, counted in room that grows" };

        if (set == 0)
            coloured(rgba, 5000, 40, 0, 0);
        else
            palette_noise(rgba, set == 1 ? 400 : 5000, 77, 256, 9);
        n     = set == 1 ? 4 : 50;
        asked = 0;
        fine  = imgpix_palette_make(rgba, 100, n, &p) == IMGPIX_OK;
        calls = asked;
        imgpix_palette_free(&p);
        wrong = 0;
        for (room = 0; fine && room < calls; room++) {
            fail_after = room;
            memset(&p, 0x5A, sizeof p);
            if (imgpix_palette_make(rgba, 100, n, &p) != IMGPIX_E_MEMORY || !palette_blank(&p) || held != 0)
                wrong++;
            fail_after = -1;
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there was "
                 "none, and nothing was left held", calls, what[set]);
        check(fine && wrong == 0 && calls >= (set == 0 ? 3 : set == 1 ? 4 : 6), said);
    }

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(seen);
    free(rgba);
}

/* ---- a GIF written --------------------------------------------------------- */

/* What a reader finds in a written GIF: the bits of its table and where the
 * table is, whether a clear colour is named, the bits its codes begin at
 * less one, how often the code that clears was met, how many blocks its
 * picture is in and how long the last is, and the entry of every pixel,
 * which is this harness's own memory and is given back by free. */
typedef struct {
    const uint8_t *table;
    uint8_t       *entries;
    size_t         blocks, last;
    int            bits, clear, least, clears;
} gif_found;

static int gif_code(const uint8_t *data, size_t len, size_t *from, uint32_t *bits, int *count, int size)
{
    int code;

    while (*count < size) {
        if (*from >= len)
            return -1;
        *bits  |= (uint32_t)data[(*from)++] << *count;
        *count += 8;
    }
    code    = (int)(*bits & ((UINT32_C(1) << size) - 1));
    *bits >>= size;
    *count -= size;
    return code;
}

/* A written GIF read from its first byte to its last, as a reader reads it
 * that holds a writer to the rules, and not as src/gif.c reads it, which
 * forgives. 0 when everything is as the rules write it: the header, with
 * eight bits said of a colour, the table in no order, entry 0 behind the
 * picture and nothing said of a pixel's shape. One table. Nothing before
 * the picture but the block that names entry 0 clear, which asks for no
 * wait and nothing after. The picture at the corner, as large as the
 * screen, with no table of its own and its rows in order. Codes that begin
 * one bit longer than the table needs and at no fewer than three. Blocks
 * that are full but for the last, and an empty one after them. The code
 * that clears first, and again where a reader is about to give the number
 * 4,095, and nowhere else. The code that ends straight after the last
 * pixel, in the bits a reader has come to, with noughts after it to the
 * end of its byte and no byte more. */
static int gif_walked(const uint8_t *gif, size_t len, uint32_t width, uint32_t height, gif_found *f)
{
    static const uint8_t names_clear[8] = { 0x21, 0xF9, 4, 1, 0, 0, 0, 0 };
    uint16_t before[4096];
    uint8_t last[4096], pending[4097], *data;
    size_t at = 13, pixels = (size_t)width * height, have = 0, data_len = 0, from = 0, n, depth;
    uint32_t bits = 0;
    unsigned clear, end, next;
    int count = 0, size, code, taken, old = -1, first = 0, full = 0, wrong = 0;

    memset(f, 0, sizeof *f);
    if (len < 13 || memcmp(gif, "GIF89a", 6) != 0)
        return 1;
    if (low_two(gif + 6) != width || low_two(gif + 8) != height)
        return 2;
    if ((gif[10] & 0xF8) != 0xF0 || gif[11] || gif[12])
        return 3;
    f->bits = (gif[10] & 7) + 1;
    if (len < at + ((size_t)3 << f->bits) + 1)
        return 4;
    f->table = gif + at;
    at += (size_t)3 << f->bits;
    if (gif[at] == 0x21) {
        if (len < at + 8 || memcmp(gif + at, names_clear, 8) != 0)
            return 5;
        f->clear = 1;
        at += 8;
    }
    if (len < at + 12 || gif[at] != 0x2C)
        return 6;
    if (low_two(gif + at + 1) || low_two(gif + at + 3) || low_two(gif + at + 5) != width || low_two(gif + at + 7) != height || gif[at + 9])
        return 7;
    f->least = gif[at + 10];
    if (f->least != (f->bits < 2 ? 2 : f->bits))
        return 8;
    at += 11;

    data       = (uint8_t *)malloc(len);
    f->entries = (uint8_t *)malloc(pixels);
    if (!data || !f->entries) {
        free(data);
        free(f->entries);
        f->entries = NULL;
        return 99;
    }
    while (!wrong && at < len && gif[at]) {
        n = gif[at];
        if (len - at < n + 1)
            wrong = 9;
        else if (f->blocks && f->last != 255)
            wrong = 10;
        else {
            memcpy(data + data_len, gif + at + 1, n);
            data_len += n;
            f->last   = n;
            f->blocks++;
            at += n + 1;
        }
    }
    if (!wrong && !f->blocks)
        wrong = 11;
    if (!wrong && (len - at != 2 || gif[at] != 0 || gif[at + 1] != ';'))
        wrong = 12;

    clear = 1u << f->least;
    end   = clear + 1;
    next  = clear + 2;
    size  = f->least + 1;
    if (!wrong && gif_code(data, data_len, &from, &bits, &count, size) != (int)clear)
        wrong = 13;
    f->clears = 1;
    while (!wrong && have < pixels) {
        code = gif_code(data, data_len, &from, &bits, &count, size);
        if (code < 0) {
            wrong = 14;
        } else if (code == (int)clear) {
            if (!full)
                wrong = 15;
            f->clears++;
            next = clear + 2;
            size = f->least + 1;
            old  = -1;
            full = 0;
        } else if (full) {
            wrong = 16;
        } else if (code == (int)end) {
            wrong = 17;
        } else {
            taken = code;
            depth = 0;
            if (code >= (int)clear && (old < 0 || code > (int)next)) {
                wrong = 18;
                break;
            }
            if (code == (int)next) {
                pending[depth++] = (uint8_t)first;
                code = old;
            }
            while (code >= (int)clear) {
                pending[depth++] = last[code];
                code = before[code];
            }
            first = code;
            pending[depth++] = (uint8_t)code;
            if (have + depth > pixels) {
                wrong = 19;
                break;
            }
            while (depth)
                f->entries[have++] = pending[--depth];
            if (old >= 0) {
                before[next] = (uint16_t)old;
                last[next]   = (uint8_t)first;
                next++;
                if (next == (1u << size) && size < 12)
                    size++;
            }
            old  = taken;
            full = next == 4095 && have < pixels;
        }
    }
    if (!wrong && gif_code(data, data_len, &from, &bits, &count, size) != (int)end)
        wrong = 20;
    if (!wrong && bits)
        wrong = 21;
    if (!wrong && from != data_len)
        wrong = 22;
    free(data);
    if (wrong) {
        free(f->entries);
        f->entries = NULL;
    }
    return wrong;
}

/* One picture written as a GIF under the allocator that watches, walked,
 * held to the table the engine makes for the same pixels when it is asked
 * for that alone, and read back by src/gif.c, all three with the C
 * library's memory. 0 when the file is as the rules write it, its table is
 * that table with black after it to the fewest entries that hold it, a
 * clear colour is named when a pixel is clear and not otherwise, every
 * pixel has the entry it was given, src/gif.c draws what the table and the
 * entries say, and, where the colours were few enough, that is the picture
 * itself with nothing changed but that a pixel under half solid is clear
 * and every other wholly solid. shown is what was found, less the entries. */
static int gif_round(const imgpix_allocator *watching, const uint8_t *rgba, uint32_t width, uint32_t height, gif_found *shown,
                     unsigned long *written)
{
    imgpix_bytes out;
    imgpix_palette p;
    imgpix_pixels back;
    gif_found f;
    const uint8_t *is, *was;
    size_t pixels = (size_t)width * height, i;
    unsigned size;
    int wrong, cut = 0;

    memset(&f, 0, sizeof f);
    if (shown)
        *shown = f;
    imgpix_bytes_begin(&out);
    if (imgpix_gif_write(rgba, width, height, &out) != IMGPIX_OK) {
        imgpix_bytes_free(&out);
        return 100;
    }
    wrong = gif_walked(out.at, out.len, width, height, &f);
    imgpix_set_allocator(NULL);
    if (!wrong) {
        if (imgpix_palette_make(rgba, width, height, &p) != IMGPIX_OK) {
            wrong = 30;
        } else {
            size = 1u << f.bits;
            cut  = p.cut;
            if (size < p.entries || (size > 2 && size / 2 >= p.entries))
                wrong = 31;
            else if (memcmp(f.table, p.table, 3 * (size_t)size) != 0)
                wrong = 32;
            else if (f.clear != p.clear)
                wrong = 33;
            else if (memcmp(f.entries, p.entry, pixels) != 0)
                wrong = 34;
            imgpix_palette_free(&p);
        }
    }
    if (!wrong) {
        if (imgpix_pixels_decode(out.at, out.len, IMGPIX_PIXELS_MOST, &back) != IMGPIX_OK) {
            wrong = 35;
        } else {
            if (back.format != IMGPIX_IMAGE_GIF || back.width != width || back.height != height)
                wrong = 36;
            for (i = 0; !wrong && i < pixels; i++) {
                is  = back.rgba + 4 * i;
                was = rgba + 4 * i;
                if (f.clear && f.entries[i] == 0) {
                    if (is[0] || is[1] || is[2] || is[3] || was[3] >= 128)
                        wrong = 37;
                } else if (memcmp(is, f.table + 3 * (size_t)f.entries[i], 3) != 0 || is[3] != 255 || was[3] < 128) {
                    wrong = 38;
                } else if (!cut && memcmp(is, was, 3) != 0) {
                    wrong = 39;
                }
            }
            imgpix_pixels_free(&back);
        }
    }
    imgpix_set_allocator(watching);
    if (written)
        *written += (unsigned long)out.len;
    imgpix_bytes_free(&out);
    free(f.entries);
    f.entries = NULL;
    f.table   = NULL;
    if (shown)
        *shown = f;
    return wrong;
}

/* A row of pixels of so many colours in no order, the first of them each
 * colour once, so that a picture cut short anywhere after has every one. */
static void gif_row(uint8_t *rgba, size_t pixels, uint32_t begin, uint32_t colours)
{
    size_t i;
    uint32_t c;

    palette_state = begin;
    for (i = 0; i < pixels; i++) {
        c = i < colours ? (uint32_t)i : palette_number(colours);
        rgba[4 * i]     = (uint8_t)(c * 7 + 3);
        rgba[4 * i + 1] = (uint8_t)(255 - c);
        rgba[4 * i + 2] = (uint8_t)(c * 13);
        rgba[4 * i + 3] = 255;
    }
}

#if !defined(_WIN32)
static int file_is(const char *path, const uint8_t *bytes, size_t len);
#endif

static void gif_write_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    /* The bytes of three pictures, each by the sum of them. The sums were
     * taken of files that t/75-gif-write.t holds, byte for byte, to a
     * second making in Perl from the words of the rules. A compiler or a
     * machine that packs or cuts another way gives other sums. */
    static const struct {
        const char *what;
        uint32_t begin, spread, clear, sum;
        size_t len;
    } pinned[3] = {
        { "1,200 pixels in no order, cut", 7, 256, 0, UINT32_C(0xE57DE3F1), 2310 },
        { "1,200 pixels in no order with clear ones among them, cut", 8, 256, 4, UINT32_C(0xBC5A3245), 2102 },
        { "1,200 pixels of 64 colours with clear ones among them", 9, 4, 10, UINT32_C(0xD4DD1586), 1691 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how;
    imgpix_bytes out, other;
    imgpix_pixels p;
    gif_found f;
    FILE *list;
    uint8_t *rgba;
    unsigned long written = 0, read = 0;
    size_t i, len, low, high, mid;
    unsigned n;
    int code, wrong, fine, pictures = 0, calls, room, set, most, filled;
    char line[512], name[96], verdict[16], path[200], said[300];

    rgba = (uint8_t *)malloc((size_t)PALETTE_PIXELS * 4);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    memset(&how, 0, sizeof how);
    how.format = IMGPIX_IMAGE_GIF;
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn, written as a GIF, walked
     * and read again. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            code = gif_round(&sized, p.rgba, p.width, p.height, &f, &written);
            if (code) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s is written as a GIF that a reader has nothing to say of (%d)", path, code);
                    check(0, said);
                }
                wrong++;
            }
            read += (unsigned long)p.width * p.height * 4;
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "%d pictures of five kinds, %lu bytes of pixels, are each written as a GIF that is as the rules write it, %lu "
             "bytes in all, and are drawn again as their tables and entries say", pictures, read, written);
    check(wrong == 0 && pictures >= 380, said);
    check(held == 0 && unwiped == 0, "and the bytes of every one, and all that was worked in, were wiped before their memory was given back");

    /* Which pixels are clear, and that the block that says so is there
     * when one is and not otherwise. */
    coloured(rgba, 256, 256, 0, 0);
    code = gif_round(&sized, rgba, 16, 16, &f, NULL);
    check(code == 0 && !f.clear && f.bits == 8, "a picture of 256 colours with every pixel solid names no clear colour, and comes back as it went in");
    wrong = 0;
    for (n = 0; n < 256; n++) {
        coloured(rgba, 40, 5, 0, 0);
        rgba[4 * 17 + 3] = (uint8_t)n;
        code = gif_round(&sized, rgba, 8, 5, &f, NULL);
        wrong += code != 0 || f.clear != (n < 128);
    }
    check(wrong == 0, "one pixel in each degree it can be solid: under 128 it is clear and a clear colour is named, and from 128 it is solid and none is");
    wrong = 0;
    for (i = 0; i < 40; i++) {
        coloured(rgba, 40, 7, 0, 0);
        rgba[4 * i + 3] = 0;
        code = gif_round(&sized, rgba, 8, 5, &f, NULL);
        wrong += code != 0 || !f.clear;
    }
    check(wrong == 0, "and so it is wherever in the picture the clear pixel is");

    /* How large the table is, and at how many bits the codes begin. */
    wrong = 0;
    for (n = 1; n <= 256; n++) {
        coloured(rgba, 600, n, 0, 0);
        code = gif_round(&sized, rgba, 300, 2, &f, NULL);
        most = 1;
        while ((1u << most) < n)
            most++;
        wrong += code != 0 || f.bits != most || f.least != (most < 2 ? 2 : most);
        if (n < 256) {
            rgba[4 * 599 + 3] = 0;
            code = gif_round(&sized, rgba, 300, 2, &f, NULL);
            most = 1;
            while ((1u << most) < n + 1)
                most++;
            wrong += code != 0 || f.bits != most || !f.clear;
        }
    }
    check(wrong == 0, "pictures of 1 to 256 colours, and of 1 to 255 with a clear pixel: the table of each has the fewest entries of 2, 4, 8 and so "
                      "on that hold it, black past its last colour, and codes begin one bit longer than it needs and never at fewer than three");

    /* The packing. Strings as long as there can be, and a list of codes
     * that fills many times. */
    coloured(rgba, PALETTE_PIXELS, 1, 0, 0);
    asked = 0;
    code  = gif_round(&sized, rgba, 400, 250, &f, NULL);
    check(code == 0 && f.clears == 1 && f.blocks == 2, "a picture of one colour and 100,000 pixels packs to two blocks, and its list of codes is never full");
    gif_row(rgba, PALETTE_PIXELS, 21, 256);
    code = gif_round(&sized, rgba, 400, 250, &f, NULL);
    snprintf(said, sizeof said, "one of 256 colours in no order fills its list of codes %d times, and each time the code that clears is where a "
             "reader looks for it", f.clears - 1);
    check(code == 0 && f.clears >= 15, said);
    gif_row(rgba, PALETTE_PIXELS, 22, 2);
    code = gif_round(&sized, rgba, 400, 250, &f, NULL);
    check(code == 0 && f.clears >= 2 && f.least == 2, "and one of two colours in no order, whose codes run from 3 bits to 12, fills it too");
    for (i = 0; i < PALETTE_PIXELS; i++)
        memcpy(rgba + 4 * i, i % 2 ? "\xFF\xFF\xFF\xFF" : "\x00\x00\x00\xFF", 4);
    code = gif_round(&sized, rgba, 400, 250, &f, NULL);
    check(code == 0, "a picture of black and white in turn comes back as it went in");

    /* Where a picture ends decides how its last codes are written. Every
     * length from one pixel up, for tables of four sizes: each ends at
     * another place among the codes, and each must end as a reader takes
     * it. Then the lengths either side of the place where the list of
     * codes first fills, which is found by halving. */
    for (set = 0; set < 4; set++) {
        static const uint32_t colours[4] = { 2, 4, 16, 256 };
        static const size_t swept[4] = { 1500, 1500, 1500, 2600 };

        gif_row(rgba, 65535, 30 + (uint32_t)set, colours[set]);
        wrong  = 0;
        filled = 0;
        for (len = 1; len <= swept[set]; len++)
            wrong += gif_round(&sized, rgba, (uint32_t)len, 1, &f, NULL) != 0;
        low  = 1;
        high = 65535;
        code = gif_round(&sized, rgba, 65535, 1, &f, NULL);
        fine = code == 0 && f.clears >= 2;
        while (fine && high - low > 1) {
            mid = low + (high - low) / 2;
            if (gif_round(&sized, rgba, (uint32_t)mid, 1, &f, NULL) != 0)
                wrong++;
            if (f.clears >= 2)
                high = mid;
            else
                low = mid;
        }
        for (len = high > 6 ? high - 6 : 1; fine && len <= high + 6 && len <= 65535; len++) {
            wrong  += gif_round(&sized, rgba, (uint32_t)len, 1, &f, NULL) != 0;
            filled += f.clears == 2;
        }
        snprintf(said, sizeof said, "rows of %u colours of every length from 1 pixel to %lu, and of the lengths either side of %lu, the first at "
                 "which the list of codes fills on the last pixel, each end as a reader takes them", (unsigned)colours[set],
                 (unsigned long)swept[set], (unsigned long)high);
        check(fine && wrong == 0 && filled == 7, said);
    }

    /* The longest sides. */
    coloured(rgba, 65535, 300, 0, 0);
    code = gif_round(&sized, rgba, 65535, 1, &f, NULL);
    fine = code == 0;
    code = gif_round(&sized, rgba, 1, 65535, &f, NULL);
    check(fine && code == 0, "a row of 65,535 pixels and a column of 65,535, the longest sides a GIF can say, are each written and read");

    /* What is refused, and that nothing is put and nothing asked for when
     * it is. two is all the pixels there are: a picture that is refused for
     * its sides has none of them looked at. */
    imgpix_bytes_begin(&out);
    fine  = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
    len   = out.len;
    asked = 0;
    fine &= imgpix_gif_write(NULL, 2, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_gif_write(two, 2, 1, NULL) == IMGPIX_E_ARGUMENT
         && imgpix_gif_write(two, 0, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_gif_write(two, 2, 0, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "a NULL and a side of nothing are refused, and nothing is put");
    fine = imgpix_gif_write(two, UINT32_C(65536), 1, &out) == IMGPIX_E_ARGUMENT && imgpix_gif_write(two, 1, UINT32_C(65536), &out) == IMGPIX_E_ARGUMENT
        && imgpix_gif_write(two, UINT32_C(65536), UINT32_C(65536), &out) == IMGPIX_E_ARGUMENT
        && imgpix_gif_write(two, UINT32_C(4294967295), UINT32_C(4294967295), &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0 && memcmp(out.at, "abc", 3) == 0,
          "a side of 65,536, which is one longer than a GIF can say, is refused before a pixel is looked at or any memory asked for");
    fine = imgpix_pixels_encode(two, UINT32_C(65536), 1, &how, &out) == IMGPIX_E_ARGUMENT && out.len == len && asked == 0;
    check(fine, "and so it is when it is asked for by its kind");

    /* Written after what was there, and the same bytes each time. */
    palette_noise(rgba, 1200, 3, 256, 5);
    memset(&f, 0, sizeof f);
    fine = imgpix_gif_write(rgba, 40, 30, &out) == IMGPIX_OK && out.len > len && memcmp(out.at, "abc", 3) == 0
        && gif_walked(out.at + len, out.len - len, 40, 30, &f) == 0 && f.clear && f.bits == 8;
    free(f.entries);
    check(fine, "a GIF is added after what the bytes held, which is as it was");
    imgpix_bytes_begin(&other);
    fine = imgpix_pixels_encode(rgba, 40, 30, &how, &other) == IMGPIX_OK && other.len == out.len - len
        && memcmp(other.at, out.at + len, other.len) == 0;
    check(fine, "asked for by its kind, the same picture is the same bytes");
    imgpix_bytes_free(&other);
    i = out.len;
    how.quality = 85;
    fine = imgpix_pixels_encode(rgba, 40, 30, &how, &out) == IMGPIX_E_ARGUMENT;
    how.quality     = 0;
    how.colour_full = 1;
    fine &= imgpix_pixels_encode(rgba, 40, 30, &how, &out) == IMGPIX_E_ARGUMENT;
    how.colour_full = 0;
    how.over_given  = 1;
    fine &= imgpix_pixels_encode(rgba, 40, 30, &how, &out) == IMGPIX_E_ARGUMENT;
    how.over_given = 0;
    check(fine && out.len == i, "a GIF has no use for a quality, for colour stored whole or for a colour to lay pixels on, and each is refused");
    imgpix_bytes_free(&out);

    /* The very bytes, on every machine. */
    for (set = 0; set < 3; set++) {
        palette_noise(rgba, 1200, pinned[set].begin, pinned[set].spread, pinned[set].clear);
        imgpix_bytes_begin(&out);
        code = imgpix_gif_write(rgba, 40, 30, &out);
        snprintf(said, sizeof said, "%s: %lu bytes whose sum is %08lx, which are the bytes a second making from the rules gave", pinned[set].what,
                 (unsigned long)out.len, (unsigned long)(code == IMGPIX_OK ? imgpix_crc32(0, out.at, out.len) : 0));
        check(code == IMGPIX_OK && out.len == pinned[set].len && imgpix_crc32(0, out.at, out.len) == pinned[set].sum, said);
        imgpix_bytes_free(&out);
    }

    /* Memory that runs out at every asking in turn, where the colours are
     * few and where they are cut. */
    for (set = 0; set < 2; set++) {
        if (set)
            palette_noise(rgba, 5000, 55, 256, 6);
        else
            coloured(rgba, 5000, 40, 0, 0);
        /* The bytes grow as they are written, so each try begins with
         * bytes as they were for the count: three, in their first room. */
        imgpix_bytes_begin(&other);
        fine  = imgpix_bytes_put(&other, (const uint8_t *)"abc", 3) == IMGPIX_OK;
        asked = 0;
        fine &= imgpix_gif_write(rgba, 100, 50, &other) == IMGPIX_OK;
        calls = asked;
        imgpix_bytes_free(&other);
        wrong = 0;
        for (room = 0; fine && room < calls; room++) {
            imgpix_bytes_begin(&out);
            fine = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
            len  = out.len;
            fail_after = room;
            if (imgpix_gif_write(rgba, 100, 50, &out) != IMGPIX_E_MEMORY || out.len != len || memcmp(out.at, "abc", 3) != 0 || held != 1)
                wrong++;
            fail_after = -1;
            imgpix_bytes_free(&out);
        }
        snprintf(said, sizeof said, "memory ran out at each of the %d askings of a picture %s in turn: each time the answer was that there "
                 "was none, and what was there before was all that was there", calls, set ? "whose colours are cut" : "of few colours");
        check(fine && wrong == 0 && calls >= 5, said);
    }

#if !defined(_WIN32)
    /* A file, named by its ending. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200];

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            coloured(rgba, 1200, 300, 0, 0);
            imgpix_bytes_begin(&out);
            fine = imgpix_gif_write(rgba, 40, 30, &out) == IMGPIX_OK;
            how.format = IMGPIX_IMAGE_UNKNOWN;
            snprintf(file, sizeof file, "%s/a.GIF", dir);
            code = imgpix_pixels_write(file, rgba, 40, 30, &how);
            check(fine && code == IMGPIX_OK && things_in(dir) == 1 && file_is(file, out.at, out.len),
                  "with no kind named, a path that ends as a GIF does is written as one, in the bytes the writer gives");
            imgpix_bytes_free(&out);
            remove(file);
            check(rmdir(dir) == 0, "and the directory, with that taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- what stops a writer part way -------------------------------------------- */

/* One writing with memory that runs out at each of its askings in turn, the
 * bytes holding so many of the bytes of put_byte first. 0 when each time the
 * answer was that there was no memory and what was there before was all that
 * was there, and when the writing with memory for all of it went well. With
 * it, how many askings a whole writing made. Bytes grow by doubling from
 * 256, so the place in a file at which room runs out turns on how much was
 * there before it: with every start from 0 to 255, or to 511 for a file
 * whose head is longer, each putting of a writer is in its turn the one that
 * finds no room. */
typedef int (*starved_writer)(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out);

static int starved_png(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out)
{
    (void)with;
    return imgpix_png_write(rgba, width, height, out);
}

static int starved_jpeg(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out)
{
    return imgpix_jpeg_write(rgba, width, height, (const imgpix_how *)with, out);
}

static int starved_deflate(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out)
{
    (void)height;
    (void)with;
    return imgpix_deflate(rgba, width, out, NULL);
}

static int starved_from(starved_writer writer, const uint8_t *rgba, uint32_t width, uint32_t height, const void *with,
                        size_t start, uint8_t *scratch, int *askings)
{
    imgpix_bytes out;
    int calls, room, wrong = 0;

    imgpix_bytes_begin(&out);
    if (start && put_next(&out, scratch, start) != IMGPIX_OK)
        return 1;
    asked = 0;
    if (writer(rgba, width, height, with, &out) != IMGPIX_OK || out.len <= start)
        wrong = 2;
    calls = asked;
    imgpix_bytes_free(&out);
    for (room = 0; !wrong && room < calls; room++) {
        imgpix_bytes_begin(&out);
        if (start && put_next(&out, scratch, start) != IMGPIX_OK)
            wrong = 3;
        fail_after = room;
        /* Bytes that grew before the refusal keep their room, so the bytes
         * may be one block where there were none before. Nothing else is. */
        if (!wrong && (writer(rgba, width, height, with, &out) != IMGPIX_E_MEMORY || !holds(&out, start) || held != (out.at ? 1 : 0)))
            wrong = 4;
        fail_after = -1;
        imgpix_bytes_free(&out);
    }
    *askings += calls;
    return wrong;
}

#if !defined(_WIN32)
#include <fcntl.h>

/* The five things the writing of a file asks of the system, as a test has
 * them: each is the system's own, but that it does what the script says
 * first. */
static struct {
    int taken;          /* how many names are said to be taken before one is made */
    int interrupted;    /* how many puttings are said to be interrupted before one is tried */
    int most;           /* the most bytes one putting takes, and 0 for all it is given */
    int fails_at;       /* which putting fails, counted from 1, and 0 for none */
    int fails_with;     /* what errno it leaves: 0 is nothing taken and nothing said */
    int shut_fails;     /* the shutting is done, and is said to have failed */
    int moved_fails;    /* nothing is moved, and the system is said to have refused */
    int makings, puttings, removals;
} script;

static int scripted_made(const char *name)
{
    script.makings++;
    if (script.taken) {
        script.taken--;
        errno = EEXIST;
        return -1;
    }
    return open(name, O_WRONLY | O_CREAT | O_EXCL, 0666);
}

static long scripted_put(int file, const uint8_t *bytes, size_t len)
{
    if (script.interrupted) {
        script.interrupted--;
        errno = EINTR;
        return -1;
    }
    script.puttings++;
    if (script.fails_at && script.puttings >= script.fails_at) {
        errno = script.fails_with;
        return script.fails_with ? -1 : 0;
    }
    if (script.most && len > (size_t)script.most)
        len = (size_t)script.most;
    return (long)write(file, bytes, len);
}

static int scripted_shut(int file)
{
    int was = close(file);

    if (script.shut_fails) {
        errno = EIO;
        return -1;
    }
    return was;
}

static int scripted_moved(const char *from, const char *to)
{
    if (script.moved_fails) {
        errno = EXDEV;
        return -1;
    }
    return rename(from, to);
}

static void scripted_removed(const char *name)
{
    script.removals++;
    unlink(name);
}
#endif

static void stopped_checks(void)
{
    static const uint8_t two[8]   = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    static const uint8_t first[8] = { 0x10, 0x20, 0x30, 0x80, 0x40, 0x50, 0x60, 0xFF };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_how how;
    imgpix_bytes out;
    imgpix_bits bits;
    uint8_t *rgba, *scratch, *long_in;
    uint32_t drawn = UINT32_C(20261210);
    size_t i, start, len;
    int code, fine, wrong, askings, variant;
    char said[400];

    rgba    = (uint8_t *)malloc(640 * 600 * 4);
    scratch = (uint8_t *)malloc(1024);
    long_in = (uint8_t *)malloc(65535 + 400);
    if (!rgba || !scratch || !long_in) {
        check(0, "memory for the pictures these checks write");
        free(rgba);
        free(scratch);
        free(long_in);
        return;
    }
    memset(&how, 0, sizeof how);
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* ---- what only C can hand a writer ---- */

    imgpix_bytes_begin(&out);
    fine  = imgpix_bytes_put(&out, (const uint8_t *)"abc", 3) == IMGPIX_OK;
    len   = out.len;
    asked = 0;
    fine &= imgpix_png_write(NULL, 2, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_png_write(two, 2, 1, NULL) == IMGPIX_E_ARGUMENT
         && imgpix_png_write(two, 0, 1, &out) == IMGPIX_E_ARGUMENT && imgpix_png_write(two, 2, 0, &out) == IMGPIX_E_ARGUMENT;
    check(fine && out.len == len && asked == 0, "the PNG writer itself, handed a NULL or a side of nothing, refuses it and puts nothing");
    /* A BMP whose file fits when every pixel is solid and does not when one
     * is not. Its first pixel is not solid, so no pixel after the first is
     * looked at, and the two that are there are enough. Where a size is 32
     * bits so many pixels are refused sooner, as no memory. */
    code = imgpix_bmp_write(first, UINT32_C(1200000000), 1, &out);
#if SIZE_MAX <= UINT32_MAX
    check(code == IMGPIX_E_MEMORY && out.len == len && asked == 0, "a BMP of 1,200,000,000 pixels is more than a size of 32 bits counts four bytes of");
#else
    check(code == IMGPIX_E_ARGUMENT && out.len == len && asked == 0,
          "a BMP of 1,200,000,000 across fits a file where every pixel is solid, and with a pixel that is not it is refused, before any memory is asked for");
#endif
    check(imgpix_bmp_write(two, UINT32_C(1200000000), 1, NULL) == IMGPIX_E_ARGUMENT && imgpix_bmp_write(NULL, 2, 1, &out) == IMGPIX_E_ARGUMENT,
          "and the BMP writer itself refuses a NULL");
    check(imgpix_crc32(UINT32_C(77), NULL, 5) == UINT32_C(77) && imgpix_adler32(UINT32_C(78), NULL, 5) == UINT32_C(78),
          "a check that is handed no bytes is what it was");
#if SIZE_MAX <= UINT32_MAX
    /* Where a size is 32 bits, sides a kind may have can be more pixels
     * than a size counts four bytes of. Each is refused as no memory before
     * a pixel is looked at, so the two pixels here are enough. */
    how.format = IMGPIX_IMAGE_JPEG;
    fine = imgpix_png_write(two, 65536, 65536, &out) == IMGPIX_E_MEMORY && imgpix_bmp_write(two, 30000, 40000, &out) == IMGPIX_E_MEMORY
        && imgpix_jpeg_write(two, 65535, 65535, &how, &out) == IMGPIX_E_MEMORY && imgpix_webp_write(two, 16384, 16384, &out) == IMGPIX_E_MEMORY;
    how.format = IMGPIX_IMAGE_UNKNOWN;
    check(fine && out.len == len && asked == 0, "where a size is 32 bits, a picture of more pixels than it counts four bytes of is refused by each writer as no memory");
#endif
    imgpix_bytes_free(&out);

    /* Bits that are waiting when the bytes are full: the byte that holds
     * them needs room, and where there is none nothing is put and they
     * wait still. */
    imgpix_bytes_begin(&out);
    fine = put_next(&out, scratch, 256) == IMGPIX_OK && out.len == out.room;
    imgpix_bits_begin(&bits, &out);
    fine &= imgpix_bits_put(&bits, 5, 3) == IMGPIX_OK && out.len == 256;
    fail_after = 0;
    fine &= imgpix_bits_flush(&bits) == IMGPIX_E_MEMORY && holds(&out, 256);
    fail_after = -1;
    fine &= imgpix_bits_flush(&bits) == IMGPIX_OK && out.len == 257 && out.at[256] == 5;
    check(fine, "bits that wait while the bytes are full are not put where there is no memory for their byte, and are put when there is");
    imgpix_bytes_free(&out);

    /* ---- memory that runs out, at every start ---- */

    /* A PNG with a palette and entries that are not solid, and one in
     * colour: the chunks before the picture are each put in three parts. */
    wrong = askings = 0;
    coloured(rgba, 9 * 7, 40, 9, 0);
    for (start = 0; start < 256 && !wrong; start++)
        wrong = starved_from(starved_png, rgba, 9, 7, NULL, start, scratch, &askings);
    coloured(rgba, 20 * 20, 300, 0, 0);
    for (start = 0; start < 256 && !wrong; start++)
        wrong = starved_from(starved_png, rgba, 20, 20, NULL, start, scratch, &askings);
    snprintf(said, sizeof said, "a PNG begun after each of 256 lengths of bytes, with a palette and in colour, and memory that ran out at each of "
             "%d askings: each time there was no memory, and what was there before was all that was there (%d)", askings, wrong);
    check(wrong == 0 && askings >= 2000, said);

    /* A JPEG in colour halved, in colour whole and in grey. Its head is some
     * 600 bytes in thirty puttings, and its scan is put a few bits at a time. */
    wrong = askings = 0;
    how.format = IMGPIX_IMAGE_JPEG;
    for (i = 0; i < 24 * 24 * 4; i++) {
        drawn   = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
        rgba[i] = (uint8_t)((i & 3) == 3 ? 255 : drawn >> 16);
    }
    for (variant = 0; variant < 3 && !wrong; variant++) {
        how.colour_full = variant == 1;
        if (variant == 2)
            for (i = 0; i < 24 * 24; i++)
                rgba[4 * i + 1] = rgba[4 * i + 2] = rgba[4 * i];
        for (start = 0; start < 512 && !wrong; start++)
            wrong = starved_from(starved_jpeg, rgba, 24, 24, &how, start, scratch, &askings);
    }
    how.colour_full = 0;
    how.format      = IMGPIX_IMAGE_UNKNOWN;
    snprintf(said, sizeof said, "a JPEG begun after each of 512 lengths of bytes, with its colour halved, whole and in grey, and memory that ran "
             "out at each of %d askings: each time there was no memory, and what was there before was all that was there (%d)", askings, wrong);
    check(wrong == 0 && askings >= 6000, said);

    /* A packed stream of two blocks: 65,535 bytes that pack to almost
     * nothing, and then noise, which is stored as it is. The three bits
     * that begin the second block fall where the first one's bits ended,
     * and where those ended with five bits or more of a byte waiting, one
     * of the three fills the byte. So the first bytes differ from one
     * stream to the next, to end the first block at other bits, and each
     * stream is begun after the fifteen lengths of bytes that put the
     * second block's first byte at or about the place where the bytes are
     * full. How long the first block is by itself says where that is. */
    wrong = askings = 0;
    memset(long_in, 0, 65535);
    for (i = 0; i < 400; i++) {
        drawn = drawn * UINT32_C(1664525) + UINT32_C(1013904223);
        long_in[65535 + i] = (uint8_t)(drawn >> 16);
    }
    for (variant = 0; variant < 16 && !wrong; variant++) {
        for (i = 0; i < (size_t)variant; i++)
            long_in[i] = (uint8_t)(i * 37 + 11);
        imgpix_bytes_begin(&out);
        if (imgpix_deflate(long_in, 65535, &out, NULL) != IMGPIX_OK || out.len < 16 || out.len > 240)
            wrong = 9;
        len = out.len;
        imgpix_bytes_free(&out);
        for (start = 254 - len; start < 269 - len && !wrong; start++)
            wrong = starved_from(starved_deflate, long_in, 65535 + 400, 1, NULL, start, scratch, &askings);
    }
    /* And noise alone, which is one stored block, after every length. */
    for (start = 0; start < 256 && !wrong; start++)
        wrong = starved_from(starved_deflate, long_in + 65535, 400, 1, NULL, start, scratch, &askings);
    snprintf(said, sizeof said, "a packed stream of a block that packs and a block that is stored, sixteen of them each begun at fifteen places "
             "about where the bytes are full, and a stored block begun after each of 256 lengths, with memory that ran out at each of %d "
             "askings: each time there was no memory, and what was there before was all that was there (%d)", askings, wrong);
    check(wrong == 0 && askings >= 2500, said);
    check(held == 0 && unwiped == 0 && asked_more == 0, "after all of those nothing is held, and every block that came back had been wiped");

#if !defined(_WIN32)
    /* ---- a system that fails a file part way ---- */
    {
        static const imgpix_filing scripted = { scripted_made, scripted_put, scripted_shut, scripted_moved, scripted_removed };
        const char *base = getenv("TMPDIR");
        imgpix_bytes old, new_file;
        char dir[160], path[200], beside[220];
        int ended, why;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!mkdtemp(dir)) {
            check(0, "a directory to write pictures in");
        } else {
            /* What is at the path before each try, and what a try that
             * goes well leaves there. */
            how.format = IMGPIX_IMAGE_PNG;
            snprintf(path, sizeof path, "%s/kept.png", dir);
            snprintf(beside, sizeof beside, "%s.writing", path);
            coloured(rgba, 20 * 10, 300, 0, 0);
            imgpix_bytes_begin(&old);
            fine = imgpix_pixels_encode(rgba, 20, 10, &how, &old) == IMGPIX_OK && imgpix_pixels_write(path, rgba, 20, 10, &how) == IMGPIX_OK;
            coloured(rgba + 4000, 20 * 10, 7, 0, 0);
            imgpix_bytes_begin(&new_file);
            fine &= imgpix_pixels_encode(rgba + 4000, 20, 10, &how, &new_file) == IMGPIX_OK && new_file.len > 40 && file_is(path, old.at, old.len);
            check(fine, "a picture is at a path, and another is ready to be written over it");
            imgpix_set_filing(&scripted);

            /* A system that takes seven bytes at a time, after saying
             * three times that it was interrupted. */
            memset(&script, 0, sizeof script);
            script.most        = 7;
            script.interrupted = 3;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            snprintf(said, sizeof said, "a system that is interrupted three times and then takes seven bytes at a time is handed the file in %d "
                     "puttings, and all of it is there", script.puttings);
            check(ended == IMGPIX_OK && file_is(path, new_file.at, new_file.len) && things_in(dir) == 1
                  && (size_t)script.puttings == (new_file.len + 6) / 7 && script.removals == 0, said);
            fine = imgpix_pixels_write(path, rgba, 20, 10, &how) == IMGPIX_OK && file_is(path, old.at, old.len);

            /* A putting that fails: the first of all, and the third. */
            memset(&script, 0, sizeof script);
            script.fails_at   = 1;
            script.fails_with = EIO;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(fine && ended == IMGPIX_E_WRITE && why == EIO && file_is(path, old.at, old.len) && things_in(dir) == 1 && script.removals == 1,
                  "where the system will take no byte of it, the file could not be written for the system's reason, the new file is taken "
                  "away and what was at the path is as it was");
            memset(&script, 0, sizeof script);
            script.most       = 7;
            script.fails_at   = 3;
            script.fails_with = ENOSPC;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == ENOSPC && file_is(path, old.at, old.len) && things_in(dir) == 1 && script.removals == 1
                  && script.puttings == 3, "and the same where it takes fourteen bytes and then has no room for more");

            /* Nothing taken and nothing said. */
            memset(&script, 0, sizeof script);
            script.fails_at = 1;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == ENOSPC && file_is(path, old.at, old.len) && things_in(dir) == 1,
                  "a system that takes nothing and gives no reason is a disk with no more room, and is said to be");

            /* The shutting fails, and the moving. */
            memset(&script, 0, sizeof script);
            script.shut_fails = 1;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == EIO && file_is(path, old.at, old.len) && things_in(dir) == 1 && script.removals == 1,
                  "where the file takes every byte and the shutting of it fails, the picture is not moved to the path: what was there stays");
            memset(&script, 0, sizeof script);
            script.moved_fails = 1;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == EXDEV && file_is(path, old.at, old.len) && things_in(dir) == 1 && script.removals == 1,
                  "nor where the system will not move it, and the new file is taken away");
            memset(&script, 0, sizeof script);
            script.shut_fails = 1;
            script.fails_at   = 1;
            script.fails_with = ENOSPC;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == ENOSPC && file_is(path, old.at, old.len) && things_in(dir) == 1,
                  "where the putting and the shutting both fail the reason is the putting's, which came first");

            /* Every name for the new file taken, and all but the last. */
            memset(&script, 0, sizeof script);
            script.taken = 100;
            errno = 0;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            why   = errno;
            check(ended == IMGPIX_E_WRITE && why == EEXIST && script.makings == 100 && script.taken == 0 && script.puttings == 0
                  && file_is(path, old.at, old.len) && things_in(dir) == 1,
                  "where each of the hundred names a new file may have is taken, a hundred are tried and the file could not be written");
            memset(&script, 0, sizeof script);
            script.taken = 99;
            ended = imgpix_pixels_write(path, rgba + 4000, 20, 10, &how);
            check(ended == IMGPIX_OK && script.makings == 100 && file_is(path, new_file.at, new_file.len) && things_in(dir) == 1,
                  "and where ninety-nine are, the hundredth is the one that is made, and the picture is written");

            /* A file of more than a mebibyte goes to the system in pieces
             * of one. The system's own are back first. */
            imgpix_set_filing(NULL);
            how.format = IMGPIX_IMAGE_BMP;
            coloured(rgba, 640 * 600, 300, 0, 0);
            imgpix_bytes_free(&new_file);
            imgpix_bytes_begin(&new_file);
            fine = imgpix_pixels_encode(rgba, 640, 600, &how, &new_file) == IMGPIX_OK && new_file.len > ((size_t)1 << 20)
                && new_file.len < ((size_t)1 << 21);
            memset(&script, 0, sizeof script);
            ended = imgpix_pixels_write(path, rgba, 640, 600, &how);
            check(fine && ended == IMGPIX_OK && script.puttings == 0 && file_is(path, new_file.at, new_file.len) && things_in(dir) == 1,
                  "with the system's own five back, a file of more than a mebibyte is written whole");
            imgpix_set_filing(&scripted);
            memset(&script, 0, sizeof script);
            ended = imgpix_pixels_write(path, rgba, 640, 600, &how);
            imgpix_set_filing(NULL);
            snprintf(said, sizeof said, "and it is handed over in %d puttings, none of more than a mebibyte", script.puttings);
            check(ended == IMGPIX_OK && script.puttings == 2 && file_is(path, new_file.at, new_file.len), said);

            imgpix_bytes_free(&new_file);
            imgpix_bytes_free(&old);
            remove(path);
            remove(beside);
            check(rmdir(dir) == 0, "and the directory, with the picture taken out, is empty");
        }
    }
#endif

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    how.format = IMGPIX_IMAGE_UNKNOWN;
    free(long_in);
    free(scratch);
    free(rgba);
}

/* ---- what no file reaches, and only a call from C does ----------------------- */

#include "imgpix/webp.h"

static int starved_gif(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out)
{
    (void)with;
    return imgpix_gif_write(rgba, width, height, out);
}

/* The four things the reading of a file asks of the system, as a test has
 * them: each is the system's own, but that it does what the script says
 * first. */
static struct {
    int strange_once_open;  /* what was opened is said to be no plain file */
    int interrupted;        /* how many readings are said to be cut short by a signal before one is made */
    int fails_at;           /* which reading fails, counted from 1, and 0 for none */
    int fails_with;         /* what that reading leaves in errno: 0 is nothing said */
    int readings, bad;
} reading_script;

static int scripted_regular(const char *path, FILE *file)
{
    if (file && reading_script.strange_once_open) {
        errno = EINVAL;
        return 0;
    }
    return imgpix_image_regular(path, file);
}

static FILE *scripted_opened(const char *path)
{
    return fopen(path, "rb");
}

static size_t scripted_taken(uint8_t *to, size_t room, FILE *file)
{
    reading_script.readings++;
    reading_script.bad = 0;
    if (reading_script.interrupted > 0) {
        reading_script.interrupted--;
        reading_script.bad = 1;
        errno = EINTR;
        return 0;
    }
    if (reading_script.readings == reading_script.fails_at) {
        reading_script.bad = 1;
        errno = reading_script.fails_with;
        return 0;
    }
    return fread(to, 1, room, file);
}

static int scripted_failed(FILE *file)
{
    return reading_script.bad || ferror(file);
}

/* A picture's file read under the script, and what it answered: the answer,
 * what was left in errno, and whether the pixels are those of the picture
 * as it is read with nothing in the way. */
static int scripted_read(const char *path, const imgpix_pixels *plain, int *why)
{
    imgpix_pixels p;
    int code;

    reading_script.readings = reading_script.bad = 0;
    spoiled(&p);
    errno = 0;
    code  = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
    *why  = errno;
    if (code == IMGPIX_OK) {
        if (p.width != plain->width || p.height != plain->height || p.format != plain->format
            || memcmp(p.rgba, plain->rgba, (size_t)p.width * p.height * 4) != 0)
            code = -1;
        imgpix_pixels_free(&p);
    } else if (!cleared(&p)) {
        code = -2;
    }
    return code;
}

static void direct_checks(void)
{
    static const imgpix_reading scripted = { scripted_regular, scripted_opened, scripted_taken, scripted_failed };
    /* A stream of nothing: one block of the fixed codes that holds only its
     * end, and the sum of no bytes. */
    static const uint8_t nothing[8] = { 0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01 };
    static const char *const small = "t/data/smoke/smoke.png";
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    imgpix_pixels p, plain;
    imgpix_vp8_frame frame;
    uint8_t bytes[64], *rgba, *scratch;
    uint32_t wide = 7, high = 7;
    size_t start, i;
    int code, fine, wrong, askings = 0, why = 0;
    char said[300];

    rgba    = (uint8_t *)malloc(8192 * 4);
    scratch = (uint8_t *)malloc(1024);
    if (!rgba || !scratch) {
        check(0, "memory for the pictures these checks write");
        free(rgba);
        free(scratch);
        return;
    }
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* ---- a reader of one kind, handed what is not of its kind ---- */

    /* Whoever tells the kinds apart hands each reader only what begins as
     * its kind does. Each reader looks all the same, since it can be called
     * by itself, and what it is handed here is what the first would never
     * hand it. */
    memset(bytes, 0, sizeof bytes);
    memcpy(bytes, "BX", 2);
    spoiled(&p);
    fine = imgpix_bmp_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    memcpy(bytes, "XM", 2);
    fine &= imgpix_bmp_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    check(fine && asked == 0, "the reader of a BMP refuses bytes whose first two are not a BMP's, whichever of the two is wrong");
    memcpy(bytes, "GIF88a", 6);
    spoiled(&p);
    fine = imgpix_gif_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    memcpy(bytes, "GIF89a", 6);
    fine &= imgpix_gif_pixels(bytes, 12, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    check(fine && asked == 0, "the reader of a GIF refuses a GIF of a year there never was, and one of twelve bytes");
    memset(bytes, 0, sizeof bytes);
    bytes[0] = 0xFF;
    spoiled(&p);
    fine = imgpix_jpeg_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    bytes[0] = 0x00;
    bytes[1] = 0xD8;
    fine &= imgpix_jpeg_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    bytes[0] = 0xFF;
    fine &= imgpix_jpeg_pixels(bytes, 3, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    check(fine && asked == 0, "the reader of a JPEG refuses bytes whose first two are not a JPEG's, whichever is wrong, and a JPEG of three bytes");
    memset(bytes, 0, sizeof bytes);
    memcpy(bytes, "RIFX", 4);
    memcpy(bytes + 8, "WEBP", 4);
    spoiled(&p);
    fine = imgpix_webp_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    memcpy(bytes, "RIFF", 4);
    memcpy(bytes + 8, "WEBX", 4);
    fine &= imgpix_webp_pixels(bytes, sizeof bytes, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    memcpy(bytes + 8, "WEBP", 4);
    fine &= imgpix_webp_pixels(bytes, 11, IMGPIX_PIXELS_MOST, &p) == IMGPIX_E_IMAGE && cleared(&p);
    check(fine && asked == 0, "the reader of a WebP refuses bytes that are not in the wrapper a WebP has, by either of its two words, and a wrapper of eleven bytes");

    /* A lossy frame by itself: no bytes, too few, and enough bytes that are
     * no frame, which the reader of a whole frame finds out as the reader
     * of its size does. */
    memset(bytes, 0, sizeof bytes);
    fine = imgpix_vp8_size(NULL, sizeof bytes, &wide, &high) == IMGPIX_E_IMAGE && wide == 0 && high == 0;
    wide = high = 7;
    fine &= imgpix_vp8_size(bytes, 9, &wide, &high) == IMGPIX_E_IMAGE && wide == 0 && high == 0;
    fine &= imgpix_vp8_decode(bytes, sizeof bytes, &frame) == IMGPIX_E_IMAGE;
    check(fine && held == 0, "the reader of a lossy frame refuses no bytes, nine bytes, and sixty-four that begin as no frame does, and holds nothing after");

    /* A packed stream with nowhere to unpack it to. */
    fine = imgpix_inflate(nothing, sizeof nothing, NULL, 4) == IMGPIX_E_IMAGE && imgpix_inflate(nothing, sizeof nothing, NULL, 0) == IMGPIX_OK
        && imgpix_inflate(nothing, sizeof nothing, bytes, 0) == IMGPIX_OK;
    check(fine, "a stream to be unpacked into four bytes of nowhere is refused, and a stream of nothing is unpacked into nowhere");

    /* Sides whose pixels are more than a size can count, with leave for any
     * number of them. */
    spoiled(&p);
    asked = 0;
    code  = imgpix_pixels_make(&p, UINT32_C(4294967295), UINT32_C(4294967295), UINT64_MAX);
    check(code == IMGPIX_E_MEMORY && blank(&p) && asked == 0,
          "pixels of the longest sides there are, with leave for as many as can be said, are refused before any memory is asked for");

#if SIZE_MAX <= UINT32_MAX
    /* Where a size is 32 bits, pixels that one colour's weight can still
     * count are more than a size can count four bytes of. The 64 bytes here
     * are all the pixels there are: a picture refused for its sides has
     * none of them looked at. */
    {
        imgpix_palette cut;

        memset(&cut, 0x5A, sizeof cut);
        asked = 0;
        code  = imgpix_palette_make(bytes, UINT32_C(65536), UINT32_C(32768), &cut);
        check(code == IMGPIX_E_MEMORY && asked == 0 && palette_blank(&cut),
              "where a size is 32 bits, the colours of 2,147,483,648 pixels are not counted, and no memory is asked for");
    }
#endif

    /* ---- a file that does not read as a file should ---- */

    imgpix_set_allocator(NULL);
    code = imgpix_pixels_file(small, IMGPIX_PIXELS_MOST, &plain);
    imgpix_set_allocator(&sized);
    if (code != IMGPIX_OK) {
        check(0, "the small picture is read, to hold the readings below to");
    } else {
        imgpix_set_reading(&scripted);
        memset(&reading_script, 0, sizeof reading_script);
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_OK && reading_script.readings == 2,
              "with the system's own four behind a test's, a picture is read as before: in one reading, and a second that finds its end");

        reading_script.strange_once_open = 1;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_E_FILE && why == EINVAL && reading_script.readings == 0 && held == 0,
              "a name that is a plain file when it is asked of, and is none once it is open, is not read: the answer is that of a file that "
              "cannot be read, with the system's reason");
        reading_script.strange_once_open = 0;

        reading_script.interrupted = 3;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_OK && reading_script.readings == 5, "three readings cut short by a signal are each made again, and the picture is read whole");

        reading_script.fails_at   = 1;
        reading_script.fails_with = EIO;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_E_FILE && why == EIO && held == 0, "a first reading that fails is a file that cannot be read, with the reason the system gave");
        reading_script.fails_at = 2;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_E_FILE && why == EIO && held == 0,
              "so is a second, after the whole picture was had: nothing is drawn, and nothing of what was read is still held");
        reading_script.fails_with = 0;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_E_FILE && why == EIO, "a reading that fails and says nothing of why is taken for a fault of the disk");
        reading_script.fails_with = ENOMEM;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_E_FILE && why == ENOMEM, "and the reason is the system's own, whatever it is, and not this module's guess");
        reading_script.fails_at = 0;

        /* Memory that runs out while the file is read, with the script in
         * place: the answer is that there was no memory, not that the file
         * could not be read. */
        asked = 0;
        code  = scripted_read(small, &plain, &why);
        wrong = code != IMGPIX_OK;
        for (i = (size_t)asked; !wrong && i-- > 0;) {
            fail_after = (int)i;
            if (scripted_read(small, &plain, &why) != IMGPIX_E_MEMORY || held != 0)
                wrong++;
            fail_after = -1;
        }
        check(!wrong, "memory that runs out at each asking of that reading is no memory each time, and nothing is left held");

        imgpix_set_reading(NULL);
        memset(&reading_script, 0, sizeof reading_script);
        reading_script.fails_at = 1;
        code = scripted_read(small, &plain, &why);
        check(code == IMGPIX_OK && reading_script.readings == 0, "with the system's own four back, the script is asked nothing, and the picture is read");
        imgpix_set_allocator(NULL);
        imgpix_pixels_free(&plain);
        imgpix_set_allocator(&sized);
    }

    /* ---- the GIF writer, begun after every length of bytes ---- */

    /* A reader wipes the bytes of the file and the pixels, and no more is
     * promised of it: some of what it worked in comes back as it was. So
     * the count of blocks that came back unwiped begins again here, where
     * the writers are, which wipe everything. */
    unwiped = 0;

    /* Bytes grow at 256 and its doublings, so where a writer begins decides
     * which of its puttings finds no room. From each of 600 beginnings, with
     * memory that runs out at each asking in turn: every putting is in its
     * turn the one that is refused, the setting out of the blocks at the
     * end among them. */
    wrong = 0;
    coloured(rgba, 63, 5, 0, 0);
    for (start = 0; start < 600; start++)
        wrong += starved_from(starved_gif, rgba, 9, 7, NULL, start, scratch, &askings) != 0;
    rgba[4 * 11 + 3] = 0;
    for (start = 0; start < 600; start++)
        wrong += starved_from(starved_gif, rgba, 9, 7, NULL, start, scratch, &askings) != 0;
    /* And a picture that fills its list of codes, so that the code that
     * clears is among the puttings. */
    gif_row(rgba, 6000, 61, 256);
    for (start = 0; start < 256; start += 5)
        wrong += starved_from(starved_gif, rgba, 6000, 1, NULL, start, scratch, &askings) != 0;
    snprintf(said, sizeof said, "a GIF begun after each of 600 lengths of bytes, with a clear pixel and without, and one that fills its list of "
             "codes begun after 52: memory ran out at each of %d askings, and each time what was there before was all that was there", askings);
    check(wrong == 0 && askings > 5000, said);

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(scratch);
    free(rgba);
}

/* ---- the table: a picture written ------------------------------------------ */

static int abi_no_bytes(const imgpix_abi_bytes *b)
{
    return b->bytes == NULL && b->len == 0;
}

/* A structure of bytes that says it holds what it does not, so that one
 * found empty after a call was emptied by the call. */
static void abi_bytes_spoiled(imgpix_abi_bytes *b)
{
    b->bytes = (uint8_t *)b;
    b->len   = 77;
}

/* How a picture is written, said as a caller says it who wants a PNG and
 * this module's own choice of everything else. */
static void abi_how_png(imgpix_abi_how *how)
{
    memset(how, 0, sizeof *how);
    how->size   = (uint32_t)sizeof *how;
    how->format = IMGPIX_ABI_PNG;
}

/* Two pixels through encode, with how they are written handed over in room
 * of exactly so many bytes, which are the first so many of a structure. What
 * is read past them is read out of bounds, and a sanitizer says so. 0 where
 * the answer is the one wanted and, for a refusal, nothing is left where the
 * bytes were to go, or for a picture written, its bytes are those of whole. */
static int abi_encoded_in(const imgpix_abi *t, const imgpix_abi_how *how, size_t room, int want, const uint8_t *rgba,
                          const imgpix_abi_bytes *whole)
{
    imgpix_abi_bytes made;
    uint8_t *given = (uint8_t *)malloc(room ? room : 1);
    int code, wrong;

    if (!given)
        return 1;
    memcpy(given, how, room);
    abi_bytes_spoiled(&made);
    code  = (t->encode)(rgba, 2, 1, (const imgpix_abi_how *)(const void *)given, &made);
    wrong = code != want;
    if (code == IMGPIX_ABI_OK) {
        wrong |= !made.bytes || made.len != whole->len || memcmp(made.bytes, whole->bytes, made.len) != 0;
        (t->free_bytes)(&made);
    }
    wrong |= !abi_no_bytes(&made);
    free(given);
    return wrong;
}

#if !defined(_WIN32)
/* Whether a file holds exactly these bytes. */
static int file_is(const char *path, const uint8_t *bytes, size_t len)
{
    FILE *file = fopen(path, "rb");
    uint8_t *got;
    size_t n;
    int same;

    if (!file)
        return 0;
    got = (uint8_t *)malloc(len + 1);
    n   = got ? fread(got, 1, len + 1, file) : 0;
    fclose(file);
    same = got && n == len && memcmp(got, bytes, len) == 0;
    free(got);
    return same;
}
#endif

/* The three members that write, called with no perl and no consumer, under
 * the allocator that looks at every block as it comes back: every picture
 * of both lists that is drawn, held to what the engine's own writer gives,
 * then what each member refuses, how much of a structure is read, a file,
 * and memory that runs out. */
static void abi_write_checks(void)
{
    static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    /* Ways of asking for two pixels that are the caller's mistake. */
    static const struct {
        const char *what;
        uint32_t width, height;
        int32_t format, quality;
        uint32_t flags;
        uint8_t fourth;
    } mistakes[] = {
        { "a width of 0", 0, 1, IMGPIX_ABI_PNG, 0, 0, 0 },
        { "a height of 0", 2, 0, IMGPIX_ABI_PNG, 0, 0, 0 },
        { "no side at all", 0, 0, IMGPIX_ABI_PNG, 0, 0, 0 },
        { "a width one longer than a PNG holds", UINT32_C(2147483648), 1, IMGPIX_ABI_PNG, 0, 0, 0 },
        { "a height one longer than a PNG holds", 1, UINT32_C(2147483648), IMGPIX_ABI_PNG, 0, 0, 0 },
        { "the longest sides that 32 bits can say", UINT32_C(4294967295), UINT32_C(4294967295), IMGPIX_ABI_PNG, 0, 0, 0 },
        { "no kind", 2, 1, IMGPIX_ABI_UNKNOWN, 0, 0, 0 },
        { "a kind one after the last", 2, 1, IMGPIX_ABI_WEBP + 1, 0, 0, 0 },
        { "a kind one under the first", 2, 1, -1, 0, 0, 0 },
        { "the greatest number a kind could be", 2, 1, INT32_MAX, 0, 0, 0 },
        { "the least number a kind could be", 2, 1, INT32_MIN, 0, 0, 0 },
        { "a JPEG with a quality of 101", 2, 1, IMGPIX_ABI_JPEG, 101, 0, 0 },
        { "a JPEG with a quality under 0", 2, 1, IMGPIX_ABI_JPEG, -1, 0, 0 },
        { "a JPEG with a flag that has no name", 2, 1, IMGPIX_ABI_JPEG, 0, 8, 0 },
        { "a JPEG with every flag at once", 2, 1, IMGPIX_ABI_JPEG, 0, UINT32_C(0xFFFFFFFF), 0 },
        { "a JPEG laid on a colour whose fourth byte is not 0", 2, 1, IMGPIX_ABI_JPEG, 0, IMGPIX_ABI_HOW_OVER, 4 },
        { "a JPEG a pixel wider than one can be", 65536, 1, IMGPIX_ABI_JPEG, 0, 0, 0 },
        { "a JPEG a pixel taller than one can be", 1, 65536, IMGPIX_ABI_JPEG, 0, 0, 0 },
        { "a GIF a pixel wider than one can be", 65536, 1, IMGPIX_ABI_GIF, 0, 0, 0 },
        { "a GIF a pixel taller than one can be", 1, 65536, IMGPIX_ABI_GIF, 0, 0, 0 },
        { "a quality with a GIF, which has no use for one", 2, 1, IMGPIX_ABI_GIF, 50, 0, 0 },
        { "a GIF told to store its colour whole", 2, 1, IMGPIX_ABI_GIF, 0, IMGPIX_ABI_HOW_COLOUR_FULL, 0 },
        { "a GIF told what to lay its pixels on", 2, 1, IMGPIX_ABI_GIF, 0, IMGPIX_ABI_HOW_OVER, 0 },
        { "a WebP with a quality, which has no use for one", 2, 1, IMGPIX_ABI_WEBP, 50, 0, 0 },
        { "a WebP a pixel wider than one can be", 16385, 1, IMGPIX_ABI_WEBP, 0, 0, 0 },
        { "a quality of 101", 2, 1, IMGPIX_ABI_PNG, 101, 0, 0 },
        { "a quality under 0", 2, 1, IMGPIX_ABI_PNG, -1, 0, 0 },
        { "a quality of 1 with a PNG", 2, 1, IMGPIX_ABI_PNG, 1, 0, 0 },
        { "a quality of 100 with a PNG", 2, 1, IMGPIX_ABI_PNG, 100, 0, 0 },
        { "a flag with no name", 2, 1, IMGPIX_ABI_PNG, 0, 8, 0 },
        { "the highest flag there could be", 2, 1, IMGPIX_ABI_PNG, 0, UINT32_C(0x80000000), 0 },
        { "every flag at once", 2, 1, IMGPIX_ABI_PNG, 0, UINT32_C(0xFFFFFFFF), 0 },
        { "a PNG told to store its colour whole", 2, 1, IMGPIX_ABI_PNG, 0, IMGPIX_ABI_HOW_COLOUR_FULL, 0 },
        { "a PNG told what to lay its pixels on", 2, 1, IMGPIX_ABI_PNG, 0, IMGPIX_ABI_HOW_OVER, 0 },
        { "a colour to lay pixels on whose fourth byte is not 0", 2, 1, IMGPIX_ABI_PNG, 0, IMGPIX_ABI_HOW_OVER, 4 },
    };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    const imgpix_abi *t = imgpix_abi_table();
    imgpix_abi_how how;
    imgpix_abi_bytes made, whole, large;
    imgpix_abi_pixels back;
    imgpix_how engine;
    imgpix_bytes theirs;
    imgpix_pixels p;
    FILE *list;
    uint8_t *rgba;
    size_t i, pixels = (size_t)PNG_SIDE * PNG_SIDE;
    uint32_t n;
    int code, drawn, wrong, fine, pictures = 0, calls, room, ran_out, before, dirty, kept;
    char line[512], name[96], verdict[16], path[200], said[260];

    rgba = (uint8_t *)malloc(pixels * 4);
    if (!rgba) {
        check(0, "memory for the pictures these checks write");
        return;
    }
    check(sizeof(imgpix_abi_how) == 20 && offsetof(imgpix_abi_how, size) == 0 && offsetof(imgpix_abi_how, format) == 4
          && offsetof(imgpix_abi_how, quality) == 8 && offsetof(imgpix_abi_how, flags) == 12 && offsetof(imgpix_abi_how, over) == 16,
          "how a picture is written is twenty bytes: its own size, its kind, a quality, flags and four bytes of a colour");
    check(offsetof(imgpix_abi_bytes, bytes) == 0 && offsetof(imgpix_abi_bytes, len) == sizeof(uint8_t *),
          "and the bytes of a file are where they are and then how many of them there are");

    memset(&engine, 0, sizeof engine);
    engine.format = IMGPIX_IMAGE_PNG;
    abi_how_png(&how);
    imgpix_set_allocator(&sized);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;

    /* Every picture of both lists that is drawn: written through the table,
     * held to what the engine's writer gives for the same pixels, and drawn
     * again through the table. */
    wrong = 0;
    for (i = 0; i < 2; i++) {
        snprintf(path, sizeof path, "t/data/%s/manifest.txt", i ? "pixels" : "pictures");
        list = fopen(path, "r");
        while (list && fgets(line, sizeof line, list)) {
            if (line[0] == '#' || sscanf(line, "%95s %*s %15s", name, verdict) != 2 || strcmp(verdict, "drawn") != 0)
                continue;
            snprintf(path, sizeof path, "t/data/%s/%s", i ? "pixels" : "pictures", name);
            imgpix_set_allocator(NULL);
            code = imgpix_pixels_file(path, IMGPIX_PIXELS_MOST, &p);
            imgpix_set_allocator(&sized);
            if (code != IMGPIX_OK) {
                wrong++;
                continue;
            }
            abi_bytes_spoiled(&made);
            code = (t->encode)(p.rgba, p.width, p.height, &how, &made);
            /* What is handed over is one block, and it is exactly as long as
             * the bytes are: free_bytes is told that length and no other. */
            fine = code == IMGPIX_ABI_OK && made.bytes && held == 1
                && ((const sized_head *)(const void *)made.bytes - 1)->size == made.len;
            imgpix_bytes_begin(&theirs);
            fine = fine && imgpix_pixels_encode(p.rgba, p.width, p.height, &engine, &theirs) == IMGPIX_OK
                && theirs.len == made.len && memcmp(theirs.at, made.bytes, made.len) == 0;
            imgpix_bytes_free(&theirs);
            if (fine) {
                imgpix_set_allocator(NULL);
                abi_spoiled(&back);
                drawn = (t->decode)(made.bytes, made.len, IMGPIX_ABI_MOST, &back);
                fine  = drawn == IMGPIX_ABI_OK && back.format == IMGPIX_ABI_PNG && back.width == p.width && back.height == p.height
                     && memcmp(back.rgba, p.rgba, (size_t)p.width * p.height * 4) == 0;
                if (drawn == IMGPIX_ABI_OK)
                    (t->free_pixels)(&back);
                imgpix_set_allocator(&sized);
            }
            if (code == IMGPIX_ABI_OK)
                (t->free_bytes)(&made);
            fine = fine && abi_no_bytes(&made) && held == 0;
            if (!fine) {
                if (!wrong) {
                    snprintf(said, sizeof said, "%s is written through the table as the engine writes it", path);
                    check(0, said);
                }
                wrong++;
            }
            pictures++;
            imgpix_set_allocator(NULL);
            imgpix_pixels_free(&p);
            imgpix_set_allocator(&sized);
        }
        if (list)
            fclose(list);
    }
    snprintf(said, sizeof said, "encode gives of each of %d pictures the bytes the engine's writer gives, in one block of exactly their length, "
             "and decode draws each again as it was", pictures);
    check(wrong == 0 && pictures >= 380, said);
    check(held == 0 && unwiped == 0, "and the bytes of every one were wiped before their memory was given back");

    /* What encode refuses, and what it leaves. */
    abi_bytes_spoiled(&whole);
    check((t->encode)(two, 2, 1, &how, &whole) == IMGPIX_ABI_OK && whole.bytes && whole.len > 8 && memcmp(whole.bytes, "\x89PNG", 4) == 0,
          "two pixels are written, in bytes that begin as a PNG does");
    abi_bytes_spoiled(&made);
    check((t->encode)(NULL, 2, 1, &how, &made) == IMGPIX_ABI_E_ARGUMENT && abi_no_bytes(&made), "encode refuses a NULL where pixels are needed");
    abi_bytes_spoiled(&made);
    check((t->encode)(two, 2, 1, NULL, &made) == IMGPIX_ABI_E_ARGUMENT && abi_no_bytes(&made), "and where how they are to be written is said");
    check((t->encode)(two, 2, 1, &how, NULL) == IMGPIX_ABI_E_ARGUMENT, "and nowhere to put the bytes");
    wrong = 0;
    for (i = 0; i < sizeof mistakes / sizeof mistakes[0]; i++) {
        abi_how_png(&how);
        how.format  = mistakes[i].format;
        how.quality = mistakes[i].quality;
        how.flags   = mistakes[i].flags;
        how.over[3] = mistakes[i].fourth;
        abi_bytes_spoiled(&made);
        code = (t->encode)(two, mistakes[i].width, mistakes[i].height, &how, &made);
        if (code != IMGPIX_ABI_E_ARGUMENT || !abi_no_bytes(&made)) {
            snprintf(said, sizeof said, "%s is refused as the caller's mistake, with nothing left where the bytes were to go", mistakes[i].what);
            check(0, said);
            wrong++;
            if (code == IMGPIX_ABI_OK)
                (t->free_bytes)(&made);
        }
    }
    snprintf(said, sizeof said, "each of %d mistakes of the caller is refused as one, with nothing left where the bytes were to go",
             (int)(sizeof mistakes / sizeof mistakes[0]));
    check(wrong == 0, said);

    /* The other kind that is written. Two pixels of which one is not solid
     * are a BMP of 130 bytes. */
    abi_how_png(&how);
    how.format = IMGPIX_ABI_BMP;
    abi_bytes_spoiled(&made);
    imgpix_bytes_begin(&theirs);
    code = (t->encode)(two, 2, 1, &how, &made);
    fine = code == IMGPIX_ABI_OK && imgpix_bmp_write(two, 2, 1, &theirs) == IMGPIX_OK && made.len == 130 && theirs.len == 130
        && memcmp(made.bytes, theirs.at, 130) == 0 && ((const sized_head *)(const void *)made.bytes - 1)->size == made.len;
    imgpix_bytes_free(&theirs);
    if (code == IMGPIX_ABI_OK)
        (t->free_bytes)(&made);
    check(fine && abi_no_bytes(&made) && held == 1, "a BMP asked for through the table is the BMP the engine writes, in one block of exactly its length");
    how.quality = 1;
    abi_bytes_spoiled(&made);
    code = (t->encode)(two, 2, 1, &how, &made);
    check(code == IMGPIX_ABI_E_ARGUMENT && abi_no_bytes(&made), "it has no use for a quality either");
    how.quality = 0;
    before = asked;
    abi_bytes_spoiled(&made);
    code = (t->encode)(two, UINT32_C(1431655747), 1, &how, &made);
    check(code == IMGPIX_ABI_E_ARGUMENT && abi_no_bytes(&made) && asked == before,
          "and one whose file would be longer than a BMP can be is the caller's mistake, refused before any memory is asked for");

    /* How much of the structure is read: as much as it says it has, and of
     * that no more than is known here. */
    wrong = 0;
    abi_how_png(&how);
    for (n = 0; n < 8; n++) {
        how.size = n;
        wrong += abi_encoded_in(t, &how, n < 4 ? 4 : n, IMGPIX_ABI_E_ARGUMENT, two, &whole);
    }
    check(wrong == 0, "a structure that says it is under 8 bytes, which is less than its size and its kind together, is refused");
    wrong = 0;
    for (n = 8; n <= 40; n++) {
        how.size = n;
        wrong += abi_encoded_in(t, &how, n > sizeof how ? sizeof how : n, IMGPIX_ABI_OK, two, &whole);
    }
    how.size = UINT32_C(4294967295);
    wrong += abi_encoded_in(t, &how, sizeof how, IMGPIX_ABI_OK, two, &whole);
    check(wrong == 0, "one of 8 bytes or of any length above it is taken, in room of that many and never of more than the 20 that are known here");
    wrong = 0;
    /* All that would be refused, lying after the end the structure says it
     * has. */
    how.quality = 101;
    how.flags   = UINT32_C(0xFFFFFFFF);
    memset(how.over, 9, sizeof how.over);
    for (n = 8; n < 12; n++) {
        how.size = n;
        wrong += abi_encoded_in(t, &how, sizeof how, IMGPIX_ABI_OK, two, &whole);
    }
    check(wrong == 0, "a structure that ends before its quality does is taken with a quality of 101 lying after its end");
    wrong = 0;
    how.quality = 0;
    for (n = 12; n < 16; n++) {
        how.size = n;
        wrong += abi_encoded_in(t, &how, sizeof how, IMGPIX_ABI_OK, two, &whole);
    }
    check(wrong == 0, "and one that ends before its flags do, with every flag there is lying after its end");
    wrong = 0;
    for (n = 16; n <= 24; n++) {
        how.size = n;
        wrong += abi_encoded_in(t, &how, sizeof how, IMGPIX_ABI_E_ARGUMENT, two, &whole);
    }
    check(wrong == 0, "where the flags are inside it they are read, and refused");
    wrong = 0;
    how.flags = 0;
    how.size  = (uint32_t)sizeof how;
    check(abi_encoded_in(t, &how, sizeof how, IMGPIX_ABI_OK, two, &whole) == 0, "a colour that no flag says is given is not looked at");
    abi_how_png(&how);
    how.quality = 50;
    how.size    = 12;
    wrong += abi_encoded_in(t, &how, 12, IMGPIX_ABI_E_ARGUMENT, two, &whole);
    how.size = 11;
    wrong += abi_encoded_in(t, &how, 11, IMGPIX_ABI_OK, two, &whole);
    check(wrong == 0, "a structure of 12 bytes has a quality, which a PNG has no use for, and one of 11 has not the whole of one and so has none");

    /* free_bytes. */
    (t->free_bytes)(NULL);
    check(1, "free_bytes does nothing for a NULL");
    made.bytes = NULL;
    made.len   = 9;
    before     = freed;
    (t->free_bytes)(&made);
    check(abi_no_bytes(&made) && freed == before, "and for a structure with no bytes in it, gives nothing back and leaves no length");
    before = freed;
    dirty  = unwiped;
    (t->free_bytes)(&whole);
    check(abi_no_bytes(&whole) && freed == before + 1 && unwiped == dirty && held == 0,
          "bytes given back are wiped first, all of them, and leave a structure with nothing in it");
    (t->free_bytes)(&whole);
    check(abi_no_bytes(&whole) && freed == before + 1, "and given back a second time, nothing happens");

    /* Memory that runs out at every asking in turn, for a picture whose
     * bytes outgrow the room they begin with. */
    coloured(rgba, pixels, 300, 20, 0);
    abi_how_png(&how);
    asked = 0;
    abi_bytes_spoiled(&large);
    fine  = (t->encode)(rgba, PNG_SIDE, PNG_SIDE, &how, &large) == IMGPIX_ABI_OK && large.len > 256 && held == 1;
    calls = asked;
    wrong = ran_out = 0;
    for (room = 0; fine && room < calls; room++) {
        fail_after = room;
        abi_bytes_spoiled(&made);
        code = (t->encode)(rgba, PNG_SIDE, PNG_SIDE, &how, &made);
        if (code != IMGPIX_ABI_E_MEMORY || !abi_no_bytes(&made) || held != 1)
            wrong++;
        if (code == IMGPIX_ABI_OK)
            (t->free_bytes)(&made);
        fail_after = -1;
        ran_out++;
    }
    snprintf(said, sizeof said, "memory ran out at each of the %d askings of encode in turn: each time the answer was that there was none, "
             "nothing was left where the bytes were to go and nothing was held", calls);
    check(fine && wrong == 0 && ran_out == calls && calls >= 6, said);
    fail_after = calls;
    abi_bytes_spoiled(&made);
    code = (t->encode)(rgba, PNG_SIDE, PNG_SIDE, &how, &made);
    fail_after = -1;
    check(fine && code == IMGPIX_ABI_OK && made.len == large.len && memcmp(made.bytes, large.bytes, large.len) == 0,
          "and with memory for exactly that many it is written, in the same bytes");
    if (code == IMGPIX_ABI_OK)
        (t->free_bytes)(&made);

#if !defined(_WIN32)
    /* A file. All of it is in a directory made for it, which is taken away
     * at the end. */
    {
        const char *base = getenv("TMPDIR");
        char dir[160], file[200], other[200], beside[220];
        struct stat about;
        int here, why;

        snprintf(dir, sizeof dir, "%s/imgpix-ctest-XXXXXX", base && *base ? base : "/tmp");
        if (!fine || !mkdtemp(dir)) {
            check(0, "a picture and a directory to write it in");
        } else {
            abi_bytes_spoiled(&whole);
            code = (t->encode)(two, 2, 1, &how, &whole);
            snprintf(file, sizeof file, "%s/a.png", dir);
            why  = -1;
            code = code == IMGPIX_ABI_OK ? (t->encode_file)(file, rgba, PNG_SIDE, PNG_SIDE, &how, &why) : -1;
            check(code == IMGPIX_ABI_OK && why == 0 && file_is(file, large.bytes, large.len) && things_in(dir) == 1,
                  "encode_file writes a file of the bytes encode gives, with no reason of the system's, and leaves nothing beside it");
            code = (t->encode_file)(file, two, 2, 1, &how, NULL);
            check(code == IMGPIX_ABI_OK && file_is(file, whole.bytes, whole.len) && things_in(dir) == 1,
                  "with nowhere to say why, another picture is written over it all the same");

            /* The kind by the ending, where none is named. */
            how.format = IMGPIX_ABI_UNKNOWN;
            snprintf(other, sizeof other, "%s/b.PNG", dir);
            why  = -1;
            code = (t->encode_file)(other, two, 2, 1, &how, &why);
            check(code == IMGPIX_ABI_OK && why == 0 && file_is(other, whole.bytes, whole.len) && things_in(dir) == 2,
                  "with no kind named, the ending of the path names it");
            snprintf(other, sizeof other, "%s/c.dat", dir);
            why  = -1;
            code = (t->encode_file)(other, two, 2, 1, &how, &why);
            check(code == IMGPIX_ABI_E_ARGUMENT && why == 0 && things_in(dir) == 2,
                  "and a path whose ending names none is refused, with nothing made and no reason of the system's");
            abi_how_png(&how);

            /* What is refused makes nothing, and leaves what was there. */
            why   = -1;
            wrong = (t->encode_file)(NULL, two, 2, 1, &how, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            why   = -1;
            wrong |= (t->encode_file)(file, NULL, 2, 1, &how, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            why   = -1;
            wrong |= (t->encode_file)(file, two, 2, 1, NULL, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            why   = -1;
            wrong |= (t->encode_file)(file, two, 0, 1, &how, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            wrong |= (t->encode_file)(NULL, two, 2, 1, &how, NULL) != IMGPIX_ABI_E_ARGUMENT;
            wrong |= (t->encode_file)(file, two, 2, 1, NULL, NULL) != IMGPIX_ABI_E_ARGUMENT;
            how.quality = 90;
            why   = -1;
            wrong |= (t->encode_file)(file, two, 2, 1, &how, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            how.quality = 0;
            how.size    = 4;
            why   = -1;
            wrong |= (t->encode_file)(file, two, 2, 1, &how, &why) != IMGPIX_ABI_E_ARGUMENT || why != 0;
            abi_how_png(&how);
            check(!wrong && file_is(file, whole.bytes, whole.len) && things_in(dir) == 2,
                  "a NULL, a side of 0, a setting a PNG has no use for and a structure too short are each refused, with no reason of the "
                  "system's, nothing made, and what was at the path as it was");

            /* What the system will not have written. */
            snprintf(other, sizeof other, "%s/none/a.png", dir);
            why  = -1;
            code = (t->encode_file)(other, two, 2, 1, &how, &why);
            check(code == IMGPIX_ABI_E_WRITE && why == ENOENT && things_in(dir) == 2,
                  "in a directory that is not there a picture could not be written, and the system's number for that is written");
            check((t->encode_file)(other, two, 2, 1, &how, NULL) == IMGPIX_ABI_E_WRITE && things_in(dir) == 2,
                  "or is not, where there is nowhere to write it");
            why  = -1;
            code = (t->encode_file)(dir, two, 2, 1, &how, &why);
            snprintf(beside, sizeof beside, "%s.writing", dir);
            check(code == IMGPIX_ABI_E_WRITE && why != 0 && why != -1 && things_in(dir) == 2 && stat(beside, &about) != 0,
                  "a path that is a directory is not written over, for a reason that is the system's, and the new file made beside it is taken away");
            why  = -1;
            code = (t->encode_file)("", two, 2, 1, &how, &why);
            check(code == IMGPIX_ABI_E_WRITE && why == ENOENT, "and a path with nothing in it names no file");

            /* Memory that runs out at every asking in turn: no file. */
            snprintf(other, sizeof other, "%s/e.png", dir);
            asked = 0;
            fine  = (t->encode_file)(other, rgba, PNG_SIDE, PNG_SIDE, &how, &why) == IMGPIX_ABI_OK && remove(other) == 0;
            calls = asked;
            here  = things_in(dir);
            kept  = held;
            wrong = ran_out = 0;
            for (room = 0; fine && room < calls; room++) {
                fail_after = room;
                why = -1;
                if ((t->encode_file)(other, rgba, PNG_SIDE, PNG_SIDE, &how, &why) != IMGPIX_ABI_E_MEMORY || why != 0 || held != kept
                    || things_in(dir) != here)
                    wrong++;
                fail_after = -1;
                ran_out++;
            }
            snprintf(said, sizeof said, "memory ran out at each of the %d askings of encode_file in turn: each time the answer was that there "
                     "was none, with no reason of the system's, nothing held and no file left", calls);
            check(fine && wrong == 0 && ran_out == calls && calls >= 6, said);

            snprintf(other, sizeof other, "%s/b.PNG", dir);
            remove(other);
            remove(file);
            check(rmdir(dir) == 0, "and the directory, with all that was put in it taken out, is empty");
            (t->free_bytes)(&whole);
        }
    }
#endif
    (t->free_bytes)(&large);

    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
    fail_after = -1;
    imgpix_set_allocator(NULL);
    asked = asked_more = freed = held = 0;
    free(rgba);
}

/* ---- what a file says beside its pixels ------------------------------------- */

/* What the list of t/data/meta says a reader must find in a file: how long
 * each of the three things is, and how many pieces of text there are. */
typedef struct {
    size_t exif, icc, xmp, texts;
} said_beside;

static int says(const imgpix_meta *m, const said_beside *want)
{
    return m->exif_len == want->exif && m->icc_len == want->icc && m->xmp_len == want->xmp && m->texts == want->texts
        && !m->exif == !want->exif && !m->icc == !want->icc && !m->xmp == !want->xmp && !m->text == !want->texts;
}

static int says_nothing(const imgpix_meta *m)
{
    static const said_beside nothing = { 0, 0, 0, 0 };

    return says(m, &nothing);
}

/* One file of the list: its bytes read here, by the system's own means,
 * and then read for what they say with all the memory there is and with
 * memory that runs out at each asking in turn, and written again as each of
 * the five kinds, with what they say riding along, and read back. All of
 * that is through the allocator that looks at every block as it comes back.
 * The pixels are drawn through the system's, since the decoders are not
 * what is looked at here. */
static void meta_of(const imgpix_allocator *sized, const char *name, const said_beside *want, int *wrong, int *written, long *ran_out)
{
    static const int kinds[5] = { IMGPIX_IMAGE_PNG, IMGPIX_IMAGE_JPEG, IMGPIX_IMAGE_GIF, IMGPIX_IMAGE_WEBP, IMGPIX_IMAGE_BMP };
    char path[160], told[240];
    FILE *file;
    uint8_t *bytes;
    size_t n;
    imgpix_pixels p;
    imgpix_meta m, back;
    imgpix_how how;
    imgpix_bytes made;
    said_beside kept;
    int code, calls, room, k, format, first = *wrong;

    snprintf(path, sizeof path, "t/data/meta/%s", name);
    file  = fopen(path, "rb");
    bytes = (uint8_t *)malloc(1 << 20);
    if (!file || !bytes) {
        (*wrong)++;
        if (file)
            fclose(file);
        free(bytes);
        return;
    }
    n = fread(bytes, 1, 1 << 20, file);
    fclose(file);

    fail_after = -1;
    asked = asked_more = 0;
    memset(&m, 0x5A, sizeof m);
    code  = imgpix_meta_read(bytes, n, &m);
    calls = asked;
    if (code != IMGPIX_OK || !says(&m, want))
        (*wrong)++;
    imgpix_meta_free(&m);
    if (!says_nothing(&m))
        (*wrong)++;
    imgpix_meta_free(&m);
    for (room = 0; room < calls; room++) {
        fail_after = room;
        memset(&m, 0x5A, sizeof m);
        code = imgpix_meta_read(bytes, n, &m);
        (*ran_out)++;
        if (code != IMGPIX_E_MEMORY || !says_nothing(&m))
            (*wrong)++;
    }
    fail_after = -1;

    /* The picture, and each kind of file that is written from it and from
     * what it says. */
    imgpix_set_allocator(NULL);
    code = imgpix_pixels_decode(bytes, n, IMGPIX_PIXELS_MOST, &p);
    imgpix_set_allocator(sized);
    if (code != IMGPIX_OK || imgpix_meta_read(bytes, n, &m) != IMGPIX_OK) {
        (*wrong)++;
    } else {
        for (k = 0; k < 5; k++) {
            format = kinds[k];
            memset(&how, 0, sizeof how);
            how.format  = format;
            how.meta    = &m;
            how.fitting = 1;
            imgpix_bytes_begin(&made);
            asked = 0;
            code  = imgpix_pixels_encode(p.rgba, p.width, p.height, &how, &made);
            calls = asked;
            /* What that kind holds of it: each thing that fits, and each
             * piece of text that does. */
            memset(&kept, 0, sizeof kept);
            kept.exif = imgpix_meta_fit(format, &m, IMGPIX_META_EXIF, 0) == IMGPIX_FITS ? m.exif_len : 0;
            kept.icc  = imgpix_meta_fit(format, &m, IMGPIX_META_ICC, 0) == IMGPIX_FITS ? m.icc_len : 0;
            kept.xmp  = imgpix_meta_fit(format, &m, IMGPIX_META_XMP, 0) == IMGPIX_FITS ? m.xmp_len : 0;
            for (room = 0; room < (int)m.texts; room++)
                kept.texts += imgpix_meta_fit(format, &m, IMGPIX_META_TEXT, (size_t)room) == IMGPIX_FITS;
            memset(&back, 0, sizeof back);
            if (code != IMGPIX_OK || imgpix_meta_read(made.at, made.len, &back) != IMGPIX_OK || !says(&back, &kept))
                (*wrong)++;
            else if ((kept.exif && memcmp(back.exif, m.exif, kept.exif) != 0) || (kept.icc && memcmp(back.icc, m.icc, kept.icc) != 0)
                     || (kept.xmp && memcmp(back.xmp, m.xmp, kept.xmp) != 0))
                (*wrong)++;
            imgpix_meta_free(&back);
            imgpix_bytes_free(&made);
            (*written)++;
            for (room = 0; room < calls; room++) {
                fail_after = room;
                imgpix_bytes_begin(&made);
                code = imgpix_pixels_encode(p.rgba, p.width, p.height, &how, &made);
                (*ran_out)++;
                if (code != IMGPIX_E_MEMORY || made.len != 0)
                    (*wrong)++;
                imgpix_bytes_free(&made);
            }
            fail_after = -1;
        }
        imgpix_meta_free(&m);
    }
    imgpix_set_allocator(NULL);
    imgpix_pixels_free(&p);
    imgpix_set_allocator(sized);
    free(bytes);
    if (*wrong != first) {
        snprintf(told, sizeof told, "%s is read as what the list says it holds, and written and read again as what each kind holds of that", name);
        check(0, told);
    }
}

/* A picture written as the kind how names, saying what how has it say. */
static int starved_said(const uint8_t *rgba, uint32_t width, uint32_t height, const void *with, imgpix_bytes *out)
{
    return imgpix_pixels_encode(rgba, width, height, (const imgpix_how *)with, out);
}

/* The same things asked of a file by its name, where the file is read by
 * the engine into room of its own: with memory that runs out at each asking
 * in turn, the answer is that there was none, and nothing is left. */
static void meta_file_of(const char *path, int *wrong, int *kept_held, long *ran_out)
{
    imgpix_pixels p;
    imgpix_meta m;
    int code, calls, room, way;

    for (way = 0; way < 2; way++) {
        fail_after = -1;
        asked = asked_more = held = 0;
        memset(&m, 0x5A, sizeof m);
        spoiled(&p);
        code = way ? imgpix_pixels_file_meta(path, IMGPIX_PIXELS_MOST, &p, &m) : imgpix_meta_file(path, &m);
        calls = asked + asked_more;
        if (code != IMGPIX_OK || says_nothing(&m))
            (*wrong)++;
        if (way && code == IMGPIX_OK)
            imgpix_pixels_free(&p);
        imgpix_meta_free(&m);
        if (held != 0)
            (*kept_held)++;
        for (room = 0; room < calls; room++) {
            fail_after = room;
            held = 0;
            memset(&m, 0x5A, sizeof m);
            spoiled(&p);
            code = way ? imgpix_pixels_file_meta(path, IMGPIX_PIXELS_MOST, &p, &m) : imgpix_meta_file(path, &m);
            (*ran_out)++;
            if (code != IMGPIX_E_MEMORY || !says_nothing(&m) || (way && !cleared(&p)))
                (*wrong)++;
            if (held != 0)
                (*kept_held)++;
        }
    }
    fail_after = -1;
}

static void meta_checks(void)
{
    static const uint8_t block[] = { 'I', 'I', 0x2A, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0 };
    imgpix_allocator sized = { sized_malloc, sized_realloc, sized_free };
    FILE *list = fopen("t/data/meta/manifest.txt", "r");
    char line[20000], name[96], next[96], what[16], said[240];
    said_beside want;
    imgpix_meta m;
    imgpix_exif read;
    uint8_t turned[sizeof block];
    unsigned long n;
    long ran_out = 0;
    int files = 0, wrong = 0, written = 0, found = 7, have = 0;

    check(list != NULL, "the list of what each file says beside its pixels is there to be read");
    if (!list)
        return;
    imgpix_set_allocator(&sized);
    asked = asked_more = freed = held = unwiped = 0;
    memset(&want, 0, sizeof want);
    name[0] = 0;
    while (fgets(line, sizeof line, list)) {
        if (line[0] == '#' || line[0] == '~' || line[0] == '\n')
            continue;
        if (line[0] == '=') {
            if (sscanf(line, "= %15s %lu", what, &n) < 1)
                continue;
            if (strcmp(what, "exif") == 0)
                want.exif = n;
            else if (strcmp(what, "icc") == 0)
                want.icc = n;
            else if (strcmp(what, "xmp") == 0)
                want.xmp = n;
            else
                want.texts++;
            continue;
        }
        if (sscanf(line, "%95s", next) != 1)
            continue;
        if (have) {
            meta_of(&sized, name, &want, &wrong, &written, &ran_out);
            files++;
        }
        memcpy(name, next, sizeof name);
        memset(&want, 0, sizeof want);
        have = 1;
    }
    fclose(list);
    if (have) {
        meta_of(&sized, name, &want, &wrong, &written, &ran_out);
        files++;
    }
    snprintf(said, sizeof said, "each of %d files says beside its pixels what the list has for it, and is written as %d files that say what their kind holds of that",
             files, written);
    check(wrong == 0 && files >= 41 && written == 5 * files, said);
    snprintf(said, sizeof said, "memory ran out %ld times while they were read and written, and each time the answer was that there was none, with nothing left", ran_out);
    check(wrong == 0 && ran_out > 1000, said);
    if (held != 0 || unwiped != 0 || asked_more != 0)
        printf("# held %d, unwiped %d, asked for as more room %d\n", held, unwiped, asked_more);
    check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, every block that came back had been wiped, and none was asked for as more room");

    /* And by the name of a file, with the allocator that only counts: the
     * room a file is read into is wiped as far as it was read into, which
     * is as far as there was anything in it. */
    {
        imgpix_allocator hooked = { counting_malloc, counting_realloc, counting_free };
        int kept_held = 0;
        long starved = 0;

        imgpix_set_allocator(&hooked);
        wrong = 0;
        meta_file_of("t/data/meta/png-all.png", &wrong, &kept_held, &starved);
        meta_file_of("t/data/meta/jpeg-all.jpg", &wrong, &kept_held, &starved);
        meta_file_of("t/data/meta/gif-all.gif", &wrong, &kept_held, &starved);
        meta_file_of("t/data/meta/webp-all.webp", &wrong, &kept_held, &starved);
        snprintf(said, sizeof said, "four files are read by name for what they say, alone and with their pixels, and with memory that ran out %ld times the answer was that there was none", starved);
        check(wrong == 0 && starved >= 40, said);
        check(kept_held == 0, "and each time all that had been given was given back");
        imgpix_set_allocator(&sized);
        fail_after = -1;
        asked = asked_more = freed = held = unwiped = 0;
    }

    /* ---- every putting of what is said, in its turn the one refused ---- */

    /* Bytes grow at 256 and its doublings, so where a writer begins decides
     * which of its puttings finds no room, as it does for the pixels. Two
     * pixels that say a little of everything, in every form a PNG has for
     * text, written as each kind from each of 600 beginnings with memory
     * that runs out at each asking in turn. A WebP asks for a great deal
     * to work in, and says what it says in a few puttings once its picture
     * is made, so it is begun at the sixty lengths that put the first
     * doubling among those. */
    {
        static const uint8_t two[8] = { 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0xFF };
        static uint8_t profile[132], long_words[600];
        static const uint8_t packet[] = "<x:xmpmeta/>";
        imgpix_text pieces[4];
        imgpix_meta beside;
        imgpix_how how;
        uint8_t *scratch = (uint8_t *)malloc(SCRATCH);
        size_t start;
        int askings = 0, k;

        memset(profile, 0, sizeof profile);
        profile[3] = sizeof profile;
        memcpy(profile + 16, "RGB XYZ ", 8);
        memcpy(profile + 36, "acsp", 4);
        memset(long_words, 'c', sizeof long_words);
        memset(pieces, 0, sizeof pieces);
        pieces[0].keyword = (uint8_t *)"Comment";
        pieces[0].keyword_len = 7;
        pieces[0].text = (uint8_t *)"plain";
        pieces[0].text_len = 5;
        pieces[1].keyword = (uint8_t *)"Title";
        pieces[1].keyword_len = 5;
        pieces[1].text = (uint8_t *)"words";
        pieces[1].text_len = 5;
        pieces[1].language = (uint8_t *)"en";
        pieces[1].language_len = 2;
        pieces[1].translated = (uint8_t *)"Titre";
        pieces[1].translated_len = 5;
        pieces[2].keyword = (uint8_t *)"Comment";
        pieces[2].keyword_len = 7;
        pieces[2].text = long_words;
        pieces[2].text_len = sizeof long_words;
        pieces[3].keyword = (uint8_t *)"Comment";
        pieces[3].keyword_len = 7;
        memset(&beside, 0, sizeof beside);
        beside.exif     = (uint8_t *)block;
        beside.exif_len = sizeof block;
        beside.icc      = profile;
        beside.icc_len  = sizeof profile;
        beside.xmp      = (uint8_t *)packet;
        beside.xmp_len  = sizeof packet - 1;
        beside.text     = pieces;
        beside.texts    = 4;
        wrong = 0;
        fail_after = -1;
        asked = asked_more = freed = held = unwiped = 0;
        for (k = 0; scratch && k < 3; k++) {
            memset(&how, 0, sizeof how);
            how.format  = k == 0 ? IMGPIX_IMAGE_PNG : k == 1 ? IMGPIX_IMAGE_JPEG : IMGPIX_IMAGE_GIF;
            how.meta    = &beside;
            how.fitting = 1;
            for (start = 0; start < 600; start++)
                wrong += starved_from(starved_said, two, 2, 1, &how, start, scratch, &askings) != 0;
        }
        memset(&how, 0, sizeof how);
        how.format  = IMGPIX_IMAGE_WEBP;
        how.meta    = &beside;
        how.fitting = 1;
        for (start = 200; scratch && start < 262; start++)
            wrong += starved_from(starved_said, two, 2, 1, &how, start, scratch, &askings) != 0;
        snprintf(said, sizeof said, "two pixels that say a little of everything, written as each of four kinds from each of many beginnings: memory ran out at each of "
                 "%d askings, and each time what was there before was all that was there", askings);
        check(scratch && wrong == 0 && askings > 10000, said);
        check(held == 0 && unwiped == 0 && asked_more == 0, "nothing is still held, and every block that came back had been wiped");
        /* A writer that is handed nowhere to write says so, whatever it
         * was to say. */
        check(imgpix_webp_write_meta(two, 2, 1, &beside, NULL) == IMGPIX_E_ARGUMENT && imgpix_webp_write_meta(two, 2, 1, NULL, NULL) == IMGPIX_E_ARGUMENT
              && imgpix_png_write_meta(two, 2, 1, &beside, NULL) == IMGPIX_E_ARGUMENT && imgpix_gif_write_meta(two, 2, 1, &beside, NULL) == IMGPIX_E_ARGUMENT,
              "a WebP, a PNG and a GIF that are to say something and have nowhere to be written are the caller's mistake");
        free(scratch);
        fail_after = -1;
        asked = asked_more = freed = held = unwiped = 0;
    }

    /* The pixels and what is said beside them, asked for with a NULL. */
    {
        imgpix_pixels p;

        spoiled(&p);
        check(imgpix_pixels_decode_meta(block, sizeof block, IMGPIX_PIXELS_MOST, &p, NULL) == IMGPIX_E_ARGUMENT,
              "pixels asked for with what is said beside them, and nowhere to put that, are the caller's mistake");
        memset(&m, 0x5A, sizeof m);
        spoiled(&p);
        check(imgpix_pixels_file_meta(NULL, IMGPIX_PIXELS_MOST, &p, &m) == IMGPIX_E_ARGUMENT && cleared(&p) && says_nothing(&m),
              "and so is a file with no name, which leaves nothing in either");
        check(imgpix_pixels_file_meta("t/data/meta/png-all.png", IMGPIX_PIXELS_MOST, NULL, &m) == IMGPIX_E_ARGUMENT
              && imgpix_pixels_file_meta("t/data/meta/png-all.png", IMGPIX_PIXELS_MOST, &p, NULL) == IMGPIX_E_ARGUMENT,
              "and a file with nowhere for its pixels, or nowhere for what it says");
    }

    /* What the engine refuses whatever the file. */
    memset(&m, 0x5A, sizeof m);
    check(imgpix_meta_read(NULL, 4, &m) == IMGPIX_E_ARGUMENT && says_nothing(&m), "no bytes to read are the caller's mistake, and leave nothing");
    check(imgpix_meta_read(block, sizeof block, NULL) == IMGPIX_E_ARGUMENT, "and so is nowhere to put what is found");
    memset(&m, 0x5A, sizeof m);
    check(imgpix_meta_read(block, sizeof block, &m) == IMGPIX_E_IMAGE && says_nothing(&m), "bytes that begin as none of the five kinds are no file of a picture");
    memset(&m, 0x5A, sizeof m);
    check(imgpix_meta_file(NULL, &m) == IMGPIX_E_ARGUMENT && says_nothing(&m) && imgpix_meta_file("t/data/meta/manifest.txt", NULL) == IMGPIX_E_ARGUMENT,
          "a file with no name, or with nowhere to put what it says, is refused");
    errno = 0;
    check(imgpix_meta_file("t/data/meta/no-such-file", &m) == IMGPIX_E_FILE && errno == ENOENT && says_nothing(&m),
          "a file that is not there cannot be read, and the system's reason is kept");
    imgpix_meta_free(NULL);
    check(imgpix_meta_unfit(IMGPIX_IMAGE_BMP, NULL, NULL, NULL) == IMGPIX_FITS && imgpix_meta_fit(IMGPIX_IMAGE_BMP, NULL, IMGPIX_META_EXIF, 0) == IMGPIX_FITS
          && !imgpix_meta_coloured(IMGPIX_IMAGE_PNG, NULL), "nothing to say fits every kind, and is no profile");

    /* An Exif block: read, turned in place, and read again. */
    check(imgpix_exif_read(block, sizeof block, &read) == IMGPIX_OK && read.orientation == 6 && read.iso == 0 && read.make[1] == 0,
          "the least Exif block that says how a picture is turned says 6, and nothing else");
    memcpy(turned, block, sizeof block);
    check(imgpix_exif_turn(turned, sizeof turned, 3, &found) == IMGPIX_OK && found == 1 && turned[18] == 3
          && imgpix_exif_read(turned, sizeof turned, &read) == IMGPIX_OK && read.orientation == 3, "turned to 3 in place, it says 3");
    turned[18] = 6;
    check(memcmp(turned, block, sizeof block) == 0, "and one byte of it was written");
    found = 7;
    check(imgpix_exif_turn(turned, sizeof turned, 9, &found) == IMGPIX_E_ARGUMENT && found == 0 && imgpix_exif_turn(NULL, 8, 1, &found) == IMGPIX_E_ARGUMENT
          && imgpix_exif_turn(turned, sizeof turned, 1, NULL) == IMGPIX_E_ARGUMENT, "a way that is none, no block and nowhere to say what was found are each refused");
    memset(&read, 0x5A, sizeof read);
    check(imgpix_exif_read(turned, 7, &read) == IMGPIX_E_IMAGE && read.orientation == 0 && read.lens[1] == 0 && imgpix_exif_read(NULL, 8, &read) == IMGPIX_E_ARGUMENT
          && imgpix_exif_read(turned, sizeof turned, NULL) == IMGPIX_E_ARGUMENT, "seven bytes are no block and leave noughts, and a NULL is refused");
    check(asked == 0 || held == 0, "none of which holds any memory");

    imgpix_set_allocator(NULL);
    fail_after = -1;
    asked = asked_more = freed = held = unwiped = 0;
}

int main(void)
{
#if !defined(_WIN32)
    /* A decoder that never came back would stop here instead of for ever. */
    alarm(1800);
#endif
    error_checks();
    wipe_checks();
    allocator_checks();
    refusal_checks();
    smoke_checks();
    corpus_checks();
    memory_checks();
    hostile_checks();
    size_checks();
    abi_checks();
    bytes_checks();
    codes_checks();
    deflate_checks();
    png_write_checks();
    bmp_write_checks();
    jpeg_write_checks();
    webp_write_checks();
    palette_checks();
    gif_write_checks();
    stopped_checks();
    direct_checks();
    abi_write_checks();
    meta_checks();

    printf("1..%d\n", ran);
    return failed ? 1 : 0;
}
