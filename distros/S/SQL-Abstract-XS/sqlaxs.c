/* Copyright (C) 2026, Sebastian Riedel.
 *
 * This program is free software, you can redistribute it and/or modify it under the same terms as Perl itself. */

/* SQL generation in one pass: the arguments are walked once and the statement is written straight into the result
 * string, there is no intermediate tree. Every function here is a port of the default code path of one or more
 * SQL::Abstract 2.000004 and SQL::Abstract::Pg 1.01 methods, named in the comment above it. Rules that keep it safe:
 *
 * - No Perl code runs while a statement is generated. Get-magic of the arguments is run up front (XS.xs), tied
 *   and magical data is refused afterwards, and neither undef nor references are ever stringified.
 * - Everything allocated is owned by a mortal, so exceptions can be thrown anywhere.
 * - Nesting is limited, so circular data ends in an exception and not in a stack overflow.
 * - All writes to the statement go through NEED.
 *
 * See docs/Design.md for the longer explanation. */

#define PERL_NO_GET_CONTEXT
#include "sqlaxs.h"

#define MAX_DEPTH  100 /* nested data structures */
#define MAX_OP     64  /* operator or function name from a hash key */
#define MAX_OPT    8   /* quote_char, escape_char and name_sep */
#define MAX_LIT    64  /* sqltrue and sqlfalse */
#define SMALL_KEYS 12  /* hash keys sorted without allocating */
#define SMALL_OPEN 8   /* parentheses around literal SQL matched without allocating */

/* What PostgreSQL takes at most. Data that uses the same array or hash in many places can ask for far more than its
 * own size, and that ends here and not when memory runs out. */
#define MAX_SQL   0x3fffffff
#define MAX_BINDS 65535

/* Expressions looked at. Shared data that turns into no SQL at all is not stopped by the limits above, and takes
 * time and not memory. MAX_BINDS values that are all nested MAX_DEPTH deep stay below this. The bytes of a name that
 * is checked and not written count too (check_ident). */
#define MAX_STEPS 0xffffff

typedef sqlaxs_ctx   ctx;
typedef sqlaxs_slice slice;

/* Parsed once in new(), so options cost nothing per statement */
struct sqlaxs_opts {
  char quote_left[MAX_OPT], quote_right[MAX_OPT], escape[MAX_OPT], name_sep[MAX_OPT];
  char cmp[MAX_OP + 2], cmp_json[MAX_OP + 2], cmp_raw[MAX_OP];
  char sqltrue[MAX_LIT], sqlfalse[MAX_LIT];
  U8   quote_left_len, quote_right_len, escape_len, name_sep_len;
  U8   cmp_len, cmp_json_len, cmp_raw_len, sqltrue_len, sqlfalse_len;
  I8   cmp_null;      /* "column => undef" is IS NULL (1), IS NOT NULL (0) or an error (-1) */
  bool lower, columns, logic_or, whole_names;
  bool simple;        /* one byte closes and escapes a quoted identifier */
  bool sqlite;        /* the dialect is SQLite and not Pg */
  bool taint;         /* an option that ends up in every statement was tainted */
};

/* Its address marks our objects, see make_object */
static const MGVTBL sqlaxs_vtbl = {0, 0, 0, 0, 0, 0, 0, 0};

/* What an expression turned into. SQL::Abstract tells "expanded to nothing" (UNDEF) from "rendered as an empty
 * string" (EMPTY) when it decides about parentheses, so we have to as well. */
enum { R_UNDEF, R_EMPTY, R_SQL };

/* SQL::Abstract::_refkind, VALUE is a plain scalar or an object and always ends up as a bind value */
enum { T_UNDEF, T_VALUE, T_HASH, T_ARRAY, T_LIT, T_LITBIND };

enum {
  K_GENERIC,
  K_IN,
  K_NOT_IN,
  K_BETWEEN,
  K_NOT_BETWEEN,
  K_AND,
  K_OR,
  K_IS,
  K_IS_NOT,
  K_IDENT,
  K_VALUE,
  K_JSON,
  K_NOT,
  K_NEST,
  K_BOOL,
  K_FUNC,
  K_BIND,    /* -bind and -nest with a column are not supported */
  K_NODE,    /* node types of SQL::Abstract's tree, they are plain operators after a column */
  K_RENDER   /* operators SQL::Abstract only uses internally */
};

/* A leading "-and" or "-or" in a list of values */
enum { LOGIC_NONE, LOGIC_AND, LOGIC_OR };

enum { DIR_NONE, DIR_ASC, DIR_DESC };

/* Elements of an array can be missing */
#define ELEM(a, i) ((a)[i] ? (a)[i] : &PL_sv_undef)
#define COUNT(av)  ((SSize_t)(AvFILLp(av) + 1)) /* AvFILL would ask magic for the length */

/* Comparisons with a string literal, so nobody has to count its characters. memEQs, memNEs and foldEQ are
 * Perl's own. */
#define LIT_LEN(lit)             (sizeof(lit) - 1)
#define BEGINS(p, len, lit)      ((STRLEN)(len) >= LIT_LEN(lit) && memEQ(p, "" lit "", LIT_LEN(lit)))
#define FOLD_EQS(p, len, lit)    ((STRLEN)(len) == LIT_LEN(lit) && foldEQ(p, "" lit "", LIT_LEN(lit)))
#define FOLD_BEGINS(p, len, lit) ((STRLEN)(len) >= LIT_LEN(lit) && foldEQ(p, "" lit "", LIT_LEN(lit)))

#define DEEPER \
  STMT_START { \
    if (++c->depth > MAX_DEPTH) croak("Data structure is nested too deeply"); \
    if (++c->steps > MAX_STEPS) croak("Data structure is too large"); \
  } STMT_END
#define SHALLOWER c->depth--

/*
 * Output
 */

static void grow(pTHX_ ctx *c, STRLEN n) {
  STRLEN want = c->cur + n;
  if (want < n || want > MAX_SQL) croak("SQL statement is too long");
  want += want / 2;
  if (want > MAX_SQL) want = MAX_SQL;
  SvCUR_set(c->sv, c->cur);
  c->buf = SvGROW(c->sv, want + 1);
  c->cap = SvLEN(c->sv) - 1;
}

#define NEED(n) \
  STMT_START { \
    if ((STRLEN)(c->cap - c->cur) < (STRLEN)(n)) grow(aTHX_ c, (n)); \
  } STMT_END

static void put(pTHX_ ctx *c, const char *p, STRLEN n) {
  NEED(n);
  Copy(p, c->buf + c->cur, n, char);
  c->cur += n;
}

#define PUT(s) put(aTHX_ c, "" s "", sizeof(s) - 1)

/* Keywords in both cases, "case => 'lower'" picks the second */
#define KW(up, lo) put(aTHX_ c, c->opts->lower ? "" lo "" : "" up "", sizeof(up) - 1)

#define LOGIC(use_or) \
  STMT_START { \
    if (use_or) KW(" OR ", " or "); \
    else KW(" AND ", " and "); \
  } STMT_END

/* A word from the input as a keyword: upper case, unless "case => 'lower'" leaves it the way it is */
static void put_keyword(pTHX_ ctx *c, const char *p, STRLEN n) {
  STRLEN i;
  NEED(n);
  for (i = 0; i < n; i++) c->buf[c->cur++] = c->opts->lower ? p[i] : toUPPER(p[i]);
}

/* The sqltrue and sqlfalse options */
static void put_truth(pTHX_ ctx *c, bool is_true) {
  if (is_true) put(aTHX_ c, c->opts->sqltrue, c->opts->sqltrue_len);
  else put(aTHX_ c, c->opts->sqlfalse, c->opts->sqlfalse_len);
}

/* The same bytes with and without the UTF-8 flag. Perl's is_utf8_invariant_string takes a length of 0 for "use
 * strlen", and our strings can be empty and are not terminated. */
static bool is_ascii(const char *p, STRLEN len) {
  STRLEN i;
  for (i = 0; i < len; i++)
    if (!UTF8_IS_INVARIANT((U8)p[i])) return FALSE;
  return TRUE;
}

/* Byte and character strings can meet in one statement, which becomes a character string then */
static void recode(pTHX_ ctx *c, slice *s) {
  SV *upgraded;

  /* The statement so far is the same in both encodings if it is ASCII. If it is not, upgrading it would move
   * everything the callers remember positions of, so the statement is generated again as characters (finish). */
  if (s->utf8) {
    if (!is_ascii(c->buf, c->cur)) c->restart = TRUE;
    c->utf8 = TRUE;
    return;
  }

  /* The statement is characters already, and these bytes become characters too */
  s->utf8 = TRUE;
  if (is_ascii(s->p, s->len)) return;
  upgraded = newSVpvn_flags(s->p, s->len, SVs_TEMP);
  sv_utf8_upgrade_nomg(upgraded);
  s->p   = SvPVX(upgraded);
  s->len = SvCUR(upgraded);
}

/* Afterwards the string has the encoding of the statement */
#define RECODE(s) \
  STMT_START { \
    if ((s).utf8 != c->utf8) recode(aTHX_ c, &(s)); \
  } STMT_END

/* For error messages: the start of a name, on one line, so it cannot make up log entries */
static SV *show(pTHX_ const char *p, STRLEN len, bool utf8) {
  SV    *sv;
  char  *s;
  STRLEN i;

  if (len > 60) {
    len = 60;
    if (utf8)
      while (len && UTF8_IS_CONTINUATION((U8)p[len])) len--;
  }
  sv = newSVpvn_flags(p, len, SVs_TEMP | (utf8 ? SVf_UTF8 : 0));
  s  = SvPVX(sv);
  for (i = 0; i < len; i++)
    if (isCNTRL_A(s[i])) s[i] = '?';
  return sv;
}

/* A slice as the argument for "%" SVf */
#define SHOW(s) SVfARG(show(aTHX_ (s)->p, (s)->len, (s)->utf8))

/*
 * Input
 */

/* Only taint magic is allowed on a value, it runs no code */
static void check_magic(SV *sv) {
  MAGIC *mg;
  for (mg = SvMAGIC(sv); mg; mg = mg->mg_moremagic)
    if (mg->mg_type != PERL_MAGIC_taint && mg->mg_virtual && mg->mg_virtual->svt_get)
      croak("Tied and magical values are not supported");
}

/* Weak references and XS modules that attach data leave magic on arrays and hashes that nothing we call looks at.
 * Everything else (tied, shared, %ENV, magic that wants to be called for reads or writes ...) would run code or
 * return data that changes while we walk it. */
static void check_container(SV *sv) {
  MAGIC *mg;
  if (SvGMAGICAL(sv) || SvSMAGICAL(sv)) croak("Tied and magical arrays and hashes are not supported");
  for (mg = SvMAGIC(sv); mg; mg = mg->mg_moremagic)
    if (mg->mg_type != PERL_MAGIC_backref && mg->mg_type != PERL_MAGIC_arylen_p && mg->mg_type != PERL_MAGIC_ext)
      croak("Tied and magical arrays and hashes are not supported");
}

