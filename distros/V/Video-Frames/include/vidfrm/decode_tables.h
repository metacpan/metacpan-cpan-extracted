/* Written by tools/standard-tables.pl from the text of ITU-T H.264
 * (08/2021), once every row of it had been held to that text. Do not edit.
 *
 * The decoder's tables of codes, in the shape a reader uses: each table is
 * its codes in the order of their length, and each code is its length, its
 * bits and what it stands for. A table ends at a length of 0. */
#ifndef VIDFRM_DECODE_TABLES_H
#define VIDFRM_DECODE_TABLES_H

typedef struct {
    uint8_t length;
    uint16_t bits;
    uint8_t value;
} vidfrm_code;

/* coeff_token, the table of nC 0 and 1. A value is four times the count
 * of levels, plus the count of trailing ones. */
static const vidfrm_code vidfrm_token_0[] = {
    {  1, 0x0001,  0 }, {  2, 0x0001,  5 }, {  3, 0x0001, 10 }, {  5, 0x0003, 15 }, {  6, 0x0003, 19 },
    {  6, 0x0004,  9 }, {  6, 0x0005,  4 }, {  7, 0x0004, 23 }, {  7, 0x0005, 14 }, {  8, 0x0004, 27 },
    {  8, 0x0005, 18 }, {  8, 0x0006, 13 }, {  8, 0x0007,  8 }, {  9, 0x0004, 31 }, {  9, 0x0005, 22 },
    {  9, 0x0006, 17 }, {  9, 0x0007, 12 }, { 10, 0x0004, 35 }, { 10, 0x0005, 26 }, { 10, 0x0006, 21 },
    { 10, 0x0007, 16 }, { 11, 0x0004, 39 }, { 11, 0x0005, 30 }, { 11, 0x0006, 25 }, { 11, 0x0007, 20 },
    { 13, 0x0008, 32 }, { 13, 0x0009, 38 }, { 13, 0x000a, 33 }, { 13, 0x000b, 28 }, { 13, 0x000c, 43 },
    { 13, 0x000d, 34 }, { 13, 0x000e, 29 }, { 13, 0x000f, 24 }, { 14, 0x0008, 51 }, { 14, 0x0009, 46 },
    { 14, 0x000a, 41 }, { 14, 0x000b, 40 }, { 14, 0x000c, 47 }, { 14, 0x000d, 42 }, { 14, 0x000e, 37 },
    { 14, 0x000f, 36 }, { 15, 0x0001, 53 }, { 15, 0x0008, 59 }, { 15, 0x0009, 54 }, { 15, 0x000a, 49 },
    { 15, 0x000b, 48 }, { 15, 0x000c, 55 }, { 15, 0x000d, 50 }, { 15, 0x000e, 45 }, { 15, 0x000f, 44 },
    { 16, 0x0004, 64 }, { 16, 0x0005, 66 }, { 16, 0x0006, 65 }, { 16, 0x0007, 60 }, { 16, 0x0008, 67 },
    { 16, 0x0009, 62 }, { 16, 0x000a, 61 }, { 16, 0x000b, 56 }, { 16, 0x000c, 63 }, { 16, 0x000d, 58 },
    { 16, 0x000e, 57 }, { 16, 0x000f, 52 },
    {  0, 0x0000,  0 }
};

/* coeff_token, the table of nC 2 and 3. A value is four times the count
 * of levels, plus the count of trailing ones. */
