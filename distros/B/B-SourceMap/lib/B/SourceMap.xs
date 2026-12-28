/*
 * Perl parses the source; this file only listens.
 *
 *   PL_infix_plugin    tells where each infix operator starts (Perl 5.38+)
 *   PL_keyword_plugin  tells where each word starts
 *   PL_check           tells how far the lexer had read when an op was made
 *
 * docs/design.md explains why these three are enough to place an operator.
 */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

/* A place in a file. Comparable: a later place is a larger number. */
typedef U64 place_t;
#define PLACE(line, column) (((place_t)(line) << 20) | (place_t)(column))
#define PLACE_LINE(p) ((U32)((p) >> 20))
#define PLACE_COLUMN(p) ((U32)((p) & 0xFFFFF))

typedef struct {
    place_t start;
    place_t end;
    char    text[12];
    bool    is_word;
    bool    is_infix;   /* and not a prefix, such as the "*" of *glob */
    bool    is_first;   /* of a statement */
    bool    is_value;   /* A string, a number or a name with "::". The lexer calls no hook for them, but makes an op. */
    bool    is_quote;   /* with variables: a value that starts somewhere after the token before it */
    U32     depth;      /* of the stack of the parser, with this token on top; 0 when not known yet */
} token_t;

/* What is between two tokens, without them. The Perl part finds out about the space in there. */
typedef struct {
    bool    known;
    bool    after_name;     /* The end of the token before is not known: it is a name, or the "$" of one */
    place_t after;
    place_t first;          /* Where the first token inside starts, or 0 when that is a quote with variables */
    place_t before;
} range_t;

/* An operator with its operands, when the op is made. */
typedef struct {
    range_t range;
    place_t operator;
    bool    has_end;
} expression_t;

/* One run of the parser over one file. A file that carries others inside, as App::FatPacker
 * makes them, is parsed by several parsers at once, all under the same name. */
typedef struct {
    char    *name;
    const yy_parser *parser;    /* NULL when the parser is done */
    token_t *tokens;
    Size_t   count;
    Size_t   size;
    place_t  last_seen;
} unit_t;

/* How far the lexer had read when an op was made. */
typedef struct {
    const OP *op;
    U32       unit;
    bool      quoted;
    place_t   at;
    expression_t expression;
} entry_t;

/* The first and the last place reached while an operand was made. */
typedef struct {
    bool    known;
    bool    quoted;     /* made from the inside of a string or a pattern */
    place_t first;
    place_t last;
} reach_t;

#define NO_LOOKAHEAD -2 /* YYEMPTY of perly.c */

enum { NO_TOKEN = -1, AMBIGUOUS = -2, IN_QUOTE = -3 };

/* The hooks are called in all the threads, even in one that is older than this module: each has
 * its own recording, which starts as zeros. */
#ifndef USE_ITHREADS
#  define PER_THREAD
#elif defined(PERL_THREAD_LOCAL)
#  define PER_THREAD PERL_THREAD_LOCAL
#else
#  define PER_THREAD __thread
#endif

static PER_THREAD struct {
    bool     active;
    AV      *paths;         /* the files to record */
    unit_t  *units;
    U32      unit_count;
    entry_t *entries;
    UV       entry_size;
    UV       entry_count;
    AV      *results;
} recording;

static Perl_check_t previous_check[MAXO];
static Perl_keyword_plugin_t previous_keyword_plugin;
static Perl_infix_plugin_t previous_infix_plugin;

/* ---- Tables ---- */

/* Longest first, so that a prefix never wins over the whole operator. */
static const char *const infix_operators[] = {
    "<=>", "**=", "||=", "&&=", "//=", "...", "<<=", ">>=", "^^=", "|.=", "&.=", "^.=",
    "->", "++", "--", "**", "=~", "!~", "==", "!=", "<=", ">=", "&&", "||", "//", "..", "^^",
    "+=", "-=", "*=", "/=", ".=", "%=", "x=", "&=", "|=", "^=", "<<", ">>", "=>", "|.", "&.", "^.",
    "+", "-", "*", "/", "%", ".", "<", ">", "=", "?", ":", "&", "|", "^", ",", ";", "(", ")", "[", "]", "{", "}",
    /* These are always a prefix */
    "$", "@", "!", "\\", "~",
    NULL
};

