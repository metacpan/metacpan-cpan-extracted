/* stencil_regex.c - the non-backtracking regex engine; see stencil_regex.h
 * for the contract. Perl-free: no perl headers, no allocation, no statics
 * beyond const tables, so it is re-entrant and thread-agnostic.
 *
 * pattern --parse--> tree (w->nodes) --emit--> NFA program (w->out)
 *
 * The program is the classic Thompson/Pike instruction list: CHAR, CLASS and
 * ANY consume one character; SPLIT, JMP and ASSERT are epsilon moves; MATCH
 * accepts. Jump targets are instruction indices, so the program is position
 * independent. Matching runs every live state in lock-step over the subject,
 * so the cost is bounded by (subject length) x (number of states), whatever
 * the pattern looks like.
 */
#include "stencil_regex.h"

#include <string.h>

/* ---- parse tree -------------------------------------------------------- */

enum {
    N_EMPTY,    /* matches the empty string */
    N_CHAR,     /* val = code point (lower-cased ASCII letter under NF_FOLD) */
    N_ANY,      /* . */
    N_CLASS,    /* val = class index */
    N_ASSERT,   /* val = A_* */
    N_CAT,      /* children in sequence */
    N_ALT,      /* children as alternatives */
    N_REP       /* first child repeated min..max (NF_INF: no upper bound) */
};

#define NF_FOLD   0x1u
#define NF_DOTALL 0x2u
#define NF_INF    0x4u

#define NONE    (-1)
#define NOLINK  0xFFFFFFFFu

/* ---- program ------------------------------------------------------------ */

enum {
    OP_CHAR,    /* x = code point */
    OP_CHARI,   /* x = lower-case ASCII letter; matches either case */
    OP_ANY,     /* anything but \n */
    OP_ANYNL,   /* anything */
    OP_CLASS,   /* x = class index */
    OP_SPLIT,   /* epsilon to x and y */
    OP_JMP,     /* epsilon to x */
    OP_ASSERT,  /* arg = A_*; epsilon to the next instruction if it holds */
    OP_MATCH
};

enum {
    A_BOS,      /* \A, and ^ without /m */
    A_MBOL,     /* ^ under /m */
    A_EOS,      /* \z */
    A_EOSNL,    /* \Z, and $ without /m: end, or before a final \n */
    A_MEOL,     /* $ under /m: end, or before any \n */
    A_WORDB,    /* \b */
    A_NWORDB    /* \B */
};

/* A malformed UTF-8 byte in a subject decodes to this | byte: above every
 * real code point, so no literal or positive range matches it, while '.'
 * and negated classes still do. */
#define BADCP 0xFFFFFF00u

/* Emission visits each tree node once per copy it emits. Repeats of
 * something that emits no states at all - ((){255}){255} - would not trip
 * the state cap, so the total work is capped as well. */
#define MAX_VISITS 65536

#define RX_STR2(x) #x
#define RX_STR(x)  RX_STR2(x)

typedef struct rx_parse {
    const unsigned char *pat, *cur, *end;
    int                  utf8;
    unsigned             flags;
    stencil_rx_work     *w;
    stencil_rx_err      *err;
    int                  failed;
    int                  n_nodes, n_classes, n_ranges, depth;
    int                  shorthand[6];   /* class per \d \D \w \W \s \S */
    stencil_rx_inst     *insts;
    uint32_t             n_insts;
    uint32_t             visits;
} rx_parse;

/* ---- errors --------------------------------------------------------------- */

/* Record the first error (message = concatenation of the non-NULL parts);
 * returns -1 so a parse function can `return fail(...)`. */
static int fail(rx_parse *ps, const unsigned char *at, const char *m1,
                const char *m2, const char *m3)
{
    const char *parts[3];
    size_t      n = 0, cap = sizeof ps->err->msg - 1;
    int         i;
    if (ps->failed)
        return -1;
    ps->failed  = 1;
    ps->err->at = at ? (size_t)(at - ps->pat) : 0;
    parts[0] = m1;
    parts[1] = m2;
    parts[2] = m3;
    for (i = 0; i < 3; i++) {
        const char *s = parts[i];
        while (s && *s && n < cap)
            ps->err->msg[n++] = *s++;
    }
    ps->err->msg[n] = '\0';
    return -1;
}

/* ---- characters ------------------------------------------------------------ */

#define IS_DIGIT(c)  ((c) >= '0' && (c) <= '9')
#define IS_UPPER(c)  ((c) >= 'A' && (c) <= 'Z')
#define IS_LOWER(c)  ((c) >= 'a' && (c) <= 'z')
#define IS_ALPHA(c)  (IS_UPPER(c) || IS_LOWER(c))
#define IS_ALNUM(c)  (IS_ALPHA(c) || IS_DIGIT(c))
#define IS_WORD(c)   (IS_ALNUM(c) || (c) == '_')
#define IS_XDIGIT(c) (IS_DIGIT(c) || ((c) >= 'a' && (c) <= 'f') \
                      || ((c) >= 'A' && (c) <= 'F'))
#define IS_XSPACE(c) ((c) == ' ' || (c) == '\t' || (c) == '\n' \
                      || (c) == '\r' || (c) == '\f' || (c) == 0x0B)

static unsigned hexval(unsigned c)
{
    return IS_DIGIT(c) ? c - '0' : IS_UPPER(c) ? c - 'A' + 10 : c - 'a' + 10;
}

/* Decode one UTF-8 character from s[0..rem): returns its length, or 0 if
 * malformed (bad lead, truncated, bad continuation, or overlong). Accepts
 * what perl can hold in a string up to 4 bytes (surrogates, and code points
 * above U+10FFFF up to 0x1FFFFF). */
static int u8_decode(const unsigned char *s, size_t rem, uint32_t *cp)
{
    unsigned c = s[0];
    uint32_t v;
    int      n, i;
    if (c < 0x80) {
        *cp = c;
        return 1;
    }
    if (c >= 0xC2 && c <= 0xDF)      { n = 2; v = c & 0x1Fu; }
    else if (c >= 0xE0 && c <= 0xEF) { n = 3; v = c & 0x0Fu; }
    else if (c >= 0xF0 && c <= 0xF7) { n = 4; v = c & 0x07u; }
    else
        return 0;
    if ((size_t)n > rem)
        return 0;
    for (i = 1; i < n; i++) {
        if ((s[i] & 0xC0) != 0x80)
            return 0;
        v = (v << 6) | (s[i] & 0x3Fu);
    }
    if ((n == 3 && v < 0x800) || (n == 4 && v < 0x10000))
        return 0;
    *cp = v;
    return n;
}

