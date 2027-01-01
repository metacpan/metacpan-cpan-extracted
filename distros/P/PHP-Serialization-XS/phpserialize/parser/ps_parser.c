#define _BSD_SOURCE /* for strdup */

#include "ps_parser.h"
#include "ps_parser_internal.h"
#include "ps_parser_store.h"

#include <ctype.h>
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

void (*ps_parser_error_handler)(const char *msg);

#define _err(...) do { \
    char str[snprintf(NULL, 0, __VA_ARGS__) + 1]; \
    snprintf(str, sizeof str, __VA_ARGS__); \
    if (ps_parser_error_handler) { \
        ps_parser_error_handler(str); \
    } else { \
        fprintf(stderr, __VA_ARGS__); \
        fprintf(stderr, "\n"); \
    } \
} while (0)

#define try_parse(Input, Val, Func, Next, ...) \
    Val = Func((Input), __VA_ARGS__); \
    if ((Next) == (Input)) { \
        char _temp[20]; \
        int len = snprintf(_temp, sizeof _temp, "%-16s...", (Input)); \
        if (len >= 19) snprintf(&_temp[16], 4, "..."); \
        _err("ERROR: Parse failure in %s : could not parse '%s' with " #Func, \
             __func__, _temp); \
        return PS_PARSE_FAILURE; \
    }

#define need(Ptr, Count) \
    const char *Ptr = state->chunker(state->userdata, *pos, (Count)); \
    if (!Ptr) { \
        _err("ERROR: Parse failure in %s : unexpected end of input", __func__); \
        return PS_PARSE_FAILURE; \
    }

#define expect(Ptr, Text) \
    if (memcmp((Ptr), (Text), sizeof(Text) - 1)) { \
        char got[sizeof(Text)] = { 0 }; \
        strncpy(got, (Ptr), sizeof(Text) - 1); \
        _err("ERROR: Parse failure in %s : expecting \"" Text "\", got \"%s\"", \
             __func__, got); \
        return PS_PARSE_FAILURE; \
    }

#define bad_length(Len) do { \
        _err("ERROR: Parse failure in %s : bad length %ld", __func__, (long)(Len)); \
        return PS_PARSE_FAILURE; \
    } while (0)

#define PARSER_TOKEN_SIZE 128

static int copy_token(struct ps_parser_state *state, int *pos, int offset,
                      unsigned long *start, char *token, size_t size)
{
    size_t len = 0;
    if (*pos < 0 || offset < 0)
        return -1;
    *start = (unsigned long)*pos + (unsigned long)offset;
    unsigned long current = *start;

    for (;;) {
        const char *input = state->chunker(state->userdata, current, 1);
        if (!input)
            break; // A scalar number may end at the declared input boundary.
        char c = *input;
        if (c == ':' || c == ';' || c == '{' || c == '}' || c == '"' || c == '\0')
            break;
        if (len + 1 >= size)
            return -1;
        token[len++] = c;
        current++;
    }
    token[len] = '\0';
    return 0;
}

#define parse_token(Token, Offset, Start) \
    unsigned long Start; \
    char Token[PARSER_TOKEN_SIZE]; \
    if (copy_token(state, pos, Offset, &Start, Token, sizeof Token)) { \
        _err("ERROR: Parse failure in %s : invalid numeric token", __func__); \
        return PS_PARSE_FAILURE; \
    }

#define set_pos(Offset) do { \
    unsigned long new_pos = (Offset); \
    if (new_pos > INT_MAX) { \
        _err("ERROR: Parse failure in %s : input too long", __func__); \
        return PS_PARSE_FAILURE; \
    } \
    *pos = (int)new_pos; \
} while (0)