/* SQL::Abstract::_refkind: what a value is, without asking it anything */
static int ref_kind(SV *v) {
  SV *rv;

  if (SvGMAGICAL(v)) check_magic(v);
  if (!SvROK(v)) return SvOK(v) ? T_VALUE : T_UNDEF;
  rv = SvRV(v);
  if (SvOBJECT(rv)) return T_VALUE;
  if (SvTYPE(rv) == SVt_PVHV || SvTYPE(rv) == SVt_PVAV) {
    if (SvMAGICAL(rv)) check_container(rv);
    return SvTYPE(rv) == SVt_PVHV ? T_HASH : T_ARRAY;
  }
  if (SvTYPE(rv) > SVt_PVMG) croak("Code, glob and other exotic references are not supported");
  if (SvGMAGICAL(rv)) check_magic(rv);
  if (!SvROK(rv)) return T_LIT;
  rv = SvRV(rv);
  if (SvOBJECT(rv) || SvTYPE(rv) != SVt_PVAV) croak("References to references are not supported, except \\[$sql, @bind]");
  if (SvMAGICAL(rv)) check_container(rv);
  return T_LITBIND;
}

/* An option that may be missing */
static int option_kind(SV *v) {
  return v ? ref_kind(v) : T_UNDEF;
}

/* The elements of an array reference, read them with ELEM */
static SV **elems(SV *ref, SSize_t *n) {
  AV *av = (AV *)SvRV(ref);
  *n     = COUNT(av);
  return AvARRAY(av);
}

/* String that becomes part of the statement. Undef is not stringified (no warning handler can run), and neither are
 * references (no overloading can run). */
static slice string_of(pTHX_ ctx *c, SV *sv, const char *what) {
  slice s;

  if (SvGMAGICAL(sv)) {
    check_magic(sv);
    if (c && SvTAINTED(sv)) c->taint = TRUE;
  }
  if (SvROK(sv)) croak("%s must be a string, not a reference", what);
  if (!SvOK(sv)) croak("%s must be a string, not undef", what);
  s.p    = SvPV_nomg_const(sv, s.len);
  s.utf8 = cBOOL(SvUTF8(sv));
  return s;
}

static slice key_slice(const HE *he) {
  slice s;
  s.p    = HeKEY(he);
  s.len  = HeKLEN(he);
  s.utf8 = cBOOL(HeUTF8(he));
  return s;
}

static SV **fetch_key(pTHX_ HV *h, const slice *key, I32 lval) {
  return hv_fetch(h, key->p, key->utf8 ? -(I32)key->len : (I32)key->len, lval);
}

/* Perl's idea of truth, but without asking objects */
static bool truthy(pTHX_ SV *v) {
  int t = ref_kind(v);
  if (t == T_UNDEF) return FALSE;
  if (t != T_VALUE || SvROK(v)) return TRUE;
  return cBOOL(SvTRUE_nomg(v));
}

static bool has_prefix(const HE *he, char ch) {
  return HeKLEN(he) > 0 && HeKEY(he)[0] == ch;
}

/* The next character of a key, for comparing keys with and without the UTF-8 flag by character. Perl's
 * bytes_cmp_utf8 warns about malformed UTF-8, and a warning handler is Perl code. Its macros for decoding are not in
 * perlapi, so the two bytes are taken apart here. */
static unsigned key_unit(const U8 **p, const U8 *end, bool utf8) {
  U8 ch = *(*p)++;

  /* Two bytes for a character below 256. Every other byte counts for itself and is larger than all of those, which
   * is the order of the characters for valid UTF-8, and still one order for all keys if it is broken. */
  if (!utf8 || UTF8_IS_INVARIANT(ch)) return ch;
  if ((ch == 0xc2 || ch == 0xc3) && *p < end && (**p & 0xc0) == 0x80) return ((ch & 0x03u) << 6) | (*(*p)++ & 0x3fu);
  return 0x100u + ch;
}

/* "sort keys" compares characters, so keys with and without the UTF-8 flag cannot just be compared as bytes */
static int key_cmp(const HE *a, const HE *b) {
  STRLEN    la = HeKLEN(a), lb = HeKLEN(b);
  const U8 *pa = (const U8 *)HeKEY(a), *pb = (const U8 *)HeKEY(b), *ea = pa + la, *eb = pb + lb;
  int       r;

  if (!HeUTF8(a) && !HeUTF8(b)) {
    r = memcmp(pa, pb, la < lb ? la : lb);
    return r ? r : (la > lb) - (la < lb);
  }
  while (pa < ea && pb < eb) {
    unsigned ua = key_unit(&pa, ea, cBOOL(HeUTF8(a))), ub = key_unit(&pb, eb, cBOOL(HeUTF8(b)));
    if (ua != ub) return ua < ub ? -1 : 1;
  }
  return (pa < ea) - (pb < eb);
}

static int key_cmp_qsort(const void *a, const void *b) {
  return key_cmp(*(HE *const *)a, *(HE *const *)b);
}

/* Hash entries in the order of "sort keys %$hash". They stay valid because nothing can change the hash while we
 * walk it. Iterating to the end leaves the iterator of the hash reset, like "keys" does. */
static HE **sorted(pTHX_ HV *h, HE **small, I32 *np) {
  I32  max = hv_iterinit(h), n = 0, a, b;
  HE **v   = small, *he;

  if (max > SMALL_KEYS) v = (HE **)SvPVX(sv_2mortal(newSV((STRLEN)max * sizeof(HE *))));
  while ((he = hv_iternext(h)))
    if (n < max) v[n++] = he;
  if (n > SMALL_KEYS) qsort(v, n, sizeof(HE *), key_cmp_qsort);
  else
    for (a = 1; a < n; a++) {
      HE *x = v[a];
      for (b = a; b > 0 && key_cmp(v[b - 1], x) > 0; b--) v[b] = v[b - 1];
      v[b] = x;
    }
  *np = n;
  return v;
}

/*
 * Bind values
 */

static void push_bind(pTHX_ ctx *c, SV *sv) {
  if (c->nbind == c->capbind) {
    SSize_t cap = c->capbind * 2 < MAX_BINDS ? c->capbind * 2 : MAX_BINDS;
    SV     *b;
    if (c->nbind == MAX_BINDS) croak("More than %d bind values are not supported", MAX_BINDS);
    b = sv_2mortal(newSV((STRLEN)cap * sizeof(SV *)));
    Copy(c->bind, SvPVX(b), c->nbind, SV *);
    c->bind    = (SV **)SvPVX(b);
    c->capbind = cap;
  }
  c->bind[c->nbind++] = sv;
}

/* The caller gets copies, like "return @bind" would make them */
static void push_copy(pTHX_ ctx *c, SV *v) {
  if (SvGMAGICAL(v)) check_magic(v);
  push_bind(aTHX_ c, sv_mortalcopy(v));
}

/* SQL::Abstract::_bindtype */
static void push_value(pTHX_ ctx *c, SV *v) {
  const slice *col = c->col;
  AV          *pair;

  if (!c->opts->columns) {
    push_copy(aTHX_ c, v);
    return;
  }
  if (SvGMAGICAL(v)) check_magic(v);
  pair = newAV();
  push_bind(aTHX_ c, sv_2mortal(newRV_noinc((SV *)pair)));
  av_push(pair, col ? newSVpvn_flags(col->p, col->len, col->utf8 ? SVf_UTF8 : 0) : newSV(0));
  av_push(pair, newSVsv(v));
}

/* SQL::Abstract::_render_bind */
static void placeholder(pTHX_ ctx *c, SV *v) {
  PUT("?");
  push_value(aTHX_ c, v);
}

/* -json => $value, the unary operator SQL::Abstract::Pg adds */
static void push_json(pTHX_ ctx *c, SV *v) {
  HV *h;

  if (SvGMAGICAL(v)) check_magic(v);
  h = newHV();
  push_bind(aTHX_ c, sv_2mortal(newRV_noinc((SV *)h)));
  (void)hv_stores(h, "json", newSVsv(v));
}

static void json_placeholder(pTHX_ ctx *c, SV *v) {
  push_json(aTHX_ c, v);
  PUT("?");
}

/* SQL::Abstract::_assert_bindval_matches_bindtype */
static void check_pair(pTHX_ SV *v) {
  if (ref_kind(v) != T_ARRAY || COUNT((AV *)SvRV(v)) != 2)
    croak("bindtype 'columns' selected, you need to pass: [column_name => bind_value]");
}

/*
 * Literal SQL and identifiers
 */

/* \'sql' */
static void literal(pTHX_ ctx *c, SV *sv) {
  slice s = string_of(aTHX_ c, sv, "Literal SQL");

  if (!s.len) croak("Literal SQL must not be empty");
  RECODE(s);
  put(aTHX_ c, s.p, s.len);
}

/* The bind values of \[$sql, @bind]. SQL::Abstract::Pg takes them as they are in some places (raw). */
static void literal_values(pTHX_ ctx *c, AV *av, bool raw) {
  SSize_t n = COUNT(av), i;
  SV    **a = AvARRAY(av);

  for (i = 1; i < n; i++) {
    if (c->opts->columns && !raw) check_pair(aTHX_ ELEM(a, i));
    push_copy(aTHX_ c, ELEM(a, i));
  }
}

/* \[$sql, @bind] */
static void literal_binds(pTHX_ ctx *c, SV *ref, bool raw) {
  AV *av = (AV *)SvRV(SvRV(ref));

  if (COUNT(av) < 1) croak("Literal SQL with bind values must be in the form \\[$sql, @bind]");
  literal(aTHX_ c, ELEM(AvARRAY(av), 0));
  literal_values(aTHX_ c, av, raw);
}

/* SQL::Abstract::_assert_pass_injection_guard with the default guard: no ";" and no line that starts with "go " */
static void guard(pTHX_ const slice *s) {
  const char *end = s->p + s->len, *line = s->p, *word;
  bool        bad = cBOOL(memchr(s->p, ';', s->len));

  while (!bad && line < end) {
    word = line;
    while (word < end && isSPACE(*word)) word++;
    if (end - word >= 3 && foldEQ(word, "go", 2) && isSPACE(word[2])) bad = TRUE;
    else {
      line = (const char *)memchr(line, '\n', end - line);
      if (!line) break;
      line++;
    }
  }
  if (bad)
    croak("Possible SQL injection attempt '%" SVf "', use literal SQL (\\'...' or \\['...']) if this is intended",
      SHOW(s));
}

/* One part of a name in quotes, with the quote and escape characters in it escaped */
static void quote_part(pTHX_ ctx *c, const char *p, const char *end) {
  const sqlaxs_opts *o   = c->opts;
  STRLEN             n   = end - p, special;
  const char        *run = p;

  if (n == 1 && *p == '*') {
    PUT("*");
    return;
  }

  /* Nothing to escape, which is almost always the case */
  if (o->simple && !memchr(p, o->quote_right[0], n)) {
    NEED(n + o->quote_left_len + 1);
    Copy(o->quote_left, c->buf + c->cur, o->quote_left_len, char);
    c->cur += o->quote_left_len;
    Copy(p, c->buf + c->cur, n, char);
    c->cur += n;
    c->buf[c->cur++] = o->quote_right[0];
    return;
  }

  put(aTHX_ c, o->quote_left, o->quote_left_len);
  while (p < end) {
    n = end - p;
    if (n >= o->escape_len && memEQ(p, o->escape, o->escape_len)) special = o->escape_len;
    else if (n >= o->quote_right_len && memEQ(p, o->quote_right, o->quote_right_len)) special = o->quote_right_len;
    else {
      p++;
      continue;
    }
    put(aTHX_ c, run, p - run);
    put(aTHX_ c, o->escape, o->escape_len);
    run = p;
    p += special;
  }
  put(aTHX_ c, run, end - run);
  put(aTHX_ c, o->quote_right, o->quote_right_len);
}

