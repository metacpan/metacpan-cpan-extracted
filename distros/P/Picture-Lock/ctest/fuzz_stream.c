/* fuzz_stream.c - the sealed stream, and what is behind its seal.
 *
 * A fuzzer cannot get past a tag, which is the design working: bytes that
 * were changed are refused before one of them is looked at. So an input is
 * put two ways, and its first byte chooses which and in what pieces.
 *
 * As it stands, it is a file's chunks, and must be called damaged.
 *
 * SEALED HERE, it is what the chunks would open to: the driver holds the
 * key, cuts the input into chunks and seals each as the format says, so
 * that the reader behind the seal is handed bytes nobody made. What the
 * reader gives out goes on to the reader of a tree, as it does when a
 * directory is unlocked.
 *
 * Either way a reader that has refused must go on refusing, with the same
 * answer. */
#include "fuzz.h"

#include "piclock/archive.h"
#include "piclock/keys.h"
#include "piclock/stream.h"
#include "piclock/xchacha20poly1305.h"

static const uint8_t key[PICLOCK_KEY_BYTES] = {
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32
};
static const uint8_t prefix[PICLOCK_PREFIX_BYTES] = {
    101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119
};

#define INSIDE 65536
#define TAG    16

static void nonce_of(uint8_t nonce[24], uint32_t number, int last)
{
    memcpy(nonce, prefix, sizeof prefix);
    nonce[19] = (uint8_t)number;
    nonce[20] = (uint8_t)(number >> 8);
    nonce[21] = (uint8_t)(number >> 16);
    nonce[22] = (uint8_t)(number >> 24);
    nonce[23] = (uint8_t)(last ? 1 : 0);
}

/* What is behind the seal, cut and sealed a chunk at a time. out has room
 * for a tag more for every chunk. */
static size_t sealed_here(const uint8_t *inside, size_t len, uint8_t *out)
{
    uint8_t nonce[24];
    size_t at = 0, put = 0, take;
    uint32_t number = 0;
    int last;

    do {
        take = len - at < INSIDE ? len - at : INSIDE;
        last = take < INSIDE;
        nonce_of(nonce, number++, last);
        (void)piclock_aead_seal(out + put, out + put + take, inside + at, take, NULL, 0, nonce, key);
        put += take + TAG;
        at  += take;
    } while (!last);
    return put;
}

typedef struct {
    piclock_tree_parser parser;
    int                 code;
    uint64_t            bytes;
} taker;

static int taken(void *ctx, const uint8_t *bytes, size_t len)
{
    taker *t = (taker *)ctx;

    t->bytes += len;
    if (t->code == PICLOCK_OK)
        t->code = piclock_tree_parser_feed(&t->parser, bytes, len);
    return PICLOCK_OK;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    static const piclock_tree_events none = { NULL, NULL, NULL };
    static const size_t pieces[8] = { 1, 7, 64, 1000, 4096, 65551, 65552, 200000 };
    piclock_stream_reader reader;
    taker t;
    uint8_t first = fuzz_byte(data, size, 0), one = 0, *sealed = NULL;
    const uint8_t *chunks = size ? data + 1 : data;
    size_t len = size ? size - 1 : 0, piece = pieces[(first >> 1) & 7], at, take;
    int code, after;

    fuzz_ready();
    if (first & 1) {
        sealed = (uint8_t *)malloc(len + TAG * (len / INSIDE + 1));
        if (!sealed)
            return 0;
        len    = sealed_here(chunks, len, sealed);
        chunks = sealed;
    }
    memset(&t, 0, sizeof t);
    t.code = piclock_tree_parser_begin(&t.parser, &none, NULL);
    code = piclock_stream_reader_begin(&reader, key, prefix, taken, &t);
    for (at = 0; code == PICLOCK_OK && at < len; at += take) {
        take = len - at < piece ? len - at : piece;
        code = piclock_stream_reader_feed(&reader, chunks + at, take);
    }
    if (code == PICLOCK_OK)
        code = piclock_stream_reader_end(&reader);
    if (code != PICLOCK_OK) {
        after = piclock_stream_reader_feed(&reader, &one, 1);
        if (after != code || piclock_stream_reader_end(&reader) != code)
            fuzz_broken("a reader that had refused a stream answered another way when it was asked again");
        if (code != PICLOCK_E_DAMAGED && code != PICLOCK_E_STREAM && code != PICLOCK_E_MEMORY)
            fuzz_broken("a reader refused a stream as something other than damaged or no stream");
        if (!(first & 1) && code == PICLOCK_E_STREAM)
            fuzz_broken("chunks nobody sealed were opened");
    }
    piclock_stream_reader_free(&reader);
    piclock_stream_reader_free(&reader);
    piclock_tree_parser_free(&t.parser);
    free(sealed);
    return 0;
}

#ifndef FUZZ_ENGINE

typedef struct {
    uint8_t bytes[300000];
    size_t  len;
} held_bytes;

static int held_more(void *ctx, const uint8_t *bytes, size_t len)
{
    held_bytes *held = (held_bytes *)ctx;

    if (len > sizeof held->bytes - held->len)
        return PICLOCK_E_MEMORY;
    memcpy(held->bytes + held->len, bytes, len);
    held->len += len;
    return PICLOCK_OK;
}

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    static held_bytes sealed, inside;
    static uint8_t plain[150000];
    piclock_stream_writer writer;
    uint8_t nonce[24];
    size_t lens[4] = { 0, 40, 5000, sizeof plain }, i, k, at, take;
    uint32_t number;
    int last;

    for (i = 0; i < sizeof plain; i++)
        plain[i] = (uint8_t)(i % 97 < 60 ? 'a' + i % 5 : (i * 2654435761u) >> 24);
    for (k = 0; k < 4; k++) {
        /* A stream as the engine seals it, with a byte before it that says
         * to feed it as it stands. */
        sealed.len      = 1;
        sealed.bytes[0] = (uint8_t)(k << 1);
        if (piclock_stream_writer_begin(&writer, key, prefix, held_more, &sealed) != PICLOCK_OK)
            return;
        (void)piclock_stream_writer_feed(&writer, plain, lens[k]);
        if (piclock_stream_writer_end(&writer) != PICLOCK_OK) {
            piclock_stream_writer_free(&writer);
            return;
        }
        piclock_stream_writer_free(&writer);
        emit(sealed.bytes, sealed.len);

        /* The same opened here, a chunk at a time: what is behind the seal,
         * with a byte before it that says to seal it again. */
        inside.len      = 1;
        inside.bytes[0] = (uint8_t)((k << 1) | 1);
        number = 0;
        for (at = 1; at < sealed.len; at += take + TAG) {
            take = sealed.len - at >= INSIDE + TAG ? INSIDE : sealed.len - at - TAG;
            last = take < INSIDE;
            nonce_of(nonce, number++, last);
            if (piclock_aead_open(inside.bytes + inside.len, sealed.bytes + at, take, sealed.bytes + at + take,
                                  NULL, 0, nonce, key) != PICLOCK_OK)
                return;
            inside.len += take;
        }
        emit(inside.bytes, inside.len);
    }
}

#endif
