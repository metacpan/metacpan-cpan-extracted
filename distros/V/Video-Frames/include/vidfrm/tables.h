/* tables.h - the three tables of a track that place its samples: how long
 * each is, how many a chunk holds, and where each chunk begins.
 *
 * Every count in them is a stranger's, and is held to its box and to the
 * length of the file before a sample is placed by it. */
#ifndef VIDFRM_TABLES_H
#define VIDFRM_TABLES_H

#include "vidfrm/boxes.h"

typedef struct {
    vidfrm_span stsz, stsc, chunks;
    int chunks_wide;        /* a chunk's place is 64 bits */
    uint32_t frames, one_size, runs, chunk_count;
    uint32_t longest;
} vidfrm_tables;

/* The bytes of an index that a sample takes: where it is and how long. */
#define VIDFRM_INDEX_EACH 12

/* The tables of an stbl, each held to the room its box has. */
int vidfrm_tables_found(vidfrm_span stbl, vidfrm_tables *t);

/* How long a sample is. */
uint32_t vidfrm_tables_size(const vidfrm_tables *t, uint32_t sample);

/* How many samples there are and how long the longest is, with every
 * sample at least a byte, all of them together no longer than the file,
 * and no more of them than the file is long enough to index: a file
 * cannot ask for more memory than it has bytes, for its samples or for
 * the index of them. */
int vidfrm_tables_measured(vidfrm_tables *t, uint64_t length);

/* Every sample in turn, with its place and its length: chunk by chunk,
 * each chunk holding as many samples as the run it falls in says, one
 * after another. A sample that would lie outside the file ends the walk
 * and is refused, by taking away. */
typedef void vidfrm_sample_seen(void *with, uint32_t sample, uint64_t place, uint32_t size);
int vidfrm_tables_walked(const vidfrm_tables *t, uint64_t length, vidfrm_sample_seen *seen, void *with);

/* Every sample given its place: chunk by chunk, each chunk holding as
 * many samples as the run it falls in says, one after another. A sample
 * that would lie outside the file is refused, by taking away. */
int vidfrm_tables_placed(const vidfrm_tables *t, uint64_t length, uint64_t *places, uint32_t *sizes);

#endif