/* SQL::Abstract::_quote and _expand_ident: split on name_sep, "*" stays bare, quote and escape characters are
 * escaped, and without quote_char the injection guard applies. Stricter than the original: no empty names, no empty
 * parts and no NUL bytes. */
static void ident(pTHX_ ctx *c, const slice *name) {
  const sqlaxs_opts *o       = c->opts;
  const char        *sep     = o->name_sep, *end, *part, *found;
  STRLEN             sep_len = o->name_sep_len;
  bool               quote   = cBOOL(o->quote_left_len);
  slice              s       = *name, piece;

  if (!s.len) croak("Identifiers must not be empty");
  if (memchr(s.p, '\0', s.len)) croak("Identifiers must not contain NUL bytes");
  RECODE(s);
  end = s.p + s.len;

  /* SQL::Abstract splits on "." if there is no name_sep. Only an empty one keeps quoted names in one piece. */
  if (!sep_len && !(quote && o->whole_names)) {
    sep     = ".";
    sep_len = 1;
  }

  for (part = s.p;; part = found + sep_len) {
    found = NULL;
    if (sep_len == 1) found = (const char *)memchr(part, sep[0], end - part);
    else if (sep_len) found = ninstr(part, end, sep, sep + sep_len);

    piece.p    = part;
    piece.len  = (found ? found : end) - part;
    piece.utf8 = s.utf8;
    if (!piece.len) croak("Identifier \"%" SVf "\" has an empty part", SHOW(&s));
    if (quote) quote_part(aTHX_ c, piece.p, piece.p + piece.len);
    else guard(aTHX_ &piece);
    if (!found) break;
    if (quote) put(aTHX_ c, sep, sep_len);
  }
  if (!quote) put(aTHX_ c, s.p, s.len);
}

/* A column that is checked like every other, for a condition that turns out not to need its name. Nothing of it is
 * kept, so the size of the statement does not limit this, and the bytes of the name count as work. */
static void check_ident(pTHX_ ctx *c, const slice *name) {
  STRLEN mark = c->cur;
  bool   utf8 = c->utf8, restart = c->restart;

  if (name->len > MAX_STEPS - c->steps) croak("Data structure is too large");
  c->steps += name->len;

  c->utf8 = name->utf8; /* nothing to recode, and nothing of this is kept */
  ident(aTHX_ c, name);
  c->cur     = mark;
  c->utf8    = utf8;
  c->restart = restart;
}

static void ident_sv(pTHX_ ctx *c, SV *v, const char *what) {
  slice s = string_of(aTHX_ c, v, what);
  ident(aTHX_ c, &s);
}

/* What SQL::Abstract::_quote accepts: a name, or a reference to literal SQL */
static void name_or_literal(pTHX_ ctx *c, SV *v, const char *what) {
  int t = ref_kind(v);
  if (t == T_LIT) literal(aTHX_ c, SvRV(v));
  else if (t == T_VALUE && !SvROK(v)) ident_sv(aTHX_ c, v, what);
  else croak("%s must be a string or a reference to literal SQL", what);
}

/*
 * Operators
 */

/* SQL::Abstract::_normalize_op: lower case, no leading "-", whitespace becomes "_". The result is in buf, which has
 * room for MAX_OP bytes. Stricter than the original: printable ASCII only, and no trailing digits, which
 * SQL::Abstract strips with a deprecation warning. */
static slice normalize(pTHX_ const slice *key, char *buf) {
  STRLEN i = key->len > 1 && key->p[0] == '-' ? 1 : 0, n = 0;
  bool   space = FALSE;
  slice  op;

  if (key->len - i > MAX_OP)
    croak("Operator \"%" SVf "...\" is too long", SVfARG(show(aTHX_ key->p, 20, FALSE)));
  for (; i < key->len; i++) {
    U8 ch = (U8)key->p[i];
    if (!isPRINT_A(ch)) croak("Operator \"%" SVf "\" contains unsupported characters", SHOW(key));
    if (ch == ' ') {
      if (!space) buf[n++] = '_';
      space = TRUE;
      continue;
    }
    space    = FALSE;
    buf[n++] = toLOWER(ch);
  }
  if (!n) croak("Operators must not be empty");
  if (isDIGIT(buf[n - 1])) croak("Operator \"%" SVf "\" must not end with a digit", SHOW(key));
  if (memchr(buf, ';', n)) guard(aTHX_ key);

  op.p    = buf;
  op.len  = n;
  op.utf8 = FALSE;
  return op;
}

/* What a normalized operator is */
static int op_kind(const slice *op) {
  static const struct {
    const char *name;
    U8          len, kind;
  } ops[] = {
    {STR_WITH_LEN("in"), K_IN},
    {STR_WITH_LEN("not_in"), K_NOT_IN},
    {STR_WITH_LEN("between"), K_BETWEEN},
    {STR_WITH_LEN("not_between"), K_NOT_BETWEEN},
    {STR_WITH_LEN("and"), K_AND},
    {STR_WITH_LEN("or"), K_OR},
    {STR_WITH_LEN("is"), K_IS},
    {STR_WITH_LEN("is_not"), K_IS_NOT},
    {STR_WITH_LEN("ident"), K_IDENT},
    {STR_WITH_LEN("value"), K_VALUE},
    {STR_WITH_LEN("json"), K_JSON},
    {STR_WITH_LEN("not"), K_NOT},
    {STR_WITH_LEN("nest"), K_NEST},
    {STR_WITH_LEN("bool"), K_BOOL},
    {STR_WITH_LEN("func"), K_FUNC},
    {STR_WITH_LEN("bind"), K_BIND},
    {STR_WITH_LEN("op"), K_NODE},
    {STR_WITH_LEN("row"), K_NODE},
    {STR_WITH_LEN("list"), K_NODE},
    {STR_WITH_LEN("values"), K_NODE},
    {STR_WITH_LEN("literal"), K_NODE},
    {STR_WITH_LEN("keyword"), K_NODE},
    {STR_WITH_LEN("select"), K_NODE},
    {STR_WITH_LEN("insert"), K_NODE},
    {STR_WITH_LEN("update"), K_NODE},
    {STR_WITH_LEN("delete"), K_NODE},
    {STR_WITH_LEN("asc"), K_RENDER},
    {STR_WITH_LEN("desc"), K_RENDER},
    {STR_WITH_LEN("is_null"), K_RENDER},
    {STR_WITH_LEN("is_not_null"), K_RENDER},
    {STR_WITH_LEN(","), K_RENDER}
  };
  unsigned i;

  /* Most operators are symbols */
  if (!isLOWER(op->p[0]) && op->p[0] != ',') return K_GENERIC;
  for (i = 0; i < C_ARRAY_LENGTH(ops); i++)
    if (ops[i].len == op->len && memEQ(ops[i].name, op->p, op->len)) return ops[i].kind;
  return K_GENERIC;
}

/* " OP ", the way SQL::Abstract::_render_op_multop turns the name into a keyword. Returns the number of bytes. */
static STRLEN render_op(char *d, const slice *op, bool lower) {
  STRLEN i;

  *d++ = ' ';
  for (i = 0; i < op->len; i++) {
    char ch = op->p[i];
    if (ch == '_') ch = ' ';
    else if (!lower) ch = toUPPER(ch);
    *d++ = ch;
  }
  *d = ' ';
  return op->len + 2;
}

/* SQL::Abstract::_dwim_op_to_is: does the operator mean IS NULL (1) or IS NOT NULL (0) when its value is undef, or
 * neither (-1) */
static int op_to_is(pTHX_ const sqlaxs_opts *o, const slice *normalized) {
  const char *op     = normalized->p;
  STRLEN      n      = normalized->len;
  bool        negate = FALSE;

  if (memEQs(op, n, "not")) return 0;
  if (memEQs(op, n, "=") || (n == o->cmp_raw_len && foldEQ(op, o->cmp_raw, n))) return 1;
  if (memEQs(op, n, "!=") || memEQs(op, n, "<>")) return 0;
  if (BEGINS(op, n, "is_")) {
    op += LIT_LEN("is_");
    n -= LIT_LEN("is_");
  }
  if (BEGINS(op, n, "not_")) {
    op += LIT_LEN("not_");
    n -= LIT_LEN("not_");
    negate = TRUE;
  }
  if (memEQs(op, n, "like") || memEQs(op, n, "rlike")) return !negate;
  return -1;
}

/* undef, or {-value => undef} */
static bool is_undef_value(pTHX_ SV *v) {
  SV **value;
  int  t = ref_kind(v);

  if (t != T_HASH) return t == T_UNDEF;
  value = hv_fetchs((HV *)SvRV(v), "-value", 0);
  return value && ref_kind(*value) == T_UNDEF;
}

/* A leading "-and" or "-or" picks the logic for a list of values */
static int logic_prefix(pTHX_ SV **a, SSize_t n) {
  SV         *first;
  const char *p;
  STRLEN      len;

  if (n < 1) return LOGIC_NONE;
  first = a[0];
  if (!first || ref_kind(first) != T_VALUE || SvROK(first) || !SvPOKp(first)) return LOGIC_NONE;
  p   = SvPVX_const(first);
  len = SvCUR(first);

  /* The original matches with "$", which allows a newline at the end */
  if (len && p[len - 1] == '\n') len--;
  if (FOLD_EQS(p, len, "-and")) return LOGIC_AND;
  if (FOLD_EQS(p, len, "-or")) return LOGIC_OR;
  return LOGIC_NONE;
}

/*
 * Expressions
 */

static int  expr(pTHX_ ctx *c, SV *e);
static int  pair_op(pTHX_ ctx *c, const slice *key, SV *value);
static void pair_ident(pTHX_ ctx *c, const slice *col, SV *value);
static void triple(pTHX_ ctx *c, const slice *col, const slice *op_key, SV *value);

/* An expression in a place where SQL::Abstract would silently drop an empty one and generate broken SQL */
static void operand(pTHX_ ctx *c, SV *v) {
  if (expr(aTHX_ c, v) != R_SQL) croak("Undef and empty expressions are not supported as operands");
}

/* An operand the original expands twice, which it only survives if no part of the expression is empty */
static void operand_whole(pTHX_ ctx *c, SV *v) {
  bool whole = c->whole;
  c->whole   = TRUE;
  operand(aTHX_ c, v);
  c->whole = whole;
}

/* "$column IS NULL" or "$column IS NOT NULL", for an operator that can mean one of them */
static void cond_null(pTHX_ ctx *c, const slice *col, int is, const slice *op) {
  if (is < 0) croak("Unexpected operator '%" SVf "' with undef operand", SHOW(op));
  ident(aTHX_ c, col);
  if (is) KW(" IS NULL", " is null");
  else KW(" IS NOT NULL", " is not null");
}

/* The same for "$column => undef", which is a comparison with the cmp option */
static void cond_null_cmp(pTHX_ ctx *c, const slice *col) {
  slice cmp;
  cmp.p    = c->opts->cmp_raw;
  cmp.len  = c->opts->cmp_raw_len;
  cmp.utf8 = FALSE;
  cond_null(aTHX_ c, col, c->opts->cmp_null, &cmp);
}

