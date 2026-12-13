#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <tree_sitter/api.h>

const TSLanguage *tree_sitter_perl(void);

/* A tree is a blessed array: the TSTree, the source as UTF-8 and, if that
 * is not ASCII, a byte-to-character offset table. A node is a blessed
 * array of a reference to its tree (which keeps the tree alive) and the
 * TSNode. */
enum { TREE_PTR, TREE_SRC, TREE_CHARS };
enum { NODE_TREE, NODE_RAW };

static AV *
array_of(pTHX_ SV *self)
{
  if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVAV)
    croak("not a Perlier::Tree object");
  return (AV *)SvRV(self);
}

static TSNode
node_raw(pTHX_ AV *node)
{
  TSNode n;
  Copy(SvPVX(AvARRAY(node)[NODE_RAW]), &n, 1, TSNode);
  return n;
}

static AV *
node_tree(pTHX_ AV *node)
{
  return (AV *)SvRV(AvARRAY(node)[NODE_TREE]);
}

static SV *
new_node(pTHX_ SV *tree_ref, TSNode n)
{
  AV *av;
  if (ts_node_is_null(n))
    return newSV(0);
  av = newAV();
  av_extend(av, 1);
  av_store(av, NODE_TREE, newSVsv(tree_ref));
  av_store(av, NODE_RAW, newSVpvn((const char *)&n, sizeof n));
  return sv_bless(newRV_noinc((SV *)av), gv_stashpvs("Perlier::Tree::Node", GV_ADD));
}

static IV
char_at(pTHX_ AV *tree, uint32_t byte)
{
  SV *map = AvARRAY(tree)[TREE_CHARS];
  if (!SvOK(map))
    return byte;
  if (byte >= SvCUR(map) / sizeof(U32))
    croak("byte offset %lu outside the source", (unsigned long)byte);
  return ((const U32 *)SvPVX(map))[byte];
}

static IV
column_at(pTHX_ AV *tree, uint32_t byte, TSPoint point)
{
  return char_at(aTHX_ tree, byte) - char_at(aTHX_ tree, byte - point.column);
}

MODULE = Perlier::Tree  PACKAGE = Perlier::Tree

PROTOTYPES: DISABLE

SV *
parse(class, text)
    SV *class
    SV *text
  PREINIT:
    SV *src;
    STRLEN len;
    const U8 *s;
    SV *map;
    TSParser *parser;
    TSTree *tree;
    AV *av;
  CODE:
    PERL_UNUSED_VAR(class);
    /* Mortal until the tree owns them, so a croak frees them */
    src = sv_2mortal(newSVsv(text));
    map = sv_2mortal(newSV(0));
    sv_utf8_upgrade(src);
    s = (const U8 *)SvPV(src, len);
    if (len > UINT32_MAX - 1)
      croak("source too large for tree-sitter");
    /* Perl strings may hold surrogates and code points beyond Unicode;
     * tree-sitter would split them, and text() return broken UTF-8 */
    if (!is_strict_utf8_string(s, len))
      croak("source is not Unicode text");
    if (!is_utf8_invariant_string(s, len)) {
      U32 *chars;
      STRLEN i;
      sv_grow(map, (len + 1) * sizeof(U32));
      SvPOK_on(map);
      SvCUR_set(map, (len + 1) * sizeof(U32));
      chars = (U32 *)SvPVX(map);
      chars[0] = 0;
      for (i = 0; i < len; i++)
        chars[i + 1] = chars[i] + ((s[i] & 0xC0) != 0x80);
    }
    parser = ts_parser_new();
    if (!ts_parser_set_language(parser, tree_sitter_perl())) {
      ts_parser_delete(parser);
      croak("tree-sitter runtime and grammar disagree on the ABI version");
    }
    tree = ts_parser_parse_string(parser, NULL, (const char *)s, (uint32_t)len);
    ts_parser_delete(parser);
    if (!tree)
      croak("tree-sitter could not parse");
    av = newAV();
    av_extend(av, 2);
    av_store(av, TREE_PTR, newSViv(PTR2IV(tree)));
    av_store(av, TREE_SRC, SvREFCNT_inc_simple_NN(src));
    av_store(av, TREE_CHARS, SvREFCNT_inc_simple_NN(map));
    RETVAL = sv_bless(newRV_noinc((SV *)av), gv_stashpvs("Perlier::Tree", GV_ADD));
  OUTPUT:
    RETVAL

SV *
root_node(self)
    SV *self
  CODE:
    RETVAL = new_node(aTHX_ self,
      ts_tree_root_node(INT2PTR(TSTree *, SvIV(AvARRAY(array_of(aTHX_ self))[TREE_PTR]))));
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    ts_tree_delete(INT2PTR(TSTree *, SvIV(AvARRAY(array_of(aTHX_ self))[TREE_PTR])));

MODULE = Perlier::Tree  PACKAGE = Perlier::Tree::Node

const char *
type(self)
    SV *self
  CODE:
    RETVAL = ts_node_type(node_raw(aTHX_ array_of(aTHX_ self)));
  OUTPUT:
    RETVAL

bool
is_named(self)
    SV *self
  CODE:
    RETVAL = ts_node_is_named(node_raw(aTHX_ array_of(aTHX_ self)));
  OUTPUT:
    RETVAL

bool
is_missing(self)
    SV *self
  CODE:
    RETVAL = ts_node_is_missing(node_raw(aTHX_ array_of(aTHX_ self)));
  OUTPUT:
    RETVAL