static int compare_pairs(const void *a, const void *b)
{
    int rc = 0;

    const ps_node *f = *(ps_node **)a;
    const ps_node *s = *(ps_node **)b;

    /// @todo support comparison of array types ?
    // sort types separately (not mutually comparable usually anyway)
    rc = f->type - s->type;
    if (!rc) {
        switch (f->type) {
            case NODE_STRING: rc = strcmp(f->val.s.val, s->val.s.val);  break;
            case NODE_FLOAT:  rc = f->val.d > s->val.d ?  1 :
                                   f->val.d < s->val.d ? -1 : 0;        break;
            case NODE_BOOL:   rc = f->val.b - s->val.b;                 break;
            case NODE_INT:    rc = f->val.i - s->val.i;                 break;
            case NODE_NULL:   rc = 1;                                   break;
            case NODE_ARRAY:  rc = f->val.a.len - s->val.a.len;         break;
            case NODE_OBJECT: rc = f->val.o.val.len - s->val.o.val.len; break;
        }
    }

    return rc;
}

static ps_node *ps_dispatch(struct ps_parser_state *state, int *pos);

static ps_node *ps_handle_bool(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(token, 2, token_start);

    char *next;
    int intval;
    try_parse(token, intval, strtol, next, &next, 10);

    result = malloc(sizeof *result);
    *result = (ps_node){ .type = NODE_BOOL, .val = { .b = intval } };
    set_pos(token_start + (next - token));

    return result;
}

static ps_node * _ps_object_or_array(struct ps_parser_state *state, int *pos, long len, struct ps_array *where)
{
    if (len < 0 || len > INT_MAX / 2 ||
        (size_t)len > SIZE_MAX / sizeof(struct ps_arrayval))
        bad_length(len);
    if (!state->chunker(state->userdata, *pos, 2 * (size_t)len))
        bad_length(len);

    struct ps_arrayval *pairs = malloc((len ? len : 1) * sizeof *pairs);
    if (!pairs) {
        _err("ERROR: Parse failure in %s : out of memory", __func__);
        return PS_PARSE_FAILURE;
    }
    for (int i = 0; i < len; i++) {
        pairs[i].key = ps_dispatch(state, pos);
        if (!pairs[i].key || pairs[i].key == PS_PARSE_FAILURE)
            return PS_PARSE_FAILURE;
        pairs[i].val = ps_dispatch(state, pos);
        if (!pairs[i].val || pairs[i].val == PS_PARSE_FAILURE)
            return PS_PARSE_FAILURE;
    }

    // putting entries in order allows bsearch() on them
    qsort(pairs, len, sizeof *pairs, compare_pairs);

    where->len   = len;
    where->pairs = pairs;
    (*pos) += 1; // 1 for the closing brace

    return NULL;
}

static ps_node *ps_handle_array(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(token, 2, token_start);

    char *next;
    long len;
    try_parse(token, len, strtol, next, &next, 10);

    set_pos(token_start + (next - token));
    need(delimiter, 2);
    expect(delimiter, ":{");
    set_pos((unsigned long)*pos + 2);

    result = malloc(sizeof *result);
    if (_ps_object_or_array(state, pos, len, &result->val.a) == PS_PARSE_FAILURE)
        return PS_PARSE_FAILURE;
    result->type = NODE_ARRAY;

    // check whether we can treat the pairs as an array (zero-indexed, all int
    // keys, no holes)
    bool ok = true;
    long int ctr = 0;
    for (int i = 0; i < result->val.a.len && ok; i++) {
        if (result->val.a.pairs[i].key->type != NODE_INT)
            ok = false;
        if (result->val.a.pairs[i].key->val.i != ctr++)
            ok = false;
    }

    result->val.a.is_array = ok;

    return result;
}

static ps_node *ps_handle_float(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(token, 2, token_start);

    char *next;
    long double floatval;
    try_parse(token, floatval, strtold, next, &next);

    result = malloc(sizeof *result);
    *result = (ps_node){ .type = NODE_FLOAT, .val = { .d = floatval } };
    set_pos(token_start + (next - token));

    return result;
}

static ps_node *ps_handle_int(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(token, 2, token_start);

    char *next;
    long intval;
    try_parse(token, intval, strtol, next, &next, 10);

    result = malloc(sizeof *result);
    *result = (ps_node){ .type = NODE_INT, .val = { .i = intval } };
    set_pos(token_start + (next - token));

    return result;
}

static ps_node *ps_handle_null(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    result = malloc(sizeof *result);
    *result = (ps_node){ .type = NODE_NULL };
    (*pos) += 1; // 'N'

    return result;
}

