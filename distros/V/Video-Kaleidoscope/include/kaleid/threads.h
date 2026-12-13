/* threads.h - the rows of a frame shared among threads.
 *
 * A row of a frame is worked out from its place alone and writes nothing
 * but its own bytes, so rows may be done in any order and by any number
 * of threads at once, and the frame is the same. Where a system has no
 * threads, or one cannot be started, the caller's own thread does the
 * rows that are left. */
#ifndef KALEID_THREADS_H
#define KALEID_THREADS_H

#include "kaleid/kaleid.h"

#define KALEID_THREADS_MOST   64
/* The most that are used where it is not said how many. */
#define KALEID_THREADS_UNSAID 16

/* Rows from one up to another, done. KALEID_OK, or why they could not be. */
typedef int (*kaleid_rows)(void *with, uint32_t from, uint32_t to);

/* How many threads this machine runs at once: 1 where that is not known. */
unsigned kaleid_threads_here(void);
/* Every row done, on so many threads, of which the caller's is one. Rows
 * are handed out a few at a time until none is left. The answer is
 * KALEID_OK, or what the lowest rows that could not be done answered:
 * every row is still tried, so that answer is the same however many
 * threads there are. */
int kaleid_rows_shared(unsigned threads, uint32_t rows, kaleid_rows work, void *with);
/* For the tests: no thread is started once so many have been by one
 * sharing, and how many the last sharing started. */
void kaleid_threads_refused(unsigned after);
unsigned kaleid_threads_started(void);

#endif