/* the next pattern character, decoded; advances ps->cur */
static int pat_cp(rx_parse *ps, uint32_t *cp)
{
    int n;
    if (!ps->utf8 || *ps->cur < 0x80) {
        *cp = *ps->cur++;
        return 0;
    }
    n = u8_decode(ps->cur, (size_t)(ps->end - ps->cur), cp);
    if (!n)
        return fail(ps, ps->cur, "malformed UTF-8 in the pattern", NULL, NULL);
    ps->cur += n;
    return 0;
}

/* ---- tree building ----------------------------------------------------------- */

static int new_node(rx_parse *ps, unsigned type)
{
    stencil_rx_node *node;
    if (ps->n_nodes >= STENCIL_RX_MAX_NODES)
        return fail(ps, ps->cur, "regex is too complex", NULL, NULL);
    node = &ps->w->nodes[ps->n_nodes];
    node->type  = (uint8_t)type;
    node->flags = 0;
    node->min   = node->max = 0;
    node->first = node->next = NONE;
    node->val   = 0;
    return ps->n_nodes++;
}

static int new_char(rx_parse *ps, uint32_t cp)
{
    int n = new_node(ps, N_CHAR);
    if (n < 0)
        return -1;
    if ((ps->flags & STENCIL_RX_I) && cp < 0x80 && IS_ALPHA(cp)) {
        ps->w->nodes[n].flags = NF_FOLD;
        cp |= 0x20u;    /* lower case */
    }
    ps->w->nodes[n].val = cp;
    return n;
}

static int new_assert(rx_parse *ps, unsigned kind)
{
    int n = new_node(ps, N_ASSERT);
    if (n >= 0)
        ps->w->nodes[n].val = kind;
    return n;
}

/* ---- classes -------------------------------------------------------------------- */

#define BIT_SET(cls, c) ((cls)->bits[(c) >> 5] |= 1u << ((c) & 31))
#define BIT_HAS(cls, c) (((cls)->bits[(c) >> 5] >> ((c) & 31)) & 1u)

static int new_class(rx_parse *ps)
{
    stencil_rx_class *cls;
    if (ps->n_classes >= STENCIL_RX_MAX_CLASSES)
        return fail(ps, ps->cur, "too many character classes (more than "
                    RX_STR(STENCIL_RX_MAX_CLASSES) ")", NULL, NULL);
    cls = &ps->w->classes[ps->n_classes];
    memset(cls, 0, sizeof *cls);
    cls->range_idx = (uint16_t)ps->n_ranges;
    return ps->n_classes++;
}

/* Add lo..hi to class cls: the part below 256 goes in the bitmap, the rest
 * becomes a range entry. A class's ranges are contiguous because classes
 * are parsed one at a time. */
static int add_range(rx_parse *ps, stencil_rx_class *cls, uint32_t lo, uint32_t hi)
{
    uint32_t c;
    for (c = lo; c <= hi && c < 256; c++)
        BIT_SET(cls, c);
    if (hi >= 256) {
        stencil_rx_range *r;
        if (ps->n_ranges >= STENCIL_RX_MAX_RANGES)
            return fail(ps, ps->cur, "character classes are too large", NULL,
                        NULL);
        r = &ps->w->ranges[ps->n_ranges++];
        r->lo = lo < 256 ? 256 : lo;
        r->hi = hi;
        cls->n_ranges++;
    }
    return 0;
}

/* the ASCII set behind \d, \w or \s */
static void base_set(stencil_rx_class *cls, unsigned which)
{
    unsigned c;
    switch (which) {
    case 'd':
        for (c = '0'; c <= '9'; c++) BIT_SET(cls, c);
        break;
    case 'w':
        for (c = 0; c < 128; c++)
            if (IS_WORD(c)) BIT_SET(cls, c);
        break;
    case 's':
        for (c = 0; c < 128; c++)
            if (IS_XSPACE(c)) BIT_SET(cls, c);
        break;
    }
}

/* \d \D \w \W \s \S inside brackets: union into cls */
static int add_shorthand(rx_parse *ps, stencil_rx_class *cls, unsigned c)
{
    stencil_rx_class tmp;
    int              i;
    memset(&tmp, 0, sizeof tmp);
    base_set(&tmp, c | 0x20u);
    if (IS_LOWER(c)) {
        for (i = 0; i < 8; i++)
            cls->bits[i] |= tmp.bits[i];
        return 0;
    }
    for (i = 0; i < 8; i++)
        cls->bits[i] |= ~tmp.bits[i];
    return add_range(ps, cls, 256, 0xFFFFFFFFu);
}

/* a standalone \d \D \w \W \s \S: one shared class per kind */
static int shorthand_node(rx_parse *ps, unsigned c)
{
    static const char kinds[] = "dDwWsS";
    int slot = (int)(strchr(kinds, (int)c) - kinds);
    int idx, n;
    if (ps->shorthand[slot] < 0) {
        idx = new_class(ps);
        if (idx < 0)
            return -1;
        base_set(&ps->w->classes[idx], c | 0x20u);
        ps->w->classes[idx].neg = IS_UPPER(c) ? 1 : 0;
        ps->shorthand[slot] = idx;
    }
    n = new_node(ps, N_CLASS);
    if (n >= 0)
        ps->w->nodes[n].val = (uint32_t)ps->shorthand[slot];
    return n;
}

/* /i: close the class over ASCII case */
static void fold_class(stencil_rx_class *cls)
{
    unsigned c;
    for (c = 'a'; c <= 'z'; c++)
        if (BIT_HAS(cls, c) || BIT_HAS(cls, c - 32)) {
            BIT_SET(cls, c);
            BIT_SET(cls, c - 32);
        }
}

/* ---- escapes -------------------------------------------------------------------- */

