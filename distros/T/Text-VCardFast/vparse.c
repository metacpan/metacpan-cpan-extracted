/* vparse.c : fast vcard parser */

#include <stdint.h>
#include <string.h>

#include "vparse.h"

#define LC(s) do { char *p; for (p = s; *p; p++) if (*p >= 'A' && *p <= 'Z') *p += ('a' - 'A'); } while (0)

/* returns non-zero if out of memory, leaving the buffer as it was.
 * The size doubles, so a long value costs a few reallocs, not one per
 * kilobyte (which made copying quadratic) */
static int _buf_ensure(struct buf *buf, size_t n)
{
    size_t need = buf->len + n;
    size_t newalloc = buf->alloc ? buf->alloc : 32;
    char *s;

    if (need <= buf->alloc)
        return 0;

    while (newalloc < need) {
        if (newalloc > SIZE_MAX / 2)
            return -1;
        newalloc *= 2;
    }

    s = realloc(buf->s, newalloc);
    if (!s)
        return -1;
    buf->s = s;
    buf->alloc = newalloc;
    return 0;
}

static int buf_putc(struct buf *buf, char c)
{
    if (buf->alloc < buf->len + 1 && _buf_ensure(buf, 1))
        return -1;
    buf->s[buf->len++] = c;
    return 0;
}


static void buf_free(struct buf *buf)
{
    free(buf->s);
    buf->s = NULL;
    buf->len = buf->alloc = 0;
}

/* ARENA: everything the parser makes (nodes and strings) comes from a few
 * large chunks, all freed together by vparse_free: one malloc per chunk
 * instead of several per property, and no tree walk to free them */

struct vparse_chunk {
    struct vparse_chunk *next;
    size_t size;
    size_t used;
    /* the data follows, aligned for any of the structs */
};

#define ARENA_ALIGN 16
#define CHUNK_HEADER ((sizeof(struct vparse_chunk) + ARENA_ALIGN - 1) & ~(size_t)(ARENA_ALIGN - 1))
/* (with both set to 1 every allocation gets its own chunk, so ASan sees an
 * overflow of any of them) */
#ifndef ARENA_MIN
#define ARENA_MIN 4096
#define ARENA_MAX (1024 * 1024)
#endif

/* NULL if out of memory */
static void *_arena_alloc(struct vparse_state *state, size_t n, size_t align)
{
    struct vparse_chunk *chunk = state->arena;
    size_t at;

    if (chunk) {
        at = (chunk->used + align - 1) & ~(align - 1);
        if (at <= chunk->size && n <= chunk->size - at) {
            chunk->used = at + n;
            return (char *)chunk + CHUNK_HEADER + at;
        }
    }

    {
        /* each chunk twice the last, up to ARENA_MAX; an allocation too
         * big for that gets a chunk of its own */
        size_t size = chunk ? chunk->size * 2 : ARENA_MIN;
        if (size > ARENA_MAX)
            size = ARENA_MAX;
        if (size < n)
            size = n;
        if (size > SIZE_MAX - CHUNK_HEADER)
            return NULL;
        chunk = malloc(CHUNK_HEADER + size);
        if (!chunk)
            return NULL;
        chunk->size = size;
        chunk->used = n;
        if (state->arena && size == n && state->arena->size - state->arena->used >= ARENA_MIN) {
            /* a big one-off: keep filling the current chunk after it */
            chunk->next = state->arena->next;
            state->arena->next = chunk;
        }
        else {
            chunk->next = state->arena;
            state->arena = chunk;
        }
        return (char *)chunk + CHUNK_HEADER;
    }
}

static void *_arena_zalloc(struct vparse_state *state, size_t n)
{
    void *p = _arena_alloc(state, n, sizeof(void *));
    if (p)
        memset(p, 0, n);
    return p;
}

static char *_arena_strndup(struct vparse_state *state, const char *s, size_t n)
{
    char *ret = _arena_alloc(state, n + 1, 1);
    if (!ret)
        return NULL;
    if (n)
        memcpy(ret, s, n);
    ret[n] = '\0';
    return ret;
}