/* NAME(arg, ...), SQL::Abstract::_expand_func and _render_func */
static void function_call(pTHX_ ctx *c, const slice *name, SV **args, SSize_t n) {
  SSize_t i;

  put_keyword(aTHX_ c, name->p, name->len);
  PUT("(");
  for (i = 0; i < n; i++) {
    if (i) PUT(", ");
    operand(aTHX_ c, ELEM(args, i));
  }
  PUT(")");
}

/* Where each of the n parentheses that open [start, end) is closed, NULL for those that are not */
static void match_parens(const char *start, const char *end, const char **closed, STRLEN n) {
  STRLEN      depth = 0, low = n;
  const char *p;

  Zero(closed, n, const char *);
  for (p = start; p < end; p++) {
    if (*p == '\\') p++;
    else if (*p == '(') depth++;
    else if (*p == ')') {
      depth--;
      if (depth >= low) continue;
      low         = depth;
      closed[low] = p;
      if (!low) break;
    }
  }
}

/* SQL::Abstract::_open_outer_paren, including what Text::Balanced does there: parentheses around the whole string
 * are removed, as long as the first one is closed by the last one. The original looks for the closing one again for
 * every pair. Here one pass remembers where each of the opening ones at the start is closed, which is the same,
 * because nothing but more of them and whitespace comes before the next. */
static void open_paren(pTHX_ ctx *c, SV *sv) {
  slice        s = string_of(aTHX_ c, sv, "Literal SQL");
  const char  *start, *end, *a, *b, *p, *first_close = NULL;
  const char  *small[SMALL_OPEN], **closed = small;
  STRLEN       level, opening = 0;

  RECODE(s);
  start = s.p;
  end   = s.p + s.len;
  for (level = 0;; level++) {
    a = start;
    while (a < end && isSPACE(*a)) a++;
    b = end;
    while (b > a && isSPACE(b[-1])) b--;
    if (b - a < 2 || *a != '(' || b[-1] != ')') break;

    /* The first closing one inside is the same for every pair, and without one there is nothing to check */
    if (!level) {
      first_close = (const char *)memchr(a + 1, ')', b - a - 2);
      if (first_close) {
        for (p = a; p < first_close && (*p == '(' || isSPACE(*p)); p++)
          if (*p == '(') opening++;
        if (opening > SMALL_OPEN) closed = (const char **)SvPVX(sv_2mortal(newSV(opening * sizeof(char *))));
        match_parens(a, b, closed, opening);
      }
    }
    if (first_close && first_close < b - 1 && closed[level] != b - 1) break;
    start = a + 1;
    end   = b - 1;
  }
  if (start == end) croak("Literal SQL must not be empty");
  put(aTHX_ c, start, end - start);
}

/* SQL::Abstract::_expand_in and _render_op_in */
static void cond_in(pTHX_ ctx *c, const slice *col, bool negate, SV *value) {
  const char *not_prefix = negate ? "NOT " : "";
  int         t = ref_kind(value);
  SV        **a = &value;
  SSize_t     n = 1, i;

  if (t == T_UNDEF) croak("Argument passed to the '%sIN' operator can not be undefined", not_prefix);
  if (t == T_ARRAY) {
    a = elems(value, &n);
    if (!n) {
      check_ident(aTHX_ c, col);
      put_truth(aTHX_ c, negate);
      return;
    }
  }

  ident(aTHX_ c, col);
  if (negate) KW(" NOT IN ( ", " not in ( ");
  else KW(" IN ( ", " in ( ");
  if (t == T_LIT) open_paren(aTHX_ c, SvRV(value));
  else if (t == T_LITBIND) {
    AV *av = (AV *)SvRV(SvRV(value));
    if (COUNT(av) < 1) croak("Literal SQL with bind values must be in the form \\[$sql, @bind]");
    open_paren(aTHX_ c, ELEM(AvARRAY(av), 0));
    literal_values(aTHX_ c, av, FALSE);
  }
  else
    for (i = 0; i < n; i++) {
      SV *el = ELEM(a, i);
      if (ref_kind(el) == T_UNDEF) croak("Undef is not supported in lists for the '%sIN' operator", not_prefix);
      if (i) PUT(", ");
      operand(aTHX_ c, el);
    }
  PUT(" )");
}

/* SQL::Abstract::_expand_between and _render_op_between */
static void cond_between(pTHX_ ctx *c, const slice *col, bool negate, SV *value) {
  int     t = ref_kind(value);
  SV    **a = &value;
  SSize_t n = 1;
  bool    is_literal, is_range;

  if (t == T_ARRAY) {
    a = elems(value, &n);
    if (n) t = ref_kind(ELEM(a, 0));
  }
  is_literal = n == 1 && (t == T_LIT || t == T_LITBIND);
  is_range   = n == 2 && t != T_UNDEF && ref_kind(ELEM(a, 1)) != T_UNDEF;
  if (!is_literal && !is_range)
    croak("Operator '%sBETWEEN' requires either an arrayref with two defined values or expressions, or a single"
          " literal scalarref/arrayref-ref", negate ? "NOT " : "");

  PUT("( ");
  ident(aTHX_ c, col);
  if (negate) KW(" NOT BETWEEN ", " not between ");
  else KW(" BETWEEN ", " between ");
  operand_whole(aTHX_ c, ELEM(a, 0));
  if (is_range) {
    KW(" AND ", " and ");
    operand_whole(aTHX_ c, ELEM(a, 1));
  }
  PUT(" )");
}

/* "$column => [@values]" and "$column => {$op => [@values]}" are one condition per value, SQL::Abstract gets there
 * with _expand_op_andor and a column. Without an operator the values are conditions for the column themselves. */
static void spread(pTHX_ ctx *c, const slice *col, const slice *op_key, SV **a, SSize_t n, bool use_or) {
  SSize_t i;

  if (n > 1) PUT("( ");
  for (i = 0; i < n; i++) {
    if (i) LOGIC(use_or);
    if (op_key) triple(aTHX_ c, col, op_key, ELEM(a, i));
    else pair_ident(aTHX_ c, col, ELEM(a, i));
  }
  if (n > 1) PUT(" )");
}

/* The same for "$column => {$op => $value, ...}" */
static void spread_hash(pTHX_ ctx *c, const slice *col, HV *h, bool use_or) {
  HE   *small[SMALL_KEYS], **he;
  I32   n, i;
  slice op_key;

  he = sorted(aTHX_ h, small, &n);
  if (!n) croak("Column \"%" SVf "\" has an empty hash for a condition", SHOW(col));
  if (n > 1) PUT("( ");
  for (i = 0; i < n; i++) {
    if (i) LOGIC(use_or);
    op_key = key_slice(he[i]);
    triple(aTHX_ c, col, &op_key, HeVAL(he[i]));
  }
  if (n > 1) PUT(" )");
}

/* "$column $op $value" for an operator that is nothing special */
static void triple_generic(pTHX_ ctx *c, const slice *col, const slice *op_key, const slice *op, SV *value) {
  const sqlaxs_opts *o = c->opts;

  if (ref_kind(value) == T_ARRAY) {
    SSize_t n;
    SV    **a      = elems(value, &n);
    int     prefix = logic_prefix(aTHX_ a, n), is;

    if (prefix) {
      a++;
      n--;
    }
    if (n) {
      spread(aTHX_ c, col, op_key, a, n, prefix != LOGIC_AND);
      return;
    }
    is = op_to_is(aTHX_ o, op);
    if (is < 0)
      croak("Operator '%" SVf "' applied on an empty array (field '%" SVf "')", SHOW(op), SHOW(col));
    check_ident(aTHX_ c, col);
    put_truth(aTHX_ c, !is);
  }
  else if (is_undef_value(aTHX_ value)) cond_null(aTHX_ c, col, op_to_is(aTHX_ o, op), op);
  else {
    ident(aTHX_ c, col);
    NEED(op->len + 2);
    c->cur += render_op(c->buf + c->cur, op, o->lower);
    operand(aTHX_ c, value);
  }
}

/* SQL::Abstract::_expand_hashtriple: $column => {$op => $value} */
static void triple(pTHX_ ctx *c, const slice *col, const slice *op_key, SV *value) {
  const sqlaxs_opts *o = c->opts;
  char               buf[MAX_OP];
  slice              op = normalize(aTHX_ op_key, buf);
  int                k  = op_kind(&op), t;

  DEEPER;
  switch (k) {
    case K_IN:
    case K_NOT_IN:
      cond_in(aTHX_ c, col, k == K_NOT_IN, value);
      break;
    case K_BETWEEN:
    case K_NOT_BETWEEN:
      cond_between(aTHX_ c, col, k == K_NOT_BETWEEN, value);
      break;
    case K_AND:
    case K_OR:
      t = ref_kind(value);
      if (t == T_HASH) spread_hash(aTHX_ c, col, (HV *)SvRV(value), k == K_OR);
      else {
        SSize_t n = 0;
        SV    **a = NULL;
        if (t == T_ARRAY) a = elems(value, &n);
        if (!n)
          croak("Operator '%s' for column \"%" SVf "\" requires a hash or a non-empty array",
            k == K_OR ? "-or" : "-and", SHOW(col));
        spread(aTHX_ c, col, NULL, a, n, k == K_OR);
      }
      break;
    case K_IS:
    case K_IS_NOT:
      if (!is_undef_value(aTHX_ value))
        croak("Operator '%s' can only take undef as argument", k == K_IS ? "IS" : "IS NOT");
      cond_null(aTHX_ c, col, k == K_IS, &op);
      break;
    case K_NOT:
      if (!is_undef_value(aTHX_ value)) croak("Operator 'NOT' for a column can only take undef as argument");
      cond_null(aTHX_ c, col, 0, &op);
      break;
    case K_IDENT:
      ident(aTHX_ c, col);
      put(aTHX_ c, o->cmp, o->cmp_len);
      ident_sv(aTHX_ c, value, "Value of -ident");
      break;
    case K_VALUE:
      if (ref_kind(value) == T_UNDEF) cond_null_cmp(aTHX_ c, col);
      else {
        ident(aTHX_ c, col);
        put(aTHX_ c, o->cmp, o->cmp_len);
        placeholder(aTHX_ c, value);
      }
      break;
    case K_JSON:
      ident(aTHX_ c, col);
      put(aTHX_ c, o->cmp_json, o->cmp_json_len);
      json_placeholder(aTHX_ c, value);
      break;
    case K_BIND:
    case K_NEST:
    case K_RENDER:
      croak("Operator \"%" SVf "\" is not supported for columns", SHOW(op_key));
    default:
      triple_generic(aTHX_ c, col, op_key, &op, value);
  }
  SHALLOWER;
}

/* SQL::Abstract::_expand_hashpair_ident: $column => $value */
static void pair_ident(pTHX_ ctx *c, const slice *col, SV *value) {
  const sqlaxs_opts *o     = c->opts;
  const slice       *outer = c->col;

  DEEPER;
  c->col = col;

  switch (ref_kind(value)) {
    case T_UNDEF:
      cond_null_cmp(aTHX_ c, col);
      break;
    case T_VALUE:
      ident(aTHX_ c, col);
      put(aTHX_ c, o->cmp, o->cmp_len);
      placeholder(aTHX_ c, value);
      break;
    case T_HASH:
      spread_hash(aTHX_ c, col, (HV *)SvRV(value), FALSE);
      break;
    case T_ARRAY: {
      SSize_t n;
      SV    **a = elems(value, &n);
      int     prefix;

      if (!n) {
        put_truth(aTHX_ c, FALSE);
        break;
      }
      prefix = logic_prefix(aTHX_ a, n);
      if (prefix) {
        a++;
        n--;
      }
      if (!n) croak("Column \"%" SVf "\" has no values for a condition", SHOW(col));
      spread(aTHX_ c, col, NULL, a, n, prefix ? prefix == LOGIC_OR : o->logic_or);
      break;
    }
    case T_LIT:
      ident(aTHX_ c, col);
      PUT(" ");
      literal(aTHX_ c, SvRV(value));
      break;
    default:
      ident(aTHX_ c, col);
      PUT(" ");
      literal_binds(aTHX_ c, value, FALSE);
  }

  c->col = outer;
  SHALLOWER;
}

