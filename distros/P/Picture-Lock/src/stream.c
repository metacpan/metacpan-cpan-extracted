#include "piclock/stream.h"

#include <string.h>

#include "piclock/piclock.h"
#include "piclock/lz4.h"
#include "piclock/wipe.h"

/* The body of a locked file: a stream cut into blocks, each block a frame,
 * the frames cut into chunks, each chunk sealed. And back. stream.h says what
 * a file holds, and the contract of Phase 11 has every rule by its name. */

#define KIND_STORED 0x53
#define KIND_PACKED 0x43
#define KIND_END    0x45
#define END_BYTES   9

enum { S_FRESH = 0, S_BEGUN, S_OPEN, S_ENDED, S_FAILED };
enum { F_KIND = 0, F_HEAD, F_STORED, F_PACKED, F_PAD, F_DONE };

/* A nonce is the prefix, the number of the chunk and one byte more. */
typedef char nonce_is_the_prefix_and_five_bytes[
    PICLOCK_PREFIX_BYTES + 5 == PICLOCK_AEAD_NONCE ? 1 : -1];

static void store16(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static void store32(uint8_t *p, uint32_t v)
{
    store16(p, v);
    store16(p + 2, v >> 16);
}

static void store64(uint8_t *p, uint64_t v)
{
    store32(p, (uint32_t)v);
    store32(p + 4, (uint32_t)(v >> 32));
}

static uint32_t load16(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8);
}

static uint64_t load64(const uint8_t *p)
{
    uint64_t v = 0;
    int i;

    for (i = 7; i >= 0; i--)
        v = (v << 8) | p[i];
    return v;
}

uint64_t piclock_padme(uint64_t length)
{
    unsigned top = 0, bits = 0;
    uint64_t v, mask;

    if (length < 2 || length >> 62)
        return length;
    for (v = length; v >>= 1;)
        top++;
    for (v = top; v; v >>= 1)
        bits++;
    mask = (UINT64_C(1) << (top - bits)) - 1;
    return (length + mask) & ~mask;
}

uint64_t piclock_stream_sealed_length(uint64_t inside)
{
    return inside + PICLOCK_AEAD_TAG * (inside / PICLOCK_CHUNK_BYTES + 1);
}

static void nonce_of(uint8_t nonce[PICLOCK_AEAD_NONCE], const uint8_t *prefix,
                     uint64_t number, int last)
{
    memcpy(nonce, prefix, PICLOCK_PREFIX_BYTES);
    store32(nonce + PICLOCK_PREFIX_BYTES, (uint32_t)number);
    nonce[PICLOCK_AEAD_NONCE - 1] = last ? 1 : 0;
}

/* ---- sealing --------------------------------------------------------------- */

static int writer_failed(piclock_stream_writer *w, int code)
{
    w->stage = S_FAILED;
    w->code  = code;
    return code;
}

/* The chunk that is waiting is sealed where it lies and sent, its tag after
 * it. A chunk that is full cannot take the last number there is: the last
 * chunk, which always follows, would have none. */
static int chunk_out(piclock_stream_writer *w, int last)
{
    uint8_t nonce[PICLOCK_AEAD_NONCE];
    int code;

    if (!last && w->number == PICLOCK_CHUNK_TOP)
        return PICLOCK_E_ARGUMENT;
    nonce_of(nonce, w->prefix, w->number, last);
    code = piclock_aead_seal(w->chunk, w->chunk + w->chunk_len, w->chunk, w->chunk_len,
                             NULL, 0, nonce, w->key);
    /* What the seal worked with, a key made from this one among it, was on
     * the stack below here, and nothing of this function's own was: the key
     * is in the writer and is handed over by where it is. Once a chunk, so
     * it costs a file nothing. */
    piclock_wipe_stack();
    if (code == PICLOCK_OK)
        code = w->sink(w->ctx, w->chunk, w->chunk_len + PICLOCK_AEAD_TAG);
    w->number++;
    w->chunk_len = 0;
    return code;
}

/* Bytes of the stream inside, into the chunk that is waiting, which is
 * sealed and sent each time it fills. No bytes given means zeros. */
static int put(piclock_stream_writer *w, const uint8_t *bytes, uint64_t len)
{
    size_t room, take;
    int code;

    while (len) {
        room = PICLOCK_CHUNK_BYTES - w->chunk_len;
        take = len < room ? (size_t)len : room;
        if (bytes) {
            memcpy(w->chunk + w->chunk_len, bytes, take);
            bytes += take;
        } else {
            memset(w->chunk + w->chunk_len, 0, take);
        }
        w->chunk_len += take;
        len -= take;
        if (w->chunk_len == PICLOCK_CHUNK_BYTES) {
            code = chunk_out(w, 0);
            if (code != PICLOCK_OK)
                return code;
        }
    }
    return PICLOCK_OK;
}