static void _arena_free(struct vparse_state *state)
{
    struct vparse_chunk *chunk, *next;

    for (chunk = state->arena; chunk; chunk = next) {
        next = chunk->next;
        free(chunk);
    }
    state->arena = NULL;
}


#define NOTESTART() state->itemstart = state->p
/* each of these returns PE_NOMEM from the calling function if an
 * allocation fails; whatever was made so far is held by the state or
 * the tree, and freed with it */
#define MAKE(X, Y) do { if (!((X) = _arena_zalloc(state, sizeof(struct Y)))) return PE_NOMEM; } while (0)
#define PUTC(C) do { if (buf_putc(&state->buf, (C))) return PE_NOMEM; } while (0)
#define DUP(X, E) do { if (!((X) = (E))) return PE_NOMEM; } while (0)
/* the buffer as a name: lower-cased, and of a length a hash key can have */
#define TAKENAME(X) do { if (state->buf.len > VPARSE_MAX_NAME) return PE_NAME_TOO_LONG; DUP((X), _buf_take(state, 1)); } while (0)
#define INC(I) state->p += I

/* RUNS: in each kind of token most characters need no more than copying.
 * These tables mark, for each, the characters its switch handles (and the
 * NUL that ends the input): everything up to the next of those is copied
 * in one go */
#define STOPS_COMMON ['\0'] = 1, ['\r'] = 1, ['\n'] = 1
static const unsigned char stop_value[256] = { STOPS_COMMON, ['\\'] = 1 };
static const unsigned char stop_multivalue[256] = { STOPS_COMMON, ['\\'] = 1, [';'] = 1 };
static const unsigned char stop_paramvalue[256] = { STOPS_COMMON, ['\\'] = 1, ['^'] = 1,
    ['"'] = 1, [':'] = 1, [';'] = 1, [','] = 1 };
static const unsigned char stop_quoted[256] = { STOPS_COMMON, ['\\'] = 1, ['^'] = 1,
    ['"'] = 1, [','] = 1 };
static const unsigned char stop_paramkey[256] = { STOPS_COMMON, ['='] = 1, [';'] = 1, [':'] = 1 };
static const unsigned char stop_name[256] = { STOPS_COMMON, [':'] = 1, [';'] = 1, ['.'] = 1 };

/* copy the character at state->p, and every one after it up to the next
 * in stop, to the buffer; non-zero if out of memory */
static int _put_run(struct vparse_state *state, const unsigned char *stop)
{
    const char *q = state->p + 1;
    size_t n;

    while (!stop[(unsigned char)*q])
        q++;
    n = q - state->p;
    if (state->buf.alloc < state->buf.len + n && _buf_ensure(&state->buf, n))
        return -1;
    memcpy(state->buf.s + state->buf.len, state->p, n);
    state->buf.len += n;
    state->p = q;
    return 0;
}
#define PUTRUN(STOP) do { if (_put_run(state, (STOP))) return PE_NOMEM; } while (0)

/* the buffer as a string in the arena (NULL if out of memory), leaving
 * the buffer empty for the next one */
static char *_buf_take(struct vparse_state *state, int lower)
{
    char *ret = _arena_strndup(state, state->buf.s, state->buf.len);
    state->taken = state->buf.len;
    if (ret && lower)
        LC(ret);
    state->buf.len = 0;
    return ret;
}