/* SQL::Abstract::_expand_hashpair: $key => $value */
static int pair(pTHX_ ctx *c, const slice *key, SV *value) {
  STRLEN i;

  if (!key->len) croak("Supplying an empty left hand side argument is not supported");
  if (key->p[0] == '-' && key->len > 1 && key->p[1] != '\n') return pair_op(aTHX_ c, key, value);

  /* Without a word character SQL::Abstract takes the key for an operator, we only do that for ASCII */
  for (i = 0; i < key->len; i++)
    if (isWORDCHAR_A(key->p[i]) || !UTF8_IS_INVARIANT((U8)key->p[i])) {
      pair_ident(aTHX_ c, key, value);
      return R_SQL;
    }
  croak("\"%" SVf "\" is not supported as a column name", SHOW(key));
  return R_UNDEF;
}

/* The parts of an AND or OR over a hash, in key order. An operator (-and, -or) counts an empty hash as a part. */
static int hash_group(pTHX_ ctx *c, HV *h, bool use_or, bool from_op) {
  HE    *small[SMALL_KEYS], **he;
  I32    n, i, parts = 0;
  STRLEN start, mark;
  slice  key;
  int    r;

  he = sorted(aTHX_ h, small, &n);
  if (!n) return R_UNDEF;
  if (n == 1) {
    key = key_slice(he[0]);
    r   = pair(aTHX_ c, &key, HeVAL(he[0]));
    return from_op && r == R_UNDEF ? R_EMPTY : r;
  }

  /* Parentheses depend on the number of keys, not on how many of them generate SQL */
  start = c->cur;
  PUT("( ");
  for (i = 0; i < n; i++) {
    mark = c->cur;
    if (parts) LOGIC(use_or);
    key = key_slice(he[i]);
    if (pair(aTHX_ c, &key, HeVAL(he[i])) == R_SQL) parts++;
    else if (c->whole) croak("Expressions with empty parts are not supported here");
    else c->cur = mark;
  }
  if (!parts) {
    c->cur = start;
    return R_EMPTY;
  }
  PUT(" )");
  return R_SQL;
}

/* SQL::Abstract::_expand_op_andor for arrays: [$key => $value, \%hash, \@array, \'literal', ...] */
static int array_group(pTHX_ ctx *c, AV *av, bool use_or) {
  SV    **a = AvARRAY(av);
  SSize_t n = COUNT(av), i;
  STRLEN  start = c->cur, mark;
  int     defined = 0, parts = 0, r;

  for (i = 0; i < n; i++) {
    SV *el = ELEM(a, i);
    int t  = ref_kind(el);

    mark = c->cur;
    if (parts) LOGIC(use_or);
    if (t == T_UNDEF) croak("Supplying an empty left hand side argument is not supported in array-pairs");
    if (t == T_VALUE) {
      slice key;
      if (SvROK(el)) croak("Objects are not supported as conditions");
      key = string_of(aTHX_ c, el, "Condition");
      if (!key.len) croak("Supplying an empty left hand side argument is not supported in array-pairs");
      i++;
      if (i >= n) croak("Condition \"%" SVf "\" has no value", SHOW(&key));
      r = pair(aTHX_ c, &key, ELEM(a, i));
    }
    else if (t == T_ARRAY && !COUNT((AV *)SvRV(el))) r = R_UNDEF;
    else r = expr(aTHX_ c, el);

    if (r != R_UNDEF) defined++;
    if (r == R_SQL) parts++;
    else if (c->whole) croak("Expressions with empty parts are not supported here");
    else c->cur = mark;
  }
  if (!parts) return R_EMPTY;

  /* Parentheses depend on the number of elements that turned into something, which is only known now */
  if (defined > 1) {
    NEED(4);
    Move(c->buf + start, c->buf + start + 2, c->cur - start, char);
    c->buf[start]     = '(';
    c->buf[start + 1] = ' ';
    c->cur += 2;
    PUT(" )");
  }
  return R_SQL;
}

/* -func => [$name, @arguments] */
static void func_op(pTHX_ ctx *c, SV *value) {
  SSize_t n = 0;
  SV    **a = NULL;
  slice   name;
  STRLEN  i;

  if (ref_kind(value) == T_ARRAY) a = elems(value, &n);
  if (n < 1) croak("-func must be in the form [$name, @arguments]");
  name = string_of(aTHX_ c, ELEM(a, 0), "Function name");
  if (!name.len) croak("Function names must not be empty");
  for (i = 0; i < name.len; i++)
    if (!isPRINT_A(name.p[i])) croak("Function name contains unsupported characters");
  guard(aTHX_ &name);
  function_call(aTHX_ c, &name, a + 1, n - 1);
}

/* SQL::Abstract::_expand_hashpair_op: -$op => $value */
static int pair_op(pTHX_ ctx *c, const slice *key, SV *value) {
  char  buf[MAX_OP];
  slice op, rest;
  int   r = R_SQL, k, t;

  rest.p    = key->p + 1;
  rest.len  = key->len - 1;
  rest.utf8 = key->utf8;
  guard(aTHX_ &rest);
  op = normalize(aTHX_ key, buf);
  k  = op_kind(&op);

  DEEPER;
  switch (k) {
    case K_AND:
    case K_OR:
      t = ref_kind(value);
      if (t == T_HASH) r = hash_group(aTHX_ c, (HV *)SvRV(value), k == K_OR, TRUE);
      else if (t == T_ARRAY) r = array_group(aTHX_ c, (AV *)SvRV(value), k == K_OR);
      else croak("Operator '%s' requires a hash or an array", k == K_OR ? "-or" : "-and");
      break;
    case K_NEST:
      r = expr(aTHX_ c, value);
      break;
    case K_BOOL:
      t = ref_kind(value);
      if (t == T_UNDEF) croak("-bool => undef not supported");
      if (t == T_VALUE && !SvROK(value)) ident_sv(aTHX_ c, value, "Value of -bool");
      else r = expr(aTHX_ c, value);
      break;
    case K_NOT:
      KW("(NOT ", "(not ");
      operand(aTHX_ c, value);
      PUT(")");
      break;
    case K_IDENT:
      ident_sv(aTHX_ c, value, "Value of -ident");
      break;
    case K_VALUE:
      placeholder(aTHX_ c, value);
      break;
    case K_JSON:
      json_placeholder(aTHX_ c, value);
      break;
    case K_FUNC:
      func_op(aTHX_ c, value);
      break;
    case K_GENERIC:

      /* -not_$op => $value, which is "-$op" for what follows the "not" */
      if (BEGINS(op.p, op.len, "not_")) {
        if (op.len == LIT_LEN("not_")) croak("Operator \"%" SVf "\" is not supported here", SHOW(key));
        KW("(NOT ", "(not ");
        rest.p    = buf + LIT_LEN("not");
        rest.len  = op.len - LIT_LEN("not");
        rest.utf8 = FALSE;
        buf[LIT_LEN("not")] = '-';
        if (pair_op(aTHX_ c, &rest, value) != R_SQL)
          croak("Undef and empty expressions are not supported as operands");
        PUT(")");
      }

      /* Everything else is a function */
      else if (ref_kind(value) == T_ARRAY) {
        SSize_t n;
        SV    **a = elems(value, &n);
        function_call(aTHX_ c, &op, a, n);
      }
      else function_call(aTHX_ c, &op, &value, 1);
      break;
    default:
      croak("Operator \"%" SVf "\" is not supported here", SHOW(key));
  }
  SHALLOWER;
  return r;
}

/* SQL::Abstract::_expand_expr and the render methods for what it returns */
static int expr(pTHX_ ctx *c, SV *e) {
  int r = R_SQL;

  DEEPER;
  switch (ref_kind(e)) {
    case T_UNDEF:
      r = R_UNDEF;
      break;
    case T_VALUE:
      placeholder(aTHX_ c, e);
      break;
    case T_HASH:
      r = hash_group(aTHX_ c, (HV *)SvRV(e), FALSE, FALSE);
      break;
    case T_ARRAY:
      r = array_group(aTHX_ c, (AV *)SvRV(e), c->opts->logic_or);
      break;
    case T_LIT:
      literal(aTHX_ c, SvRV(e));
      break;
    default:
      literal_binds(aTHX_ c, e, FALSE);
  }
  SHALLOWER;
  return r;
}

/*
 * Clauses
 */

/* " WHERE ..." for select, update and delete. Stricter than the original, which binds a plain string as a value in
 * the statement methods and takes it for literal SQL in where(). */
static void where_clause(pTHX_ ctx *c, SV *where, bool paren) {
  STRLEN mark = c->cur;
  int    t    = ref_kind(where);

  if (t == T_UNDEF) return;
  if (t == T_VALUE) croak("Conditions must be a hash, an array or a reference to literal SQL");
  KW(" WHERE ", " where ");
  if (paren) PUT("( ");
  if (expr(aTHX_ c, where) != R_SQL) c->cur = mark;
  else if (paren) PUT(" )");
}

/* The elements of SQL::Abstract::_expand_order_by */
static void order_items(pTHX_ ctx *c, SV *v, int dir, int level, int *count) {
  int t = ref_kind(v);

  if (t == T_ARRAY) {
    SSize_t n, i;
    SV    **a = elems(v, &n);
    if (level > 1) croak("Arrays in order_by are nested too deeply");
    for (i = 0; i < n; i++) order_items(aTHX_ c, ELEM(a, i), dir, level + 1, count);
    return;
  }
  if (t == T_HASH) {
    HV *h    = (HV *)SvRV(v);
    I32 keys = hv_iterinit(h);
    HE *he   = !dir && keys == 1 ? hv_iternext(h) : NULL;

    if (he) {
      (void)hv_iterinit(h);
      if (FOLD_EQS(HeKEY(he), HeKLEN(he), "-asc")) dir = DIR_ASC;
      if (FOLD_EQS(HeKEY(he), HeKLEN(he), "-desc")) dir = DIR_DESC;
      if (dir) {
        order_items(aTHX_ c, HeVAL(he), dir, 0, count);
        return;
      }
    }
    croak("Hashes in order_by must have exactly one key (-asc or -desc) and cannot be nested");
  }
  if (t == T_UNDEF || (t == T_VALUE && SvROK(v)))
    croak("Values in order_by must be strings, arrays, hashes or references to literal SQL");

  if (*count) PUT(", ");
  (*count)++;
  if (t == T_VALUE) ident_sv(aTHX_ c, v, "Value in order_by");
  else if (t == T_LIT) literal(aTHX_ c, SvRV(v));
  else literal_binds(aTHX_ c, v, FALSE);
  if (dir == DIR_ASC) KW(" ASC", " asc");
  if (dir == DIR_DESC) KW(" DESC", " desc");
}