/* A character escape; ps->cur is just past the backslash. Sets *cp. */
static int escape_char(rx_parse *ps, const unsigned char *at, uint32_t *cp,
                       int in_class)
{
    unsigned c = *ps->cur;
    char     shown[3];
    switch (c) {
    case 't': ps->cur++; *cp = 0x09; return 0;
    case 'n': ps->cur++; *cp = 0x0A; return 0;
    case 'r': ps->cur++; *cp = 0x0D; return 0;
    case 'f': ps->cur++; *cp = 0x0C; return 0;
    case 'e': ps->cur++; *cp = 0x1B; return 0;
    case 'a': ps->cur++; *cp = 0x07; return 0;
    case '0': {
        /* \0, \0o, \0oo: octal, as in perl */
        uint32_t v = 0;
        int      ndig = 0;
        ps->cur++;
        while (ndig < 2 && ps->cur < ps->end && *ps->cur >= '0' && *ps->cur <= '7') {
            v = v * 8 + (uint32_t)(*ps->cur++ - '0');
            ndig++;
        }
        *cp = v;
        return 0;
    }
    case 'x': {
        uint32_t v = 0;
        int      ndig = 0;
        ps->cur++;
        if (ps->cur < ps->end && *ps->cur == '{') {
            ps->cur++;
            while (ps->cur < ps->end && IS_XDIGIT(*ps->cur)) {
                v = v * 16 + hexval(*ps->cur++);
                if (v > 0x10FFFF)
                    return fail(ps, at, "\\x{...} is above U+10FFFF", NULL,
                                NULL);
                ndig++;
            }
            if (ps->cur >= ps->end || *ps->cur != '}')
                return fail(ps, at, "unterminated \\x{...}", NULL, NULL);
            if (!ndig)
                return fail(ps, at, "empty \\x{}", NULL, NULL);
            ps->cur++;
        } else {
            while (ndig < 2 && ps->cur < ps->end && IS_XDIGIT(*ps->cur)) {
                v = v * 16 + hexval(*ps->cur++);
                ndig++;
            }
            if (!ndig)
                return fail(ps, at, "\\x needs hex digits", NULL, NULL);
        }
        *cp = v;
        return 0;
    }
    case '1': case '2': case '3': case '4': case '5':
    case '6': case '7': case '8': case '9':
        return in_class
            ? fail(ps, at, "octal escapes other than \\0 are not supported",
                   NULL, NULL)
            : fail(ps, at, "backreferences are not supported", NULL, NULL);
    case 'g': case 'k':
        return fail(ps, at, "backreferences are not supported", NULL, NULL);
    case 'p': case 'P':
        return fail(ps, at, "Unicode properties (\\p, \\P) are not supported",
                    NULL, NULL);
    case 'G':
        return fail(ps, at, "\\G is not supported", NULL, NULL);
    case 'K':
        return fail(ps, at, "\\K is not supported", NULL, NULL);
    }
    if (c < 0x80 && IS_ALNUM(c)) {
        shown[0] = '\\';
        shown[1] = (char)c;
        shown[2] = '\0';
        return fail(ps, at, "unsupported escape '", shown,
                    in_class ? "' in a character class" : "'");
    }
    /* backslash + punctuation, space or a non-ASCII character: literal */
    return pat_cp(ps, cp);
}

/* an escape outside brackets; ps->cur at the backslash */
static int parse_escape(rx_parse *ps)
{
    const unsigned char *at = ps->cur;
    uint32_t             cp;
    ps->cur++;
    if (ps->cur >= ps->end)
        return fail(ps, at, "trailing backslash", NULL, NULL);
    switch (*ps->cur) {
    case 'd': case 'D': case 'w': case 'W': case 's': case 'S':
        return shorthand_node(ps, *ps->cur++);
    case 'b': ps->cur++; return new_assert(ps, A_WORDB);
    case 'B': ps->cur++; return new_assert(ps, A_NWORDB);
    case 'A': ps->cur++; return new_assert(ps, A_BOS);
    case 'z': ps->cur++; return new_assert(ps, A_EOS);
    case 'Z': ps->cur++; return new_assert(ps, A_EOSNL);
    }
    if (escape_char(ps, at, &cp, 0) < 0)
        return -1;
    return new_char(ps, cp);
}

/* ---- bracketed classes ----------------------------------------------------------- */

/* [:name:], [=x=] or [.x.] at ps->cur? (perl's POSIX forms) */
static int posix_form(const rx_parse *ps)
{
    const unsigned char *q = ps->cur + 2;
    unsigned             kind = ps->cur[1];
    while (q < ps->end && (IS_ALNUM(*q) || *q == '^'))
        q++;
    return q + 1 < ps->end && *q == kind && q[1] == ']';
}

/* One class member: a character (*kind = 0, *cp set) or a shorthand
 * (*kind = 'd', 'D', ...). */
static int class_atom(rx_parse *ps, const unsigned char *open, uint32_t *cp,
                      unsigned *kind)
{
    const unsigned char *at = ps->cur;
    *kind = 0;
    if (*ps->cur != '\\')
        return pat_cp(ps, cp);
    ps->cur++;
    if (ps->cur >= ps->end)
        return fail(ps, open, "unterminated character class", NULL, NULL);
    switch (*ps->cur) {
    case 'd': case 'D': case 'w': case 'W': case 's': case 'S':
        *kind = *ps->cur++;
        return 0;
    case 'b':
        ps->cur++;
        *cp = 0x08;     /* [\b] is backspace, as in perl */
        return 0;
    }
    return escape_char(ps, at, cp, 1);
}

static int parse_class(rx_parse *ps)
{
    const unsigned char *open = ps->cur;
    stencil_rx_class    *cls;
    int                  idx, n, first = 1;
    ps->cur++;
    idx = new_class(ps);
    if (idx < 0)
        return -1;
    cls = &ps->w->classes[idx];
    if (ps->cur < ps->end && *ps->cur == '^') {
        cls->neg = 1;
        ps->cur++;
    }
    for (;;) {
        uint32_t lo, hi;
        unsigned kind;
        if (ps->cur >= ps->end)
            return fail(ps, open, "unterminated character class", NULL, NULL);
        if (*ps->cur == ']' && !first) {
            ps->cur++;
            break;
        }
        first = 0;
        if (*ps->cur == '[' && ps->cur + 1 < ps->end
            && (ps->cur[1] == ':' || ps->cur[1] == '=' || ps->cur[1] == '.')
            && posix_form(ps))
            return fail(ps, ps->cur, "POSIX classes like [:alpha:] are not "
                        "supported", NULL, NULL);
        if (class_atom(ps, open, &lo, &kind) < 0)
            return -1;
        if (kind) {
            if (add_shorthand(ps, cls, kind) < 0)
                return -1;
            continue;
        }
        if (ps->cur + 1 < ps->end && *ps->cur == '-' && ps->cur[1] != ']') {
            const unsigned char *dash = ps->cur;
            ps->cur++;
            if (class_atom(ps, open, &hi, &kind) < 0)
                return -1;
            if (kind) {
                /* [a-\d]: perl calls this a "false range" - a, '-' and
                 * the shorthand, all literal members - and so do we */
                if (add_range(ps, cls, lo, lo) < 0
                    || add_range(ps, cls, '-', '-') < 0
                    || add_shorthand(ps, cls, kind) < 0)
                    return -1;
                continue;
            }
            if (hi < lo)
                return fail(ps, dash, "invalid range in a character class "
                            "(end before start)", NULL, NULL);
            if (add_range(ps, cls, lo, hi) < 0)
                return -1;
        } else if (add_range(ps, cls, lo, lo) < 0) {
            return -1;
        }
    }
    if (ps->flags & STENCIL_RX_I)
        fold_class(cls);
    n = new_node(ps, N_CLASS);
    if (n >= 0)
        ps->w->nodes[n].val = (uint32_t)idx;
    return n;
}