/* The block that is waiting becomes a frame. It is a 'C' when its LZ4 block
 * is at least 3 bytes shorter than it is, which is when that frame is the
 * shorter of the two, and otherwise the block goes as it is. */
static int block_out(piclock_stream_writer *w)
{
    uint8_t head[5];
    size_t raw = w->block_len, stored = 0;
    int code;

    if (raw > 3)
        stored = piclock_lz4_compress(w->block, raw, w->packed, raw - 3);
    store16(head + 1, (uint32_t)(raw - 1));
    if (stored) {
        head[0] = KIND_PACKED;
        store16(head + 3, (uint32_t)(stored - 1));
        code = put(w, head, 5);
        if (code == PICLOCK_OK)
            code = put(w, w->packed, stored);
        w->framed += 5 + stored;
    } else {
        head[0] = KIND_STORED;
        code = put(w, head, 3);
        if (code == PICLOCK_OK)
            code = put(w, w->block, raw);
        w->framed += 3 + raw;
    }
    w->block_len = 0;
    return code;
}

int piclock_stream_writer_begin(piclock_stream_writer *w,
                                const uint8_t key[PICLOCK_KEY_BYTES],
                                const uint8_t prefix[PICLOCK_PREFIX_BYTES],
                                piclock_stream_sink sink, void *ctx)
{
    if (!w || !key || !prefix || !sink)
        return PICLOCK_E_ARGUMENT;
    memset(w, 0, sizeof *w);
    w->block  = (uint8_t *)piclock_malloc(PICLOCK_BLOCK_BYTES);
    w->packed = (uint8_t *)piclock_malloc(PICLOCK_BLOCK_BYTES);
    w->chunk  = (uint8_t *)piclock_malloc(PICLOCK_CHUNK_SEALED);
    if (!w->block || !w->packed || !w->chunk) {
        piclock_stream_writer_free(w);
        return PICLOCK_E_MEMORY;
    }
    memcpy(w->key, key, PICLOCK_KEY_BYTES);
    memcpy(w->prefix, prefix, PICLOCK_PREFIX_BYTES);
    w->sink  = sink;
    w->ctx   = ctx;
    w->stage = S_BEGUN;
    return PICLOCK_OK;
}

void piclock_stream_writer_start_at(piclock_stream_writer *w, uint32_t first)
{
    if (w && w->stage == S_BEGUN)
        w->number = first;
}

int piclock_stream_writer_feed(piclock_stream_writer *w, const uint8_t *bytes, size_t len)
{
    size_t room, take;
    int code;

    if (!w || (len && !bytes))
        return PICLOCK_E_ARGUMENT;
    if (w->stage == S_FAILED)
        return w->code;
    if (w->stage != S_BEGUN && w->stage != S_OPEN)
        return PICLOCK_E_ARGUMENT;
    w->stage = S_OPEN;
    while (len) {
        room = PICLOCK_BLOCK_BYTES - w->block_len;
        take = len < room ? len : room;
        memcpy(w->block + w->block_len, bytes, take);
        w->block_len += take;
        bytes += take;
        len -= take;
        if (w->block_len == PICLOCK_BLOCK_BYTES) {
            code = block_out(w);
            if (code != PICLOCK_OK)
                return writer_failed(w, code);
        }
    }
    return PICLOCK_OK;
}

int piclock_stream_writer_end(piclock_stream_writer *w)
{
    uint8_t head[END_BYTES];
    uint64_t length, pad;
    int code = PICLOCK_OK;

    if (!w)
        return PICLOCK_E_ARGUMENT;
    if (w->stage == S_FAILED)
        return w->code;
    if (w->stage != S_BEGUN && w->stage != S_OPEN)
        return PICLOCK_E_ARGUMENT;
    if (w->block_len)
        code = block_out(w);
    if (code == PICLOCK_OK) {
        length  = w->framed + END_BYTES;
        pad     = piclock_padme(length) - length;
        head[0] = KIND_END;
        store64(head + 1, pad);
        code = put(w, head, sizeof head);
        if (code == PICLOCK_OK)
            code = put(w, NULL, pad);
    }
    /* What is left, which may be nothing, is the last chunk. */
    if (code == PICLOCK_OK)
        code = chunk_out(w, 1);
    if (code != PICLOCK_OK)
        return writer_failed(w, code);
    w->stage = S_ENDED;
    return PICLOCK_OK;
}

