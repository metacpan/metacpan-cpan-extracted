/* stencil_str.h - compare two strings as perl's `cmp` does, by code point,
 * across the latin-1 / UTF-8 boundary, without allocating.
 *
 * A latin-1 "caf\xE9" equals its UTF-8 twin "caf\xC3\xA9". Perl compares
 * them with bytes_cmp_utf8(), which arrived in 5.13.7 and which ppport.h
 * does not back-port, so the rule is written here, Perl-free so t/07 can
 * test it on its own. Same form on both sides: memcmp, then length (for
 * well-formed UTF-8, byte order is code point order). Mixed: walk both; an
 * ASCII byte is itself, C2/C3 plus a continuation byte is the code point
 * 0x80..0xFF it encodes, and anything else on the UTF-8 side (above 0xFF,
 * or malformed) is greater than every latin-1 character. Never reads past
 * either length. No locale.
 */
#ifndef STENCIL_STR_H
#define STENCIL_STR_H

#include <stddef.h>
#include <string.h>

/* latin-1 bytes `l` vs UTF-8 `u`: <0, 0, >0 as l is less, equal, greater */
static int stencil_str_cmp_l1_u8(const unsigned char *l, size_t llen,
                                 const unsigned char *u, size_t ulen)
{
    size_t i = 0, j = 0;
    while (i < llen && j < ulen) {
        unsigned int cu = u[j];
        if (cu < 0x80) {
            j++;
        } else if ((cu == 0xC2 || cu == 0xC3) && j + 1 < ulen
                   && (u[j + 1] & 0xC0) == 0x80) {
            cu = ((cu & 0x1Fu) << 6) | (u[j + 1] & 0x3Fu);
            j += 2;
        } else {
            return -1;  /* above latin-1, or malformed: l is less */
        }
        if (l[i] != cu)
            return l[i] < cu ? -1 : 1;
        i++;
    }
    if (i == llen && j == ulen)
        return 0;
    return i < llen ? 1 : -1;
}

/* Compare a[0..alen) and b[0..blen); a_utf8/b_utf8 say which form each is
 * in. Returns <0, 0 or >0 (only the sign is meaningful). */
static int stencil_str_cmp(const char *a, size_t alen, int a_utf8,
                           const char *b, size_t blen, int b_utf8)
{
    if (!a_utf8 == !b_utf8) {
        size_t n = alen < blen ? alen : blen;
        int    r = n ? memcmp(a, b, n) : 0;
        if (r)
            return r < 0 ? -1 : 1;
        return alen < blen ? -1 : alen > blen ? 1 : 0;
    }
    if (a_utf8)
        return -stencil_str_cmp_l1_u8((const unsigned char *)b, blen,
                                      (const unsigned char *)a, alen);
    return stencil_str_cmp_l1_u8((const unsigned char *)a, alen,
                                 (const unsigned char *)b, blen);
}

#endif /* STENCIL_STR_H */