static const char *texts_of(U16 type) {
    switch (type) {
        case OP_EQ: case OP_I_EQ:             return " == ";
        case OP_NE: case OP_I_NE:             return " != ";
        case OP_LT: case OP_I_LT:             return " < ";
        case OP_GT: case OP_I_GT:             return " > ";
        case OP_LE: case OP_I_LE:             return " <= ";
        case OP_GE: case OP_I_GE:             return " >= ";
        case OP_NCMP: case OP_I_NCMP:         return " <=> ";
        case OP_SEQ:                          return " eq ";
        case OP_SNE:                          return " ne ";
        case OP_SLT:                          return " lt ";
        case OP_SGT:                          return " gt ";
        case OP_SLE:                          return " le ";
        case OP_SGE:                          return " ge ";
        case OP_SCMP:                         return " cmp ";
        case OP_ADD: case OP_I_ADD:           return " + += ";
        case OP_SUBTRACT: case OP_I_SUBTRACT: return " - -= ";
        case OP_MULTIPLY: case OP_I_MULTIPLY: return " * *= ";
        case OP_DIVIDE: case OP_I_DIVIDE:     return " / /= ";
        case OP_MODULO: case OP_I_MODULO:     return " % %= ";
        case OP_POW:                          return " ** **= ";
        case OP_CONCAT:                       return " . .= ";
        case OP_REPEAT:                       return " x x= ";
        case OP_BIT_AND: case OP_NBIT_AND:    return " & &= ";
        case OP_BIT_OR: case OP_NBIT_OR:      return " | |= ";
        case OP_BIT_XOR: case OP_NBIT_XOR:    return " ^ ^= ";
        case OP_SBIT_AND:                     return " &. &.= ";
        case OP_SBIT_OR:                      return " |. |.= ";
        case OP_SBIT_XOR:                     return " ^. ^.= ";
        case OP_LEFT_SHIFT:                   return " << <<= ";
        case OP_RIGHT_SHIFT:                  return " >> >>= ";
        case OP_XOR:                          return " xor ^^ ^^= ";
        case OP_ISA:                          return " isa ";
        /* Perl turns !A && B into A || B, so the token cannot be told from the op. */
        case OP_AND: case OP_OR:              return " && || and or ";
        case OP_DOR:                          return " // ";
        case OP_ANDASSIGN:                    return " &&= ";
        case OP_ORASSIGN:                     return " ||= ";
        case OP_DORASSIGN:                    return " //= ";
        case OP_COND_EXPR:                    return " ? ";
        default:                              return NULL;
    }
}

static bool is_comparison(int type) {
    switch (type) {
        case OP_EQ: case OP_NE: case OP_LT: case OP_GT: case OP_LE: case OP_GE:
        case OP_SEQ: case OP_SNE: case OP_SLT: case OP_SGT: case OP_SLE: case OP_SGE: return TRUE;
    }
    return FALSE;
}

/* Perl gives up its multideref optimization when one of these has another check function.
 * They always have operands, so there is nothing to learn from them. */
static bool must_stay_unhooked(int type) {
    return type == OP_AELEM || type == OP_HELEM || type == OP_EXISTS || type == OP_DELETE;
}

/* Some operators are in the optree but not in the source: foreach ends its loop with an "and". */
static bool is_implicit(const OP *op) {
    return op->op_type == OP_AND && (op->op_flags & OPf_KIDS) && cUNOPx(op)->op_first->op_type == OP_ITER;
}

/* while (<$fh>) becomes while (defined($_ = <$fh>)), and Perl adds the rest after it has read
 * the block. Returns the part that is in the source, or NULL. */
static const OP *without_implicit_topic(pTHX_ const OP *op) {
    const OP *assign, *kid, *written = NULL;
    bool to_topic = FALSE;
    if (op->op_type != OP_DEFINED || !(op->op_flags & OPf_KIDS)) return NULL;
    assign = cUNOPx(op)->op_first;
    if ((assign->op_type != OP_SASSIGN && assign->op_type != OP_NULL) || !(assign->op_flags & OPf_KIDS)) return NULL;
    for (kid = cUNOPx(assign)->op_first; kid; kid = OpSIBLING(kid)) {
        const OP *value = kid->op_type == OP_NULL && (kid->op_flags & OPf_KIDS) ? cUNOPx(kid)->op_first : kid;
        switch (value->op_type) {
            case OP_READLINE: case OP_GLOB: case OP_READDIR: case OP_SHIFT: case OP_EACH: case OP_AEACH: written = kid; break;
            case OP_GV: to_topic = cGVOPx_gv(value) == PL_defgv; break;
            case OP_RV2SV: to_topic = cUNOPx(value)->op_first->op_type == OP_GV && cGVOPx_gv(cUNOPx(value)->op_first) == PL_defgv; break;
        }
    }
    return to_topic ? written : NULL;
}

/* Perl adds these around the operands, some of them long after it has read the operands. The ones
 * between the statements are not even checked: an entry could only be the one of an op that was
 * freed, and had the same address. */
static bool is_added(const OP *op) {
    switch (op->op_type) { case OP_NEXTSTATE: case OP_DBSTATE: case OP_UNSTACK: case OP_ENTER: case OP_PUSHMARK: case OP_NULL: return TRUE; }
    return FALSE;
}

static bool listed(const char *list, const char *text) {
    char word[16];
    my_snprintf(word, sizeof word, " %s ", text);
    return strstr(list, word) != NULL;
}

static bool has_condition(const token_t *token) {
    return token->is_word && listed(" if unless elsif while until for foreach ", token->text);
}

/* ---- Brackets ---- */

static bool is_open(const token_t *token) { return listed(" ( [ { ", token->text); }
static bool is_close(const token_t *token) { return listed(" ) ] } ", token->text); }

/* Goes back from a bracket that closes to the one that opens. Returns FALSE when that is not there. */
static bool to_opening(const token_t *tokens, Size_t *i) {
    int open = 1;
    while (open && *i > 0) {
        --*i;
        if (is_open(&tokens[*i])) open--;
        else if (is_close(&tokens[*i])) open++;
    }
    return !open;
}

/* The first of these texts from the token on that is not in other brackets, or the count when there is none. */
static Size_t next_of(const unit_t *unit, Size_t i, const char *texts) {
    int depth = 0;
    for (; i < unit->count; i++) {
        const token_t *token = &unit->tokens[i];
        if (!depth && listed(texts, token->text)) break;
        if (is_open(token)) depth++;
        else if (is_close(token)) depth--;
    }
    return i;
}