bool
has_error(self)
    SV *self
  CODE:
    RETVAL = ts_node_has_error(node_raw(aTHX_ array_of(aTHX_ self)));
  OUTPUT:
    RETVAL

UV
child_count(self)
    SV *self
  CODE:
    RETVAL = ts_node_child_count(node_raw(aTHX_ array_of(aTHX_ self)));
  OUTPUT:
    RETVAL

void
child_nodes(self)
    SV *self
  PREINIT:
    AV *node;
    TSTreeCursor cursor;
  PPCODE:
    node = array_of(aTHX_ self);
    /* A cursor walks the children in one pass; ts_node_child(i) would
     * start over for each */
    cursor = ts_tree_cursor_new(node_raw(aTHX_ node));
    if (ts_tree_cursor_goto_first_child(&cursor)) {
      do {
        mXPUSHs(new_node(aTHX_ AvARRAY(node)[NODE_TREE], ts_tree_cursor_current_node(&cursor)));
      } while (ts_tree_cursor_goto_next_sibling(&cursor));
    }
    ts_tree_cursor_delete(&cursor);

bool
children_cover(self)
    SV *self
  PREINIT:
    AV *node;
    TSNode n;
    TSTreeCursor cursor;
    const char *src;
    uint32_t at, end, from, to;
  CODE:
    /* Whether only whitespace lies outside the children: then the node
     * prints from them. In C: Perl's substr on a UTF-8 string counts
     * characters from the start each time, quadratic on long files. A
     * byte >= 0x80 counts as text, which keeps the node as written. */
    node = array_of(aTHX_ self);
    n = node_raw(aTHX_ node);
    src = SvPVX(AvARRAY(node_tree(aTHX_ node))[TREE_SRC]);
    at = ts_node_start_byte(n);
    end = ts_node_end_byte(n);
    RETVAL = TRUE;
    cursor = ts_tree_cursor_new(n);
    if (ts_tree_cursor_goto_first_child(&cursor)) {
      do {
        TSNode k = ts_tree_cursor_current_node(&cursor);
        from = ts_node_start_byte(k);
        to = ts_node_end_byte(k);
        for (; at < from && RETVAL; at++)
          RETVAL = strchr(" \t\n\r\f\v", src[at]) && src[at];
        if (to > at) at = to;
      } while (RETVAL && ts_tree_cursor_goto_next_sibling(&cursor));
    }
    ts_tree_cursor_delete(&cursor);
    for (; at < end && RETVAL; at++)
      RETVAL = strchr(" \t\n\r\f\v", src[at]) && src[at];
  OUTPUT:
    RETVAL

SV *
parent(self)
    SV *self
  PREINIT:
    AV *node;
  CODE:
    node = array_of(aTHX_ self);
    RETVAL = new_node(aTHX_ AvARRAY(node)[NODE_TREE], ts_node_parent(node_raw(aTHX_ node)));
  OUTPUT:
    RETVAL

SV *
tree(self)
    SV *self
  CODE:
    RETVAL = newSVsv(AvARRAY(array_of(aTHX_ self))[NODE_TREE]);
  OUTPUT:
    RETVAL

SV *
text(self)
    SV *self
  PREINIT:
    AV *node, *tree;
    TSNode n;
    uint32_t from, to;
  CODE:
    node = array_of(aTHX_ self);
    tree = node_tree(aTHX_ node);
    n = node_raw(aTHX_ node);
    from = ts_node_start_byte(n);
    to = ts_node_end_byte(n);
    RETVAL = newSVpvn(SvPVX(AvARRAY(tree)[TREE_SRC]) + from, to - from);
    if (SvOK(AvARRAY(tree)[TREE_CHARS]))
      SvUTF8_on(RETVAL);
  OUTPUT:
    RETVAL

IV
start_char(self)
    SV *self
  PREINIT:
    AV *node;
  CODE:
    node = array_of(aTHX_ self);
    RETVAL = char_at(aTHX_ node_tree(aTHX_ node), ts_node_start_byte(node_raw(aTHX_ node)));
  OUTPUT:
    RETVAL

IV
end_char(self)
    SV *self
  PREINIT:
    AV *node;
  CODE:
    node = array_of(aTHX_ self);
    RETVAL = char_at(aTHX_ node_tree(aTHX_ node), ts_node_end_byte(node_raw(aTHX_ node)));
  OUTPUT:
    RETVAL

UV
start_row(self)
    SV *self
  CODE:
    RETVAL = ts_node_start_point(node_raw(aTHX_ array_of(aTHX_ self))).row;
  OUTPUT:
    RETVAL

UV
end_row(self)
    SV *self
  CODE:
    RETVAL = ts_node_end_point(node_raw(aTHX_ array_of(aTHX_ self))).row;
  OUTPUT:
    RETVAL

IV
start_column(self)
    SV *self
  PREINIT:
    AV *node;
    TSNode n;
  CODE:
    node = array_of(aTHX_ self);
    n = node_raw(aTHX_ node);
    RETVAL = column_at(aTHX_ node_tree(aTHX_ node), ts_node_start_byte(n), ts_node_start_point(n));
  OUTPUT:
    RETVAL

IV
end_column(self)
    SV *self
  PREINIT:
    AV *node;
    TSNode n;
  CODE:
    node = array_of(aTHX_ self);
    n = node_raw(aTHX_ node);
    RETVAL = column_at(aTHX_ node_tree(aTHX_ node), ts_node_end_byte(n), ts_node_end_point(n));
  OUTPUT:
    RETVAL
