/* stencil_regex.h - a small regex engine that cannot backtrack.
 *
 * Template patterns ({% case /re/ %}), data patterns ({% case =~ path %})
 * and the strings they match may all come from people the application does
 * not trust. A backtracking engine, perl's included, can be driven into
 * exponential time by a short pattern (ReDoS). This one compiles a pattern
 * to a Thompson NFA and runs it as a set of states, so a match costs
 * O(subject length x states) for every pattern, with the state count capped
 * at compile time. It answers only "does it match": a template never sees
 * captures.
 *
 * Dialect: a whitelist of perl syntax with perl's meaning.
 *   literals and escapes   \t \n \r \f \e \a \0 \0oo \xHH \x{H..} and any
 *                          escaped punctuation (\. \/ \\ \[ ...)
 *   classes                . [..] [^..] ranges; \d \D \w \W \s \S, also
 *                          inside brackets ([\b] is backspace, as in perl)
 *   anchors                ^ $ \A \z \Z \b \B with perl's /m rules and its
 *                          "or before a final newline" rule for $ and \Z
 *   groups                 ( ) (?: ) (?<name> ) (?'name' ) (?P<name> ),
 *                          none capturing; | alternation; (?#comment)
 *   quantifiers            * + ? {n} {n,} {n,m} {,m}, each optionally lazy
 *                          (the same yes/no answer)
 *   flags                  i m s x
 * Anything else is a compile error naming the construct. \d \w \s, \b and
 * /i are ASCII-only, like perl's /a without Unicode folding. Matching is
 * per code point: UTF-8 subjects are decoded, byte strings are latin-1, and
 * a malformed UTF-8 byte is a character only '.' and a negated class match.
 *
 * Nothing here allocates. stencil_rx_compile() works inside a caller's
 * stencil_rx_work (about 19 KB, fine on the C stack) and leaves the program
 * at its front: a position-independent block of rx->size bytes that may be
 * copied anywhere 4-byte aligned. stencil_rx_match() uses about 3 KB of
 * stack. Both are re-entrant. Perl-free on purpose, like stencil_str.h.
 */
#ifndef STENCIL_REGEX_H
#define STENCIL_REGEX_H

#include <stddef.h>
#include <stdint.h>

/* compile flags */
#define STENCIL_RX_I 0x1u   /* ASCII case-insensitive */
#define STENCIL_RX_M 0x2u   /* ^ and $ at line boundaries */
#define STENCIL_RX_S 0x4u   /* . matches \n */
#define STENCIL_RX_X 0x8u   /* ignore whitespace and #comments */

/* caps: exceeding any of them is a compile error, never a slow match */
#define STENCIL_RX_MAX_PATTERN 512   /* pattern bytes */
#define STENCIL_RX_MAX_INSTS   256   /* NFA states, after {n,m} expansion */
#define STENCIL_RX_MAX_REPEAT  255   /* largest n or m in {n,m} */
#define STENCIL_RX_MAX_DEPTH   32    /* group nesting */
#define STENCIL_RX_MAX_CLASSES 64    /* distinct character classes */
#define STENCIL_RX_MAX_RANGES  128   /* class ranges above U+00FF */
#define STENCIL_RX_MAX_NODES   768   /* parse tree nodes */

typedef struct stencil_rx_inst {
    uint8_t  op;
    uint8_t  arg;
    uint16_t pad;
    uint32_t x, y;
} stencil_rx_inst;

typedef struct stencil_rx_range {
    uint32_t lo, hi;
} stencil_rx_range;

typedef struct stencil_rx_class {
    uint32_t bits[8];       /* code points 0..255 */
    uint16_t range_idx;     /* first of n_ranges entries for >= 256 */
    uint16_t n_ranges;
    uint32_t neg;           /* the class is negated ([^..], \D, ...) */
} stencil_rx_class;

/* A compiled program: this header, then classes, ranges and instructions at
 * the given byte offsets from the header. Relocatable as a whole. */
typedef struct stencil_rx {
    uint32_t size;          /* total bytes, header included */
    uint16_t n_insts, n_classes, n_ranges;
    uint16_t anchored;      /* starts with \A: only try position 0 */
    uint32_t classes_off, ranges_off, insts_off;
    /* Start-byte prefilter, per subject encoding ([0] latin-1 bytes,
     * [1] UTF-8): the bytes a match can begin with. When no thread is live,
     * the matcher skips straight to the next such byte (memchr when there is
     * only one) instead of stepping the NFA through bytes that cannot start
     * a match. Off when the pattern can match the empty string, when '.'
     * can start it, and, for UTF-8, when a continuation byte could. */
    uint32_t pf_set[2][8];
    int16_t  pf_one[2];     /* the only byte in the set, or -1 */
    uint8_t  pf_ok[2];      /* the set may be used */
    uint16_t pf_pad;
} stencil_rx;

typedef struct stencil_rx_node {
    uint8_t  type, flags, min, max;
    int16_t  first, next;   /* first child, next sibling (-1 = none) */
    uint32_t val;
} stencil_rx_node;

#define STENCIL_RX_PROG_MAX                                       \
    (sizeof(stencil_rx)                                           \
     + STENCIL_RX_MAX_CLASSES * sizeof(stencil_rx_class)          \
     + STENCIL_RX_MAX_RANGES  * sizeof(stencil_rx_range)          \
     + STENCIL_RX_MAX_INSTS   * sizeof(stencil_rx_inst))

/* Everything compile needs. Declare one (stack or heap) and pass it in. */
typedef struct stencil_rx_work {
    stencil_rx_node  nodes[STENCIL_RX_MAX_NODES];
    stencil_rx_class classes[STENCIL_RX_MAX_CLASSES];
    stencil_rx_range ranges[STENCIL_RX_MAX_RANGES];
    union {
        stencil_rx rx;
        uint32_t   words[(STENCIL_RX_PROG_MAX + 3) / 4];
    } out;
} stencil_rx_work;

typedef struct stencil_rx_err {
    size_t at;              /* byte offset into the pattern */
    char   msg[112];
} stencil_rx_err;

/* Compile pat[0..len). pat_utf8 says whether the pattern bytes are UTF-8
 * (otherwise latin-1); flags are STENCIL_RX_*. Returns the program (which
 * lives inside *w) or NULL with *err filled in. */
const stencil_rx *stencil_rx_compile(const char *pat, size_t len,
                                     int pat_utf8, unsigned flags,
                                     stencil_rx_work *w, stencil_rx_err *err);

/* Does the program match anywhere in s[0..len)? s_utf8 says whether the
 * subject bytes are UTF-8 (otherwise latin-1). Returns 1 or 0. */
int stencil_rx_match(const stencil_rx *rx, const char *s, size_t len,
                     int s_utf8);

#endif /* STENCIL_REGEX_H */