/* ---- Where the lexer is ---- */

/* Whether the name of a file is one of the paths, or ends with one of them after a slash. */
static bool is_wanted(pTHX_ const char *name) {
    const STRLEN name_length = strlen(name);
    SSize_t i;
    for (i = 0; i <= av_top_index(recording.paths); i++) {
        STRLEN length;
        const char *path = SvPV(*av_fetch(recording.paths, i, FALSE), length);
        if (!length || length > name_length || memNE(name + name_length - length, path, length)) continue;
        if (length == name_length || *path == '/' || name[name_length - length - 1] == '/') return TRUE;
    }
    return FALSE;
}

static unit_t *current_unit(pTHX) {
    const char *name;
    U32 i;
    if (!recording.active || !PL_parser || PL_curcop != &PL_compiling) return NULL;
    /* A string eval may claim any file and line with #line, but its text is not there. */
    if (cxstack_ix >= 0 && CxREALEVAL(CX_CUR())) return NULL;
    name = CopFILE(&PL_compiling);
    if (!name) return NULL;
    for (i = recording.unit_count; i-- > 0;) if (recording.units[i].parser == PL_parser && strEQ(recording.units[i].name, name)) return &recording.units[i];
    if (!is_wanted(aTHX_ name)) return NULL;
    Renew(recording.units, recording.unit_count + 1, unit_t);
    Zero(&recording.units[recording.unit_count], 1, unit_t);
    recording.units[recording.unit_count].name = savepv(name);
    recording.units[recording.unit_count].parser = PL_parser;
    return &recording.units[recording.unit_count++];
}

/* Inside a quote the lexer reads a copy of the text, whose places mean nothing here. */
static bool in_quote(pTHX) { return PL_parser->lex_inwhat != 0; }

static place_t place_of(pTHX_ const char *at) {
    const char *begin = SvPVX(PL_parser->linestr), *line_start = at, *p;
    line_t line = CopLINE(&PL_compiling);
    while (line_start > begin && line_start[-1] != '\n') line_start--;
    /* The lexer may have looked past the end of the line already. */
    for (p = at; p < PL_parser->linestart; p++) if (*p == '\n') line--;
    return PLACE(line, at - line_start);
}

static const char *after_space(pTHX_ const char *at) {
    const char *end = PL_parser->bufend;
    while (at < end) {
        if (isSPACE(*at)) at++;
        else if (*at == '#') while (at < end && *at != '\n') at++;
        else break;
    }
    return at;
}

static token_t *new_token(pTHX_ unit_t *unit, place_t start, const char *text, STRLEN length) {
    token_t *token;
    if (unit->count == unit->size) { unit->size = unit->size ? unit->size * 2 : 256; Renew(unit->tokens, unit->size, token_t); }
    token = &unit->tokens[unit->count++];
    Zero(token, 1, token_t);
    token->start = start;
    token->end = start + length;
    token->is_first = PL_parser->expect == XSTATE;
    Copy(text, token->text, length, char);
    return token;
}

static void add_token(pTHX_ unit_t *unit, const char *at, const char *text, STRLEN length, bool is_word) {
    const place_t start = place_of(aTHX_ at);
    token_t *token;
    if (length >= sizeof token->text) return;
    /* The lexer sometimes reads the same token again. */
    if (unit->count && unit->tokens[unit->count - 1].start >= start) return;
    token = new_token(aTHX_ unit, start, text, length);
    token->is_word = is_word;
    /* After the name of a function Perl expects an operand, but these cannot start one. */
    token->is_infix = PL_parser->expect == XOPERATOR || !listed(" + - * / // % & < << . .. ... ", token->text)
        || (*token->text == '.' && !isDIGIT(at[length]))
        /* After shift and the like it also knows that // is no pattern. */
        || (PL_parser->expect == XTERMORDORDOR && strEQ(token->text, "//"));
    if (token->end > unit->last_seen) unit->last_seen = token->end;
}

/* ---- Where an operand starts ---- */

/*
 * The parser keeps what it has read in a stack. For A ? B : C there are five things on top of it when
 * the op is made, and the first token of A is the first one that was put as high as A is, or higher.
 *
 * The height of a token is known when the lexer looks for the next one.
 */

static bool starts_quote(const token_t *token) {
    return listed(token->is_word ? " q qq qw qx qr m s y tr " : token->is_infix ? "" : " / // < << ", token->text);
}

static token_t *add_value(pTHX_ unit_t *unit, place_t at) {
    /* It cannot go on with what a bracket has ended. */
    const bool follows_bracket = unit->count && is_close(&unit->tokens[unit->count - 1]);
    token_t *token = new_token(aTHX_ unit, at, "", 0);
    token->is_value = TRUE;
    if (follows_bracket) token->is_first = TRUE;
    return token;
}

static void settle(pTHX_ unit_t *unit, place_t at) {
    token_t *last = unit->count ? &unit->tokens[unit->count - 1] : NULL;
    if (last && !last->depth && at > last->start && PL_parser->yychar == NO_LOOKAHEAD) last->depth = PL_parser->ps - PL_parser->stack;
}

/* A quote with variables starts with two things: the function that joins the parts, and a "(" that saves
 * the state of the lexer. This is called for each part, and does something for the first one only. */