/* ---- quantifiers ------------------------------------------------------------------ */

/* A {n}, {n,}, {n,m} or {,m} at ps->cur? Returns 1 (and consumes it), 0 if
 * the brace is not a quantifier (nothing consumed), -1 on error. */
static int parse_braces(rx_parse *ps, unsigned *min, unsigned *max, int *inf)
{
    const unsigned char *q = ps->cur + 1;
    unsigned long        a = 0, b = 0;
    int                  have_a = 0, have_b = 0, comma = 0;
    while (q < ps->end && IS_DIGIT(*q)) {
        if (a <= STENCIL_RX_MAX_REPEAT)
            a = a * 10 + (unsigned long)(*q - '0');
        have_a = 1;
        q++;
    }
    if (q < ps->end && *q == ',') {
        comma = 1;
        q++;
        while (q < ps->end && IS_DIGIT(*q)) {
            if (b <= STENCIL_RX_MAX_REPEAT)
                b = b * 10 + (unsigned long)(*q - '0');
            have_b = 1;
            q++;
        }
    }
    if (q >= ps->end || *q != '}' || (!have_a && !have_b))
        return 0;
    if (a > STENCIL_RX_MAX_REPEAT || b > STENCIL_RX_MAX_REPEAT)
        return fail(ps, ps->cur, "a {n,m} count is above "
                    RX_STR(STENCIL_RX_MAX_REPEAT), NULL, NULL);
    *min = (unsigned)a;
    *inf = comma && !have_b;
    *max = comma ? (unsigned)b : (unsigned)a;
    if (!*inf && *max < *min)
        return fail(ps, ps->cur, "{n,m} with n greater than m", NULL, NULL);
    ps->cur = q + 1;
    return 1;
}

/* A quantifier at ps->cur? 1 (consumed), 0 (none), -1 (error). */
static int parse_quant(rx_parse *ps, unsigned *min, unsigned *max, int *inf)
{
    if (ps->cur >= ps->end)
        return 0;
    *inf = 0;
    switch (*ps->cur) {
    case '*': ps->cur++; *min = 0; *max = 0; *inf = 1; return 1;
    case '+': ps->cur++; *min = 1; *max = 0; *inf = 1; return 1;
    case '?': ps->cur++; *min = 0; *max = 1;           return 1;
    case '{': return parse_braces(ps, min, max, inf);
    }
    return 0;
}

/* ---- filler: /x whitespace and comments, (?#...) ----------------------------------- */

static void skip_x(rx_parse *ps)
{
    if (!(ps->flags & STENCIL_RX_X))
        return;
    while (ps->cur < ps->end) {
        if (IS_XSPACE(*ps->cur)) {
            ps->cur++;
        } else if (*ps->cur == '#') {
            while (ps->cur < ps->end && *ps->cur != '\n')
                ps->cur++;
        } else {
            break;
        }
    }
}

static int skip_filler(rx_parse *ps)
{
    for (;;) {
        skip_x(ps);
        if (ps->end - ps->cur >= 3 && ps->cur[0] == '(' && ps->cur[1] == '?'
            && ps->cur[2] == '#') {
            const unsigned char *open = ps->cur;
            ps->cur += 3;
            while (ps->cur < ps->end && *ps->cur != ')')
                ps->cur++;
            if (ps->cur >= ps->end)
                return fail(ps, open, "unterminated (?#...) comment", NULL,
                            NULL);
            ps->cur++;
            continue;
        }
        return 0;
    }
}

/* ---- the grammar ---------------------------------------------------------------------- */

static int parse_alt(rx_parse *ps);

/* [A-Za-z_][A-Za-z0-9_]* then `close`, starting at q; moves ps->cur past it */
static int skip_name(rx_parse *ps, const unsigned char *q, unsigned close)
{
    if (q >= ps->end || !(IS_ALPHA(*q) || *q == '_'))
        return 0;
    while (q < ps->end && IS_WORD(*q))
        q++;
    if (q >= ps->end || *q != close)
        return 0;
    ps->cur = q + 1;
    return 1;
}

static int parse_group(rx_parse *ps)
{
    const unsigned char *open = ps->cur;
    int                  n;
    ps->cur++;
    if (ps->cur < ps->end && *ps->cur == '*')
        return fail(ps, open, "backtracking verbs and (*...) assertions are "
                    "not supported", NULL, NULL);
    if (ps->cur < ps->end && *ps->cur == '?') {
        const unsigned char *q = ps->cur + 1;
        unsigned             c = q < ps->end ? *q : 0;
        unsigned             c2 = q + 1 < ps->end ? q[1] : 0;
        switch (c) {
        case ':':
            ps->cur = q + 1;
            break;
        case '=': case '!':
            return fail(ps, open, "lookahead (?= (?! is not supported", NULL,
                        NULL);
        case '<':
            if (c2 == '=' || c2 == '!')
                return fail(ps, open, "lookbehind (?<= (?<! is not supported",
                            NULL, NULL);
            if (!skip_name(ps, q + 1, '>'))
                return fail(ps, open, "malformed named group", NULL, NULL);
            break;
        case '\'':
            if (!skip_name(ps, q + 1, '\''))
                return fail(ps, open, "malformed named group", NULL, NULL);
            break;
        case 'P':
            if (c2 == '<') {
                if (!skip_name(ps, q + 2, '>'))
                    return fail(ps, open, "malformed named group", NULL, NULL);
                break;
            }
            if (c2 == '=')
                return fail(ps, open, "backreferences are not supported", NULL,
                            NULL);
            if (c2 == '>')
                return fail(ps, open, "recursion is not supported", NULL, NULL);
            return fail(ps, open, "unsupported group syntax", NULL, NULL);
        case '>':
            return fail(ps, open, "atomic groups (?> are not supported", NULL,
                        NULL);
        case '{': case '?':
            return fail(ps, open, "embedded code is not supported", NULL, NULL);
        case '(':
            return fail(ps, open, "conditionals (?( are not supported", NULL,
                        NULL);
        case '|':
            return fail(ps, open, "branch reset (?| is not supported", NULL,
                        NULL);
        case 'R': case '&': case '+':
        case '0': case '1': case '2': case '3': case '4':
        case '5': case '6': case '7': case '8': case '9':
            return fail(ps, open, "recursion is not supported", NULL, NULL);
        case '-':
            if (IS_DIGIT(c2))
                return fail(ps, open, "recursion is not supported", NULL, NULL);
            /* FALLTHROUGH */
        case '^':
            return fail(ps, open, "inline modifiers like (?i) are not "
                        "supported; put the flags after the pattern", NULL,
                        NULL);
        default:
            if (IS_ALPHA(c))
                return fail(ps, open, "inline modifiers like (?i) are not "
                            "supported; put the flags after the pattern",
                            NULL, NULL);
            return fail(ps, open, "unsupported group syntax", NULL, NULL);
        }
    }
    if (++ps->depth > STENCIL_RX_MAX_DEPTH)
        return fail(ps, open, "groups nest deeper than "
                    RX_STR(STENCIL_RX_MAX_DEPTH), NULL, NULL);
    n = parse_alt(ps);
    if (n < 0)
        return -1;
    if (ps->cur >= ps->end || *ps->cur != ')')
        return fail(ps, open, "unmatched '('", NULL, NULL);
    ps->cur++;
    ps->depth--;
    return n;
}