/* just leaves it on the buffer */
static int _parse_param_quoted(struct vparse_state *state, int multiparam)
{
    NOTESTART();

    while (*state->p) {
        switch (*state->p) {
        case '"':
            INC(1);
            return 0;

        /* normal backslash quoting - NOTE, not strictly RFC complient,
         * but I figure anyone who generates one PROBABLY meant to escape
         * the next character because it's so common, and LABEL definitely
         * allows \n, so we have to handle that anyway */
        case '\\':
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_QSTRING_EOL;
                INC(2);
            }
            if (!state->p[1])
                return PE_BACKQUOTE_EOF;
            if (state->p[1] == 'n' || state->p[1] == 'N')
                PUTC('\n');
            else
                PUTC(state->p[1]);
            INC(2);
            break;

        /* special value quoting for doublequote and endline (RFC 6868) */
        case '^':
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_QSTRING_EOL;
                INC(2);
            }
            if (state->p[1] == '\'') {
                PUTC('"');
                INC(2);
            }
            else if (state->p[1] == 'n') { /* only lower case per the RFC */
                PUTC('\n');
                INC(2);
            }
            else if (state->p[1] == '^') {
                PUTC('^');
                INC(2);
            }
            else {
                PUTC('^');
                INC(1); /* treat next char normally */
            }
            break;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] != ' ' && state->p[1] != '\t')
                return PE_QSTRING_EOL;
            INC(2);
            break;

        case ',':
            if (multiparam)
                return PE_QSTRING_COMMA;
            PUTRUN(stop_quoted); /* not special: as default */
            break;

        default:
            PUTRUN(stop_quoted);
            break;
        }
    }

    return PE_QSTRING_EOF;
}

static int _parse_param_key(struct vparse_state *state, int *haseq)
{
    *haseq = 0;

    while (*state->p) {
        switch (*state->p) {
        case '=':
            TAKENAME(state->param->name);
            *haseq = 1;
            INC(1);
            return 0;

        case ';': /* vcard 2.1 parameter with no value */
        case ':':
            if (state->barekeys) {
                TAKENAME(state->param->name);
            }
            else {
                DUP(state->param->name, _arena_strndup(state, "type", 4));
                DUP(state->param->value, _buf_take(state, 0));
                state->param->valuelen = state->taken;
            }
            /* no INC - we need to see this char up a layer */
            return 0;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] != ' ' && state->p[1] != '\t')
                return PE_KEY_EOL;
            INC(2);
            break;

        /* XXX - check exact legal set? */
        default:
            PUTRUN(stop_paramkey);
            break;
        }
    }

    return PE_KEY_EOF;
}

/* close the current parameter (with the buffer as its value if haseq)
 * and start another of the same name, for a multiparam comma */
static int _next_multiparam(struct vparse_state *state,
                            struct vparse_param ***paramp, int haseq)
{
    struct vparse_param *next;

    if (haseq) {
        DUP(state->param->value, _buf_take(state, 0));
        state->param->valuelen = state->taken;
    }
    MAKE(next, vparse_param);
    /* names are never written to once made, so they can share */
    next->name = state->param->name;
    **paramp = state->param;
    *paramp = &state->param->next;
    state->param = next;
    return 0;
}