static void settle_quote(pTHX_ unit_t *unit) {
    token_t *last = unit->count ? &unit->tokens[unit->count - 1] : NULL;
    const yy_stack_frame *top = PL_parser->ps;
    if (!last || last->depth || PL_parser->yychar != NO_LOOKAHEAD) return;
    while (top > PL_parser->stack && top[-1].savestack_ix == top->savestack_ix) top--;
    if (top - PL_parser->stack < 2) return;
    if (!starts_quote(last)) {
        last->depth = top - PL_parser->stack - 2;
        last = add_value(aTHX_ unit, last->end);
        last->is_quote = TRUE;
    }
    last->depth = top - PL_parser->stack - 1;
}

/* For the lexer a statement also starts after the block of first { ... } @list, but then the function is still in the stack. */
static bool starts_statement(const token_t *tokens, Size_t i) {
    const U32 depth = tokens[i].depth;
    if (!tokens[i].is_first) return FALSE;
    if (tokens[i].is_word && listed(" or and xor cmp eq ne lt gt le ge isa ", tokens[i].text)) return FALSE;
    if (!tokens[i].is_word && tokens[i].is_infix && !listed(" $ @ % & * ! \\ ~ + - ++ -- < << / // ( [ { ; ", tokens[i].text)) return FALSE;
    if (!i || *tokens[i - 1].text != '}') return TRUE;
    i--;
    if (!to_opening(tokens, &i) || !i || listed(" ; : { } ", tokens[i - 1].text)) return TRUE;
    return depth <= tokens[i - 1].depth;
}

/* The first token of the operand before the operator, or the operator when that is not known. */
static Size_t start_of_operand(const token_t *tokens, Size_t operator, U32 depth) {
    Size_t start = operator, i = operator;
    while (i > 0) {
        U32 height = tokens[--i].depth;
        if (is_close(&tokens[i])) {
            if (!to_opening(tokens, &i)) return operator;
            /* On top of the "{" of a block the parser puts something at once, and takes all of it away after the "}". */
            if (tokens[i].depth < height) height = tokens[i].depth;
        }
        else if (is_open(&tokens[i])) height = 0;
        if (height < depth) break;
        start = i;
        if (starts_statement(tokens, i)) break;
    }
    return start;
}

/* A ? B : C, or A OPERATOR B: the operator is one above A, and all that follows is higher. */
static expression_t expression_now(pTHX_ const unit_t *unit) {
    const U32 depth = PL_parser->ps - PL_parser->stack - PL_parser->yylen + 1;
    const token_t *tokens = unit->tokens;
    expression_t found = { { FALSE, FALSE, 0, 0, 0 }, 0, FALSE };
    Size_t start = unit->count, operator;
    /* The parser holds the token after the expression, but not at the end of a string eval. The hooks do not tell of
     * CORE::if, nor of the x of x3. */
    if (start && !tokens[start - 1].depth) {
        found.range.before = tokens[--start].start;
        found.has_end = PL_parser->yychar != NO_LOOKAHEAD && found.range.before >= place_of(aTHX_ PL_parser->oldbufptr);
    }
    while (start && tokens[start - 1].depth > depth + 1) start--;
    if (!start || tokens[start - 1].depth != depth + 1) return found;
    operator = --start;
    start = start_of_operand(tokens, operator, depth);
    if (start == operator) return found;
    if (start) {
        const token_t *before = &tokens[start - 1];
        /* sort NAME LIST: the lexer reads the name together with the word. */
        if (strEQ(before->text, "sort")) return found;
        found.range.after = before->end;
        found.range.after_name = before->is_value || strEQ(before->text, "$");
    }
    found.range.first = tokens[start].is_quote ? 0 : tokens[start].start;
    found.range.known = TRUE;
    found.operator = tokens[operator].start;
    return found;
}

static int on_word(pTHX_ char *word, STRLEN length, OP **op) {
    unit_t *unit = current_unit(aTHX);
    if (unit && in_quote(aTHX)) settle_quote(aTHX_ unit);
    else if (unit) {
        const char *at = PL_parser->bufptr - length;
        if (at >= SvPVX(PL_parser->linestr) && memEQ(at, word, length)) {
            settle(aTHX_ unit, place_of(aTHX_ at));
            /* The only assignment that starts with a letter */
            if (length == 1 && *word == 'x' && PL_parser->expect == XOPERATOR && at[1] == '=') add_token(aTHX_ unit, at, "x=", 2, TRUE);
            else add_token(aTHX_ unit, at, word, length, TRUE);
        }
    }
    return previous_keyword_plugin(aTHX_ word, length, op);
}

/* The operator at the start of what the lexer sees, which may be longer. */
static const char *infix_in(const char *run, STRLEN length) {
    const char *const *operator;
    for (operator = infix_operators; *operator; operator++) {
        const STRLEN size = strlen(*operator);
        if (size <= length && memEQ(run, *operator, size)) return *operator;
    }
    return NULL;
}

static void add_infix(pTHX_ unit_t *unit, const char *at, const char *run, STRLEN length) {
    const char *end = PL_parser->bufend, *text;
    const bool is_operator = PL_parser->expect == XOPERATOR;
    const bool before_digit = at + 1 < end && isDIGIT(at[1]);
    /* POD */
    if (PL_parser->expect == XSTATE && *at == '=' && at + 1 < end && isALPHA(at[1]) && !PLACE_COLUMN(place_of(aTHX_ at))) return;
    /* A number */
    if (!is_operator && before_digit && *at == '.') return;
    /* (0) x3 is an operator and a number, though it looks like a word. */
    if (is_operator && before_digit && *at == 'x') { add_token(aTHX_ unit, at, "x", 1, TRUE); return; }
    text = at + length <= end && memEQ(at, run, length) ? infix_in(run, length) : NULL;
    if (text) add_token(aTHX_ unit, at, text, strlen(text), FALSE);
}