/* SQL::Abstract::_order_by */
static void order_by_clause(pTHX_ ctx *c, SV *v) {
  STRLEN mark  = c->cur;
  int    count = 0;

  KW(" ORDER BY ", " order by ");
  order_items(aTHX_ c, v, DIR_NONE, 0, &count);
  if (!count) c->cur = mark;
}

static void group_by_clause(pTHX_ ctx *c, SV *v) {
  int     t = option_kind(v);
  SSize_t n = 0, i;
  SV    **a = NULL;

  if (t == T_UNDEF) return;
  KW(" GROUP BY ", " group by ");
  if (t == T_LIT) {
    literal(aTHX_ c, SvRV(v));
    return;
  }
  if (t == T_ARRAY) a = elems(v, &n);
  if (!n) croak("group_by must be a non-empty array or a reference to literal SQL");
  for (i = 0; i < n; i++) {
    if (i) PUT(", ");
    name_or_literal(aTHX_ c, ELEM(a, i), "Value in group_by");
  }
}

static void having_clause(pTHX_ ctx *c, SV *v) {
  int t = option_kind(v);

  if (t == T_UNDEF) return;
  if (t == T_VALUE) croak("Conditions must be a hash, an array or a reference to literal SQL");
  KW(" HAVING ", " having ");
  if (expr(aTHX_ c, v) != R_SQL) croak("having must not be empty");
}

/* limit and offset, which are bind values */
static bool is_number_option(SV *v, const char *name) {
  int t = option_kind(v);

  if (t == T_UNDEF) return FALSE;
  if (t != T_VALUE) croak("%s must be a number", name);
  return TRUE;
}

/* for => 'update' or for => \'literal'. The original writes the word in upper case whatever the case option is. */
static void for_clause(pTHX_ ctx *c, SV *v) {
  int t = option_kind(v);

  if (t == T_UNDEF) return;
  if (t == T_LIT) {
    KW(" FOR ", " for ");
    literal(aTHX_ c, SvRV(v));
  }
  else if (t == T_VALUE && !SvROK(v)) {
    slice s = string_of(aTHX_ c, v, "for");
    if (memNEs(s.p, s.len, "update")) croak("for value \"%" SVf "\" is not allowed", SHOW(&s));
    KW(" FOR UPDATE", " for UPDATE");
  }
  else croak("for must be \"update\" or a reference to literal SQL");
}

/* SQL::Abstract::Pg::_order_by: what follows the conditions of a SELECT, which is what to order by or a hash of
 * options */
static void select_tail(pTHX_ ctx *c, SV *order) {
  SV *group_by = NULL, *having = NULL, *order_by = NULL, *limit = NULL, *offset = NULL, *lock = NULL;
  HE *he, *unknown = NULL;
  HV *h;
  int t = ref_kind(order);

  if (!truthy(aTHX_ order)) return;
  if (t != T_HASH) {
    order_by_clause(aTHX_ c, order);
    return;
  }

  h = (HV *)SvRV(order);
  hv_iterinit(h);
  while ((he = hv_iternext(h))) {
    const char *k  = HeKEY(he);
    STRLEN      kl = HeKLEN(he);

    /* The original takes every key that starts like this for the old form, order_by is stricter */
    if (FOLD_BEGINS(k, kl, "-asc") || FOLD_BEGINS(k, kl, "-desc")) {
      (void)hv_iterinit(h);
      order_by_clause(aTHX_ c, order);
      return;
    }
    if (memEQs(k, kl, "group_by")) group_by = HeVAL(he);
    else if (memEQs(k, kl, "having")) having = HeVAL(he);
    else if (memEQs(k, kl, "order_by")) order_by = HeVAL(he);
    else if (memEQs(k, kl, "limit")) limit = HeVAL(he);
    else if (memEQs(k, kl, "offset")) offset = HeVAL(he);
    else if (memEQs(k, kl, "for")) lock = HeVAL(he);
    else unknown = he;
  }
  if (unknown)
    croak("Unknown option \"%" SVf "\"",
      SVfARG(show(aTHX_ HeKEY(unknown), HeKLEN(unknown), cBOOL(HeUTF8(unknown)))));

  group_by_clause(aTHX_ c, group_by);
  having_clause(aTHX_ c, having);
  if (option_kind(order_by) != T_UNDEF) order_by_clause(aTHX_ c, order_by);
  if (is_number_option(limit, "limit")) {
    KW(" LIMIT ?", " limit ?");
    push_copy(aTHX_ c, limit);
  }
  if (is_number_option(offset, "offset")) {
    /* SQLite has no OFFSET without a LIMIT, and a negative one is none */
    if (c->opts->sqlite && option_kind(limit) == T_UNDEF) KW(" LIMIT -1", " limit -1");
    KW(" OFFSET ?", " offset ?");
    push_copy(aTHX_ c, offset);
  }
  for_clause(aTHX_ c, lock);
}

/* "$table.$column" for a join, unless the column names its table already */
static void join_column(pTHX_ ctx *c, SV *table, SV *column) {
  const sqlaxs_opts *o     = c->opts;
  slice              col   = string_of(aTHX_ c, column, "Column in join"), tab, full;
  const char        *found = NULL;
  SV                *joined;

  if (o->name_sep_len && col.len)
    found = ninstr(col.p, col.p + col.len, o->name_sep, o->name_sep + o->name_sep_len);
  if (found && found > col.p) {
    ident(aTHX_ c, &col);
    return;
  }
  if (!table) croak("Joins need a table to join with");
  tab = string_of(aTHX_ c, table, "Table in join");

  /* The original always joins with "." before it quotes, which is the same as this for the usual name_sep */
  if (memEQs(o->name_sep, o->name_sep_len, ".")) {
    ident(aTHX_ c, &tab);
    PUT(".");
    ident(aTHX_ c, &col);
    return;
  }
  joined = newSVpvn_flags(tab.p, tab.len, SVs_TEMP | (tab.utf8 ? SVf_UTF8 : 0));
  sv_catpvs(joined, ".");
  sv_catsv(joined, newSVpvn_flags(col.p, col.len, SVs_TEMP | (col.utf8 ? SVf_UTF8 : 0)));
  full.p    = SvPVX_const(joined);
  full.len  = SvCUR(joined);
  full.utf8 = cBOOL(SvUTF8(joined));
  ident(aTHX_ c, &full);
}

/* [$table, $fk => $pk, ...] or [-left => $table, $fk => $pk, ...], joined with the first table */
static void join_clause(pTHX_ ctx *c, SV *first, SV *join) {
  SSize_t n, table = 0, i;
  SV    **a = elems(join, &n);

  if (n < 3) croak("join must be in the form [$table, $fk => $pk]");
  if (n % 2 == 0) {
    slice  type = string_of(aTHX_ c, ELEM(a, 0), "Join type");
    STRLEN x;
    if (type.len < 2 || type.p[0] != '-') croak("Join type must be in the form \"-left\"");
    for (x = 1; x < type.len; x++)
      if (!isALPHA(type.p[x]) && type.p[x] != ' ') croak("Join type contains unsupported characters");
    PUT(" ");
    put_keyword(aTHX_ c, type.p + 1, type.len - 1);
    table = 1;
  }

  KW(" JOIN ", " join ");
  ident_sv(aTHX_ c, ELEM(a, table), "Table in join");
  KW(" ON (", " on (");
  for (i = table + 1; i + 1 < n; i += 2) {
    if (i > table + 1) KW(" AND ", " and ");
    join_column(aTHX_ c, ELEM(a, table), ELEM(a, i));
    PUT(" = ");
    join_column(aTHX_ c, first, ELEM(a, i + 1));
  }
  PUT(")");
}

/* SQL::Abstract::Pg::_table: a table, or a list of tables and joins */
static void from_clause(pTHX_ ctx *c, SV *table) {
  SV    **a, *first = NULL;
  SSize_t n, i;
  int     tables = 0;

  if (ref_kind(table) != T_ARRAY) {
    name_or_literal(aTHX_ c, table, "Table");
    return;
  }

  a = elems(table, &n);
  for (i = 0; i < n; i++) {
    SV *el = ELEM(a, i);
    if (ref_kind(el) == T_ARRAY) continue;
    if (tables) PUT(", ");
    else if (!SvROK(el)) first = el;
    tables++;
    name_or_literal(aTHX_ c, el, "Table");
  }
  if (!tables) croak("At least one table is required");

  for (i = 0; i < n; i++)
    if (ref_kind(ELEM(a, i)) == T_ARRAY) join_clause(aTHX_ c, first, ELEM(a, i));
}

/* SQL::Abstract::Pg::_select_fields, and what SQL::Abstract::select does before */
static void select_fields(pTHX_ ctx *c, SV *fields) {
  SV    **a;
  SSize_t n, i;
  int     t = ref_kind(fields);

  if (t != T_ARRAY) {
    if (t != T_UNDEF && (t != T_VALUE || SvROK(fields)))
      croak("Fields must be a string or an array, use [\\'...'] for literal SQL");
    if (truthy(aTHX_ fields)) literal(aTHX_ c, fields);
    else PUT("*");
    return;
  }

  a = elems(fields, &n);
  if (!n) croak("Fields must not be empty");
  for (i = 0; i < n; i++) {
    SV *el = ELEM(a, i);
    if (i) PUT(", ");
    t = ref_kind(el);
    if (t == T_ARRAY) {
      SSize_t parts;
      SV    **alias = elems(el, &parts);
      if (parts != 2) croak("field alias must be in the form [$name => $alias]");
      name_or_literal(aTHX_ c, ELEM(alias, 0), "Field");
      KW(" AS ", " as ");
      name_or_literal(aTHX_ c, ELEM(alias, 1), "Field alias");
    }
    else if (t == T_LITBIND) literal_binds(aTHX_ c, el, TRUE);
    else name_or_literal(aTHX_ c, el, "Field");
  }
}

/* Update and delete leave out a clause that is undef or an empty string, where insert tests for truth */
static bool is_given(pTHX_ SV *v) {
  STRLEN len;
  int    t = ref_kind(v);

  if (t != T_VALUE || SvROK(v)) return t != T_UNDEF;
  (void)SvPV_nomg_const(v, len);
  return cBOOL(len);
}

/* SQL::Abstract::_returning */
static void returning_clause(pTHX_ ctx *c, SV *v) {
  SV    **a = &v;
  SSize_t n = 1, i;

  if (ref_kind(v) == T_ARRAY) {
    a = elems(v, &n);
    if (!n) croak("returning must not be empty");
  }
  KW(" RETURNING ", " returning ");
  for (i = 0; i < n; i++) {
    SV *el = ELEM(a, i);
    if (i) PUT(", ");
    if (ref_kind(el) == T_LITBIND) literal_binds(aTHX_ c, el, FALSE);
    else name_or_literal(aTHX_ c, el, "Value in returning");
  }
}

/* The values of insert, update and values are data: whatever they look like, they are bind values and never SQL, as
 * in SQL::Abstract 2.000004. Literal SQL has to be a reference (FALSE, nothing is bound), and two hashes with one key
 * are taken apart: {-json => $value} for SQL::Abstract::Pg and {-value => $value}. */