static int _parse_entry_params(struct vparse_state *state)
{
    struct vparse_param **paramp = &state->entry->params;
    struct vparse_list *item;
    int multiparam = 0;
    int haseq = 0;
    int r;

repeat:
    multiparam = 0;
    haseq = 0;
    MAKE(state->param, vparse_param);

    NOTESTART();

    r = _parse_param_key(state, &haseq);
    if (r) return r;

    for (item = state->multiparam; item; item = item->next) {
        if (!strcmp(state->param->name, item->s)) {
            multiparam = 1;
            break;
        }
    }

    /* now get the value */
    while (*state->p) {
        switch (*state->p) {
        case '\\': /* normal backslash quoting */
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_PARAMVALUE_EOL;
                INC(2);
            }
            if (!state->p[1])
                return PE_BACKQUOTE_EOF;
            if (state->p[1] == 'n' || state->p[1] == 'N')
                PUTC('\n');
            else
                PUTC(state->p[1]);
            INC(2);
            break;

        case '^': /* special value quoting for doublequote (RFC 6868) */
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_PARAMVALUE_EOL;
                INC(2);
            }
            if (state->p[1] == '\'') {
                PUTC('"');
                INC(2);
            }
            else if (state->p[1] == 'n') {
                PUTC('\n');
                INC(2);
            }
            else if (state->p[1] == '^') {
                PUTC('^');
                INC(2);
            }
            else {
                PUTC('^');
                INC(1); /* treat next char normally */
            }
            break;

        case '"':
            INC(1);
            loop:
            r = _parse_param_quoted(state, multiparam);
            if (r == PE_QSTRING_COMMA) {
                r = _next_multiparam(state, &paramp, /*haseq*/1);
                if (r) return r;
                INC(1);
                goto loop;
            }
            if (r) return r;
            break;

        case ':':
            /* done - all parameters parsed */
            if (haseq) {
                DUP(state->param->value, _buf_take(state, 0));
                state->param->valuelen = state->taken;
            }
            *paramp = state->param;
            state->param = NULL;
            INC(1);
            return 0;

        case ';':
            /* another parameter to parse */
            if (haseq) {
                DUP(state->param->value, _buf_take(state, 0));
                state->param->valuelen = state->taken;
            }
            *paramp = state->param;
            paramp = &state->param->next;
            INC(1);
            goto repeat;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] != ' ' && state->p[1] != '\t')
                return PE_PARAMVALUE_EOL;
            INC(2);
            break;

        case ',':
            if (multiparam) {
                r = _next_multiparam(state, &paramp, haseq);
                if (r) return r;
                INC(1);
            }
            else {
                PUTRUN(stop_paramvalue); /* not special: as default */
            }
            break;

        default:
            PUTRUN(stop_paramvalue);
            break;
        }
    }

    return PE_PARAMVALUE_EOF;
}

static int _parse_entry_key(struct vparse_state *state)
{
    NOTESTART();

    while (*state->p) {
        switch (*state->p) {
        case ':':
            TAKENAME(state->entry->name);
            INC(1);
            return 0;

        case ';':
            TAKENAME(state->entry->name);
            INC(1);
            return _parse_entry_params(state);

        case '.':
            if (state->entry->group)
                return PE_ENTRY_MULTIGROUP;
            TAKENAME(state->entry->group);
            INC(1);
            break;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            /* (blank lines before an entry were skipped by _parse_vcard) */
            if (state->p[1] != ' ' && state->p[1] != '\t')
                return PE_NAME_EOL;
            INC(2);
            break;

        default:
            PUTRUN(stop_name);
            break;
        }
    }

    return PE_NAME_EOF;
}

static int _parse_entry_multivalue(struct vparse_state *state)
{
    struct vparse_list **valp = &state->entry->v.values;

    state->entry->multivalue = 1;

    NOTESTART();

repeat:
    MAKE(state->value, vparse_list);

    while (*state->p) {
        switch (*state->p) {
        /* only one type of quoting */
        case '\\':
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_BACKQUOTE_EOF;
                INC(2);
            }
            if (!state->p[1])
                return PE_BACKQUOTE_EOF;
            if (state->p[1] == 'n' || state->p[1] == 'N')
                PUTC('\n');
            else
                PUTC(state->p[1]);
            INC(2);
            break;

        case ';':
            DUP(state->value->s, _buf_take(state, 0));
            state->value->len = state->taken;
            *valp = state->value;
            valp = &state->value->next;
            INC(1);
            goto repeat;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] == ' ' || state->p[1] == '\t') {/* wrapped line */
                INC(2);
                break;
            }
            /* otherwise it's the end of the value */
            INC(1);
            goto out;

        default:
            PUTRUN(stop_multivalue);
            break;
        }
    }

out:
    /* reaching the end of the file isn't a failure here,
     * it's just another type of end-of-value */
    DUP(state->value->s, _buf_take(state, 0));
    state->value->len = state->taken;
    *valp = state->value;
    state->value = NULL;
    return 0;
}