static const vidfrm_code vidfrm_token_1[] = {
    {  2, 0x0002,  5 }, {  2, 0x0003,  0 }, {  3, 0x0003, 10 }, {  4, 0x0004, 19 }, {  4, 0x0005, 15 },
    {  5, 0x0006, 23 }, {  5, 0x0007,  9 }, {  6, 0x0004, 31 }, {  6, 0x0005, 18 }, {  6, 0x0006, 17 },
    {  6, 0x0007,  8 }, {  6, 0x0008, 27 }, {  6, 0x0009, 14 }, {  6, 0x000a, 13 }, {  6, 0x000b,  4 },
    {  7, 0x0004, 35 }, {  7, 0x0005, 22 }, {  7, 0x0006, 21 }, {  7, 0x0007, 12 }, {  8, 0x0004, 20 },
    {  8, 0x0005, 26 }, {  8, 0x0006, 25 }, {  8, 0x0007, 16 }, {  9, 0x0004, 39 }, {  9, 0x0005, 30 },
    {  9, 0x0006, 29 }, {  9, 0x0007, 24 }, { 11, 0x0008, 47 }, { 11, 0x0009, 38 }, { 11, 0x000a, 37 },
    { 11, 0x000b, 32 }, { 11, 0x000c, 43 }, { 11, 0x000d, 34 }, { 11, 0x000e, 33 }, { 11, 0x000f, 28 },
    { 12, 0x0008, 44 }, { 12, 0x0009, 46 }, { 12, 0x000a, 45 }, { 12, 0x000b, 40 }, { 12, 0x000c, 51 },
    { 12, 0x000d, 42 }, { 12, 0x000e, 41 }, { 12, 0x000f, 36 }, { 13, 0x0001, 63 }, { 13, 0x0006, 58 },
    { 13, 0x0007, 56 }, { 13, 0x0008, 59 }, { 13, 0x0009, 54 }, { 13, 0x000a, 53 }, { 13, 0x000b, 52 },
    { 13, 0x000c, 55 }, { 13, 0x000d, 50 }, { 13, 0x000e, 49 }, { 13, 0x000f, 48 }, { 14, 0x0004, 67 },
    { 14, 0x0005, 66 }, { 14, 0x0006, 65 }, { 14, 0x0007, 64 }, { 14, 0x0008, 61 }, { 14, 0x0009, 60 },
    { 14, 0x000a, 62 }, { 14, 0x000b, 57 },
    {  0, 0x0000,  0 }
};

/* coeff_token, the table of nC 4 to 7. A value is four times the count
 * of levels, plus the count of trailing ones. */
static const vidfrm_code vidfrm_token_2[] = {
    {  4, 0x0008, 31 }, {  4, 0x0009, 27 }, {  4, 0x000a, 23 }, {  4, 0x000b, 19 }, {  4, 0x000c, 15 },
    {  4, 0x000d, 10 }, {  4, 0x000e,  5 }, {  4, 0x000f,  0 }, {  5, 0x0008, 21 }, {  5, 0x0009, 22 },
    {  5, 0x000a, 17 }, {  5, 0x000b, 18 }, {  5, 0x000c, 13 }, {  5, 0x000d, 35 }, {  5, 0x000e, 14 },
    {  5, 0x000f,  9 }, {  6, 0x0008, 12 }, {  6, 0x0009, 30 }, {  6, 0x000a, 29 }, {  6, 0x000b,  8 },
    {  6, 0x000c, 39 }, {  6, 0x000d, 26 }, {  6, 0x000e, 25 }, {  6, 0x000f,  4 }, {  7, 0x0008, 28 },
    {  7, 0x0009, 24 }, {  7, 0x000a, 38 }, {  7, 0x000b, 20 }, {  7, 0x000c, 43 }, {  7, 0x000d, 34 },
    {  7, 0x000e, 33 }, {  7, 0x000f, 16 }, {  8, 0x0008, 51 }, {  8, 0x0009, 46 }, {  8, 0x000a, 41 },
    {  8, 0x000b, 36 }, {  8, 0x000c, 47 }, {  8, 0x000d, 42 }, {  8, 0x000e, 37 }, {  8, 0x000f, 32 },
    {  9, 0x0007, 53 }, {  9, 0x0008, 48 }, {  9, 0x0009, 54 }, {  9, 0x000a, 49 }, {  9, 0x000b, 44 },
    {  9, 0x000c, 55 }, {  9, 0x000d, 50 }, {  9, 0x000e, 45 }, {  9, 0x000f, 40 }, { 10, 0x0001, 64 },
    { 10, 0x0002, 67 }, { 10, 0x0003, 66 }, { 10, 0x0004, 65 }, { 10, 0x0005, 60 }, { 10, 0x0006, 63 },
    { 10, 0x0007, 62 }, { 10, 0x0008, 61 }, { 10, 0x0009, 56 }, { 10, 0x000a, 59 }, { 10, 0x000b, 58 },
    { 10, 0x000c, 57 }, { 10, 0x000d, 52 },
    {  0, 0x0000,  0 }
};