static bool push_data(pTHX_ ctx *c, SV *v) {
  int t = ref_kind(v);

  if (t == T_LIT || t == T_LITBIND) return FALSE;
  if (t == T_HASH) {
    HV  *h = (HV *)SvRV(v);
    SV **one;
    if (hv_iterinit(h) == 1) {
      one = hv_fetchs(h, "-json", 0);
      if (one) {
        push_json(aTHX_ c, *one);
        return TRUE;
      }
      one = hv_fetchs(h, "-value", 0);
      if (one) v = *one;
    }
  }
  push_value(aTHX_ c, v);
  return TRUE;
}

/* A placeholder for data, or literal SQL */
static void data_value(pTHX_ ctx *c, SV *v) {
  if (push_data(aTHX_ c, v)) PUT("?");
  else operand(aTHX_ c, v);
}

/* SQL::Abstract::_expand_update_set_values: "$column = $value, ..." */
static void set_values(pTHX_ ctx *c, HV *h) {
  HE   *small[SMALL_KEYS], **he;
  I32   n, i;
  slice col;

  he = sorted(aTHX_ h, small, &n);
  if (!n) croak("No values to set");
  for (i = 0; i < n; i++) {
    if (i) PUT(", ");
    col    = key_slice(he[i]);
    c->col = &col;
    ident(aTHX_ c, &col);
    PUT(" = ");
    data_value(aTHX_ c, HeVAL(he[i]));
  }
  c->col = NULL;
}

/* " ($column, ...) VALUES ($value, ...)" */
static void insert_hash(pTHX_ ctx *c, HV *h) {
  HE   *small[SMALL_KEYS], **he;
  I32   n, i;
  slice col;

  he = sorted(aTHX_ h, small, &n);
  if (!n) croak("No values to insert");
  PUT(" (");
  for (i = 0; i < n; i++) {
    if (has_prefix(he[i], '-')) croak("Column names that start with \"-\" are not supported for insert");
    if (i) PUT(", ");
    col = key_slice(he[i]);
    ident(aTHX_ c, &col);
  }
  KW(") VALUES (", ") values (");
  for (i = 0; i < n; i++) {
    if (i) PUT(", ");
    col    = key_slice(he[i]);
    c->col = &col;
    data_value(aTHX_ c, HeVAL(he[i]));
  }
  PUT(")");
  c->col = NULL;
}

/* SQL::Abstract::Pg::_expand_insert_clause_from: rows with the columns of all hashes, DEFAULT where one is missing */
static void insert_rows(pTHX_ ctx *c, SV **rows, SSize_t n) {
  HV     *columns = (HV *)sv_2mortal((SV *)newHV());
  HE     *small[SMALL_KEYS], **he, *e;
  I32     nk, k;
  SSize_t i;
  slice   col;

  for (i = 0; i < n; i++) {
    HV *row;
    if (ref_kind(ELEM(rows, i)) != T_HASH) croak("bulk insert values must all be hash references");
    row = (HV *)SvRV(rows[i]);
    hv_iterinit(row);
    while ((e = hv_iternext(row))) {
      if (has_prefix(e, '-')) {
        (void)hv_iterinit(row);
        croak("Column names that start with \"-\" are not supported for insert");
      }
      col = key_slice(e);
      (void)fetch_key(aTHX_ columns, &col, 1);
    }
  }

  he = sorted(aTHX_ columns, small, &nk);
  PUT(" (");
  for (k = 0; k < nk; k++) {
    if (k) PUT(", ");
    col = key_slice(he[k]);
    ident(aTHX_ c, &col);
  }
  KW(") VALUES ", ") values ");
  for (i = 0; i < n; i++) {
    if (i) PUT(", ");
    PUT("(");
    for (k = 0; k < nk; k++) {
      SV **v;
      if (k) PUT(", ");
      col    = key_slice(he[k]);
      c->col = &col;
      v      = fetch_key(aTHX_ (HV *)SvRV(rows[i]), &col, 0);
      if (v) data_value(aTHX_ c, *v);
      else KW("DEFAULT", "default");
    }
    PUT(")");
  }
  c->col = NULL;
}

/* Rows have a column name, which is a key that is not an operator. To the end, so the iterator is left reset. */
static bool has_column(pTHX_ HV *h) {
  HE  *he;
  bool found = FALSE;

  hv_iterinit(h);
  while ((he = hv_iternext(h)))
    if (!has_prefix(he, '-')) found = TRUE;
  return found;
}

/* What follows the table of an INSERT: a hash, rows, a list of values for unnamed columns, or literal SQL */
static void insert_values(pTHX_ ctx *c, SV *data) {
  int t = ref_kind(data);

  if (t == T_HASH) insert_hash(aTHX_ c, (HV *)SvRV(data));
  else if (t == T_ARRAY) {
    SSize_t n, i;
    SV    **a = elems(data, &n);

    if (!n) croak("No values to insert");
    if (ref_kind(ELEM(a, 0)) == T_HASH && has_column(aTHX_ (HV *)SvRV(a[0]))) insert_rows(aTHX_ c, a, n);
    else {
      KW(" VALUES (", " values (");
      for (i = 0; i < n; i++) {
        if (i) PUT(", ");
        data_value(aTHX_ c, ELEM(a, i));
      }
      PUT(")");
    }
  }
  else if (t == T_LIT || t == T_LITBIND) {
    PUT(" ");
    operand(aTHX_ c, data);
  }
  else croak("Values to insert must be a hash, an array or a reference to literal SQL");
}

/* The on_conflict option of SQL::Abstract::Pg::_insert_returning */
static void on_conflict_clause(pTHX_ ctx *c, SV *v) {
  int     t = ref_kind(v);
  SSize_t n = 0, i;
  SV    **a = NULL, *target, *set;

  KW(" ON CONFLICT ", " on conflict ");
  if (t == T_UNDEF) {
    KW("DO NOTHING", "do nothing");
    return;
  }
  if (t == T_LIT) {
    literal(aTHX_ c, SvRV(v));
    return;
  }
  if (t == T_LITBIND) {
    literal_binds(aTHX_ c, v, TRUE);
    return;
  }
  if (t != T_ARRAY) croak("on_conflict must be undef, an array or a reference to literal SQL");

  /* [$target, \%set] or [\@targets, \%set] */
  a = elems(v, &n);
  if (n != 2 || ref_kind(ELEM(a, 1)) != T_HASH) croak("on_conflict value must be in the form [$target, \\%%set]");
  target = ELEM(a, 0);
  set    = a[1];
  PUT("(");
  if (ref_kind(target) == T_ARRAY) {
    a = elems(target, &n);
    if (!n) croak("on_conflict target must not be empty");
    for (i = 0; i < n; i++) {
      if (i) PUT(", ");
      name_or_literal(aTHX_ c, ELEM(a, i), "on_conflict target");
    }
  }
  else name_or_literal(aTHX_ c, target, "on_conflict target");
  KW(") DO UPDATE SET ", ") do update set ");
  set_values(aTHX_ c, (HV *)SvRV(set));
}

/* The options of insert, update and delete. Only insert has on_conflict. */
static void statement_options(pTHX_ SV *options, SV **returning, SV **on_conflict) {
  HV *h;
  HE *he;
  int t = ref_kind(options);

  if (t == T_UNDEF) return;
  if (t != T_HASH) croak("Options must be a hash");
  h = (HV *)SvRV(options);
  hv_iterinit(h);
  while ((he = hv_iternext(h))) {
    if (memEQs(HeKEY(he), HeKLEN(he), "returning")) *returning = HeVAL(he);
    else if (on_conflict && memEQs(HeKEY(he), HeKLEN(he), "on_conflict")) *on_conflict = HeVAL(he);
    else {
      (void)hv_iterinit(h);
      croak("Unknown option \"%" SVf "\"", SVfARG(show(aTHX_ HeKEY(he), HeKLEN(he), cBOOL(HeUTF8(he)))));
    }
  }
}

/*
 * Objects
 */

static const char *const option_names[] = {"quote_char", "escape_char", "name_sep", "case", "array_datatypes", "cmp",
  "logic", "sqltrue", "sqlfalse", "bindtype", "dialect"};
enum { O_QUOTE, O_ESCAPE, O_SEP, O_CASE, O_ARRAYS, O_CMP, O_LOGIC, O_TRUE, O_FALSE, O_BINDTYPE, O_DIALECT, O_COUNT };

static int option_index(const char *p, STRLEN len) {
  int i;
  for (i = 0; i < O_COUNT; i++)
    if (strlen(option_names[i]) == len && memEQ(option_names[i], p, len)) return i;
  return -1;
}

/* A list or a hash of options, the last value for an option wins */
static void parse_options(pTHX_ SV **args, I32 n, SV **val) {
  I32 i;
  int x;

  for (x = 0; x < O_COUNT; x++) val[x] = NULL;

  if (n == 1 && ref_kind(args[0]) == T_HASH) {
    HV *h = (HV *)SvRV(args[0]);
    HE *he;
    hv_iterinit(h);
    while ((he = hv_iternext(h))) {
      x = option_index(HeKEY(he), HeKLEN(he));
      if (x < 0) {
        (void)hv_iterinit(h);
        croak("Unknown or unsupported option \"%" SVf "\"", SVfARG(show(aTHX_ HeKEY(he), HeKLEN(he), FALSE)));
      }
      val[x] = HeVAL(he);
    }
    return;
  }

  if (n % 2) croak("Options must be a hash or a list of names and values");
  for (i = 0; i < n; i += 2) {
    slice name = string_of(aTHX_ NULL, args[i], "Option name");
    x = option_index(name.p, name.len);
    if (x < 0) croak("Unknown or unsupported option \"%" SVf "\"", SVfARG(show(aTHX_ name.p, name.len, FALSE)));
    val[x] = args[i + 1];
  }
}

static bool is_set(pTHX_ SV *v) {
  return v && truthy(aTHX_ v);
}

/* Option strings are short and plain, which keeps quoting simple and fast */
static U8 option_string(pTHX_ sqlaxs_opts *o, SV *v, char *dst, STRLEN max, const char *option) {
  slice  s = string_of(aTHX_ NULL, v, option);
  STRLEN i;

  if (SvTAINTED(v)) o->taint = TRUE;

  if (!s.len || s.len > max) croak("Option \"%s\" must be between 1 and %d characters long", option, (int)max);
  for (i = 0; i < s.len; i++)
    if (!isPRINT_A(s.p[i])) croak("Option \"%s\" contains unsupported characters", option);
  Copy(s.p, dst, s.len, char);
  return (U8)s.len;
}

/* quote_char is one string or two, and the closing one escapes itself unless there is an escape_char */
static void quoting_options(pTHX_ sqlaxs_opts *o, SV *quote, SV *escape) {
  if (is_set(aTHX_ quote)) {
    if (ref_kind(quote) == T_ARRAY) {
      SSize_t n;
      SV    **a = elems(quote, &n);
      if (n != 2) croak("Option \"quote_char\" must be a string or an array with two strings");
      o->quote_left_len  = option_string(aTHX_ o, ELEM(a, 0), o->quote_left, MAX_OPT, option_names[O_QUOTE]);
      o->quote_right_len = option_string(aTHX_ o, ELEM(a, 1), o->quote_right, MAX_OPT, option_names[O_QUOTE]);
    }
    else {
      o->quote_left_len  = option_string(aTHX_ o, quote, o->quote_left, MAX_OPT, option_names[O_QUOTE]);
      o->quote_right_len = o->quote_left_len;
      Copy(o->quote_left, o->quote_right, MAX_OPT, char);
    }
  }

  if (is_set(aTHX_ escape)) o->escape_len = option_string(aTHX_ o, escape, o->escape, MAX_OPT, option_names[O_ESCAPE]);
  else {
    Copy(o->quote_right, o->escape, MAX_OPT, char);
    o->escape_len = o->quote_right_len;
  }
  o->simple = o->quote_right_len == 1 && o->escape_len == 1 && o->quote_right[0] == o->escape[0];
}