static int _parse_entry_value(struct vparse_state *state)
{
    struct vparse_list *item;

    for (item = state->multival; item; item = item->next)
        if (!strcmp(state->entry->name, item->s))
            return _parse_entry_multivalue(state);

    NOTESTART();

    while (*state->p) {
        switch (*state->p) {
        /* only one type of quoting */
        case '\\':
            /* seen in the wild - \n split by line wrapping: skip every
             * fold (and CR) up to the escaped character */
            while (state->p[1] == '\r' || state->p[1] == '\n') {
                if (state->p[1] == '\r') {
                    INC(1);
                    continue;
                }
                if (state->p[2] != ' ' && state->p[2] != '\t')
                    return PE_BACKQUOTE_EOF;
                INC(2);
            }
            if (!state->p[1])
                return PE_BACKQUOTE_EOF;

            if (state->p[1] == 'n' || state->p[1] == 'N')
                PUTC('\n');
            else
                PUTC(state->p[1]);
            INC(2);
            break;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] == ' ' || state->p[1] == '\t') {/* wrapped line */
                INC(2);
                break;
            }
            /* otherwise it's the end of the value */
            INC(1);
            goto out;

        default:
            PUTRUN(stop_value);
            break;
        }
    }

out:
    /* reaching the end of the file isn't a failure here,
     * it's just another type of end-of-value */
    DUP(state->entry->v.value, _buf_take(state, 0));
    state->entry->valuelen = state->taken;
    return 0;
}

static int _parse_entry(struct vparse_state *state)
{
    int r = _parse_entry_key(state);
    if (r) return r;
    return _parse_entry_value(state);
}

static int _parse_vcard(struct vparse_state *state, struct vparse_card *card, int only_one, int depth)
{
    struct vparse_card **subp = &card->objects;
    struct vparse_entry **entryp = &card->properties;
    struct vparse_card *sub;
    const char *cardstart = state->p;
    const char *entrystart;
    int r;

    while (*state->p) {
        /* whitespace is very skippable before AND afterwards */
        if (*state->p == '\r' || *state->p == '\n' || *state->p == ' ' || *state->p == '\t') {
            INC(1);
            continue;
        }

        entrystart = state->p;

        MAKE(state->entry, vparse_entry);

        r = _parse_entry(state);
        if (r) return r;

        if (!strcmp(state->entry->name, "begin")) {
            /* shouldn't be any params */
            if (state->entry->params) {
                state->itemstart = entrystart;
                return PE_BEGIN_PARAMS;
            }
            /* nor a group: BEGIN is a literal line in every RFC, and
             * a second spelling of it only helps things that scan
             * for component boundaries disagree with this parser */
            if (state->entry->group) {
                state->itemstart = entrystart;
                return PE_BEGIN_GROUP;
            }
            /* only possible if some idiot passes 'begin' as
             * multivalue field name */
            if (state->entry->multivalue) {
                state->itemstart = entrystart;
                return PE_BEGIN_PARAMS;
            }

            if (depth >= state->max_depth) {
                state->itemstart = entrystart;
                return PE_NESTING_TOO_DEEP;
            }

            MAKE(sub, vparse_card);
            /* we must stitch it in first, because state won't hold it */
            *subp = sub;
            subp = &sub->next;
            /* the BEGIN entry is dropped, but its value lives on in the
             * arena as the type */
            sub->type = state->entry->v.value;
            LC(sub->type);
            state->entry = NULL;
            r = _parse_vcard(state, sub, /*only_one*/0, depth + 1);
            if (r) return r;
            if (only_one) return 0;
        }
        else if (!strcmp(state->entry->name, "end")) {
            /* shouldn't be any params */
            if (state->entry->params) {
                state->itemstart = entrystart;
                return PE_BEGIN_PARAMS;
            }
            if (state->entry->group) {
                state->itemstart = entrystart;
                return PE_BEGIN_GROUP;
            }
            /* only possible if some idiot passes 'end' as
             * multivalue field name */
            if (state->entry->multivalue) {
                state->itemstart = entrystart;
                return PE_BEGIN_PARAMS;
            }

            /* lower-cased as the type was (ASCII only, as the Perl parser
             * does): strcasecmp would follow the locale */
            LC(state->entry->v.value);
            if (!card->type || strcmp(state->entry->v.value, card->type)) {
                /* special case mismatched card, the "start" was the start of
                 * the card */
                state->itemstart = cardstart;
                return PE_MISMATCHED_CARD;
            }

            state->entry = NULL;

            return 0;
        }
        else {
            /* it's a parameter on this one */
            *entryp = state->entry;
            entryp = &state->entry->next;
            state->entry = NULL;
        }
    }

    if (card->type)
        return PE_FINISHED_EARLY;

    return 0;
}

