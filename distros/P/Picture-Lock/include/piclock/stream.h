/* stream.h - the body of a locked file: any stream of bytes sealed in chunks
 * as it comes, and opened again as it is read.
 *
 * A file is its header and then chunks. A chunk is 65536 sealed bytes and a
 * 16 byte tag, and the last chunk is the one that holds fewer, which may be
 * none. Chunk i is sealed with XChaCha20-Poly1305 under the stream key, with
 * no associated data and the nonce
 *
 *     prefix (19 bytes, from the header) || i in 4 bytes || 01 for the last
 *                                                          chunk, 00 otherwise
 *
 * so a chunk moved, repeated or removed has the wrong number, and a file cut
 * short ends on a chunk that was not sealed as the last.
 *
 * What the chunks hold, put end to end, is frames and then an end:
 *
 *     'S'  the length of a block less one (2), the block
 *     'C'  the length of a block less one (2), of its LZ4 block less one (2),
 *          the LZ4 block, which is shorter than the block
 *     'E'  how much padding (8), and that many zero bytes
 *
 * Every block but the last is 65536 bytes. The cuts between chunks take no
 * notice of frames, so the length of a chunk says nothing of how well
 * anything compressed, and the padding leaves the length of the whole with
 * few significant bits (piclock_padme).
 *
 * ONE KEY AND ONE PREFIX SEAL ONE STREAM, ONCE. Nothing here draws either:
 * they come from a header made for this stream and no other. */
#ifndef PICLOCK_STREAM_H
#define PICLOCK_STREAM_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/keys.h"
#include "piclock/xchacha20poly1305.h"

#define PICLOCK_BLOCK_BYTES  65536
#define PICLOCK_CHUNK_BYTES  65536
#define PICLOCK_CHUNK_SEALED (PICLOCK_CHUNK_BYTES + PICLOCK_AEAD_TAG)
#define PICLOCK_CHUNK_TOP    UINT32_C(0xFFFFFFFF)

/* Where bytes go. PICLOCK_OK, or any other code, which ends the work and is
 * handed back to whoever called. */
typedef int (*piclock_stream_sink)(void *ctx, const uint8_t *bytes, size_t len);

/* A length rounded up so that it says little: to a multiple of 2 to the
 * power E - S, where 2 to the E is the highest bit set in the length and S
 * is the number of bits it takes to write E. Never more than 12 percent
 * over, and less as lengths grow. A length under 2, or one of 2 to the 62 or
 * more, is given back as it is. */
uint64_t piclock_padme(uint64_t length);

/* How long the chunks are for a stream inside of this many bytes, tags and
 * all: the length itself and 16 for every chunk. */
uint64_t piclock_stream_sealed_length(uint64_t inside);

/* Seals a stream. begin, then the stream in pieces of any size, then end,
 * which writes the padding and the last chunk. Sealed bytes go to sink a
 * chunk at a time.
 *
 * PICLOCK_E_MEMORY from begin when its memory cannot be had.
 * PICLOCK_E_ARGUMENT for a NULL, for a call out of turn, and for a stream
 * that would need a chunk numbered past PICLOCK_CHUNK_TOP. Whatever sink
 * answers is passed on. After any failure every call answers as that one
 * did, and what was written is no stream.
 *
 * It holds under 200 KiB whatever the stream. free wipes all of it and may
 * be called at any time, more than once. */
typedef struct {
    uint8_t             key[PICLOCK_KEY_BYTES];
    uint8_t             prefix[PICLOCK_PREFIX_BYTES];
    piclock_stream_sink sink;
    void               *ctx;
    uint8_t            *block;
    uint8_t            *packed;
    uint8_t            *chunk;
    size_t              block_len, chunk_len;
    uint64_t            number;
    uint64_t            framed;
    int                 stage, code;
} piclock_stream_writer;

int  piclock_stream_writer_begin(piclock_stream_writer *w,
                                 const uint8_t key[PICLOCK_KEY_BYTES],
                                 const uint8_t prefix[PICLOCK_PREFIX_BYTES],
                                 piclock_stream_sink sink, void *ctx);
int  piclock_stream_writer_feed(piclock_stream_writer *w, const uint8_t *bytes, size_t len);
int  piclock_stream_writer_end(piclock_stream_writer *w);
void piclock_stream_writer_free(piclock_stream_writer *w);

/* Opens a stream. begin, then the bytes of the file after its header in
 * pieces of any size, then end when there are no more. The stream that was
 * sealed goes to sink as each chunk proves sound: a block that was kept as
 * it was in the pieces it comes in, a block that was compressed whole.
 *
 * A chunk is authenticated before one byte of it is looked at, and nothing
 * from a chunk whose tag does not match is read, decompressed or handed on.
 *
 * PICLOCK_E_DAMAGED for a chunk whose tag does not match for its place and
 * its length, for a last chunk too short to hold a tag (a file that ends
 * where a full chunk ends has none), and for a full chunk where only a last
 * one can be. PICLOCK_E_STREAM for chunks that are sealed rightly and do not
 * hold a stream as above. Whatever sink answers is passed on. After any
 * failure every call answers as that one did.
 *
 * WHAT WAS HANDED TO sink BEFORE A FAILURE STAYS HANDED ON. Only end
 * answering PICLOCK_OK says the stream was whole, so whoever takes the bytes
 * keeps them apart from anything that matters until then.
 *
 * It holds under 200 KiB whatever the stream. free wipes all of it and may
 * be called at any time, more than once. */
typedef struct {
    uint8_t             key[PICLOCK_KEY_BYTES];
    uint8_t             prefix[PICLOCK_PREFIX_BYTES];
    piclock_stream_sink sink;
    void               *ctx;
    uint8_t            *sealed;
    uint8_t            *held;
    uint8_t            *raw;
    size_t              sealed_len;
    uint64_t            number;
    uint64_t            framed;
    uint64_t            pad;
    uint8_t             head[8];
    size_t              head_len, head_need;
    size_t              raw_len, stored_len, got;
    int                 kind, last_block, state;
    int                 stage, code;
} piclock_stream_reader;

int  piclock_stream_reader_begin(piclock_stream_reader *r,
                                 const uint8_t key[PICLOCK_KEY_BYTES],
                                 const uint8_t prefix[PICLOCK_PREFIX_BYTES],
                                 piclock_stream_sink sink, void *ctx);
int  piclock_stream_reader_feed(piclock_stream_reader *r, const uint8_t *bytes, size_t len);
int  piclock_stream_reader_end(piclock_stream_reader *r);
void piclock_stream_reader_free(piclock_stream_reader *r);

/* The number of the chunk a reader stopped at: the one it refused, or the
 * last chunk when the stream was whole. */
uint64_t piclock_stream_reader_chunk(const piclock_stream_reader *r);

/* FOR TESTS, and never to be reached from a public door: the number the
 * first chunk is given, which is 0 for every stream there is. It lets a test
 * stand at the last numbers without sealing 256 TiB to get there. To be
 * called after begin and before anything else, and ignored otherwise. */
void piclock_stream_writer_start_at(piclock_stream_writer *w, uint32_t first);
void piclock_stream_reader_start_at(piclock_stream_reader *r, uint32_t first);

#endif
