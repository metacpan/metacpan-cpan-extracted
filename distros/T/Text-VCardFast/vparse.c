/* vparse.c : fast vcard parser */

#include <ctype.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <fcntl.h>

#include "vparse.h"

static int strcmpsafe(const char *a, const char *b)
{
   if (!a) a = "";
   if (!b) b = "";
   return strcmp(a, b);
}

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

/* NULL if out of memory */
static char *buf_dup_cstring(struct buf *buf)
{
    char *ret = malloc(buf->len + 1);
    if (!ret)
        return NULL;
    /* buf->s is NULL until the first character */
    if (buf->len)
        memcpy(ret, buf->s, buf->len);
    ret[buf->len] = '\0';
    /* more space efficient than returning overlength buffers, and
     * you would just wind up mallocing another buffer anyway */
    buf->len = 0;
    return ret;
}

static char *buf_dup_lcstring(struct buf *buf)
{
    char *ret = buf_dup_cstring(buf);
    if (ret)
        LC(ret);
    return ret;
}

static void buf_free(struct buf *buf)
{
    free(buf->s);
    buf->s = NULL;
    buf->len = buf->alloc = 0;
}


#define NOTESTART() state->itemstart = state->p
/* each of these returns PE_NOMEM from the calling function if an
 * allocation fails; whatever was made so far is held by the state or
 * the tree, and freed with it */
#define MAKE(X, Y) do { if (!((X) = calloc(1, sizeof(struct Y)))) return PE_NOMEM; } while (0)
#define PUTC(C) do { if (buf_putc(&state->buf, (C))) return PE_NOMEM; } while (0)
#define DUP(X, E) do { if (!((X) = (E))) return PE_NOMEM; } while (0)
#define INC(I) state->p += I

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
            /* or fall through, comma isn't special */

        default:
            PUTC(*state->p);
            INC(1);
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
            DUP(state->param->name, buf_dup_lcstring(&state->buf));
            *haseq = 1;
            INC(1);
            return 0;

        case ';': /* vcard 2.1 parameter with no value */
        case ':':
            if (state->barekeys) {
                DUP(state->param->name, buf_dup_lcstring(&state->buf));
            }
            else {
                DUP(state->param->name, strdup("type"));
                DUP(state->param->value, buf_dup_cstring(&state->buf));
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
            PUTC(*state->p);
            INC(1);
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

    if (haseq)
        DUP(state->param->value, buf_dup_cstring(&state->buf));
    MAKE(next, vparse_param);
    next->name = strdup(state->param->name);
    if (!next->name) {
        free(next);
        return PE_NOMEM;
    }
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
        if (!strcmpsafe(state->param->name, item->s)) {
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
            if (haseq)
                DUP(state->param->value, buf_dup_cstring(&state->buf));
            *paramp = state->param;
            state->param = NULL;
            INC(1);
            return 0;

        case ';':
            /* another parameter to parse */
            if (haseq)
                DUP(state->param->value, buf_dup_cstring(&state->buf));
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
                break;
            }
            /* or fall through, comma isn't special */

        default:
            PUTC(*state->p);
            INC(1);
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
            DUP(state->entry->name, buf_dup_lcstring(&state->buf));
            INC(1);
            return 0;

        case ';':
            DUP(state->entry->name, buf_dup_lcstring(&state->buf));
            INC(1);
            return _parse_entry_params(state);

        case '.':
            if (state->entry->group)
                return PE_ENTRY_MULTIGROUP;
            DUP(state->entry->group, buf_dup_lcstring(&state->buf));
            INC(1);
            break;

        case '\r':
            INC(1);
            break; /* just skip */
        case '\n':
            if (state->p[1] == ' ' || state->p[1] == '\t') /* wrapped line */
                INC(2);
            /* no key yet?  blank intermediate lines are OK - but not after
             * a group, or "item.\n" would join the next line to the name */
            else if (!state->buf.len && !state->entry->group)
                INC(1);
            else
                return PE_NAME_EOL;
            break;

        default:
            PUTC(*state->p);
            INC(1);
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
            DUP(state->value->s, buf_dup_cstring(&state->buf));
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
            PUTC(*state->p);
            INC(1);
            break;
        }
    }

out:
    /* reaching the end of the file isn't a failure here,
     * it's just another type of end-of-value */
    DUP(state->value->s, buf_dup_cstring(&state->buf));
    *valp = state->value;
    state->value = NULL;
    return 0;
}

static int _parse_entry_value(struct vparse_state *state)
{
    struct vparse_list *item;

    for (item = state->multival; item; item = item->next)
        if (!strcmpsafe(state->entry->name, item->s))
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
            PUTC(*state->p);
            INC(1);
            break;
        }
    }

