#include "vidfrm/boxes.h"

#include <string.h>

int vidfrm_box_next(vidfrm_span *in, char name[4], vidfrm_span *whole, vidfrm_span *inside)
{
    uint64_t length;
    size_t head = 8;

    if (in->len < 8)
        return 0;
    length = vidfrm_be32(in->at);
    if (length == 1) {
        if (in->len < 16)
            return 0;
        length = vidfrm_be64(in->at + 8);
        head = 16;
    } else if (length == 0) {
        length = in->len;
    }
    if (length < head || length > in->len)
        return 0;
    memcpy(name, in->at + 4, 4);
    if (whole) {
        whole->at  = in->at;
        whole->len = (size_t)length;
    }
    if (inside) {
        inside->at  = in->at + head;
        inside->len = (size_t)length - head;
    }
    in->at  += (size_t)length;
    in->len -= (size_t)length;
    return 1;
}

int vidfrm_box_child(vidfrm_span in, const char *name, unsigned skip, vidfrm_span *out)
{
    vidfrm_span inside;
    char found[4];

    while (vidfrm_box_next(&in, found, NULL, &inside))
        if (memcmp(found, name, 4) == 0 && !skip--) {
            *out = inside;
            return 1;
        }
    return 0;
}

int vidfrm_box_holds(vidfrm_span box, size_t head, uint32_t count, size_t each)
{
    return box.len >= head && count <= (box.len - head) / each;
}