/* PUBLIC API */

int vparse_parse(struct vparse_state *state, int only_one)
{
    /* before anything can fail: an error's position is worked out from it */
    state->p = state->itemstart = state->base;

    MAKE(state->card, vparse_card);

    if (state->max_depth <= 0)
        state->max_depth = VPARSE_DEFAULT_MAX_DEPTH;
    if (state->max_depth > VPARSE_HARD_MAX_DEPTH)
        state->max_depth = VPARSE_HARD_MAX_DEPTH;

    /* don't parse trailing non-whitespace */
    return _parse_vcard(state, state->card, only_one, 0);
}

int vparse_add_list(struct vparse_list ***tailp, const char *s)
{
    size_t size = strlen(s) + 1;
    struct vparse_list *item = calloc(1, sizeof(struct vparse_list));
    if (!item)
        return -1;
    **tailp = item;
    *tailp = &item->next;
    item->s = malloc(size); /* C99 has no strdup */
    if (!item->s)
        return -1;
    memcpy(item->s, s, size);
    return 0;
}

void vparse_free_list(struct vparse_list *list)
{
    struct vparse_list *next;

    for (; list; list = next) {
        next = list->next;
        free(list->s);
        free(list);
    }
}

void vparse_free(struct vparse_state *state)
{
    buf_free(&state->buf);
    /* the tree, and anything half made, are all in the arena */
    _arena_free(state);
    vparse_free_list(state->multival);
    vparse_free_list(state->multiparam);

    memset(state, 0, sizeof(struct vparse_state));
}

void vparse_fillpos(struct vparse_state *state, struct vparse_errorpos *pos)
{
    size_t l = 1;
    size_t c = 0;
    const char *p;

    memset(pos, 0, sizeof(struct vparse_errorpos));

    pos->errorpos = state->p - state->base;
    pos->startpos = state->itemstart - state->base;

    for (p = state->base; p < state->p; p++) {
        if (*p == '\n') {
            l++;
            c = 0;
        }
        else {
            c++;
        }
        if (p == state->itemstart) {
            pos->startline = l;
            pos->startchar = c;
        }
    }

    pos->errorline = l;
    pos->errorchar = c;
}

const char *vparse_errstr(int err)
{
    switch(err) {
    case PE_BACKQUOTE_EOF:
        return "EOF after backslash";
    case PE_BEGIN_PARAMS:
        return "Params on BEGIN field";
    case PE_ENTRY_MULTIGROUP:
        return "Multiple group levels in property name";
    case PE_FINISHED_EARLY:
        return "VCard not completed";
    case PE_KEY_EOF:
        return "End of data while parsing parameter key";
    case PE_KEY_EOL:
        return "End of line while parsing parameter key";
    case PE_MISMATCHED_CARD:
        return "Closed a different card name than opened";
    case PE_NAME_EOF:
        return "End of data while parsing entry name";
    case PE_NAME_EOL:
        return "End of line while parsing entry name";
    case PE_PARAMVALUE_EOF:
        return "End of data while parsing parameter value";
    case PE_PARAMVALUE_EOL:
        return "End of line while parsing parameter value";
    case PE_QSTRING_EOF:
        return "End of data while parsing quoted value";
    case PE_QSTRING_EOL:
        return "End of line while parsing quoted value";
    case PE_NESTING_TOO_DEEP:
        return "Components nested too deep";
    case PE_BEGIN_GROUP:
        return "Group on BEGIN or END field";
    case PE_NAME_TOO_LONG:
        return "Name too long";
    case PE_NOMEM:
        return "Out of memory";
    }
    return "Unknown error";
}
