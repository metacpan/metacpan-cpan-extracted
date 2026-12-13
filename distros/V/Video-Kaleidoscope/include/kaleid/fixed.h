/* fixed.h - sine, square root, multiply and divide in whole numbers.
 *
 * A turn is 2 to the 32nd. A sine is 2.30 fixed point: 2 to the 30th is 1.
 * A length is 16.16 fixed point: 65,536 is 1. */
#ifndef KALEID_FIXED_H
#define KALEID_FIXED_H

#include "kaleid/kaleid.h"

#define KALEID_ONE      65536
#define KALEID_SINE_ONE (1 << 30)

/* From a table of 1,025 values across a quarter turn. A sine between two
 * of them is on the straight line between, rounded half up. */
int32_t  kaleid_sin(uint32_t turn);
int32_t  kaleid_cos(uint32_t turn);
/* 16.16 times 16.16, and 16.16 over 16.16, each rounded half up and held
 * to what 32 bits hold. A division by nought is nought. */
int32_t  kaleid_mul(int32_t a, int32_t b);
int32_t  kaleid_div(int32_t a, int32_t b);
/* A 16.16 number times a sine, rounded half up. */
int32_t  kaleid_by_sine(int32_t a, int32_t sine);
/* The square root, rounded down. */
uint32_t kaleid_root(uint64_t n);
/* How far through the loop frame `frame` of `frames` is: the frame times a
 * turn over the count, rounded down. */
uint32_t kaleid_phase(uint32_t frame, uint32_t frames);
/* 2 to the power of a part of one, where the part is of 65,536: from 2 to
 * the 30th for no part to 2 to the 31st for all of it. From a table of
 * 1,025 values, and on the straight line between two of them, rounded
 * half up. */
uint32_t kaleid_power(uint32_t part);
/* One value of the sine table, for the tests. */
int32_t  kaleid_sine_table(unsigned index);

#endif