void piclock_stream_writer_free(piclock_stream_writer *w)
{
    if (!w)
        return;
    if (w->block) {
        piclock_wipe(w->block, PICLOCK_BLOCK_BYTES);
        piclock_free(w->block);
    }
    if (w->packed) {
        piclock_wipe(w->packed, PICLOCK_BLOCK_BYTES);
        piclock_free(w->packed);
    }
    if (w->chunk) {
        piclock_wipe(w->chunk, PICLOCK_CHUNK_SEALED);
        piclock_free(w->chunk);
    }
    piclock_wipe(w, sizeof *w);
}

/* ---- opening --------------------------------------------------------------- */

static int reader_failed(piclock_stream_reader *r, int code)
{
    r->stage = S_FAILED;
    r->code  = code;
    return code;
}

/* Bytes of a chunk that has proved sound, read as frames. The rules are
 * named as the contract names them. */
static int inside(piclock_stream_reader *r, const uint8_t *bytes, size_t len)
{
    uint64_t length;
    size_t take, i;
    int code;

    while (len) {
        switch (r->state) {
        case F_KIND:
            r->kind = *bytes;
            if (r->kind == KIND_STORED)
                r->head_need = 2;
            else if (r->kind == KIND_PACKED)
                r->head_need = 4;
            else if (r->kind == KIND_END)
                r->head_need = 8;
            else
                return PICLOCK_E_STREAM;                                /* T1 */
            if (r->kind != KIND_END) {
                if (r->last_block)
                    return PICLOCK_E_STREAM;                            /* T4 */
                r->framed++;
            }
            bytes++;
            len--;
            r->head_len = 0;
            r->state    = F_HEAD;
            break;

        case F_HEAD:
            take = r->head_need - r->head_len < len ? r->head_need - r->head_len : len;
            memcpy(r->head + r->head_len, bytes, take);
            r->head_len += take;
            bytes += take;
            len -= take;
            if (r->head_len < r->head_need)
                break;
            if (r->kind == KIND_END) {
                r->pad = load64(r->head);
                length = r->framed + END_BYTES;
                if (r->pad != piclock_padme(length) - length)
                    return PICLOCK_E_STREAM;                            /* T5 */
                r->state = r->pad ? F_PAD : F_DONE;
                break;
            }
            r->framed    += r->head_need;
            r->raw_len    = load16(r->head) + 1;
            r->last_block = r->raw_len < PICLOCK_BLOCK_BYTES;
            r->got        = 0;
            if (r->kind == KIND_STORED) {
                r->state = F_STORED;
                break;
            }
            r->stored_len = load16(r->head + 2) + 1;
            if (r->stored_len >= r->raw_len)
                return PICLOCK_E_STREAM;                                /* T2 */
            r->state = F_PACKED;
            break;

        case F_STORED:
            take = r->raw_len - r->got < len ? r->raw_len - r->got : len;
            code = r->sink(r->ctx, bytes, take);
            if (code != PICLOCK_OK)
                return code;
            r->got    += take;
            r->framed += take;
            bytes += take;
            len -= take;
            if (r->got == r->raw_len)
                r->state = F_KIND;
            break;

        case F_PACKED:
            take = r->stored_len - r->got < len ? r->stored_len - r->got : len;
            memcpy(r->held + r->got, bytes, take);
            r->got    += take;
            r->framed += take;
            bytes += take;
            len -= take;
            if (r->got < r->stored_len)
                break;
            if (piclock_lz4_decompress(r->held, r->stored_len, r->raw, r->raw_len) != PICLOCK_OK)
                return PICLOCK_E_STREAM;                                /* T3 */
            code = r->sink(r->ctx, r->raw, r->raw_len);
            if (code != PICLOCK_OK)
                return code;
            r->state = F_KIND;
            break;

        case F_PAD:
            take = r->pad < len ? (size_t)r->pad : len;
            for (i = 0; i < take; i++)
                if (bytes[i])
                    return PICLOCK_E_STREAM;                            /* T6 */
            r->pad -= take;
            bytes += take;
            len -= take;
            if (!r->pad)
                r->state = F_DONE;
            break;

        default:
            return PICLOCK_E_STREAM;                                    /* T7 */
        }
    }
    return PICLOCK_OK;
}

/* The chunk that has come is authenticated where it lies, and only then
 * read. Its length said whether it is the last. */