static STRLEN on_infix(pTHX_ char *run, STRLEN length, struct Perl_custom_infix **definition) {
    unit_t *unit = current_unit(aTHX);
    if (unit && in_quote(aTHX)) settle_quote(aTHX_ unit);
    else if (unit) {
        const char *at = after_space(aTHX_ PL_parser->bufptr);
        settle(aTHX_ unit, place_of(aTHX_ at));
        add_infix(aTHX_ unit, at, run, length);
    }
    return previous_infix_plugin(aTHX_ run, length, definition);
}

/* ---- Ops ---- */

static entry_t *entry_of(const OP *op) {
    UV i = (UV)(((PTR2UV(op) >> 3) * UINT64_C(11400714819323198485)) >> 32) & (recording.entry_size - 1);
    while (recording.entries[i].op && recording.entries[i].op != op) i = (i + 1) & (recording.entry_size - 1);
    return &recording.entries[i];
}

static entry_t *remember(const OP *op) {
    entry_t *entry;
    if (recording.entry_count * 2 >= recording.entry_size) {
        entry_t *old = recording.entries; UV old_size = recording.entry_size, i;
        recording.entry_size *= 2;
        Newxz(recording.entries, recording.entry_size, entry_t);
        for (i = 0; i < old_size; i++) if (old[i].op) *entry_of(old[i].op) = old[i];
        Safefree(old);
    }
    entry = entry_of(op);
    if (!entry->op) { entry->op = op; recording.entry_count++; }
    return entry;
}

/* The first token that starts at or after the place. */
static Size_t token_from(const unit_t *unit, place_t place) {
    Size_t low = 0, high = unit->count;
    while (low < high) { Size_t middle = (low + high) / 2; if (unit->tokens[middle].start < place) low = middle + 1; else high = middle; }
    return low;
}

/* How loosely an operator binds: the operator of the op binds looser than any that Perl has
 * folded away next to it. */
static int looseness(const char *text) {
    if (strEQ(text, "or")) return 4;
    if (strEQ(text, "and")) return 3;
    if (strEQ(text, "||") || strEQ(text, "//")) return 2;
    if (strEQ(text, "&&")) return 1;
    return 0;
}

/* Which of two operators that are equally deep has the other one in its operand. */
static SSize_t outer_of(const unit_t *unit, SSize_t found, SSize_t next) {
    int difference;
    if (found == NO_TOKEN) return next;
    if (found == AMBIGUOUS) return found;
    difference = looseness(unit->tokens[next].text) - looseness(unit->tokens[found].text);
    return !difference ? AMBIGUOUS : difference > 0 ? next : found;
}

/*
 * The token of the list between two operands. Behind the left operand come the ends of its own
 * brackets, and before the right one the starts of its own: the operator is where the depth is
 * the least.
 */
static SSize_t token_between(const unit_t *unit, place_t left_last, place_t right_first, const char *texts) {
    SSize_t found = NO_TOKEN;
    int depth = 0, least = 0;
    Size_t i;
    for (i = token_from(unit, left_last); i < unit->count && unit->tokens[i].end <= right_first; i++) {
        const token_t *token = &unit->tokens[i];
        if (is_open(token)) depth++;
        else if (is_close(token)) depth--;
        else if (depth == least && (token->is_word || token->is_infix) && listed(texts, token->text)) found = outer_of(unit, found, i);
        if (depth < least) { least = depth; found = NO_TOKEN; }
    }
    return found;
}

/* Whether the parentheses that open at the token hold the whole condition, and close before the block. */
static bool holds(const unit_t *unit, Size_t open, reach_t condition, reach_t block) {
    const Size_t close = next_of(unit, open + 1, " ) ] } ");
    if (close == unit->count || unit->tokens[close].start < condition.last) return FALSE;
    return !block.known || block.first >= unit->tokens[close].end;
}

/* The keyword before the "(", when these are the parentheses of the condition. In for (START; CONDITION; STEP) a semicolon
 * is before that. */
static SSize_t keyword_before(const unit_t *unit, Size_t open, int semicolons, reach_t condition, reach_t block) {
    const bool is_for = unit->tokens[open - 1].text[0] == 'f';
    if (semicolons != is_for) return NO_TOKEN;
    return is_for || holds(unit, open, condition, block) ? (SSize_t)open - 1 : NO_TOKEN;
}

/* The keyword of KEYWORD (CONDITION) BLOCK: the one whose parentheses hold the whole condition,
 * and close before the block. */
static SSize_t keyword_around(const unit_t *unit, reach_t condition, reach_t block) {
    const token_t *tokens = unit->tokens;
    Size_t i = token_from(unit, condition.first);
    int depth = 0, semicolons = 0;
    while (i-- > 0) {
        if (tokens[i].end > condition.first) continue;
        if (is_close(&tokens[i])) depth++;
        else if (is_open(&tokens[i]) && depth) depth--;
        else if (*tokens[i].text == '(' && i && has_condition(&tokens[i - 1])) return keyword_before(unit, i, semicolons, condition, block);
        else if (is_open(&tokens[i])) semicolons = 0;
        else if (*tokens[i].text == ';' && !depth) semicolons++;
    }
    return NO_TOKEN;
}