static ps_node *ps_handle_object(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(type_token, 2, type_start);

    char *next;
    long typelen;
    try_parse(type_token, typelen, strtol, next, &next, 10);

    if (typelen < 0 || typelen > INT_MAX - 4)
        bad_length(typelen);
    set_pos(type_start + (next - type_token));
    int name_pos = *pos;
    need(name, typelen + 4);
    expect(name, ":\"");
    expect(name + typelen + 2, "\":");
    set_pos((unsigned long)*pos + typelen + 4);

    parse_token(count_token, 0, count_start);

    long len;
    try_parse(count_token, len, strtol, next, &next, 10);

    set_pos(count_start + (next - count_token));
    need(delimiter, 2);
    expect(delimiter, ":{");
    set_pos((unsigned long)*pos + 2);

    result = malloc(sizeof *result);
    if (_ps_object_or_array(state, pos, len, &result->val.o.val) == PS_PARSE_FAILURE)
        return PS_PARSE_FAILURE;
    result->type = NODE_OBJECT;
    result->val.o.type = malloc(typelen + 1);
    if (!result->val.o.type) {
        _err("ERROR: Parse failure in %s : out of memory", __func__);
        return PS_PARSE_FAILURE;
    }
    name = state->chunker(state->userdata, name_pos, typelen + 4);
    if (!name) {
        _err("ERROR: Parse failure in %s : unexpected end of input", __func__);
        return PS_PARSE_FAILURE;
    }
    memcpy(result->val.o.type, &name[2], typelen);
    result->val.o.type[typelen] = 0;
    result->val.o.val.is_array = false;

    return result;
}

static ps_node *ps_handle_string(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    parse_token(token, 2, token_start);

    char *next;
    long len;
    try_parse(token, len, strtol, next, &next, 10);
    set_pos(token_start + (next - token));

    if (len < 0 || len >= INT_MAX)
        bad_length(len);

    need(delimiter, 2);
    expect(delimiter, ":\"");
    set_pos((unsigned long)*pos + 2);
    need(data, len + 1); // 1 for closing quote
    expect(data + len, "\"");

    char *val = malloc(len + 1);
    if (!val) {
        _err("ERROR: Parse failure in %s : out of memory", __func__);
        return PS_PARSE_FAILURE;
    }
    /// @todo what about possibly escaped characters ?
    strncpy(val, data, len);
    val[len] = 0;

    result = malloc(sizeof *result);
    *result = (ps_node){
        .type = NODE_STRING,
        .val = { .s = { .len = len, .val = val } }
    };

    set_pos((unsigned long)*pos + len + 1);  // 1 for closing quote

    return result;
}

static ps_node *ps_dispatch(struct ps_parser_state *state, int *pos)
{
    ps_node *result = NULL;

    const char *input = state->chunker(state->userdata, *pos, 1);
    if (!input) {
        _err("ERROR: Parse failure in %s : unexpected end of input", __func__);
        return PS_PARSE_FAILURE;
    }

    while (isspace((unsigned char)*input)) {
        (*pos)++;
        input = state->chunker(state->userdata, *pos, 1);
        if (!input) {
            _err("ERROR: Parse failure in %s : unexpected end of input",
                 __func__);
            return PS_PARSE_FAILURE;
        }
    }

    switch (*input) {
        case NODE_ARRAY:  result = ps_handle_array (state, pos); break;
        case NODE_BOOL:   result = ps_handle_bool  (state, pos); break;
        case NODE_FLOAT:  result = ps_handle_float (state, pos); break;
        case NODE_INT:    result = ps_handle_int   (state, pos); break;
        case NODE_NULL:   result = ps_handle_null  (state, pos); break;
        case NODE_OBJECT: result = ps_handle_object(state, pos); break;
        case NODE_STRING: result = ps_handle_string(state, pos); break;

        case '}':
        case ';': (*pos)++; result = ps_dispatch(state, pos); break;

        default:
            _err("ERROR: Parse failure in %s : unexpected character '%c'",
                 __func__, *input);
            return PS_PARSE_FAILURE;
    }

    return result;
}