static int chunk_in(piclock_stream_reader *r, int last)
{
    uint8_t nonce[PICLOCK_AEAD_NONCE];
    size_t len;
    int opened;

    if (r->sealed_len < PICLOCK_AEAD_TAG)
        return PICLOCK_E_DAMAGED;                                       /* D1 */
    if (!last && r->number == PICLOCK_CHUNK_TOP)
        return PICLOCK_E_DAMAGED;                                       /* D3 */
    len = r->sealed_len - PICLOCK_AEAD_TAG;
    nonce_of(nonce, r->prefix, r->number, last);
    opened = piclock_aead_open(r->sealed, r->sealed, len, r->sealed + len, NULL, 0, nonce, r->key);
    /* As where a chunk is sealed: what the seal left below here is wiped,
     * whether the tag matched or not. */
    piclock_wipe_stack();
    if (opened != PICLOCK_OK)
        return PICLOCK_E_DAMAGED;                                       /* D2 */
    return inside(r, r->sealed, len);
}

int piclock_stream_reader_begin(piclock_stream_reader *r,
                                const uint8_t key[PICLOCK_KEY_BYTES],
                                const uint8_t prefix[PICLOCK_PREFIX_BYTES],
                                piclock_stream_sink sink, void *ctx)
{
    if (!r || !key || !prefix || !sink)
        return PICLOCK_E_ARGUMENT;
    memset(r, 0, sizeof *r);
    r->sealed = (uint8_t *)piclock_malloc(PICLOCK_CHUNK_SEALED);
    r->held   = (uint8_t *)piclock_malloc(PICLOCK_BLOCK_BYTES);
    r->raw    = (uint8_t *)piclock_malloc(PICLOCK_BLOCK_BYTES);
    if (!r->sealed || !r->held || !r->raw) {
        piclock_stream_reader_free(r);
        return PICLOCK_E_MEMORY;
    }
    memcpy(r->key, key, PICLOCK_KEY_BYTES);
    memcpy(r->prefix, prefix, PICLOCK_PREFIX_BYTES);
    r->sink  = sink;
    r->ctx   = ctx;
    r->stage = S_BEGUN;
    return PICLOCK_OK;
}

void piclock_stream_reader_start_at(piclock_stream_reader *r, uint32_t first)
{
    if (r && r->stage == S_BEGUN)
        r->number = first;
}

int piclock_stream_reader_feed(piclock_stream_reader *r, const uint8_t *bytes, size_t len)
{
    size_t room, take;
    int code;

    if (!r || (len && !bytes))
        return PICLOCK_E_ARGUMENT;
    if (r->stage == S_FAILED)
        return r->code;
    if (r->stage != S_BEGUN && r->stage != S_OPEN)
        return PICLOCK_E_ARGUMENT;
    r->stage = S_OPEN;
    while (len) {
        room = PICLOCK_CHUNK_SEALED - r->sealed_len;
        take = len < room ? len : room;
        memcpy(r->sealed + r->sealed_len, bytes, take);
        r->sealed_len += take;
        bytes += take;
        len -= take;
        /* A chunk that is full is not the last. */
        if (r->sealed_len == PICLOCK_CHUNK_SEALED) {
            code = chunk_in(r, 0);
            if (code != PICLOCK_OK)
                return reader_failed(r, code);
            r->number++;
            r->sealed_len = 0;
        }
    }
    return PICLOCK_OK;
}

int piclock_stream_reader_end(piclock_stream_reader *r)
{
    int code;

    if (!r)
        return PICLOCK_E_ARGUMENT;
    if (r->stage == S_FAILED)
        return r->code;
    if (r->stage != S_BEGUN && r->stage != S_OPEN)
        return PICLOCK_E_ARGUMENT;
    /* What is left is the last chunk, and the stream ends with it. */
    code = chunk_in(r, 1);
    if (code == PICLOCK_OK && r->state != F_DONE)
        code = PICLOCK_E_STREAM;                                        /* T8 */
    if (code != PICLOCK_OK)
        return reader_failed(r, code);
    r->stage = S_ENDED;
    return PICLOCK_OK;
}

uint64_t piclock_stream_reader_chunk(const piclock_stream_reader *r)
{
    return r ? r->number : 0;
}

void piclock_stream_reader_free(piclock_stream_reader *r)
{
    if (!r)
        return;
    if (r->sealed) {
        piclock_wipe(r->sealed, PICLOCK_CHUNK_SEALED);
        piclock_free(r->sealed);
    }
    if (r->held) {
        piclock_wipe(r->held, PICLOCK_BLOCK_BYTES);
        piclock_free(r->held);
    }
    if (r->raw) {
        piclock_wipe(r->raw, PICLOCK_BLOCK_BYTES);
        piclock_free(r->raw);
    }
    piclock_wipe(r, sizeof *r);
}
