#include "vidfrm/stream.h"

/* Every unit written here is one that others may rest on, so its
 * nal_ref_idc is 3. forbidden_zero_bit is 0. */
int vidfrm_nal_begin(vidfrm_bits *bits, vidfrm_bytes *out, unsigned kind)
{
    int code;

    vidfrm_bits_begin(bits, out);
    code = vidfrm_bits_put(bits, (3u << 5) | (kind & 31u), 8);
    bits->guard = 1;
    bits->bits  = 0;
    return code;
}

int vidfrm_nal_end(vidfrm_bits *bits)
{
    int code = vidfrm_bits_put(bits, 1, 1);

    return code != VIDFRM_OK ? code : vidfrm_bits_whole(bits);
}
