/* bytes.h - bytes put into a room that is given once, and a bit writer.
 *
 * Nothing here asks for memory. A caller hands over the room and its size,
 * and a put that would pass the end of it is refused, writes nothing and
 * answers VIDFRM_E_MEMORY. */
#ifndef VIDFRM_BYTES_H
#define VIDFRM_BYTES_H

#include "vidfrm/vidfrm.h"

typedef struct {
    uint8_t *at;    /* the room */
    size_t room;    /* how many bytes it has */
    size_t len;     /* how many of them have been put */
} vidfrm_bytes;

void vidfrm_bytes_begin(vidfrm_bytes *bytes, uint8_t *room, size_t size);
int  vidfrm_bytes_put(vidfrm_bytes *bytes, const void *from, size_t count);
int  vidfrm_bytes_text(vidfrm_bytes *bytes, const char *text);
int  vidfrm_bytes_number(vidfrm_bytes *bytes, uint32_t number);
/* A number of 16 or of 32 bits, its highest byte first. */
int  vidfrm_bytes_16(vidfrm_bytes *bytes, uint32_t number);
int  vidfrm_bytes_32(vidfrm_bytes *bytes, uint32_t number);

/* A bit writer that puts the first bit highest in its byte, as H.264 reads.
 *
 * Where guard is set it keeps a start code from appearing in what it
 * writes: after two bytes of 0, a byte of 0 to 3 has a byte of 3 put before
 * it. The bits a caller counts are the ones it put, and the guarding bytes
 * are not among them.
 *
 * A writer is a plain structure. One copied beside the len of its bytes,
 * and both put back, takes back everything written since. */
typedef struct {
    vidfrm_bytes *out;
    uint32_t held;      /* bits not yet a whole byte, in its low count bits */
    unsigned count;     /* 0 to 7 */
    unsigned zeros;     /* bytes of 0 last written, where it guards */
    int guard;
    int full;           /* a put was refused, and so is every one after it */
    uint64_t bits;      /* how many bits were put */
} vidfrm_bits;

void vidfrm_bits_begin(vidfrm_bits *bits, vidfrm_bytes *out);
/* The low count bits of value, the highest of them first. count is 0 to 32. */
int  vidfrm_bits_put(vidfrm_bits *bits, uint32_t value, unsigned count);
/* Noughts up to a whole byte. */
int  vidfrm_bits_whole(vidfrm_bits *bits);
/* Whole bytes, where the writer is at a whole byte. */
int  vidfrm_bits_bytes(vidfrm_bits *bits, const uint8_t *from, size_t count);

#endif