/* The comparison operator is used all the time, so it is rendered here. With -json the original uses it without
 * normalizing it first. */
static void cmp_option(pTHX_ sqlaxs_opts *o, SV *v) {
  char  buf[MAX_OP];
  slice raw, op;

  o->cmp_raw[0]  = '=';
  o->cmp_raw_len = 1;
  if (is_set(aTHX_ v)) o->cmp_raw_len = option_string(aTHX_ o, v, o->cmp_raw, MAX_OP, option_names[O_CMP]);
  raw.p    = o->cmp_raw;
  raw.len  = o->cmp_raw_len;
  raw.utf8 = FALSE;

  o->cmp_json_len = (U8)render_op(o->cmp_json, &raw, o->lower);
  op              = normalize(aTHX_ &raw, buf);
  if (op_kind(&op) != K_GENERIC) croak("Option \"cmp\" does not support this operator");
  o->cmp_len  = (U8)render_op(o->cmp, &op, o->lower);
  o->cmp_null = (I8)op_to_is(aTHX_ o, &op);
}

/* The options live in a string that is attached to the object with magic. Perl code cannot reach or forge it, it is
 * copied for new threads and freed with the object. */
static SV *make_object(pTHX_ HV *stash, const sqlaxs_opts *o) {
  SV *obj  = newSV(0);
  SV *self = sv_bless(newRV_noinc(obj), stash);
  SV *data = newSVpvn((const char *)o, sizeof(*o));

  sv_magicext(obj, data, PERL_MAGIC_ext, &sqlaxs_vtbl, NULL, 0);
  SvREFCNT_dec(data);
  return self;
}

/* The options of an object. Only make_object can attach them, so they are what new() has checked. */
const sqlaxs_opts *sqlaxs_self(pTHX_ SV *self) {
  MAGIC *mg = NULL;

  SvGETMAGIC(self);
  if (SvROK(self) && SvMAGICAL(SvRV(self))) mg = mg_findext(SvRV(self), PERL_MAGIC_ext, &sqlaxs_vtbl);
  if (!mg || !mg->mg_obj) croak("Not a SQL::Abstract::XS object");
  return (const sqlaxs_opts *)SvPVX_const(mg->mg_obj);
}

SV *sqlaxs_new(pTHX_ SV *klass, SV **args, I32 n) {
  SV         *val[O_COUNT], *v;
  sqlaxs_opts o;
  HV         *stash;
  slice       s;

  /* ref($class) || $class */
  if (SvROK(klass) && SvOBJECT(SvRV(klass))) stash = SvSTASH(SvRV(klass));
  else {
    s = string_of(aTHX_ NULL, klass, "Class name");
    if (!s.len) croak("Class name must not be empty");
    stash = gv_stashpvn(s.p, s.len, GV_ADD | (s.utf8 ? SVf_UTF8 : 0));
  }

  parse_options(aTHX_ args, n, val);
  Zero(&o, 1, sqlaxs_opts);

  quoting_options(aTHX_ &o, val[O_QUOTE], val[O_ESCAPE]);

  v = val[O_SEP];
  if (is_set(aTHX_ v)) o.name_sep_len = option_string(aTHX_ &o, v, o.name_sep, MAX_OPT, option_names[O_SEP]);
  else o.whole_names = option_kind(v) != T_UNDEF;

  v = val[O_CASE];
  if (is_set(aTHX_ v)) {
    s = string_of(aTHX_ NULL, v, option_names[O_CASE]);
    if (memEQs(s.p, s.len, "lower")) o.lower = TRUE;
    else if (memNEs(s.p, s.len, "upper")) croak("Option \"case\" must be \"lower\" or \"upper\"");
  }

  v = val[O_ARRAYS];
  if (option_kind(v) != T_UNDEF && !truthy(aTHX_ v))
    croak("Option \"array_datatypes\" cannot be turned off, arrays are always bind values");

  o.logic_or = TRUE;
  v          = val[O_LOGIC];
  if (is_set(aTHX_ v)) {
    s = string_of(aTHX_ NULL, v, option_names[O_LOGIC]);
    if (FOLD_EQS(s.p, s.len, "and")) o.logic_or = FALSE;
    else if (!FOLD_EQS(s.p, s.len, "or")) croak("Option \"logic\" must be \"and\" or \"or\"");
  }

  v = val[O_BINDTYPE];
  if (is_set(aTHX_ v)) {
    s = string_of(aTHX_ NULL, v, option_names[O_BINDTYPE]);
    if (memEQs(s.p, s.len, "columns")) o.columns = TRUE;
    else if (memNEs(s.p, s.len, "normal")) croak("Option \"bindtype\" must be \"normal\" or \"columns\"");
  }

  v = val[O_DIALECT];
  if (is_set(aTHX_ v)) {
    s = string_of(aTHX_ NULL, v, option_names[O_DIALECT]);
    if (memEQs(s.p, s.len, "SQLite")) o.sqlite = TRUE;
    else if (memNEs(s.p, s.len, "Pg")) croak("Option \"dialect\" must be \"Pg\" or \"SQLite\"");
  }

  o.sqltrue_len  = LIT_LEN("1=1");
  o.sqlfalse_len = LIT_LEN("0=1");
  Copy("1=1", o.sqltrue, o.sqltrue_len, char);
  Copy("0=1", o.sqlfalse, o.sqlfalse_len, char);
  v = val[O_TRUE];
  if (is_set(aTHX_ v)) o.sqltrue_len = option_string(aTHX_ &o, v, o.sqltrue, MAX_LIT, option_names[O_TRUE]);
  v = val[O_FALSE];
  if (is_set(aTHX_ v)) o.sqlfalse_len = option_string(aTHX_ &o, v, o.sqlfalse, MAX_LIT, option_names[O_FALSE]);

  cmp_option(aTHX_ &o, val[O_CMP]);

  return make_object(aTHX_ stash, &o);
}

/*
 * Statements
 */

static void start(pTHX_ ctx *c, const sqlaxs_opts *opts) {
  c->opts    = opts;
  c->sv      = sv_2mortal(newSV(250));
  c->buf     = SvPVX(c->sv);
  c->cur     = 0;
  c->cap     = SvLEN(c->sv) - 1;
  c->bind    = c->inline_bind;
  c->nbind   = 0;
  c->capbind = SQLAXS_INLINE_BINDS;
  c->col     = NULL;
  c->depth   = 0;
  c->steps   = 0;
  c->utf8 = c->restart = c->whole = FALSE;
  c->taint = c->opts->taint;
  SvPOK_only(c->sv);
}

/* True if the statement has to be generated again, see recode */
static bool finish(pTHX_ ctx *c) {
  if (c->restart) {
    c->restart = FALSE;
    c->steps   = 0;
    c->cur     = 0;
    c->nbind   = 0;
    return TRUE;
  }
  c->buf[c->cur] = '\0';
  SvCUR_set(c->sv, c->cur);
  if (c->utf8) SvUTF8_on(c->sv);
  if (c->taint) SvTAINTED_on(c->sv);
  return FALSE;
}

void sqlaxs_select(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *table, SV *fields, SV *where, SV *order) {
  STRLEN mark;

  start(aTHX_ c, opts);

  do {
    KW("SELECT ", "select ");
    select_fields(aTHX_ c, fields);
    KW(" FROM ", " from ");
    from_clause(aTHX_ c, table);
    where_clause(aTHX_ c, where, FALSE);

    /* The original joins its clauses with a space, and this one starts with a space of its own */
    mark = c->cur;
    PUT(" ");
    select_tail(aTHX_ c, order);
    if (c->cur == mark + 1) c->cur = mark;
  } while (finish(aTHX_ c));
}

void sqlaxs_insert(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *table, SV *data, SV *options) {
  SV    *returning = NULL, *on_conflict = NULL;
  STRLEN mark;

  start(aTHX_ c, opts);
  statement_options(aTHX_ options, &returning, &on_conflict);

  do {
    KW("INSERT INTO ", "insert into ");
    name_or_literal(aTHX_ c, table, "Table");
    insert_values(aTHX_ c, data);

    /* As in select, two spaces before what follows */
    mark = c->cur;
    PUT(" ");
    if (on_conflict) on_conflict_clause(aTHX_ c, on_conflict);
    if (returning && truthy(aTHX_ returning)) returning_clause(aTHX_ c, returning);
    if (c->cur == mark + 1) c->cur = mark;
  } while (finish(aTHX_ c));
}

void sqlaxs_update(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *table, SV *set, SV *where, SV *options) {
  SV *returning = NULL;

  start(aTHX_ c, opts);
  statement_options(aTHX_ options, &returning, NULL);

  do {
    KW("UPDATE ", "update ");
    name_or_literal(aTHX_ c, table, "Table");
    KW(" SET ", " set ");
    if (ref_kind(set) != T_HASH) croak("Values to set must be a hash");
    set_values(aTHX_ c, (HV *)SvRV(set));
    where_clause(aTHX_ c, where, FALSE);
    if (returning && is_given(aTHX_ returning)) returning_clause(aTHX_ c, returning);
  } while (finish(aTHX_ c));
}

void sqlaxs_delete(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *table, SV *where, SV *options) {
  SV *returning = NULL;

  start(aTHX_ c, opts);
  statement_options(aTHX_ options, &returning, NULL);

  do {
    KW("DELETE FROM ", "delete from ");
    name_or_literal(aTHX_ c, table, "Table");
    where_clause(aTHX_ c, where, FALSE);
    if (returning && is_given(aTHX_ returning)) returning_clause(aTHX_ c, returning);
  } while (finish(aTHX_ c));
}

/* SQL::Abstract::where */
void sqlaxs_where(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *where, SV *order) {
  start(aTHX_ c, opts);

  do {
    where_clause(aTHX_ c, where, TRUE);
    select_tail(aTHX_ c, order);
  } while (finish(aTHX_ c));
}

/* SQL::Abstract::values: the bind values insert and update would return for a hash, without the statement. Without
 * a hash there are no values, not even zero of them (c->nbind is -1). */
void sqlaxs_values(pTHX_ ctx *c, const sqlaxs_opts *opts, SV *data) {
  HE   *small[SMALL_KEYS], **he;
  I32   n, i;
  slice col;

  start(aTHX_ c, opts);
  if (!truthy(aTHX_ data)) {
    c->nbind = -1;
    return;
  }
  if (ref_kind(data) != T_HASH) croak("Values must be a hash");

  he = sorted(aTHX_ (HV *)SvRV(data), small, &n);
  for (i = 0; i < n; i++) {
    SV *v  = HeVAL(he[i]);
    col    = key_slice(he[i]);
    c->col = &col;
    if (!push_data(aTHX_ c, v) && ref_kind(v) == T_LITBIND) literal_values(aTHX_ c, (AV *)SvRV(SvRV(v)), FALSE);
  }
  c->col = NULL;
}