static int parse_atom(rx_parse *ps)
{
    const unsigned char *at = ps->cur;
    uint32_t             cp;
    int                  n;
    switch (*ps->cur) {
    case '(':
        return parse_group(ps);
    case '*': case '+': case '?':
        return fail(ps, at, "quantifier follows nothing", NULL, NULL);
    case '{': {
        unsigned a, b;
        int      inf, r = parse_braces(ps, &a, &b, &inf);
        if (r < 0)
            return -1;
        ps->cur = at;
        return fail(ps, at, r ? "quantifier follows nothing"
                             : "unescaped '{' (write \\{ for a literal brace)",
                    NULL, NULL);
    }
    case '.':
        ps->cur++;
        n = new_node(ps, N_ANY);
        if (n >= 0 && (ps->flags & STENCIL_RX_S))
            ps->w->nodes[n].flags = NF_DOTALL;
        return n;
    case '^':
        ps->cur++;
        return new_assert(ps, (ps->flags & STENCIL_RX_M) ? A_MBOL : A_BOS);
    case '$':
        ps->cur++;
        return new_assert(ps, (ps->flags & STENCIL_RX_M) ? A_MEOL : A_EOSNL);
    case '[':
        return parse_class(ps);
    case '\\':
        return parse_escape(ps);
    }
    if (pat_cp(ps, &cp) < 0)
        return -1;
    return new_char(ps, cp);
}

static int parse_repeat(rx_parse *ps)
{
    const unsigned char *qat;
    unsigned             min = 0, max = 0;
    int                  inf = 0, r, rep, atom = parse_atom(ps);
    if (atom < 0)
        return -1;
    skip_x(ps);  /* /x allows space between an atom and its quantifier */
    qat = ps->cur;
    r = parse_quant(ps, &min, &max, &inf);
    if (r <= 0)
        return r < 0 ? -1 : atom;
    if (ps->w->nodes[atom].type == N_ASSERT)
        return fail(ps, qat, "a quantifier cannot follow an anchor or \\b",
                    NULL, NULL);
    skip_x(ps);  /* and between a quantifier and its ? or + (perl does) */
    if (ps->cur < ps->end && *ps->cur == '+')
        return fail(ps, ps->cur, "possessive quantifiers are not supported",
                    NULL, NULL);
    if (ps->cur < ps->end && *ps->cur == '?')
        ps->cur++;     /* lazy: the same yes/no answer */
    skip_x(ps);
    if (ps->cur < ps->end) {
        unsigned a, b;
        int      i2;
        const unsigned char *save = ps->cur;
        int q2 = (*ps->cur == '*' || *ps->cur == '+' || *ps->cur == '?')
              || (*ps->cur == '{' && parse_braces(ps, &a, &b, &i2) == 1);
        ps->cur = save;
        if (ps->failed)
            return -1;
        if (q2)
            return fail(ps, ps->cur, "nested quantifiers", NULL, NULL);
    }
    rep = new_node(ps, N_REP);
    if (rep < 0)
        return -1;
    ps->w->nodes[rep].first = (int16_t)atom;
    ps->w->nodes[rep].min   = (uint8_t)min;
    ps->w->nodes[rep].max   = (uint8_t)max;
    ps->w->nodes[rep].flags = inf ? NF_INF : 0;
    return rep;
}

static int parse_cat(rx_parse *ps)
{
    int head = NONE, tail = NONE, count = 0, n;
    for (;;) {
        if (skip_filler(ps) < 0)
            return -1;
        if (ps->cur >= ps->end || *ps->cur == '|' || *ps->cur == ')')
            break;
        n = parse_repeat(ps);
        if (n < 0)
            return -1;
        if (tail == NONE)
            head = n;
        else
            ps->w->nodes[tail].next = (int16_t)n;
        tail = n;
        count++;
    }
    if (count == 1)
        return head;
    n = new_node(ps, count ? N_CAT : N_EMPTY);
    if (n >= 0)
        ps->w->nodes[n].first = (int16_t)head;
    return n;
}

static int parse_alt(rx_parse *ps)
{
    int first = parse_cat(ps), alt, tail, n;
    if (first < 0)
        return -1;
    if (ps->cur >= ps->end || *ps->cur != '|')
        return first;
    alt = new_node(ps, N_ALT);
    if (alt < 0)
        return -1;
    ps->w->nodes[alt].first = (int16_t)first;
    tail = first;
    while (ps->cur < ps->end && *ps->cur == '|') {
        ps->cur++;
        n = parse_cat(ps);
        if (n < 0)
            return -1;
        ps->w->nodes[tail].next = (int16_t)n;
        tail = n;
    }
    return alt;
}

/* ---- emission ----------------------------------------------------------------------- */

