/* random.h - a seeded generator, with a stream of its own for each use.
 *
 * A stream's first number is FNV-1a of 64 bits over the bytes of its name,
 * one zero byte, and the bytes of the seed. SplitMix64 from that number
 * gives the four words of a xoshiro256** generator. A draw added to one
 * stream moves no other. */
#ifndef KALEID_RANDOM_H
#define KALEID_RANDOM_H

#include "kaleid/kaleid.h"

typedef struct { uint64_t word[4]; } kaleid_stream;

void     kaleid_stream_begin(kaleid_stream *s, const char *name, const uint8_t *seed, size_t len);
uint64_t kaleid_stream_next(kaleid_stream *s);
/* A number below n: 64 bits drawn and kept when under the largest multiple
 * of n that 64 bits hold, and drawn again otherwise. What is left when the
 * kept number is divided by n. 0 for an n of 0. */
uint32_t kaleid_stream_below(kaleid_stream *s, uint32_t n);
/* A number from low to high, both among them. */
int32_t  kaleid_stream_between(kaleid_stream *s, int32_t low, int32_t high);

/* The parts, for the tests: the hash, one step of SplitMix64, and whether
 * 64 bits are kept for a number below n. */
uint64_t kaleid_fnv1a(uint64_t so_far, const uint8_t *bytes, size_t len);
#define KALEID_FNV_BEGIN UINT64_C(0xcbf29ce484222325)
uint64_t kaleid_splitmix(uint64_t *state);
void     kaleid_stream_seeded(kaleid_stream *s, uint64_t first);
int      kaleid_below_kept(uint64_t drawn, uint32_t n);

#endif
