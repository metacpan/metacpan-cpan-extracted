/* boxes.h - the boxes of an MP4, walked.
 *
 * A file may come from anywhere. A box is believed only as far as the
 * bytes it lies in: one shorter than its own head, or longer than what is
 * left, is no box at all, and the walk stops there. */
#ifndef VIDFRM_BOXES_H
#define VIDFRM_BOXES_H

#include "vidfrm/vidfrm.h"

/* A run of bytes inside what was read of a file. */
typedef struct {
    const uint8_t *at;
    size_t len;
} vidfrm_span;

static inline uint32_t vidfrm_be16(const uint8_t *at)
{
    return ((uint32_t)at[0] << 8) | at[1];
}

static inline uint32_t vidfrm_be32(const uint8_t *at)
{
    return ((uint32_t)at[0] << 24) | ((uint32_t)at[1] << 16) | ((uint32_t)at[2] << 8) | at[3];
}

static inline uint64_t vidfrm_be64(const uint8_t *at)
{
    return ((uint64_t)vidfrm_be32(at) << 32) | vidfrm_be32(at + 4);
}

/* The next box of `in`, whatever its name: the name, the whole of it and
 * what it holds past its head, either of which may be NULL. `in` is left
 * at the box after it. A length of 0 runs to the end of `in`, and a length
 * of 1 says 64 bits follow. Answers 0, with `in` as it was, where no whole
 * box is left. */
int vidfrm_box_next(vidfrm_span *in, char name[4], vidfrm_span *whole, vidfrm_span *inside);

/* The first box of a name among the boxes that fill `in`, after `skip` of
 * that name: what it holds, past its head. */
int vidfrm_box_child(vidfrm_span in, const char *name, unsigned skip, vidfrm_span *out);

/* A table that says it has `count` entries of `each` bytes after `head`
 * bytes: held to the room its box has, by dividing. */
int vidfrm_box_holds(vidfrm_span box, size_t head, uint32_t count, size_t each);

#endif
