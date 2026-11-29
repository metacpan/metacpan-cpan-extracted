/*
 * pdfmake_cid_unicode.h - Unicode for the CIDs of the Adobe CJK character
 * collections (§9.7.3).
 *
 * A CID font without a /ToUnicode map says what its glyphs are only through
 * /CIDSystemInfo: a CID is a number in the named collection, and the
 * collection fixes the character. The tables behind these functions are
 * Adobe's own, compiled by tools/cidcompile.
 */

#ifndef PDFMAKE_CID_UNICODE_H
#define PDFMAKE_CID_UNICODE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The collections, numbered in the order tools/cidcompile writes them. */
#define PDFMAKE_CID_COLLECTION_NONE   0
#define PDFMAKE_CID_COLLECTION_JAPAN1 1
#define PDFMAKE_CID_COLLECTION_KOREA1 2
#define PDFMAKE_CID_COLLECTION_GB1    3
#define PDFMAKE_CID_COLLECTION_CNS1   4
#define PDFMAKE_CID_COLLECTION_KR     5

/* The longest run of codepoints one CID stands for. */
#define PDFMAKE_CID_MAX_UNI 8

/*
 * Name a collection by the /Ordering string of a /CIDSystemInfo dictionary
 * ("Japan1", "Korea1", "GB1", "CNS1", "KR"). Returns
 * PDFMAKE_CID_COLLECTION_NONE for any other ordering, "Identity" included.
 */
int pdfmake_cid_collection_by_ordering(const char *ordering, size_t len);

/* The number of CIDs in a collection, 0 for an unknown one. */
uint32_t pdfmake_cid_collection_size(int collection);

/*
 * The text of one CID.
 *
 * out - receives the codepoints, at most `max` of them.
 *
 * Returns how many were written. 0 means the collection gives the CID no
 * text, or the collection or the CID is out of range.
 */
size_t pdfmake_cid_to_unicode(int collection, uint32_t cid,
                              uint32_t *out, size_t max);

#ifdef __cplusplus
}
#endif

#endif /* PDFMAKE_CID_UNICODE_H */