/* coeff_token for the four DC levels of a colour plane. */
static const vidfrm_code vidfrm_token_dc[] = {
    {  1, 0x0001,  5 }, {  2, 0x0001,  0 }, {  3, 0x0001, 10 }, {  6, 0x0002, 16 }, {  6, 0x0003, 12 },
    {  6, 0x0004,  8 }, {  6, 0x0005, 15 }, {  6, 0x0006,  9 }, {  6, 0x0007,  4 }, {  7, 0x0000, 19 },
    {  7, 0x0002, 14 }, {  7, 0x0003, 13 }, {  8, 0x0002, 18 }, {  8, 0x0003, 17 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 1 levels are not nought. */
static const vidfrm_code vidfrm_zeros_1[] = {
    {  1, 0x0001,  0 }, {  3, 0x0002,  2 }, {  3, 0x0003,  1 }, {  4, 0x0002,  4 }, {  4, 0x0003,  3 },
    {  5, 0x0002,  6 }, {  5, 0x0003,  5 }, {  6, 0x0002,  8 }, {  6, 0x0003,  7 }, {  7, 0x0002, 10 },
    {  7, 0x0003,  9 }, {  8, 0x0002, 12 }, {  8, 0x0003, 11 }, {  9, 0x0001, 15 }, {  9, 0x0002, 14 },
    {  9, 0x0003, 13 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 2 levels are not nought. */
static const vidfrm_code vidfrm_zeros_2[] = {
    {  3, 0x0003,  4 }, {  3, 0x0004,  3 }, {  3, 0x0005,  2 }, {  3, 0x0006,  1 }, {  3, 0x0007,  0 },
    {  4, 0x0002,  8 }, {  4, 0x0003,  7 }, {  4, 0x0004,  6 }, {  4, 0x0005,  5 }, {  5, 0x0002, 10 },
    {  5, 0x0003,  9 }, {  6, 0x0000, 14 }, {  6, 0x0001, 13 }, {  6, 0x0002, 12 }, {  6, 0x0003, 11 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 3 levels are not nought. */
static const vidfrm_code vidfrm_zeros_3[] = {
    {  3, 0x0003,  7 }, {  3, 0x0004,  6 }, {  3, 0x0005,  3 }, {  3, 0x0006,  2 }, {  3, 0x0007,  1 },
    {  4, 0x0002,  8 }, {  4, 0x0003,  5 }, {  4, 0x0004,  4 }, {  4, 0x0005,  0 }, {  5, 0x0001, 12 },
    {  5, 0x0002, 10 }, {  5, 0x0003,  9 }, {  6, 0x0000, 13 }, {  6, 0x0001, 11 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 4 levels are not nought. */
static const vidfrm_code vidfrm_zeros_4[] = {
    {  3, 0x0003,  8 }, {  3, 0x0004,  6 }, {  3, 0x0005,  5 }, {  3, 0x0006,  4 }, {  3, 0x0007,  1 },
    {  4, 0x0002,  9 }, {  4, 0x0003,  7 }, {  4, 0x0004,  3 }, {  4, 0x0005,  2 }, {  5, 0x0000, 12 },
    {  5, 0x0001, 11 }, {  5, 0x0002, 10 }, {  5, 0x0003,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 5 levels are not nought. */
static const vidfrm_code vidfrm_zeros_5[] = {
    {  3, 0x0003,  7 }, {  3, 0x0004,  6 }, {  3, 0x0005,  5 }, {  3, 0x0006,  4 }, {  3, 0x0007,  3 },
    {  4, 0x0001, 10 }, {  4, 0x0002,  8 }, {  4, 0x0003,  2 }, {  4, 0x0004,  1 }, {  4, 0x0005,  0 },
    {  5, 0x0000, 11 }, {  5, 0x0001,  9 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 6 levels are not nought. */
static const vidfrm_code vidfrm_zeros_6[] = {
    {  3, 0x0001,  9 }, {  3, 0x0002,  7 }, {  3, 0x0003,  6 }, {  3, 0x0004,  5 }, {  3, 0x0005,  4 },
    {  3, 0x0006,  3 }, {  3, 0x0007,  2 }, {  4, 0x0001,  8 }, {  5, 0x0001,  1 }, {  6, 0x0000, 10 },
    {  6, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 7 levels are not nought. */
static const vidfrm_code vidfrm_zeros_7[] = {
    {  2, 0x0003,  5 }, {  3, 0x0001,  8 }, {  3, 0x0002,  6 }, {  3, 0x0003,  4 }, {  3, 0x0004,  3 },
    {  3, 0x0005,  2 }, {  4, 0x0001,  7 }, {  5, 0x0001,  1 }, {  6, 0x0000,  9 }, {  6, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 8 levels are not nought. */
static const vidfrm_code vidfrm_zeros_8[] = {
    {  2, 0x0002,  5 }, {  2, 0x0003,  4 }, {  3, 0x0001,  7 }, {  3, 0x0002,  6 }, {  3, 0x0003,  3 },
    {  4, 0x0001,  1 }, {  5, 0x0001,  2 }, {  6, 0x0000,  8 }, {  6, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 9 levels are not nought. */
static const vidfrm_code vidfrm_zeros_9[] = {
    {  2, 0x0001,  6 }, {  2, 0x0002,  4 }, {  2, 0x0003,  3 }, {  3, 0x0001,  5 }, {  4, 0x0001,  2 },
    {  5, 0x0001,  7 }, {  6, 0x0000,  1 }, {  6, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 10 levels are not nought. */
static const vidfrm_code vidfrm_zeros_10[] = {
    {  2, 0x0001,  5 }, {  2, 0x0002,  4 }, {  2, 0x0003,  3 }, {  3, 0x0001,  2 }, {  4, 0x0001,  6 },
    {  5, 0x0000,  1 }, {  5, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 11 levels are not nought. */
static const vidfrm_code vidfrm_zeros_11[] = {
    {  1, 0x0001,  4 }, {  3, 0x0001,  2 }, {  3, 0x0002,  3 }, {  3, 0x0003,  5 }, {  4, 0x0000,  0 },
    {  4, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 12 levels are not nought. */
static const vidfrm_code vidfrm_zeros_12[] = {
    {  1, 0x0001,  3 }, {  2, 0x0001,  2 }, {  3, 0x0001,  4 }, {  4, 0x0000,  0 }, {  4, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 13 levels are not nought. */
static const vidfrm_code vidfrm_zeros_13[] = {
    {  1, 0x0001,  2 }, {  2, 0x0001,  3 }, {  3, 0x0000,  0 }, {  3, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 14 levels are not nought. */
static const vidfrm_code vidfrm_zeros_14[] = {
    {  1, 0x0001,  2 }, {  2, 0x0000,  0 }, {  2, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros where 15 levels are not nought. */
static const vidfrm_code vidfrm_zeros_15[] = {
    {  1, 0x0000,  0 }, {  1, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros of a colour plane's DC levels, 1 of them not nought. */
static const vidfrm_code vidfrm_zeros_dc_1[] = {
    {  1, 0x0001,  0 }, {  2, 0x0001,  1 }, {  3, 0x0000,  3 }, {  3, 0x0001,  2 },
    {  0, 0x0000,  0 }
};

/* total_zeros of a colour plane's DC levels, 2 of them not nought. */
static const vidfrm_code vidfrm_zeros_dc_2[] = {
    {  1, 0x0001,  0 }, {  2, 0x0000,  2 }, {  2, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* total_zeros of a colour plane's DC levels, 3 of them not nought. */
static const vidfrm_code vidfrm_zeros_dc_3[] = {
    {  1, 0x0000,  1 }, {  1, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* run_before with 1 noughts still to come. */
static const vidfrm_code vidfrm_run_1[] = {
    {  1, 0x0000,  1 }, {  1, 0x0001,  0 },
    {  0, 0x0000,  0 }
};

/* run_before with 2 noughts still to come. */
static const vidfrm_code vidfrm_run_2[] = {
    {  1, 0x0001,  0 }, {  2, 0x0000,  2 }, {  2, 0x0001,  1 },
    {  0, 0x0000,  0 }
};

/* run_before with 3 noughts still to come. */
static const vidfrm_code vidfrm_run_3[] = {
    {  2, 0x0000,  3 }, {  2, 0x0001,  2 }, {  2, 0x0002,  1 }, {  2, 0x0003,  0 },
    {  0, 0x0000,  0 }
};

/* run_before with 4 noughts still to come. */
static const vidfrm_code vidfrm_run_4[] = {
    {  2, 0x0001,  2 }, {  2, 0x0002,  1 }, {  2, 0x0003,  0 }, {  3, 0x0000,  4 }, {  3, 0x0001,  3 },
    {  0, 0x0000,  0 }
};

/* run_before with 5 noughts still to come. */
static const vidfrm_code vidfrm_run_5[] = {
    {  2, 0x0002,  1 }, {  2, 0x0003,  0 }, {  3, 0x0000,  5 }, {  3, 0x0001,  4 }, {  3, 0x0002,  3 },
    {  3, 0x0003,  2 },
    {  0, 0x0000,  0 }
};

/* run_before with 6 noughts still to come. */
static const vidfrm_code vidfrm_run_6[] = {
    {  2, 0x0003,  0 }, {  3, 0x0000,  1 }, {  3, 0x0001,  2 }, {  3, 0x0002,  4 }, {  3, 0x0003,  3 },
    {  3, 0x0004,  6 }, {  3, 0x0005,  5 },
    {  0, 0x0000,  0 }
};

/* run_before with more than 6 noughts still to come. */
static const vidfrm_code vidfrm_run_7[] = {
    {  3, 0x0001,  6 }, {  3, 0x0002,  5 }, {  3, 0x0003,  4 }, {  3, 0x0004,  3 }, {  3, 0x0005,  2 },
    {  3, 0x0006,  1 }, {  3, 0x0007,  0 }, {  4, 0x0001,  7 }, {  5, 0x0001,  8 }, {  6, 0x0001,  9 },
    {  7, 0x0001, 10 }, {  8, 0x0001, 11 }, {  9, 0x0001, 12 }, { 10, 0x0001, 13 }, { 11, 0x0001, 14 },
    {  0, 0x0000,  0 }
};

static const vidfrm_code *const vidfrm_zeros[15] = {
    vidfrm_zeros_1, vidfrm_zeros_2, vidfrm_zeros_3, vidfrm_zeros_4, vidfrm_zeros_5, vidfrm_zeros_6, vidfrm_zeros_7, vidfrm_zeros_8, vidfrm_zeros_9, vidfrm_zeros_10, vidfrm_zeros_11, vidfrm_zeros_12, vidfrm_zeros_13, vidfrm_zeros_14, vidfrm_zeros_15
};

static const vidfrm_code *const vidfrm_zeros_dc[3] = { vidfrm_zeros_dc_1, vidfrm_zeros_dc_2, vidfrm_zeros_dc_3 };

static const vidfrm_code *const vidfrm_run[7] = {
    vidfrm_run_1, vidfrm_run_2, vidfrm_run_3, vidfrm_run_4, vidfrm_run_5, vidfrm_run_6, vidfrm_run_7
};

#endif