static bool is_logic(const OP *op) { return op->op_type == OP_AND || op->op_type == OP_OR; }

static SSize_t find_token(const OP *op, const unit_t *unit, reach_t left, reach_t right, bool quoted) {
    const bool has_both = left.known && right.known;
    /* BODY if CONDITION: the condition is the first operand, but comes later in the source. */
    const bool is_after = has_both && right.first < left.first;
    SSize_t found = NO_TOKEN;
    if (is_after && is_logic(op)) found = token_between(unit, right.last, left.first, " if unless while until ");
    else if (has_both && !is_after) found = token_between(unit, left.last, right.first, texts_of(op->op_type));
    if (found != NO_TOKEN) return found;
    if (left.known && (is_logic(op) || op->op_type == OP_COND_EXPR)) found = keyword_around(unit, left, right);
    if (found != NO_TOKEN) return found;
    /* "a $b" is a concatenation, and has no operator. */
    return quoted || (op->op_type == OP_CONCAT && (left.quoted || right.quoted)) ? IN_QUOTE : NO_TOKEN;
}

/* KEYWORD (CONDITION) BLOCK, and not BODY KEYWORD CONDITION. The parser puts something on top of the first "(" at once. */
static bool has_parentheses(const unit_t *unit, SSize_t token) {
    const token_t *tokens = unit->tokens;
    if ((Size_t)token + 1 >= unit->count) return FALSE;
    return *tokens[token].text == 'e' || (tokens[token].is_first && tokens[token + 1].depth > tokens[token].depth + 1);
}

/* The condition of the keyword or the "?" at the token. */
static range_t condition_of(const unit_t *unit, SSize_t token, expression_t expression) {
    const token_t *tokens = unit->tokens;
    range_t found = { FALSE, FALSE, 0, 0, 0 };
    Size_t i = token;
    if (*tokens[token].text == '?') { found = expression.range; found.before = tokens[token].start; return found; }
    if (!has_condition(&tokens[token])) return found;
    if (has_parentheses(unit, token)) {
        i++;
        /* for (START; CONDITION; STEP) */
        if (*tokens[token].text == 'f') i = next_of(unit, i + 1, " ; ");
        if (i == unit->count) return found;
    }
    found.after = tokens[i].end;
    i = next_of(unit, i + 1, " ) ] } ; ");
    if (i == unit->count) return found;
    found.before = tokens[i].start;
    found.known = TRUE;
    return found;
}

/* The lines below a <<HERE belong to it, and nothing can be added to the last of them. */
static bool has_here_document(const unit_t *unit, range_t range) {
    const U32 last_line = PLACE_LINE(range.before);
    Size_t i;
    for (i = token_from(unit, PLACE(PLACE_LINE(range.after), 0)); i < unit->count && PLACE_LINE(unit->tokens[i].start) < last_line; i++) {
        if (strEQ(unit->tokens[i].text, "<<") && !unit->tokens[i].is_infix) return TRUE;
    }
    return FALSE;
}

static void store_range(pTHX_ HV *result, const char *name, const unit_t *unit, range_t range) {
    const Size_t end = range.known ? token_from(unit, range.before) : 0;
    /* Of if (CORE::time) no token is known. */
    const place_t last = end && unit->tokens[end - 1].start > range.after ? unit->tokens[end - 1].start : range.after;
    /* The place of a value is a guess, that is wrong for a string of several lines. */
    const place_t gap = end > 1 && last > range.after && unit->tokens[end - 1].is_value ? unit->tokens[end - 2].end : last;
    const place_t places[] = { range.after, range.first, gap, last, range.before };
    AV *list;
    int i;
    if (!range.known || has_here_document(unit, range)) return;
    list = newAV();
    for (i = 0; i < 5; i++) { av_push(list, newSVuv(PLACE_LINE(places[i]))); av_push(list, newSVuv(PLACE_COLUMN(places[i]))); }
    av_push(list, newSVuv(range.after_name));
    (void)hv_store(result, name, strlen(name), newRV_noinc((SV *)list), 0);
}

static void describe(pTHX_ HV *result, const unit_t *unit, SSize_t token, reach_t whole, expression_t expression) {
    (void)hv_stores(result, "file", newSVpv(unit->name, 0));
    if (token >= 0) {
        const token_t *found = &unit->tokens[token];
        (void)hv_stores(result, "text", newSVpv(found->text, 0));
        (void)hv_stores(result, "line", newSVuv(PLACE_LINE(found->start)));
        (void)hv_stores(result, "column", newSVuv(PLACE_COLUMN(found->start)));
        /* The parser also puts STATEMENT if CONDITION together from three. */
        if (expression.operator != found->start || has_condition(found)) expression.range.known = FALSE;
        store_range(aTHX_ result, "condition", unit, condition_of(unit, token, expression));
        if (expression.has_end) store_range(aTHX_ result, "expression", unit, expression.range);
        return;
    }
    (void)hv_stores(result, "unknown", newSVpv(token == AMBIGUOUS ? "ambiguous" : token == IN_QUOTE ? "in a quote" : "no token", 0));
    if (whole.known) (void)hv_stores(result, "near", newSVuv(PLACE_LINE(whole.first)));
}

