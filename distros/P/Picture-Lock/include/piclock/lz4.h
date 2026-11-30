/* lz4.h - the LZ4 block format, one block a call. No frame, no dictionary,
 * no checksum: what frames a block is the caller's.
 *
 * A pointer may be NULL where its length is 0. */
#ifndef PICLOCK_LZ4_H
#define PICLOCK_LZ4_H

#include <stddef.h>
#include <stdint.h>

/* The longest input one block holds, as the reference has it. */
#define PICLOCK_LZ4_MAX_INPUT 0x7E000000

/* The most bytes the block for len input bytes can take: len + len / 255 +
 * 16. 0 when len is over PICLOCK_LZ4_MAX_INPUT. */
size_t piclock_lz4_bound(size_t len);

/* Writes one block to out and returns its length, which is at least 1.
 * Returns 0 when the block needs more than cap bytes or len is over the
 * maximum. A cap of piclock_lz4_bound(len) is always enough. The block is the
 * same whatever cap is: a smaller cap only makes the call fail. in and out
 * must not overlap. After a failure out may hold part of a block.
 *
 * It keeps a table of 16384 bytes on the stack while it runs, about 17 KB
 * of stack in all, and wipes the table before it returns either way. */
size_t piclock_lz4_compress(const uint8_t *in, size_t len, uint8_t *out, size_t cap);

/* 0 when no block of len bytes can decode to out_len bytes: it is empty,
 * out_len is past the longest input, the block is longer than the bound for
 * out_len, or out_len is 255 times len or more. 1 otherwise, which says only
 * that the pair has not been ruled out: it is a first sieve and not a proof.
 * It never says 0 of a block that decodes. The test to make before
 * allocating out_len bytes on the word of a length that came from somewhere
 * else. */
int piclock_lz4_plausible(size_t len, size_t out_len);

/* PICLOCK_OK when the len bytes at in are one whole block that decodes to
 * exactly out_len bytes, PICLOCK_E_DAMAGED for anything else. Whatever the
 * bytes are it reads nothing outside in and writes nothing outside out.
 *
 * It holds a block to the format's own rules for how one ends. A block is
 * refused when a match has offset 0 or reaches back before the start, when a
 * match starts less than 12 bytes before the end of the output or stops less
 * than 5 before it, and when the block ends anywhere but after the literals
 * of its last sequence. The spare half of that last token is ignored, as the
 * format says a decoder does. Nothing at all is the one byte 0 and no other
 * block.
 *
 * The reference decoder, handed a buffer of exactly out_len bytes, gives the
 * same answer with three exceptions, each a block it takes and this one
 * refuses: an offset of 0, some matches that stop less than 5 bytes before
 * the end, which its quickest path does not check, and an out_len past
 * PICLOCK_LZ4_MAX_INPUT. The format lets a decoder refuse the first two.
 * Every block this one accepts, that one accepts too, and decodes to the
 * same bytes.
 *
 * in and out must not overlap. After a failure out may hold part of a
 * decode. */
int piclock_lz4_decompress(const uint8_t *in, size_t len, uint8_t *out, size_t out_len);

#endif
