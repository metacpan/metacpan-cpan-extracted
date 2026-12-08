/* The engine built and run with no perl: `make ctest`. */
#if !defined(_WIN32) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE 1
#endif

/* First, before any header of the system's: where a file's place is counted
 * in 32 bits unless 64 are asked for, this is what asks, and a harness that
 * did not could not so much as list a directory of a disk of today. */
#include "piclock/config.h"

#include "piclock/piclock.h"
#include "piclock/abi.h"
#include "piclock/archive.h"
#include "piclock/argon2id.h"
#include "piclock/base64.h"
#include "piclock/blake2b.h"
#include "piclock/calibrate.h"
#include "piclock/clicks.h"
#include "piclock/container.h"
#include "piclock/image.h"
#include "piclock/keys.h"
#include "piclock/lz4.h"
#include "piclock/password.h"
#include "piclock/picker.h"
#include "piclock/pixels.h"
#include "piclock/primitives.h"
#include "piclock/random.h"
#include "piclock/stream.h"
#include "piclock/wipe.h"
#include "piclock/xchacha20poly1305.h"

/* Crypt::Symmetric::Primitives from its own sources, which `make ctest`
 * compiles beside these: its table, since there is no perl here to ask it
 * of, and its allocator, since the memory of a derivation is its. */
#include "symprim/symprim.h"
#include "symprim/abi.h"

/* And Image::Pixels the same way, for the same two reasons: its table, and
 * its allocator, since the memory of a picture's pixels is its. */
#include "imgpix/imgpix.h"
#include "imgpix/abi.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#define TREE_ON_DISK 1
#include <dirent.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#if !defined(MAP_ANON) && defined(MAP_ANONYMOUS)
#define MAP_ANON MAP_ANONYMOUS
#endif
#endif

#if defined(__GNUC__)
#define NOINLINE __attribute__((noinline))
#else
#define NOINLINE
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

static int fail_after = -1;

static void *counting_malloc(size_t size)
{
    if (fail_after == 0)
        return NULL;
    if (fail_after > 0)
        fail_after--;
    return malloc(size);
}

/* Memory is asked for in three places: by this engine, by a derivation,
 * whose memory is that of Crypt::Symmetric::Primitives, and by a decoder,
 * whose memory is that of Image::Pixels. A check that counts what is asked
 * for, or refuses it, does not care which of them asked, so all are
 * replaced together. NULL puts them all back. */
static void both_allocators(const piclock_allocator *given)
{
    symprim_allocator theirs;
    imgpix_allocator  drawn;

    piclock_set_allocator(given);
    if (!given) {
        symprim_set_allocator(NULL);
        imgpix_set_allocator(NULL);
        return;
    }
    theirs.malloc  = given->malloc;
    theirs.realloc = given->realloc;
    theirs.free    = given->free;
    symprim_set_allocator(&theirs);
    drawn.malloc  = given->malloc;
    drawn.realloc = given->realloc;
    drawn.free    = given->free;
    imgpix_set_allocator(&drawn);
}

static int is_hex(const unsigned char *bytes, size_t len, const char *hex)
{
    static const char digits[] = "0123456789abcdef";
    size_t i;

    for (i = 0; i < len; i++)
        if (digits[bytes[i] >> 4] != hex[2 * i] || digits[bytes[i] & 15] != hex[2 * i + 1])
            return 0;
    return hex[2 * len] == 0;
}

/* ---- LZ4 ---------------------------------------------------------------- */

#define FENCE 24

/* A buffer of n bytes with a fence either side, so a write outside it shows
 * without a sanitizer. */
static unsigned char *fenced(size_t n)
{
    unsigned char *p = (unsigned char *)malloc(n + 2 * FENCE);
    if (!p) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    memset(p, 0xC3, n + 2 * FENCE);
    return p + FENCE;
}

static int fence_stands(const unsigned char *b, size_t n)
{
    size_t i;
    int ok = 1;
    for (i = 1; i <= FENCE; i++)
        ok &= *(b - i) == 0xC3;
    for (i = 0; i < FENCE; i++)
        ok &= b[n + i] == 0xC3;
    return ok;
}

static void unfence(unsigned char *b)
{
    free(b - FENCE);
}

/* n bytes that end where memory the process may not touch begins. A read or
 * a write one byte past them stops the program there, sanitizer or no. On a
 * system with no such page it is a plain allocation of n bytes. */
typedef struct {
    unsigned char *bytes;
    unsigned char *base;
    size_t size;
} edge;

static edge edged(size_t n)
{
    edge e;
#ifdef MAP_ANON
    size_t page = (size_t)sysconf(_SC_PAGESIZE);
    size_t body = n ? (n + page - 1) / page * page : page;
    void *p = mmap(NULL, body + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);

    if (p == MAP_FAILED || mprotect((unsigned char *)p + body, page, PROT_NONE) != 0) {
        printf("Bail out! no guarded memory\n");
        exit(2);
    }
    e.base = (unsigned char *)p;
    e.size = body + page;
    e.bytes = e.base + body - n;
#else
    e.base = (unsigned char *)malloc(n ? n : 1);
    if (!e.base) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    e.size = 0;
    e.bytes = e.base;
#endif
    return e;
}

static edge edged_copy(const unsigned char *from, size_t n)
{
    edge e = edged(n);
    if (n)
        memcpy(e.bytes, from, n);
    return e;
}

static void unedged(edge e)
{
#ifdef MAP_ANON
    munmap(e.base, e.size);
#else
    free(e.base);
#endif
}

static uint32_t lz4_seed;

static unsigned lz4_next(void)
{
    lz4_seed = lz4_seed * 1103515245u + 12345u;
    return (lz4_seed >> 16) & 0xff;
}

#define LZ4_KINDS 7

static void lz4_fill(unsigned char *b, size_t n, int kind)
{
    static const char *const words[] = { "the ", "lock ", "picture ", "click ", "and ", "a ", "of ", "directory " };
    size_t i = 0, j, back, run;

    lz4_seed = (uint32_t)(n * 2654435761u + (unsigned)kind);
    switch (kind) {
    case 0: memset(b, 0, n); break;
    case 1: memset(b, 'A', n); break;
    case 2: for (i = 0; i < n; i++) b[i] = (unsigned char)("abc"[i % 3]); break;
    case 3: for (i = 0; i < n; i++) b[i] = (unsigned char)(i % 7 * 31); break;
    case 4: for (i = 0; i < n; i++) b[i] = (unsigned char)lz4_next(); break;
    case 5:
        while (i < n) {
            const char *w = words[lz4_next() % 8];
            for (j = 0; w[j] && i < n; j++)
                b[i++] = (unsigned char)w[j];
        }
        break;
    default:
        while (i < n) {
            if (i > 8 && lz4_next() % 3 == 0) {
                back = 1 + lz4_next() % (i < 200 ? i : 200);
                run = 4 + lz4_next() % 40;
                for (j = 0; j < run && i < n; j++, i++)
                    b[i] = b[i - back];
            } else {
                b[i++] = (unsigned char)lz4_next();
            }
        }
    }
}

/* Leaves every word of a long stretch of stack holding value, where the
 * locals of the next call will lie. */
static NOINLINE void scribble32(uint32_t value)
{
    volatile uint32_t frame[12000];
    size_t i;
    for (i = 0; i < sizeof frame / sizeof frame[0]; i++)
        frame[i] = value;
}

/* 13 bytes is the least a block with a match can hold: one literal, a match
 * of 7 on it, and the 5 literals a block ends with. */
static const unsigned char lz4_least[] = { 0x13, 'a', 1, 0, 0x50, 'b', 'c', 'd', 'e', 'f' };

/* "hXYZ" is here twice, the first time across the end of a match, at 15. */
static const unsigned char lz4_seen_twice[] = "abcdefghabcdefghXYZ0123456789!@#$%^&*()hXYZABCDEFGHIJKLMNOP";

static void lz4_checks(void)
{
    static const size_t big[] = { 4096, 65535, 65536, 65537, 70000 };
    static const size_t apart[] = { 65535, 65536, 66100 };
    unsigned char *block, *out, *second;
    unsigned char scratch[80], other[80];
    edge in, again, small, hostile, outs[6];
    size_t n, cap, size, twice, i, value, c, claims[6], sizes[3];
    int kind, code, k;
    int round = 1, bounded = 1, fences = 1, tiny = 1, sweep = 1, same = 1, verdicts = 1, cut = 1, grown = 1, far = 1;
    long cases = 0, hostile_cases = 0;

    check(piclock_lz4_bound(0) == 16 && piclock_lz4_bound(254) == 270 && piclock_lz4_bound(255) == 272,
          "lz4 bound is len + len / 255 + 16");
    check(piclock_lz4_bound(PICLOCK_LZ4_MAX_INPUT) == (size_t)PICLOCK_LZ4_MAX_INPUT + PICLOCK_LZ4_MAX_INPUT / 255 + 16
          && piclock_lz4_bound((size_t)PICLOCK_LZ4_MAX_INPUT + 1) == 0, "and is 0 past the longest input");
    check(piclock_lz4_plausible(1, 0) && piclock_lz4_plausible(1, 254) && !piclock_lz4_plausible(1, 255)
          && piclock_lz4_plausible(2, 509) && !piclock_lz4_plausible(2, 510),
          "a block cannot hold 255 times its own length");
    check(!piclock_lz4_plausible(0, 0) && piclock_lz4_plausible(16, 0) && !piclock_lz4_plausible(17, 0)
          && piclock_lz4_plausible(272, 255) && !piclock_lz4_plausible(273, 255),
          "or be empty, or be longer than the bound for what it holds");
    check(piclock_lz4_plausible((size_t)PICLOCK_LZ4_MAX_INPUT, PICLOCK_LZ4_MAX_INPUT)
          && !piclock_lz4_plausible((size_t)PICLOCK_LZ4_MAX_INPUT, (size_t)PICLOCK_LZ4_MAX_INPUT + 1),
          "or hold more than the longest input");
    /* The input is memory that may not be read at all, so a compressor with
     * no maximum stops the program here and does not merely run out of
     * room. */
    in = edged(0);
    check(piclock_lz4_compress(in.bytes, (size_t)PICLOCK_LZ4_MAX_INPUT + 1, other, sizeof other) == 0,
          "an input past the longest is refused before a byte of it is read");
    unedged(in);

    for (kind = 0; kind < LZ4_KINDS; kind++) {
        for (i = 0; i < 301 + sizeof big / sizeof big[0]; i++) {
            n = i < 301 ? i : big[i - 301];
            cap = piclock_lz4_bound(n);
            in = edged(n);
            lz4_fill(in.bytes, n, kind);
            block = fenced(cap);
            size = piclock_lz4_compress(in.bytes, n, block, cap);
            bounded &= size >= 1 && size <= cap;
            fences &= fence_stands(block, cap);
            if (n < 13)
                tiny &= size == n + 1 && block[0] == (n << 4) && memcmp(block + 1, in.bytes, n) == 0;

            again = edged_copy(block, size);
            out = fenced(n);
            code = size ? piclock_lz4_decompress(again.bytes, size, out, n) : PICLOCK_E_DAMAGED;
            round &= code == PICLOCK_OK && memcmp(out, in.bytes, n) == 0;
            fences &= fence_stands(out, n);
            cases++;

            if (n == 300 || n == 65536) {
                scribble32((uint32_t)(n / 3));
                second = fenced(cap);
                twice = piclock_lz4_compress(in.bytes, n, second, cap);
                same &= twice == size && memcmp(second, block, size) == 0;
                unfence(second);
            }
            if (kind < 6 && (n == 0 || n == 1 || n == 13 || n == 40 || n == 300)) {
                for (c = 0; c <= size + 2; c++) {
                    small = edged(c);
                    twice = piclock_lz4_compress(in.bytes, n, small.bytes, c);
                    sweep &= c < size ? twice == 0 : (twice == size && memcmp(small.bytes, block, size) == 0);
                    unedged(small);
                }
            }
            if (n == 3 || n == 13 || n == 18 || n == 33 || n == 48) {
                for (c = 0; c < size; c++) {
                    small = edged_copy(block, c);
                    cut &= piclock_lz4_decompress(small.bytes, c, out, n) == PICLOCK_E_DAMAGED;
                    unedged(small);
                }
                small = edged(size + 1);
                memcpy(small.bytes, block, size);
                small.bytes[size] = 0;
                grown &= piclock_lz4_decompress(small.bytes, size + 1, out, n) == PICLOCK_E_DAMAGED;
                unedged(small);

                claims[0] = n;
                claims[1] = n - 1;
                claims[2] = n + 1;
                claims[3] = 0;
                claims[4] = 12;
                claims[5] = 13;
                for (k = 0; k < 6; k++)
                    outs[k] = edged(claims[k]);
                hostile = edged_copy(block, size);
                for (c = 0; c < size; c++) {
                    for (value = 0; value < 256; value++) {
                        hostile.bytes[c] = (unsigned char)value;
                        for (k = 0; k < 6; k++) {
                            code = piclock_lz4_decompress(hostile.bytes, size, outs[k].bytes, claims[k]);
                            verdicts &= code == PICLOCK_OK || code == PICLOCK_E_DAMAGED;
                            if (value == block[c])
                                verdicts &= claims[k] == n
                                    ? code == PICLOCK_OK && memcmp(outs[k].bytes, in.bytes, n) == 0
                                    : code == PICLOCK_E_DAMAGED;
                            hostile_cases++;
                        }
                    }
                    hostile.bytes[c] = block[c];
                }
                unedged(hostile);
                for (k = 0; k < 6; k++)
                    unedged(outs[k]);
            }
            unedged(again);
            unfence(out);
            unfence(block);
            unedged(in);
        }
    }
    printf("# lz4: %ld inputs round tripped, %ld hostile decodes\n", cases, hostile_cases);
#ifndef MAP_ANON
    printf("# lz4: no guard pages on this system, so a read past a buffer would not be seen\n");
#endif
    check(round, "lz4 gives back every input it is given");
    check(bounded, "a block is never longer than the bound");
    check(tiny, "an input under 13 bytes is one run of literals, and nothing is the byte 0");
    check(sweep, "a smaller cap gives the same block or none, and none exactly when it does not fit");
    check(same, "the same input gives the same block over a dirtied stack");
    check(cut, "every block cut short is refused");
    check(grown, "a block with a byte added is refused");
    check(verdicts, "every byte of a block set to every value decodes or is refused, and nothing else");
    check(fences, "nothing is written outside a buffer by any of it");

    /* 100 bytes, a long run of zeros, and the 100 bytes again. A match
     * reaches back 65535 bytes and no further. */
    for (k = 0; k < 3; k++) {
        n = apart[k] + 100;
        cap = piclock_lz4_bound(n);
        in = edged(n);
        lz4_seed = 77;
        for (i = 0; i < 100; i++)
            in.bytes[i] = (unsigned char)(1 + lz4_next() % 255);
        memset(in.bytes + 100, 0, apart[k] - 100);
        memcpy(in.bytes + apart[k], in.bytes, 100);
        block = fenced(cap);
        out = fenced(n);
        sizes[k] = piclock_lz4_compress(in.bytes, n, block, cap);
        far &= sizes[k] && piclock_lz4_decompress(block, sizes[k], out, n) == PICLOCK_OK
            && memcmp(out, in.bytes, n) == 0 && fence_stands(block, cap) && fence_stands(out, n);
        unfence(out);
        unfence(block);
        unedged(in);
    }
    check(far, "a repeat at the edge of a match's reach, and past it, comes back");
    check(sizes[1] > sizes[0] + 80 && sizes[2] > sizes[0] + 80, "65535 bytes back is matched and 65536 is not");

    /* Every check above sets one call against another on this machine, so a
     * build that hashed its bytes another way round, or by another number,
     * would pass them all. This block is big enough for that to show, and is
     * the same on every machine. */
    n = 65536;
    cap = piclock_lz4_bound(n);
    in = edged(n);
    lz4_fill(in.bytes, n, 6);
    block = fenced(cap);
    size = piclock_lz4_compress(in.bytes, n, block, cap);
    piclock_blake2b(other, 16, block, size, NULL, 0);
    check(size == 21861 && is_hex(other, 16, "9b50ae30ee5fb2615a495f1fed0ff19f"),
          "a pinned 64 KiB block is the same bytes here as everywhere");
    unfence(block);
    unedged(in);

    /* The table is cleared on every call. A stale entry cannot make a block
     * wrong, because every candidate is compared with the data, but it can
     * make it different. An entry left at 15 would find "hXYZ" the second
     * time it comes. A clean table has never seen it: 15 lay inside a match
     * and was never entered. */
    n = sizeof lz4_seen_twice - 1;
    scribble32(0);
    size = piclock_lz4_compress(lz4_seen_twice, n, scratch, sizeof scratch);
    scribble32(15);
    twice = piclock_lz4_compress(lz4_seen_twice, n, other, sizeof other);
    check(size && size == twice && memcmp(scratch, other, size) == 0,
          "a table left dirty by an earlier call changes nothing");

    /* And with a real call before it: one whose data has "hXYZ" at 15, so
     * that a table kept from call to call would find it there. The block is
     * held to the bytes it has always been, not to another run of this
     * compressor. */
    {
        static const unsigned char before[] = "...............hXYZqwertyuiopasdfghjklz";
        static const unsigned char alone[56] = {
            0x84, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x08, 0x00, 0xf0, 0x1c, 0x58,
            0x59, 0x5a, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x21, 0x40,
            0x23, 0x24, 0x25, 0x5e, 0x26, 0x2a, 0x28, 0x29, 0x68, 0x58, 0x59, 0x5a, 0x41, 0x42,
            0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x4b, 0x4c, 0x4d, 0x4e, 0x4f, 0x50
        };
        unsigned char spare[80];

        twice = piclock_lz4_compress(before, sizeof before - 1, spare, sizeof spare);
        size  = piclock_lz4_compress(lz4_seen_twice, n, other, sizeof other);
        check(twice && size == sizeof alone && memcmp(other, alone, sizeof alone) == 0,
              "nor does the call before it: the block is the one these bytes give alone");
    }

    out = fenced(13);
    check(piclock_lz4_decompress(lz4_least, sizeof lz4_least, out, 13) == PICLOCK_OK
          && memcmp(out, "aaaaaaaabcdef", 13) == 0 && fence_stands(out, 13), "the least block with a match decodes");
    check(piclock_lz4_decompress(lz4_least, sizeof lz4_least, out, 12) == PICLOCK_E_DAMAGED
          && piclock_lz4_decompress(lz4_least, sizeof lz4_least, out, 14) == PICLOCK_E_DAMAGED, "but not to another length");

    memcpy(scratch, lz4_least, sizeof lz4_least);
    scratch[2] = 0;
    memset(out, 0x5A, 13);
    check(piclock_lz4_decompress(scratch, sizeof lz4_least, out, 13) == PICLOCK_E_DAMAGED, "offset 0 is refused");
    check(out[0] == 'a' && out[1] == 0x5A && out[12] == 0x5A, "and nothing is copied for it");
    scratch[2] = 2;
    check(piclock_lz4_decompress(scratch, sizeof lz4_least, out, 13) == PICLOCK_E_DAMAGED, "an offset before the start is refused");
    memcpy(scratch, lz4_least, sizeof lz4_least);
    scratch[4] = 0x5F;
    memset(out, 0, 13);
    check(piclock_lz4_decompress(scratch, sizeof lz4_least, out, 13) == PICLOCK_OK
          && memcmp(out, "aaaaaaaabcdef", 13) == 0, "the spare half of the last token is ignored");
    {
        static const unsigned char late[] = { 0x12, 'a', 1, 0, 0x50, 'b', 'c', 'd', 'e', 'f' };
        static const unsigned char tight[] = { 0x14, 'a', 1, 0, 0x40, 'b', 'c', 'd', 'e' };
        static const unsigned char pair[] = { 0x25, 'a', 'b', 2, 0, 0x50, 'c', 'd', 'e', 'f', 'g' };
        check(piclock_lz4_decompress(late, sizeof late, out, 12) == PICLOCK_E_DAMAGED,
              "a match starting 11 bytes from the end is refused");
        check(piclock_lz4_decompress(tight, sizeof tight, out, 13) == PICLOCK_E_DAMAGED,
              "a match stopping 4 bytes from the end is refused");
        unfence(out);
        out = fenced(16);
        check(piclock_lz4_decompress(pair, sizeof pair, out, 16) == PICLOCK_OK
              && memcmp(out, "abababababacdefg", 16) == 0, "a match longer than its offset repeats what it copies");
    }
    check(piclock_lz4_decompress((const unsigned char *)"", 0, out, 0) == PICLOCK_E_DAMAGED, "no bytes at all are not a block");
    check(piclock_lz4_decompress((const unsigned char *)"\x0f", 1, out, 0) == PICLOCK_E_DAMAGED
          && piclock_lz4_decompress((const unsigned char *)"\x01", 1, out, 0) == PICLOCK_E_DAMAGED
          && piclock_lz4_decompress((const unsigned char *)"\0\0", 2, out, 0) == PICLOCK_E_DAMAGED
          && piclock_lz4_decompress((const unsigned char *)"\0", 1, out, 0) == PICLOCK_OK, "nothing is the byte 0 and no other");
    check(piclock_lz4_decompress(lz4_least, sizeof lz4_least, out, (size_t)PICLOCK_LZ4_MAX_INPUT + 1) == PICLOCK_E_DAMAGED,
          "a length past the longest is refused");
    unfence(out);

    /* That block is too short to claim so much whatever the maximum is. This
     * one is long enough: one literal, then a match whose length runs on to
     * the end. Only the maximum refuses it, and it is given nowhere to
     * write, so a decoder with no maximum stops the program at its first
     * byte. */
    {
        size_t long_len = ((size_t)PICLOCK_LZ4_MAX_INPUT + 1) / 255 + 8;
        unsigned char *long_block = (unsigned char *)malloc(long_len);
        edge nowhere = edged(0);

        if (!long_block) {
            printf("Bail out! no memory\n");
            exit(2);
        }
        memset(long_block, 0xFF, long_len);
        long_block[0] = 0x1F;
        long_block[1] = 'a';
        long_block[2] = 1;
        long_block[3] = 0;
        check(piclock_lz4_plausible(long_len, PICLOCK_LZ4_MAX_INPUT)
              && !piclock_lz4_plausible(long_len, (size_t)PICLOCK_LZ4_MAX_INPUT + 1)
              && piclock_lz4_decompress(long_block, long_len, nowhere.bytes, (size_t)PICLOCK_LZ4_MAX_INPUT + 1) == PICLOCK_E_DAMAGED,
              "and so it is for a block long enough to hold that much, before a byte is written");
        unedged(nowhere);
        free(long_block);
    }

    check(piclock_lz4_compress(NULL, 0, scratch, 1) == 1 && scratch[0] == 0
          && piclock_lz4_compress(NULL, 0, NULL, 0) == 0
          && piclock_lz4_decompress(NULL, 0, NULL, 0) == PICLOCK_E_DAMAGED
          && piclock_lz4_decompress(scratch, 1, NULL, 0) == PICLOCK_OK,
          "a pointer may be NULL where its length is 0");

    /* Two blocks a decoder accepts only if its lengths wrap at 32 bits. In
     * the first a literal length is carried past the top by 16843009 bytes
     * of 255 and comes back as 14. In the second a match length comes back
     * as 269. Each is then a whole block for the length claimed. */
    {
        const size_t carry = 16843009, rest = 66052;
        const size_t first = 1 + carry + 1 + 14 + 2 + rest + 1 + 1 + 5;
        const size_t other = 1 + 1 + 2 + carry + 1 + 1 + 2 + rest + 1 + 1 + 5;
        unsigned char *wrap = (unsigned char *)malloc(other > first ? other : first);
        unsigned char *room = (unsigned char *)malloc(16843554);
        size_t at;

        if (!wrap || !room) {
            printf("# lz4: no memory for the two 16 MiB blocks, so they were not tried\n");
        } else {
            at = 0;
            wrap[at++] = 0xFF;
            memset(wrap + at, 0xFF, carry); at += carry;
            wrap[at++] = 0x00;
            memset(wrap + at, 'l', 14); at += 14;
            wrap[at++] = 0x01; wrap[at++] = 0x00;
            memset(wrap + at, 0xFF, rest); at += rest;
            wrap[at++] = 0x00;
            wrap[at++] = 0x50;
            memset(wrap + at, 't', 5); at += 5;
            check(at == first && piclock_lz4_plausible(first, 16843298)
                  && piclock_lz4_decompress(wrap, first, room, 16843298) == PICLOCK_E_DAMAGED,
                  "a literal length carried past 32 bits is not taken for a small one");

            at = 0;
            wrap[at++] = 0x1F;
            wrap[at++] = 'l';
            wrap[at++] = 0x01; wrap[at++] = 0x00;
            memset(wrap + at, 0xFF, carry); at += carry;
            wrap[at++] = 0xFB;
            wrap[at++] = 0x0F;
            wrap[at++] = 0x01; wrap[at++] = 0x00;
            memset(wrap + at, 0xFF, rest); at += rest;
            wrap[at++] = 0x00;
            wrap[at++] = 0x50;
            memset(wrap + at, 't', 5); at += 5;
            check(at == other && piclock_lz4_plausible(other, 16843554)
                  && piclock_lz4_decompress(wrap, other, room, 16843554) == PICLOCK_E_DAMAGED,
                  "nor is a match length");
        }
        free(wrap);
        free(room);
    }
}

/* ---- the image ---------------------------------------------------------- */

typedef struct {
    const char *name;
    const unsigned char *bytes;
    size_t len;
    int format;
    uint32_t width, height;
    int orientation;
} image_case;

static const unsigned char img_png[] = {
    0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 'I', 'H', 'D', 'R',
    0, 0, 0, 7, 0, 0, 1, 3, 8, 2, 0, 0, 0, 0xAA, 0xBB, 0xCC, 0xDD, 'r', 'e', 's', 't'
};
static const unsigned char img_png_most[] = {
    0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 'I', 'H', 'D', 'R',
    1, 0, 0, 0, 0, 0, 0, 1
};
static const unsigned char img_gif[] = { 'G', 'I', 'F', '8', '9', 'a', 0x2C, 0x01, 0x02, 0x00, 0x80, 0, 0 };
static const unsigned char img_gif87[] = { 'G', 'I', 'F', '8', '7', 'a', 0x05, 0x00, 0x09, 0x02 };
static const unsigned char img_bmp_core[] = {
    'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 26, 0, 0, 0, 12, 0, 0, 0, 0x34, 0x12, 0xFF, 0xFF, 1, 0, 24, 0
};
static const unsigned char img_bmp_info[] = {
    'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0, 9, 0, 0, 0, 4, 0, 0, 0, 1, 0, 24, 0
};
static const unsigned char img_bmp_down[] = {
    'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 138, 0, 0, 0, 124, 0, 0, 0, 9, 0, 0, 0, 0xFC, 0xFF, 0xFF, 0xFF, 1, 0
};
static const unsigned char img_webp_lossy[] = {
    'R', 'I', 'F', 'F', 40, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', ' ', 20, 0, 0, 0,
    0x30, 0x01, 0x00, 0x9D, 0x01, 0x2A, 0x0B, 0x40, 0x05, 0xC0, 0, 0
};
static const unsigned char img_webp_lossless[] = {
    'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'L', 10, 0, 0, 0,
    0x2F, 0x24, 0x00, 0x05, 0x00, 0
};
static const unsigned char img_webp_wide[] = {
    'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'X', 10, 0, 0, 0,
    0x10, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x02, 0x00, 0x00
};
/* A JFIF header, an Exif block turning it 6, a comment, fill bytes, and a
 * frame header of 9 by 5. Inside the Exif block, after the directory, sit
 * the bytes of another frame header, as a thumbnail's would. */
static const unsigned char img_jpeg[] = {
    0xFF, 0xD8,
    0xFF, 0xE0, 0x00, 0x07, 'J', 'F', 'I', 'F', 0,
    0xFF, 0xE1, 0x00, 0x2D, 'E', 'x', 'i', 'f', 0, 0,
        'I', 'I', 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00,
        0x01, 0x00,
        0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00,
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x63, 0x00, 0x58, 0x01, 0x01,
    0xFF, 0xFE, 0x00, 0x04, 'h', 'i',
    0xFF, 0xFF, 0xFF, 0xC2, 0x00, 0x0B, 0x08, 0x00, 0x05, 0x00, 0x09, 0x01, 0x01, 0x11, 0x00,
    0xFF, 0xD9
};
/* The same block with its numbers the other way round, turning it 8. */
static const unsigned char img_jpeg_big[] = {
    0xFF, 0xD8,
    0xFF, 0xE1, 0x00, 0x22, 'E', 'x', 'i', 'f', 0, 0,
        'M', 'M', 0x00, 0x2A, 0x00, 0x00, 0x00, 0x0A,
        0xEE, 0xEE,
        0x00, 0x01,
        0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, 0x08, 0x00, 0x00,
        0x00, 0x00,
    0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x01, 0x00, 0x02, 0x01, 0x01, 0x01, 0x11, 0x00
};

#define JPEG_FRAME 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x05, 0x00, 0x09, 0x01, 0x01, 0x11, 0x00
#define EXIF_HEAD(low, high) 0xFF, 0xE1, high, low, 'E', 'x', 'i', 'f', 0
#define TIFF_HEAD(first) 'I', 'I', 0x2A, 0x00, first, 0x00, 0x00, 0x00
#define TURNING(way) 0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, way, 0x00, 0x00, 0x00

/* Two Exif blocks, turning it 6 and then 3: the first decides. */
static const unsigned char img_jpeg_two[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x1E, 0), 0, TIFF_HEAD(8), 0x01, 0x00, TURNING(6),
    EXIF_HEAD(0x1E, 0), 0, TIFF_HEAD(8), 0x01, 0x00, TURNING(3),
    JPEG_FRAME
};
/* A block that says Exif and then a zero and a one is not an Exif block, so
 * the next one is the first. */
static const unsigned char img_jpeg_almost[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x1E, 0), 1, TIFF_HEAD(8), 0x01, 0x00, TURNING(3),
    EXIF_HEAD(0x1E, 0), 0, TIFF_HEAD(8), 0x01, 0x00, TURNING(6),
    JPEG_FRAME
};
/* A directory said to begin at 4, inside the header: not believed. */
static const unsigned char img_jpeg_low[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x1E, 0), 0, TIFF_HEAD(4), 0x01, 0x00, TURNING(6),
    JPEG_FRAME
};
/* A directory of one entry that is not the turning, with the turning lying
 * after it where a second entry would be. */
static const unsigned char img_jpeg_after[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x2A, 0), 0, TIFF_HEAD(8), 0x01, 0x00,
        0x0F, 0x01, 0x02, 0x00, 0x01, 0x00, 0x00, 0x00, 'x', 0x00, 0x00, 0x00,
        TURNING(6),
    JPEG_FRAME
};
/* A directory that says it has 900 entries in a block with room for one.
 * Entries are read in order, and the first is the turning. */
static const unsigned char img_jpeg_many[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x1E, 0), 0, TIFF_HEAD(8), 0x84, 0x03, TURNING(6),
    JPEG_FRAME
};

/* A directory of two entries in a block that ends five bytes into the second,
 * which would have been the turning. */
static const unsigned char img_jpeg_cut[] = {
    0xFF, 0xD8,
    EXIF_HEAD(0x23, 0), 0, TIFF_HEAD(8), 0x02, 0x00,
        0x0F, 0x01, 0x02, 0x00, 0x01, 0x00, 0x00, 0x00, 'x', 0x00, 0x00, 0x00,
        0x12, 0x01, 0x03, 0x00, 0x01,
    JPEG_FRAME
};

#define IMG(name, bytes, format, w, h, o) { name, bytes, sizeof bytes, format, w, h, o }

static const image_case image_cases[] = {
    IMG("a PNG", img_png, PICLOCK_IMAGE_PNG, 7, 259, 0),
    IMG("a PNG as wide as any image may be", img_png_most, PICLOCK_IMAGE_PNG, 16777216, 1, 0),
    IMG("a GIF89a", img_gif, PICLOCK_IMAGE_GIF, 300, 2, 0),
    IMG("a GIF87a", img_gif87, PICLOCK_IMAGE_GIF, 5, 521, 0),
    IMG("a BMP with a 12 byte header", img_bmp_core, PICLOCK_IMAGE_BMP, 0x1234, 0xFFFF, 0),
    IMG("a BMP with a 40 byte header", img_bmp_info, PICLOCK_IMAGE_BMP, 9, 4, 0),
    IMG("a BMP stored top down", img_bmp_down, PICLOCK_IMAGE_BMP, 9, 4, 0),
    IMG("a lossy WebP", img_webp_lossy, PICLOCK_IMAGE_WEBP, 11, 5, 0),
    IMG("a lossless WebP", img_webp_lossless, PICLOCK_IMAGE_WEBP, 37, 21, 0),
    IMG("a WebP with the widest canvas", img_webp_wide, PICLOCK_IMAGE_WEBP, 16777216, 3, 0),
    IMG("a JPEG", img_jpeg, PICLOCK_IMAGE_JPEG, 9, 5, 6),
    IMG("a JPEG with a big-endian Exif block", img_jpeg_big, PICLOCK_IMAGE_JPEG, 513, 256, 8),
    IMG("a JPEG with two Exif blocks", img_jpeg_two, PICLOCK_IMAGE_JPEG, 9, 5, 6),
    IMG("a JPEG whose first block only looks like Exif", img_jpeg_almost, PICLOCK_IMAGE_JPEG, 9, 5, 6),
    IMG("a JPEG whose directory is said to lie in its own header", img_jpeg_low, PICLOCK_IMAGE_JPEG, 9, 5, 0),
    IMG("a JPEG with a turning past the end of its directory", img_jpeg_after, PICLOCK_IMAGE_JPEG, 9, 5, 0),
    IMG("a JPEG whose directory claims more entries than fit", img_jpeg_many, PICLOCK_IMAGE_JPEG, 9, 5, 6),
    IMG("a JPEG whose directory ends before its second entry", img_jpeg_cut, PICLOCK_IMAGE_JPEG, 9, 5, 0)
};

/* Feeds the bytes in pieces, each piece in memory that ends at a page the
 * process may not touch, so a read past a piece stops the run. */
/* The hash of an image worked out again here: BLAKE2b, personalised. */
static void image_hash_by_hand(const unsigned char *bytes, size_t len, unsigned char *out)
{
    piclock_blake2b_state state;
    unsigned char personal[16];

    memset(personal, 0, sizeof personal);
    memcpy(personal, "piclock image", 13);
    piclock_blake2b_init(&state, 64, NULL, 0, NULL, personal);
    piclock_blake2b_update(&state, bytes, len);
    piclock_blake2b_final(&state, out);
}

static int image_read(const unsigned char *bytes, size_t len, size_t piece,
                      unsigned char *hash, piclock_image_info *info)
{
    piclock_image_reader reader;
    size_t at, n;
    edge part;

    piclock_image_begin(&reader);
    for (at = 0; at < len; at += n) {
        n = len - at < piece ? len - at : piece;
        part = edged_copy(bytes + at, n);
        piclock_image_feed(&reader, part.bytes, n);
        unedged(part);
    }
    return piclock_image_end(&reader, hash, info);
}

static int image_is(const piclock_image_info *info, int code, const image_case *want)
{
    return code == PICLOCK_OK && info->format == want->format && info->width == want->width
        && info->height == want->height && info->orientation == want->orientation;
}

/* An allocator that hands out zeroed blocks and, when one comes back, says
 * whether it is still all zeros. A buffer that held a file and was not wiped
 * is seen. It remembers the size of the last block it gave. */
static size_t held_size;
static int came_back_dirty;

static void *zeroed_malloc(size_t size)
{
    held_size = size;
    return calloc(1, size ? size : 1);
}

static void zeroed_free(void *p)
{
    size_t i;

    if (p)
        for (i = 0; i < held_size; i++)
            came_back_dirty |= ((const unsigned char *)p)[i] != 0;
    free(p);
}

static void image_checks(void)
{
    static const char png_hash_hex[] =
        "a966ca1063f76377717ac00c020a3f17913bf463fd0a5866505c74824397cf0dfde98ff67cca3560459d5062980d3a251c6998e784e6e4880b03567e9c576f78";
    unsigned char want_plain[64], want_other[64];
    static const unsigned char refused_png_first[] = {
        0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 'I', 'D', 'A', 'T', 0, 0, 0, 7, 0, 0, 0, 3
    };
    static const unsigned char refused_png_length[] = {
        0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 14, 'I', 'H', 'D', 'R', 0, 0, 0, 7, 0, 0, 0, 3
    };
    static const unsigned char refused_png_zero[] = {
        0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 'I', 'H', 'D', 'R', 0, 0, 0, 0, 0, 0, 0, 3
    };
    static const unsigned char refused_png_wide[] = {
        0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 'I', 'H', 'D', 'R', 1, 0, 0, 1, 0, 0, 0, 3
    };
    static const unsigned char refused_bmp_low[] = {
        'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0, 9, 0, 0, 0, 0x00, 0x00, 0x00, 0x80, 1, 0
    };
    static const unsigned char refused_bmp_back[] = {
        'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0, 0xF7, 0xFF, 0xFF, 0xFF, 4, 0, 0, 0, 1, 0
    };
    static const unsigned char refused_bmp_size[] = {
        'B', 'M', 1, 2, 3, 4, 0, 0, 0, 0, 54, 0, 0, 0, 41, 0, 0, 0, 9, 0, 0, 0, 4, 0, 0, 0, 1, 0
    };
    static const unsigned char refused_webp_between[] = {
        'R', 'I', 'F', 'F', 40, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', ' ', 20, 0, 0, 0,
        0x31, 0x01, 0x00, 0x9D, 0x01, 0x2A, 0x0B, 0x40, 0x05, 0xC0, 0, 0
    };
    static const unsigned char refused_webp_version[] = {
        'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'L', 10, 0, 0, 0,
        0x2F, 0x24, 0x00, 0x05, 0x20, 0
    };
    static const unsigned char refused_jpeg_scan[] = { 0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x08, 1, 2, 3, 4, 5, 6 };
    static const unsigned char refused_jpeg_end[] = { 0xFF, 0xD8, 0xFF, 0xD9 };
    static const unsigned char refused_jpeg_short[] = { 0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x01, 0xFF, 0xC0 };
    static const unsigned char refused_jpeg_flat[] = {
        0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x00, 0x00, 0x09, 0x01, 0x01, 0x11, 0x00
    };
    static const unsigned char refused_jpeg_stray[] = { 0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 1, 2, 0x00, 0xC0 };
    static const unsigned char refused_jpeg_thin[] = {
        0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x06, 0x08, 0x00, 0x05, 0x00, 0xFF, 0xD9, 0x00, 0x09
    };
    static const unsigned char refused_jpeg_twice[] = { 0xFF, 0xD8, 0xFF, 0xD8, JPEG_FRAME };
    static const unsigned char refused_jpeg_zero[] = { 0xFF, 0xD8, 0xFF, 0x00, JPEG_FRAME };
    static const unsigned char refused_gif_flat[] = { 'G', 'I', 'F', '8', '9', 'a', 0x00, 0x00, 0x02, 0x00 };
    static const unsigned char refused_webp_code[] = {
        'R', 'I', 'F', 'F', 40, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', ' ', 20, 0, 0, 0,
        0x30, 0x01, 0x00, 0x9D, 0x01, 0x2B, 0x0B, 0x40, 0x05, 0xC0, 0, 0
    };
    static const unsigned char refused_webp_sign[] = {
        'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'V', 'P', '8', 'L', 10, 0, 0, 0,
        0x2E, 0x24, 0x00, 0x05, 0x00, 0
    };
    static const unsigned char refused_webp_other[] = {
        'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'E', 'B', 'P', 'A', 'L', 'P', 'H', 10, 0, 0, 0,
        0x10, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x02, 0x00, 0x00
    };
    static const unsigned char refused_riff[] = {
        'R', 'I', 'F', 'F', 30, 0, 0, 0, 'W', 'A', 'V', 'E', 'V', 'P', '8', 'X', 10, 0, 0, 0,
        0x10, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x02, 0x00, 0x00
    };
    static const struct { const unsigned char *bytes; size_t len; int format; } refused[] = {
        { refused_png_first, sizeof refused_png_first, PICLOCK_IMAGE_PNG },
        { refused_png_length, sizeof refused_png_length, PICLOCK_IMAGE_PNG },
        { refused_png_zero, sizeof refused_png_zero, PICLOCK_IMAGE_PNG },
        { refused_png_wide, sizeof refused_png_wide, PICLOCK_IMAGE_PNG },
        { refused_bmp_low, sizeof refused_bmp_low, PICLOCK_IMAGE_BMP },
        { refused_bmp_back, sizeof refused_bmp_back, PICLOCK_IMAGE_BMP },
        { refused_bmp_size, sizeof refused_bmp_size, PICLOCK_IMAGE_BMP },
        { refused_webp_between, sizeof refused_webp_between, PICLOCK_IMAGE_WEBP },
        { refused_webp_version, sizeof refused_webp_version, PICLOCK_IMAGE_WEBP },
        { refused_jpeg_scan, sizeof refused_jpeg_scan, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_end, sizeof refused_jpeg_end, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_short, sizeof refused_jpeg_short, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_flat, sizeof refused_jpeg_flat, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_stray, sizeof refused_jpeg_stray, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_thin, sizeof refused_jpeg_thin, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_twice, sizeof refused_jpeg_twice, PICLOCK_IMAGE_JPEG },
        { refused_jpeg_zero, sizeof refused_jpeg_zero, PICLOCK_IMAGE_JPEG },
        { refused_gif_flat, sizeof refused_gif_flat, PICLOCK_IMAGE_GIF },
        { refused_webp_code, sizeof refused_webp_code, PICLOCK_IMAGE_WEBP },
        { refused_webp_sign, sizeof refused_webp_sign, PICLOCK_IMAGE_WEBP },
        { refused_webp_other, sizeof refused_webp_other, PICLOCK_IMAGE_WEBP },
        { refused_riff, sizeof refused_riff, PICLOCK_IMAGE_UNKNOWN },
        { (const unsigned char *)"just some text, no image", 24, PICLOCK_IMAGE_UNKNOWN },
        { (const unsigned char *)"", 0, PICLOCK_IMAGE_UNKNOWN }
    };
    unsigned char hash[PICLOCK_IMAGE_HASH], want[PICLOCK_IMAGE_HASH], changed[sizeof img_jpeg];
    piclock_image_info info;
    piclock_image_reader left_over;
    size_t c, i, value, cut;
    int code, whole = 1, hashed = 1, pieces = 1, shortened = 1, hostile = 1, turned = 1, no = 1, wiped = 1;
    long tried = 0;
    FILE *file;

    for (c = 0; c < sizeof image_cases / sizeof image_cases[0]; c++) {
        const image_case *k = image_cases + c;

        code = image_read(k->bytes, k->len, k->len, hash, &info);
        whole &= image_is(&info, code, k);
        if (!image_is(&info, code, k))
            printf("# %s read as format %d, %lu by %lu, turned %d, code %d\n", k->name, info.format,
                   (unsigned long)info.width, (unsigned long)info.height, info.orientation, code);
        image_hash_by_hand(k->bytes, k->len, want);
        hashed &= memcmp(hash, want, sizeof want) == 0;

        /* Cut into pieces of every size from one byte up, the answer and the
         * hash are what the whole gave. */
        for (cut = 1; cut < k->len; cut++) {
            code = image_read(k->bytes, k->len, cut, hash, &info);
            pieces &= image_is(&info, code, k) && memcmp(hash, want, sizeof want) == 0;
        }

        /* Cut short anywhere, it is either not read or read as the same
         * size: a header that is all there needs nothing after it. */
        for (cut = 0; cut < k->len; cut++) {
            code = image_read(k->bytes, cut, cut ? cut : 1, hash, &info);
            shortened &= code == PICLOCK_E_IMAGE
                ? info.width == 0 && info.height == 0 && info.orientation == 0
                : code == PICLOCK_OK && info.width == k->width && info.height == k->height;
        }
    }
    check(whole, "every kind of image gives its format, its size and its turning");
    check(hashed, "and the hash of an image is the BLAKE2b of its bytes, personalised for a picture");
    piclock_blake2b(want_plain, sizeof want_plain, img_png, sizeof img_png, NULL, 0);
    image_hash_by_hand(img_png, sizeof img_png, want_other);
    check(memcmp(want_plain, want_other, 64) != 0 && is_hex(want_other, 64, png_hash_hex),
          "which is not the hash a checksum tool gives, and is the one another library gives when told the same");
    check(pieces, "an image fed in pieces of any size reads as it does whole");
    check(shortened, "an image cut short is not read, or is read as the same size");

    for (c = 0; c < sizeof refused / sizeof refused[0]; c++) {
        code = image_read(refused[c].bytes, refused[c].len, 3, hash, &info);
        no &= code == PICLOCK_E_IMAGE && info.format == refused[c].format
            && info.width == 0 && info.height == 0 && info.orientation == 0;
        if (code != PICLOCK_E_IMAGE || info.format != refused[c].format)
            printf("# refusal %lu: code %d, format %d\n", (unsigned long)c, code, info.format);
    }
    check(no, "a header that breaks its format's rules is not read, and says which format it looked like");

    /* Every byte of the JPEG set to every value: no read past a piece, and
     * whatever is read is a size an image can have. The Exif block's own
     * bytes may only ever change the turning. */
    for (i = 0; i < sizeof img_jpeg; i++) {
        memcpy(changed, img_jpeg, sizeof img_jpeg);
        for (value = 0; value < 256; value++) {
            changed[i] = (unsigned char)value;
            code = image_read(changed, sizeof changed, 5, hash, &info);
            hostile &= code == PICLOCK_E_IMAGE
                || (code == PICLOCK_OK && info.width >= 1 && info.width <= 65535
                    && info.height >= 1 && info.height <= 65535
                    && info.orientation >= 0 && info.orientation <= 8);
            if (i >= 21 && i < 58)
                turned &= code == PICLOCK_OK && info.width == 9 && info.height == 5;
            tried++;
        }
    }
    printf("# image: %ld changed headers read\n", tried);
    check(hostile, "every byte of a JPEG's header set to every value is read as a size or not at all");
    check(turned, "and nothing inside its Exif block can change the size or stop it being read");

    piclock_image_begin(&left_over);
    piclock_image_feed(&left_over, img_jpeg, sizeof img_jpeg);
    piclock_image_end(&left_over, hash, &info);
    for (i = 0; i < sizeof left_over; i++)
        wiped &= ((const unsigned char *)&left_over)[i] == 0;
    check(wiped, "the reader is wiped when it ends");

    /* A reader that was ended is not begun, and neither is one that is all
     * zeros. It would take bytes and answer with a size, and write no hash:
     * the hash of the file before would stand for this one. */
    memset(hash, 0x5A, sizeof hash);
    piclock_image_feed(&left_over, img_png, sizeof img_png);
    code = piclock_image_end(&left_over, hash, &info);
    for (i = 0, wiped = 1; i < sizeof hash; i++)
        wiped &= hash[i] == 0;
    check(code == PICLOCK_E_ARGUMENT && wiped && info.format == PICLOCK_IMAGE_UNKNOWN && info.width == 0 && info.height == 0,
          "a reader used again without being begun is refused, and what it leaves is no hash of anything");
    memset(&left_over, 0, sizeof left_over);
    memset(hash, 0x5A, sizeof hash);
    piclock_image_feed(&left_over, img_png, sizeof img_png);
    code = piclock_image_end(&left_over, hash, &info);
    for (i = 0, wiped = 1; i < sizeof hash; i++)
        wiped &= hash[i] == 0;
    check(code == PICLOCK_E_ARGUMENT && wiped && info.format == PICLOCK_IMAGE_UNKNOWN,
          "and so is one that is all zero bytes and was never begun");
    piclock_image_begin(&left_over);
    piclock_image_feed(&left_over, img_png, sizeof img_png);
    code = piclock_image_end(&left_over, hash, &info);
    image_hash_by_hand(img_png, sizeof img_png, want);
    check(code == PICLOCK_OK && info.format == PICLOCK_IMAGE_PNG && memcmp(hash, want, sizeof want) == 0,
          "begun again it reads as any other");

    file = fopen("ctest/piclock_ctest.tmp", "wb");
    if (file) {
        fwrite(img_jpeg, 1, sizeof img_jpeg, file);
        fclose(file);
        code = piclock_image_file("ctest/piclock_ctest.tmp", hash, &info);
        image_hash_by_hand(img_jpeg, sizeof img_jpeg, want);
        check(image_is(&info, code, image_cases + 10) && memcmp(hash, want, sizeof want) == 0,
              "an image read from a file is the image read from memory");
        remove("ctest/piclock_ctest.tmp");
    } else {
        printf("# image: no file could be written here, so reading one was not tried\n");
    }

    /* A file longer than the buffer it is read through, by three buffers
     * and five bytes, read through an allocator that says whether the
     * buffer came back wiped. */
    file = fopen("ctest/piclock_ctest.tmp", "wb");
    if (file) {
        static const piclock_allocator zeroed = { zeroed_malloc, realloc, zeroed_free };
        size_t long_len = 3 * 65536 + 5;
        unsigned char *long_file = (unsigned char *)malloc(long_len);

        if (!long_file) {
            printf("Bail out! no memory\n");
            exit(2);
        }
        for (i = 0; i < long_len; i++)
            long_file[i] = (unsigned char)(i * 131 + (i >> 9) + 1);
        memcpy(long_file, img_jpeg, sizeof img_jpeg);
        fwrite(long_file, 1, long_len, file);
        fclose(file);
        came_back_dirty = 0;
        both_allocators(&zeroed);
        code = piclock_image_file("ctest/piclock_ctest.tmp", hash, &info);
        both_allocators(NULL);
        image_hash_by_hand(long_file, long_len, want);
        check(image_is(&info, code, image_cases + 10) && memcmp(hash, want, sizeof want) == 0,
              "a file of three buffers and five bytes is read to its end, and its hash is of all of it");
        check(held_size == 65536 && !came_back_dirty, "and the buffer it was read through is wiped before it is given back");
        remove("ctest/piclock_ctest.tmp");
        free(long_file);
    }
    errno = 0;
    check(piclock_image_file("ctest", hash, &info) == PICLOCK_E_FILE && errno != 0,
          "a directory is not a picture");
    errno = 0;
    check(piclock_image_file("ctest/there-is-no-such-file", hash, &info) == PICLOCK_E_FILE && errno == ENOENT,
          "a file that is not there is a file error, and errno says why");
    check(strcmp(piclock_image_format_name(PICLOCK_IMAGE_WEBP), "webp") == 0
          && strcmp(piclock_image_format_name(99), "unknown") == 0, "formats have names");
}

/* ---- the clicks --------------------------------------------------------- */

static void clicks_checks(void)
{
    static const piclock_click worked[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const unsigned char worked_bytes[60] = {
        0x01, 0, 0, 0, 0x13, 0, 0, 0, 0x80, 0x07, 0, 0, 0x38, 0x04, 0, 0, 0x05, 0, 0, 0,
        0x89, 0x01, 0, 0, 0x4D, 0, 0, 0, 0x0B, 0x05, 0, 0, 0x09, 0x02, 0, 0,
        0x45, 0, 0, 0, 0x72, 0x03, 0, 0, 0xAD, 0x03, 0, 0, 0x3A, 0x01, 0, 0,
        0x93, 0x06, 0, 0, 0x3A, 0, 0, 0
    };
    static const uint32_t worked_offsets[5][2] = { { 3, 38 }, { 4, 14 }, { 30, 24 }, { 5, 2 }, { 6, 19 } };
    static const uint32_t widths[] = { 1, 2, 3, 20, 64 };
    piclock_click clicks[17], moved[17];
    piclock_offset offsets[16], stored[16];
    unsigned char enrolled[PICLOCK_CLICKS_ENCODED_MAX], found[PICLOCK_CLICKS_ENCODED_MAX];
    uint32_t r, x, w;
    int64_t x2;
    size_t i, k;
    int code, axis, exact = 1, same;
    long cases = 0;

    /* The rows on each side of every place the answer changes, worked by
     * hand: up a rung where the longer side squared reaches ten thousand
     * times this rung times the next, and down again while sixteen cells do
     * not fit. */
    check(piclock_clicks_default_radius(1920, 1080) == 13 && piclock_clicks_default_radius(1080, 1920) == 13
          && piclock_clicks_default_radius(1, 1) == 0 && piclock_clicks_default_radius(16, 16) == 0
          && piclock_clicks_default_radius(47, 1) == 0 && piclock_clicks_default_radius(48, 1) == 1
          && piclock_clicks_default_radius(143, 9) == 1 && piclock_clicks_default_radius(1, 144) == 4
          && piclock_clicks_default_radius(721, 721) == 4 && piclock_clicks_default_radius(722, 1) == 13
          && piclock_clicks_default_radius(2280, 1) == 13 && piclock_clicks_default_radius(2281, 1) == 40
          && piclock_clicks_default_radius(6957, 1) == 40 && piclock_clicks_default_radius(6958, 1) == 121
          && piclock_clicks_default_radius(20986, 1) == 121 && piclock_clicks_default_radius(20987, 1) == 364
          && piclock_clicks_default_radius(16777216, 1) == 29524 && piclock_clicks_default_radius(1, 16777216) == 29524,
          "the radius to start from is the rung nearest a hundredth of the longer side, lowered until sixteen cells fit");
    {
        uint32_t side, last = 0, got, cell;
        int rung = 1, rising = 1, fitting = 1;

        for (side = 1; side <= 16777216; side += side < 400000 ? 1 : 997) {
            got = piclock_clicks_default_radius(side, 1 + side % 7);
            for (cell = 2 * got + 1; cell % 3 == 0; cell /= 3)
                ;
            rung    &= cell == 1 && got <= 29524;
            rising  &= got >= last;
            fitting &= side < 16 || (uint64_t)(2 * got + 1) * 16 <= side;
            last = got;
        }
        check(rung && rising && fitting,
              "it is one of the eleven for every picture, never falls as the picture grows, and leaves sixteen cells from 16 pixels up");
    }

    code = piclock_clicks_enrol(worked, 5, 1920, 1080, 19, offsets, enrolled);
    for (i = 0, same = 1; i < 5; i++)
        same &= offsets[i].x == worked_offsets[i][0] && offsets[i].y == worked_offsets[i][1];
    check(code == PICLOCK_OK && memcmp(enrolled, worked_bytes, 60) == 0, "the worked example encodes to its 60 bytes");
    check(same, "and gives its five offsets");
    check(piclock_clicks_locate(worked, 5, 1920, 1080, 19, offsets, found) == PICLOCK_OK
          && memcmp(found, enrolled, 60) == 0, "the same clicks are found again");

    memcpy(moved, worked, sizeof worked);
    moved[0] = worked[1];
    moved[1] = worked[0];
    check(piclock_clicks_locate(moved, 5, 1920, 1080, 19, offsets, found) == PICLOCK_OK
          && memcmp(found, enrolled, 60) != 0, "the same clicks in another order are another encoding");

    /* On each axis in turn: every pixel of a small image, every radius to 9,
     * and every pixel from two short of the radius to two past it. Three
     * more clicks far away along the other axis make the places up. */
    for (axis = 0; axis < 2; axis++) {
        for (k = 0; k < sizeof widths / sizeof widths[0]; k++) {
            w = widths[k];
            for (r = 0; r <= 9; r++) {
                for (x = 0; x < w; x++) {
                    for (i = 0; i < 4; i++) {
                        clicks[i].x = axis ? (int64_t)(200 * i) : (int64_t)x;
                        clicks[i].y = axis ? (int64_t)x : (int64_t)(200 * i);
                    }
                    code = piclock_clicks_enrol(clicks, 4, axis ? 1000 : w, axis ? w : 1000, r, offsets, enrolled);
                    exact &= code == PICLOCK_OK;
                    for (x2 = (int64_t)x - r - 2; x2 <= (int64_t)x + r + 2; x2++) {
                        memcpy(moved, clicks, sizeof(piclock_click) * 4);
                        if (axis)
                            moved[0].y = x2;
                        else
                            moved[0].x = x2;
                        code = piclock_clicks_locate(moved, 4, axis ? 1000 : w, axis ? w : 1000, r, offsets, found);
                        same = memcmp(found, enrolled, PICLOCK_CLICKS_ENCODED(4)) == 0;
                        if (x2 < 0 || x2 >= (int64_t)w)
                            exact &= code == PICLOCK_OK && !same
                                && memcmp(found + 20, "\0\0\0\x80\0\0\0\x80", 8) == 0;
                        else
                            exact &= code == PICLOCK_OK
                                && same == (x2 >= (int64_t)x - r && x2 <= (int64_t)x + r);
                        cases++;
                    }
                }
            }
        }
    }
    printf("# clicks: %ld clicks placed around an enrolled one\n", cases);
    check(exact, "a click within the radius is the same click, one pixel further is not, on either axis and at every edge");

    clicks[0].x = 0;  clicks[0].y = 0;
    clicks[1].x = 99; clicks[1].y = 0;
    clicks[2].x = 0;  clicks[2].y = 49;
    clicks[3].x = 99; clicks[3].y = 49;
    code = piclock_clicks_enrol(clicks, 4, 100, 50, 5, offsets, enrolled);
    check(code == PICLOCK_OK && memcmp(enrolled + 20, "\xFB\xFF\xFF\xFF\xFB\xFF\xFF\xFF", 8) == 0
          && offsets[0].x == 6 && offsets[0].y == 6 && offsets[1].x == 6 && offsets[3].y == 0,
          "a click in the corner of the image has a corner below zero, written in two's complement");

    memset(found, 0x5A, sizeof found);
    memset(stored, 0x5A, sizeof stored);
    check(piclock_clicks_enrol(worked, 3, 1920, 1080, 19, stored, found) == PICLOCK_E_CLICK_COUNT
          && piclock_clicks_enrol(clicks, 17, 1920, 1080, 19, stored, found) == PICLOCK_E_CLICK_COUNT
          && piclock_clicks_locate(worked, 3, 1920, 1080, 19, offsets, found) == PICLOCK_E_CLICK_COUNT
          && piclock_clicks_locate(clicks, 17, 1920, 1080, 19, offsets, found) == PICLOCK_E_CLICK_COUNT,
          "fewer than 4 clicks or more than 16 are refused");
    memcpy(moved, worked, sizeof worked);
    moved[4].x = 1920;
    code = piclock_clicks_enrol(moved, 5, 1920, 1080, 19, stored, found);
    moved[4].x = 5;
    moved[4].y = -1;
    check(code == PICLOCK_E_CLICK_OUTSIDE
          && piclock_clicks_enrol(moved, 5, 1920, 1080, 19, stored, found) == PICLOCK_E_CLICK_OUTSIDE,
          "a click off the image cannot be enrolled");
    for (i = 0; i < 5; i++) {
        moved[i].x = 500 + (int64_t)(i % 2) * 400;
        moved[i].y = 500;
    }
    code = piclock_clicks_enrol(moved, 5, 1920, 1080, 19, stored, found);
    moved[4].x = 519;
    moved[4].y = 520;
    check(code == PICLOCK_E_CLICK_PLACES
          && piclock_clicks_enrol(moved, 5, 1920, 1080, 19, stored, found) == PICLOCK_OK,
          "five clicks in two places are refused, and a third place 20 pixels off is enough at a radius of 19");
    memset(found, 0x5A, sizeof found);
    memset(stored, 0x5A, sizeof stored);
    moved[4].x = 519;
    moved[4].y = 519;
    check(piclock_clicks_enrol(moved, 5, 1920, 1080, 19, stored, found) == PICLOCK_E_CLICK_PLACES,
          "but not one 19 pixels off on both axes");
    for (i = 0, same = 1; i < sizeof found; i++)
        same &= found[i] == 0x5A;
    for (i = 0; i < sizeof stored; i++)
        same &= ((const unsigned char *)stored)[i] == 0x5A;
    check(same, "a refusal writes nothing");

    /* Three clicks in a row, each within the radius of the next and the ends
     * 16 apart, and a fourth far off: the ends and the far one are three
     * places whichever click comes first. Without the far one there are two. */
    {
        static const piclock_click chain[4] = { { 100, 100 }, { 108, 100 }, { 116, 100 }, { 300, 200 } };
        piclock_click turned[4];
        size_t a, b, c, d;
        int passed = 0, refused = 0, orders = 0;

        for (a = 0; a < 4; a++)
            for (b = 0; b < 4; b++)
                for (c = 0; c < 4; c++)
                    for (d = 0; d < 4; d++) {
                        if (a == b || a == c || a == d || b == c || b == d || c == d)
                            continue;
                        turned[0] = chain[a];
                        turned[1] = chain[b];
                        turned[2] = chain[c];
                        turned[3] = chain[d];
                        orders++;
                        passed += piclock_clicks_enrol(turned, 4, 400, 300, 10, stored, found) == PICLOCK_OK;
                        turned[0].x = turned[0].x == 300 ? 108 : turned[0].x;
                        turned[1].x = turned[1].x == 300 ? 108 : turned[1].x;
                        turned[2].x = turned[2].x == 300 ? 108 : turned[2].x;
                        turned[3].x = turned[3].x == 300 ? 108 : turned[3].x;
                        turned[0].y = turned[1].y = turned[2].y = turned[3].y = 100;
                        refused += piclock_clicks_enrol(turned, 4, 400, 300, 10, stored, found) == PICLOCK_E_CLICK_PLACES;
                    }
        check(orders == 24 && passed == 24,
              "a chain of three clicks and one far off are three places in every one of their 24 orders");
        check(refused == 24, "and the chain alone is two places in every order");
    }

    check(piclock_clicks_enrol(worked, 5, 0, 1080, 19, stored, found) == PICLOCK_E_ARGUMENT
          && piclock_clicks_enrol(worked, 5, 1920, 16777217, 19, stored, found) == PICLOCK_E_ARGUMENT
          && piclock_clicks_enrol(worked, 5, 1920, 1080, 65536, stored, found) == PICLOCK_E_ARGUMENT
          && piclock_clicks_locate(worked, 5, 1920, 0, 19, offsets, found) == PICLOCK_E_ARGUMENT,
          "an image with no size, or too big, or a radius past the largest, is refused");
    piclock_clicks_enrol(worked, 5, 1920, 1080, 19, offsets, enrolled);
    memcpy(stored, offsets, sizeof offsets);
    stored[2].y = 39;
    code = piclock_clicks_locate(worked, 5, 1920, 1080, 19, stored, found);
    stored[2].y = 38;
    check(code == PICLOCK_E_ARGUMENT && piclock_clicks_locate(worked, 5, 1920, 1080, 19, stored, found) == PICLOCK_OK
          && memcmp(found, enrolled, 60) != 0,
          "a stored offset as large as a cell is refused, and one just under it is only a different grid");
}

static int refusing_random(void *buf, size_t len)
{
    (void)buf;
    (void)len;
    return PICLOCK_E_RANDOM;
}

/* ---- the keys ----------------------------------------------------------- */

static unsigned char script[400];
static size_t script_len, script_at;

static int scripted_random(void *buf, size_t len)
{
    if (len > script_len - script_at)
        return PICLOCK_E_RANDOM;
    if (len)
        memcpy(buf, script + script_at, len);
    script_at += len;
    return PICLOCK_OK;
}

static int allocations;

static void *noted_malloc(size_t size)
{
    allocations++;
    return counting_malloc(size);
}

static int all_are(const unsigned char *bytes, size_t len, unsigned char value)
{
    size_t i;

    for (i = 0; i < len; i++)
        if (bytes[i] != value)
            return 0;
    return 1;
}

static uint32_t keys_load32(const unsigned char *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void keys_store32(unsigned char *p, uint32_t v)
{
    p[0] = (unsigned char)v;
    p[1] = (unsigned char)(v >> 8);
    p[2] = (unsigned char)(v >> 16);
    p[3] = (unsigned char)(v >> 24);
}

/* BLAKE2b under a personalisation, written out again here. */
static void keys_hashed(const unsigned char *key, size_t key_len, const char *name,
                        const unsigned char *message, size_t len, unsigned char *out, size_t out_len)
{
    piclock_blake2b_state state;
    unsigned char personal[16];

    memset(personal, 0, sizeof personal);
    memcpy(personal, name, strlen(name));
    piclock_blake2b_init(&state, out_len, key, key_len, NULL, personal);
    piclock_blake2b_update(&state, message, len);
    piclock_blake2b_final(&state, out);
}

/* The check at the end of a header, mended after a change as someone who
 * changed a header on purpose would mend it. */
static void keys_mend(unsigned char *header)
{
    keys_hashed(NULL, 0, "piclock header", header, 299, header + 299, 8);
}

/* A header written by a second hand, from the primitives and from click
 * bytes that are given, with no rule of enrolment in the way. It is how the
 * engine's own header is checked, and how one that no enrolment could have
 * made is forged. */
static void keys_forge(unsigned char *header, uint32_t flags, const piclock_cost *cost,
                       uint32_t radius, uint32_t count, const piclock_offset *offsets,
                       const unsigned char *salt, const unsigned char *prefix,
                       const unsigned char *nonce, const unsigned char *master,
                       const unsigned char *password, size_t password_len,
                       const unsigned char *hash)
{
    piclock_argon2_in in;
    unsigned char unlock[32], wrap[32];
    uint32_t i;

    memset(header, 0, 307);
    memcpy(header, "PICLOCK\001", 8);
    keys_store32(header + 8, flags);
    keys_store32(header + 12, cost->memory_kib);
    keys_store32(header + 16, cost->passes);
    keys_store32(header + 20, cost->lanes);
    keys_store32(header + 24, radius);
    keys_store32(header + 28, count);
    memcpy(header + 32, salt, 16);
    for (i = 0; i < count; i++) {
        keys_store32(header + 48 + 8 * i, offsets[i].x);
        keys_store32(header + 52 + 8 * i, offsets[i].y);
    }
    memcpy(header + 176, prefix, 19);
    memcpy(header + 195, nonce, 24);
    memset(&in, 0, sizeof in);
    in.memory_kib = cost->memory_kib;
    in.passes     = cost->passes;
    in.lanes      = cost->lanes;
    in.password   = password;
    in.password_len = password_len;
    in.salt       = salt;
    in.salt_len   = 16;
    in.secret     = hash;
    in.secret_len = 64;
    in.data       = (const unsigned char *)"piclock 1 container";
    in.data_len   = 19;
    piclock_argon2id(&in, unlock, 32);
    keys_hashed(unlock, 32, "piclock wrap", NULL, 0, wrap, 32);
    keys_hashed(unlock, 32, "piclock check", header, 219, header + 219, 32);
    piclock_aead_seal(header + 251, header + 283, master, 32, header, 251, header + 195, wrap);
    keys_mend(header);
}

static void keys_checks(void)
{
    static const piclock_click worked[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const uint32_t worked_offsets[10] = { 21, 2, 1, 14, 21, 24, 2, 23, 15, 10 };
    static const uint32_t rungs[11] = { 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524 };
    static const piclock_limits small = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_limits wide  = { 8, 64, 1, 3, 1, 8, 16 };
    static const piclock_limits wrong = { 8, 64, 1, 3, 2, 1, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    static const char stream_hex[] = "e1b8f29e37476ae5427cda532682d6c78601f0954c537a3e556fa31c8d7bc070";
    piclock_allocator noted = { noted_malloc, realloc, free };
    const piclock_limits *limits = piclock_container_limits();
    piclock_limits loose;
    piclock_secret secret, other;
    piclock_picture lone;
    piclock_set alone;
    piclock_header_seed seed;
    piclock_header_info info;
    piclock_cost bad_cost, real;
    piclock_click moved[17];
    piclock_offset offsets[16], zero[16];
    unsigned char hash[64], changed_hash[64], header[307], again[307], changed[307], second[307], forged[307];
    unsigned char master[32], found[32], key[32], prefix[19], phrase[1025];
    unsigned char password[148 + 4 + 1024], encoded[148], sum[8];
    uint32_t r;
    size_t i, at;
    int code, same, format, version, damaged, unlock, number, asked, costly, opened, on_ladder, impossible;

    piclock_container_cost(&real);
    check(limits->memory_min == 8192 && limits->memory_max == 4194304
          && limits->passes_min == 1 && limits->passes_max == 64
          && limits->lanes_min == 1 && limits->lanes_max == 16 && limits->cells == 16,
          "a locked file may ask for 8 MiB to 4 GiB, 1 to 64 passes and 1 to 16 lanes, and its grid has 16 cells at the least");
    check(real.memory_kib == 262144 && real.passes == 3 && real.lanes == 1,
          "and asks for 256 MiB, 3 passes and 1 lane unless told otherwise");
    for (r = 0, on_ladder = 0, same = 1; r <= 70000; r++)
        on_ladder += piclock_radius_fits(r);
    for (i = 0; i < 11; i++)
        same &= piclock_radius_fits(rungs[i]);
    check(on_ladder == 11 && same && !piclock_radius_fits(88573) && !piclock_radius_fits(0xFFFFFFFFUL),
          "eleven radii have a cell whose side is a power of 3, and no other is taken");
    check(piclock_cells_fit(13, 432, &small) && !piclock_cells_fit(13, 431, &small)
          && piclock_cells_fit(29524, 944784, &small) && !piclock_cells_fit(29524, 944783, &small)
          && piclock_cells_fit(0, 16, &small) && !piclock_cells_fit(0, 15, &small),
          "sixteen cells fit along a side or they do not, to the pixel");
    loose = small;
    loose.cells = 0;
    check(piclock_limits_fit(&small) && !piclock_limits_fit(&wrong) && !piclock_limits_fit(&loose),
          "limits with a least above its most, or with no cells, are not limits");

    keys_hashed(NULL, 0, "piclock image", (const unsigned char *)"the picture", 11, hash, 64);
    memset(&secret, 0, sizeof secret);
    secret.image_hash = hash;
    secret.clicks     = worked;
    secret.count      = 5;
    memset(seed.salt, 's', sizeof seed.salt);
    memset(seed.nonce, 'n', sizeof seed.nonce);
    memset(seed.prefix, 'p', sizeof seed.prefix);
    memset(seed.master, 'M', sizeof seed.master);
    memset(zero, 0, sizeof zero);

    memset(header, 0x5A, sizeof header);
    code = piclock_header_build(&secret, 13, 1920, 1080, &cost, &small, &seed, header);
    check(code == PICLOCK_OK && memcmp(header, "PICLOCK\001", 8) == 0 && keys_load32(header + 8) == 0,
          "a header is built, and begins PICLOCK, a 1 and no flags");
    check(keys_load32(header + 12) == 16 && keys_load32(header + 16) == 1 && keys_load32(header + 20) == 1
          && keys_load32(header + 24) == 13 && keys_load32(header + 28) == 5,
          "then the cost, the radius and the number of clicks");
    for (i = 0, same = 1; i < 10; i++)
        same &= keys_load32(header + 48 + 4 * i) == worked_offsets[i];
    check(same && all_are(header + 88, 88, 0) && all_are(header + 32, 16, 's')
          && all_are(header + 176, 19, 'p') && all_are(header + 195, 24, 'n'),
          "the salt, the offsets of the clicks with zeros after them, the prefix and the nonce");
    keys_hashed(NULL, 0, "piclock header", header, 299, sum, 8);
    check(memcmp(sum, header + 299, 8) == 0, "and at its end a check that anyone can work out");
    code = piclock_header_build(&secret, 13, 1920, 1080, &cost, &small, &seed, again);
    check(code == PICLOCK_OK && memcmp(header, again, 307) == 0, "the same parts give the same header");
    code = piclock_header_build(&secret, 13, 16777216, 1081, &cost, &small, &seed, again);
    check(code == PICLOCK_OK && memcmp(header, again, 307) == 0,
          "and so does a picture of another size: the size is in no key");

    /* The same header from a second hand. */
    piclock_clicks_enrol(worked, 5, 16777216, 16777216, 13, offsets, encoded);
    keys_forge(again, 0, &cost, 13, 5, offsets, seed.salt, seed.prefix, seed.nonce, seed.master, encoded, 60, hash);
    check(memcmp(again, header, 219) == 0, "a second hand writes the same public part");
    check(memcmp(again + 219, header + 219, 32) == 0,
          "the same key check: BLAKE2b under the unlock key over the 219 bytes before it");
    check(memcmp(again + 251, header + 251, 56) == 0,
          "and the same sealed master key, with the 251 bytes before it bound in");
    piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 60, NULL, 0, hash, seed.salt, &cost, NULL, 0, key);
    code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, 60, NULL, 0, hash, seed.salt, &cost, NULL, 0, found);
    check(code == PICLOCK_OK && memcmp(key, found, 32) != 0, "the unlock key for a file is not the one for a password");
    memcpy(password, "piclock 1 container", 19);
    memset(password + 19, 0xB0, 128);
    code = piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 60, NULL, 0, hash, seed.salt, &cost, password + 19, 128, found);
    same = code == PICLOCK_OK && memcmp(key, found, 32) != 0;
    check(same && piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 51, NULL, 0, hash, seed.salt, &cost, NULL, 0, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 61, NULL, 0, hash, seed.salt, &cost, NULL, 0, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 156, NULL, 0, hash, seed.salt, &cost, NULL, 0, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key((piclock_purpose)2, encoded, 60, NULL, 0, hash, seed.salt, &cost, NULL, 0, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key(PICLOCK_FOR_CONTAINER, NULL, 60, NULL, 0, hash, seed.salt, &cost, NULL, 0, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 60, NULL, 0, hash, seed.salt, &cost, password, 129, key) == PICLOCK_E_ARGUMENT
          && piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 60, NULL, 0, hash, seed.salt, &cost, NULL, 1, key) == PICLOCK_E_ARGUMENT,
          "bytes bound to the key change it, and the key is refused for bytes that are no click encoding, a purpose it does not know and too much bound");

    memset(master, 0x5A, sizeof master);
    memset(prefix, 0x5A, sizeof prefix);
    code = piclock_header_open(header, 307, &secret, 1920, &small, master, prefix);
    check(code == PICLOCK_OK && all_are(master, 32, 'M') && all_are(prefix, 19, 'p'),
          "the same picture and clicks open it, to the master key and the stream prefix");
    check(piclock_header_open(header, 307, &secret, 1920, &small, found, NULL) == PICLOCK_OK && all_are(found, 32, 'M'),
          "and to the master key alone when the prefix is not asked for");
    code = piclock_header_read(header, 307, &small, &info);
    check(code == PICLOCK_OK && info.passphrase == 0 && info.affordable == 1 && info.cost.memory_kib == 16
          && info.cost.passes == 1 && info.cost.lanes == 1 && info.radius == 13 && info.count == 5
          && all_are(info.prefix, 19, 'p'),
          "what it says in the clear can be read without them");
    code = piclock_header_read(header, 307, NULL, &info);
    check(code == PICLOCK_OK && info.affordable == 0 && info.cost.memory_kib == 16,
          "a cost outside the limits is said to be that, and the header is described all the same");

    /* Every wrong secret is one answer, and writes nothing. */
    other = secret;
    other.clicks = moved;
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x + (i % 2 ? 13 : -13);
        moved[i].y = worked[i].y + (i % 2 ? -13 : 13);
    }
    code = piclock_header_open(header, 307, &other, 1920, &small, found, NULL);
    check(code == PICLOCK_OK && all_are(found, 32, 'M'), "every click 13 pixels off on both axes still opens it");
    memset(master, 0x5A, sizeof master);
    moved[3].y -= 1;
    unlock = piclock_header_open(header, 307, &other, 1920, &small, master, prefix) == PICLOCK_E_UNLOCK;
    memcpy(moved, worked, sizeof worked);
    moved[0] = worked[1];
    moved[1] = worked[0];
    unlock += piclock_header_open(header, 307, &other, 1920, &small, master, prefix) == PICLOCK_E_UNLOCK;
    memcpy(moved, worked, sizeof worked);
    moved[2].x = 16777216;
    unlock += piclock_header_open(header, 307, &other, 1920, &small, master, prefix) == PICLOCK_E_UNLOCK;
    moved[2].x = -1;
    unlock += piclock_header_open(header, 307, &other, 1920, &small, master, prefix) == PICLOCK_E_UNLOCK;
    other = secret;
    memcpy(changed_hash, hash, 64);
    changed_hash[63] ^= 1;
    other.image_hash = changed_hash;
    unlock += piclock_header_open(header, 307, &other, 1920, &small, master, prefix) == PICLOCK_E_UNLOCK;
    check(unlock == 5 && all_are(master, 32, 0x5A) && all_are(prefix, 19, 'p'),
          "one click 14 off, two swapped, one off the square either way and another picture: one answer, and nothing written");

    /* The radius and the offsets belong to whoever wrote the header. A
     * header whose one cell holds the whole picture is right for every
     * click, as far as its key check and its seal can tell: holding the
     * cells to the picture is what refuses it. */
    bad_cost = cost;
    piclock_clicks_locate(worked, 5, 16777216, 16777216, 29524, zero, encoded);
    keys_forge(forged, 0, &cost, 29524, 5, zero, seed.salt, seed.prefix, seed.nonce, seed.master, encoded, 60, hash);
    code = piclock_header_read(forged, 307, &small, &info);
    memset(master, 0x5A, sizeof master);
    check(code == PICLOCK_OK && info.radius == 29524
          && piclock_header_open(forged, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_UNLOCK
          && piclock_header_open(forged, 307, &secret, 944783, &small, master, NULL) == PICLOCK_E_UNLOCK
          && all_are(master, 32, 0x5A)
          && piclock_header_open(forged, 307, &secret, 944784, &small, found, NULL) == PICLOCK_OK,
          "a header forged with one cell over the whole picture reads as a header and opens for no picture under 944784 pixels long, where sixteen such cells first fit");
    for (i = 0; i < 5; i++) {
        moved[i].x = 100000 * (int64_t)(i + 1);
        moved[i].y = 7;
    }
    other = secret;
    other.clicks = moved;
    piclock_clicks_locate(moved, 5, 16777216, 16777216, 29524, zero, encoded);
    keys_forge(forged, 0, &cost, 29524, 5, zero, seed.salt, seed.prefix, seed.nonce, seed.master, encoded, 60, hash);
    check(piclock_header_open(forged, 307, &other, 16777216, &small, found, NULL) == PICLOCK_OK
          && piclock_header_open(forged, 307, &other, 944784, &small, found, NULL) == PICLOCK_OK
          && piclock_header_open(forged, 307, &other, 944783, &small, master, NULL) == PICLOCK_E_UNLOCK
          && all_are(master, 32, 0x5A),
          "the second hand's header opens where its cells fit the picture, and not one pixel short of that");
    for (i = 0; i < 5; i++) {
        moved[i].x = 16777216 + (int64_t)i * 100000;
        moved[i].y = -5 - (int64_t)i * 100000;
    }
    piclock_clicks_locate(moved, 5, 16777216, 16777216, 13, zero, encoded);
    keys_forge(forged, 0, &cost, 13, 5, zero, seed.salt, seed.prefix, seed.nonce, seed.master, encoded, 60, hash);
    check(piclock_header_open(forged, 307, &other, 1920, &small, found, NULL) == PICLOCK_OK
          && piclock_header_open(forged, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_UNLOCK
          && all_are(master, 32, 0x5A),
          "a header forged for clicks that are off the square opens for those, which no picker gives, and never for clicks on a picture");
    memcpy(moved, worked, sizeof worked);
    check(piclock_header_open(header, 307, &secret, 432, &small, found, NULL) == PICLOCK_OK
          && piclock_header_open(header, 307, &secret, 431, &small, master, NULL) == PICLOCK_E_UNLOCK,
          "a true header is held to the same rule: it opens on a picture 432 pixels long and not on one of 431");

    /* The key check is looked at, and so is the seal, each for itself: by
     * the reader of a header, and by the reader of a front, which a header
     * with nothing after it is. */
    memset(&lone, 0, sizeof lone);
    memset(&alone, 0, sizeof alone);
    lone.image_hash = hash;
    lone.clicks     = worked;
    lone.count      = 5;
    lone.width      = 1920;
    lone.height     = 1080;
    alone.pictures  = &lone;
    alone.count     = 1;
    alone.holds     = PICLOCK_HOLDS_ANY;
    piclock_clicks_enrol(worked, 5, 16777216, 16777216, 13, offsets, encoded);
    keys_forge(forged, 0, &cost, 13, 5, offsets, seed.salt, seed.prefix, seed.nonce, seed.master, encoded, 60, hash);
    same = memcmp(forged, header, 307) == 0
        && piclock_front_open(forged, 307, &alone, &small, found, NULL) == PICLOCK_OK && all_are(found, 32, 'M');
    forged[219 + 7] ^= 0x10;
    piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, 60, NULL, 0, hash, seed.salt, &cost, NULL, 0, key);
    keys_hashed(key, 32, "piclock wrap", NULL, 0, found, 32);
    piclock_aead_seal(forged + 251, forged + 283, seed.master, 32, forged, 251, forged + 195, found);
    keys_mend(forged);
    code = piclock_aead_open(found, forged + 251, 32, forged + 283, forged, 251, forged + 195, found);
    check(same && code == PICLOCK_OK
          && piclock_header_open(forged, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_UNLOCK
          && piclock_front_open(forged, 307, &alone, &small, master, NULL) == PICLOCK_E_UNLOCK
          && all_are(master, 32, 0x5A),
          "a header whose seal is right and whose key check is not cannot be unlocked, by the reader of a header or by the reader of a front");
    memcpy(forged, header, 307);
    forged[251 + 5] ^= 1;
    keys_mend(forged);
    keys_hashed(key, 32, "piclock check", forged, 219, found, 32);
    check(memcmp(found, forged + 219, 32) == 0
          && piclock_header_open(forged, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_UNLOCK
          && piclock_front_open(forged, 307, &alone, &small, master, NULL) == PICLOCK_E_UNLOCK
          && all_are(master, 32, 0x5A),
          "nor can one whose key check is right and whose sealed key has a bit changed, by either reader");

    /* Every bit of the header in turn: first as an accident leaves it, then
     * with the check at the end mended, as someone who meant it would. */
    format = version = damaged = unlock = opened = 0;
    for (at = 0; at < 307 * 8; at++) {
        memcpy(changed, header, 307);
        changed[at / 8] ^= (unsigned char)(1U << (at % 8));
        code = piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL);
        opened  += code == PICLOCK_OK;
        format  += code == PICLOCK_E_FORMAT && at < 56;
        version += code == PICLOCK_E_VERSION && at >= 56 && at < 64;
        damaged += code == PICLOCK_E_DAMAGED && at >= 64;
    }
    check(opened == 0 && format == 56 && version == 8 && damaged == 307 * 8 - 64 && all_are(master, 32, 0x5A),
          "one bit changed by accident anywhere is a header called damaged, or not one, or one of a later version: never a wrong click");
    format = version = damaged = unlock = number = asked = costly = opened = same = 0;
    impossible = 0;
    for (at = 64; at < 299 * 8; at++) {
        memcpy(changed, header, 307);
        changed[at / 8] ^= (unsigned char)(1U << (at % 8));
        keys_mend(changed);
        code = piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL);
        opened  += code == PICLOCK_OK;
        version += code == PICLOCK_E_VERSION && at / 8 >= 8 && at / 8 < 12;
        asked   += code == PICLOCK_E_PASSPHRASE && at == 64;
        costly  += code == PICLOCK_E_COST && at / 8 >= 12 && at / 8 < 24;
        damaged += code == PICLOCK_E_DAMAGED;
        impossible += code == PICLOCK_E_FORMAT && at / 8 >= 24 && at / 8 < 176;
        number  += code == PICLOCK_E_CLICK_NUMBER && at / 8 >= 28 && at / 8 < 32;
        unlock  += code == PICLOCK_E_UNLOCK;
        /* From the salt on, but for the offsets, there is one answer. */
        same += code != PICLOCK_E_UNLOCK && (at / 8 >= 176 || (at / 8 >= 32 && at / 8 < 48));
    }
    check(opened == 0 && damaged == 0
          && version + asked + costly + impossible + number + unlock == 299 * 8 - 64 && all_are(master, 32, 0x5A),
          "nor does a header with one bit changed and its check mended open, whichever bit it is");
    check(asked == 1 && version == 31 && costly > 60 && number == 2 && impossible > 900 && unlock > 1100 && same == 0,
          "a changed salt, prefix, nonce, key check or sealed key is the answer for a wrong secret, and what is public is told apart");
    printf("# keys: of %d bits changed and mended, %d a later version, %d too costly, %d not of this making, %d another count, %d cannot be unlocked\n",
           299 * 8 - 64, version, costly, impossible, number, unlock);

    /* What is refused, and in what order. */
    memset(phrase, 'x', sizeof phrase);
    other = secret;
    other.passphrase = phrase;
    other.passphrase_len = 0;
    memset(changed, 0, sizeof changed);
    code = piclock_header_open(changed, 307, &other, 1920, &small, master, NULL);
    other.passphrase_len = 1025;
    check(code == PICLOCK_E_ARGUMENT && piclock_header_open(changed, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(NULL, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(header, 307, NULL, 1920, &small, master, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(header, 307, &secret, 1920, &small, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(changed, 307, &secret, 0, &small, master, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(changed, 307, &secret, 16777217, &small, master, NULL) == PICLOCK_E_ARGUMENT
          && piclock_header_open(changed, 307, &secret, 1920, &wrong, master, NULL) == PICLOCK_E_ARGUMENT,
          "a passphrase of no bytes or of 1025, a picture of no length, limits that are not limits and a NULL are refused before the header is looked at");
    other = secret;
    other.count = 3;
    other.passphrase = phrase;
    other.passphrase_len = 6;
    memcpy(changed, header, 307);
    changed[7] = 2;
    check(piclock_header_open((const unsigned char *)"PICKLOCK", 8, &other, 1920, &small, master, NULL) == PICLOCK_E_FORMAT
          && piclock_header_open((const unsigned char *)"PICLOCKS", 8, &other, 1920, &small, master, NULL) == PICLOCK_E_VERSION
          && piclock_header_open(header, 7, &other, 1920, &small, master, NULL) == PICLOCK_E_FORMAT
          && piclock_header_open(header, 0, &other, 1920, &small, master, NULL) == PICLOCK_E_FORMAT
          && piclock_header_open(changed, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_VERSION
          && piclock_header_open(changed, 9, &other, 1920, &small, master, NULL) == PICLOCK_E_VERSION
          && piclock_header_open(header, 306, &other, 1920, &small, master, NULL) == PICLOCK_E_DAMAGED
          && piclock_header_open(header, 308, &other, 1920, &small, master, NULL) == PICLOCK_E_DAMAGED,
          "then what is not a header, then one of another version whatever its length, then one cut short or too long");
    memcpy(changed, header, 307);
    keys_store32(changed + 12, 65);
    keys_mend(changed);
    check(piclock_header_open(changed, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_COST
          && piclock_header_open(header, 307, &other, 1920, NULL, master, NULL) == PICLOCK_E_COST,
          "then a cost outside the limits, which with no limits given are those of a locked file");
    code = piclock_header_open(header, 307, &other, 1920, &small, master, NULL);
    other.count = 6;
    check(code == PICLOCK_E_CLICK_NUMBER && piclock_header_open(header, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_CLICK_NUMBER,
          "then a number of clicks that is not the header's");
    other.count = 5;
    check(piclock_header_open(header, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_PASSPHRASE,
          "then a passphrase where the header expects none");
    check(all_are(master, 32, 0x5A), "and none of those wrote a key");

    /* What is public is refused before anything is allocated. */
    both_allocators(&noted);
    fail_after = -1;
    allocations = 0;
    memcpy(changed, header, 307);
    keys_store32(changed + 16, 4);
    keys_mend(changed);
    same = piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_COST;
    keys_store32(changed + 16, 1);
    keys_store32(changed + 20, 3);
    keys_mend(changed);
    same &= piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_COST
         && piclock_header_open(changed, 307, &secret, 1920, &wide, master, NULL) == PICLOCK_E_COST
         && piclock_header_read(changed, 307, &small, &info) == PICLOCK_OK && info.affordable == 0;
    keys_store32(changed + 20, 1);
    keys_store32(changed + 24, 19);
    keys_mend(changed);
    same &= piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_FORMAT;
    keys_store32(changed + 24, 13);
    keys_store32(changed + 48, 27);
    keys_mend(changed);
    same &= piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_FORMAT;
    keys_store32(changed + 48, 21);
    keys_store32(changed + 88, 1);
    keys_mend(changed);
    same &= piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_FORMAT;
    keys_store32(changed + 88, 0);
    keys_store32(changed + 28, 17);
    keys_mend(changed);
    same &= piclock_header_open(changed, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_FORMAT
         && piclock_header_read(changed, 307, &small, &info) == PICLOCK_E_FORMAT;
    other = secret;
    other.count = 4;
    same &= piclock_header_open(header, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_CLICK_NUMBER;
    check(same && allocations == 0,
          "too many passes or lanes and under 8 KiB a lane are too costly, a radius off the ladder, an offset as large as a cell, a spare slot that is not zero and 17 clicks are not of this making: all with nothing allocated");
    code = piclock_header_open(header, 307, &secret, 1920, &small, found, NULL);
    check(code == PICLOCK_OK && allocations == 1, "where opening it for real allocates once, for Argon2");
    code = piclock_header_open(header, 307, &secret, 431, &small, master, NULL);
    check(code == PICLOCK_E_UNLOCK && allocations == 2,
          "and cells that do not fit the picture are refused only after the whole derivation, as a wrong click is");
    fail_after = 0;
    memset(again, 0x5A, sizeof again);
    code = piclock_header_open(header, 307, &secret, 1920, &small, master, NULL);
    check(code == PICLOCK_E_MEMORY && piclock_header_build(&secret, 13, 1920, 1080, &cost, &small, &seed, again) == PICLOCK_E_MEMORY
          && all_are(master, 32, 0x5A) && all_are(again, 307, 0x5A),
          "memory that cannot be had is said to be that, by opening and by building, and nothing is written");
    fail_after = -1;
    both_allocators(NULL);

    /* A passphrase. */
    other = secret;
    other.passphrase = phrase;
    other.passphrase_len = 1024;
    code = piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, again);
    check(code == PICLOCK_OK && keys_load32(again + 8) == 1 && memcmp(again + 12, header + 12, 207) == 0
          && memcmp(again + 219, header + 219, 88) != 0,
          "a passphrase sets the flag and changes nothing else in the clear");
    piclock_clicks_enrol(worked, 5, 16777216, 16777216, 13, offsets, encoded);
    memcpy(password, encoded, 60);
    keys_store32(password + 60, 1024);
    memcpy(password + 64, phrase, 1024);
    keys_forge(second, 1, &cost, 13, 5, offsets, seed.salt, seed.prefix, seed.nonce, seed.master, password, 60 + 4 + 1024, hash);
    check(memcmp(again, second, 307) == 0, "it goes after the click bytes, behind its length in four bytes");
    memset(found, 0, sizeof found);
    code = piclock_header_open(again, 307, &other, 1920, &small, found, NULL);
    other.passphrase_len = 1023;
    check(code == PICLOCK_OK && all_are(found, 32, 'M')
          && piclock_header_open(again, 307, &other, 1920, &small, master, NULL) == PICLOCK_E_UNLOCK
          && piclock_header_open(again, 307, &secret, 1920, &small, master, NULL) == PICLOCK_E_PASSPHRASE
          && all_are(master, 32, 0x5A),
          "the header opens with it, cannot be unlocked with one byte less of it, and says when none was given");
    other.passphrase_len = 1025;
    memset(second, 0x5A, sizeof second);
    code = piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second);
    other.passphrase_len = 0;
    check(code == PICLOCK_E_ARGUMENT && piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && all_are(second, 307, 0x5A),
          "a passphrase of 1025 bytes or of none cannot be built in");

    /* What cannot be built. */
    bad_cost = cost;
    bad_cost.memory_kib = 7;
    same = piclock_header_build(&secret, 13, 1920, 1080, &bad_cost, &small, &seed, second) == PICLOCK_E_ARGUMENT;
    bad_cost.memory_kib = 65;
    same &= piclock_header_build(&secret, 13, 1920, 1080, &bad_cost, &small, &seed, second) == PICLOCK_E_ARGUMENT;
    bad_cost = cost;
    bad_cost.passes = 4;
    same &= piclock_header_build(&secret, 13, 1920, 1080, &bad_cost, &small, &seed, second) == PICLOCK_E_ARGUMENT;
    bad_cost = cost;
    bad_cost.lanes = 3;
    same &= piclock_header_build(&secret, 13, 1920, 1080, &bad_cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
         && piclock_header_build(&secret, 13, 1920, 1080, &bad_cost, &wide, &seed, second) == PICLOCK_E_ARGUMENT
         && piclock_header_build(&secret, 13, 1920, 1080, &cost, NULL, &seed, second) == PICLOCK_E_ARGUMENT
         && piclock_header_build(&secret, 13, 1920, 1080, &cost, &wrong, &seed, second) == PICLOCK_E_ARGUMENT;
    check(same, "a cost outside the limits, or with under 8 KiB a lane, cannot be built in, nor can anything under limits that are not limits");
    check(piclock_header_build(&secret, 19, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && piclock_header_build(&secret, 14, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && piclock_header_build(&secret, 13, 0, 1080, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && piclock_header_build(&secret, 13, 1920, 16777217, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && piclock_header_build(&secret, 121, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_ARGUMENT
          && piclock_header_build(&secret, 121, 3888, 1080, &cost, &small, &seed, second) == PICLOCK_OK
          && piclock_header_build(&secret, 121, 3887, 1080, &cost, &small, &seed, again) == PICLOCK_E_ARGUMENT,
          "nor a radius off the ladder, a side that is none, or a radius so wide that sixteen cells do not fit the picture");
    memset(second, 0x5A, sizeof second);
    other = secret;
    other.count = 3;
    same = piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_CLICK_COUNT;
    other.count = 17;
    same &= piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_CLICK_COUNT;
    other = secret;
    other.clicks = moved;
    memcpy(moved, worked, sizeof worked);
    moved[4].x = 1920;
    same &= piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_CLICK_OUTSIDE
         && piclock_header_build(&other, 13, 1921, 1080, &cost, &small, &seed, again) == PICLOCK_OK;
    for (i = 0; i < 5; i++) {
        moved[i].x = 500 + (int64_t)(i % 2) * 400;
        moved[i].y = 500;
    }
    same &= piclock_header_build(&other, 13, 1920, 1080, &cost, &small, &seed, second) == PICLOCK_E_CLICK_PLACES;
    check(same && all_are(second, 307, 0x5A),
          "what enrolment refuses on the picture's own size is refused as enrolment refuses it, and none of those wrote a byte");

    /* A new header draws its salt, nonce, prefix and master key, in that
     * order. */
    for (i = 0; i < sizeof script; i++)
        script[i] = (unsigned char)(i * 7 + 3);
    script_len = sizeof script;
    script_at  = 0;
    memcpy(seed.salt, script, 16);
    memcpy(seed.nonce, script + 16, 24);
    memcpy(seed.prefix, script + 40, 19);
    memcpy(seed.master, script + 59, 32);
    piclock_set_random(scripted_random);
    memset(master, 0x5A, sizeof master);
    code = piclock_header_make(&secret, 13, 1920, 1080, &cost, &small, second, master);
    same = code == PICLOCK_OK && script_at == 91 && memcmp(master, seed.master, 32) == 0
        && piclock_header_build(&secret, 13, 1920, 1080, &cost, &small, &seed, again) == PICLOCK_OK
        && memcmp(second, again, 307) == 0;
    check(same, "a new header is the one built from what the random source gave, and it took 91 bytes");
    memset(second, 0x5A, sizeof second);
    memset(master, 0x5A, sizeof master);
    for (i = 0, same = 1; i < 91; i++) {
        script_len = i;
        script_at  = 0;
        same &= piclock_header_make(&secret, 13, 1920, 1080, &cost, &small, second, master) == PICLOCK_E_RANDOM;
    }
    check(same && all_are(second, 307, 0x5A) && all_are(master, 32, 0x5A),
          "a source that runs dry at any byte is a refusal that writes nothing");
    other = secret;
    other.count = 3;
    script_len = 0;
    script_at  = 0;
    check(piclock_header_make(&other, 13, 1920, 1080, &cost, &small, second, master) == PICLOCK_E_CLICK_COUNT
          && piclock_header_make(&secret, 19, 1920, 1080, &cost, &small, second, master) == PICLOCK_E_ARGUMENT,
          "what can be refused without random bytes is refused before any are drawn");
    piclock_set_random(NULL);

    code = piclock_header_make(&secret, 13, 1920, 1080, &cost, &small, second, master);
    same = code == PICLOCK_OK && piclock_header_make(&secret, 13, 1920, 1080, &cost, &small, again, found) == PICLOCK_OK;
    check(same && memcmp(second, again, 32) == 0 && memcmp(second + 48, again + 48, 128) == 0
          && memcmp(second + 32, again + 32, 16) != 0 && memcmp(second + 176, again + 176, 19) != 0
          && memcmp(second + 195, again + 195, 24) != 0 && memcmp(second + 219, again + 219, 32) != 0
          && memcmp(second + 251, again + 251, 48) != 0 && memcmp(second + 299, again + 299, 8) != 0
          && memcmp(master, found, 32) != 0,
          "two headers from one picture and clicks share the cost, the radius, the count and the offsets, and nothing else");
    check(piclock_header_open(second, 307, &secret, 1920, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0
          && piclock_header_open(again, 307, &secret, 1920, &small, key, NULL) == PICLOCK_OK && memcmp(key, found, 32) == 0,
          "and each opens to its own master key");

    /* A rekey. The same clicks are not enrolled again: given 13 pixels to
     * one side they leave the accepted points where they were. */
    other = secret;
    other.clicks = moved;
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x + 13;
        moved[i].y = worked[i].y + 13;
    }
    other.passphrase = phrase;
    other.passphrase_len = 12;
    bad_cost.memory_kib = 32;
    bad_cost.passes = 2;
    bad_cost.lanes = 2;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 13, 1920, 1080, &bad_cost, again);
    check(code == PICLOCK_OK && memcmp(again + 24, second + 24, 8) == 0 && memcmp(again + 48, second + 48, 128) == 0
          && memcmp(again + 176, second + 176, 19) == 0,
          "a rekey with the same clicks keeps the radius, the count, every offset and the prefix byte for byte");
    check(memcmp(again + 32, second + 32, 16) != 0 && memcmp(again + 195, second + 195, 24) != 0
          && keys_load32(again + 8) == 1 && keys_load32(again + 12) == 32 && keys_load32(again + 16) == 2
          && keys_load32(again + 20) == 2,
          "with a new salt and nonce, the new cost and the flag for the new passphrase");
    other.clicks = worked;
    same = piclock_header_open(again, 307, &other, 1920, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0;
    other.clicks = moved;
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x - 13;
        moved[i].y = worked[i].y - 13;
    }
    same &= piclock_header_open(again, 307, &other, 1920, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0;
    for (i = 0; i < 5; i++)
        moved[i].x = worked[i].x + 14;
    check(same && piclock_header_open(again, 307, &other, 1920, &small, key, NULL) == PICLOCK_E_UNLOCK,
          "it opens to the same master key, and the points accepted have not moved: 13 the other way opens and 14 this way does not");
    check(piclock_header_open(again, 307, &secret, 1920, &small, key, NULL) == PICLOCK_E_PASSPHRASE
          && piclock_header_open(second, 307, &other, 1920, &small, key, NULL) == PICLOCK_E_PASSPHRASE,
          "the old secret does not open the new header nor the new one the old");

    /* Other clicks, another radius, another picture: enrolled afresh. */
    other = secret;
    other.clicks = moved;
    for (i = 0; i < 6; i++) {
        moved[i].x = 100 + 300 * (int64_t)i;
        moved[i].y = 200 + 100 * (int64_t)i;
    }
    other.count = 6;
    memcpy(changed_hash, hash, 64);
    changed_hash[0] ^= 0x80;
    other.image_hash = changed_hash;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &cost, again);
    check(code == PICLOCK_OK && keys_load32(again + 24) == 4 && keys_load32(again + 28) == 6
          && keys_load32(again + 48) == (100 - 4) % 9 && keys_load32(again + 52) == (200 - 4) % 9
          && piclock_header_open(again, 307, &other, 2000, &small, key, NULL) == PICLOCK_OK
          && memcmp(key, master, 32) == 0 && memcmp(again + 176, second + 176, 19) == 0,
          "a rekey to other clicks on another picture at another radius enrols them, and opens to the same master key");
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &secret, 4, 1920, 1080, &cost, again);
    check(code == PICLOCK_OK && keys_load32(again + 24) == 4 && keys_load32(again + 48) == (412 - 4) % 9
          && piclock_header_open(again, 307, &secret, 1920, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0,
          "and the same clicks at another radius are enrolled at that radius");
    both_allocators(&noted);
    allocations = 0;
    memcpy(again, second, 307);
    same = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 19, 2000, 1000, &cost, again) == PICLOCK_E_ARGUMENT
        && piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &bad_cost, again) == PICLOCK_OK;
    bad_cost.memory_kib = 65;
    same &= piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &bad_cost, again) == PICLOCK_E_ARGUMENT;
    check(same && allocations == 2,
          "a new radius off the ladder or a new cost outside the limits is refused before the old header is worked on");
    both_allocators(NULL);
    memcpy(again, second, 307);
    secret.count = 4;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &cost, again);
    secret.count = 5;
    same = code == PICLOCK_E_CLICK_NUMBER && memcmp(again, second, 307) == 0;
    memcpy(moved + 8, worked, sizeof worked);
    moved[8].x += 14;
    secret.clicks = moved + 8;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &cost, again);
    secret.clicks = worked;
    same &= code == PICLOCK_E_UNLOCK && memcmp(again, second, 307) == 0;
    moved[5].x = 2000;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &cost, again);
    moved[5].x = 1600;
    check(same && code == PICLOCK_E_CLICK_OUTSIDE && memcmp(again, second, 307) == 0,
          "a rekey with the wrong number of old clicks, with wrong old clicks, or with new ones that cannot be enrolled writes nothing");
    /* Kept clicks are still held to the new picture. */
    memcpy(again, second, 307);
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &secret, 13, 1702, 1080, &cost, again);
    same = code == PICLOCK_E_CLICK_OUTSIDE && memcmp(again, second, 307) == 0;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &secret, 13, 1920, 901, &cost, again);
    same &= code == PICLOCK_E_CLICK_OUTSIDE && memcmp(again, second, 307) == 0;
    code = piclock_header_rekey(second, 307, &secret, 1920, &small, &secret, 13, 1703, 902, &cost, again);
    check(same && code == PICLOCK_OK && memcmp(again + 48, second + 48, 128) == 0
          && piclock_header_open(again, 307, &secret, 1703, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0,
          "a rekey that keeps its clicks refuses one that is off the new picture, by a pixel either way, and writes nothing");
    memcpy(again, second, 307);
    code = piclock_header_rekey(again, 307, &secret, 1920, &small, &other, 4, 2000, 1000, &cost, again);
    check(code == PICLOCK_OK && memcmp(again, second, 307) != 0
          && piclock_header_open(again, 307, &other, 2000, &small, key, NULL) == PICLOCK_OK && memcmp(key, master, 32) == 0,
          "a header may be rekeyed where it lies");

    /* At the least a locked file may ask, with no limits given. */
    real.memory_kib = 8192;
    real.passes = 1;
    real.lanes = 1;
    memset(seed.master, 'M', sizeof seed.master);
    code = piclock_header_build(&secret, 13, 1920, 1080, &real, NULL, &seed, again);
    check(code == PICLOCK_OK && piclock_header_open(again, 307, &secret, 1920, NULL, key, NULL) == PICLOCK_OK
          && all_are(key, 32, 'M'),
          "a header at 8 MiB is built and opened under the limits of a locked file");

    piclock_stream_key(seed.master, key);
    keys_hashed(seed.master, 32, "piclock stream", NULL, 0, found, 32);
    check(is_hex(key, 32, stream_hex) && memcmp(key, found, 32) == 0,
          "the stream key is BLAKE2b under the master key, personalised, as another library works it out");
    seed.master[31] ^= 1;
    piclock_stream_key(seed.master, found);
    check(memcmp(key, found, 32) != 0, "and another for another master key");
}

/* ---- the password --------------------------------------------------------- */

static void base64_checks(void)
{
    static const char *const plain[7] = { "", "f", "fo", "foo", "foob", "fooba", "foobar" };
    static const char *const spelt[7] = { "", "Zg", "Zm8", "Zm9v", "Zm9vYg", "Zm9vYmE", "Zm9vYmFy" };
    static const char *const bad[9] = { "Zh", "Zm9", "Zm8=", "Zm+v", "Zm/v", "Zm 8", "Z", "Zm8\n", "Zg==" };
    static const size_t bad_bytes[9] = { 1, 2, 2, 3, 3, 3, 1, 2, 1 };
    unsigned char bytes[70], back[70];
    char text[100];
    size_t i, n, chars;
    int same = 1;

    for (i = 0; i < 7; i++) {
        n = strlen(plain[i]);
        memset(text, '!', sizeof text);
        piclock_base64url_encode((const unsigned char *)plain[i], n, text);
        same &= piclock_base64url_length(n) == strlen(spelt[i])
             && memcmp(text, spelt[i], strlen(spelt[i])) == 0 && text[strlen(spelt[i])] == '!'
             && piclock_base64url_decode(spelt[i], strlen(spelt[i]), back, n) == PICLOCK_OK
             && memcmp(back, plain[i], n) == 0;
    }
    check(same, "base64 gives the seven RFC 4648 vectors without their padding, and takes them back");
    bytes[0] = 0xFB;
    bytes[1] = 0xFF;
    bytes[2] = 0xBF;
    piclock_base64url_encode(bytes, 3, text);
    check(memcmp(text, "-_-_", 4) == 0 && piclock_base64url_decode("-_-_", 4, back, 3) == PICLOCK_OK
          && memcmp(back, bytes, 3) == 0, "with - and _ where the other alphabet has + and /");
    for (n = 0, same = 1; n <= 70; n++) {
        for (i = 0; i < n; i++)
            bytes[i] = (unsigned char)(i * 37 + n * 11 + 5);
        chars = piclock_base64url_length(n);
        piclock_base64url_encode(bytes, n, text);
        same &= chars == (n * 8 + 5) / 6
             && piclock_base64url_decode(text, chars, back, n) == PICLOCK_OK && memcmp(back, bytes, n) == 0
             && (n == 0 || piclock_base64url_decode(text, chars - 1, back, n) == PICLOCK_E_FORMAT)
             && piclock_base64url_decode(text, chars, back, n + 1) == PICLOCK_E_FORMAT;
    }
    check(same, "every length from 0 to 70 bytes comes back, and not at a character less or a byte more");
    for (i = 0, same = 1; i < 9; i++)
        same &= piclock_base64url_decode(bad[i], strlen(bad[i]), back, bad_bytes[i]) == PICLOCK_E_FORMAT;
    check(same, "spare bits that are not zero, padding, + and /, a space and a newline are all refused");
    for (i = 0, n = 0; i < 256; i++) {
        text[0] = 'Z';
        text[1] = (char)i;
        n += piclock_base64url_decode(text, 2, back, 1) == PICLOCK_OK;
    }
    check(n == 4, "of the 256 bytes a second character could be, four spell a byte");
}

static void click_text_checks(void)
{
    static const char *const fine[6] = {
        "412,96 1310,540 88,901 960,333 1702,77", "0,0", "0,0 0,0", "99999999,99999999", "7,0 0,7 10,10 5,5",
        "1,2 3,4 5,6 7,8 9,10 11,12 13,14 15,16 17,18 19,20 21,22 23,24 25,26 27,28 29,30 31,32 33,34 35,36"
    };
    static const size_t fine_count[6] = { 5, 1, 2, 1, 4, 18 };
    static const char *const bad[22] = {
        "", " ", "412", "412,", ",96", "412,96 ", " 412,96", "412,96  1310,540", "412 ,96", "412, 96",
        "412.5,96", "-412,96", "+412,96", "0412,96", "00,1", "412,96,7", "412;96", "100000000,1",
        "41200000000000000000,96", "412,96\n", "412,96\t1310,540", "4a2,96"
    };
    piclock_click clicks[17];
    size_t count, i;
    int same = 1;

    for (i = 0; i < 6; i++)
        same &= piclock_clicks_parse(fine[i], strlen(fine[i]), clicks, 17, &count) == PICLOCK_OK
             && count == fine_count[i];
    check(same, "clicks spelt as pairs with one space between them are read, however many there are");
    piclock_clicks_parse(fine[0], strlen(fine[0]), clicks, 17, &count);
    check(count == 5 && clicks[0].x == 412 && clicks[0].y == 96 && clicks[2].x == 88 && clicks[2].y == 901
          && clicks[4].x == 1702 && clicks[4].y == 77, "and are the clicks they spell, in order");
    piclock_clicks_parse(fine[3], strlen(fine[3]), clicks, 17, &count);
    check(clicks[0].x == 99999999 && clicks[0].y == 99999999, "eight digits is the longest number");
    memset(clicks, 0x5A, sizeof clicks);
    piclock_clicks_parse(fine[5], strlen(fine[5]), clicks, 3, &count);
    check(count == 18 && clicks[2].x == 5 && clicks[2].y == 6
          && all_are((const unsigned char *)(clicks + 3), sizeof clicks - 3 * sizeof clicks[0], 0x5A),
          "no more are written than there is room for, and all of them are counted");
    for (i = 0, same = 1; i < 22; i++) {
        memset(clicks, 0x5A, sizeof clicks);
        count = 99;
        same &= piclock_clicks_parse(bad[i], strlen(bad[i]), clicks, 17, &count) == PICLOCK_E_CLICK_TEXT
             && count == 99 && (clicks[0].x == 0 || clicks[0].x == (int64_t)0x5A5A5A5A5A5A5A5ALL);
    }
    check(same, "22 ways of not being that are refused: a sign, a point, a leading zero, a second space, a ninth digit");
    check(piclock_clicks_parse("1,2\0003,4", 7, clicks, 17, &count) == PICLOCK_E_CLICK_TEXT,
          "a zero byte in the text does not end it");
}

static void password_checks(void)
{
    static const piclock_click worked[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const uint32_t worked_offsets[10] = { 21, 2, 1, 14, 21, 24, 2, 23, 15, 10 };
    static const piclock_limits small = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_limits wrong = { 8, 64, 1, 3, 2, 1, 16 };
    static const piclock_limits widest = { 8, 0xFFFFFFFFUL, 1, 0xFFFFFFFFUL, 1, 16777215, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    static const char swaps[] = "0A$,=-_ ";
    static const char head[] = "$piclock$v=1$m=16,t=1,p=1,r=13,n=5$";
    /* Where the parts of that string lie. */
    enum { HEAD = 35, SALT = 35, OFFSETS = 58, TAG = 113, WHOLE = 156 };
    piclock_allocator noted = { noted_malloc, realloc, free };
    const piclock_limits *limits = piclock_password_limits();
    piclock_password_info info;
    piclock_header_info shown;
    piclock_header_seed seed;
    piclock_secret secret;
    piclock_argon2_in in;
    piclock_click moved[17];
    piclock_offset offsets[16], zero[16];
    piclock_cost other_cost, real;
    unsigned char hash[64], changed[64], encoded[148], tag[32], salt[16], raw[128], data[18 + 128], header[307];
    char stored[PICLOCK_PASSWORD_MAX + 30], again[PICLOCK_PASSWORD_MAX + 30], second[PICLOCK_PASSWORD_MAX + 30], spelt[172];
    size_t len, again_len, second_len, i, j, at;
    int code, same, format, version, costly, unlock, fine, tried, round;

    piclock_password_cost(&real);
    check(limits->memory_min == 1024 && limits->memory_max == 1048576 && limits->passes_min == 1
          && limits->passes_max == 16 && limits->lanes_min == 1 && limits->lanes_max == 4 && limits->cells == 16
          && real.memory_kib == 65536 && real.passes == 3 && real.lanes == 1,
          "a password may ask for 1 MiB to 1 GiB, 1 to 16 passes and 1 to 4 lanes, and asks for 64 MiB and 3 passes");

    keys_hashed(NULL, 0, "piclock image", (const unsigned char *)"the picture", 11, hash, 64);
    memset(salt, 's', sizeof salt);
    memset(zero, 0, sizeof zero);
    memset(stored, 0x5A, sizeof stored);
    code = piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &small, salt, stored, &len);
    check(code == PICLOCK_OK && len == strlen(stored) && len == WHOLE && sizeof head - 1 == HEAD
          && memcmp(stored, head, HEAD) == 0 && memcmp(stored + SALT, "c3Nzc3Nzc3Nzc3Nzc3Nzcw$", 23) == 0,
          "a stored string is built: its name, its version, the cost, the radius and the number of clicks, then the salt");
    code = piclock_base64url_decode(stored + OFFSETS, 54, raw, 40);
    for (i = 0, same = code == PICLOCK_OK; i < 10; i++)
        same &= keys_load32(raw + 4 * i) == worked_offsets[i];
    check(same && stored[TAG - 1] == '$', "then the offsets of its clicks, eight bytes a click and none to spare");

    /* The tag from a second hand: Argon2 itself, over click bytes worked on
     * the largest picture there is, with the offsets bound in. */
    piclock_clicks_enrol(worked, 5, 16777216, 16777216, 13, offsets, encoded);
    memcpy(data, "piclock 1 password", 18);
    memcpy(data + 18, raw, 40);
    memset(&in, 0, sizeof in);
    in.memory_kib   = 16;
    in.passes       = 1;
    in.lanes        = 1;
    in.password     = encoded;
    in.password_len = 60;
    in.salt         = salt;
    in.salt_len     = 16;
    in.secret       = hash;
    in.secret_len   = 64;
    in.data         = data;
    in.data_len     = 58;
    piclock_argon2id(&in, tag, 32);
    piclock_base64url_encode(tag, 32, spelt);
    check(memcmp(stored + TAG, spelt, 43) == 0 && len == TAG + 43,
          "then the tag: Argon2id over the click bytes, the picture's hash as its secret, and the offsets after the words piclock 1 password");
    piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, 60, NULL, 0, hash, salt, &cost, NULL, 0, tag);
    piclock_base64url_encode(tag, 32, spelt);
    same = memcmp(stored + TAG, spelt, 43) != 0;
    memset(raw + 40, 0, 88);
    piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, 60, NULL, 0, hash, salt, &cost, raw, 128, tag);
    piclock_base64url_encode(tag, 32, spelt);
    check(same && memcmp(stored + TAG, spelt, 43) != 0,
          "which is not the key with nothing bound, nor the key with sixteen slots bound");
    code = piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &small, salt, again, &again_len);
    same = code == PICLOCK_OK && again_len == len && memcmp(stored, again, len + 1) == 0;
    code = piclock_password_build(hash, worked, 5, 13, 16777216, 1081, &cost, &small, salt, again, &again_len);
    check(same && code == PICLOCK_OK && again_len == len && memcmp(stored, again, len + 1) == 0,
          "the same parts give the same string, and so does a picture of another size: the size is in no key");
    code = piclock_password_read(stored, len, &small, &info);
    check(code == PICLOCK_OK && info.cost.memory_kib == 16 && info.cost.passes == 1 && info.cost.lanes == 1
          && info.radius == 13 && info.count == 5,
          "and what it says can be read back");

    check(piclock_password_validate(stored, len, hash, worked, 5, 1920, &small) == PICLOCK_OK,
          "the same picture and clicks validate");
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x + (i % 2 ? 13 : -13);
        moved[i].y = worked[i].y + (i % 2 ? -13 : 13);
    }
    check(piclock_password_validate(stored, len, hash, moved, 5, 1920, &small) == PICLOCK_OK,
          "and so do clicks 13 pixels off on both axes");
    moved[3].y -= 1;
    unlock = piclock_password_validate(stored, len, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK;
    memcpy(moved, worked, sizeof worked);
    moved[0] = worked[1];
    moved[1] = worked[0];
    unlock += piclock_password_validate(stored, len, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK;
    memcpy(moved, worked, sizeof worked);
    moved[2].x = -1;
    unlock += piclock_password_validate(stored, len, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK;
    moved[2].x = 16777216;
    unlock += piclock_password_validate(stored, len, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK;
    memcpy(changed, hash, 64);
    changed[0] ^= 1;
    unlock += piclock_password_validate(stored, len, changed, worked, 5, 1920, &small) == PICLOCK_E_UNLOCK;
    check(unlock == 5, "one click 14 off, two swapped, one off the square either way and another picture do not");

    /* A wrong number of clicks is one more wrong answer, and costs what the
     * others cost: whoever tries a login does not hold the string, and must
     * not learn the number from how soon the answer came. */
    both_allocators(&noted);
    fail_after = -1;
    allocations = 0;
    memcpy(moved, worked, sizeof worked);
    for (i = 5; i < 17; i++) {
        moved[i].x = 100 + 50 * (int64_t)i;
        moved[i].y = 100;
    }
    unlock = 0;
    for (i = 0; i <= 17; i++)
        if (i != 5)
            unlock += piclock_password_validate(stored, len, hash, moved, i, 1920, &small) == PICLOCK_E_UNLOCK;
    check(unlock == 17 && allocations == 17,
          "every number of clicks from none to 17 but the right one is the answer for a wrong click, after one derivation each");
    allocations = 0;
    moved[3].y += 14;
    code = piclock_password_validate(stored, len, hash, moved, 5, 1920, &small);
    check(code == PICLOCK_E_UNLOCK && allocations == 1, "which is what a wrong click costs");

    /* The same for a string of every number of clicks there can be: what is
     * derived for a wrong count is as long as that string's own click bytes,
     * up to the 148 of sixteen clicks. */
    for (i = 0; i < 17; i++) {
        moved[i].x = 40 + 110 * (int64_t)i;
        moved[i].y = 30 + 60 * (int64_t)(i % 13);
    }
    allocations = 0;
    for (j = 4, same = 1; j <= 16; j++) {
        same &= piclock_password_build(hash, moved, j, 13, 1920, 1080, &cost, &small, salt, again, &again_len) == PICLOCK_OK
             && piclock_password_validate(again, again_len, hash, moved, j, 1920, &small) == PICLOCK_OK
             && piclock_password_validate(again, again_len, hash, moved, j - 1, 1920, &small) == PICLOCK_E_UNLOCK
             && piclock_password_validate(again, again_len, hash, moved, j + 1, 1920, &small) == PICLOCK_E_UNLOCK
             && piclock_password_validate(again, again_len, hash, moved, 0, 1920, &small) == PICLOCK_E_UNLOCK;
    }
    check(same && allocations == 13 * 5,
          "a string of 4 clicks, of 16 and of every number between validates its own and refuses one fewer, one more and none, a derivation each");

    /* The cells are held to the picture. */
    allocations = 0;
    check(piclock_password_validate(stored, len, hash, worked, 5, 432, &small) == PICLOCK_OK
          && piclock_password_validate(stored, len, hash, worked, 5, 431, &small) == PICLOCK_E_UNLOCK
          && allocations == 2,
          "a string validates on a picture 432 pixels long and not on one of 431, and is refused only after the derivation");
    allocations = 0;
    check(piclock_password_validate(stored, len, hash, worked, 5, 0, &small) == PICLOCK_E_ARGUMENT
          && piclock_password_validate(stored, len, hash, worked, 5, 16777217, &small) == PICLOCK_E_ARGUMENT
          && piclock_password_validate(stored, len, NULL, worked, 5, 1920, &small) == PICLOCK_E_ARGUMENT
          && piclock_password_validate(stored, len, hash, NULL, 5, 1920, &small) == PICLOCK_E_ARGUMENT
          && piclock_password_validate(stored, len, hash, worked, 5, 1920, &wrong) == PICLOCK_E_ARGUMENT
          && piclock_password_validate("x", 1, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
          && piclock_password_validate(NULL, 0, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
          && allocations == 0,
          "a picture of no length, a NULL and limits that are not limits are refused first, then a string that is not one, with nothing allocated");
    both_allocators(NULL);

    /* A string written by hand whose one cell holds the whole picture is
     * right for every click, as far as its tag can tell. */
    piclock_clicks_locate(worked, 5, 16777216, 16777216, 29524, zero, encoded);
    memset(raw, 0, sizeof raw);
    piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, 60, NULL, 0, hash, salt, &cost, raw, 40, tag);
    memcpy(again, "$piclock$v=1$m=16,t=1,p=1,r=29524,n=5$", 38);
    memcpy(again + 38, stored + SALT, 23);
    piclock_base64url_encode(raw, 40, again + 61);
    again[115] = '$';
    piclock_base64url_encode(tag, 32, again + 116);
    again[159] = '\0';
    for (i = 0; i < 5; i++) {
        moved[i].x = 7 + 300 * (int64_t)i;
        moved[i].y = 1000 - 200 * (int64_t)i;
    }
    check(piclock_password_read(again, 159, &small, &info) == PICLOCK_OK && info.radius == 29524
          && piclock_password_validate(again, 159, hash, worked, 5, 1920, &small) == PICLOCK_E_UNLOCK
          && piclock_password_validate(again, 159, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK
          && piclock_password_validate(again, 159, hash, moved, 5, 944783, &small) == PICLOCK_E_UNLOCK
          && piclock_password_validate(again, 159, hash, moved, 5, 944784, &small) == PICLOCK_OK,
          "a string forged with one cell over the whole picture reads as a string and validates nobody on a picture under 944784 pixels long");

    /* Every character of the string made into eight others. */
    format = version = costly = unlock = fine = tried = 0;
    for (i = 0; i < len; i++)
        for (j = 0; j < 8; j++) {
            if (stored[i] == swaps[j])
                continue;
            tried++;
            memcpy(again, stored, len + 1);
            again[i] = swaps[j];
            code = piclock_password_validate(again, len, hash, worked, 5, 1920, &small);
            fine    += code == PICLOCK_OK;
            format  += code == PICLOCK_E_FORMAT;
            version += code == PICLOCK_E_VERSION;
            costly  += code == PICLOCK_E_COST;
            unlock  += code == PICLOCK_E_UNLOCK;
        }
    check(fine == 0 && tried > 1100 && format + version + costly + unlock == tried,
          "no string with one character changed validates: it is not a string, or of another version, or too costly, or the answer for wrong clicks");
    /* A version of 0 and of 10. No passes and no lanes. Three valid
     * characters at the least for each of 21 of the salt and 42 of the tag.
     * And a space, an equals sign, a comma and a dollar are a string
     * nowhere that they were not already. */
    check(version == 2 && costly == 2 && unlock >= 189 && format >= 600,
          "and each of those four is met as often as the form of the string says it must be");
    printf("# password: of %d single character changes %d are not a string, %d another version, %d too costly, %d do not validate and %d validate\n",
           format + version + costly + unlock + fine, format, version, costly, unlock, fine);
    /* Every offset with another number in it that a cell still holds. */
    piclock_base64url_decode(stored + OFFSETS, 54, raw, 40);
    for (i = 0, same = 1; i < 10; i++) {
        raw[4 * i] ^= 1;
        memcpy(again, stored, len + 1);
        piclock_base64url_encode(raw, 40, again + OFFSETS);
        again[TAG - 1] = '$';
        same &= piclock_password_read(again, len, &small, &info) == PICLOCK_OK
             && piclock_password_validate(again, len, hash, worked, 5, 1920, &small) == PICLOCK_E_UNLOCK;
        raw[4 * i] ^= 1;
    }
    check(same, "each of the ten offsets with another number in it is a string that does not validate");
    memcpy(again, stored, len + 1);
    again[len] = ' ';
    same = piclock_password_validate(again, len + 1, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
        && piclock_password_validate(stored, len - 1, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
        && piclock_password_validate(stored + 1, len - 1, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
        && piclock_password_validate(stored, 0, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT;
    check(same, "nor one with a character more or fewer at either end");

    /* A cost outside the limits is not acted on, and nothing is allocated. */
    both_allocators(&noted);
    fail_after = -1;
    allocations = 0;
    same = piclock_password_validate(stored, len, hash, worked, 5, 1920, NULL) == PICLOCK_E_COST
        && piclock_password_read(stored, len, NULL, &info) == PICLOCK_E_COST
        && piclock_password_stale(stored, len, &cost, NULL) == 1;
    check(same && allocations == 0, "16 KiB is under what a password may ask, and is refused as too costly to act on with nothing allocated");
    code = piclock_password_validate(stored, len, hash, worked, 5, 1920, &small);
    check(code == PICLOCK_OK && allocations == 1, "where validating for real allocates once, for Argon2");
    fail_after = 0;
    memset(second, 0x5A, sizeof second);
    second_len = 77;
    check(piclock_password_validate(stored, len, hash, worked, 5, 1920, &small) == PICLOCK_E_MEMORY
          && piclock_password_validate(stored, len, hash, worked, 4, 1920, &small) == PICLOCK_E_MEMORY
          && piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_MEMORY
          && piclock_password_dummy(&cost, &small) == PICLOCK_E_MEMORY
          && all_are((const unsigned char *)second, sizeof second, 0x5A) && second_len == 77,
          "memory that cannot be had is said to be that, for a wrong number of clicks too, and nothing is written");
    fail_after = -1;
    allocations = 0;
    check(piclock_password_dummy(&cost, &small) == PICLOCK_OK && allocations == 1,
          "a dummy validation does one derivation");
    other_cost = cost;
    other_cost.memory_kib = 65;
    check(piclock_password_dummy(&other_cost, &small) == PICLOCK_E_ARGUMENT && allocations == 1
          && piclock_password_dummy(NULL, &small) == PICLOCK_E_ARGUMENT
          && piclock_password_dummy(&cost, &wrong) == PICLOCK_E_ARGUMENT,
          "and none for a cost outside the limits");
    both_allocators(NULL);

    /* When a string should be made again. */
    other_cost = cost;
    same = piclock_password_stale(stored, len, &other_cost, &small) == 0;
    other_cost.memory_kib = 17;
    same &= piclock_password_stale(stored, len, &other_cost, &small) == 1;
    other_cost.memory_kib = 15;
    same &= piclock_password_stale(stored, len, &other_cost, &small) == 0;
    other_cost = cost;
    other_cost.passes = 2;
    same &= piclock_password_stale(stored, len, &other_cost, &small) == 1;
    other_cost = cost;
    other_cost.lanes = 2;
    same &= piclock_password_stale(stored, len, &other_cost, &small) == 0;
    same &= piclock_password_stale("x", 1, &cost, &small) == 1 && piclock_password_stale(NULL, 0, &cost, &small) == 1
         && piclock_password_stale(stored, len, &cost, &wrong) == 1 && piclock_password_stale(stored, len, NULL, &small) == 1;
    check(same, "a string is stale when its memory or its passes are under those wanted, or it is not a string. Lanes play no part");

    /* A rehash keeps the offsets and takes a new salt. */
    for (i = 0; i < sizeof script; i++)
        script[i] = (unsigned char)(i * 5 + 1);
    script_len = sizeof script;
    script_at  = 0;
    piclock_set_random(scripted_random);
    other_cost.memory_kib = 32;
    other_cost.passes = 2;
    other_cost.lanes = 1;
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x + 13;
        moved[i].y = worked[i].y - 13;
    }
    code = piclock_password_rehash(stored, len, hash, moved, 5, 1920, &other_cost, &small, again, &again_len);
    piclock_base64url_encode(script, 16, spelt);
    check(code == PICLOCK_OK && script_at == 16 && again_len == strlen(again) && again_len == len
          && memcmp(again, "$piclock$v=1$m=32,t=2,p=1,r=13,n=5$", HEAD) == 0
          && memcmp(again + SALT, spelt, 22) == 0 && memcmp(again + OFFSETS - 1, stored + OFFSETS - 1, 56) == 0,
          "a rehash has the new cost, a new salt and the old offsets, byte for byte");
    piclock_clicks_enrol(worked, 5, 16777216, 16777216, 13, offsets, encoded);
    piclock_base64url_decode(stored + OFFSETS, 54, raw, 40);
    piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, 60, NULL, 0, hash, script, &other_cost, raw, 40, tag);
    piclock_base64url_encode(tag, 32, spelt);
    check(memcmp(again + TAG, spelt, 43) == 0
          && piclock_password_validate(again, again_len, hash, worked, 5, 1920, &small) == PICLOCK_OK,
          "its tag is the one for the clicks first enrolled, not for the clicks just given, 13 pixels off");
    moved[0].x += 1;
    memset(second, 0x5A, sizeof second);
    second_len = 77;
    code = piclock_password_rehash(stored, len, hash, moved, 5, 1920, &other_cost, &small, second, &second_len);
    other_cost.memory_kib = 65;
    check(code == PICLOCK_E_UNLOCK
          && piclock_password_rehash(stored, len, hash, worked, 5, 1920, &other_cost, &small, second, &second_len) == PICLOCK_E_ARGUMENT
          && piclock_password_rehash(stored, len, hash, worked, 5, 0, &cost, &small, second, &second_len) == PICLOCK_E_ARGUMENT
          && piclock_password_rehash("x", 1, hash, worked, 5, 1920, &cost, &small, second, &second_len) == PICLOCK_E_FORMAT
          && piclock_password_rehash(stored, len, hash, worked, 3, 1920, &cost, &small, second, &second_len) == PICLOCK_E_UNLOCK
          && piclock_password_rehash(stored, len, hash, worked, 5, 431, &cost, &small, second, &second_len) == PICLOCK_E_UNLOCK
          && all_are((const unsigned char *)second, sizeof second, 0x5A) && second_len == 77 && script_at == 16,
          "clicks that do not validate, too few of them, a picture too short, a cost outside the limits and a string that is not one: nothing written or drawn");
    script_len = script_at + 15;
    check(piclock_password_rehash(stored, len, hash, worked, 5, 1920, &cost, &small, second, &second_len) == PICLOCK_E_RANDOM
          && all_are((const unsigned char *)second, sizeof second, 0x5A),
          "and so is a rehash when the random source runs dry");
    memcpy(second, stored, len + 1);
    script_len = sizeof script;
    code = piclock_password_rehash(second, len, hash, worked, 5, 1920, &cost, &small, second, &second_len);
    check(code == PICLOCK_OK && memcmp(second, stored, len) != 0
          && piclock_password_validate(second, second_len, hash, worked, 5, 1920, &small) == PICLOCK_OK,
          "a string may be rehashed where it lies");

    /* Ten rehashes, each from clicks at the edge of what is accepted and
     * each time on the other side. Were the clicks enrolled again each
     * time, the point accepted would have walked. */
    memcpy(again, stored, len + 1);
    again_len = len;
    script_at = 0;
    for (round = 0, same = 1; round < 10; round++) {
        for (i = 0; i < 5; i++) {
            moved[i].x = worked[i].x + (round % 2 ? 13 : -13);
            moved[i].y = worked[i].y + (round % 2 ? -13 : 13);
        }
        other_cost.memory_kib = 16 + 4 * (uint32_t)round;
        other_cost.passes = 1;
        other_cost.lanes = 1;
        same &= piclock_password_rehash(again, again_len, hash, moved, 5, 1920, &other_cost, &small, again, &again_len) == PICLOCK_OK;
    }
    for (i = 0; i < 5; i++) {
        moved[i].x = worked[i].x + 14;
        moved[i].y = worked[i].y;
    }
    check(same && memcmp(again + OFFSETS, stored + OFFSETS, 54) == 0 && script_at == 160
          && piclock_password_validate(again, again_len, hash, worked, 5, 1920, &small) == PICLOCK_OK
          && piclock_password_validate(again, again_len, hash, moved, 5, 1920, &small) == PICLOCK_E_UNLOCK,
          "after ten rehashes from clicks 13 pixels off, one way and then the other, the offsets are the first ones and 14 off is still refused");

    /* A new string draws its salt and nothing else. */
    script_at = 0;
    code = piclock_password_generate(hash, worked, 5, 13, 1920, 1080, &cost, &small, again, &again_len);
    check(code == PICLOCK_OK && script_at == 16
          && piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &small, script, second, &second_len) == PICLOCK_OK
          && again_len == second_len && memcmp(again, second, again_len + 1) == 0,
          "a new string is the one built from what the random source gave, and it took 16 bytes");
    memset(second, 0x5A, sizeof second);
    for (i = 0, same = 1; i < 16; i++) {
        script_len = i;
        script_at  = 0;
        same &= piclock_password_generate(hash, worked, 5, 13, 1920, 1080, &cost, &small, second, &second_len) == PICLOCK_E_RANDOM;
    }
    script_len = 0;
    script_at  = 0;
    check(same && all_are((const unsigned char *)second, sizeof second, 0x5A)
          && piclock_password_generate(hash, worked, 3, 13, 1920, 1080, &cost, &small, second, &second_len) == PICLOCK_E_CLICK_COUNT
          && piclock_password_generate(hash, worked, 5, 19, 1920, 1080, &cost, &small, second, &second_len) == PICLOCK_E_ARGUMENT,
          "a source that runs dry at any byte writes nothing, and what can be refused without it is refused first");
    piclock_set_random(NULL);
    code = piclock_password_generate(hash, worked, 5, 13, 1920, 1080, &cost, &small, again, &again_len);
    same = code == PICLOCK_OK
        && piclock_password_generate(hash, worked, 5, 13, 1920, 1080, &cost, &small, second, &second_len) == PICLOCK_OK;
    check(same && memcmp(again, second, HEAD) == 0 && memcmp(again + SALT, second + SALT, 22) != 0
          && memcmp(again + OFFSETS - 1, second + OFFSETS - 1, 56) == 0
          && memcmp(again + TAG, second + TAG, 43) != 0
          && piclock_password_validate(again, again_len, hash, worked, 5, 1920, &small) == PICLOCK_OK
          && piclock_password_validate(second, second_len, hash, worked, 5, 1920, &small) == PICLOCK_OK,
          "two strings from one picture and clicks share the cost, the radius, the count and the offsets, and nothing else, and both validate");

    /* What cannot be built. */
    memset(second, 0x5A, sizeof second);
    second_len = 77;
    other_cost = cost;
    other_cost.memory_kib = 7;
    same = piclock_password_build(hash, worked, 5, 13, 1920, 1080, &other_cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, NULL, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &wrong, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 13, 0, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 13, 1920, 16777217, &cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 19, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 121, 3887, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 5, 13, 1920, 1080, &cost, &small, NULL, second, &second_len) == PICLOCK_E_ARGUMENT
        && piclock_password_build(hash, worked, 3, 19, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_ARGUMENT;
    same &= piclock_password_build(hash, worked, 3, 13, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_CLICK_COUNT
         && piclock_password_build(hash, worked, 17, 13, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_CLICK_COUNT;
    memcpy(moved, worked, sizeof worked);
    moved[4].y = 1080;
    same &= piclock_password_build(hash, moved, 5, 13, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_CLICK_OUTSIDE;
    for (i = 0; i < 5; i++) {
        moved[i].x = 500 + (int64_t)(i % 2) * 400;
        moved[i].y = 500;
    }
    same &= piclock_password_build(hash, moved, 5, 13, 1920, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_E_CLICK_PLACES;
    check(same && all_are((const unsigned char *)second, sizeof second, 0x5A) && second_len == 77,
          "a cost outside the limits, a side that is none, a radius off the ladder or too wide for the picture, and clicks that enrolment refuses: nothing is built and nothing written");
    memcpy(moved, worked, sizeof worked);
    moved[4].y = 1080;
    check(piclock_password_build(hash, moved, 5, 13, 1920, 1081, &cost, &small, salt, second, &second_len) == PICLOCK_OK
          && piclock_password_build(hash, worked, 5, 121, 3888, 1080, &cost, &small, salt, second, &second_len) == PICLOCK_OK,
          "where one pixel more of picture is enough for each");

    /* The longest string there is. Each of these is the string above with
     * another head put on it and zeros for the rest. */
    at = 0;
    memcpy(again, "$piclock$v=1$m=4294967295,t=4294967295,p=16777215,r=29524,n=16$", 63);
    at = 63;
    memset(again + at, 'A', 22);
    again[at + 22] = '$';
    memset(again + at + 23, 'A', 171);
    again[at + 194] = '$';
    memset(again + at + 195, 'A', 43);
    again[at + 238] = '\0';
    code = piclock_password_read(again, strlen(again), &widest, &info);
    check(strlen(again) == PICLOCK_PASSWORD_MAX && PICLOCK_PASSWORD_MAX == 301 && code == PICLOCK_OK
          && info.cost.memory_kib == 0xFFFFFFFFUL && info.cost.passes == 0xFFFFFFFFUL && info.cost.lanes == 16777215
          && info.radius == 29524 && info.count == 16,
          "the longest a string can be is 301 characters, and it is read under limits wide enough for it");
    check(piclock_password_read(again, strlen(again), &small, &info) == PICLOCK_E_COST
          && piclock_password_validate(again, strlen(again), hash, worked, 5, 16777216, NULL) == PICLOCK_E_COST,
          "and is too costly under any narrower");
    memcpy(second, "$piclock$v=1$m=1048576,t=16,p=4,r=29524,n=16$", 45);
    memcpy(second + 45, again + 63, 239);
    check(strlen(second) == 283 && piclock_password_read(second, 283, NULL, &info) == PICLOCK_OK
          && info.cost.memory_kib == 1048576 && info.cost.passes == 16 && info.cost.lanes == 4,
          "the longest under the limits a password has when none are given is 283");
    memcpy(second, "$piclock$v=1$m=4294967296,t=1,p=1,r=29524,n=16$", 47);
    memcpy(second + 47, again + 63, 239);
    same = piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second, "$piclock$v=1$m=016,t=1,p=1,r=29524,n=16$", 40);
    memcpy(second + 40, again + 63, 239);
    same &= piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second, "$piclock$v=1$m=16,t=1,p=1,r=29524,n=016$", 40);
    memcpy(second + 40, again + 63, 239);
    same &= piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second, "$piclock$v=1$m=16,t=1,p=1,r=29525,n=16$", 39);
    memcpy(second + 39, again + 63, 239);
    same &= piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second, "$piclock$v=1$m=16,t=1,p=1,r=29524,n=17$", 39);
    memcpy(second + 39, again + 63, 239);
    same &= piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second, "$piclock$v=1$m=16,t=1,p=1,r=29524,n=15$", 39);
    memcpy(second + 39, again + 63, 239);
    same &= piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_FORMAT;
    check(same, "a number past 32 bits, a number with a leading zero, a radius off the ladder, 17 clicks, and 15 with the offsets of 16 are not a string");
    memcpy(second, "$piclock$v=2$m=16,t=1,p=1,r=29524,n=16$", 39);
    memcpy(second + 39, again + 63, 239);
    same = piclock_password_read(second, strlen(second), &widest, &info) == PICLOCK_E_VERSION
        && piclock_password_read("$piclock$v=2", 12, &widest, &info) == PICLOCK_E_VERSION
        && piclock_password_read("$piclock$v=0", 12, &widest, &info) == PICLOCK_E_VERSION
        && piclock_password_read("$piclock$v=01$", 14, &widest, &info) == PICLOCK_E_VERSION
        && piclock_password_read("$piclock$v=4294967295$", 22, &widest, &info) == PICLOCK_E_VERSION
        && piclock_password_read("$piclock$v=4294967296$", 22, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$piclock$v=$", 12, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$piclock$v=", 11, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$piclock$v=-1$", 14, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$piclock$v=1", 12, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$piclock$v=1x", 13, &widest, &info) == PICLOCK_E_FORMAT
        && piclock_password_read("$PICLOCK$v=2$", 13, &widest, &info) == PICLOCK_E_FORMAT;
    check(same, "a version that is a number and is not 1 is another version whatever follows it, and a version that is no number is not a string");
    /* The first offset as the bytes a9 e6 00 00 and then a8 e6 00 00. */
    memcpy(second, again, 302);
    memcpy(second + 86, "qeYA", 4);
    same = piclock_base64url_decode(second + 86, 171, raw, 128) == PICLOCK_OK && keys_load32(raw) == 59049
        && piclock_password_read(second, 301, &widest, &info) == PICLOCK_E_FORMAT;
    memcpy(second + 86, "qOYA", 4);
    same &= piclock_base64url_decode(second + 86, 171, raw, 128) == PICLOCK_OK && keys_load32(raw) == 59048
         && piclock_password_read(second, 301, &widest, &info) == PICLOCK_OK;
    check(same, "an offset of 59049 at that radius is not one a cell holds, and 59048 is");

    /* A header is not a stored string, nor a stored string a header. */
    memset(&secret, 0, sizeof secret);
    secret.image_hash = hash;
    secret.clicks     = worked;
    secret.count      = 5;
    memset(&seed, 'x', sizeof seed);
    code = piclock_header_build(&secret, 13, 1920, 1080, &cost, &small, &seed, header);
    check(code == PICLOCK_OK
          && piclock_password_validate((const char *)header, 307, hash, worked, 5, 1920, &small) == PICLOCK_E_FORMAT
          && piclock_password_read((const char *)header, 307, &small, &info) == PICLOCK_E_FORMAT
          && piclock_password_stale((const char *)header, 307, &cost, &small) == 1
          && piclock_header_read((const unsigned char *)stored, len, &small, &shown) == PICLOCK_E_FORMAT
          && piclock_header_open((const unsigned char *)stored, len, &secret, 1920, &small, tag, NULL) == PICLOCK_E_FORMAT,
          "the header of a locked file is not a stored string, and a stored string is not a header");
}

/* ---- the table another extension is given -------------------------------- */

/* The members as a stranger calls them, with nothing of perl in between: so
 * that the sanitizers see every buffer at its exact size and every refusal.
 * t/60-abi.t holds the same members against the Perl functions. */
static void abi_checks(void)
{
    static const unsigned char png[] = {
        0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
        0, 0, 0x07, 0x80, 0, 0, 0x04, 0x38, 'a', 'n', 'd', ' ', 't', 'h', 'e', ' ', 'r', 'e', 's', 't'
    };
    static const piclock_click worked[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const char spelt[]  = "412,96 1310,540 88,901 960,333 1702,77";
    static const char spaced[] = "412,96 1310,540 88,901 960,333 1702,77 ";
    static const piclock_abi_cost cheap = { 1024, 1, 1 }, dearer = { 2048, 2, 1 }, unfit = { 1023, 1, 1 };
    static const piclock_cost engine_cheap = { 1024, 1, 1 }, engine_dearer = { 2048, 2, 1 };
    static const size_t counts[] = { 0, 1, 3, 17, 40, (size_t)-1 };
    const piclock_abi *t = piclock_abi_table();
    piclock_allocator noted = { noted_malloc, realloc, free };
    piclock_abi shorter;
    piclock_abi_click pairs[5], moved[5], *one;
    piclock_abi_offer offer, by_text, other;
    unsigned char hash[64], want_hash[64], changed[64];
    char want[PICLOCK_PASSWORD_MAX + 1], expect[PICLOCK_PASSWORD_MAX + 1];
    char made[PICLOCK_ABI_STORED_ROOM + 8], *exact, *text, *kept;
    uint32_t width, height, radius = 13;
    size_t want_len, expect_len, len, i;
    int code, why, same;

    /* The table itself. */
    check(t != NULL && t == piclock_abi_table() && PICLOCK_ABI_VERSION == 1
          && t->abi_version == PICLOCK_ABI_VERSION && t->size == sizeof(piclock_abi)
          && sizeof(piclock_abi) == 8 + 8 * sizeof t->error_message
          && offsetof(piclock_abi, picture_bytes) == 8
          && offsetof(piclock_abi, error_message) == 8 + 7 * sizeof t->error_message,
          "the table is one table at version 1: two numbers and eight pointers, with nothing between them");
    check(t->picture_bytes && t->picture_file && t->password_generate && t->password_validate
          && t->password_needs_rehash && t->password_rehash && t->password_dummy
          && t->error_message,
          "and each of the eight is there");
    shorter = *t;
    shorter.size = (uint32_t)offsetof(piclock_abi, password_validate);
    check(PICLOCK_ABI_HAS(t, error_message) && PICLOCK_ABI_HAS(&shorter, password_generate)
          && !PICLOCK_ABI_HAS(&shorter, password_validate) && !PICLOCK_ABI_HAS(&shorter, error_message),
          "a shorter table has the members that end inside it and no other");
    shorter.size = (uint32_t)offsetof(piclock_abi, password_validate) + (uint32_t)sizeof t->error_message - 1;
    check(!PICLOCK_ABI_HAS(&shorter, password_validate), "nor one that ends a byte past it");

    /* A picture. */
    keys_hashed(NULL, 0, "piclock image", png, sizeof png, want_hash, 64);
    memset(hash, 0xA5, sizeof hash);
    width = height = 7;
    check((t->picture_bytes)(png, sizeof png, hash, &width, &height) == PICLOCK_ABI_OK
          && memcmp(hash, want_hash, 64) == 0 && width == 1920 && height == 1080,
          "picture_bytes gives the hash of a picture and the size its header has");
    keys_hashed(NULL, 0, "piclock image", (const unsigned char *)"no picture", 10, want_hash, 64);
    width = height = 7;
    check((t->picture_bytes)("no picture", 10, hash, &width, &height) == PICLOCK_ABI_E_IMAGE
          && memcmp(hash, want_hash, 64) == 0 && width == 0 && height == 0,
          "bytes that are no picture have their hash all the same, and no size");
    keys_hashed(NULL, 0, "piclock image", (const unsigned char *)"", 0, want_hash, 64);
    check((t->picture_bytes)(NULL, 0, hash, &width, &height) == PICLOCK_ABI_E_IMAGE
          && memcmp(hash, want_hash, 64) == 0,
          "and so do no bytes at all, given as nothing");
    memset(hash, 0xA5, sizeof hash);
    width = height = 7;
    check((t->picture_bytes)(NULL, 1, hash, &width, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_bytes)(png, sizeof png, NULL, &width, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_bytes)(png, sizeof png, hash, NULL, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_bytes)(png, sizeof png, hash, &width, NULL) == PICLOCK_ABI_E_ARGUMENT
          && all_are(hash, 64, 0xA5) && width == 7 && height == 7,
          "a NULL where it reads or writes is refused, and nothing is written");
    errno = 0;
    check((t->picture_file)("ctest/no such picture", hash, &width, &height) == PICLOCK_ABI_E_FILE
          && errno == ENOENT && all_are(hash, 64, 0) && width == 0 && height == 0,
          "picture_file of a file that is not there: errno says so, and no hash and no size are left");
    memset(hash, 0xA5, sizeof hash);
    width = height = 7;
    both_allocators(&noted);
    fail_after = 0;
    check((t->picture_file)("ctest/main.c", hash, &width, &height) == PICLOCK_ABI_E_MEMORY
          && all_are(hash, 64, 0) && width == 0 && height == 0,
          "nor when there is no memory to read one with");
    fail_after = -1;
    both_allocators(NULL);
    check((t->picture_file)("ctest/main.c", hash, &width, &height) == PICLOCK_ABI_E_IMAGE
          && !all_are(hash, 64, 0) && width == 0 && height == 0
          && (t->picture_file)(NULL, hash, &width, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_file)("ctest/main.c", NULL, &width, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_file)("ctest/main.c", hash, NULL, &height) == PICLOCK_ABI_E_ARGUMENT
          && (t->picture_file)("ctest/main.c", hash, &width, NULL) == PICLOCK_ABI_E_ARGUMENT,
          "a file that is no picture has a hash and no size, and a NULL is refused");

    /* A stored string. */
    keys_hashed(NULL, 0, "piclock image", png, sizeof png, hash, 64);
    memcpy(changed, hash, 64);
    changed[0] ^= 1;
    for (i = 0; i < 5; i++) {
        pairs[i].x = worked[i].x;
        pairs[i].y = worked[i].y;
        moved[i].x = worked[i].x - 13;
        moved[i].y = worked[i].y + 13;
    }
    memset(&offer, 0, sizeof offer);
    offer.image_hash = hash;
    offer.width      = 1920;
    offer.height     = 1080;
    offer.clicks     = pairs;
    offer.count      = 5;
    by_text          = offer;
    by_text.clicks   = NULL;
    by_text.count    = 0;
    by_text.text     = spelt;
    by_text.text_len = sizeof spelt - 1;
    for (i = 0; i < sizeof script; i++)
        script[i] = (unsigned char)(i * 7 + 3);
    script_len = sizeof script;
    code = piclock_password_build(hash, worked, 5, 13, 1920, 1080, &engine_cheap, NULL, script, want, &want_len);
    same = piclock_password_build(hash, worked, 5, 13, 1920, 1080, &engine_dearer, NULL, script + 16, expect, &expect_len);
    check(code == PICLOCK_OK && same == PICLOCK_OK, "the engine builds the two strings the table is held to");

    piclock_set_random(scripted_random);
    both_allocators(&noted);
    fail_after = -1;
    script_at = 0;
    memset(made, '#', sizeof made);
    len = 0;
    code = (t->password_generate)(&offer, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, &len);
    check(code == PICLOCK_ABI_OK && len == want_len && memcmp(made, want, want_len + 1) == 0
          && all_are((unsigned char *)made + len + 1, sizeof made - len - 1, '#'),
          "password_generate gives the string the engine builds under the same salt, ended with a zero byte and nothing after it");
    exact = (char *)malloc(PICLOCK_ABI_STORED_ROOM);
    text  = (char *)malloc(sizeof spelt - 1);
    kept  = (char *)malloc(want_len);
    one   = (piclock_abi_click *)malloc(sizeof *one);
    if (!exact || !text || !kept || !one) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    memcpy(text, spelt, sizeof spelt - 1);
    memcpy(kept, want, want_len);
    one[0] = pairs[0];
    by_text.text = text;
    script_at = 0;
    len = 0;
    code = (t->password_generate)(&by_text, NULL, &cheap, exact, PICLOCK_ABI_STORED_ROOM, &len);
    check(code == PICLOCK_ABI_OK && len == want_len && memcmp(exact, want, want_len + 1) == 0,
          "and the same from clicks as text with no byte after them, into room of exactly the size asked, at the radius the picture's size gives");
    memset(made, '#', sizeof made);
    len = 77;
    script_at = 0;
    allocations = 0;
    check((t->password_generate)(&offer, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM - 1, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_generate)(&offer, &radius, &cheap, NULL, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_generate)(&offer, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, NULL) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_generate)(NULL, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_generate)(&offer, &radius, &unfit, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && all_are((unsigned char *)made, sizeof made, '#') && len == 77 && script_at == 0 && allocations == 0,
          "room one byte short, a NULL and a cost no password may ask are refused with nothing written, drawn or derived");
    by_text.text     = spaced;
    by_text.text_len = sizeof spaced - 1;
    check((t->password_generate)(&by_text, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_CLICK_TEXT
          && all_are((unsigned char *)made, sizeof made, '#') && script_at == 0 && allocations == 0,
          "and so is text that is not clicks");
    piclock_set_random(refusing_random);
    check((t->password_generate)(&offer, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_RANDOM
          && all_are((unsigned char *)made, sizeof made, '#') && allocations == 0,
          "no salt to draw is the machine's, told before anything is derived");
    piclock_set_random(scripted_random);
    fail_after = 0;
    check((t->password_generate)(&offer, &radius, &cheap, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_MEMORY
          && all_are((unsigned char *)made, sizeof made, '#') && len == 77,
          "and so is memory that cannot be had, with nothing written");
    fail_after = -1;

    /* The clicks of a login. */
    by_text.text     = text;
    by_text.text_len = sizeof spelt - 1;
    allocations = 0;
    why = -1;
    code = (t->password_validate)(kept, want_len, &offer, &why);
    check(code == 1 && why == PICLOCK_ABI_OK && (t->password_validate)(kept, want_len, &by_text, NULL) == 1
          && allocations == 2,
          "password_validate says yes to the clicks, as numbers and as text, of a string with no byte after it, at a derivation each");
    other = offer;
    other.clicks = moved;
    allocations = 0;
    code = (t->password_validate)(kept, want_len, &other, &why);
    moved[2].y += 1;
    same = (t->password_validate)(kept, want_len, &other, &why);
    moved[2].y -= 1;
    check(code == 1 && same == 0 && why == PICLOCK_ABI_E_UNLOCK && allocations == 2,
          "yes to clicks 13 pixels off, and no to one of them 14 off, after a derivation and no sooner");
    other = offer;
    other.clicks = one;
    for (i = 0, same = 1, allocations = 0; i < sizeof counts / sizeof counts[0]; i++) {
        other.count = counts[i];
        why = -1;
        same &= (t->password_validate)(kept, want_len, &other, &why) == 0 && why == PICLOCK_ABI_E_UNLOCK;
    }
    check(same && allocations == (int)(sizeof counts / sizeof counts[0]),
          "a number of clicks that no string holds is no after a derivation, and not one of them is read: there was one to read");
    by_text.text     = spaced;
    by_text.text_len = sizeof spaced - 1;
    allocations = 0;
    why = -1;
    code = (t->password_validate)(kept, want_len, &by_text, &why);
    check(code == 0 && why == PICLOCK_ABI_E_CLICK_TEXT && allocations == 1
          && (t->password_validate)(kept, want_len, &by_text, NULL) == 0,
          "text that is not clicks is no, named for what it is, AFTER A DERIVATION: an answer at once would say the account is there");
    allocations = 0;
    code = (t->password_validate)(NULL, 0, &by_text, &why);
    same = why == PICLOCK_ABI_E_FORMAT;
    code |= (t->password_validate)("$piclock$v=2$", 13, &offer, &why);
    same &= why == PICLOCK_ABI_E_VERSION;
    code |= (t->password_validate)(kept, want_len - 1, &offer, &why);
    same &= why == PICLOCK_ABI_E_FORMAT;
    check(code == 0 && same && allocations == 0,
          "a stored value that is none, of a later version or cut short is no at once, whatever the clicks are");
    other = offer;
    other.image_hash = changed;
    code = (t->password_validate)(kept, want_len, &other, &why);
    same = why == PICLOCK_ABI_E_UNLOCK;
    other = offer;
    other.width  = 431;
    other.height = 300;
    code |= (t->password_validate)(kept, want_len, &other, &why);
    same &= why == PICLOCK_ABI_E_UNLOCK;
    other.width = 432;
    check(code == 0 && same && (t->password_validate)(kept, want_len, &other, &why) == 1,
          "another picture is no, and so is one too small for the squares of the string, by one pixel");
    allocations = 0;
    other = offer;
    other.width = 0;
    code = (t->password_validate)(kept, want_len, &other, &why);
    same = why == PICLOCK_ABI_E_ARGUMENT;
    other = offer;
    other.text     = spelt;
    other.text_len = sizeof spelt - 1;
    code |= (t->password_validate)(kept, want_len, &other, &why);
    same &= why == PICLOCK_ABI_E_ARGUMENT;
    why = -1;
    code |= (t->password_validate)(kept, want_len, NULL, &why);
    same &= why == PICLOCK_ABI_E_ARGUMENT;
    check(code == 0 && same && allocations == 0 && (t->password_validate)(kept, want_len, NULL, NULL) == 0,
          "an offer with no width, with clicks of both kinds, or that is not there is no at once, and why is the caller's");
    fail_after = 0;
    code = (t->password_validate)(kept, want_len, &offer, &why);
    same = why == PICLOCK_ABI_E_MEMORY;
    code |= (t->password_validate)(kept, want_len, &by_text, &why);
    same &= why == PICLOCK_ABI_E_MEMORY;
    fail_after = -1;
    check(code == 0 && same, "memory that cannot be had is no, and why is the machine's, whatever the clicks were");

    /* Making a string again. */
    check((t->password_needs_rehash)(kept, want_len, &cheap) == 0
          && (t->password_needs_rehash)(kept, want_len, &dearer) == 1
          && (t->password_needs_rehash)(kept, want_len, NULL) == 1
          && (t->password_needs_rehash)(kept, want_len - 1, &cheap) == 1
          && (t->password_needs_rehash)(NULL, 0, &cheap) == 1,
          "password_needs_rehash: no at the string's own cost, yes at a dearer one, at a password's own, and for what is not a string");
    other = offer;
    other.clicks = moved;
    script_at = 16;
    allocations = 0;
    memset(made, '#', sizeof made);
    len = 0;
    code = (t->password_rehash)(kept, want_len, &other, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len);
    check(code == PICLOCK_ABI_OK && len == expect_len && memcmp(made, expect, expect_len + 1) == 0 && allocations == 2
          && all_are((unsigned char *)made + len + 1, sizeof made - len - 1, '#'),
          "password_rehash from clicks 13 pixels off gives the string the engine builds from the clicks first enrolled: the points accepted have not moved");
    memcpy(exact, want, want_len);
    script_at = 16;
    len = 0;
    code = (t->password_rehash)(exact, want_len, &other, &dearer, exact, PICLOCK_ABI_STORED_ROOM, &len);
    check(code == PICLOCK_ABI_OK && len == expect_len && memcmp(exact, expect, expect_len + 1) == 0,
          "and the same written over the string it was made from");
    memset(made, '#', sizeof made);
    len = 77;
    script_at = 16;
    allocations = 0;
    other = offer;
    other.image_hash = changed;
    code = (t->password_rehash)(kept, want_len, &other, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len);
    same = (t->password_rehash)(kept, want_len, &by_text, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len);
    check(code == PICLOCK_ABI_E_UNLOCK && same == PICLOCK_ABI_E_CLICK_TEXT && allocations == 2 && script_at == 16
          && all_are((unsigned char *)made, sizeof made, '#') && len == 77,
          "clicks that do not validate, or are not clicks, make no new string: a derivation each, nothing drawn and nothing written");
    allocations = 0;
    check((t->password_rehash)(kept, want_len - 1, &offer, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_FORMAT
          && (t->password_rehash)(kept, want_len, &offer, &unfit, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_rehash)(kept, want_len - 1, &offer, &unfit, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_rehash)(kept, want_len, &offer, &dearer, made, PICLOCK_ABI_STORED_ROOM - 1, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_rehash)(kept, want_len, &offer, &dearer, NULL, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_rehash)(kept, want_len, &offer, &dearer, made, PICLOCK_ABI_STORED_ROOM, NULL) == PICLOCK_ABI_E_ARGUMENT
          && (t->password_rehash)(kept, want_len, NULL, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_ARGUMENT
          && allocations == 0 && all_are((unsigned char *)made, sizeof made, '#'),
          "a string that is not one, a new cost no password may ask, room a byte short and a NULL are refused at once, the cost before the string");
    piclock_set_random(refusing_random);
    allocations = 0;
    code = (t->password_rehash)(kept, want_len, &offer, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len);
    piclock_set_random(scripted_random);
    check(code == PICLOCK_ABI_E_RANDOM && allocations == 1 && all_are((unsigned char *)made, sizeof made, '#'),
          "no salt to draw is told after the clicks have validated, with nothing written");
    for (i = 0, same = 1; i < 2; i++) {
        fail_after = (int)i;
        script_at = 16;
        same &= (t->password_rehash)(kept, want_len, &offer, &dearer, made, PICLOCK_ABI_STORED_ROOM, &len) == PICLOCK_ABI_E_MEMORY
             && all_are((unsigned char *)made, sizeof made, '#') && len == 77;
    }
    fail_after = -1;
    check(same, "and memory that cannot be had for either of its two derivations leaves nothing written");

    /* The login of a person who does not exist. */
    allocations = 0;
    why = -1;
    code = (t->password_dummy)(&cheap, &why);
    check(code == 0 && why == PICLOCK_ABI_OK && allocations == 1 && (t->password_dummy)(&cheap, NULL) == 0 && allocations == 2,
          "password_dummy answers no after one derivation, asked why or not");
    allocations = 0;
    code = (t->password_dummy)(&unfit, &why);
    same = why == PICLOCK_ABI_E_ARGUMENT && allocations == 0;
    fail_after = 0;
    code |= (t->password_dummy)(&cheap, &why);
    fail_after = -1;
    check(code == 0 && same && why == PICLOCK_ABI_E_MEMORY,
          "and no for a cost no password may ask and for memory that cannot be had, each with its own why");
    both_allocators(NULL);
    piclock_set_random(NULL);

    for (code = 0, same = 1; code < PICLOCK_E_COUNT; code++)
        same &= (t->error_message)(code) == piclock_error_message(code);
    check(same && strcmp((t->error_message)(-1), "unknown error") == 0
          && strcmp((t->error_message)(PICLOCK_E_COUNT), "unknown error") == 0,
          "error_message has the engine's words for every answer, and words for a number that is none");

    free(exact);
    free(text);
    free(kept);
    free(one);
}

/* ---- the archive ---------------------------------------------------------- */

/* A stream gathered in memory, which can be told to refuse its Nth piece. */
typedef struct {
    unsigned char *bytes;
    size_t len, room;
    int refuse_at, pieces;
} byte_out;

static int byte_sink(void *ctx, const uint8_t *bytes, size_t len)
{
    byte_out *o = (byte_out *)ctx;

    if (o->pieces++ == o->refuse_at)
        return PICLOCK_E_RANDOM;
    if (len > o->room - o->len) {
        o->room  = (o->len + len) * 2 + 256;
        o->bytes = (unsigned char *)realloc(o->bytes, o->room);
        if (!o->bytes) {
            printf("Bail out! no memory\n");
            exit(2);
        }
    }
    memcpy(o->bytes + o->len, bytes, len);
    o->len += len;
    return PICLOCK_OK;
}

static void byte_out_empty(byte_out *o)
{
    o->len       = 0;
    o->pieces    = 0;
    o->refuse_at = -1;
}

static uint32_t draw_seed;

static unsigned draw(void)
{
    draw_seed = draw_seed * 1664525u + 1013904223u;
    return draw_seed >> 8;
}

/* An allocator that counts what is still held, and fails when told to. */
static int held_live = 0;

static void *held_malloc(size_t size)
{
    void *p = counting_malloc(size);

    if (p)
        held_live++;
    return p;
}

static void *held_realloc(void *old, size_t size)
{
    void *p;

    if (fail_after == 0)
        return NULL;
    if (fail_after > 0)
        fail_after--;
    p = realloc(old, size);
    if (p && !old)
        held_live++;
    return p;
}

static void held_free(void *p)
{
    if (p)
        held_live--;
    free(p);
}

/* The rules of the format a second time, written from the contract and not
 * from the engine: a list of everything taken so far, and a comparison of
 * two paths with / counted lower than every other byte. The engine keeps one
 * path and compares one name. The two must take and refuse the same things. */
#define MODEL_PATH 40
#define MODEL_DATA 8
#define MODEL_MOST 14

typedef struct {
    int           type;
    unsigned char path[MODEL_PATH];
    size_t        path_len;
    unsigned char target[MODEL_DATA];
    size_t        target_len;
    uint32_t      mode, nanoseconds;
    int64_t       seconds;
    uint64_t      size;
    unsigned char data[MODEL_DATA];
} model_entry;

enum { TAKEN = 0, NO_FIELD, NO_KIND, NO_ROOT, NO_PATH, NO_PARENT, NO_ORDER, REASONS };

static int model_path_fits(const unsigned char *p, size_t n)
{
    size_t start = 0, end, parts = 0;

    if (n < 1 || n > 65535)
        return 0;
    while (start <= n) {
        for (end = start; end < n && p[end] != '/'; end++)
            if (p[end] == 0)
                return 0;
        if (end == start || end - start > 255)
            return 0;
        if (end - start == 1 && p[start] == '.')
            return 0;
        if (end - start == 2 && p[start] == '.' && p[start + 1] == '.')
            return 0;
        parts++;
        start = end + 1;
    }
    return parts <= 100;
}

static int model_before(const unsigned char *a, size_t an, const unsigned char *b, size_t bn)
{
    size_t i;

    for (i = 0; i < an && i < bn; i++)
        if (a[i] != b[i])
            return a[i] == '/' || (b[i] != '/' && a[i] < b[i]);
    return an < bn;
}

static int model_takes(const model_entry *taken, size_t count, const model_entry *e)
{
    size_t i, parent = e->path_len;
    int found = 0;

    if (e->type != 'D' && e->type != 'F' && e->type != 'L')
        return NO_KIND;
    if (e->nanoseconds > 999999999)
        return NO_FIELD;
    if (e->type == 'L') {
        if (e->target_len < 1)
            return NO_FIELD;
        for (i = 0; i < e->target_len; i++)
            if (!e->target[i])
                return NO_FIELD;
    } else if (e->mode > 0777 || e->size > (uint64_t)INT64_MAX) {
        return NO_FIELD;
    }
    if (count == 0)
        return e->type == 'D' && e->path_len == 0 ? TAKEN : NO_ROOT;
    if (!model_path_fits(e->path, e->path_len))
        return NO_PATH;
    while (parent > 0 && e->path[parent - 1] != '/')
        parent--;
    if (parent > 0)
        parent--;
    for (i = 0; i < count; i++)
        if (taken[i].type == 'D' && taken[i].path_len == parent
            && memcmp(taken[i].path, e->path, parent) == 0)
            found = 1;
    if (!found)
        return NO_PARENT;
    return model_before(taken[count - 1].path, taken[count - 1].path_len, e->path, e->path_len)
        ? TAKEN : NO_ORDER;
}

static void model_le(unsigned char *p, uint64_t v, int bytes)
{
    int i;

    for (i = 0; i < bytes; i++)
        p[i] = (unsigned char)(v >> (8 * i));
}

/* A record written out by hand, with a file's data after it. */
static size_t model_write(unsigned char *out, const model_entry *e)
{
    size_t at = 5;

    out[0] = (unsigned char)e->type;
    model_le(out + at, e->path_len, 2);
    at += 2;
    memcpy(out + at, e->path, e->path_len);
    at += e->path_len;
    if (e->type == 'L') {
        model_le(out + at, e->target_len, 2);
        at += 2;
        memcpy(out + at, e->target, e->target_len);
        at += e->target_len;
    } else {
        model_le(out + at, e->mode, 4);
        at += 4;
    }
    model_le(out + at, (uint64_t)e->seconds, 8);
    model_le(out + at + 8, e->nanoseconds, 4);
    at += 12;
    if (e->type == 'F') {
        model_le(out + at, e->size, 8);
        at += 8;
    }
    model_le(out + 1, at - 5, 4);
    if (e->type == 'F' && e->size <= MODEL_DATA) {
        memcpy(out + at, e->data, (size_t)e->size);
        at += (size_t)e->size;
    }
    return at;
}

/* The end record for the len bytes before it. */
static size_t model_end(unsigned char *stream, size_t len, uint64_t count, uint64_t sum)
{
    static const uint8_t personal[16] = "piclock archive";
    piclock_blake2b_state hash;

    stream[len] = 'E';
    model_le(stream + len + 1, 48, 4);
    model_le(stream + len + 5, count, 8);
    model_le(stream + len + 13, sum, 8);
    (void)piclock_blake2b_init(&hash, 32, NULL, 0, NULL, personal);
    piclock_blake2b_update(&hash, stream, len);
    piclock_blake2b_final(&hash, stream + len + 21);
    return len + 53;
}

/* A whole stream by hand from a list, right or wrong. */
static size_t model_stream(unsigned char *stream, const model_entry *list, size_t count)
{
    size_t len = 8, i;
    uint64_t sum = 0;

    memcpy(stream, "PICTREE\1", 8);
    for (i = 0; i < count; i++) {
        len += model_write(stream + len, &list[i]);
        if (list[i].type == 'F' && list[i].size <= MODEL_DATA)
            sum += list[i].size;
    }
    return model_end(stream, len, count, sum);
}

/* What a reader tells, held against the list it should be telling. */
typedef struct {
    const model_entry *want;
    size_t count, at, data_at;
    int wrong, files;
    int refuse_entry, refuse_data, refuse_done;
} model_ear;

static int model_heard(void *ctx, const piclock_tree_entry *e)
{
    model_ear *ear = (model_ear *)ctx;
    const model_entry *w;

    if (ear->refuse_entry >= 0 && (size_t)ear->refuse_entry == ear->at)
        return PICLOCK_E_RANDOM;
    if (ear->at >= ear->count) {
        ear->wrong = 1;
        ear->at++;
        return PICLOCK_OK;
    }
    w = &ear->want[ear->at++];
    ear->data_at = 0;
    if (e->type != w->type || e->path_len != w->path_len || memcmp(e->path, w->path, w->path_len) != 0
        || e->seconds != w->seconds || e->nanoseconds != w->nanoseconds)
        ear->wrong = 1;
    if (w->type == 'L') {
        if (e->target_len != w->target_len || memcmp(e->target, w->target, w->target_len) != 0
            || e->target[e->target_len] != 0)
            ear->wrong = 1;
    } else if (e->mode != w->mode || e->size != w->size) {
        ear->wrong = 1;
    }
    return PICLOCK_OK;
}

static int model_heard_data(void *ctx, const uint8_t *bytes, size_t len)
{
    model_ear *ear = (model_ear *)ctx;
    const model_entry *w;

    if (ear->refuse_data)
        return PICLOCK_E_RANDOM;
    if (ear->at == 0 || ear->at > ear->count) {
        ear->wrong = 1;
        return PICLOCK_OK;
    }
    w = &ear->want[ear->at - 1];
    if (w->type != 'F' || len == 0 || len > w->size - ear->data_at
        || memcmp(bytes, w->data + ear->data_at, len) != 0)
        ear->wrong = 1;
    else
        ear->data_at += len;
    return PICLOCK_OK;
}

static int model_heard_done(void *ctx)
{
    model_ear *ear = (model_ear *)ctx;

    if (ear->refuse_done)
        return PICLOCK_E_RANDOM;
    if (ear->at == 0 || ear->at > ear->count || ear->want[ear->at - 1].type != 'F'
        || ear->data_at != ear->want[ear->at - 1].size)
        ear->wrong = 1;
    ear->files++;
    return PICLOCK_OK;
}

static const piclock_tree_events model_events = { model_heard, model_heard_data, model_heard_done };

static void model_listen(model_ear *ear, const model_entry *want, size_t count)
{
    memset(ear, 0, sizeof *ear);
    ear->want         = want;
    ear->count        = count;
    ear->refuse_entry = -1;
}

/* A stream given to a new reader in pieces of one size, 0 for all at once.
 * What the reader said at the end of it. */
static int tree_parse(const unsigned char *stream, size_t len, size_t piece,
                      const piclock_tree_events *events, void *ctx,
                      uint64_t *records, uint64_t *bytes)
{
    piclock_tree_parser p;
    size_t at, take = 0;
    int code = piclock_tree_parser_begin(&p, events, ctx);

    for (at = 0; code == PICLOCK_OK && at < len; at += take) {
        take = piece && piece < len - at ? piece : len - at;
        code = piclock_tree_parser_feed(&p, stream + at, take);
    }
    if (code == PICLOCK_OK)
        code = piclock_tree_parser_end(&p, records, bytes);
    piclock_tree_parser_free(&p);
    return code;
}

static void model_entry_of(piclock_tree_entry *e, const model_entry *m)
{
    memset(e, 0, sizeof *e);
    e->type        = m->type;
    e->path        = m->path;
    e->path_len    = m->path_len;
    e->target      = m->target;
    e->target_len  = m->target_len;
    e->mode        = m->mode;
    e->seconds     = m->seconds;
    e->nanoseconds = m->nanoseconds;
    e->size        = m->size;
}

/* A list given to a new writer, each file with its data. What the writer
 * said to the last thing asked of it. */
static int tree_replay(const model_entry *list, size_t count, int end, byte_out *out)
{
    piclock_tree_writer w;
    piclock_tree_entry e;
    size_t i;
    int code = piclock_tree_writer_begin(&w, byte_sink, out);

    for (i = 0; code == PICLOCK_OK && i < count; i++) {
        model_entry_of(&e, &list[i]);
        code = piclock_tree_writer_entry(&w, &e);
        if (code == PICLOCK_OK && e.type == 'F' && e.size <= MODEL_DATA)
            code = piclock_tree_writer_data(&w, list[i].data, (size_t)e.size);
    }
    if (code == PICLOCK_OK && end)
        code = piclock_tree_writer_end(&w);
    piclock_tree_writer_free(&w);
    return code;
}

static void model_root(model_entry *e)
{
    memset(e, 0, sizeof *e);
    e->type        = 'D';
    e->mode        = draw() % 01000;
    e->nanoseconds = draw() % 1000000000u;
    e->seconds     = (int64_t)draw();
}

/* Something that might come next: mostly a short name under something
 * already taken, whatever that is, and now and then a thing wrong with it. */
static void model_random(model_entry *e, const model_entry *taken, size_t count)
{
    static const char letters[] = "ab-.B";
    static const int kinds[] = { 'D', 'D', 'D', 'F', 'F', 'F', 'L', 'L' };
    static const int wrong_kinds[] = { 'X', 0, 'd', 'e' };
    const model_entry *base = NULL;
    unsigned char name[4];
    size_t i, n, recent;

    memset(e, 0, sizeof *e);
    e->type = draw() % 50 ? kinds[draw() % 8] : wrong_kinds[draw() % 4];

    n = draw() % 20 ? 1 + draw() % 2 : (draw() % 2 ? 0 : 3);
    for (i = 0; i < n; i++)
        name[i] = (unsigned char)letters[draw() % 5];
    if (n && draw() % 40 == 0)
        name[draw() % n] = draw() % 2 ? '/' : 0;

    if (count) {
        recent = count < 3 ? count : 3;
        switch (draw() % 10) {
        case 0:
            break;
        case 1: case 2: case 3: case 4:
            base = &taken[draw() % count];
            break;
        default:
            base = &taken[count - 1 - draw() % recent];
            break;
        }
    }
    if (base && base->path_len && base->path_len + 1 + n <= MODEL_PATH) {
        memcpy(e->path, base->path, base->path_len);
        e->path[base->path_len] = '/';
        memcpy(e->path + base->path_len + 1, name, n);
        e->path_len = base->path_len + 1 + n;
    } else {
        memcpy(e->path, name, n);
        e->path_len = n;
    }
    /* Under a directory that was never written. */
    if (draw() % 30 == 0 && e->path_len + 2 <= MODEL_PATH) {
        memmove(e->path + 2, e->path, e->path_len);
        e->path[0] = (unsigned char)letters[draw() % 5];
        e->path[1] = '/';
        e->path_len += 2;
    }

    if (e->type != 'L')
        e->mode = draw() % 30 ? draw() % 01000
                : draw() % 2 ? 01000 + draw() % 07000 : 0xFFFFFFFFu;
    e->nanoseconds = draw() % 30 ? draw() % 1000000000u
                   : draw() % 2 ? 1000000000u : 0xFFFFFFFFu;
    e->seconds = (int64_t)(((uint64_t)draw() << 40) ^ ((uint64_t)draw() << 16) ^ draw());
    if (e->type == 'F') {
        e->size = draw() % 30 ? draw() % (MODEL_DATA + 1) : (UINT64_C(1) << 63) + draw();
        for (i = 0; i < MODEL_DATA; i++)
            e->data[i] = (unsigned char)draw();
    }
    if (e->type == 'L') {
        e->target_len = draw() % 30 ? 1 + draw() % MODEL_DATA : 0;
        for (i = 0; i < e->target_len; i++)
            e->target[i] = (unsigned char)(1 + draw() % 255);
        if (e->target_len && draw() % 30 == 0)
            e->target[draw() % e->target_len] = 0;
    }
}

static size_t model_depth(const model_entry *e)
{
    size_t i, depth = e->path_len ? 1 : 0;

    for (i = 0; i < e->path_len; i++)
        depth += e->path[i] == '/';
    return depth;
}

#define TREE_TRIALS 400

/* Random lists, one candidate at a time. The writer is asked for each, by
 * its own calls, and the reader by a stream written by hand. */
static void tree_agreement(void)
{
    model_entry taken[MODEL_MOST + 1], e;
    unsigned char stream[8 + (MODEL_MOST + 1) * 128 + 64];
    byte_out out = { NULL, 0, 0, -1, 0 };
    model_ear ear;
    uint64_t records, bytes, sum;
    unsigned long reasons[REASONS] = { 0 }, tried = 0;
    size_t count, len, deepest = 0, i;
    int trial, step, why, code, each = 1;
    int writer_wrong = 0, reader_wrong = 0, heard_wrong = 0, differ = 0, pieces_wrong = 0, acted = 0;

    draw_seed = 20261128u;
    for (trial = 0; trial < TREE_TRIALS; trial++) {
        count = 0;
        for (step = 0; step < 3 * MODEL_MOST && count < MODEL_MOST; step++) {
            if (count == 0 && draw() % 8)
                model_root(&e);
            else
                model_random(&e, taken, count);
            why = model_takes(taken, count, &e);
            reasons[why]++;
            tried++;
            taken[count] = e;

            byte_out_empty(&out);
            code = tree_replay(taken, count + 1, 0, &out);
            if (code != (why == TAKEN ? PICLOCK_OK : PICLOCK_E_ARGUMENT))
                writer_wrong++;

            len = model_stream(stream, taken, count + 1);
            model_listen(&ear, taken, count + 1);
            records = bytes = 0;
            code = tree_parse(stream, len, 0, &model_events, &ear, &records, &bytes);
            if (code != (why == TAKEN ? PICLOCK_OK : PICLOCK_E_ARCHIVE))
                reader_wrong++;
            /* What is refused is refused before anyone is told of it. */
            if (why != TAKEN && ear.at > count)
                acted++;
            if (why != TAKEN)
                continue;

            count++;
            if (model_depth(&e) > deepest)
                deepest = model_depth(&e);
            for (sum = 0, i = 0; i < count; i++)
                sum += taken[i].type == 'F' ? taken[i].size : 0;
            if (ear.wrong || ear.at != count || records != count || bytes != sum)
                heard_wrong++;
            byte_out_empty(&out);
            code = tree_replay(taken, count, 1, &out);
            if (code != PICLOCK_OK || out.len != len || memcmp(out.bytes, stream, len) != 0)
                differ++;
        }
        if (!count)
            continue;
        len = model_stream(stream, taken, count);
        model_listen(&ear, taken, count);
        code = tree_parse(stream, len, 1 + (size_t)trial % 9, &model_events, &ear, &records, &bytes);
        if (code != PICLOCK_OK || ear.wrong || ear.at != count)
            pieces_wrong++;
    }
    free(out.bytes);
    for (why = 0; why < REASONS; why++)
        each &= reasons[why] > 20;
    printf("# archive: %lu candidates, %lu taken, to %lu deep. refused for a field %lu, a kind %lu, "
           "the root %lu, a path %lu, a parent %lu, the order %lu\n",
           tried, reasons[TAKEN], (unsigned long)deepest, reasons[NO_FIELD], reasons[NO_KIND],
           reasons[NO_ROOT], reasons[NO_PATH], reasons[NO_PARENT], reasons[NO_ORDER]);
    check(each && deepest >= 5, "the candidates of the archive test break every rule and keep every rule, and go deep");
    check(writer_wrong == 0, "the writer takes and refuses what the rules written a second time do");
    check(reader_wrong == 0, "and so does the reader, of streams written by hand");
    check(acted == 0, "an entry the reader refuses is never told to anyone");
    check(heard_wrong == 0, "what the reader tells is what was written: every field, every byte of data");
    check(differ == 0, "the writer's stream is the stream written by hand, byte for byte");
    check(pieces_wrong == 0, "a stream fed in pieces of 1 to 9 bytes reads the same");
}

/* A model entry with a path and no more. */
static void model_named(model_entry *e, int type, const char *path)
{
    memset(e, 0, sizeof *e);
    e->type     = type;
    e->path_len = strlen(path);
    memcpy(e->path, path, e->path_len);
    e->mode = type == 'L' ? 0 : 0644;
    if (type == 'L') {
        e->target[0]  = 't';
        e->target_len = 1;
    }
}

/* One entry of any size after the root, by the writer's calls and by a
 * stream written by hand. 1 when both took it, 0 when both refused it, and
 * -1 when they did not agree or refused it in some other way. */
static int tree_edge(const piclock_tree_entry *entry)
{
    piclock_tree_writer w;
    piclock_tree_entry root;
    byte_out out = { NULL, 0, 0, -1, 0 };
    unsigned char *stream;
    size_t len, at;
    int wrote, read;

    memset(&root, 0, sizeof root);
    root.type = PICLOCK_TREE_DIRECTORY;
    root.mode = 0755;
    wrote = piclock_tree_writer_begin(&w, byte_sink, &out);
    if (wrote == PICLOCK_OK)
        wrote = piclock_tree_writer_entry(&w, &root);
    if (wrote == PICLOCK_OK)
        wrote = piclock_tree_writer_entry(&w, entry);
    if (wrote == PICLOCK_OK && !entry->size)
        wrote = piclock_tree_writer_end(&w);
    piclock_tree_writer_free(&w);

    /* By hand: the magic, the root, the record, and an end that is right. */
    stream = (unsigned char *)malloc(8 + 23 + 5 + 2 + entry->path_len + 2 + entry->target_len + 24 + 53);
    if (!stream) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    memcpy(stream, "PICTREE\1", 8);
    stream[8] = 'D';
    model_le(stream + 9, 18, 4);
    model_le(stream + 13, 0, 2);
    model_le(stream + 15, 0755, 4);
    model_le(stream + 19, 0, 8);
    model_le(stream + 27, 0, 4);
    len = 31;
    at  = len + 5;
    stream[len] = (unsigned char)entry->type;
    model_le(stream + at, entry->path_len, 2);
    memcpy(stream + at + 2, entry->path, entry->path_len);
    at += 2 + entry->path_len;
    if (entry->type == PICLOCK_TREE_LINK) {
        model_le(stream + at, entry->target_len, 2);
        memcpy(stream + at + 2, entry->target, entry->target_len);
        at += 2 + entry->target_len;
    } else {
        model_le(stream + at, entry->mode, 4);
        at += 4;
    }
    model_le(stream + at, (uint64_t)entry->seconds, 8);
    model_le(stream + at + 8, entry->nanoseconds, 4);
    at += 12;
    if (entry->type == PICLOCK_TREE_FILE) {
        model_le(stream + at, entry->size, 8);
        at += 8;
    }
    model_le(stream + len + 1, at - len - 5, 4);
    len  = model_end(stream, at, 2, 0);
    read = tree_parse(stream, len, 0, NULL, NULL, NULL, NULL);

    /* The writer made the same bytes, where it made any. */
    if (wrote == PICLOCK_OK && !entry->size && (out.len != len || memcmp(out.bytes, stream, len) != 0))
        read = -1;
    free(stream);
    free(out.bytes);
    if (wrote == PICLOCK_OK && read == PICLOCK_OK)
        return 1;
    if (wrote == PICLOCK_E_ARGUMENT && read == PICLOCK_E_ARCHIVE)
        return 0;
    return -1;
}

static void tree_edges(void)
{
    static unsigned char long_path[70000], long_target[70000];
    piclock_tree_entry e;
    piclock_tree_parser p;
    piclock_tree_writer w;
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    model_entry list[4];
    unsigned char stream[512], head[5];
    byte_out out = { NULL, 0, 0, -1, 0 };
    model_ear ear;
    uint64_t records, bytes;
    size_t len, i, cut, taken_cuts = 0, taken_flips = 0, taken_ones = 0;
    int code, n, good = 1;
    edge exact;

    memset(long_path, 'n', sizeof long_path);
    memset(long_target, 't', sizeof long_target);
    memset(&e, 0, sizeof e);
    e.type = PICLOCK_TREE_DIRECTORY;
    e.path = long_path;
    e.mode = 0755;

    e.path_len = 255;
    check(tree_edge(&e) == 1, "a name of 255 bytes is taken by the writer and the reader");
    e.path_len = 256;
    check(tree_edge(&e) == 0, "and one of 256 by neither");

    /* One component, and two with no record for the first of them. */
    for (i = 1; i < 300; i += 2)
        long_path[i] = '/';
    e.path_len = 1;
    check(tree_edge(&e) == 1, "one component is taken");
    e.path_len = 3;
    check(tree_edge(&e) == 0, "a path whose directory was never written is not");
    for (i = 1; i < 300; i += 2)
        long_path[i] = 'n';

    e.type       = PICLOCK_TREE_LINK;
    e.mode       = 0;
    e.path_len   = 1;
    e.target     = long_target;
    e.target_len = 65535;
    check(tree_edge(&e) == 1, "a target of 65535 bytes is taken by both");
    e.target_len = 1;
    check(tree_edge(&e) == 1, "and one of a single byte");
    long_target[0] = 0;
    check(tree_edge(&e) == 0, "but not a single zero byte");
    long_target[0] = 't';

    e.type       = PICLOCK_TREE_FILE;
    e.target     = NULL;
    e.target_len = 0;
    e.mode       = 0777;
    check(tree_edge(&e) == 1, "a mode of 0777 is taken");
    e.mode = 01000;
    check(tree_edge(&e) == 0, "and one of 01000 is not");
    e.mode        = 0;
    e.nanoseconds = 999999999;
    e.seconds     = INT64_MIN;
    check(tree_edge(&e) == 1, "the earliest second there is, and the last nanosecond of it, are taken");
    e.seconds = INT64_MAX;
    check(tree_edge(&e) == 1, "and the latest second");
    e.nanoseconds = 1000000000;
    check(tree_edge(&e) == 0, "a thousand million nanoseconds are not");
    e.nanoseconds = 0;

    /* A hundred directories, one in another, and then one more. */
    {
        piclock_tree_entry step;
        int deep = PICLOCK_OK, deeper;

        memset(&step, 0, sizeof step);
        step.type = PICLOCK_TREE_DIRECTORY;
        byte_out_empty(&out);
        deep = piclock_tree_writer_begin(&w, byte_sink, &out);
        if (deep == PICLOCK_OK)
            deep = piclock_tree_writer_entry(&w, &step);
        for (i = 1; i < 300; i += 2)
            long_path[i] = '/';
        step.path = long_path;
        for (n = 1; deep == PICLOCK_OK && n <= 100; n++) {
            step.path_len = (size_t)(2 * n - 1);
            deep = piclock_tree_writer_entry(&w, &step);
        }
        check(deep == PICLOCK_OK, "the writer takes a hundred directories one inside another");
        step.path_len = 201;
        deeper = piclock_tree_writer_entry(&w, &step);
        check(deeper == PICLOCK_E_ARGUMENT, "and refuses the next one down");
        piclock_tree_writer_free(&w);
        /* The same to the reader: what the writer made, and one record more
         * by hand before an end that is right. */
        {
            unsigned char *all = (unsigned char *)malloc(out.len + 512);
            size_t at = out.len;

            if (!all) {
                printf("Bail out! no memory\n");
                exit(2);
            }
            memcpy(all, out.bytes, out.len);
            len = model_end(all, at, 101, 0);
            check(tree_parse(all, len, 0, NULL, NULL, &records, NULL) == PICLOCK_OK && records == 101,
                  "the reader takes the hundred");
            all[at] = 'D';
            model_le(all + at + 1, 2 + 201 + 16, 4);
            model_le(all + at + 5, 201, 2);
            memcpy(all + at + 7, long_path, 201);
            memset(all + at + 7 + 201, 0, 16);
            len = model_end(all, at + 5 + 2 + 201 + 16, 102, 0);
            check(tree_parse(all, len, 0, NULL, NULL, NULL, NULL) == PICLOCK_E_ARCHIVE,
                  "and refuses the next one down");
            free(all);
        }
        for (i = 1; i < 300; i += 2)
            long_path[i] = 'n';
    }

    /* A length that is a lie is refused from the five bytes that tell it. */
    code = piclock_tree_parser_begin(&p, NULL, NULL);
    if (code == PICLOCK_OK)
        code = piclock_tree_parser_feed(&p, (const unsigned char *)"PICTREE\1", 8);
    head[0] = 'L';
    model_le(head + 1, (uint64_t)PICLOCK_TREE_BODY_MAX + 1, 4);
    check(code == PICLOCK_OK && piclock_tree_parser_feed(&p, head, 5) == PICLOCK_E_ARCHIVE,
          "a body a byte longer than any record has is refused before a byte of it comes");
    check(piclock_tree_parser_feed(&p, head, 1) == PICLOCK_E_ARCHIVE, "and nothing after a refusal is looked at");
    check(piclock_tree_parser_end(&p, NULL, NULL) == PICLOCK_E_ARCHIVE, "nor is such a stream whole");
    piclock_tree_parser_free(&p);
    piclock_tree_parser_free(&p);

    /* A file that says it is as long as a file can be is taken as a record,
     * and one a byte longer is not. Neither has its data. */
    model_named(&list[0], 'D', "");
    model_named(&list[1], 'F', "f");
    list[0].mode = 0700;
    list[1].size = (uint64_t)INT64_MAX;
    len = 8 + model_write(stream + 8, &list[0]);
    memcpy(stream, "PICTREE\1", 8);
    len += model_write(stream + len, &list[1]);
    model_listen(&ear, list, 2);
    code = piclock_tree_parser_begin(&p, &model_events, &ear);
    if (code == PICLOCK_OK)
        code = piclock_tree_parser_feed(&p, stream, len);
    check(code == PICLOCK_OK && ear.at == 2 && !ear.wrong, "a file of 2 to the 63 less one bytes is a record that is taken");
    check(piclock_tree_parser_end(&p, NULL, NULL) == PICLOCK_E_ARCHIVE, "though a stream that ends there is not whole");
    piclock_tree_parser_free(&p);
    list[1].size = (uint64_t)INT64_MAX + 1;
    len = 8 + model_write(stream + 8, &list[0]);
    len += model_write(stream + len, &list[1]);
    model_listen(&ear, list, 2);
    check(tree_parse(stream, len, 0, &model_events, &ear, NULL, NULL) == PICLOCK_E_ARCHIVE && ear.at == 1,
          "a file a byte longer than that is refused, and nobody is told of it");

    /* A small stream that is right, for the cuts and the changes. */
    model_named(&list[1], 'F', "a");
    model_named(&list[2], 'D', "b");
    model_named(&list[3], 'L', "b/c");
    list[1].size = 5;
    memcpy(list[1].data, "alpha", 5);
    len = model_stream(stream, list, 4);
    model_listen(&ear, list, 4);
    check(tree_parse(stream, len, 0, &model_events, &ear, &records, &bytes) == PICLOCK_OK
          && records == 4 && bytes == 5 && ear.at == 4 && ear.files == 1 && !ear.wrong,
          "a stream of a file, a directory and a link in it is read");

    /* Each cut ends where memory that may not be touched begins. */
    for (cut = 0; cut < len; cut++) {
        exact = edged_copy(stream, cut);
        taken_cuts += tree_parse(exact.bytes, cut, 0, NULL, NULL, NULL, NULL) != PICLOCK_E_ARCHIVE;
        taken_ones += tree_parse(exact.bytes, cut, 1, NULL, NULL, NULL, NULL) != PICLOCK_E_ARCHIVE;
        unedged(exact);
    }
    check(taken_cuts == 0 && taken_ones == 0, "cut short anywhere it is not whole, fed at once or a byte at a time");
    exact = edged_copy(stream, len);
    for (i = 0; i < 8 * len; i++) {
        exact.bytes[i / 8] ^= (unsigned char)(1u << (i % 8));
        taken_flips += tree_parse(exact.bytes, len, 0, NULL, NULL, NULL, NULL) != PICLOCK_E_ARCHIVE;
        exact.bytes[i / 8] ^= (unsigned char)(1u << (i % 8));
    }
    check(taken_flips == 0, "with any one bit of it changed it is refused");
    check(tree_parse(exact.bytes, len, 0, NULL, NULL, NULL, NULL) == PICLOCK_OK, "and with every bit put back it is read");
    unedged(exact);
    memcpy(stream + len, "!", 1);
    check(tree_parse(stream, len + 1, 0, NULL, NULL, NULL, NULL) == PICLOCK_E_ARCHIVE, "a byte after the end is refused");

    /* Whoever listens can stop the reading, and what they said is passed on. */
    for (n = 0; n < 4; n++) {
        model_listen(&ear, list, 4);
        ear.refuse_entry = n;
        good &= tree_parse(stream, len, 3, &model_events, &ear, NULL, NULL) == PICLOCK_E_RANDOM && ear.at == (size_t)n;
    }
    check(good, "a listener that refuses an entry stops the reading there, with its own answer");
    model_listen(&ear, list, 4);
    ear.refuse_data = 1;
    check(tree_parse(stream, len, 0, &model_events, &ear, NULL, NULL) == PICLOCK_E_RANDOM && ear.at == 2,
          "one that refuses a file's data stops it there");
    model_listen(&ear, list, 4);
    ear.refuse_done = 1;
    check(tree_parse(stream, len, 0, &model_events, &ear, NULL, NULL) == PICLOCK_E_RANDOM && ear.at == 2,
          "and so does one that refuses the end of a file");
    list[1].size = 0;
    i = model_stream(stream, list, 4);
    model_listen(&ear, list, 4);
    ear.refuse_done = 1;
    check(tree_parse(stream, i, 0, &model_events, &ear, NULL, NULL) == PICLOCK_E_RANDOM && ear.at == 2,
          "or the end of a file that is empty");
    model_listen(&ear, list, 4);
    check(tree_parse(stream, i, 0, &model_events, &ear, NULL, NULL) == PICLOCK_OK && ear.files == 1 && !ear.wrong,
          "an empty file has its end told, with no data before it");
    list[1].size = 5;

    /* A writer whose stream cannot be written says what it was told. */
    good = 1;
    for (n = 0; n < 40 && good; n++) {
        byte_out_empty(&out);
        out.refuse_at = n;
        code = tree_replay(list, 4, 1, &out);
        if (code == PICLOCK_OK)
            break;
        good &= code == PICLOCK_E_RANDOM;
    }
    check(good && n > 8 && n < 40, "a writer whose stream refuses any one of its pieces passes the refusal on");

    /* What a writer will not do out of turn. */
    byte_out_empty(&out);
    model_entry_of(&e, &list[1]);
    code = piclock_tree_writer_begin(&w, byte_sink, &out);
    check(code == PICLOCK_OK && piclock_tree_writer_end(&w) == PICLOCK_E_ARGUMENT, "a writer does not end a stream with no root in it");
    check(piclock_tree_writer_data(&w, (const unsigned char *)"x", 1) == PICLOCK_E_ARGUMENT, "nor take data before any entry");
    piclock_tree_writer_free(&w);
    code = piclock_tree_writer_begin(&w, byte_sink, &out);
    model_entry_of(&e, &list[0]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    model_entry_of(&e, &list[1]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    check(code == PICLOCK_OK && piclock_tree_writer_data(&w, list[1].data, 2) == PICLOCK_OK, "a file's data can come in pieces");
    check(piclock_tree_writer_end(&w) == PICLOCK_E_ARGUMENT, "a writer does not end a stream in the middle of a file");
    check(piclock_tree_writer_data(&w, list[1].data, 1) == PICLOCK_E_ARGUMENT, "and after it has refused it writes no more");
    piclock_tree_writer_free(&w);
    code = piclock_tree_writer_begin(&w, byte_sink, &out);
    model_entry_of(&e, &list[0]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    model_entry_of(&e, &list[1]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    check(code == PICLOCK_OK && piclock_tree_writer_data(&w, (const unsigned char *)"alphabet", 6) == PICLOCK_E_ARGUMENT,
          "a byte more than a file's size is refused");
    piclock_tree_writer_free(&w);
    code = piclock_tree_writer_begin(&w, byte_sink, &out);
    model_entry_of(&e, &list[0]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    model_entry_of(&e, &list[1]);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_entry(&w, &e);
    model_entry_of(&e, &list[2]);
    check(code == PICLOCK_OK && piclock_tree_writer_entry(&w, &e) == PICLOCK_E_ARGUMENT,
          "and so is the next entry while a file's data is owed");
    piclock_tree_writer_free(&w);
    piclock_tree_writer_free(&w);
    check(piclock_tree_writer_begin(NULL, byte_sink, &out) == PICLOCK_E_ARGUMENT
          && piclock_tree_writer_begin(&w, NULL, &out) == PICLOCK_E_ARGUMENT
          && piclock_tree_parser_begin(NULL, NULL, NULL) == PICLOCK_E_ARGUMENT,
          "a writer with nowhere to write, and no writer and no reader at all, are refused");
    piclock_tree_writer_free(NULL);
    piclock_tree_parser_free(NULL);

    /* With no memory to be had. */
    both_allocators(&hooked);
    held_live = 0;
    good = 1;
    for (n = 0; n < 2; n++) {
        fail_after = n;
        good &= piclock_tree_parser_begin(&p, NULL, NULL) == PICLOCK_E_MEMORY && held_live == 0;
        good &= piclock_tree_parser_feed(&p, stream, 1) == PICLOCK_E_ARGUMENT;
        good &= piclock_tree_parser_end(&p, NULL, NULL) == PICLOCK_E_ARGUMENT;
        piclock_tree_parser_free(&p);
    }
    fail_after = 0;
    good &= piclock_tree_writer_begin(&w, byte_sink, &out) == PICLOCK_E_MEMORY && held_live == 0;
    good &= piclock_tree_writer_entry(&w, &e) == PICLOCK_E_ARGUMENT;
    piclock_tree_writer_free(&w);
    fail_after = -1;
    check(good, "a reader and a writer that cannot have their memory say so, hold none, and do nothing after");
    len  = model_stream(stream, list, 4);
    good = tree_parse(stream, len, 0, NULL, NULL, NULL, NULL) == PICLOCK_OK && held_live == 0;
    byte_out_empty(&out);
    good &= tree_replay(list, 4, 1, &out) == PICLOCK_OK && held_live == 0;
    check(good, "and one that had it gives it all back");
    both_allocators(NULL);
    free(out.bytes);
}

#ifdef TREE_ON_DISK

/* The lowest handle the system would give next. It is the same before and
 * after anything that closed everything it opened. */
static int lowest_handle(void)
{
    int fd = open(".", O_RDONLY);

    if (fd >= 0)
        close(fd);
    return fd;
}

static void tree_put(const char *base, const char *name, const unsigned char *bytes, size_t len)
{
    char path[512];
    FILE *file;

    snprintf(path, sizeof path, "%s/%s", base, name);
    file = fopen(path, "wb");
    if (!file || fwrite(bytes, 1, len, file) != len || fclose(file) != 0) {
        printf("Bail out! cannot write %s\n", path);
        exit(2);
    }
}

static void tree_dir(const char *base, const char *name)
{
    char path[512];

    snprintf(path, sizeof path, "%s/%s", base, name);
    if (mkdir(path, 0755) != 0) {
        printf("Bail out! cannot make %s\n", path);
        exit(2);
    }
}

/* Takes away a directory the harness made, and all that is in it. */
static void tree_remove(const char *path)
{
    char inner[1024];
    struct stat st;
    struct dirent *entry;
    DIR *dir;

    if (lstat(path, &st) != 0)
        return;
    if (!S_ISDIR(st.st_mode)) {
        unlink(path);
        return;
    }
    chmod(path, 0700);
    dir = opendir(path);
    if (dir) {
        while ((entry = readdir(dir)) != NULL) {
            if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
                continue;
            if (strlen(path) + strlen(entry->d_name) + 2 > sizeof inner)
                continue;
            snprintf(inner, sizeof inner, "%s/%s", path, entry->d_name);
            tree_remove(inner);
        }
        closedir(dir);
    }
    rmdir(path);
}

/* A stream into a directory. What the engine said, and the path it named. */
static int tree_fill(const unsigned char *stream, size_t len, size_t piece, const char *target,
                     char *where, size_t room)
{
    piclock_tree_extractor *x = (piclock_tree_extractor *)malloc(sizeof *x);
    size_t at, take = 0;
    int code, why;

    if (!x) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    if (where)
        where[0] = '\0';
    code = piclock_tree_extract_begin(x, target);
    if (code == PICLOCK_OK) {
        for (at = 0; code == PICLOCK_OK && at < len; at += take) {
            take = piece && piece < len - at ? piece : len - at;
            code = piclock_tree_extract_feed(x, stream + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_tree_extract_end(x, NULL, NULL);
        if (where && x->where && x->where_len < room) {
            memcpy(where, x->where, x->where_len);
            where[x->where_len] = '\0';
        }
        piclock_tree_extract_free(x);
        piclock_tree_extract_free(x);
    }
    why = errno;
    free(x);
    errno = why;
    return code;
}

static void tree_disk(void)
{
    char base[] = "ctest/piclock_ctest.tree.XXXXXX";
    char in[128], out_dir[128], path[256], where[64];
    static unsigned char big[70000];
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    piclock_tree_totals totals;
    byte_out first = { NULL, 0, 0, -1, 0 }, second = { NULL, 0, 0, -1, 0 };
    model_entry list[5];
    unsigned char stream[512];
    struct stat st;
    size_t len, i;
    int lowest, code, n, good, points;

    if (!piclock_tree_supported()) {
        printf("# this build has no way to walk a directory by its handles: the disk is not tried\n");
        return;
    }
    if (!mkdtemp(base)) {
        printf("Bail out! cannot make a directory under ctest\n");
        exit(2);
    }
    lowest = lowest_handle();
    for (i = 0; i < sizeof big; i++)
        big[i] = (unsigned char)(i * 131 + 7);
    snprintf(in, sizeof in, "%s/in", base);
    snprintf(out_dir, sizeof out_dir, "%s/out", base);
    tree_dir(base, "in");
    tree_dir(base, "out");
    tree_dir(base, "o");
    tree_put(in, "a", (const unsigned char *)"alpha", 5);
    tree_dir(in, "dir");
    tree_put(in, "dir/big", big, sizeof big);
    tree_dir(in, "dir/empty");
    tree_put(in, "z", big, 0);
    snprintf(path, sizeof path, "%s/link", in);
    if (symlink("a", path) != 0) {
        printf("Bail out! cannot make a link\n");
        exit(2);
    }

    code = piclock_tree_write(in, NULL, byte_sink, &first, &totals);
    check(code == PICLOCK_OK && totals.records == 7 && totals.bytes == 70005 && totals.refused == 0,
          "a directory of files, directories and a link is written as a stream of 7 records");
    check(tree_parse(first.bytes, first.len, 0, NULL, NULL, NULL, NULL) == PICLOCK_OK, "which a reader takes");
    check(lowest_handle() == lowest, "and every handle the walk opened is closed");

    code = tree_fill(first.bytes, first.len, 4096, out_dir, where, sizeof where);
    check(code == PICLOCK_OK && where[0] == '\0', "the stream fills an empty directory");
    check(lowest_handle() == lowest, "and every handle that opened is closed");
    code = piclock_tree_write(out_dir, NULL, byte_sink, &second, NULL);
    check(code == PICLOCK_OK && second.len == first.len && memcmp(first.bytes, second.bytes, first.len) == 0,
          "written again from the copy it is the same stream: names, modes, contents, and times to the nanosecond");

    code = tree_fill(first.bytes, first.len, 0, out_dir, where, sizeof where);
    check(code == PICLOCK_E_COLLISION && strcmp(where, "a") == 0,
          "onto a directory that holds those names it is refused at the first of them, which is named");
    check(lowest_handle() == lowest, "with every handle closed");
    snprintf(path, sizeof path, "%s/none", base);
    errno = 0;
    check(tree_fill(first.bytes, first.len, 0, path, NULL, 0) == PICLOCK_E_FILE && errno == ENOENT,
          "a directory that is not there cannot be filled, and the system's reason is kept");
    errno = 0;
    check(piclock_tree_write(path, NULL, byte_sink, &second, NULL) == PICLOCK_E_FILE && errno == ENOENT,
          "nor written as a stream");
    snprintf(path, sizeof path, "%s/in/link", base);
    check(piclock_tree_check(path, NULL, NULL) == PICLOCK_E_FILE, "a link is not a directory to walk, wherever it leads");
    check(piclock_tree_check(in, NULL, &totals) == PICLOCK_OK && totals.records == 7,
          "looking a directory over says what writing it would");
    check(piclock_tree_write(in, NULL, NULL, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_tree_check(NULL, NULL, NULL) == PICLOCK_E_ARGUMENT, "nothing to walk and nowhere to write are refused");

    /* A stream whose every piece is refused in turn. */
    good = 1;
    for (n = 0; n < 60 && good; n++) {
        byte_out_empty(&second);
        second.refuse_at = n;
        code = piclock_tree_write(in, NULL, byte_sink, &second, NULL);
        if (code == PICLOCK_OK)
            break;
        good &= code == PICLOCK_E_RANDOM && lowest_handle() == lowest;
    }
    printf("# archive: the walk wrote its stream in %d pieces\n", n);
    check(good && n > 10 && n < 60, "a walk whose stream refuses any one of its pieces stops, closes what it opened and passes the refusal on");

    /* With no memory to be had at each place memory is asked for. */
    both_allocators(&hooked);
    held_live = 0;
    good = 1;
    for (points = 0; points < 200 && good; points++) {
        byte_out_empty(&second);
        fail_after = points;
        code = piclock_tree_write(in, NULL, byte_sink, &second, NULL);
        fail_after = -1;
        good &= held_live == 0 && lowest_handle() == lowest;
        if (code == PICLOCK_OK)
            break;
        good &= code == PICLOCK_E_MEMORY;
    }
    printf("# archive: the walk asked for memory %d times\n", points);
    check(good && points > 8 && points < 200
          && second.len == first.len && memcmp(first.bytes, second.bytes, first.len) == 0,
          "a walk that cannot have its memory, at any one of the places it asks, says so, holds nothing and leaves nothing open");
    good = 1;
    for (n = 0; n < 2; n++) {
        fail_after = n;
        good &= tree_fill(first.bytes, first.len, 0, out_dir, NULL, 0) == PICLOCK_E_MEMORY;
        fail_after = -1;
        good &= held_live == 0 && lowest_handle() == lowest;
    }
    check(good, "and so does the filling of a directory");
    both_allocators(NULL);

    /* A stream that tries to write through a link it made. */
    model_named(&list[0], 'D', "");
    list[0].mode = 0755;
    model_named(&list[1], 'L', "Evil");
    memcpy(list[1].target, "../o", 4);
    list[1].target_len = 4;
    model_named(&list[2], 'F', "Evil/x");
    list[2].size = 3;
    memcpy(list[2].data, "out", 3);
    tree_dir(base, "t1");
    snprintf(path, sizeof path, "%s/t1", base);
    len = model_stream(stream, list, 3);
    check(tree_fill(stream, len, 0, path, where, sizeof where) == PICLOCK_E_ARCHIVE && where[0] == '\0',
          "a file under a link is not a tree, and no path is named for it");
    model_named(&list[2], 'D', "evil");
    model_named(&list[3], 'F', "evil/x");
    list[3].size = 3;
    memcpy(list[3].data, "out", 3);
    tree_dir(base, "t2");
    snprintf(path, sizeof path, "%s/t2", base);
    len  = model_stream(stream, list, 4);
    code = tree_fill(stream, len, 0, path, where, sizeof where);
    check(code == PICLOCK_OK || (code == PICLOCK_E_COLLISION && strcmp(where, "evil") == 0),
          "a directory with a link's name in another case is that link on a disk that folds case, and is refused there");
    printf("# this disk %s\n", code == PICLOCK_OK ? "tells Evil from evil" : "takes Evil and evil for one name");
    check(lowest_handle() == lowest, "every handle is closed after a refusal");
    snprintf(path, sizeof path, "%s/o", base);
    check(rmdir(path) == 0, "and nothing was written outside the directory that was filled");

    free(first.bytes);
    free(second.bytes);
    tree_remove(base);
    check(lstat(base, &st) != 0, "what the harness made is gone");
}

#endif

static void tree_checks(void)
{
    tree_agreement();
    tree_edges();
#ifdef TREE_ON_DISK
    tree_disk();
#endif
}

/* ---- lock and unlock ------------------------------------------------------ */

#ifdef TREE_ON_DISK

static int lock_steps = 0, lock_refuse_at = 0;

/* Counts the steps of a call, and refuses one of them. */
static int lock_stepped(void *ctx, int step)
{
    (void)ctx;
    (void)step;
    lock_steps++;
    return lock_steps == lock_refuse_at ? ENOSPC : 0;
}

static int named(const char *base, const char *name)
{
    char path[512];
    struct stat st;

    snprintf(path, sizeof path, "%s/%s", base, name);
    return lstat(path, &st) == 0;
}

/* The digest of a directory as a tree: its names, modes, times and bytes. */
static int tree_digest(const char *root, unsigned char digest[32])
{
    byte_out out = { NULL, 0, 0, -1, 0 };
    int code = piclock_tree_write(root, NULL, byte_sink, &out, NULL);

    if (code == PICLOCK_OK && out.len >= 32)
        memcpy(digest, out.bytes + out.len - 32, 32);
    free(out.bytes);
    return code;
}

static void container_checks(void)
{
    char base[] = "ctest/piclock_ctest.lock.XXXXXX";
    char in[128], path[256], other[256];
    static unsigned char big[70000];
    static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    static const piclock_click clicks[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const piclock_click others[5] = { { 100, 100 }, { 500, 500 }, { 900, 900 }, { 1300, 300 }, { 1700, 700 } };
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    piclock_lock_options options;
    piclock_secret secret, changed;
    piclock_report report, again;
    piclock_header_info info;
    unsigned char hash[64], digest[32];
    uint64_t length = 0;
    size_t i;
    int lowest, code, n, at, good, points;

    if (!piclock_container_supported()) {
        printf("# this build cannot lock a directory: it is not tried\n");
        return;
    }
    if (!mkdtemp(base)) {
        printf("Bail out! cannot make a directory under ctest\n");
        exit(2);
    }
    lowest = lowest_handle();
    for (i = 0; i < sizeof big; i++)
        big[i] = (unsigned char)draw();
    memset(hash, 0x5A, sizeof hash);
    memset(&secret, 0, sizeof secret);
    secret.image_hash = hash;
    secret.clicks     = clicks;
    secret.count      = 5;
    changed = secret;
    changed.clicks = others;
    snprintf(in, sizeof in, "%s/in", base);
    tree_dir(base, "in");
    tree_put(in, "a", (const unsigned char *)"alpha", 5);
    tree_dir(in, "dir");
    tree_put(in, "dir/big", big, sizeof big);
    tree_dir(in, "dir/empty");
    snprintf(path, sizeof path, "%s/link", in);
    if (symlink("a", path) != 0) {
        printf("Bail out! cannot make a link\n");
        exit(2);
    }

    /* There and back. */
    snprintf(path, sizeof path, "%s/file", base);
    code = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &report);
    check(code == PICLOCK_OK && report.records == 6 && report.bytes == 70005
          && named(base, "file") && !named(base, "file.partial"),
          "a directory is locked into a file, and no partial file is left");
    check(tree_digest(in, digest) == PICLOCK_OK && memcmp(digest, report.digest, 32) == 0,
          "the digest a lock reports is the digest of the directory as a tree");
    code = piclock_verify(path, &secret, 1920, &limits, NULL, NULL, &again);
    check(code == PICLOCK_OK && again.records == 6 && again.bytes == 70005 && again.length == report.length
          && memcmp(again.digest, report.digest, 32) == 0, "the file reads back whole, to the same tree");
    check(piclock_info(path, &limits, &info, &length) == PICLOCK_OK && length == report.length
          && info.count == 5 && info.radius == 13 && info.cost.memory_kib == 16 && !info.passphrase,
          "its header says what it was made with, to anyone");
    check(piclock_verify(path, &changed, 1920, &limits, NULL, NULL, &again) == PICLOCK_E_UNLOCK && !again.in_chunks,
          "other clicks cannot unlock it");
    snprintf(other, sizeof other, "%s/back", base);
    code = piclock_unlock(path, other, &secret, 1920, &limits, NULL, NULL, &again);
    check(code == PICLOCK_OK && named(base, "back") && !named(base, "back.partial")
          && tree_digest(other, digest) == PICLOCK_OK && memcmp(digest, report.digest, 32) == 0,
          "it unlocks into a directory that is the same tree, and no partial directory is left");
    check(piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &again) == PICLOCK_E_EXISTS
          && again.at == PICLOCK_AT_TARGET
          && piclock_unlock(path, other, &secret, 1920, &limits, NULL, NULL, &again) == PICLOCK_E_EXISTS
          && again.at == PICLOCK_AT_TARGET, "neither writes over a name that is taken");
    check(lowest_handle() == lowest, "and every handle that opened is closed");
    check(piclock_lock(NULL, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_unlock(path, NULL, &secret, 1920, &limits, NULL, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_verify(NULL, &secret, 1920, &limits, NULL, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_info(path, &limits, NULL, NULL) == PICLOCK_E_ARGUMENT
          && piclock_rekey(path, &secret, 1920, &limits, NULL, 13, 1920, 1080, &cost, NULL) == PICLOCK_E_ARGUMENT,
          "nothing to lock, nowhere to unlock to and no secret are refused");

    /* Every step of a lock refused in turn. */
    snprintf(path, sizeof path, "%s/two", base);
    piclock_container_set_hook(lock_stepped, NULL);
    lock_steps = lock_refuse_at = 0;
    code = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &report);
    n = lock_steps;
    good = code == PICLOCK_OK && n >= 5;
    snprintf(path, sizeof path, "%s/three", base);
    for (at = 1; at <= n && good; at++) {
        lock_steps = 0;
        lock_refuse_at = at;
        errno = 0;
        code = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &again);
        good = code == PICLOCK_E_FILE && errno == ENOSPC && !named(base, "three") && !named(base, "three.partial")
            && lowest_handle() == lowest;
    }
    printf("# lock: %d steps to lock this directory\n", n);
    check(good, "a lock whose every step is refused in turn says so, with the system's reason, and leaves no file, no partial file and no handle");

    /* Every step of an unlock. */
    snprintf(path, sizeof path, "%s/two", base);
    snprintf(other, sizeof other, "%s/out", base);
    lock_steps = lock_refuse_at = 0;
    code = piclock_unlock(path, other, &secret, 1920, &limits, NULL, NULL, &again);
    n = lock_steps;
    good = code == PICLOCK_OK && n >= 3;
    snprintf(other, sizeof other, "%s/out2", base);
    for (at = 1; at <= n && good; at++) {
        lock_steps = 0;
        lock_refuse_at = at;
        errno = 0;
        code = piclock_unlock(path, other, &secret, 1920, &limits, NULL, NULL, &again);
        good = code == PICLOCK_E_FILE && errno == ENOSPC && !named(base, "out2") && !named(base, "out2.partial")
            && lowest_handle() == lowest;
    }
    check(good, "and so does an unlock, which takes away the directory it had begun and all that was in it");

    /* A rekey, and every step of one. */
    lock_steps = lock_refuse_at = 0;
    code = piclock_rekey(path, &secret, 1920, &limits, &changed, 13, 1920, 1080, &cost, &again);
    n = lock_steps;
    check(code == PICLOCK_OK && n == 4 && !named(base, "two.header-backup")
          && piclock_verify(path, &changed, 1920, &limits, NULL, NULL, &again) == PICLOCK_OK
          && memcmp(again.digest, report.digest, 32) == 0
          && piclock_verify(path, &secret, 1920, &limits, NULL, NULL, &again) == PICLOCK_E_UNLOCK,
          "a rekey in four steps: the new clicks open the same tree and the old ones nothing");
    good = 1;
    for (at = 1; at <= 4 && good; at++) {
        int old_opens, new_opens;

        lock_steps = 0;
        lock_refuse_at = at;
        code = piclock_rekey(path, &changed, 1920, &limits, &secret, 13, 1920, 1080, &cost, &again);
        lock_refuse_at = 0;
        old_opens = piclock_verify(path, &changed, 1920, &limits, NULL, NULL, &again) == PICLOCK_OK;
        new_opens = piclock_verify(path, &secret, 1920, &limits, NULL, NULL, &again) == PICLOCK_OK;
        good = code == PICLOCK_E_FILE && old_opens + new_opens == 1 && lowest_handle() == lowest;
        /* The next rekey undoes one that kept a header, and then the file
         * opens as it did. Otherwise it is made, and is made back. */
        code = piclock_rekey(path, &changed, 1920, &limits, &secret, 13, 1920, 1080, &cost, &again);
        if (named(base, "two.header-backup") || code == PICLOCK_E_RESTORED)
            good = good && code == PICLOCK_E_RESTORED && !named(base, "two.header-backup")
                && piclock_verify(path, &changed, 1920, &limits, NULL, NULL, &again) == PICLOCK_OK;
        else
            good = good && code == PICLOCK_OK
                && piclock_rekey(path, &secret, 1920, &limits, &changed, 13, 1920, 1080, &cost, &again) == PICLOCK_OK;
    }
    check(good, "a rekey refused at any of its steps leaves a file that one secret opens, and the next rekey undoes what was begun");
    piclock_container_set_hook(NULL, NULL);
    check(lowest_handle() == lowest, "with every handle closed");

    /* No memory, at each place a lock asks for it. */
    both_allocators(&hooked);
    held_live = 0;
    good = 1;
    snprintf(path, sizeof path, "%s/four", base);
    for (points = 0; points < 400 && good; points++) {
        fail_after = points;
        code = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &again);
        fail_after = -1;
        good = held_live == 0 && lowest_handle() == lowest;
        if (code == PICLOCK_OK)
            break;
        good = good && code == PICLOCK_E_MEMORY && !named(base, "four") && !named(base, "four.partial");
    }
    printf("# lock: memory is asked for %d times to lock this directory\n", points);
    check(good && points > 20 && points < 400 && named(base, "four"),
          "a lock that cannot have its memory, at any one of the places it asks, says so, leaves no file, holds nothing and leaves nothing open");
    good = 1;
    snprintf(other, sizeof other, "%s/out4", base);
    for (points = 0; points < 400 && good; points++) {
        fail_after = points;
        code = piclock_unlock(path, other, &secret, 1920, &limits, NULL, NULL, &again);
        fail_after = -1;
        good = held_live == 0 && lowest_handle() == lowest;
        if (code == PICLOCK_OK)
            break;
        good = good && code == PICLOCK_E_MEMORY && !named(base, "out4") && !named(base, "out4.partial");
    }
    check(good && points > 5 && points < 400 && named(base, "out4"), "and so does an unlock");
    both_allocators(NULL);

    /* With remove, what was locked is taken away, and nothing else. */
    tree_put(base, "kept-outside", (const unsigned char *)"outside", 7);
    memset(&options, 0, sizeof options);
    options.remove = 1;
    snprintf(path, sizeof path, "%s/five", base);
    snprintf(other, sizeof other, "%s/out4", base);
    code = piclock_lock(other, path, &secret, 13, 1920, 1080, &cost, &limits, &options, &again);
    check(code == PICLOCK_OK && again.removed == 6 && again.kept == 0 && !named(base, "out4") && named(base, "kept-outside"),
          "a lock that is to take its source away removes the six entries it locked, and the directory");
    check(lowest_handle() == lowest, "and closes every handle");

    tree_remove(base);
    check(!named(".", base), "what the harness made is gone");
}

#endif


/* ---- one file, bytes, a set of pictures, and pictures inside ---------------- */

/* The start of a PNG, which is all that is read of a picture to learn its
 * size, and then whatever tells one from another. */
static size_t kinds_png(unsigned char *out, uint32_t width, uint32_t height, const char *rest)
{
    static const unsigned char head[16] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R' };
    size_t len = strlen(rest);

    memcpy(out, head, 16);
    out[16] = (unsigned char)(width >> 24);
    out[17] = (unsigned char)(width >> 16);
    out[18] = (unsigned char)(width >> 8);
    out[19] = (unsigned char)width;
    out[20] = (unsigned char)(height >> 24);
    out[21] = (unsigned char)(height >> 16);
    out[22] = (unsigned char)(height >> 8);
    out[23] = (unsigned char)height;
    memcpy(out + 24, rest, len);
    return 24 + len;
}

static void kinds_hash(const unsigned char *bytes, size_t len, unsigned char hash[64])
{
    piclock_image_reader reader;
    piclock_image_info info;

    piclock_image_begin(&reader);
    piclock_image_feed(&reader, bytes, len);
    (void)piclock_image_end(&reader, hash, &info);
}

/* The check at the end of what follows a header, mended after a change as
 * someone who changed it on purpose would mend it. */
static void kinds_mend(unsigned char *front, size_t len)
{
    keys_hashed(NULL, 0, "piclock more", front + 307, len - 307 - 8, front + len - 8, 8);
}

/* A file, whole. */
static unsigned char *kinds_slurp(const char *path, size_t *len)
{
    FILE *file = fopen(path, "rb");
    unsigned char *all = (unsigned char *)malloc(1 << 20);

    *len = 0;
    if (file && all)
        *len = fread(all, 1, 1 << 20, file);
    if (file)
        fclose(file);
    return all;
}

static void kinds_checks(void)
{
    static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    static const piclock_click five[5] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 } };
    static const piclock_click on_a[3] = { { 412, 96 }, { 1310, 540 }, { 88, 901 } };
    static const piclock_click on_b[2] = { { 40, 60 }, { 300, 220 } };
    static const piclock_click on_c[4] = { { 700, 410 }, { 150, 135 }, { 1030, 567 }, { 886, 195 } };
    static const piclock_click all_nine[9] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 40, 60 }, { 300, 220 },
                                               { 700, 410 }, { 150, 135 }, { 1030, 567 }, { 886, 195 } };
    static const piclock_click wrong_nine[9] = { { 886, 195 }, { 1030, 567 }, { 150, 135 }, { 700, 410 }, { 300, 220 },
                                                 { 40, 60 }, { 88, 901 }, { 1310, 540 }, { 412, 96 } };
    static const piclock_click same_place[4] = { { 100, 100 }, { 100, 100 }, { 100, 100 }, { 100, 100 } };
    static const piclock_click moved[3] = { { 100, 300 }, { 900, 900 }, { 1500, 200 } };
    static unsigned char big[70000];
    piclock_allocator noted = { noted_malloc, realloc, free };
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    char base[] = "ctest/piclock_ctest.kinds.XXXXXX";
    char in[128], path[256], other[256];
    piclock_click many_clicks[17];
    piclock_picture one[1], three[3], pair[2], nine[9], offered[3], rule[4];
    piclock_set set, offer, now;
    piclock_secret secret;
    piclock_header_seed seed;
    piclock_front_info info;
    piclock_header_info old_info;
    piclock_report report, again;
    piclock_what what;
    struct stat st, back;
    const uint8_t *inside[3];
    uint8_t *got[PICLOCK_PICTURES_MAX], *locked = NULL, *baked = NULL, *bytes = NULL;
    size_t got_len[PICLOCK_PICTURES_MAX], count = 0, locked_len = 0, baked_len = 0, bytes_len = 0;
    unsigned char pic_a[64], pic_b[64], pic_c[64], unsized[16], hash_a[64], hash_b[64], hash_c[64], hash_u[64];
    unsigned char header[307], front[PICLOCK_FRONT_MAX], changed[PICLOCK_FRONT_MAX], rekeyed[PICLOCK_FRONT_MAX];
    unsigned char master[32], prefix[19], sum[8], phrase[4] = { 'p', 'a', 's', 's' };
    unsigned char *copy, *whole;
    uint64_t length = 0;
    size_t len_a, len_b, len_c, len = 0, more = 0, new_len = 0, i, whole_len = 0, at;
    int code, same, lowest, good, points;

    len_a = kinds_png(pic_a, 1920, 1080, "a harbour");
    len_b = kinds_png(pic_b, 800, 600, "a cat");
    len_c = kinds_png(pic_c, 1600, 900, "a map");
    kinds_hash(pic_a, len_a, hash_a);
    kinds_hash(pic_b, len_b, hash_b);
    kinds_hash(pic_c, len_c, hash_c);
    memcpy(unsized, "no size in here", 16);
    kinds_hash(unsized, 16, hash_u);
    memset(seed.salt, 's', sizeof seed.salt);
    memset(seed.nonce, 'n', sizeof seed.nonce);
    memset(seed.prefix, 'p', sizeof seed.prefix);
    memset(seed.master, 'M', sizeof seed.master);
    memset(one, 0, sizeof one);
    memset(three, 0, sizeof three);
    memset(pair, 0, sizeof pair);
    memset(nine, 0, sizeof nine);
    memset(&set, 0, sizeof set);
    one[0].image_hash = hash_a;
    one[0].clicks     = five;
    one[0].count      = 5;
    one[0].radius     = 13;
    one[0].width      = 1920;
    one[0].height     = 1080;
    three[0] = one[0];
    three[0].clicks = on_a;
    three[0].count  = 3;
    three[1] = one[0];
    three[1].image_hash = hash_b;
    three[1].clicks     = on_b;
    three[1].count      = 2;
    three[1].width      = 800;
    three[1].height     = 600;
    three[2] = one[0];
    three[2].image_hash = hash_c;
    three[2].clicks     = on_c;
    three[2].count      = 4;
    three[2].width      = 1600;
    three[2].height     = 900;

    /* ---- the front ---- */

    /* A set of one picture that holds a directory and is not inside is the
     * header it always was. */
    memset(&secret, 0, sizeof secret);
    secret.image_hash = hash_a;
    secret.clicks     = five;
    secret.count      = 5;
    code = piclock_header_build(&secret, 13, 1920, 1080, &cost, &limits, &seed, header);
    set.pictures = one;
    set.count    = 1;
    set.holds    = PICLOCK_HOLDS_DIRECTORY;
    memset(front, 0x5A, sizeof front);
    check(code == PICLOCK_OK && piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len) == PICLOCK_OK
          && len == 307 && memcmp(front, header, 307) == 0 && all_are(front + 307, sizeof front - 307, 0x5A),
          "a front for one picture kept outside, of a directory, is byte for byte the header of old, and nothing follows it");
    check(piclock_front_more(front, 307, &more) == PICLOCK_OK && more == 0
          && piclock_front_build(&set, &cost, &limits, &seed, front, 306, &len) == PICLOCK_E_ARGUMENT,
          "nothing follows such a header, and a front is not built into less room than it takes");

    /* What a file holds is in its flags, and the flags are under the key check. */
    set.holds = PICLOCK_HOLDS_FILE;
    code = piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len);
    same = code == PICLOCK_OK && len == 307 && keys_load32(front + 8) == 2 && memcmp(front, header, 8) == 0
        && memcmp(front + 12, header + 12, 207) == 0 && memcmp(front + 219, header + 219, 80) != 0;
    set.holds = PICLOCK_HOLDS_BYTES;
    set.passphrase     = phrase;
    set.passphrase_len = sizeof phrase;
    code = piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len);
    check(same && code == PICLOCK_OK && len == 307 && keys_load32(front + 8) == 5,
          "one file and bytes are said in the flags, beside the passphrase, and what the key seals and checks is then another thing");
    set.passphrase     = NULL;
    set.passphrase_len = 0;
    check(piclock_header_read(front, 307, &limits, &old_info) == PICLOCK_E_VERSION,
          "the reader of old takes such a header for one of a later making, and does not open it as a directory");

    /* Three pictures: what is said of the second and the third follows the header. */
    set.pictures = three;
    set.count    = 3;
    set.holds    = PICLOCK_HOLDS_FILE;
    code = piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len);
    check(code == PICLOCK_OK && len == 307 + 2 * 136 + 8 && keys_load32(front + 8) == (2u | (2u << 4))
          && keys_load32(front + 24) == 13 && keys_load32(front + 28) == 3
          && keys_load32(front + 307) == 13 && keys_load32(front + 311) == 2 && all_are(front + 307 + 8 + 16, 136 - 24, 0)
          && keys_load32(front + 443) == 13 && keys_load32(front + 447) == 4 && all_are(front + 443 + 8 + 32, 136 - 40, 0),
          "three pictures: the header has the first, and after it the radius, the clicks and the offsets of the second and the third");
    keys_hashed(NULL, 0, "piclock more", front + 307, 272, sum, 8);
    check(memcmp(sum, front + 579, 8) == 0 && piclock_front_more(front, 307, &more) == PICLOCK_OK && more == 280,
          "then a check that anyone can work out, and the header alone says how much follows it");
    check(piclock_front_read(front, len, &limits, &info) == PICLOCK_OK && info.pictures == 3 && info.holds == PICLOCK_HOLDS_FILE
          && !info.inside && !info.passphrase && info.more == 280
          && info.clicks[0] == 3 && info.clicks[1] == 2 && info.clicks[2] == 4 && info.clicks[3] == 0
          && info.radius[0] == 13 && info.radius[1] == 13 && info.radius[2] == 13
          && all_are(info.prefix, 19, 'p'), "and it is read back as that");
    memset(master, 0x5A, sizeof master);
    set.holds = PICLOCK_HOLDS_ANY;
    check(piclock_front_open(front, len, &set, &limits, master, prefix) == PICLOCK_OK && all_are(master, 32, 'M')
          && all_are(prefix, 19, 'p'), "it opens with the three, whatever it is taken to hold, and gives the master key");
    set.holds = PICLOCK_HOLDS_FILE;

    /* What is public is refused in an order, before anything is derived. */
    both_allocators(&noted);
    fail_after  = -1;
    allocations = 0;
    memcpy(changed, front, len);
    keys_store32(changed + 16, 4);
    keys_mend(changed);
    offer = set;
    offer.holds = PICLOCK_HOLDS_DIRECTORY;
    offer.count = 2;
    same = piclock_front_open(changed, len, &offer, &limits, master, prefix) == PICLOCK_E_COST;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_HOLDS;
    offer.holds = PICLOCK_HOLDS_FILE;
    memcpy(offered, three, sizeof offered);
    offered[0].count = 2;
    offer.pictures = offered;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_PICTURES;
    offer.count  = 3;
    offer.inside = 1;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_PICTURES;
    offer.inside     = 0;
    offer.passphrase = phrase;
    offer.passphrase_len = sizeof phrase;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_CLICK_NUMBER;
    offered[0].count = 3;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_PASSPHRASE;
    check(same && allocations == 0,
          "a front refuses its cost, then what it holds, then how many pictures and where they are, then a number of clicks, then a passphrase, and derives nothing for any");
    offer = set;
    offer.pictures = offered;
    memcpy(offered, three, sizeof offered);
    offered[0].image_hash = hash_c;
    allocations = 0;
    same = piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_UNLOCK && allocations == 1;
    memcpy(offered, three, sizeof offered);
    offered[2].image_hash = hash_a;
    allocations = 0;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_UNLOCK && allocations == 1;
    memcpy(offered, three, sizeof offered);
    offered[0].clicks = moved;
    allocations = 0;
    same &= piclock_front_open(front, len, &offer, &limits, master, prefix) == PICLOCK_E_UNLOCK && allocations == 1;
    check(same, "a wrong first picture, a wrong last picture and wrong clicks are one answer, after one derivation each");

    /* What is read of a front is held to its form with nothing allocated. */
    allocations = 0;
    memcpy(changed, front, len);
    same = piclock_front_read(changed, len - 1, &limits, &info) == PICLOCK_E_DAMAGED
        && piclock_front_read(changed, len + 1, &limits, &info) == PICLOCK_E_DAMAGED
        && piclock_front_read(changed, 307, &limits, &info) == PICLOCK_E_DAMAGED;
    changed[400] ^= 1;
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_DAMAGED;
    changed[400] ^= 1;
    keys_store32(changed + 311, 17);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    keys_store32(changed + 311, 0);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    keys_store32(changed + 311, 2);
    keys_store32(changed + 307, 12);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    memcpy(changed, front, len);
    keys_store32(changed + 8, keys_load32(changed + 8) | 0x100);
    keys_mend(changed);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_VERSION
         && piclock_front_more(changed, 307, &more) == PICLOCK_E_VERSION;
    /* That a name is kept is said of one file. Of a directory it is said by
     * a later making. */
    keys_store32(changed + 8, (keys_load32(front + 8) & ~6u) | 0x80);
    keys_mend(changed);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_VERSION
         && piclock_front_more(changed, 307, &more) == PICLOCK_E_VERSION;
    keys_store32(changed + 8, 6 | (2u << 4));
    keys_mend(changed);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_VERSION;
    check(same && allocations == 0,
          "a front cut short or with a byte over, and one whose check does not match, are damaged: a picture of seventeen clicks or of none or with a radius off the ladder is not a front: a flag that is not known, and a thing held that is none of the three, are of a later making: and nothing is allocated to say so");
    both_allocators(NULL);

    /* The pictures inside: how long each is and a check of its bytes, after the others. */
    three[0].inside = (uint32_t)len_a;
    three[1].inside = (uint32_t)len_b;
    three[2].inside = (uint32_t)len_c;
    piclock_inside_check(pic_a, len_a, three[0].inside_check);
    piclock_inside_check(pic_b, len_b, three[1].inside_check);
    piclock_inside_check(pic_c, len_c, three[2].inside_check);
    keys_hashed(NULL, 0, "piclock inside", pic_b, len_b, sum, 8);
    set.inside = 1;
    code = piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len);
    check(code == PICLOCK_OK && len == 307 + 272 + 36 + 8 && keys_load32(front + 8) == (2u | 8u | (2u << 4))
          && keys_load32(front + 579) == len_a && keys_load32(front + 591) == len_b && keys_load32(front + 603) == len_c
          && memcmp(front + 595, sum, 8) == 0 && memcmp(front + 595, three[1].inside_check, 8) == 0,
          "with the pictures inside, a front says how long each is and gives a check of its bytes that anyone can work out");
    check(piclock_front_read(front, len, &limits, &info) == PICLOCK_OK && info.inside && info.inside_len[1] == len_b
          && memcmp(info.inside_check[2], three[2].inside_check, 8) == 0 && info.more == 316,
          "which is read back");
    /* What follows the header is bound into the key: a check of a picture's bytes changed, and the front's own check mended. */
    memcpy(changed, front, len);
    changed[595] ^= 1;
    kinds_mend(changed, len);
    check(piclock_front_read(changed, len, &limits, &info) == PICLOCK_OK
          && piclock_front_open(changed, len, &set, &limits, master, prefix) == PICLOCK_E_UNLOCK
          && piclock_front_open(front, len, &set, &limits, master, prefix) == PICLOCK_OK,
          "a front whose words after the header were changed and mended reads as sound and does not open: they are in the key");
    keys_store32(changed + 579, PICLOCK_INSIDE_ONE_MAX + 1);
    kinds_mend(changed, len);
    same = piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    keys_store32(changed + 579, 0);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    keys_store32(changed + 579, PICLOCK_INSIDE_ONE_MAX);
    keys_store32(changed + 591, PICLOCK_INSIDE_ONE_MAX);
    keys_store32(changed + 603, 1);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_E_FORMAT;
    keys_store32(changed + 603, len_c);
    keys_store32(changed + 591, PICLOCK_INSIDE_ONE_MAX - (uint32_t)len_c);
    kinds_mend(changed, len);
    same &= piclock_front_read(changed, len, &limits, &info) == PICLOCK_OK;
    check(same, "a picture inside of no bytes, or of more than 32 MiB, and pictures of more than 64 MiB together are not a front, and 64 MiB to the byte are");

    /* The rules of a set, each at its edge. */
    set.inside = 0;
    three[0].inside = three[1].inside = three[2].inside = 0;
    memset(rule, 0, sizeof rule);
    for (i = 0; i < 4; i++) {
        rule[i] = one[0];
        rule[i].clicks = same_place;
        rule[i].count  = 1;
    }
    rule[1].image_hash = hash_b;
    now = set;
    now.pictures = rule;
    now.count    = 2;
    rule[0].clicks = five;
    rule[0].count  = 2;
    same = piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_COUNT;
    rule[1].clicks = five;
    rule[1].count  = 2;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    for (i = 0; i < 17; i++) {
        many_clicks[i].x = 30 * (int64_t)(i + 1);
        many_clicks[i].y = 20 * (int64_t)(i + 1);
    }
    rule[0].clicks = many_clicks;
    rule[0].count  = 17;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_COUNT;
    rule[0].count  = 16;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    rule[1].count  = 0;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_COUNT;
    check(same, "a set takes four clicks in all and one to sixteen on each picture");
    rule[0].clicks = same_place;
    rule[0].count  = 4;
    now.count      = 1;
    same = piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_PLACES;
    rule[0].count  = 1;
    rule[1].clicks = same_place;
    rule[1].count  = 1;
    now.count      = 4;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    rule[0].count  = 3;
    now.count      = 2;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_PLACES;
    rule[0].clicks = five;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    rule[1].clicks = five + 1;
    rule[1].width  = 1310;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICK_OUTSIDE;
    rule[1].width  = 1311;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    check(same, "three of its clicks are in different places, where clicks on different pictures are, and every click is on its own picture");
    for (i = 0; i < 9; i++) {
        nine[i] = one[0];
        nine[i].clicks = five;
        nine[i].count  = 1;
    }
    now.pictures = nine;
    now.count    = 8;
    same = piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK
        && new_len == 307 + 7 * 136 + 8;
    now.count = 9;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_ARGUMENT;
    now.count = 0;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_ARGUMENT;
    now.count = 8;
    now.holds = 3;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_ARGUMENT;
    now.holds = PICLOCK_HOLDS_ANY;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_ARGUMENT;
    now.holds = PICLOCK_HOLDS_BYTES;
    nine[3].inside = 1;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_ARGUMENT;
    nine[3].inside = 0;
    check(same, "a set is one to eight pictures and holds one of the three things, and a picture has no length inside where the pictures are not inside");
    /* Inside, with no passphrase, the clicks are all there is. */
    now.inside = 1;
    now.count  = 7;
    for (i = 0; i < 8; i++)
        nine[i].inside = 100;
    same = piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_CLICKS_INSIDE;
    now.count = 8;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK
         && new_len == 307 + 7 * 136 + 8 * 12 + 8 && new_len == PICLOCK_FRONT_MAX;
    now.count          = 4;
    now.passphrase     = phrase;
    now.passphrase_len = sizeof phrase;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_OK;
    nine[2].inside = 0;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_INSIDE;
    nine[2].inside = PICLOCK_INSIDE_ONE_MAX + 1;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_INSIDE;
    nine[0].inside = nine[1].inside = nine[2].inside = PICLOCK_INSIDE_ONE_MAX;
    same &= piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len) == PICLOCK_E_INSIDE;
    nine[2].inside = 0;
    check(same, "with its pictures inside and no passphrase a set takes eight clicks, and with one it takes four, and a picture inside is 1 byte to 32 MiB, 64 MiB with the others, and the longest front there can be is the most a front is said to be");
    for (i = 0; i < 8; i++)
        nine[i].inside = 0;

    /* Two pictures that take as many clicks each: the order is in the key. */
    pair[0] = three[0];
    pair[0].count = 2;
    pair[1] = three[1];
    now = set;
    now.pictures = pair;
    now.count    = 2;
    code = piclock_front_build(&now, &cost, &limits, &seed, changed, sizeof changed, &new_len);
    same = code == PICLOCK_OK && piclock_front_open(changed, new_len, &now, &limits, master, prefix) == PICLOCK_OK;
    pair[0] = three[1];
    pair[1] = three[0];
    pair[1].count = 2;
    same &= piclock_front_open(changed, new_len, &now, &limits, master, prefix) == PICLOCK_E_UNLOCK;
    pair[0] = three[0];
    pair[0].count  = 2;
    pair[0].clicks = on_b;
    pair[1] = three[1];
    pair[1].clicks = on_a;
    same &= piclock_front_open(changed, new_len, &now, &limits, master, prefix) == PICLOCK_E_UNLOCK;
    check(same, "two pictures the other way round, and each with the clicks of the other, do not open what the two in order do");

    /* A new front for the same key. */
    set.pictures = three;
    set.count    = 3;
    code = piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len);
    memset(rekeyed, 0x5A, sizeof rekeyed);
    same = code == PICLOCK_OK && piclock_front_rekey(front, len, &set, &limits, &set, &cost, rekeyed, sizeof rekeyed, &new_len) == PICLOCK_OK
        && new_len == len && memcmp(rekeyed + 32, front + 32, 16) != 0 && memcmp(rekeyed + 48, front + 48, 128) == 0
        && memcmp(rekeyed + 307, front + 307, 272) == 0 && memcmp(rekeyed + 176, front + 176, 19) == 0;
    memset(master, 0x5A, sizeof master);
    same &= piclock_front_open(rekeyed, new_len, &set, &limits, master, prefix) == PICLOCK_OK && all_are(master, 32, 'M');
    check(same, "a front made again for the same pictures and clicks has another salt, the offsets it had, the prefix it had, and the same master key");
    now = set;
    memcpy(offered, three, sizeof offered);
    offered[0].clicks = moved;
    now.pictures = offered;
    now.holds    = PICLOCK_HOLDS_BYTES;
    now.inside   = 1;
    offered[0].inside = (uint32_t)len_a;
    offered[1].inside = (uint32_t)len_b;
    offered[2].inside = (uint32_t)len_c;
    now.passphrase     = phrase;
    now.passphrase_len = sizeof phrase;
    same = piclock_front_rekey(front, len, &set, &limits, &now, &cost, rekeyed, sizeof rekeyed, &new_len) == PICLOCK_OK
        && new_len == len + 36 && keys_load32(rekeyed + 8) == (1u | 2u | 8u | (2u << 4))
        && memcmp(rekeyed + 48, front + 48, 24) != 0 && memcmp(rekeyed + 307, front + 307, 272) == 0;
    now.holds = PICLOCK_HOLDS_FILE;
    memset(master, 0x5A, sizeof master);
    same &= piclock_front_open(rekeyed, new_len, &now, &limits, master, prefix) == PICLOCK_OK && all_are(master, 32, 'M')
         && piclock_front_open(rekeyed, new_len, &set, &limits, master, prefix) == PICLOCK_E_PICTURES;
    check(same, "with other clicks on one picture, a passphrase and the pictures inside, it is another front for the same key: new offsets for that picture and the old for the others, and what it holds is not the caller's to change");
    memset(rekeyed, 0x5A, sizeof rekeyed);
    memcpy(offered, three, sizeof offered);
    offered[1].clicks = on_a;
    now = set;
    now.pictures = offered;
    same = piclock_front_rekey(front, len, &now, &limits, &set, &cost, rekeyed, sizeof rekeyed, &new_len) == PICLOCK_E_UNLOCK;
    offered[1].clicks = on_b;
    offered[1].count  = 17;
    same &= piclock_front_rekey(front, len, &set, &limits, &now, &cost, rekeyed, sizeof rekeyed, &new_len) == PICLOCK_E_CLICK_COUNT
         && piclock_front_rekey(front, len, &now, &limits, &set, &cost, rekeyed, sizeof rekeyed, &new_len) == PICLOCK_E_CLICK_NUMBER
         && piclock_front_rekey(front, len, &set, &limits, &set, &cost, rekeyed, len - 1, &new_len) == PICLOCK_E_ARGUMENT;
    check(same && all_are(rekeyed, sizeof rekeyed, 0x5A),
          "a front is not made again by a wrong old set, for a new one that is no set, or into too little room, and nothing is written");

    /* ---- the container ---- */

    if (!piclock_container_supported())
        return;
    if (!mkdtemp(base)) {
        printf("Bail out! cannot make a directory under ctest\n");
        exit(2);
    }
    lowest = lowest_handle();
    for (i = 0; i < sizeof big; i++)
        big[i] = (unsigned char)draw();
    snprintf(in, sizeof in, "%s/in", base);
    tree_dir(base, "in");
    tree_put(in, "a", (const unsigned char *)"alpha", 5);
    tree_put(in, "big", big, sizeof big);

    /* What the two ways of locking a directory with one picture write is one format. */
    set.pictures = one;
    set.count    = 1;
    set.holds    = PICLOCK_HOLDS_ANY;
    set.inside   = 0;
    snprintf(path, sizeof path, "%s/old", base);
    snprintf(other, sizeof other, "%s/new", base);
    memset(&what, 0, sizeof what);
    what.holds = PICLOCK_HOLDS_DIRECTORY;
    what.path  = in;
    same = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &report) == PICLOCK_OK
        && piclock_lock_set(&what, other, &set, NULL, &cost, &limits, NULL, NULL, NULL, &again) == PICLOCK_OK
        && again.records == report.records && again.bytes == report.bytes && again.length == report.length
        && memcmp(again.digest, report.digest, 32) == 0 && again.holds == PICLOCK_HOLDS_DIRECTORY;
    same = same && piclock_verify(other, &secret, 1920, &limits, NULL, NULL, &again) == PICLOCK_OK
        && piclock_verify_set(path, NULL, 0, &set, &limits, NULL, NULL, &again) == PICLOCK_OK
        && again.records == report.records && again.holds == PICLOCK_HOLDS_DIRECTORY
        && memcmp(again.digest, report.digest, 32) == 0;
    check(same, "a directory locked with one picture by either way of locking is as long, holds the same tree, and is read by the other way of reading");

    /* Bytes, in memory all the way. */
    set.pictures = three;
    set.count    = 3;
    what.holds = PICLOCK_HOLDS_BYTES;
    what.path  = NULL;
    what.bytes = big;
    what.len   = sizeof big;
    code = piclock_lock_set(&what, NULL, &set, NULL, &cost, &limits, NULL, &locked, &locked_len, &report);
    check(code == PICLOCK_OK && locked && report.holds == PICLOCK_HOLDS_BYTES && report.records == 1 && report.bytes == sizeof big
          && report.length == locked_len && memcmp(locked, "PICLOCK\001", 8) == 0,
          "bytes are locked with three pictures into memory, and what is handed back is a locked file");
    offer = set;
    offer.holds = PICLOCK_HOLDS_BYTES;
    code = piclock_unlock_set(NULL, locked, locked_len, NULL, &offer, &limits, NULL, NULL, &bytes, &bytes_len, &again);
    check(code == PICLOCK_OK && bytes_len == sizeof big && memcmp(bytes, big, sizeof big) == 0 && again.holds == PICLOCK_HOLDS_BYTES,
          "and is unlocked from memory to the bytes it was");
    piclock_free(bytes);
    bytes = NULL;
    offer.holds = PICLOCK_HOLDS_DIRECTORY;
    snprintf(path, sizeof path, "%s/never", base);
    same = piclock_unlock_set(NULL, locked, locked_len, path, &offer, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_E_HOLDS;
    offer.holds = PICLOCK_HOLDS_FILE;
    same &= piclock_unlock_set(NULL, locked, locked_len, path, &offer, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_E_HOLDS
         && piclock_unlock_set(NULL, locked, locked_len, NULL, &offer, &limits, NULL, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT;
    offer.holds = PICLOCK_HOLDS_ANY;
    same &= piclock_unlock_set(NULL, locked, locked_len, NULL, &offer, &limits, NULL, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT
         && piclock_unlock_set(NULL, NULL, 0, path, &offer, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_E_ARGUMENT
         && piclock_unlock_set(path, locked, locked_len, path, &offer, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_E_ARGUMENT;
    check(same && !named(base, "never") && !named(base, "never.partial") && !bytes,
          "taken to hold a directory or a file it is refused, and so are a place in memory for what is not bytes, no file at all, and a file given twice: nothing is made");
    check(piclock_info_set(NULL, locked, locked_len, &limits, &info, &length) == PICLOCK_OK && length == locked_len
          && info.holds == PICLOCK_HOLDS_BYTES && info.pictures == 3 && !info.inside
          && piclock_verify_set(NULL, locked, locked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_OK
          && again.records == 1 && again.bytes == sizeof big && again.holds == PICLOCK_HOLDS_BYTES,
          "what it says of itself, and the whole of it, are read from memory as from a file");
    copy = (unsigned char *)malloc(locked_len);
    memcpy(copy, locked, locked_len);
    copy[locked_len - 5] ^= 1;
    check(piclock_verify_set(NULL, copy, locked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_DAMAGED && again.in_chunks
          && piclock_verify_set(NULL, copy, locked_len - 1, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_DAMAGED,
          "one bit of it changed, or its last byte gone, and it is damaged");
    free(copy);
    what.len = 0;
    code = piclock_lock_set(&what, NULL, &set, NULL, &cost, &limits, NULL, &baked, &baked_len, &report);
    offer.holds = PICLOCK_HOLDS_BYTES;
    same = code == PICLOCK_OK && report.bytes == 0
        && piclock_unlock_set(NULL, baked, baked_len, NULL, &offer, &limits, NULL, NULL, &bytes, &bytes_len, &again) == PICLOCK_OK
        && bytes && bytes_len == 0;
    piclock_free(bytes);
    piclock_free(baked);
    bytes = baked = NULL;
    what.len = PICLOCK_BYTES_MAX + 1;
    same &= piclock_lock_set(&what, NULL, &set, NULL, &cost, &limits, NULL, &baked, &baked_len, &report) == PICLOCK_E_MEMORY && !baked;
    what.len = sizeof big;
    check(same, "no bytes at all are locked and come back as none, and one more than 64 MiB is refused before it is read");

    /* One file: its bytes, its permission bits and its time. */
    tree_put(base, "f", big, sizeof big);
    snprintf(path, sizeof path, "%s/f", base);
    chmod(path, 0640);
    stat(path, &st);
    set.pictures = one;
    set.count    = 1;
    what.holds = PICLOCK_HOLDS_FILE;
    what.path  = path;
    snprintf(other, sizeof other, "%s/f.plock", base);
    code = piclock_lock_set(&what, other, &set, NULL, &cost, &limits, NULL, NULL, NULL, &report);
    check(code == PICLOCK_OK && report.holds == PICLOCK_HOLDS_FILE && report.records == 1 && report.bytes == sizeof big
          && named(base, "f.plock") && !named(base, "f.plock.partial") && named(base, "f"),
          "one file is locked, and is left where it was");
    snprintf(path, sizeof path, "%s/f.back", base);
    offer = set;
    code = piclock_unlock_set(other, NULL, 0, path, &offer, &limits, NULL, NULL, NULL, NULL, &again);
    whole = kinds_slurp(path, &whole_len);
    check(code == PICLOCK_OK && again.holds == PICLOCK_HOLDS_FILE && again.mode == 0640 && again.seconds == (int64_t)st.st_mtime
          && stat(path, &back) == 0 && (back.st_mode & 07777) == 0640 && back.st_mtime == st.st_mtime
          && whole_len == sizeof big && memcmp(whole, big, sizeof big) == 0,
          "and unlocked, whatever it is taken to hold, to a file with its bytes, its permission bits and its time");
    free(whole);
    offer.holds = PICLOCK_HOLDS_DIRECTORY;
    snprintf(path, sizeof path, "%s/f.dir", base);
    same = piclock_unlock_set(other, NULL, 0, path, &offer, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_E_HOLDS
        && !named(base, "f.dir") && !named(base, "f.dir.partial");
    snprintf(path, sizeof path, "%s/link", base);
    same = same && symlink("f", path) == 0;
    what.path = path;
    snprintf(in, sizeof in, "%s/l.plock", base);
    same = same && piclock_lock_set(&what, in, &set, NULL, &cost, &limits, NULL, NULL, NULL, &again) == PICLOCK_E_FILE
        && again.at == PICLOCK_AT_SOURCE && !named(base, "l.plock") && !named(base, "l.plock.partial");
    check(same && piclock_kind_of(path) == PICLOCK_HOLDS_FILE && piclock_kind_of(base) == PICLOCK_HOLDS_DIRECTORY,
          "a file is not unlocked as a directory, and a link is not locked as the file it leads to");

    /* Pictures inside. */
    set.pictures = three;
    set.count    = 3;
    set.inside   = 1;
    three[0].inside = (uint32_t)len_a;
    three[1].inside = (uint32_t)len_b;
    three[2].inside = (uint32_t)len_c;
    inside[0] = pic_a;
    inside[1] = pic_b;
    inside[2] = pic_c;
    what.holds = PICLOCK_HOLDS_BYTES;
    what.path  = NULL;
    code = piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &baked, &baked_len, &report);
    check(code == PICLOCK_OK && baked_len == locked_len + 36 + len_a + len_b + len_c
          && memcmp(baked + 623, pic_a, len_a) == 0 && memcmp(baked + 623 + len_a + len_b, pic_c, len_c) == 0,
          "locked with its pictures inside, a file is longer by them and by twelve bytes for each, and they stand in it as they are");
    memset(got, 0, sizeof got);
    code = piclock_pictures(NULL, baked, baked_len, &limits, got, got_len, &count);
    check(code == PICLOCK_OK && count == 3 && got_len[0] == len_a && got_len[1] == len_b && got_len[2] == len_c
          && memcmp(got[0], pic_a, len_a) == 0 && memcmp(got[1], pic_b, len_b) == 0 && memcmp(got[2], pic_c, len_c) == 0,
          "and anyone is given them back, byte for byte and in order");
    for (i = 0; i < count; i++)
        piclock_free(got[i]);
    check(piclock_pictures(NULL, locked, locked_len, &limits, got, got_len, &count) == PICLOCK_OK && count == 0,
          "where a file that keeps its pictures outside has none to give");
    /* Clicks alone: the hash of each picture is the engine's to work out. */
    memset(offered, 0, sizeof offered);
    offered[0].clicks = on_a;
    offered[0].count  = 3;
    offered[1].clicks = on_b;
    offered[1].count  = 2;
    offered[2].clicks = on_c;
    offered[2].count  = 4;
    memset(&offer, 0, sizeof offer);
    offer.pictures = offered;
    offer.count    = 3;
    offer.holds    = PICLOCK_HOLDS_ANY;
    offer.inside   = 1;
    same = piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_OK && again.bytes == sizeof big;
    offered[0].clicks = all_nine;
    offered[0].count  = 9;
    offer.count = 1;
    offer.run   = 1;
    same &= piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_OK;
    check(same, "it opens with clicks alone, on each picture or as one run that is dealt out by what the file says each takes");
    offered[0].count = 8;
    same = piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_CLICK_NUMBER;
    offered[0].count = 10;
    same &= piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_CLICK_NUMBER;
    offered[0].count = 9;
    same &= piclock_verify_set(NULL, locked, locked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_PICTURES;
    offer.count = 2;
    same &= piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_ARGUMENT;
    offer.count  = 1;
    offer.inside = 0;
    same &= piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_ARGUMENT;
    offer.inside = 1;
    offered[0].clicks = wrong_nine;
    same &= piclock_verify_set(NULL, baked, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_UNLOCK;
    offered[0].clicks = all_nine;
    what.len = 5;
    same &= piclock_lock_set(&what, NULL, &offer, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT;
    what.len = sizeof big;
    check(same && !bytes, "a run a click short or a click long, a run for a file whose pictures are outside, a run that is not one, and a run where a file is locked are refused, and a run of other clicks does not open it");
    /* Damage to a picture inside is damage, and a picture changed on purpose is a wrong picture. */
    copy = (unsigned char *)malloc(baked_len);
    memcpy(copy, baked, baked_len);
    at = 623 + len_a + 26;
    copy[at] ^= 1;
    both_allocators(&noted);
    fail_after  = -1;
    allocations = 0;
    offer.count = 1;
    same = piclock_verify_set(NULL, copy, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_DAMAGED && !again.in_chunks;
    points = allocations;
    same &= piclock_pictures(NULL, copy, baked_len, &limits, got, got_len, &count) == PICLOCK_E_DAMAGED && count == 0;
    keys_hashed(NULL, 0, "piclock inside", copy + 623 + len_a, len_b, copy + 595, 8);
    kinds_mend(copy, 623);
    allocations = 0;
    same &= piclock_verify_set(NULL, copy, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_UNLOCK;
    check(same && points == 2 && allocations == 4,
          "one bit of a picture inside changed and the file is damaged, with two pictures read and no click tried: mended as one who changed it would mend it, it is a wrong picture, after one derivation");
    /* A front that claims more than is there, or more than may be. */
    memcpy(copy, baked, baked_len);
    keys_store32(copy + 579, PICLOCK_INSIDE_ONE_MAX + 1);
    kinds_mend(copy, 623);
    allocations = 0;
    same = piclock_verify_set(NULL, copy, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_FORMAT
        && piclock_pictures(NULL, copy, baked_len, &limits, got, got_len, &count) == PICLOCK_E_FORMAT && allocations == 0;
    keys_store32(copy + 579, PICLOCK_INSIDE_ONE_MAX);
    kinds_mend(copy, 623);
    same &= piclock_verify_set(NULL, copy, baked_len, &offer, &limits, NULL, NULL, &again) == PICLOCK_E_DAMAGED;
    check(same, "a file that says a picture inside it is more than 32 MiB is not a locked file, and nothing is allocated to learn it: one that says 32 MiB and is shorter is damaged");
    both_allocators(NULL);
    free(copy);
    /* What goes inside is the picture of the key. */
    inside[1] = pic_c;
    same = piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT;
    inside[1] = unsized;
    three[1].image_hash = hash_u;
    three[1].inside     = 16;
    same &= piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_INSIDE;
    three[1].inside = 0;
    same &= piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_INSIDE;
    inside[1] = NULL;
    three[1].inside = 16;
    same &= piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT
         && piclock_lock_set(&what, NULL, &set, NULL, &cost, &limits, NULL, &bytes, &bytes_len, &again) == PICLOCK_E_ARGUMENT;
    inside[1] = pic_b;
    three[1].image_hash = hash_b;
    three[1].inside     = (uint32_t)len_b;
    check(same && !bytes, "bytes that are not the picture they are given as, a picture whose size cannot be read, one of no bytes and one that is not there are not put inside a file");

    /* Another set for a file of any kind: a new file beside the old, which takes its name. */
    set.pictures = one;
    set.count    = 1;
    set.inside   = 0;
    now = set;
    now.pictures = three;
    now.count    = 3;
    now.inside   = 1;
    inside[1]    = pic_b;
    whole = kinds_slurp(other, &whole_len);
    code = piclock_rekey_set(other, &set, &limits, &now, inside, &cost, &report);
    memset(offered, 0, sizeof offered);
    offered[0].clicks = all_nine;
    offered[0].count  = 9;
    offer.pictures = offered;
    offer.count    = 1;
    offer.run      = 1;
    offer.inside   = 1;
    offer.holds    = PICLOCK_HOLDS_ANY;
    same = code == PICLOCK_OK && report.holds == PICLOCK_HOLDS_FILE && report.bytes == sizeof big
        && !named(base, "f.plock.partial")
        && piclock_verify_set(other, NULL, 0, &offer, &limits, NULL, NULL, &again) == PICLOCK_OK && again.holds == PICLOCK_HOLDS_FILE
        && piclock_verify_set(other, NULL, 0, &set, &limits, NULL, NULL, &again) == PICLOCK_E_PICTURES
        && piclock_pictures(other, NULL, 0, &limits, got, got_len, &count) == PICLOCK_OK && count == 3;
    for (i = 0; i < count; i++)
        piclock_free(got[i]);
    check(same, "one file locked with one picture is rekeyed to three pictures that go inside it, and then opens with clicks alone and holds what it held");
    copy = kinds_slurp(other, &at);
    snprintf(path, sizeof path, "%s/f.plock.partial", base);
    tree_put(base, "f.plock.partial", (const unsigned char *)"left", 4);
    same = piclock_rekey_set(other, &offer, &limits, &set, NULL, &cost, &report) == PICLOCK_E_EXISTS && report.at == PICLOCK_AT_PARTIAL;
    unlink(path);
    offered[0].clicks = wrong_nine;
    same &= piclock_rekey_set(other, &offer, &limits, &set, NULL, &cost, &report) == PICLOCK_E_UNLOCK;
    offered[0].clicks = all_nine;
    same &= piclock_rekey_set(other, &offer, &limits, &offer, NULL, &cost, &report) == PICLOCK_E_ARGUMENT
         && piclock_rekey_set(other, &offer, &limits, &now, NULL, &cost, &report) == PICLOCK_E_ARGUMENT;
    free(whole);
    whole = kinds_slurp(other, &whole_len);
    check(same && whole_len == at && memcmp(whole, copy, at) == 0 && !named(base, "f.plock.partial"),
          "a rekey with a partial file in its way, with the wrong clicks, to a run, or with pictures to go inside that are not given, is not made: the file is as it was and nothing is left beside it");
    free(copy);
    free(whole);
    code = piclock_rekey_set(other, &offer, &limits, &set, NULL, &cost, &report);
    snprintf(path, sizeof path, "%s/f.again", base);
    same = code == PICLOCK_OK && piclock_unlock_set(other, NULL, 0, path, &set, &limits, NULL, NULL, NULL, NULL, &again) == PICLOCK_OK;
    whole = kinds_slurp(path, &whole_len);
    check(same && whole_len == sizeof big && memcmp(whole, big, sizeof big) == 0 && again.mode == 0640,
          "rekeyed back to one picture kept outside, by clicks alone, it unlocks to the file that was locked");
    free(whole);
    check(lowest_handle() == lowest, "with every handle closed");

    /* No memory, at each place it is asked for. */
    both_allocators(&hooked);
    held_live = 0;
    good = 1;
    set.pictures = three;
    set.count    = 3;
    set.inside   = 1;
    for (points = 0; points < 400 && good; points++) {
        bytes = NULL;
        fail_after = points;
        code = piclock_lock_set(&what, NULL, &set, inside, &cost, &limits, NULL, &bytes, &bytes_len, &again);
        fail_after = -1;
        if (code == PICLOCK_OK) {
            piclock_free(bytes);
            good = held_live == 0;
            break;
        }
        good = held_live == 0 && code == PICLOCK_E_MEMORY && !bytes;
    }
    printf("# kinds: memory is asked for %d times to lock bytes with three pictures inside, in memory\n", points);
    check(good && points > 10 && points < 400,
          "a lock in memory that cannot have its memory, at any one of the places it asks, says so and holds nothing");
    offer.pictures = offered;
    offer.count    = 1;
    offer.run      = 1;
    offer.inside   = 1;
    offer.holds    = PICLOCK_HOLDS_BYTES;
    good = 1;
    for (points = 0; points < 400 && good; points++) {
        bytes = NULL;
        fail_after = points;
        code = piclock_unlock_set(NULL, baked, baked_len, NULL, &offer, &limits, NULL, NULL, &bytes, &bytes_len, &again);
        fail_after = -1;
        if (code == PICLOCK_OK) {
            piclock_free(bytes);
            good = held_live == 0;
            break;
        }
        good = held_live == 0 && code == PICLOCK_E_MEMORY && !bytes;
    }
    check(good && points > 5 && points < 400, "so does an unlock to memory");
    good = 1;
    for (points = 0; points < 400 && good; points++) {
        memset(got, 0, sizeof got);
        fail_after = points;
        code = piclock_pictures(NULL, baked, baked_len, &limits, got, got_len, &count);
        fail_after = -1;
        if (code == PICLOCK_OK) {
            for (i = 0; i < count; i++)
                piclock_free(got[i]);
            good = held_live == 0 && count == 3;
            break;
        }
        good = held_live == 0 && code == PICLOCK_E_MEMORY && count == 0;
    }
    check(good && points == 3, "and so does the giving out of three pictures, which asks three times");
    set.pictures = one;
    set.count    = 1;
    set.inside   = 0;
    set.holds    = PICLOCK_HOLDS_ANY;
    good = 1;
    for (points = 0; points < 400 && good; points++) {
        fail_after = points;
        code = piclock_rekey_set(other, &set, &limits, &now, inside, &cost, &again);
        fail_after = -1;
        good = held_live == 0 && lowest_handle() == lowest && !named(base, "f.plock.partial");
        if (code == PICLOCK_OK)
            break;
        good = good && code == PICLOCK_E_MEMORY
            && piclock_verify_set(other, NULL, 0, &set, &limits, NULL, NULL, &again) == PICLOCK_OK;
    }
    offer.holds = PICLOCK_HOLDS_ANY;
    check(good && points > 5 && points < 400
          && piclock_verify_set(other, NULL, 0, &offer, &limits, NULL, NULL, &again) == PICLOCK_OK,
          "and so does a rekey by a new file, which leaves the old one as it was until it is made");
    both_allocators(NULL);
    piclock_free(locked);
    piclock_free(baked);
    tree_remove(base);
}


/* ---- cut short, changed, and starved of memory, at every place ---------------- */

/* A locked file of one kind, made in memory with a hundred bytes in it. */
static uint8_t *hardening_made(int kind, const unsigned char (*hashes)[64], const unsigned char (*files)[64],
                               const size_t *files_len, const piclock_click *clicks, piclock_picture *pictures,
                               piclock_set *set, piclock_picture *alone, piclock_set *offer, size_t *len)
{
    static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    static const unsigned char held[100] = "what is held, a hundred bytes of it, so that the file is small and every byte of it can be tried";
    static const uint8_t phrase[6] = { 'a', ' ', 'w', 'o', 'r', 'd' };
    const uint8_t *inside[3];
    piclock_what what;
    piclock_report report;
    uint8_t *locked = NULL;
    size_t count = kind == 0 || kind == 3 ? 1 : 3, i;
    int baked = kind >= 2;

    memset(set, 0, sizeof *set);
    memset(offer, 0, sizeof *offer);
    for (i = 0; i < count; i++) {
        memset(pictures + i, 0, sizeof pictures[i]);
        pictures[i].image_hash = hashes[i];
        pictures[i].clicks     = clicks + 3 * i;
        pictures[i].count      = count == 1 ? 5 : 3;
        pictures[i].radius     = 13;
        pictures[i].width      = 1920;
        pictures[i].height     = 1080;
        pictures[i].inside     = baked ? (uint32_t)files_len[i] : 0;
        inside[i]              = files[i];
        memset(alone + i, 0, sizeof alone[i]);
        alone[i].clicks = pictures[i].clicks;
        alone[i].count  = pictures[i].count;
    }
    set->pictures       = pictures;
    set->count          = count;
    set->inside         = baked;
    set->passphrase     = kind == 3 ? phrase : NULL;
    set->passphrase_len = kind == 3 ? sizeof phrase : 0;
    set->holds          = PICLOCK_HOLDS_ANY;
    *offer = *set;
    if (baked)
        offer->pictures = alone;
    memset(&what, 0, sizeof what);
    what.holds = PICLOCK_HOLDS_BYTES;
    what.bytes = held;
    what.len   = sizeof held;
    if (piclock_lock_set(&what, NULL, set, baked ? inside : NULL, &cost, &limits, NULL, &locked, len, &report) != PICLOCK_OK)
        return NULL;
    return locked;
}

/* One locked file written by a second hand: a front that says it holds one
 * file, built with what is random given, and after it a stream of whatever
 * the caller hands over, sealed as the engine seals one. So the sixteen
 * bytes at its head can say what no lock here would write. NULL when it
 * cannot be made, and otherwise the caller's to free. */
static unsigned char *head_file(const piclock_set *set, const unsigned char *stream, size_t stream_len, size_t *len)
{
    static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_cost cost = { 16, 1, 1 };
    piclock_header_seed seed;
    piclock_stream_writer w;
    piclock_set of_a_file = *set;
    byte_out out;
    uint8_t front[PICLOCK_FRONT_MAX], key[PICLOCK_KEY_BYTES];
    size_t front_len = 0;
    int code;

    memset(&out, 0, sizeof out);
    out.refuse_at = -1;
    memset(seed.salt, 's', sizeof seed.salt);
    memset(seed.nonce, 'n', sizeof seed.nonce);
    memset(seed.prefix, 'p', sizeof seed.prefix);
    memset(seed.master, 'M', sizeof seed.master);
    of_a_file.holds = PICLOCK_HOLDS_FILE;
    if (piclock_front_build(&of_a_file, &cost, &limits, &seed, front, sizeof front, &front_len) != PICLOCK_OK)
        return NULL;
    byte_sink(&out, front, front_len);
    piclock_stream_key(seed.master, key);
    code = piclock_stream_writer_begin(&w, key, seed.prefix, byte_sink, &out);
    if (code == PICLOCK_OK && stream_len)
        code = piclock_stream_writer_feed(&w, stream, stream_len);
    if (code == PICLOCK_OK)
        code = piclock_stream_writer_end(&w);
    piclock_stream_writer_free(&w);
    if (code != PICLOCK_OK) {
        free(out.bytes);
        return NULL;
    }
    *len = out.len;
    return out.bytes;
}

static void hardening_checks(void)
{
    static const struct {
        uint32_t mode, nanoseconds;
        size_t there;
        int want;
    } heads[9] = {
        { 0640, 0, 16, PICLOCK_OK }, { 0777, 999999999, 16, PICLOCK_OK },
        { 01000, 0, 16, PICLOCK_E_ARCHIVE }, { 02755, 0, 16, PICLOCK_E_ARCHIVE }, { 04755, 0, 16, PICLOCK_E_ARCHIVE },
        { 0xFFFFFFFFu, 0, 16, PICLOCK_E_ARCHIVE }, { 0640, 1000000000, 16, PICLOCK_E_ARCHIVE },
        { 0640, 0, 15, PICLOCK_E_ARCHIVE }, { 0640, 0, 0, PICLOCK_E_ARCHIVE }
    };
    static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
    static const piclock_cost cost = { 16, 1, 1 }, dearer = { 32, 1, 1 };
    static const piclock_click nine[9] = { { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 },
                                           { 200, 200 }, { 700, 700 }, { 1500, 900 }, { 30, 40 } };
    static const char *const kinds[4] = { "one picture", "three pictures", "three pictures inside",
                                          "one picture inside and a passphrase" };
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    char base[] = "ctest/piclock_ctest.hard.XXXXXX";
    char in[128], path[256], cut_path[256], out[256], said[200];
    piclock_picture pictures[3], alone[3];
    piclock_set set, offer;
    piclock_secret secret;
    piclock_report report;
    unsigned char files[3][64], hashes[3][64], stored[PICLOCK_PASSWORD_MAX + 1], again[PICLOCK_PASSWORD_MAX + 1];
    unsigned char *whole, *copy, *forged, stream[16 + 40];
    size_t files_len[3], len = 0, stored_len = 0, again_len = 0, whole_len = 0, cut, at, i, h;
    uint8_t *locked;
    struct stat st;
    FILE *file;
    int kind, code, good, opened, wrong, points, lowest, made[4];

    files_len[0] = kinds_png(files[0], 1920, 1080, "one");
    files_len[1] = kinds_png(files[1], 1920, 1080, "another");
    files_len[2] = kinds_png(files[2], 1920, 1080, "a third");
    for (i = 0; i < 3; i++)
        kinds_hash(files[i], files_len[i], hashes[i]);

    /* A locked file of each kind, cut short at every length, and with each
     * of its bytes changed in turn. */
    for (kind = 0; kind < 4; kind++) {
        locked = hardening_made(kind, (const unsigned char (*)[64])hashes, (const unsigned char (*)[64])files, files_len,
                                nine, pictures, &set, alone, &offer, &len);
        if (!locked) {
            snprintf(said, sizeof said, "%s: a file of a hundred bytes is locked to be cut and changed", kinds[kind]);
            check(0, said);
            continue;
        }
        opened = wrong = 0;
        for (cut = 0; cut < len; cut++) {
            copy = (unsigned char *)malloc(cut ? cut : 1);
            memcpy(copy, locked, cut);
            code = piclock_verify_set(NULL, copy, cut, &offer, &limits, NULL, NULL, &report);
            opened += code == PICLOCK_OK;
            wrong  += code != (cut < 8 ? PICLOCK_E_FORMAT : PICLOCK_E_DAMAGED);
            free(copy);
        }
        snprintf(said, sizeof said, "%s: cut short at each of its %lu lengths it is not a locked file under 8 bytes and is damaged from there, and never opens",
                 kinds[kind], (unsigned long)len);
        check(!opened && !wrong, said);
        opened = wrong = 0;
        copy = (unsigned char *)malloc(len);
        for (at = 0; at < len; at++) {
            memcpy(copy, locked, len);
            copy[at] ^= (unsigned char)(1u << (at % 8));
            code = piclock_verify_set(NULL, copy, len, &offer, &limits, NULL, NULL, &report);
            opened += code == PICLOCK_OK;
            wrong  += code != (at < 7 ? PICLOCK_E_FORMAT : at == 7 ? PICLOCK_E_VERSION : PICLOCK_E_DAMAGED);
        }
        free(copy);
        snprintf(said, sizeof said, "%s: with one bit of each of its %lu bytes changed in turn it is no locked file, or of a later making, or damaged, and never opens nor is tried",
                 kinds[kind], (unsigned long)len);
        check(!opened && !wrong, said);
        check(piclock_verify_set(NULL, locked, len, &offer, &limits, NULL, NULL, &report) == PICLOCK_OK && report.bytes == 100,
              "and as it was made it opens");
        piclock_free(locked);
    }

    /* On a disk: a directory cut short at every length leaves nothing where
     * it was to go. */
    if (piclock_container_supported() && mkdtemp(base)) {
        lowest = lowest_handle();
        snprintf(in, sizeof in, "%s/in", base);
        tree_dir(base, "in");
        tree_put(in, "a", (const unsigned char *)"alpha", 5);
        tree_dir(in, "sub");
        tree_put(in, "sub/b", (const unsigned char *)"beta beta beta", 14);
        memset(&secret, 0, sizeof secret);
        secret.image_hash = hashes[0];
        secret.clicks     = nine;
        secret.count      = 5;
        memset(pictures, 0, sizeof pictures);
        pictures[0].image_hash = hashes[0];
        pictures[0].clicks     = nine;
        pictures[0].count      = 5;
        pictures[0].width      = 1920;
        pictures[0].height     = 1080;
        memset(&offer, 0, sizeof offer);
        offer.pictures = pictures;
        offer.count    = 1;
        offer.holds    = PICLOCK_HOLDS_ANY;
        snprintf(path, sizeof path, "%s/whole", base);
        snprintf(cut_path, sizeof cut_path, "%s/cut", base);
        snprintf(out, sizeof out, "%s/out", base);
        code  = piclock_lock(in, path, &secret, 13, 1920, 1080, &cost, &limits, NULL, &report);
        whole = kinds_slurp(path, &whole_len);
        opened = wrong = 0;
        for (cut = 0; code == PICLOCK_OK && cut < whole_len; cut++) {
            file = fopen(cut_path, "wb");
            if (!file || fwrite(whole, 1, cut, file) != cut || fclose(file) != 0) {
                wrong++;
                break;
            }
            good = piclock_unlock_set(cut_path, NULL, 0, out, &offer, &limits, NULL, NULL, NULL, NULL, &report);
            opened += good == PICLOCK_OK;
            wrong  += named(base, "out") || named(base, "out.partial") || (good != PICLOCK_E_FORMAT && good != PICLOCK_E_DAMAGED);
        }
        snprintf(said, sizeof said, "a locked directory cut short at each of its %lu lengths is not unlocked, and leaves no directory and no partial one",
                 (unsigned long)whole_len);
        check(code == PICLOCK_OK && whole_len > 400 && !opened && !wrong, said);
        check(piclock_unlock_set(path, NULL, 0, out, &offer, &limits, NULL, NULL, NULL, NULL, &report) == PICLOCK_OK
              && named(base, "out") && lowest_handle() == lowest, "whole, it is, and every handle is closed");
        free(whole);

        /* The sixteen bytes at the head of one locked file, written by a
         * second hand. The nine permission bits and a time are taken and
         * given to the file that is made. A setuid, setgid or sticky bit,
         * a thousand million nanoseconds, or fewer than sixteen bytes are
         * refused by every door, and nothing is made. */
        pictures[0].radius = 13;
        snprintf(out, sizeof out, "%s/file", base);
        opened = wrong = 0;
        for (h = 0; h < 9; h++) {
            keys_store32(stream, heads[h].mode);
            keys_store32(stream + 4, 1234567890u);
            keys_store32(stream + 8, 0);
            keys_store32(stream + 12, heads[h].nanoseconds);
            memcpy(stream + 16, "the bytes of one file, forty of them all", 40);
            len    = 0;
            forged = head_file(&offer, stream, heads[h].there == 16 ? sizeof stream : heads[h].there, &len);
            code   = forged ? piclock_verify_set(NULL, forged, len, &offer, &limits, NULL, NULL, &report) : -1;
            good   = forged ? piclock_unlock_set(NULL, forged, len, out, &offer, &limits, NULL, NULL, NULL, NULL, &report) : -1;
            if (code != heads[h].want || good != heads[h].want)
                wrong++;
            if (heads[h].want == PICLOCK_OK) {
                opened++;
                if (stat(out, &st) != 0 || (st.st_mode & 07777) != heads[h].mode || st.st_size != 40 || st.st_mtime != 1234567890)
                    wrong++;
                unlink(out);
            } else if (named(base, "file") || named(base, "file.partial")) {
                wrong++;
            }
            free(forged);
        }
        check(opened == 2 && !wrong && lowest_handle() == lowest,
              "one file whose first sixteen bytes a second hand wrote is made with its nine permission bits and its time, and with a setuid, setgid or sticky bit, too many nanoseconds, or fewer than sixteen bytes it is no archive to verify or to unlock, and no file is made");

        /* The name of one locked file, written by a second hand after the
         * sixteen bytes: two bytes that say how long it is, and the name. A
         * name of 1 to 255 bytes is kept and the file is made under it, in
         * a directory that is there. No name, one that says it is longer
         * than a name is, a slash, a zero byte, a dot, two dots, and a name
         * or a length that is cut short are refused by every door, and
         * nothing is made. */
        {
            static const struct {
                const char *after;
                size_t len;
                const char *name;
            } names[12] = {
                { "\x09\x00notes.txt", 11, "notes.txt" }, { "\x01\x00n", 3, "n" }, { "\x03\x00...", 5, "..." },
                { "\x00\x00", 2, NULL }, { "\x00\x01", 2, NULL }, { "\x03\x00" "a/b", 5, NULL },
                { "\x01\x00.", 3, NULL }, { "\x02\x00..", 4, NULL }, { "\x03\x00" "a\x00" "b", 5, NULL },
                { "\x09\x00notes", 7, NULL }, { "\x09", 1, NULL }, { "", 0, NULL }
            };
            unsigned char named_stream[16 + 2 + 255 + 40];
            piclock_set keeps = offer;
            char into[256], made_at[600];
            size_t n, stream_len;
            int want;

            keeps.named = 1;
            snprintf(into, sizeof into, "%s/into", base);
            opened = wrong = 0;
            if (mkdir(into, 0700) != 0)
                wrong++;
            for (n = 0; n < 13; n++) {
                keys_store32(named_stream, 0640);
                keys_store32(named_stream + 4, 1234567890u);
                keys_store32(named_stream + 8, 0);
                keys_store32(named_stream + 12, 0);
                if (n < 12) {
                    memcpy(named_stream + 16, names[n].after, names[n].len);
                    stream_len = 16 + names[n].len;
                    want = names[n].name ? PICLOCK_OK : PICLOCK_E_ARCHIVE;
                } else {
                    /* The longest name there is. */
                    named_stream[16] = 255;
                    named_stream[17] = 0;
                    memset(named_stream + 18, 'n', 255);
                    stream_len = 16 + 2 + 255;
                    want = PICLOCK_OK;
                }
                if (want == PICLOCK_OK) {
                    memcpy(named_stream + stream_len, "the bytes of one file, forty of them all", 40);
                    stream_len += 40;
                }
                len    = 0;
                forged = head_file(&keeps, named_stream, stream_len, &len);
                code   = forged ? piclock_verify_set(NULL, forged, len, &offer, &limits, NULL, NULL, &report) : -1;
                if (code != want)
                    wrong++;
                if (want == PICLOCK_OK && n < 12
                    && (!report.named || report.name_len != strlen(names[n].name) || memcmp(report.name, names[n].name, report.name_len) != 0))
                    wrong++;
                if (want == PICLOCK_OK && n == 12 && (!report.named || report.name_len != 255))
                    wrong++;
                /* To a name that is not there it is made as that name. */
                good = forged ? piclock_unlock_set(NULL, forged, len, out, &offer, &limits, NULL, NULL, NULL, NULL, &report) : -1;
                if (good != want || (want == PICLOCK_OK ? report.into || !named(base, "file") : named(base, "file")) || named(base, "file.partial"))
                    wrong++;
                unlink(out);
                /* In a directory that is there it is made under its own. A
                 * name of 255 bytes has no room for the .partial it is made
                 * as, and the system says so. */
                good = forged ? piclock_unlock_set(NULL, forged, len, into, &offer, &limits, NULL, NULL, NULL, NULL, &report) : -1;
                if (n < 12 && want == PICLOCK_OK) {
                    snprintf(made_at, sizeof made_at, "%s/%s", into, names[n].name);
                    if (good != PICLOCK_OK || !report.into || stat(made_at, &st) != 0 || (st.st_mode & 07777) != 0640
                        || st.st_size != 40 || st.st_mtime != 1234567890)
                        wrong++;
                    else
                        opened++;
                    unlink(made_at);
                } else if (n == 12) {
                    if (good != PICLOCK_E_FILE || errno != ENAMETOOLONG || !report.into || report.at != PICLOCK_AT_PARTIAL)
                        wrong++;
                } else if (good != want) {
                    wrong++;
                }
                if (rmdir(into) != 0 || mkdir(into, 0700) != 0)
                    wrong++;
                free(forged);
            }
            rmdir(into);
            check(opened == 3 && !wrong && lowest_handle() == lowest,
                  "one file whose name a second hand wrote is made under it in a directory that is there, with its mode and its time, and with no name, a name too long, a slash, a zero byte, a dot, two dots, or a name cut short it is no archive to verify or to unlock, and nothing is made");
        }
        tree_remove(base);
    }

    /* No memory, at each place a stored password asks for it. */
    both_allocators(&hooked);
    held_live = 0;
    memset(stored, 0x5A, sizeof stored);
    for (i = 0; i < 4; i++)
        made[i] = -1;
    good = 1;
    for (points = 0; points < 10 && made[0] < 0; points++) {
        fail_after = points;
        code = piclock_password_generate(hashes[0], nine, 5, 13, 1920, 1080, &cost, &limits, (char *)stored, &stored_len);
        fail_after = -1;
        if (code == PICLOCK_OK)
            made[0] = points;
        else
            good = good && code == PICLOCK_E_MEMORY && held_live == 0 && all_are(stored, sizeof stored, 0x5A);
    }
    for (points = 0; points < 10 && made[1] < 0; points++) {
        fail_after = points;
        code = piclock_password_validate((const char *)stored, stored_len, hashes[0], nine, 5, 1920, &limits);
        fail_after = -1;
        if (code == PICLOCK_OK)
            made[1] = points;
        else
            good = good && code == PICLOCK_E_MEMORY && held_live == 0;
    }
    memset(again, 0x5A, sizeof again);
    for (points = 0; points < 10 && made[2] < 0; points++) {
        fail_after = points;
        code = piclock_password_rehash((const char *)stored, stored_len, hashes[0], nine, 5, 1920, &dearer, &limits,
                                       (char *)again, &again_len);
        fail_after = -1;
        if (code == PICLOCK_OK)
            made[2] = points;
        else
            good = good && code == PICLOCK_E_MEMORY && held_live == 0 && all_are(again, sizeof again, 0x5A);
    }
    for (points = 0; points < 10 && made[3] < 0; points++) {
        fail_after = points;
        code = piclock_password_dummy(&cost, &limits);
        fail_after = -1;
        if (code == PICLOCK_OK)
            made[3] = points;
        else
            good = good && code == PICLOCK_E_MEMORY && held_live == 0;
    }
    both_allocators(NULL);
    snprintf(said, sizeof said, "a stored password asks for memory %d time to be made, %d to be tried, %d to be made again and %d for a login of nobody: refused at each, it says so, holds nothing and writes nothing",
             made[0], made[1], made[2], made[3]);
    check(good && made[0] == 1 && made[1] == 1 && made[2] == 2 && made[3] == 1 && held_live == 0, said);
}

/* ---- the sealed stream ---------------------------------------------------- */

static unsigned char stream_key[32], stream_prefix[19];

static void stream_nonce(unsigned char nonce[24], uint32_t number, int last)
{
    memcpy(nonce, stream_prefix, 19);
    nonce[19] = (unsigned char)number;
    nonce[20] = (unsigned char)(number >> 8);
    nonce[21] = (unsigned char)(number >> 16);
    nonce[22] = (unsigned char)(number >> 24);
    nonce[23] = (unsigned char)(last ? 1 : 0);
}

/* A stream inside cut and sealed here, a chunk at a time, on nothing of the
 * engine's but its seal. out has room for 16 bytes more for every chunk. */
static size_t sealed_by_hand(const unsigned char *inside, size_t n, uint32_t first, unsigned char *out)
{
    unsigned char nonce[24];
    size_t at = 0, o = 0, take;
    uint32_t number = first;
    int last;

    do {
        take = n - at < 65536 ? n - at : 65536;
        last = take < 65536;
        stream_nonce(nonce, number++, last);
        (void)piclock_aead_seal(out + o, out + o + take, inside + at, take, NULL, 0, nonce, stream_key);
        o  += take + 16;
        at += take;
    } while (!last);
    return o;
}

/* Sealed bytes opened here, each chunk where the length of the whole says it
 * is. -1 when every chunk opened, and otherwise how many did before the one
 * that would not. What the ones that opened held goes to out. */
static long opened_by_hand(const unsigned char *sealed, size_t n, uint32_t first,
                           unsigned char *out, size_t *inside_len)
{
    unsigned char nonce[24];
    size_t at = 0, o = 0, have;
    long index = 0;

    *inside_len = 0;
    for (;;) {
        have = n - at;
        if (have >= 65552) {
            stream_nonce(nonce, first + (uint32_t)index, 0);
            if (piclock_aead_open(out + o, sealed + at, 65536, sealed + at + 65536, NULL, 0,
                                  nonce, stream_key) != PICLOCK_OK)
                return index;
            o  += 65536;
            at += 65552;
            *inside_len = o;
            index++;
            continue;
        }
        if (have < 16)
            return index;
        stream_nonce(nonce, first + (uint32_t)index, 1);
        if (piclock_aead_open(out + o, sealed + at, have - 16, sealed + at + have - 16, NULL, 0,
                              nonce, stream_key) != PICLOCK_OK)
            return index;
        *inside_len = o + have - 16;
        return -1;
    }
}

/* The padding rule a second time: the highest power of two in a length, the
 * number of bits in that power's exponent, and a step of two to the power of
 * one less the other. */
static uint64_t model_padme(uint64_t length)
{
    uint64_t power = 1, step;
    unsigned top = 0, bits = 0, t;

    if (length < 2)
        return length;
    while (power <= length / 2) {
        power *= 2;
        top++;
    }
    for (t = top; t; t /= 2)
        bits++;
    step = (uint64_t)1 << (top - bits);
    return (length + step - 1) / step * step;
}

static int model_overflowed = 0;

/* A stream inside read whole, from the contract and not as the engine reads
 * it: the engine is fed bytes and keeps its place, and this has all of them
 * and walks. 1 when the stream is one, 0 when it is not. Either way out has
 * what a reader hands on before it knows: every byte that came of a block
 * kept as it was, and every block that was compressed and came whole. */
static int inside_model(const unsigned char *s, size_t n, unsigned char *out, size_t room, size_t *out_len)
{
    size_t at = 0, o = 0, raw, kept, have, i;
    uint64_t pad, whole;
    int was_short = 0;

    *out_len = 0;
    for (;;) {
        *out_len = o;
        if (at >= n)
            return 0;
        if (s[at] == 'E') {
            if (n - at < 9)
                return 0;
            for (pad = 0, i = 8; i >= 1; i--)
                pad = (pad << 8) | s[at + i];
            whole = (uint64_t)at + 9;
            if (pad != model_padme(whole) - whole)
                return 0;
            if ((uint64_t)(n - at - 9) != pad)
                return 0;
            for (i = at + 9; i < n; i++)
                if (s[i])
                    return 0;
            return 1;
        }
        if ((s[at] != 'S' && s[at] != 'C') || was_short)
            return 0;
        if (n - at < 3)
            return 0;
        raw = (size_t)s[at + 1] + ((size_t)s[at + 2] << 8) + 1;
        if (raw > room - o) {
            model_overflowed = 1;
            return 0;
        }
        if (s[at] == 'S') {
            have = n - at - 3 < raw ? n - at - 3 : raw;
            memcpy(out + o, s + at + 3, have);
            o += have;
            *out_len = o;
            if (have < raw)
                return 0;
            at += 3 + raw;
        } else {
            if (n - at < 5)
                return 0;
            kept = (size_t)s[at + 3] + ((size_t)s[at + 4] << 8) + 1;
            if (kept >= raw || n - at - 5 < kept)
                return 0;
            if (piclock_lz4_decompress(s + at + 5, kept, out + o, raw) != PICLOCK_OK)
                return 0;
            o  += raw;
            at += 5 + kept;
        }
        was_short = raw < 65536;
    }
}

/* Bytes of three kinds in turn, in runs of any length: noise, one byte over
 * and over, and a few words over and over. */
static void stream_fill(unsigned char *b, size_t n)
{
    static const char words[] = "the same few words over and over, ";
    size_t at = 0, run, i;

    while (at < n) {
        run = 1 + draw() % 90000;
        if (run > n - at)
            run = n - at;
        switch (draw() % 3) {
        case 0:
            for (i = 0; i < run; i++)
                b[at + i] = (unsigned char)draw();
            break;
        case 1:
            memset(b + at, (int)(draw() % 256), run);
            break;
        default:
            for (i = 0; i < run; i++)
                b[at + i] = (unsigned char)words[i % (sizeof words - 1)];
            break;
        }
        at += run;
    }
}

/* A stream given to a new writer in pieces of one size, 0 for all at once,
 * from memory that ends where the stream does. */
static int stream_seal(const unsigned char *plain, size_t n, size_t piece, uint32_t first, byte_out *out)
{
    piclock_stream_writer w;
    edge exact = edged_copy(plain, n);
    size_t at, take = 0;
    int code = piclock_stream_writer_begin(&w, stream_key, stream_prefix, byte_sink, out);

    if (code == PICLOCK_OK) {
        piclock_stream_writer_start_at(&w, first);
        for (at = 0; code == PICLOCK_OK && at < n; at += take) {
            take = piece && piece < n - at ? piece : n - at;
            code = piclock_stream_writer_feed(&w, exact.bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_stream_writer_end(&w);
    }
    piclock_stream_writer_free(&w);
    unedged(exact);
    return code;
}

/* Sealed bytes given to a new reader the same way. What the reader said,
 * what it handed on, and the chunk it stopped at. */
static int stream_open(const unsigned char *sealed, size_t n, size_t piece, uint32_t first,
                       byte_out *out, uint64_t *chunk)
{
    piclock_stream_reader r;
    edge exact = edged_copy(sealed, n);
    size_t at, take = 0;
    int code = piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, out);

    if (code == PICLOCK_OK) {
        piclock_stream_reader_start_at(&r, first);
        for (at = 0; code == PICLOCK_OK && at < n; at += take) {
            take = piece && piece < n - at ? piece : n - at;
            code = piclock_stream_reader_feed(&r, exact.bytes + at, take);
        }
        if (code == PICLOCK_OK)
            code = piclock_stream_reader_end(&r);
        if (chunk)
            *chunk = piclock_stream_reader_chunk(&r);
    }
    piclock_stream_reader_free(&r);
    unedged(exact);
    return code;
}

static int same_bytes(const byte_out *got, const unsigned char *want, size_t n)
{
    return got->len == n && (n == 0 || memcmp(got->bytes, want, n) == 0);
}

static void *must_have(size_t n)
{
    void *p = malloc(n ? n : 1);

    if (!p) {
        printf("Bail out! no memory\n");
        exit(2);
    }
    return p;
}

#define STREAM_MOST  300000
#define STREAM_ROOM  (4 * 1024 * 1024)

/* Streams of every awkward length and of lengths nobody chose, sealed by the
 * engine in pieces, read by hand, and opened by the engine in other pieces. */
static void stream_trips(void)
{
    static const size_t lengths[] = { 0, 1, 2, 3, 4, 5, 100, 65535, 65536, 65537, 65000, 130000,
                                      131072, 196608, 200000 };
    static const size_t pieces[] = { 0, 1, 7, 4096, 65535, 65536, 65537, 65551, 65552, 65553, 100000 };
    unsigned char *plain = (unsigned char *)must_have(STREAM_MOST);
    unsigned char *inside = (unsigned char *)must_have(2 * STREAM_MOST);
    unsigned char *model = (unsigned char *)must_have(STREAM_ROOM);
    byte_out sealed = { NULL, 0, 0, -1, 0 }, back = { NULL, 0, 0, -1, 0 };
    size_t n, i, inside_len, model_len, most = 0;
    uint64_t chunk;
    int trial, code, valid, kept = 0, packed = 0;
    int wrong_seal = 0, wrong_hand = 0, wrong_length = 0, wrong_open = 0;

    for (trial = 0; trial < 70; trial++) {
        n = trial < (int)(sizeof lengths / sizeof lengths[0]) ? lengths[trial] : draw() % STREAM_MOST;
        stream_fill(plain, n);
        /* Every other one is noise from end to end. */
        if (trial % 2 == 0)
            for (i = 0; i < n; i++)
                plain[i] = (unsigned char)draw();
        byte_out_empty(&sealed);
        /* A piece of one byte is kept for the short ones. */
        code = stream_seal(plain, n, pieces[n < 5000 ? draw() % 11 : 2 + draw() % 9], 0, &sealed);
        wrong_seal += code != PICLOCK_OK;
        if (code != PICLOCK_OK)
            continue;

        valid = opened_by_hand(sealed.bytes, sealed.len, 0, inside, &inside_len) < 0
             && inside_model(inside, inside_len, model, STREAM_ROOM, &model_len);
        wrong_hand += !(valid && model_len == n && (n == 0 || memcmp(model, plain, n) == 0));
        wrong_length += !(inside_len >= 9 && piclock_padme(inside_len) == inside_len
                          && model_padme(inside_len) == inside_len
                          && sealed.len == piclock_stream_sealed_length(inside_len)
                          && sealed.len == inside_len + 16 * (inside_len / 65536 + 1));
        kept   += inside_len && inside[0] == 'S';
        packed += inside_len && inside[0] == 'C';
        if (sealed.len > most)
            most = sealed.len;

        byte_out_empty(&back);
        code = stream_open(sealed.bytes, sealed.len, pieces[sealed.len < 5000 ? draw() % 11 : 2 + draw() % 9],
                           0, &back, &chunk);
        wrong_open += !(code == PICLOCK_OK && same_bytes(&back, plain, n) && chunk == sealed.len / 65552);
    }
    printf("# stream: 70 streams, %d that begin with a block kept and %d with one compressed, the longest %lu sealed bytes\n",
           kept, packed, (unsigned long)most);
    check(wrong_seal == 0, "seventy streams of awkward lengths and of lengths nobody chose are sealed");
    check(kept > 5 && packed > 5 && most > 3 * 65552, "among them streams that compress and that do not, and of four chunks and more");
    check(wrong_hand == 0, "each opens by hand, chunk by chunk, to a stream inside that holds the bytes that went in");
    check(wrong_length == 0, "the stream inside each is a padded length, and the sealed bytes are that and a tag for each chunk");
    check(wrong_open == 0, "the engine opens each, in pieces of another size, to the same bytes, and stops at its last chunk");
    free(plain);
    free(inside);
    free(model);
    free(sealed.bytes);
    free(back.bytes);
}

/* A stream inside that is right, changed at random and sealed rightly: the
 * engine and the walk above must say the same of it and hand on the same. */
static void stream_changed(const unsigned char *base, size_t base_len, int trials, const char *name,
                           int *taken, int *refused)
{
    unsigned char *work = (unsigned char *)must_have(base_len + 16);
    unsigned char *sealed = (unsigned char *)must_have(base_len + 16 + 16 * ((base_len + 16) / 65536 + 1));
    unsigned char *model = (unsigned char *)must_have(STREAM_ROOM);
    byte_out back = { NULL, 0, 0, -1, 0 };
    size_t len, sealed_len, model_len, at, i, count;
    uint64_t chunk;
    int trial, code, valid, differ = 0, opened = 0, not_streams = 0;

    for (trial = 0; trial < trials; trial++) {
        memcpy(work, base, base_len);
        len = base_len;
        switch (draw() % 7) {
        case 0:
            work[draw() % len] ^= (unsigned char)(1 + draw() % 255);
            break;
        case 1:
            work[draw() % len] ^= (unsigned char)(1u << (draw() % 8));
            work[draw() % len] ^= (unsigned char)(1u << (draw() % 8));
            break;
        case 2:
            len = draw() % (base_len + 1);
            break;
        case 3:
            count = 1 + draw() % 4;
            for (i = 0; i < count; i++)
                work[len++] = (unsigned char)(draw() % 3 ? 0 : draw());
            break;
        case 4:
            work[draw() % len] = (unsigned char)"SCEsX"[draw() % 5];
            break;
        case 5:
            /* The fields at the head of the first frame. */
            work[draw() % (len < 8 ? len : 8)] ^= (unsigned char)(1u << (draw() % 8));
            break;
        default:
            /* The end and its padding. */
            at = len > 24 ? len - 24 : 0;
            work[at + draw() % (len - at)] ^= (unsigned char)(1u << (draw() % 8));
            break;
        }
        sealed_len = sealed_by_hand(work, len, 0, sealed);
        byte_out_empty(&back);
        code  = stream_open(sealed, sealed_len, draw() % 3 ? 0 : 1 + draw() % 5000, 0, &back, &chunk);
        valid = inside_model(work, len, model, STREAM_ROOM, &model_len);
        differ += !(code == (valid ? PICLOCK_OK : PICLOCK_E_STREAM) && same_bytes(&back, model, model_len));
        opened      += valid;
        not_streams += !valid;
    }
    *taken   += opened;
    *refused += not_streams;
    printf("# stream: %s changed %d times: %d still streams, %d not\n", name, trials, opened, not_streams);
    check(differ == 0, name);
    free(work);
    free(sealed);
    free(model);
    free(back.bytes);
}

static void stream_changes(void)
{
    unsigned char *plain = (unsigned char *)must_have(140000);
    unsigned char *inside = (unsigned char *)must_have(300000);
    byte_out sealed = { NULL, 0, 0, -1, 0 };
    size_t inside_len = 0, i;
    int taken = 0, refused = 0;

    /* Two blocks that pack small and a short one of noise: three frames, an
     * end and its padding in a few hundred bytes. */
    for (i = 0; i < 65536; i++)
        plain[i] = (unsigned char)"a block of words that pack small "[i % 33];
    memset(plain + 65536, 'z', 65536);
    for (i = 0; i < 50; i++)
        plain[131072 + i] = (unsigned char)draw();
    check(stream_seal(plain, 131122, 0, 0, &sealed) == PICLOCK_OK
          && opened_by_hand(sealed.bytes, sealed.len, 0, inside, &inside_len) < 0
          && inside_len < 2000 && inside[0] == 'C',
          "a stream of two blocks that pack small and a short one of noise is a few hundred bytes inside");
    stream_changed(inside, inside_len, 4000,
                   "a small stream inside, changed and sealed rightly, is taken or refused as the contract read a second time has it, with the same bytes handed on",
                   &taken, &refused);

    /* A block of noise kept as it is, which a chunk's edge cuts, and a
     * short block that packs. */
    for (i = 0; i < 65536; i++)
        plain[i] = (unsigned char)draw();
    for (i = 0; i < 3000; i++)
        plain[65536 + i] = (unsigned char)"words "[i % 6];
    byte_out_empty(&sealed);
    check(stream_seal(plain, 68536, 0, 0, &sealed) == PICLOCK_OK
          && opened_by_hand(sealed.bytes, sealed.len, 0, inside, &inside_len) < 0
          && inside_len > 65536 && inside[0] == 'S',
          "a stream of a block of noise and a short block that packs is two chunks");
    stream_changed(inside, inside_len, 500,
                   "and so is a stream inside that a chunk's edge cuts", &taken, &refused);
    check(taken > 200 && refused > 2000, "the changes left hundreds of streams that were still streams and thousands that were not");
    check(!model_overflowed, "and the second reading never ran out of room");
    free(plain);
    free(inside);
    free(sealed.bytes);
}

/* Sealed bytes that are right, damaged at random: the engine must stop at
 * the chunk that does not open by hand, having handed on what the chunks
 * before it held and nothing of it. */
static void stream_damage(void)
{
    unsigned char *plain = (unsigned char *)must_have(200000);
    unsigned char *work, *inside = (unsigned char *)must_have(400000);
    unsigned char *model = (unsigned char *)must_have(STREAM_ROOM);
    byte_out sealed = { NULL, 0, 0, -1, 0 }, back = { NULL, 0, 0, -1, 0 };
    size_t n, len, at, inside_len, model_len, i, j, chunks;
    uint64_t chunk;
    long stops;
    int trial, code, wrong = 0, whole = 0, seen[8] = { 0 }, every = 1;

    /* Mostly noise, and then whatever comes: three chunks or four, with a
     * block cut by every edge. */
    stream_fill(plain, 200000);
    for (i = 0; i < 140000; i++)
        plain[i] = (unsigned char)draw();
    code   = stream_seal(plain, 200000, 0, 0, &sealed);
    n      = sealed.len;
    chunks = n / 65552 + 1;
    check(code == PICLOCK_OK && chunks >= 3 && chunks <= 4, "a stream of 200000 bytes is sealed in three chunks or four");
    if (code != PICLOCK_OK || chunks < 3) {
        printf("Bail out! the stream for the damage checks is not three chunks\n");
        exit(2);
    }
    work = (unsigned char *)must_have(n + 65552 + 16);

    for (trial = 0; trial < 700; trial++) {
        memcpy(work, sealed.bytes, n);
        len = n;
        switch (draw() % 8) {
        case 0:
            work[draw() % n] ^= (unsigned char)(1u << (draw() % 8));
            break;
        case 1:
            len = draw() % n;
            break;
        case 2:
            len = 65552 * (draw() % chunks);
            break;
        case 3:
            at = draw() % n;
            memmove(work + at, work + at + 1, n - at - 1);
            len = n - 1;
            break;
        case 4:
            at = draw() % (n + 1);
            memmove(work + at + 1, work + at, n - at);
            work[at] = (unsigned char)draw();
            len = n + 1;
            break;
        case 5:
            /* Two chunks change places. */
            i = draw() % (chunks - 1);
            j = (i + 1 + draw() % (chunks - 2)) % (chunks - 1);
            memcpy(work + 65552 * i, sealed.bytes + 65552 * j, 65552);
            memcpy(work + 65552 * j, sealed.bytes + 65552 * i, 65552);
            break;
        case 6:
            /* A chunk is taken out. */
            i = draw() % (chunks - 1);
            memmove(work + 65552 * i, work + 65552 * (i + 1), n - 65552 * (i + 1));
            len = n - 65552;
            break;
        default:
            /* A chunk comes twice. */
            i = draw() % (chunks - 1);
            memmove(work + 65552 * (i + 1), work + 65552 * i, n - 65552 * i);
            len = n + 65552;
            break;
        }
        stops = opened_by_hand(work, len, 0, inside, &inside_len);
        (void)inside_model(inside, inside_len, model, STREAM_ROOM, &model_len);
        byte_out_empty(&back);
        code = stream_open(work, len, draw() % 2 ? 0 : 1 + draw() % 70000, 0, &back, &chunk);
        if (stops < 0) {
            whole++;
            wrong += !(code == PICLOCK_OK && same_bytes(&back, plain, 200000));
        } else {
            seen[stops < 7 ? stops : 7]++;
            wrong += !(code == PICLOCK_E_DAMAGED && chunk == (uint64_t)stops && same_bytes(&back, model, model_len));
        }
    }
    for (i = 0; i < chunks; i++)
        every &= seen[i] > 10;
    printf("# stream: 700 kinds of damage, stopping at chunk 0 %d times, 1 %d, 2 %d, 3 %d. %d left it whole\n",
           seen[0], seen[1], seen[2], seen[3], whole);
    check(wrong == 0, "sealed bytes damaged in 700 ways are damaged at the chunk that does not open by hand, with what the chunks before it held handed on and no more");
    check(every && whole < 20, "and the damage fell in every chunk");
    free(plain);
    free(work);
    free(inside);
    free(model);
    free(sealed.bytes);
    free(back.bytes);
}

/* Memory that says, when it is given back, whether it was wiped first. */
static struct {
    void  *p;
    size_t size;
} wiped_held[8];
static int wiped_frees = 0, unwiped = 0;

static void *wiped_malloc(size_t size)
{
    void *p = counting_malloc(size);
    int i;

    for (i = 0; p && i < 8; i++)
        if (!wiped_held[i].p) {
            wiped_held[i].p    = p;
            wiped_held[i].size = size;
            break;
        }
    return p;
}

static void wiped_free(void *p)
{
    int i;

    for (i = 0; p && i < 8; i++)
        if (wiped_held[i].p == p) {
            wiped_frees++;
            unwiped += !all_are((const unsigned char *)p, wiped_held[i].size, 0);
            wiped_held[i].p = NULL;
        }
    free(p);
}

static void stream_edges(void)
{
    piclock_allocator hooked = { held_malloc, held_realloc, held_free };
    piclock_allocator wiping = { wiped_malloc, realloc, wiped_free };
    piclock_stream_writer w;
    piclock_stream_reader r;
    unsigned char *plain = (unsigned char *)must_have(200000);
    unsigned char *forged = (unsigned char *)must_have(200000);
    unsigned char *inside = (unsigned char *)must_have(400000);
    byte_out sealed = { NULL, 0, 0, -1, 0 }, back = { NULL, 0, 0, -1, 0 };
    uint64_t length, chunk;
    size_t inside_len, i;
    int n, code, good, differ = 0;

    /* The padding rule, to the largest lengths there are. */
    for (length = 0; length < 200000; length++)
        differ += piclock_padme(length) != model_padme(length);
    for (n = 17; n < 62; n++)
        for (i = 0; i < 5; i++) {
            length = (UINT64_C(1) << n) + i - 2;
            differ += piclock_padme(length) != model_padme(length);
            length = (UINT64_C(1) << n) + (((uint64_t)draw() << 24 | draw()) & ((UINT64_C(1) << n) - 1));
            differ += piclock_padme(length) != model_padme(length) || piclock_padme(length) < length
                   || piclock_padme(piclock_padme(length)) != piclock_padme(length);
        }
    check(differ == 0, "the padded length is the rule's, written a second time, for every length to 200000 and for lengths to 2 to the 62");
    check(piclock_padme(9) == 10 && piclock_padme(100000) == 100352 && piclock_padme(1048577) == 1081344,
          "and is what the contract works out");
    check(piclock_padme(UINT64_C(1) << 62) == UINT64_C(1) << 62 && piclock_padme(UINT64_MAX) == UINT64_MAX
          && piclock_padme(0) == 0 && piclock_padme(1) == 1,
          "a length of 2 to the 62 or more, or under 2, is left as it is");
    check(piclock_stream_sealed_length(0) == 16 && piclock_stream_sealed_length(65535) == 65551
          && piclock_stream_sealed_length(65536) == 65568 && piclock_stream_sealed_length(131072) == 131120,
          "the sealed length of a stream inside is itself and a tag for every chunk, the empty last one among them");

    /* What is done out of turn. */
    memset(&w, 0, sizeof w);
    memset(&r, 0, sizeof r);
    check(piclock_stream_writer_feed(&w, plain, 1) == PICLOCK_E_ARGUMENT && piclock_stream_writer_end(&w) == PICLOCK_E_ARGUMENT
          && piclock_stream_reader_feed(&r, plain, 1) == PICLOCK_E_ARGUMENT && piclock_stream_reader_end(&r) == PICLOCK_E_ARGUMENT,
          "a writer and a reader that were never begun do nothing");
    check(piclock_stream_writer_begin(NULL, stream_key, stream_prefix, byte_sink, &sealed) == PICLOCK_E_ARGUMENT
          && piclock_stream_writer_begin(&w, NULL, stream_prefix, byte_sink, &sealed) == PICLOCK_E_ARGUMENT
          && piclock_stream_writer_begin(&w, stream_key, NULL, byte_sink, &sealed) == PICLOCK_E_ARGUMENT
          && piclock_stream_writer_begin(&w, stream_key, stream_prefix, NULL, &sealed) == PICLOCK_E_ARGUMENT
          && piclock_stream_reader_begin(NULL, stream_key, stream_prefix, byte_sink, &back) == PICLOCK_E_ARGUMENT
          && piclock_stream_reader_begin(&r, NULL, stream_prefix, byte_sink, &back) == PICLOCK_E_ARGUMENT
          && piclock_stream_reader_begin(&r, stream_key, NULL, byte_sink, &back) == PICLOCK_E_ARGUMENT
          && piclock_stream_reader_begin(&r, stream_key, stream_prefix, NULL, &back) == PICLOCK_E_ARGUMENT,
          "neither begins with no key, no prefix or nowhere to put its bytes");
    piclock_stream_writer_free(NULL);
    piclock_stream_reader_free(NULL);
    check(piclock_stream_reader_chunk(NULL) == 0, "no reader stopped at no chunk");

    /* Noise: four chunks, and a block in every one. */
    for (i = 0; i < 200000; i++)
        plain[i] = (unsigned char)draw();
    byte_out_empty(&sealed);
    code = piclock_stream_writer_begin(&w, stream_key, stream_prefix, byte_sink, &sealed);
    good = code == PICLOCK_OK && piclock_stream_writer_feed(&w, NULL, 1) == PICLOCK_E_ARGUMENT
        && piclock_stream_writer_feed(&w, NULL, 0) == PICLOCK_OK
        && piclock_stream_writer_feed(&w, plain, 5) == PICLOCK_OK;
    /* Too late to say where to begin. */
    piclock_stream_writer_start_at(&w, 7);
    good = good && piclock_stream_writer_end(&w) == PICLOCK_OK;
    check(good, "a writer takes no bytes from nowhere, is not undone by being asked to, and seals five bytes");
    check(piclock_stream_writer_feed(&w, plain, 1) == PICLOCK_E_ARGUMENT && piclock_stream_writer_end(&w) == PICLOCK_E_ARGUMENT,
          "a writer that has ended takes no more and does not end again");
    piclock_stream_writer_free(&w);
    check(all_are((const unsigned char *)&w, sizeof w, 0), "a writer that is freed is all zeros: its key is gone");
    piclock_stream_writer_free(&w);
    byte_out_empty(&back);
    check(stream_open(sealed.bytes, sealed.len, 0, 0, &back, &chunk) == PICLOCK_OK && same_bytes(&back, plain, 5),
          "and what it sealed begins at chunk 0, whatever it was told after its first bytes");

    byte_out_empty(&back);
    code = piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, &back);
    good = code == PICLOCK_OK && piclock_stream_reader_feed(&r, NULL, 1) == PICLOCK_E_ARGUMENT
        && piclock_stream_reader_feed(&r, NULL, 0) == PICLOCK_OK
        && piclock_stream_reader_feed(&r, sealed.bytes, sealed.len) == PICLOCK_OK;
    piclock_stream_reader_start_at(&r, 7);
    good = good && piclock_stream_reader_end(&r) == PICLOCK_OK && same_bytes(&back, plain, 5);
    check(good, "a reader the same");
    check(piclock_stream_reader_feed(&r, sealed.bytes, 1) == PICLOCK_E_ARGUMENT && piclock_stream_reader_end(&r) == PICLOCK_E_ARGUMENT,
          "a reader that has ended takes no more and does not end again");
    piclock_stream_reader_free(&r);
    check(all_are((const unsigned char *)&r, sizeof r, 0), "a reader that is freed is all zeros");
    piclock_stream_reader_free(&r);

    /* A writer whose chunks cannot be written, each chunk in turn. */
    good = 1;
    for (n = 0; n < 12 && good; n++) {
        byte_out_empty(&sealed);
        sealed.refuse_at = n;
        code = piclock_stream_writer_begin(&w, stream_key, stream_prefix, byte_sink, &sealed);
        for (i = 0; code == PICLOCK_OK && i < 200000; i += 50000)
            code = piclock_stream_writer_feed(&w, plain + i, 50000);
        if (code == PICLOCK_OK)
            code = piclock_stream_writer_end(&w);
        if (code == PICLOCK_OK) {
            piclock_stream_writer_free(&w);
            break;
        }
        good = code == PICLOCK_E_RANDOM && piclock_stream_writer_feed(&w, plain, 1) == PICLOCK_E_RANDOM
            && piclock_stream_writer_end(&w) == PICLOCK_E_RANDOM;
        piclock_stream_writer_free(&w);
    }
    check(good && n >= 2 && n < 12, "a writer whose chunks cannot be written, any one of them, passes the refusal on and answers so ever after");
    byte_out_empty(&sealed);
    (void)stream_seal(plain, 200000, 0, 0, &sealed);

    /* A reader whose bytes are not taken, each piece in turn. */
    good = 1;
    for (n = 0; n < 40 && good; n++) {
        byte_out_empty(&back);
        back.refuse_at = n;
        code = piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, &back);
        if (code == PICLOCK_OK)
            code = piclock_stream_reader_feed(&r, sealed.bytes, sealed.len);
        if (code == PICLOCK_OK)
            code = piclock_stream_reader_end(&r);
        if (code == PICLOCK_OK) {
            piclock_stream_reader_free(&r);
            break;
        }
        good = code == PICLOCK_E_RANDOM && piclock_stream_reader_feed(&r, sealed.bytes, 1) == PICLOCK_E_RANDOM
            && piclock_stream_reader_end(&r) == PICLOCK_E_RANDOM;
        piclock_stream_reader_free(&r);
    }
    check(good && n >= 3 && n < 40, "a reader whose bytes are not taken, any piece of them, passes the refusal on and answers so ever after");

    /* A reader that has refused answers the same ever after. */
    byte_out_empty(&back);
    code = piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, &back);
    sealed.bytes[70000] ^= 1;
    good = code == PICLOCK_OK && piclock_stream_reader_feed(&r, sealed.bytes, sealed.len) == PICLOCK_E_DAMAGED
        && piclock_stream_reader_feed(&r, sealed.bytes, 1) == PICLOCK_E_DAMAGED
        && piclock_stream_reader_end(&r) == PICLOCK_E_DAMAGED && piclock_stream_reader_chunk(&r) == 1;
    sealed.bytes[70000] ^= 1;
    piclock_stream_reader_free(&r);
    check(good, "a reader that met a damaged chunk says so to every call after, and where");

    /* With no memory to be had. */
    both_allocators(&hooked);
    held_live = 0;
    good = 1;
    for (n = 0; n < 3; n++) {
        fail_after = n;
        good = good && piclock_stream_writer_begin(&w, stream_key, stream_prefix, byte_sink, &sealed) == PICLOCK_E_MEMORY
            && held_live == 0 && piclock_stream_writer_feed(&w, plain, 1) == PICLOCK_E_ARGUMENT;
        fail_after = n;
        good = good && piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, &back) == PICLOCK_E_MEMORY
            && held_live == 0 && piclock_stream_reader_feed(&r, plain, 1) == PICLOCK_E_ARGUMENT;
    }
    fail_after = 3;
    good = good && piclock_stream_writer_begin(&w, stream_key, stream_prefix, byte_sink, &sealed) == PICLOCK_OK && held_live == 3;
    piclock_stream_writer_free(&w);
    fail_after = 3;
    good = good && held_live == 0
        && piclock_stream_reader_begin(&r, stream_key, stream_prefix, byte_sink, &back) == PICLOCK_OK && held_live == 3;
    piclock_stream_reader_free(&r);
    fail_after = -1;
    check(good && held_live == 0, "a writer and a reader that cannot have any one of their three buffers say so and hold none, and with all three they hold three and give them back");

    /* Every buffer is wiped before it is given back. */
    both_allocators(&wiping);
    wiped_frees = unwiped = 0;
    byte_out_empty(&sealed);
    byte_out_empty(&back);
    good = stream_seal(plain, 200000, 4096, 0, &sealed) == PICLOCK_OK
        && stream_open(sealed.bytes, sealed.len, 4096, 0, &back, &chunk) == PICLOCK_OK && same_bytes(&back, plain, 200000);
    both_allocators(NULL);
    check(good && wiped_frees == 6 && unwiped == 0, "the six buffers of a writer and a reader are all zeros when they are given back");

    /* The last numbers a chunk can have. */
    byte_out_empty(&sealed);
    byte_out_empty(&back);
    check(stream_seal(plain, 1000, 0, PICLOCK_CHUNK_TOP, &sealed) == PICLOCK_OK
          && stream_open(sealed.bytes, sealed.len, 0, PICLOCK_CHUNK_TOP, &back, &chunk) == PICLOCK_OK
          && chunk == PICLOCK_CHUNK_TOP && same_bytes(&back, plain, 1000),
          "a stream of one chunk is sealed and opened in the last place there is");
    byte_out_empty(&back);
    check(stream_open(sealed.bytes, sealed.len, 0, 0, &back, &chunk) == PICLOCK_E_DAMAGED && chunk == 0 && back.len == 0,
          "and does not open in the first");
    for (i = 0; i < 70000; i++)
        plain[i] = (unsigned char)draw();
    byte_out_empty(&sealed);
    check(stream_seal(plain, 70000, 0, PICLOCK_CHUNK_TOP, &sealed) == PICLOCK_E_ARGUMENT,
          "a stream of two chunks cannot begin in the last place");
    byte_out_empty(&sealed);
    byte_out_empty(&back);
    check(stream_seal(plain, 70000, 0, PICLOCK_CHUNK_TOP - 1, &sealed) == PICLOCK_OK
          && stream_open(sealed.bytes, sealed.len, 0, PICLOCK_CHUNK_TOP - 1, &back, &chunk) == PICLOCK_OK
          && chunk == PICLOCK_CHUNK_TOP && same_bytes(&back, plain, 70000),
          "it can begin in the place before, and opens there");
    /* The same two chunks sealed by hand for the last place and for a number
     * that has gone round to nothing. */
    (void)opened_by_hand(sealed.bytes, sealed.len, PICLOCK_CHUNK_TOP - 1, inside, &inside_len);
    i = sealed_by_hand(inside, inside_len, PICLOCK_CHUNK_TOP, forged);
    byte_out_empty(&back);
    check(i == sealed.len && stream_open(forged, i, 0, PICLOCK_CHUNK_TOP, &back, &chunk) == PICLOCK_E_DAMAGED
          && chunk == PICLOCK_CHUNK_TOP && back.len == 0,
          "a full chunk sealed for the last place is refused there, and nothing in it is handed on");
    free(plain);
    free(forged);
    free(inside);
    free(sealed.bytes);
    free(back.bytes);
}

/* A stream that is never held anywhere: bytes made as they are wanted,
 * sealed by a writer whose chunks go straight to a reader, and what the
 * reader hands on held against the same bytes made a second time. Every
 * other 64 KiB is noise and the ones between are a few words over and over,
 * so both kinds of block go through. */
typedef struct {
    uint64_t at;
    uint32_t state;
} flat_source;

static unsigned char flat_next(flat_source *s)
{
    unsigned char b;

    if ((s->at >> 16) & 1) {
        b = (unsigned char)"flat and repetitive, "[s->at % 21];
    } else {
        s->state = s->state * 1664525u + 1013904223u;
        b = (unsigned char)(s->state >> 24);
    }
    s->at++;
    return b;
}

typedef struct {
    piclock_stream_reader *reader;
    uint64_t sealed;
} flat_pipe;

static int flat_to_reader(void *ctx, const uint8_t *bytes, size_t len)
{
    flat_pipe *pipe = (flat_pipe *)ctx;

    pipe->sealed += len;
    return piclock_stream_reader_feed(pipe->reader, bytes, len);
}

typedef struct {
    flat_source source;
    uint64_t total;
    int wrong;
} flat_check;

static int flat_checked(void *ctx, const uint8_t *bytes, size_t len)
{
    flat_check *k = (flat_check *)ctx;
    size_t i;

    for (i = 0; i < len; i++)
        k->wrong |= bytes[i] != flat_next(&k->source);
    k->total += len;
    return PICLOCK_OK;
}

/* 8 MiB as a rule. PICLOCK_CTEST_STREAM_MIB in the environment asks for
 * another length: 1024 is the gigabyte of the plan, a minute or so of one
 * core, and is the owner's to ask for. */
static void stream_flat(void)
{
    piclock_allocator noting = { noted_malloc, realloc, free };
    piclock_stream_writer w;
    piclock_stream_reader r;
    flat_source feed = { 0, 20261129u };
    flat_check checked = { { 0, 20261129u }, 0, 0 };
    flat_pipe pipe = { NULL, 0 };
    unsigned char piece[10007];
    const char *asked = getenv("PICLOCK_CTEST_STREAM_MIB");
    uint64_t total = (uint64_t)(asked && atol(asked) > 0 ? atol(asked) : 8) * 1024 * 1024, left;
    size_t i, take;
    int code, begun, after;

    pipe.reader = &r;
    both_allocators(&noting);
    allocations = 0;
    fail_after  = -1;
    code = piclock_stream_reader_begin(&r, stream_key, stream_prefix, flat_checked, &checked);
    if (code == PICLOCK_OK)
        code = piclock_stream_writer_begin(&w, stream_key, stream_prefix, flat_to_reader, &pipe);
    begun = allocations;
    for (left = total; code == PICLOCK_OK && left; left -= take) {
        take = left < sizeof piece ? (size_t)left : sizeof piece;
        for (i = 0; i < take; i++)
            piece[i] = flat_next(&feed);
        code = piclock_stream_writer_feed(&w, piece, take);
    }
    if (code == PICLOCK_OK)
        code = piclock_stream_writer_end(&w);
    if (code == PICLOCK_OK)
        code = piclock_stream_reader_end(&r);
    after = allocations;
    piclock_stream_writer_free(&w);
    piclock_stream_reader_free(&r);
    both_allocators(NULL);
    printf("# stream: %lu MiB through a writer and into a reader, sealed as %lu bytes, in %d buffers asked for at the start and %d by the end\n",
           (unsigned long)(total >> 20), (unsigned long)pipe.sealed, begun, after);
    check(code == PICLOCK_OK && checked.total == total && !checked.wrong,
          "megabytes that are held nowhere go through a writer and a reader and come out as they went in");
    check(begun == 6 && after == 6, "in the six buffers the two asked for when they began, and not one more");
    check(pipe.sealed > total / 2 && pipe.sealed < total, "sealed as fewer bytes than went in, and more than half as many");
}

static void stream_checks(void)
{
    size_t i;

    for (i = 0; i < sizeof stream_key; i++)
        stream_key[i] = (unsigned char)(i * 7 + 3);
    for (i = 0; i < sizeof stream_prefix; i++)
        stream_prefix[i] = (unsigned char)(200 - i);
    draw_seed = 11281128u;
    stream_trips();
    stream_changes();
    stream_damage();
    stream_edges();
    stream_flat();
}

/* ---- the decoders, which are another module's ------------------------------ */

/* A table that is made here. Each of its three members answers what it is
 * told to and notes that it was asked, so that what the engine's own three
 * names make of an answer is seen with no decoder in it at all. */
static int made_answer, made_why, made_leaves, made_freed;
static uint8_t made_pixel[4];

static int made_decode(const uint8_t *bytes, size_t len, uint64_t most, imgpix_abi_pixels *out)
{
    (void)bytes;
    (void)len;
    (void)most;
    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_ABI_PNG;
    if (made_answer == IMGPIX_ABI_OK || made_leaves) {
        out->width  = 1;
        out->height = 1;
        out->rgba   = made_pixel;
    }
    return made_answer;
}

static int made_decode_file(const char *path, uint64_t most, imgpix_abi_pixels *out, int *why)
{
    (void)path;
    if (why)
        *why = made_why;
    return made_decode(NULL, 0, most, out);
}

static void made_free(imgpix_abi_pixels *pixels)
{
    made_freed++;
    pixels->width  = 0;
    pixels->height = 0;
    pixels->rgba   = NULL;
    pixels->format = IMGPIX_ABI_UNKNOWN;
}

static int nothing_in(const piclock_pixels *p)
{
    return !p->width && !p->height && !p->rgba;
}

/* Run first of all, while no table has been given. */
static void forwards_checks(void)
{
    static const struct {
        int theirs, ours;
        const char *what;
    } answers[7] = {
        { IMGPIX_ABI_OK,         PICLOCK_OK,         "a picture" },
        { IMGPIX_ABI_E_ARGUMENT, PICLOCK_E_ARGUMENT, "a NULL" },
        { IMGPIX_ABI_E_MEMORY,   PICLOCK_E_MEMORY,   "too many pixels" },
        { IMGPIX_ABI_E_IMAGE,    PICLOCK_E_IMAGE,    "no picture" },
        { IMGPIX_ABI_E_FILE,     PICLOCK_E_FILE,     "a file that could not be read" },
        { IMGPIX_ABI_E_WRITE,    PICLOCK_E_IMAGE,    "an answer that no reading gives" },
        { 99,                    PICLOCK_E_IMAGE,    "an answer only a later table has" }
    };
    static const uint8_t some[4] = { 'B', 'M', 0, 0 };
    imgpix_abi made, earlier, shorter;
    piclock_pixels p;
    char said[160];
    size_t i;
    int code, freed;

    /* No table. Nothing is followed, every picture is one that is not drawn
     * here, and a NULL is still a NULL. */
    check(!piclock_pixels_here() && piclock_pixels_missing() && strlen(piclock_pixels_missing()) > 20,
          "with no table there are no decoders, and there are words to say so");
    memset(&p, 0xA5, sizeof p);
    check(piclock_pixels_decode(some, sizeof some, PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_IMAGE && nothing_in(&p),
          "with no table bytes are no picture, and nothing is left");
    memset(&p, 0xA5, sizeof p);
    check(piclock_pixels_file("t/data/pixels/png-one.png", PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_IMAGE && nothing_in(&p),
          "nor is a file, which is not opened");
    check(piclock_pixels_decode(some, sizeof some, PICLOCK_PIXELS_MOST, NULL) == PICLOCK_E_ARGUMENT
          && piclock_pixels_decode(NULL, 4, PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_ARGUMENT
          && piclock_pixels_file(NULL, PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_ARGUMENT
          && piclock_pixels_file("x", PICLOCK_PIXELS_MOST, NULL) == PICLOCK_E_ARGUMENT,
          "a NULL is the caller's mistake with no table as with one");
    piclock_pixels_free(&p);
    piclock_pixels_free(NULL);
    check(nothing_in(&p), "and there is nothing to give back");

    /* A table that cannot be used is not kept. */
    earlier = *imgpix_abi_table();
    shorter = *imgpix_abi_table();
    earlier.abi_version = IMGPIX_ABI_VERSION - 1;
    shorter.size        = (uint32_t)sizeof(imgpix_abi) - 1;
    check(piclock_set_pixels(&earlier) == PICLOCK_E_ARGUMENT && piclock_set_pixels(&shorter) == PICLOCK_E_ARGUMENT
          && !piclock_pixels_here(), "a table of an earlier version, and one a byte too short, are refused and not kept");

    /* Each answer of a table, as the engine's own number. */
    made = *imgpix_abi_table();
    made.decode      = made_decode;
    made.decode_file = made_decode_file;
    made.free_pixels = made_free;
    check(piclock_set_pixels(&made) == PICLOCK_OK && piclock_pixels_here(), "a table is taken");
    for (i = 0; i < 7; i++) {
        made_answer = answers[i].theirs;
        made_leaves = 0;
        made_freed  = 0;
        memset(&p, 0xA5, sizeof p);
        code = piclock_pixels_decode(some, sizeof some, PICLOCK_PIXELS_MOST, &p);
        snprintf(said, sizeof said, "the table's answer for %s is the engine's own number for it", answers[i].what);
        check(code == answers[i].ours, said);
        if (answers[i].ours == PICLOCK_OK) {
            check(p.width == 1 && p.height == 1 && p.rgba == made_pixel && made_freed == 0,
                  "the picture is handed on as the table made it");
            piclock_pixels_free(&p);
            check(made_freed == 1 && nothing_in(&p), "and is given back to the table, once, and by nothing else");
            piclock_pixels_free(&p);
            check(made_freed == 1, "a second giving back gives nothing");
            continue;
        }
        check(nothing_in(&p) && made_freed == 0, "and nothing is left, nor is anything given back");
        /* A table that refuses and leaves pixels all the same. */
        made_leaves = 1;
        memset(&p, 0xA5, sizeof p);
        code  = piclock_pixels_file("x", PICLOCK_PIXELS_MOST, &p);
        freed = made_freed;
        check(code == answers[i].ours && nothing_in(&p) && freed == 1,
              "what a refusal should not have left is given back to the table and not handed on");
    }
    /* What stopped the reading of a file is put where this engine's callers
     * look for it. */
    made_answer = IMGPIX_ABI_E_FILE;
    made_leaves = 0;
    made_why    = ENOENT;
    errno       = 0;
    code        = piclock_pixels_file("x", PICLOCK_PIXELS_MOST, &p);
    check(code == PICLOCK_E_FILE && errno == ENOENT, "the system's number for a file that could not be read is left in errno");
    made_why = 0;
    errno    = 0;
    code     = piclock_pixels_file("x", PICLOCK_PIXELS_MOST, &p);
    check(code == PICLOCK_E_FILE && errno == EIO, "and where the table gives none it is the number for a failed reading");
    made_answer = IMGPIX_ABI_OK;
    made_why    = ENOENT;
    errno       = 0;
    code        = piclock_pixels_file("x", PICLOCK_PIXELS_MOST, &p);
    check(code == PICLOCK_OK && errno == 0, "a file that was read leaves errno alone");
    piclock_pixels_free(&p);

    /* Taken away, and then the one that Image::Pixels has. */
    check(piclock_set_pixels(NULL) == PICLOCK_OK && !piclock_pixels_here(), "a table is taken away with a NULL");
    check(piclock_set_pixels(imgpix_abi_table()) == PICLOCK_OK && piclock_pixels_here(), "the table of Image::Pixels is taken");
    memset(&p, 0xA5, sizeof p);
    check(piclock_pixels_decode(some, sizeof some, PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_IMAGE && nothing_in(&p),
          "what is no picture is no picture to its decoders");
    check(piclock_pixels_file("t/data/pixels/png-one.png", PICLOCK_PIXELS_MOST, &p) == PICLOCK_OK
          && p.width == 1 && p.height == 1 && p.rgba != NULL, "and a picture of one pixel is drawn");
    piclock_pixels_free(&p);
    errno = 0;
    check(piclock_pixels_file("t/data/pixels/none.png", PICLOCK_PIXELS_MOST, &p) == PICLOCK_E_FILE && errno == ENOENT
          && nothing_in(&p), "a file that is not there could not be read, and errno says why");
}

/* ---- pictures as pixels, and the picker ----------------------------------- */

/* An allocator for these: it fails when told to, counts what is held, and
 * hands out memory filled with a pattern. Fresh memory from the system is
 * often all zero, and code that frees a pointer it never set then passes by
 * luck. */
static long held = 0;

static void *patterned_malloc(size_t size)
{
    void *p;

    if (fail_after == 0)
        return NULL;
    if (fail_after > 0)
        fail_after--;
    p = malloc(size ? size : 1);
    if (p) {
        memset(p, 0xA5, size);
        held++;
    }
    return p;
}

static void patterned_free(void *p)
{
    if (p)
        held--;
    free(p);
}

static uint64_t sweep_state;

static uint32_t sweep_next(void)
{
    sweep_state ^= sweep_state << 13;
    sweep_state ^= sweep_state >> 7;
    sweep_state ^= sweep_state << 17;
    return (uint32_t)(sweep_state >> 16);
}

static unsigned char *whole_file(const char *path, size_t *len)
{
    FILE *f = fopen(path, "rb");
    unsigned char *bytes;
    long size;

    *len = 0;
    if (!f)
        return NULL;
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    bytes = (unsigned char *)malloc(size > 0 ? (size_t)size : 1);
    if (bytes && size > 0 && fread(bytes, 1, (size_t)size, f) != (size_t)size) {
        free(bytes);
        bytes = NULL;
    }
    fclose(f);
    if (bytes)
        *len = (size_t)size;
    return bytes;
}

/* A terminal that is not there: bytes it sends, a step at a time, and all
 * that is written to it. */
typedef struct {
    const char *const *steps;
    size_t   count, at, within;
    uint32_t cols, rows, cell_wide, cell_high;
    unsigned char *said;
    size_t   said_len, said_room;
    long     writes;
} pretend;

static void pretend_size(void *ctx, uint32_t *cols, uint32_t *rows, uint32_t *cell_wide, uint32_t *cell_high)
{
    pretend *t = (pretend *)ctx;

    *cols      = t->cols;
    *rows      = t->rows;
    *cell_wide = t->cell_wide;
    *cell_high = t->cell_high;
}

/* A step that is NULL is the signal to end, and one that begins with an
 * exclamation mark is the terminal changing size to 100 by 30. */
static int pretend_read(void *ctx, uint8_t *byte, int wait)
{
    pretend *t = (pretend *)ctx;
    const char *step;

    for (;;) {
        if (t->at >= t->count)
            return PICLOCK_PICKER_ENDED;
        step = t->steps[t->at];
        if (!step) {
            t->at++;
            return PICLOCK_PICKER_STOPPED;
        }
        if (step[0] == '!') {
            t->cols = 100;
            t->rows = 30;
            t->at++;
            return PICLOCK_PICKER_RESIZED;
        }
        if (t->within < strlen(step)) {
            *byte = (uint8_t)step[t->within++];
            return PICLOCK_PICKER_BYTE;
        }
        t->at++;
        t->within = 0;
        if (wait >= 0)
            return PICLOCK_PICKER_QUIET;
    }
}

static int pretend_write(void *ctx, const uint8_t *bytes, size_t len)
{
    pretend *t = (pretend *)ctx;
    unsigned char *grown;

    if (t->writes == 0)
        return 0;
    if (t->writes > 0)
        t->writes--;
    if (len > t->said_room - t->said_len) {
        grown = (unsigned char *)realloc(t->said, (t->said_room + len) * 2 + 1024);
        if (!grown)
            return 0;
        t->said      = grown;
        t->said_room = (t->said_room + len) * 2 + 1024;
    }
    memcpy(t->said + t->said_len, bytes, len);
    t->said_len += len;
    return 1;
}

static int ends_with(const pretend *t, const char *tail)
{
    size_t len = strlen(tail);

    return t->said_len >= len && memcmp(t->said + t->said_len - len, tail, len) == 0;
}

/* One asking: the script, how the terminal draws, and whether the clicks
 * are new. What it gave is left in clicks and count, and the terminal's
 * record is freed. */
static int asked_of_pretend(const piclock_pixels *picture, const char *const *steps, size_t count, int pictures,
                            int colours, int enrol, size_t wanted, long writes, piclock_click *clicks, size_t *made,
                            int *left_as_found)
{
    static const char leave[] = "\033[?1006l\033[?1000l\033[0m\033[?25h\033[?1049l";
    piclock_picker_io io;
    piclock_cli_asked asked;
    piclock_text why;
    pretend t;
    int status;

    memset(&t, 0, sizeof t);
    t.steps     = steps;
    t.count     = count;
    t.cols      = 80;
    t.rows      = 24;
    t.cell_wide = pictures ? 9 : 0;
    t.cell_high = pictures ? 19 : 0;
    t.writes    = writes;
    io.ctx      = &t;
    io.size     = pretend_size;
    io.read     = pretend_read;
    io.write    = pretend_write;
    io.colours  = colours;
    io.blocks   = 1;
    io.pictures = pictures;
    memset(&asked, 0, sizeof asked);
    asked.enrol  = enrol;
    asked.radius = 4;
    asked.count  = wanted;
    asked.marks  = 1;
    piclock_text_begin(&why);
    status = piclock_picker_run(&io, picture, 1, &asked, clicks, PICLOCK_CLICKS_MAX + 1, made, &why);
    piclock_text_free(&why);
    if (left_as_found)
        *left_as_found = ends_with(&t, leave);
    free(t.said);
    return status;
}

static void picker_checks(void)
{
    static const char *const four[] = {
        "\033[<0;41;11M", "\033[<0;41;11m", "\033[<0;41;11M", "\033[<0;21;6M", "\033[<0;31;13M",
        "\033[C", "\033[D", "l", " ", "\033", "\033[<0;61;19M", "\033[<0;13;6M", "!", "u",
        "\033[<0;50;15M", "\033[<0;50;15M", "\033[<0;31;4M", "\033[<0;61;21M", "\033[<0;45;9M", "\033[<0;45;12M"
    };
    static const char *const twice[] = {
        "\033[<0;41;11M", "\033[<0;41;11M", "\033[<0;21;6M", "\033[<0;31;13M", "\033[<0;61;19M", "\033[<0;13;6M",
        "\033[<0;31;4M", "\033[<0;61;21M", "\r",
        "\033[<0;41;11M", "\033[<0;41;11M", "\033[<0;21;6M", "\033[<0;31;13M", "\033[<0;61;19M", "\033[<0;13;6M",
        "\033[<0;31;4M", "\033[<0;61;21M"
    };
    static const char *const stopped[] = { "\033[<0;41;11M", NULL, "q" };
    static const char *const left[] = { "\033[<0;41;11M", "q" };
    piclock_allocator patterned = { patterned_malloc, realloc, patterned_free };
    piclock_click clicks[PICLOCK_CLICKS_MAX + 1], first[PICLOCK_CLICKS_MAX + 1], click, again;
    piclock_pixels picture;
    piclock_view view;
    unsigned char *bytes, *room;
    size_t len, made = 0, n, i, want;
    uint32_t w, h, cols, rows, col, row, u, v, reach, radius, cw, ch;
    unsigned long views = 0, off = 0, beside = 0, astray = 0, unlike = 0, presses = 0, images = 0;
    int status, tidy, mode, turn, same, starved_wrong;

    bytes = whole_file("t/data/pixels/jpeg-444.jpg", &len);
    check(bytes != NULL && piclock_pixels_decode(bytes, len, PICLOCK_PIXELS_MOST, &picture) == PICLOCK_OK,
          "a picture for the picker");
    if (!bytes)
        return;
    free(bytes);

    /* How a picture lies over the cells, for sizes, turns and cells chosen
     * by a seed: a press is a pixel of the picture or it is nothing, the
     * pixel is drawn in the cell that was pressed, and what a view is drawn
     * from is exactly as long as it says. */
    sweep_state = UINT64_C(0x243F6A8885A308D3);
    for (n = 0; n < 4000; n++) {
        w      = 1 + sweep_next() % (n & 1 ? 5000 : 90);
        h      = 1 + sweep_next() % (n & 2 ? 5000 : 90);
        turn   = 1 + (int)(sweep_next() % 8);
        cols   = 1 + sweep_next() % 220;
        rows   = 1 + sweep_next() % 70;
        radius = (uint32_t[]){ 0, 1, 4, 13, 40, 121, 364 }[sweep_next() % 7];
        reach  = (uint32_t[]){ 0, 8, 16, 32, 64, 128 }[sweep_next() % 6];
        cw     = sweep_next() % 40;
        ch     = sweep_next() % 60;
        same   = n & 4 ? piclock_view_whole(&view, w, h, turn, cols, rows, cw, ch)
                       : piclock_view_near(&view, w, h, turn, cols, rows, sweep_next() % (2 * (turn >= 5 ? h : w)),
                                           sweep_next() % (2 * (turn >= 5 ? w : h)), radius, reach);
        off += !same || view.across > cols || (view.down + 1) / 2 > rows || view.left + view.across > cols
            || view.top + (view.down + 1) / 2 > rows || !view.across || !view.down;
        views++;
        for (i = 0; i < 12; i++) {
            col = sweep_next() % (cols + 2);
            row = sweep_next() % (rows + 2);
            same = col >= view.left && col < view.left + view.across && row >= view.top
                && row < view.top + (view.down + 1) / 2;
            /* A press is on the picture exactly where the picture is. */
            if (!piclock_view_click(&view, col, row, &click)) {
                beside += same;
                continue;
            }
            beside += !same;
            presses++;
            /* It is a pixel of the picture, and the cell that pixel is marked
             * in is the first that shows it: the one pressed or one before
             * it, and on the picture. */
            astray += click.x < 0 || click.y < 0 || click.x >= (int64_t)w || click.y >= (int64_t)h
                || !piclock_view_cell(&view, &click, &u, &v) || u > col || v > row || u < view.left || v < view.top;
            /* Where no cell holds more than one pixel, a press on the cell a
             * click is marked in is that click again. */
            if (view.num_x == 1 && view.num_y == 1)
                unlike += !piclock_view_click(&view, u, v, &again) || again.x != click.x || again.y != click.y;
        }
        if (w == picture.width && h == picture.height)
            continue;
        if ((uint64_t)view.across * ((view.down + 1) / 2) > 4000)
            continue;
        /* Made for another picture: all of it is written, as nothing. */
        want = (size_t)view.across * 2 * ((view.down + 1) / 2) * 3 * 3;
        room = (unsigned char *)malloc(want);
        memset(room, 0x5A, want);
        piclock_view_image(&view, &picture, 2, 3, room);
        for (i = 0, same = 1; i < want; i++)
            same &= room[i] == 0;
        off += !same;
        free(room);
        images++;
    }
    check(views == 4000 && off == 0, "4000 views by a seed: each lies on the cells there are");
    check(presses > 4000 && beside == 0, "a press is on the picture exactly where the picture is drawn");
    check(astray == 0, "a press is a pixel of the picture, marked in the cell pressed or the first that shows it");
    check(unlike == 0, "and where no cell holds more than a pixel, a press on a mark is that click again");
    check(images > 500, "and what a view is drawn from is as long as it says, and nothing where the picture is another");
    for (turn = 1; turn <= 8; turn++) {
        piclock_view_whole(&view, picture.width, picture.height, turn, 77, 31, 9, 19);
        want = (size_t)view.across * 5 * ((view.down + 1) / 2) * 7 * 3;
        room = (unsigned char *)malloc(want);
        piclock_view_image(&view, &picture, 5, 7, room);
        piclock_view_near(&view, picture.width, picture.height, turn, 77, 31, 20, 20, 1, 0);
        free(room);
        want = (size_t)view.across * 3 * ((view.down + 1) / 2) * 2 * 3;
        room = (unsigned char *)malloc(want);
        piclock_view_image(&view, &picture, 3, 2, room);
        free(room);
    }
    check(1, "each turn of the picture is drawn, whole and near, into room of exactly its size");

    /* The asking, on each kind of terminal. The same script gives the same
     * number of clicks on every kind, and the terminal is left as found. */
    both_allocators(&patterned);
    fail_after = -1;
    for (mode = 0; mode < 5; mode++) {
        int pictures = mode == 3 ? PICLOCK_PICKER_ITERM : mode == 4 ? PICLOCK_PICKER_KITTY : PICLOCK_PICKER_CHARACTERS;
        int colours  = mode == 1 ? PICLOCK_PICKER_256 : mode == 2 ? PICLOCK_PICKER_PLAIN : PICLOCK_PICKER_FULL;
        char said[160];

        held = 0;
        status = asked_of_pretend(&picture, four, sizeof four / sizeof four[0], pictures, colours, 0, 4, -1, clicks, &made, &tidy);
        snprintf(said, sizeof said, "terminal kind %d: four clicks asked for and made, the terminal left as found, nothing held", mode);
        check(status == PICLOCK_EXIT_DONE && made == 4 && tidy && held == 0, said);
        for (i = 0, same = 1; i < made; i++)
            same &= clicks[i].x >= 0 && clicks[i].y >= 0 && clicks[i].x < (int64_t)picture.width && clicks[i].y < (int64_t)picture.height;
        snprintf(said, sizeof said, "terminal kind %d: and each is a pixel of the picture", mode);
        check(same, said);

        status = asked_of_pretend(&picture, twice, sizeof twice / sizeof twice[0], pictures, colours, 1, 0, -1, first, &made, &tidy);
        snprintf(said, sizeof said, "terminal kind %d: new clicks made twice are given once", mode);
        check(status == PICLOCK_EXIT_DONE && made == 4 && tidy && held == 0, said);
        status = asked_of_pretend(&picture, stopped, 3, pictures, colours, 0, 4, -1, clicks, &made, &tidy);
        snprintf(said, sizeof said, "terminal kind %d: a signal to end gives no click and leaves the terminal as found", mode);
        check(status == PICLOCK_EXIT_REFUSED && made == 0 && tidy && held == 0, said);
        status = asked_of_pretend(&picture, left, 2, pictures, colours, 0, 4, -1, clicks, &made, &tidy);
        snprintf(said, sizeof said, "terminal kind %d: so does leaving", mode);
        check(status == PICLOCK_EXIT_REFUSED && made == 0 && tidy && held == 0, said);
        for (n = 0, same = 1; n < 6; n++) {
            status = asked_of_pretend(&picture, four, sizeof four / sizeof four[0], pictures, colours, 0, 4, (long)n, clicks, &made, NULL);
            same &= status == PICLOCK_EXIT_USAGE && made == 0 && held == 0;
        }
        snprintf(said, sizeof said, "terminal kind %d: a terminal that stops taking what is written is said to, and nothing is held", mode);
        check(same, said);

        /* No memory, at each place it is asked for in turn. */
        starved_wrong = 0;
        for (n = 0; n < 2000; n++) {
            fail_after = (int)n;
            status = asked_of_pretend(&picture, four, sizeof four / sizeof four[0], pictures, colours, 0, 4, -1, clicks, &made, NULL);
            fail_after = -1;
            if (status == PICLOCK_EXIT_DONE)
                break;
            starved_wrong += status != PICLOCK_EXIT_USAGE || made != 0 || held != 0;
        }
        snprintf(said, sizeof said, "terminal kind %d: with no memory at each of %lu places it says so, gives no click and holds nothing", mode, (unsigned long)n);
        check(n > 5 && n < 2000 && starved_wrong == 0 && held == 0, said);
    }
    both_allocators(NULL);
    fail_after = -1;
    piclock_pixels_free(&picture);
}

/* ---- calibrate ---------------------------------------------------------------- */

/* A machine for the search to try. A derivation takes a fixed time and so
 * much for each KiB of each pass, and above a line each KiB takes steep
 * times as much, as memory that has to be fetched back does. The clock moves
 * only while a derivation runs. Memory above another line cannot be had. */
typedef struct {
    uint64_t now, fixed, per_kib_pass, steep;
    uint32_t steep_above, refuse_above, calls, most_asked;
    int      broken;
    uint32_t broken_after;
} cal_machine;

static uint64_t cal_takes(const cal_machine *m, uint32_t memory_kib, uint32_t passes)
{
    uint64_t plain = memory_kib, dear = 0;

    if (m->steep_above && memory_kib > m->steep_above) {
        plain = m->steep_above;
        dear  = memory_kib - m->steep_above;
    }
    return m->fixed + m->per_kib_pass * passes * (plain + dear * m->steep);
}

static int cal_derive(void *ctx, const piclock_cost *cost)
{
    cal_machine *m = (cal_machine *)ctx;

    m->calls++;
    if (cost->memory_kib > m->most_asked)
        m->most_asked = cost->memory_kib;
    if (m->broken && m->calls > m->broken_after)
        return m->broken;
    if (m->refuse_above && cost->memory_kib > m->refuse_above)
        return PICLOCK_E_MEMORY;
    m->now += cal_takes(m, cost->memory_kib, cost->passes);
    return PICLOCK_OK;
}

static uint64_t cal_clock(void *ctx)
{
    return ((cal_machine *)ctx)->now;
}

static uint64_t cal_apart(uint64_t a, uint64_t b)
{
    return a > b ? a - b : b - a;
}

static void calibrate_checks(void)
{
    static const uint32_t asked_ms[7] = { 10, 25, 100, 400, 1000, 5000, 60000 };
    static const uint64_t speeds[5]   = { 1, 30, 286, 4000, 100000 };
    static const uint32_t mosts[3]    = { 0, 65536, 1048576 };
    static const uint32_t refuses[2]  = { 0, 307200 };
    const piclock_limits *limits = piclock_container_limits(), *login = piclock_password_limits();
    piclock_calibrate_ask ask;
    piclock_calibrated out, untouched;
    piclock_cost cost;
    cal_machine m;
    uint64_t target, took, nanoseconds = 0, free_kib;
    uint32_t floor_kib = 8192, ceiling, memory;
    size_t a, s, p, c, r;
    int code, wrong = 0, askings = 0, reached = 0, at_most = 0, at_memory = 0, at_least = 0, good;
    char said[240];

    memset(&ask, 0, sizeof ask);
    ask.limits = limits;
    ask.derive = cal_derive;
    ask.now    = cal_clock;
    ask.ctx    = &m;

    /* One asking, worked by hand: 2 ms and 286 ns for each KiB of each of
     * three passes. The doubling ends between 1024 MiB, which takes 901.68
     * ms, and 2048, which takes 1801.36, and the line between them puts a
     * second at 1135 MiB. */
    memset(&m, 0, sizeof m);
    m.fixed        = 2000000;
    m.per_kib_pass = 286;
    ask.milliseconds = 1000;
    ask.passes       = 3;
    ask.lanes        = 1;
    code = piclock_calibrate(&ask, &out);
    check(code == PICLOCK_OK && out.why == PICLOCK_CALIBRATED_REACHED && out.cost.memory_kib == 1135 * 1024
          && out.cost.passes == 3 && out.cost.lanes == 1 && out.nanoseconds == UINT64_C(999201920)
          && out.tries == 10 && m.calls == 10 && m.most_asked == 2048 * 1024,
          "a second is asked of a machine that takes 286 ns a KiB a pass: 1135 MiB and 3 passes, in ten tries, the largest of them 2 GiB");

    /* Every asking of many machines. */
    for (a = 0; a < 7; a++)
        for (s = 0; s < 5; s++)
            for (p = 0; p < 2; p++)
                for (c = 0; c < 3; c++)
                    for (r = 0; r < 2; r++) {
                        memset(&m, 0, sizeof m);
                        m.fixed        = 1500000;
                        m.per_kib_pass = speeds[s];
                        m.refuse_above = refuses[r];
                        ask.milliseconds = asked_ms[a];
                        ask.passes       = p ? 3 : 1;
                        ask.most_kib     = mosts[c];
                        ceiling = mosts[c] ? mosts[c] : limits->memory_max;
                        target  = (uint64_t)asked_ms[a] * 1000000;
                        memset(&out, 0, sizeof out);
                        code   = piclock_calibrate(&ask, &out);
                        memory = out.cost.memory_kib;
                        took   = cal_takes(&m, memory, ask.passes);
                        askings++;
                        good = code == PICLOCK_OK && memory % 1024 == 0 && memory >= floor_kib && memory <= ceiling
                            && m.most_asked <= ceiling && out.nanoseconds == took && out.tries == m.calls && out.tries <= 16
                            && out.cost.passes == ask.passes && out.cost.lanes == 1
                            && (!m.refuse_above || memory <= m.refuse_above);
                        switch (out.why) {
                        case PICLOCK_CALIBRATED_LEAST:
                            good = good && memory == floor_kib && took >= target && out.tries == 1;
                            at_least++;
                            break;
                        case PICLOCK_CALIBRATED_MOST:
                            good = good && memory == ceiling && took < target;
                            at_most++;
                            break;
                        case PICLOCK_CALIBRATED_MEMORY:
                            good = good && m.refuse_above && took < target && memory * 2 > m.refuse_above;
                            at_memory++;
                            break;
                        case PICLOCK_CALIBRATED_REACHED:
                            /* Within a twentieth, or within a MiB of where the time is crossed. */
                            good = good && (cal_apart(took, target) * 20 <= target
                                            || (took >= target ? cal_takes(&m, memory - 1024, ask.passes) < target
                                                               : cal_takes(&m, memory + 1024, ask.passes) >= target));
                            reached++;
                            break;
                        default:
                            good = 0;
                        }
                        if (!good)
                            wrong++;
                    }
    snprintf(said, sizeof said, "%d askings of scripted machines: each answer is a whole number of MiB inside the limits and the most, took what the machine takes, and stopped for the reason it gives (%d reached, %d at the most, %d for memory, %d at the least)",
             askings, reached, at_most, at_memory, at_least);
    check(askings == 420 && !wrong && reached > 20 && at_most > 20 && at_memory > 5 && at_least > 20, said);

    /* A machine whose memory turns dear at 300 MiB, as one that has begun to
     * push things out does: no straight line, and the search still ends on
     * the try nearest the time asked. */
    memset(&m, 0, sizeof m);
    m.fixed        = 1500000;
    m.per_kib_pass = 286;
    m.steep        = 40;
    m.steep_above  = 307200;
    ask.milliseconds = 1000;
    ask.passes       = 3;
    ask.most_kib     = 0;
    code = piclock_calibrate(&ask, &out);
    took = cal_takes(&m, out.cost.memory_kib, 3);
    check(code == PICLOCK_OK && out.why == PICLOCK_CALIBRATED_REACHED && out.tries <= 13 && out.nanoseconds == took
          && out.cost.memory_kib > 307200 && out.cost.memory_kib < 524288 && out.cost.memory_kib % 1024 == 0
          && cal_apart(took, 1000000000) * 5 <= 1000000000,
          "where memory turns dear past a line the search ends past it, in the tries it has, within a fifth of the time asked");

    /* A clock that stands still: every try takes no time, and the search
     * walks to the most it may ask and stops there. */
    memset(&m, 0, sizeof m);
    ask.most_kib = 65536;
    code = piclock_calibrate(&ask, &out);
    check(code == PICLOCK_OK && out.why == PICLOCK_CALIBRATED_MOST && out.cost.memory_kib == 65536 && out.tries == 4
          && out.nanoseconds == 0 && m.most_asked == 65536,
          "a clock that stands still walks the search to the most it may ask and no further, in four tries from 8 MiB to 64");

    /* What is refused, before any derivation. */
    memset(&m, 0, sizeof m);
    m.per_kib_pass = 286;
    memset(&untouched, 0x5A, sizeof untouched);
    out = untouched;
    ask.most_kib     = 0;
    ask.milliseconds = 1000;
    good = piclock_calibrate(NULL, &out) == PICLOCK_E_ARGUMENT && piclock_calibrate(&ask, NULL) == PICLOCK_E_ARGUMENT;
    ask.limits = NULL;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_ARGUMENT;
    ask.limits = limits;
    ask.derive = NULL;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_ARGUMENT;
    ask.derive = cal_derive;
    ask.now    = NULL;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_ARGUMENT;
    ask.now = cal_clock;
    ask.milliseconds = 9;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_ARGUMENT;
    ask.milliseconds = 60001;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_ARGUMENT;
    ask.milliseconds = 1000;
    check(good && m.calls == 0 && memcmp(&out, &untouched, sizeof out) == 0,
          "a NULL, and a time under 10 ms or over a minute, are refused, and nothing is tried or written");
    ask.passes = 0;
    good = piclock_calibrate(&ask, &out) == PICLOCK_E_COST;
    ask.passes = 65;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_COST;
    ask.passes = 3;
    ask.lanes  = 17;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_COST;
    ask.lanes = 0;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_COST;
    ask.lanes    = 1;
    ask.most_kib = 8191;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_COST;
    ask.most_kib = 0;
    check(good && m.calls == 0 && memcmp(&out, &untouched, sizeof out) == 0,
          "passes or lanes outside the limits, and a most under the least a file may ask, are a cost that cannot be had, and nothing is tried");

    /* A machine that will not give even the least, and a derivation that
     * breaks on its third try. */
    memset(&m, 0, sizeof m);
    m.per_kib_pass = 286;
    m.refuse_above = 4096;
    good = piclock_calibrate(&ask, &out) == PICLOCK_E_MEMORY && m.calls == 1;
    memset(&m, 0, sizeof m);
    m.per_kib_pass = 286;
    m.broken       = PICLOCK_E_RANDOM;
    m.broken_after = 2;
    good = good && piclock_calibrate(&ask, &out) == PICLOCK_E_RANDOM && m.calls == 3;
    check(good && memcmp(&out, &untouched, sizeof out) == 0,
          "no memory for the least is no memory, whatever else a derivation answers is passed on, and neither writes an answer");

    /* More lanes than the least memory has room for lift the least. */
    memset(&m, 0, sizeof m);
    m.per_kib_pass = 286;
    ask.limits   = login;
    ask.lanes    = 4;
    ask.most_kib = 4096;
    ask.milliseconds = 60000;
    code = piclock_calibrate(&ask, &out);
    check(code == PICLOCK_OK && out.why == PICLOCK_CALIBRATED_MOST && out.cost.memory_kib == 4096 && out.cost.lanes == 4
          && out.tries == 3 && m.most_asked == 4096,
          "for a stored password the least is 1 MiB, and with a most of 4 MiB the tries are at 1, 2 and 4");
    ask.limits = limits;
    ask.lanes  = 1;

    /* This machine: its own clock and the engine's derivation, kept small. */
    free_kib = piclock_memory_free_kib();
    printf("# calibrate: a clock here %s, and the system says %lu MiB could be had at once\n",
           piclock_calibrate_supported() ? "yes" : "no", (unsigned long)(free_kib / 1024));
    if (piclock_calibrate_supported()) {
        memset(&out, 0, sizeof out);
        code = piclock_calibrate_here(20, 1, 1, 16384, limits, &out);
        good = code == PICLOCK_OK && out.cost.memory_kib >= 8192 && out.cost.memory_kib <= 16384
            && out.cost.memory_kib % 1024 == 0 && out.cost.passes == 1 && out.cost.lanes == 1
            && out.tries >= 1 && out.tries <= 6
            && out.why >= PICLOCK_CALIBRATED_REACHED && out.why <= PICLOCK_CALIBRATED_LEAST;
        printf("# calibrate: 20 ms asked with at most 16 MiB answered %d: %lu MiB in %lu tries, for reason %d\n",
               code, (unsigned long)(out.cost.memory_kib / 1024), (unsigned long)out.tries, out.why);
        cost.memory_kib = 8192;
        cost.passes     = 1;
        cost.lanes      = 1;
        good = good && piclock_cost_takes(&cost, &nanoseconds) == PICLOCK_OK && nanoseconds > 0
            && piclock_cost_takes(NULL, &nanoseconds) == PICLOCK_E_ARGUMENT && piclock_cost_takes(&cost, NULL) == PICLOCK_E_ARGUMENT;
        printf("# calibrate: 8 MiB and 1 pass took %lu microseconds here\n", (unsigned long)(nanoseconds / 1000));
        code = piclock_calibrate_here(10, 1, 1, 2048, login, &out);
        good = good && code == PICLOCK_OK && (out.cost.memory_kib == 1024 || out.cost.memory_kib == 2048);
        check(good && (free_kib == 0 || free_kib >= 1024),
              "on this machine, with its clock and the engine's derivation: 20 ms asked with at most 16 MiB answers a whole number of MiB from 8 to 16, a cost is timed, and a password's least is 1 MiB");
    } else {
        check(piclock_calibrate_here(20, 1, 1, 16384, limits, &out) == PICLOCK_E_FILE,
              "with no clock that is fine enough, calibrate says that it cannot be done here");
    }
}

int main(void)
{
    unsigned char a[320], b[320];
    piclock_allocator hooked = { counting_malloc, realloc, free };
    size_t i;
    int code, tail;
    void *p;

    /* Before anything else. The hash, the password hash and the seal are
     * reached through this table, and until one is set the first call to any
     * of them follows a NULL. */
    check(piclock_primitives == NULL && piclock_set_primitives(NULL) == PICLOCK_E_ARGUMENT
          && piclock_primitives == NULL, "no table of primitives is refused");
    check(piclock_set_primitives(symprim_abi_table()) == PICLOCK_OK
          && piclock_primitives == symprim_abi_table(), "the table of Crypt::Symmetric::Primitives is taken");
    {
        symprim_abi earlier = *symprim_abi_table(), shorter = *symprim_abi_table();

        earlier.abi_version = SYMPRIM_ABI_VERSION - 1;
        shorter.size        = (uint32_t)sizeof(symprim_abi) - 1;
        check(piclock_set_primitives(&earlier) == PICLOCK_E_ARGUMENT
              && piclock_set_primitives(&shorter) == PICLOCK_E_ARGUMENT
              && piclock_primitives == symprim_abi_table(),
              "a table of an earlier version, and one a byte too short, are refused, and the one before stands");
    }
    /* The decoders are asked of Image::Pixels in the same way, and the
     * engine's three names for them are tried before a table is given. */
    forwards_checks();

    for (code = -1; code <= PICLOCK_E_COUNT; code++)
        check(piclock_error_message(code) != NULL
              && piclock_error_message(code)[0] != '\0', "error has a message");
    check(strcmp(piclock_error_message(PICLOCK_E_COUNT), "unknown error") == 0,
          "a code past the table is unknown");

    memset(a, 0xA5, sizeof a);
    check(piclock_random(a, sizeof a) == PICLOCK_OK, "random succeeds");
    tail = 0;
    for (i = 256; i < sizeof a; i++)
        tail += a[i] != 0xA5;
    check(tail > 32, "random fills past byte 256");
    check(piclock_random(a, 0) == PICLOCK_OK, "random of nothing succeeds");
    check(piclock_random(b, sizeof b) == PICLOCK_OK, "random again");
    check(!piclock_equal(a, b, sizeof a), "two fills differ");
    piclock_set_random(refusing_random);
    check(piclock_random(b, sizeof b) == PICLOCK_E_RANDOM, "a replaced source is used");
    piclock_set_random(NULL);
    check(piclock_random(b, sizeof b) == PICLOCK_OK, "the system source is back");

    memcpy(b, a, sizeof a);
    check(piclock_equal(a, b, sizeof a) == 1, "equal buffers are equal");
    b[0] ^= 1;
    check(piclock_equal(a, b, sizeof a) == 0, "a first byte differs");
    b[0] ^= 1;
    b[sizeof b - 1] ^= 0x80;
    check(piclock_equal(a, b, sizeof a) == 0, "a last byte differs");
    check(piclock_equal(a, b, 0) == 1, "nothing equals nothing");

    piclock_wipe(a, sizeof a);
    tail = 0;
    for (i = 0; i < sizeof a; i++)
        tail |= a[i];
    check(tail == 0, "wipe leaves zeros");
    piclock_wipe(NULL, 0);

    code = piclock_lock_memory(a, sizeof a);
    check(code == PICLOCK_OK || code == PICLOCK_E_NOLOCK, "lock answers");
    if (code == PICLOCK_OK)
        check(piclock_unlock_memory(a, sizeof a) == PICLOCK_OK, "unlock");
    printf("# memory lock: %s\n", code == PICLOCK_OK ? "yes" : "no");

    both_allocators(&hooked);
    fail_after = 1;
    p = piclock_malloc(16);
    check(p != NULL, "hooked allocator gives memory");
    piclock_free(p);
    check(piclock_malloc(16) == NULL, "hooked allocator fails when told to");
    both_allocators(NULL);
    p = piclock_malloc(16);
    check(p != NULL, "the default allocator is back");
    piclock_free(p);
    piclock_free(NULL);

    lz4_checks();
    image_checks();
    clicks_checks();
    keys_checks();
    base64_checks();
    click_text_checks();
    password_checks();
    abi_checks();
    tree_checks();
    stream_checks();
#ifdef TREE_ON_DISK
    container_checks();
    kinds_checks();
    hardening_checks();
#endif
    picker_checks();
    calibrate_checks();

    printf("1..%d\n", ran);
    return failed ? 1 : 0;
}