/* Adds an operator, which is described later. */
static HV *new_result(pTHX_ const OP *op, SSize_t parent) {
    HV *result = newHV();
    (void)hv_stores(result, "op", newSVpv(PL_op_name[op->op_type], 0));
    (void)hv_stores(result, "address", newSVuv(PTR2UV(op)));
    /* The nearest operator around this one, as an index of the recording.results. */
    if (parent >= 0) (void)hv_stores(result, "parent", newSViv(parent));
    av_push(recording.results, newRV_noinc((SV *)result));
    return result;
}

static void extend(reach_t *whole, reach_t part) {
    if (part.quoted) whole->quoted = TRUE;
    if (!part.known) return;
    if (!whole->known || part.first < whole->first) whole->first = part.first;
    if (!whole->known || part.last > whole->last) whole->last = part.last;
    whole->known = TRUE;
}

/* An op made of others is made late, when the lexer has already read on. So this is only for one whose operands have no place. */
static reach_t own_reach(const OP *op, const entry_t *entry, reach_t reach) {
    if (!entry->op || is_added(op)) return reach;
    reach.known = TRUE;
    reach.quoted = entry->quoted;
    reach.first = reach.last = entry->at;
    return reach;
}

/* s/PATTERN/EXPRESSION/e does not have the expression as an operand. */
static const OP *replacement_of(const OP *op) { return op->op_type == OP_SUBST ? cPMOPx(op)->op_pmreplrootu.op_pmreplroot : NULL; }

/* Lists the operators from the outside to the inside, and returns the reach of the op. */
static reach_t report(pTHX_ const OP *op, U32 unit, SSize_t parent) {
    static const reach_t nothing = { FALSE, FALSE, 0, 0 };
    static const entry_t no_entry = { NULL, 0, FALSE, 0, { { FALSE, FALSE, 0, 0, 0 }, 0, FALSE } };
    reach_t whole = nothing, operands[2] = { nothing, nothing };
    const entry_t *entry = entry_of(op);
    const OP *written = without_implicit_topic(aTHX_ op);
    const OP *kid = !written && (op->op_flags & OPf_KIDS) ? cUNOPx(op)->op_first : NULL;
    const OP *replacement = replacement_of(op);
    HV *result = NULL;
    int i;
    if (entry->unit != unit) entry = &no_entry;
    if (texts_of(op->op_type) && !is_implicit(op)) {
        result = new_result(aTHX_ op, parent);
        parent = av_top_index(recording.results);
    }
    if (written) whole = report(aTHX_ written, unit, parent);
    for (i = 0; kid; kid = OpSIBLING(kid), i++) {
        const reach_t reach = report(aTHX_ kid, unit, parent);
        if (i < 2) operands[i] = reach;
        extend(&whole, reach);
    }
    /* This is inside of a quote. */
    if (replacement) (void)report(aTHX_ replacement, unit, parent);
    if (!whole.known) whole = own_reach(op, entry, whole);
    if (result) {
        const unit_t *source = &recording.units[unit];
        describe(aTHX_ result, source, find_token(op, source, operands[0], operands[1], entry->quoted), whole, entry->expression);
    }
    return whole;
}

/* The parser often needs one more token to know that an operand is complete. The op then ends
 * where that token begins, not where the lexer is now. */
static place_t before_lookahead(pTHX_ const unit_t *unit, place_t now) {
    const token_t *token;
    const char *begin = SvPVX(PL_parser->linestr), *p = PL_parser->bufptr;
    U32 column = PLACE_COLUMN(now), end_column = 0;
    if (!unit->count) return now;
    token = &unit->tokens[unit->count - 1];
    if (PLACE_LINE(token->end) == PLACE_LINE(now)) end_column = PLACE_COLUMN(token->end);
    /* Only space since the last token: that token is what the parser holds. */
    while (column > end_column && p > begin && isSPACE(p[-1])) { p--; column--; }
    return column <= end_column ? token->start : now;
}

/* How far the lexer has read, outside of a quote. */
static place_t place_now(pTHX_ unit_t *unit) {
    const char *at = PL_parser->bufptr;
    const bool looked_ahead = PL_parser->yychar != NO_LOOKAHEAD;
    place_t now;
    /* The lexer makes some ops itself, in the middle of a token. The line number is the one
     * of the token then, but bufptr still is where the lexer started to look for it. */
    if (!looked_ahead && PL_parser->oldbufptr == at) at = after_space(aTHX_ at);
    now = place_of(aTHX_ at);
    if (!looked_ahead) {
        const place_t start = place_of(aTHX_ after_space(aTHX_ PL_parser->oldbufptr));
        const token_t *last = unit->count ? &unit->tokens[unit->count - 1] : NULL;
        /* Not a token that a hook was called for */
        if (!last || (start > last->start && start >= last->end)) { settle(aTHX_ unit, start); (void)add_value(aTHX_ unit, start); }
    }
    /* The lexer only moves forward. After a quote of several lines the line number does not. */
    if (now > unit->last_seen) unit->last_seen = now; else now = unit->last_seen;
    return looked_ahead ? before_lookahead(aTHX_ unit, now) : now;
}