static int inst(rx_parse *ps, unsigned op, unsigned arg, uint32_t x, uint32_t y)
{
    stencil_rx_inst *ins;
    if (ps->n_insts >= STENCIL_RX_MAX_INSTS)
        return fail(ps, NULL, "regex is too complex (more than "
                    RX_STR(STENCIL_RX_MAX_INSTS) " states)", NULL, NULL);
    ins = &ps->insts[ps->n_insts];
    ins->op  = (uint8_t)op;
    ins->arg = (uint8_t)arg;
    ins->pad = 0;
    ins->x   = x;
    ins->y   = y;
    return (int)ps->n_insts++;
}

static int emit(rx_parse *ps, int n);

static int emit_rep(rx_parse *ps, const stencil_rx_node *node)
{
    unsigned i;
    int      s, child = node->first;
    if (node->flags & NF_INF) {
        if (node->min == 0) {
            /* L: SPLIT body, out; body; JMP L; out: */
            if ((s = inst(ps, OP_SPLIT, 0, 0, 0)) < 0)
                return -1;
            ps->insts[s].x = (uint32_t)s + 1;
            if (emit(ps, child) < 0
                || inst(ps, OP_JMP, 0, (uint32_t)s, 0) < 0)
                return -1;
            ps->insts[s].y = ps->n_insts;
        } else {
            /* min-1 copies, then L: body; SPLIT L, out; out: */
            uint32_t start;
            for (i = 1; i < node->min; i++)
                if (emit(ps, child) < 0)
                    return -1;
            start = ps->n_insts;
            if (emit(ps, child) < 0
                || (s = inst(ps, OP_SPLIT, 0, start, 0)) < 0)
                return -1;
            ps->insts[s].y = (uint32_t)s + 1;
        }
        return 0;
    }
    for (i = 0; i < node->min; i++)
        if (emit(ps, child) < 0)
            return -1;
    {
        /* max-min optional copies, nested: (x(x(x)?)?)? - every skip
         * edge goes to the common end, chained through .y until then */
        uint32_t chain = NOLINK;
        for (i = node->min; i < node->max; i++) {
            if ((s = inst(ps, OP_SPLIT, 0, 0, chain)) < 0)
                return -1;
            ps->insts[s].x = (uint32_t)s + 1;
            chain = (uint32_t)s;
            if (emit(ps, child) < 0)
                return -1;
        }
        while (chain != NOLINK) {
            uint32_t next = ps->insts[chain].y;
            ps->insts[chain].y = ps->n_insts;
            chain = next;
        }
    }
    return 0;
}

static int emit(rx_parse *ps, int n)
{
    const stencil_rx_node *node = &ps->w->nodes[n];
    int                    c;
    if (++ps->visits > MAX_VISITS)
        return fail(ps, NULL, "regex is too complex", NULL, NULL);
    switch (node->type) {
    case N_EMPTY:
        return 0;
    case N_CHAR:
        return inst(ps, (node->flags & NF_FOLD) ? OP_CHARI : OP_CHAR, 0,
                    node->val, 0) < 0 ? -1 : 0;
    case N_ANY:
        return inst(ps, (node->flags & NF_DOTALL) ? OP_ANYNL : OP_ANY, 0, 0, 0)
            < 0 ? -1 : 0;
    case N_CLASS:
        return inst(ps, OP_CLASS, 0, node->val, 0) < 0 ? -1 : 0;
    case N_ASSERT:
        return inst(ps, OP_ASSERT, node->val, 0, 0) < 0 ? -1 : 0;
    case N_CAT:
        for (c = node->first; c != NONE; c = ps->w->nodes[c].next)
            if (emit(ps, c) < 0)
                return -1;
        return 0;
    case N_ALT: {
        /* SPLIT a, next; a; JMP end; next: SPLIT b, next2; ... last; end:
         * the JMPs chain through .x until the end is known */
        uint32_t chain = NOLINK;
        int      s, j;
        for (c = node->first; c != NONE; c = ps->w->nodes[c].next) {
            if (ps->w->nodes[c].next == NONE) {
                if (emit(ps, c) < 0)
                    return -1;
                break;
            }
            if ((s = inst(ps, OP_SPLIT, 0, 0, 0)) < 0)
                return -1;
            ps->insts[s].x = (uint32_t)s + 1;
            if (emit(ps, c) < 0 || (j = inst(ps, OP_JMP, 0, chain, 0)) < 0)
                return -1;
            chain = (uint32_t)j;
            ps->insts[s].y = ps->n_insts;
        }
        while (chain != NOLINK) {
            uint32_t next = ps->insts[chain].x;
            ps->insts[chain].x = ps->n_insts;
            chain = next;
        }
        return 0;
    }
    case N_REP:
        return emit_rep(ps, node);
    }
    return fail(ps, NULL, "internal error: bad regex node", NULL, NULL);
}

/* ---- start-byte prefilter ---------------------------------------------------------------- */

/* the first byte of cp's UTF-8 encoding */
static unsigned utf8_lead(uint32_t cp)
{
    if (cp < 0x80)    return cp;
    if (cp < 0x800)   return 0xC0u | (cp >> 6);
    if (cp < 0x10000) return 0xE0u | (cp >> 12);
    return 0xF0u | ((cp >> 18) & 0x07u);
}

#define PF_SET(set, b) ((set)[(b) >> 5] |= 1u << ((b) & 31))
#define PF_HAS(set, b) (((set)[(b) >> 5] >> ((b) & 31)) & 1u)

/* Which bytes can begin a match? Walk the epsilon paths from the start,
 * passing every assertion (that only widens the set, never wrongly), and
 * collect the first byte each reachable consuming instruction accepts.
 * Off when the start reaches MATCH or '.' without consuming, and for
 * UTF-8 when a continuation byte (0x80-0xBF) could begin a match, since a
 * skip must never land inside a character. */