static int _ps_dump_recurse(FILE *f, const ps_node *node, int level, int flags)
{
    int rc = 0;

    char spaces[(level + 1) * PS_INDENT_SIZE + 1];
    memset(spaces, ' ', sizeof spaces - 1);
    spaces[sizeof spaces - 1] = 0;

    char less[level * PS_INDENT_SIZE + 1];
    memset(less, ' ', sizeof less - 1);
    less[sizeof less - 1] = 0;

    const union ps_nodeval *v = &node->val;
    bool pretty = flags & PS_PRINT_PRETTY;

    const struct ps_array *what = NULL;
    switch (node->type) {
        case NODE_STRING: fprintf(f, "s:%ld:\"%s\"", v->s.len, v->s.val); break;
        case NODE_BOOL  : fprintf(f, "b:%u"        , v->b);               break;
        case NODE_INT   : fprintf(f, "i:%lld"      , v->i);               break;
        case NODE_NULL  : fprintf(f, "N");                                break;
        case NODE_OBJECT:
            what = &node->val.o.val;
            fprintf(f, "O:%u:\"%s\":%ld:{%s", (unsigned int)strlen(v->o.type), v->o.type, v->o.val.len, pretty ? "\n" : "");
            goto inside_array;
        case NODE_ARRAY :
            if (!what) what = &node->val.a;
            fprintf(f, "a:%ld:{%s", v->a.len, pretty ? "\n" : "");
        inside_array:
            for (int i = 0; i < what->len; i++) {
                if (pretty)
                    fputs(spaces, f);
                rc = _ps_dump_recurse(f, what->pairs[i].key, level + 1, flags);
                fputs(";", f);
                rc = _ps_dump_recurse(f, what->pairs[i].val, level + 1, flags);
                // this is a hack (inconsistent format / space-saver -- feature
                // or bug, depending on your point of view) -- not my idea !
                if (i != what->len - 1 && what->pairs[i].val->type != NODE_ARRAY)
                    fputs(";", f);
                if (pretty)
                    fputs("\n", f);
            }

            if (pretty)
                fputs(less, f);
            fputs("}", f);
            break;
        default: return -1;
    }

    return rc;
}

//------------------------------------------------------------------------------
// Public API
//------------------------------------------------------------------------------

int ps_init(struct ps_parser_state **state)
{
    if (!state) return -1;
    return !(*state = malloc(sizeof **state));
}

int ps_fini(struct ps_parser_state **state)
{
    if (!state) return -1;
    free(*state);
    *state = NULL;
    return 0;
}

void* ps_get_userdata(struct ps_parser_state *state)
{
    return state->userdata;
}

int ps_set_userdata(struct ps_parser_state *state, void *data)
{
    state->userdata = data;
    return 0;
}

chunker_t ps_get_chunker(struct ps_parser_state *state)
{
    return state->chunker;
}

int ps_set_chunker(struct ps_parser_state *state, chunker_t chunker)
{
    state->chunker = chunker;
    return 0;
}

ps_node *ps_parse(struct ps_parser_state *state)
{
    int pos = 0;
    return ps_dispatch(state, &pos);
}

int ps_dump(FILE *f, const ps_node *node, int flags)
{
    int rc = 0;

    rc = _ps_dump_recurse(f, node, 0, flags);
    fputs("\n", f);

    return rc;
}

void ps_free(ps_node* node)
{
    struct ps_array *what = NULL;

    switch (node->type) {
        case NODE_BOOL   : 
        case NODE_INT    : 
        case NODE_FLOAT  :
        case NODE_NULL   : break;
        case NODE_STRING : free(node->val.s.val); break;
        case NODE_OBJECT :
            what = &node->val.o.val;
            free(node->val.o.type);
            goto inside_array;
        case NODE_ARRAY  :
            what = &node->val.a;
        inside_array:
            for (int i = 0; i < what->len; i++) {
                ps_free(what->pairs[i].key);
                ps_free(what->pairs[i].val);
            }
            free(what->pairs);
            break;
        default:
            _err("Invalid node type %d in %s", node->type, __func__);
    };

    free(node);
}

/* vim:set et ts=4 sw=4 syntax=c.doxygen: */