/* Whether the parser has just read A ? B : C or A OPERATOR B, and makes the op of it. */
static bool completes_expression(pTHX_ int type) {
    /* $x < $y may go on with < $z. The parser has put it together when it makes the op. */
    const int length = type == OP_COND_EXPR ? 5 : is_comparison(type) ? 1 : 3;
    return PL_parser->yylen == length && texts_of(type);
}

static OP *on_check(pTHX_ OP *op, int type) {
    unit_t *unit = current_unit(aTHX);
    OP *checked;
    entry_t *entry, made;
    if (!unit) return previous_check[type](aTHX_ op);
    Zero(&made, 1, entry_t);
    made.unit = unit - recording.units;
    made.quoted = in_quote(aTHX);
    /* What is made from a quote belongs to the last place seen outside of it. */
    if (made.quoted) { made.at = unit->last_seen; settle_quote(aTHX_ unit); }
    else {
        made.at = place_now(aTHX_ unit);
        if (completes_expression(aTHX_ type)) made.expression = expression_now(aTHX_ unit);
    }
    entry = remember(op); made.op = op; *entry = made;
    checked = previous_check[type](aTHX_ op);
    if (checked && checked != op) {
        entry = remember(checked); made.op = checked;
        /* $x = $y + 1 becomes the "add", which is not new */
        if (!made.expression.range.known) made.expression = entry->expression;
        *entry = made;
    }
    /* The body of a sub or of a file is complete, and Perl has not optimized it yet. */
    if (checked && (type == OP_LEAVESUB || type == OP_LEAVESUBLV || type == OP_LEAVEEVAL)) (void)report(aTHX_ checked, made.unit, -1);
    if (type == OP_LEAVEEVAL) recording.units[made.unit].parser = NULL;
    return checked;
}

/*
 * Perl calls PL_check[type](op), and the type is not always op->op_type: split / / is
 * checked as OP_SPLIT while it still is another op. The function called is the only one
 * who knows the type, so there is one function for each.
 */
#define EACH_DIGIT(X, prefix) X(prefix##0) X(prefix##1) X(prefix##2) X(prefix##3) X(prefix##4) X(prefix##5) X(prefix##6) X(prefix##7)
#define EACH_TYPE(X) EACH_64(X, 00) EACH_64(X, 01) EACH_64(X, 02) EACH_64(X, 03) EACH_64(X, 04) EACH_64(X, 05) EACH_64(X, 06) EACH_64(X, 07)
#define EACH_64(X, prefix) \
    EACH_DIGIT(X, prefix##0) EACH_DIGIT(X, prefix##1) EACH_DIGIT(X, prefix##2) EACH_DIGIT(X, prefix##3) \
    EACH_DIGIT(X, prefix##4) EACH_DIGIT(X, prefix##5) EACH_DIGIT(X, prefix##6) EACH_DIGIT(X, prefix##7)
#define DEFINE_CHECK(type) static OP *check_##type(pTHX_ OP *op) { return on_check(aTHX_ op, type); }
#define NAME_CHECK(type) check_##type,
EACH_TYPE(DEFINE_CHECK)
static const Perl_check_t check_of_type[] = { EACH_TYPE(NAME_CHECK) };
STATIC_ASSERT_DECL(C_ARRAY_LENGTH(check_of_type) >= MAXO);

MODULE = B::SourceMap  PACKAGE = B::SourceMap

PROTOTYPES: DISABLE

void
_start(AV *paths)
  PREINIT:
    int i;
  CODE:
    if (recording.active) croak("B::SourceMap is already recording");
    /* These do nothing the second time */
    for (i = 0; i < MAXO; i++) if (!must_stay_unhooked(i)) wrap_op_checker(i, check_of_type[i], &previous_check[i]);
    wrap_keyword_plugin(on_word, &previous_keyword_plugin);
    wrap_infix_plugin(on_infix, &previous_infix_plugin);
    recording.paths = newAV();
    for (i = 0; i <= av_top_index(paths); i++) av_push(recording.paths, newSVsv(*av_fetch(paths, i, FALSE)));
    recording.results = newAV();
    recording.entry_size = 4096; Newxz(recording.entries, recording.entry_size, entry_t);
    recording.active = TRUE;

SV *
_stop()
  PREINIT:
    U32 i;
  CODE:
    if (!recording.active) croak("B::SourceMap is not recording");
    recording.active = FALSE;
    for (i = 0; i < recording.unit_count; i++) { Safefree(recording.units[i].name); Safefree(recording.units[i].tokens); }
    Safefree(recording.units); recording.units = NULL; recording.unit_count = 0;
    Safefree(recording.entries); recording.entries = NULL; recording.entry_size = recording.entry_count = 0;
    SvREFCNT_dec(recording.paths); recording.paths = NULL;
    RETVAL = newRV_noinc((SV *)recording.results);
    recording.results = NULL;
  OUTPUT:
    RETVAL

SV *
_tokens()
  CODE:
    AV *list = newAV();
    U32 i; Size_t j;
    for (i = 0; i < recording.unit_count; i++) for (j = 0; j < recording.units[i].count; j++) {
        const token_t *token = &recording.units[i].tokens[j];
        av_push(list, newSVpvf("%" UVuf ":%" UVuf " %s%s @%u", (UV)PLACE_LINE(token->start), (UV)PLACE_COLUMN(token->start), token->text, token->is_word ? "" : token->is_infix ? " (infix)" : " (prefix)", (unsigned)token->depth));
    }
    RETVAL = newRV_noinc((SV *)list);
  OUTPUT:
    RETVAL