static void prefilter(stencil_rx *rx, const stencil_rx_inst *insts,
                      const stencil_rx_class *classes)
{
    uint8_t  seen[STENCIL_RX_MAX_INSTS];
    uint16_t stack[2 * STENCIL_RX_MAX_INSTS + 2];
    unsigned sp = 0, m, b, c;
    int      ok = 1;

    memset(rx->pf_set, 0, sizeof rx->pf_set);
    memset(seen, 0, rx->n_insts);
    stack[sp++] = 0;
    while (sp && ok) {
        uint32_t               pc = stack[--sp];
        const stencil_rx_inst *ins = &insts[pc];
        if (seen[pc])
            continue;
        seen[pc] = 1;
        switch (ins->op) {
        case OP_JMP:
            stack[sp++] = (uint16_t)ins->x;
            break;
        case OP_SPLIT:
            stack[sp++] = (uint16_t)ins->y;
            stack[sp++] = (uint16_t)ins->x;
            break;
        case OP_ASSERT:
            stack[sp++] = (uint16_t)(pc + 1);
            break;
        case OP_MATCH:
        case OP_ANY:
        case OP_ANYNL:
            ok = 0;
            break;
        case OP_CHAR:
            if (ins->x < 256)
                PF_SET(rx->pf_set[0], ins->x);
            PF_SET(rx->pf_set[1], utf8_lead(ins->x));
            break;
        case OP_CHARI:
            for (m = 0; m < 2; m++) {
                PF_SET(rx->pf_set[m], ins->x);
                PF_SET(rx->pf_set[m], ins->x - 32);
            }
            break;
        case OP_CLASS: {
            /* a word at a time: the class's bytes 0..255 (complemented
             * if negated) for latin-1 subjects; for UTF-8, its ASCII part,
             * plus every byte from 0x80 if it can match above 0x7F at all */
            const stencil_rx_class *cls = &classes[ins->x];
            uint32_t inv  = cls->neg ? 0xFFFFFFFFu : 0;
            int      high = cls->neg || cls->n_ranges;
            for (c = 0; c < 8; c++) {
                uint32_t w = cls->bits[c] ^ inv;
                rx->pf_set[0][c] |= w;
                if (c < 4)
                    rx->pf_set[1][c] |= w;
                else if (w)
                    high = 1;
            }
            if (high)
                for (c = 4; c < 8; c++)
                    rx->pf_set[1][c] = 0xFFFFFFFFu;
            break;
        }
        }
    }
    for (m = 0; m < 2; m++) {
        /* a single byte (memchr) if exactly one bit is set in the set */
        int      words = 0, one = -1;
        uint32_t w = 0;
        rx->pf_ok[m] = (uint8_t)ok;
        for (b = 0; b < 8; b++)
            if (rx->pf_set[m][b]) {
                words++;
                w   = rx->pf_set[m][b];
                one = (int)b;
            }
        if (words == 1 && (w & (w - 1)) == 0) {
            b = 0;
            while (!(w & 1u)) {
                w >>= 1;
                b++;
            }
            one = one * 32 + (int)b;
        } else {
            one = -1;
        }
        rx->pf_one[m] = (int16_t)one;
    }
    /* UTF-8: a continuation byte (0x80-0xBF, words 4 and 5) that could
     * begin a match would let a skip land inside a character */
    if (rx->pf_set[1][4] || rx->pf_set[1][5])
        rx->pf_ok[1] = 0;
    rx->pf_pad = 0;
}

/* ---- compile ------------------------------------------------------------------------- */

const stencil_rx *stencil_rx_compile(const char *pat, size_t len,
                                     int pat_utf8, unsigned flags,
                                     stencil_rx_work *w, stencil_rx_err *err)
{
    rx_parse         ps;
    stencil_rx *rx = &w->out.rx;
    int         root, i;

    memset(&ps, 0, sizeof ps);
    ps.pat   = ps.cur = (const unsigned char *)pat;
    ps.end   = ps.pat + len;
    ps.utf8  = pat_utf8 ? 1 : 0;
    ps.flags = flags;
    ps.w     = w;
    ps.err   = err;
    for (i = 0; i < 6; i++)
        ps.shorthand[i] = -1;
    err->at     = 0;
    err->msg[0] = '\0';

    if (flags & ~(STENCIL_RX_I | STENCIL_RX_M | STENCIL_RX_S | STENCIL_RX_X)) {
        fail(&ps, NULL, "unknown regex flag", NULL, NULL);
        return NULL;
    }
    if (len > STENCIL_RX_MAX_PATTERN) {
        fail(&ps, NULL, "regex is longer than "
             RX_STR(STENCIL_RX_MAX_PATTERN) " bytes", NULL, NULL);
        return NULL;
    }

    root = parse_alt(&ps);
    if (root >= 0 && ps.cur < ps.end)
        fail(&ps, ps.cur, "unmatched ')'", NULL, NULL);   /* parse_alt stops at ')' */
    if (ps.failed)
        return NULL;

    /* layout: header | classes | ranges | instructions (emitted in place) */
    rx->classes_off = (uint32_t)sizeof(stencil_rx);
    rx->ranges_off  = rx->classes_off
                    + (uint32_t)(ps.n_classes * sizeof(stencil_rx_class));
    rx->insts_off   = rx->ranges_off
                    + (uint32_t)(ps.n_ranges * sizeof(stencil_rx_range));
    if (ps.n_classes)
        memcpy((char *)rx + rx->classes_off, w->classes,
               ps.n_classes * sizeof(stencil_rx_class));
    if (ps.n_ranges)
        memcpy((char *)rx + rx->ranges_off, w->ranges,
               ps.n_ranges * sizeof(stencil_rx_range));
    ps.insts = (stencil_rx_inst *)((char *)rx + rx->insts_off);

    if (emit(&ps, root) < 0 || inst(&ps, OP_MATCH, 0, 0, 0) < 0)
        return NULL;

    rx->n_insts   = (uint16_t)ps.n_insts;
    rx->n_classes = (uint16_t)ps.n_classes;
    rx->n_ranges  = (uint16_t)ps.n_ranges;
    rx->anchored  = (uint16_t)(ps.insts[0].op == OP_ASSERT
                               && ps.insts[0].arg == A_BOS);
    rx->size      = rx->insts_off
                  + (uint32_t)(ps.n_insts * sizeof(stencil_rx_inst));
    prefilter(rx, ps.insts,
              (const stencil_rx_class *)((char *)rx + rx->classes_off));
    return rx;
}

/* ---- match --------------------------------------------------------------------------- */

#define RX_STACK (2 * STENCIL_RX_MAX_INSTS + 2)

typedef struct rx_sim {
    const stencil_rx_inst  *insts;
    const stencil_rx_class *classes;
    const stencil_rx_range *ranges;
    const unsigned char    *s;
    size_t                  len;
    uint32_t                gen;
    uint32_t                mark[STENCIL_RX_MAX_INSTS]; /* == gen: visited */
    uint16_t                stack[RX_STACK];
} rx_sim;

