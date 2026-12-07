#include "vidfrm/stream.h"

int vidfrm_put_ue(vidfrm_bits *bits, uint32_t number)
{
    uint32_t coded = number + 1;
    unsigned length = 0;
    int code;

    if (number == UINT32_MAX)
        return VIDFRM_E_ARGUMENT;
    while (length < 32 && (coded >> length) != 0)
        length++;
    code = vidfrm_bits_put(bits, 0, length - 1);
    if (code != VIDFRM_OK)
        return code;
    return vidfrm_bits_put(bits, coded, length);
}

int vidfrm_put_se(vidfrm_bits *bits, int32_t number)
{
    if (number == INT32_MIN)
        return VIDFRM_E_ARGUMENT;
    if (number > 0)
        return vidfrm_put_ue(bits, 2 * (uint32_t)number - 1);
    return vidfrm_put_ue(bits, 2 * (uint32_t)(-number));
}