out:
    /* reaching the end of the file isn't a failure here,
     * it's just another type of end-of-value */
    DUP(state->entry->v.value, buf_dup_cstring(&state->buf));
    return 0;
}

/* FREE MEMORY */

static void _free_list(struct vparse_list *list)
{
    struct vparse_list *listnext;

    for (; list; list = listnext) {
        listnext = list->next;
        free(list->s);
        free(list);
    }
}

static void _free_param(struct vparse_param *param)
{
    struct vparse_param *paramnext;

    for (; param; param = paramnext) {
        paramnext = param->next;
        free(param->name);
        free(param->value);
        free(param);
    }
}

static void _free_entry(struct vparse_entry *entry)
{
    struct vparse_entry *entrynext;

    for (; entry; entry = entrynext) {
        entrynext = entry->next;
        free(entry->name);
        free(entry->group);
        if (entry->multivalue)
            _free_list(entry->v.values);
        else
            free(entry->v.value);
        _free_param(entry->params);
        free(entry);
    }
}

static void _free_card(struct vparse_card *card)
{
    struct vparse_card *cardnext;

    for (; card; card = cardnext) {
        cardnext = card->next;
        free(card->type);
        _free_entry(card->properties);
        _free_card(card->objects);
        free(card);
    }
}

static void _free_state(struct vparse_state *state)
{
    buf_free(&state->buf);
    _free_card(state->card);
    _free_list(state->value);
    _free_entry(state->entry);
    _free_param(state->param);
    _free_list(state->multival);
    _free_list(state->multiparam);

    memset(state, 0, sizeof(struct vparse_state));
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

        if (!strcmpsafe(state->entry->name, "begin")) {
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
            DUP(sub->type, strdup(state->entry->v.value));
            LC(sub->type);
            _free_entry(state->entry);
            state->entry = NULL;
            r = _parse_vcard(state, sub, /*only_one*/0, depth + 1);
            if (r) return r;
            if (only_one) return 0;
        }
        else if (!strcmpsafe(state->entry->name, "end")) {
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

            if (!card->type || strcasecmp(state->entry->v.value, card->type)) {
                /* special case mismatched card, the "start" was the start of
                 * the card */
                state->itemstart = cardstart;
                return PE_MISMATCHED_CARD;
            }

            _free_entry(state->entry);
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
    MAKE(state->card, vparse_card);

    state->p = state->base;

    if (state->max_depth <= 0)
        state->max_depth = VPARSE_DEFAULT_MAX_DEPTH;
    if (state->max_depth > VPARSE_HARD_MAX_DEPTH)
        state->max_depth = VPARSE_HARD_MAX_DEPTH;

    /* don't parse trailing non-whitespace */
    return _parse_vcard(state, state->card, only_one, 0);
}

void vparse_free(struct vparse_state *state)
{
    _free_state(state);
}

void vparse_fillpos(struct vparse_state *state, struct vparse_errorpos *pos)
{
    int l = 1;
    int c = 0;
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
    case PE_NOMEM:
        return "Out of memory";
    }
    return "Unknown error";
}

#ifdef DEBUG
static int _dump_card(struct vparse_card *card)
{
    struct vparse_entry *entry;
    struct vparse_param *param;
    struct vparse_card *sub;

    printf("begin:%s\n", card->type);
    for (entry = card->properties; entry; entry = entry->next) {
        printf("%s", entry->name);
        for (param = entry->params; param; param = param->next)
            printf(";%s=%s", param->name, param->value);
        if (entry->multivalue)
            printf(":multivalue\n");
        else
            printf(":%s\n", entry->v.value);
    }
    for (sub = card->objects; sub; sub = sub->next)
        _dump_card(sub);
    printf("end:%s\n", card->type);
}

static int _dump(struct vparse_card *card)
{
    _dump_card(card->objects);
}

int main(int argv, const char **argc)
{
    const char *fname = argc[1];
    struct stat sbuf;
    int fd = open(fname, O_RDONLY);
    struct vparse_state parser;
    char *data;
    int r;

    memset(&parser, 0, sizeof(struct vparse_state));

    fstat(fd, &sbuf);
    data = malloc(sbuf.st_size+1);

    read(fd, data, sbuf.st_size);
    data[sbuf.st_size] = '\0';

    parser.base = data;
    r = vparse_parse(&parser);
    if (r) {
        struct vparse_errorpos pos;
        vparse_fillpos(&parser, &pos);
        printf("error %s at line %d char %d: %.*s ... %.*s <--- (started at line %d char %d)\n",
              vparse_errstr(r), pos.errorline, pos.errorchar,
              20, parser.base + pos.startpos,
              20, parser.base + pos.errorpos - 20,
              pos.startline, pos.startchar);
        return 1;
    }

    _dump(parser.card);

    vparse_free(&parser);

    return 0;
}
#endif