static int assert_ok(unsigned kind, const unsigned char *s, size_t len,
                     size_t pos)
{
    /* Byte tests are exact here even for UTF-8: \n and the ASCII word
     * characters are single bytes, and no byte of a multi-byte character
     * is either. */
    int before, after;
    switch (kind) {
    case A_BOS:   return pos == 0;
    case A_MBOL:  return pos == 0 || (s[pos - 1] == '\n' && pos < len);
    case A_EOS:   return pos == len;
    case A_EOSNL: return pos == len || (pos + 1 == len && s[pos] == '\n');
    case A_MEOL:  return pos == len || s[pos] == '\n';
    }
    before = pos > 0 && IS_WORD(s[pos - 1]);
    after  = pos < len && IS_WORD(s[pos]);
    return (before != after) == (kind == A_WORDB);
}

static int class_has(const rx_sim *sim, const stencil_rx_class *cls, uint32_t cp)
{
    int found = 0;
    if (cp < 256) {
        found = (int)BIT_HAS(cls, cp);
    } else {
        const stencil_rx_range *r = sim->ranges + cls->range_idx;
        unsigned                i;
        for (i = 0; i < cls->n_ranges; i++)
            if (cp >= r[i].lo && cp <= r[i].hi) {
                found = 1;
                break;
            }
    }
    return found ^ (cls->neg ? 1 : 0);
}

static int step_ok(const rx_sim *sim, const stencil_rx_inst *ins, uint32_t cp)
{
    switch (ins->op) {
    case OP_CHAR:  return cp == ins->x;
    case OP_CHARI: return (IS_UPPER(cp) ? cp | 0x20u : cp) == ins->x;
    case OP_ANY:   return cp != '\n';
    case OP_ANYNL: return 1;
    case OP_CLASS: return class_has(sim, &sim->classes[ins->x], cp);
    }
    return 0;
}

/* Add pc and everything reachable from it by epsilon moves at position
 * `pos` to the list; iterative, each state at most once per generation.
 * Returns 1 if MATCH is reachable. */
static int closure(rx_sim *sim, uint32_t pc0, size_t pos, uint16_t *list,
                   unsigned *n)
{
    unsigned sp = 0;
    sim->stack[sp++] = (uint16_t)pc0;
    while (sp) {
        uint32_t               pc = sim->stack[--sp];
        const stencil_rx_inst *ins;
        if (sim->mark[pc] == sim->gen)
            continue;
        sim->mark[pc] = sim->gen;
        ins = &sim->insts[pc];
        switch (ins->op) {
        case OP_JMP:
            sim->stack[sp++] = (uint16_t)ins->x;
            break;
        case OP_SPLIT:
            sim->stack[sp++] = (uint16_t)ins->y;
            sim->stack[sp++] = (uint16_t)ins->x;
            break;
        case OP_ASSERT:
            if (assert_ok(ins->arg, sim->s, sim->len, pos))
                sim->stack[sp++] = (uint16_t)(pc + 1);
            break;
        case OP_MATCH:
            return 1;
        default:
            list[(*n)++] = (uint16_t)pc;
        }
    }
    return 0;
}

/* Start a fresh visited-set generation (marks equal to gen are visited). */
static void sim_new_gen(rx_sim *sim, unsigned n_insts)
{
    if (++sim->gen == 0) {
        memset(sim->mark, 0, n_insts * sizeof sim->mark[0]);
        sim->gen = 1;
    }
}

/* The first position >= from whose byte can begin a match (prefilter on),
 * or len if there is none. memchr when the set is a single byte. */
static size_t pf_next(const stencil_rx *rx, int m, const unsigned char *s,
                      size_t len, size_t from)
{
    const uint32_t *set = rx->pf_set[m];
    if (from >= len)
        return len;
    if (rx->pf_one[m] >= 0) {
        const unsigned char *hit = (const unsigned char *)
            memchr(s + from, rx->pf_one[m], len - from);
        return hit ? (size_t)(hit - s) : len;
    }
    while (from < len && !PF_HAS(set, s[from]))
        from++;
    return from;
}

int stencil_rx_match(const stencil_rx *rx, const char *str, size_t len,
                     int s_utf8)
{
    rx_sim    sim;
    uint16_t  la[STENCIL_RX_MAX_INSTS], lb[STENCIL_RX_MAX_INSTS];
    uint16_t *cl = la, *nl = lb, *tl;   /* current and next state lists */
    unsigned  cn = 0, nn;
    size_t    pos = 0;
    int       enc = s_utf8 ? 1 : 0;     /* prefilter set for this encoding */
    int       pf;

    sim.insts   = (const stencil_rx_inst *)((const char *)rx + rx->insts_off);
    sim.classes = (const stencil_rx_class *)((const char *)rx
                                             + rx->classes_off);
    sim.ranges  = (const stencil_rx_range *)((const char *)rx
                                             + rx->ranges_off);
    sim.s       = (const unsigned char *)str;
    sim.len     = len;
    memset(sim.mark, 0, rx->n_insts * sizeof sim.mark[0]);
    sim.gen     = 1;

    pf = rx->pf_ok[enc] && !rx->anchored;
    if (pf) {
        /* a match consumes its start byte: no possible start, no match */
        pos = pf_next(rx, enc, sim.s, len, 0);
        if (pos >= len)
            return 0;
    }
    if (closure(&sim, 0, pos, cl, &cn))
        return 1;
    while (pos < len) {
        uint32_t cp;
        size_t   npos;
        unsigned i;
        if (cn == 0 && rx->anchored)
            return 0;
        /* decode the character at pos */
        if (!s_utf8 || sim.s[pos] < 0x80) {
            cp   = sim.s[pos];
            npos = pos + 1;
        } else {
            int nbytes = u8_decode(sim.s + pos, len - pos, &cp);
            if (nbytes) {
                npos = pos + (size_t)nbytes;
            } else {
                cp   = BADCP | sim.s[pos];
                npos = pos + 1;
            }
        }
        sim_new_gen(&sim, rx->n_insts);
        nn = 0;
        for (i = 0; i < cn; i++)
            if (step_ok(&sim, &sim.insts[cl[i]], cp)
                && closure(&sim, (uint32_t)cl[i] + 1, npos, nl, &nn))
                return 1;
        if (!rx->anchored) {
            if (pf && nn == 0) {
                /* no state survived: skip to the next byte a match can
                 * begin with */
                size_t np = pf_next(rx, enc, sim.s, len, npos);
                if (np >= len)
                    return 0;
                if (np != npos) {
                    /* the marks made at npos must not hide states at np:
                     * an assertion that failed there may hold here */
                    npos = np;
                    sim_new_gen(&sim, rx->n_insts);
                }
            }
            if (closure(&sim, 0, npos, nl, &nn))
                return 1;
        }
        tl = cl; cl = nl; nl = tl;
        cn = nn;
        pos = npos;
    }
    return 0;
}
