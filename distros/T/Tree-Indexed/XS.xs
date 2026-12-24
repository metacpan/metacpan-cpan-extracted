#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "tree_index.h"

/* ids arrive as IV and are range-checked before narrowing to int */
#define VALID(t, id) \
    ((id) >= 1 && (id) < (IV)(t)->next_index && (t)->state[id] != TI_FREE)
#define CHECK_NODE(t, id) \
    if (!VALID((t), (id))) croak("Invalid node id %" IVdf, (IV)(id))
#define CHECK_LINK(t, val) \
    if ((val) != 0) CHECK_NODE((t), (val))
#define POS(sv) (((sv) && SvOK(sv)) ? (int)SvIV(sv) : -1)

MODULE = Tree::Indexed::XS PACKAGE = Tree::Indexed::XS

PROTOTYPES: DISABLE

SV *
new(char *class, ...)
PREINIT:
    tree_index *t;
CODE:
    t = tree_index_new();
    if (!t) croak("tree_index: out of memory");
    RETVAL = newSV(0);
    sv_setref_pv(RETVAL, class, (void*)t);
OUTPUT:
    RETVAL

void
DESTROY(tree_index *t)
CODE:
    tree_index_free(t);

int
next_index(tree_index *t)
CODE:
    RETVAL = t->next_index;
OUTPUT:
    RETVAL

int
add_node(tree_index *t)
CODE:
    RETVAL = tree_index_add_node(t);
OUTPUT:
    RETVAL

void
parent(tree_index *t, IV idx, ...)
PPCODE:
    CHECK_NODE(t, idx);
    if (items > 2) {
        IV val = SvOK(ST(2)) ? SvIV(ST(2)) : 0;
        CHECK_LINK(t, val);
        tree_index_parent(t, (int)idx, (int)val);
        XSRETURN_EMPTY;
    }
    mXPUSHi(tree_index_get_parent(t, (int)idx));

void
parent_set(tree_index *t, IV idx, IV val)
CODE:
    CHECK_NODE(t, idx);
    CHECK_LINK(t, val);
    tree_index_parent(t, (int)idx, (int)val);

int
parent_get(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_parent(t, (int)idx);
OUTPUT:
    RETVAL

void
first_child(tree_index *t, IV idx, ...)
PPCODE:
    CHECK_NODE(t, idx);
    if (items > 2) {
        IV val = SvOK(ST(2)) ? SvIV(ST(2)) : 0;
        CHECK_LINK(t, val);
        tree_index_first_child(t, (int)idx, (int)val);
        XSRETURN_EMPTY;
    }
    mXPUSHi(tree_index_get_first_child(t, (int)idx));

void
first_child_set(tree_index *t, IV idx, IV val)
CODE:
    CHECK_NODE(t, idx);
    CHECK_LINK(t, val);
    tree_index_first_child(t, (int)idx, (int)val);

int
first_child_get(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_first_child(t, (int)idx);
OUTPUT:
    RETVAL

void
last_child(tree_index *t, IV idx, ...)
PPCODE:
    CHECK_NODE(t, idx);
    if (items > 2) {
        IV val = SvOK(ST(2)) ? SvIV(ST(2)) : 0;
        CHECK_LINK(t, val);
        tree_index_last_child(t, (int)idx, (int)val);
        XSRETURN_EMPTY;
    }
    mXPUSHi(tree_index_get_last_child(t, (int)idx));

void
last_child_set(tree_index *t, IV idx, IV val)
CODE:
    CHECK_NODE(t, idx);
    CHECK_LINK(t, val);
    tree_index_last_child(t, (int)idx, (int)val);

int
last_child_get(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_last_child(t, (int)idx);
OUTPUT:
    RETVAL

void
next_sibling(tree_index *t, IV idx, ...)
PPCODE:
    CHECK_NODE(t, idx);
    if (items > 2) {
        IV val = SvOK(ST(2)) ? SvIV(ST(2)) : 0;
        CHECK_LINK(t, val);
        tree_index_next_sibling(t, (int)idx, (int)val);
        XSRETURN_EMPTY;
    }
    mXPUSHi(tree_index_get_next_sibling(t, (int)idx));

void
next_sibling_set(tree_index *t, IV idx, IV val)
CODE:
    CHECK_NODE(t, idx);
    CHECK_LINK(t, val);
    tree_index_next_sibling(t, (int)idx, (int)val);

int
next_sibling_get(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_next_sibling(t, (int)idx);
OUTPUT:
    RETVAL

void
prev_sibling(tree_index *t, IV idx, ...)
PPCODE:
    CHECK_NODE(t, idx);
    if (items > 2) {
        IV val = SvOK(ST(2)) ? SvIV(ST(2)) : 0;
        CHECK_LINK(t, val);
        tree_index_prev_sibling(t, (int)idx, (int)val);
        XSRETURN_EMPTY;
    }
    mXPUSHi(tree_index_get_prev_sibling(t, (int)idx));

void
prev_sibling_set(tree_index *t, IV idx, IV val)
CODE:
    CHECK_NODE(t, idx);
    CHECK_LINK(t, val);
    tree_index_prev_sibling(t, (int)idx, (int)val);

int
prev_sibling_get(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_prev_sibling(t, (int)idx);
OUTPUT:
    RETVAL

int
attach_child(tree_index *t, IV pid, IV idx, SV *pos = NULL)
CODE:
    if (!VALID(t, pid) || !VALID(t, idx) ||
        !tree_index_attach_child(t, (int)pid, (int)idx, POS(pos)))
        croak("Cannot attach node %" IVdf " to %" IVdf, idx, pid);
    RETVAL = (int)idx;
OUTPUT:
    RETVAL

int
remove_node(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    if (idx == 1) croak("Cannot remove the root node");
    if (!tree_index_get_parent(t, (int)idx))
        croak("Node %" IVdf " is not attached", idx);
    tree_index_remove_node(t, (int)idx);
    RETVAL = (int)idx;
OUTPUT:
    RETVAL

int
insert_at(tree_index *t, IV pid, SV *pos = NULL)
CODE:
    CHECK_NODE(t, pid);
    {
        int p = POS(pos);
        RETVAL = tree_index_add_node(t);
        tree_index_attach_child(t, (int)pid, RETVAL, p);
    }
OUTPUT:
    RETVAL

int
add_child(tree_index *t, IV pid)
CODE:
    CHECK_NODE(t, pid);
    RETVAL = tree_index_add_node(t);
    tree_index_attach_child(t, (int)pid, RETVAL, -1);
OUTPUT:
    RETVAL

int
is_root(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_parent(t, (int)idx) == 0;
OUTPUT:
    RETVAL

int
is_leaf(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_first_child(t, (int)idx) == 0;
OUTPUT:
    RETVAL

void
children(tree_index *t, ...)
PPCODE:
    {
        IV idx = items < 2 ? 1 : (SvOK(ST(1)) ? SvIV(ST(1)) : 0);
        if (VALID(t, idx)) {
            int cur = tree_index_get_first_child(t, (int)idx);
            while (cur != 0) {
                mXPUSHi(cur);
                cur = tree_index_get_next_sibling(t, cur);
            }
        }
    }

void
preorder(tree_index *t, IV idx)
PPCODE:
    CHECK_NODE(t, idx);
    {
        int start = (int)idx, cur = start, count = 0;
        for (;;) {
            int next;
            /* links written by hand can form a ring */
            if (++count >= t->next_index) croak("preorder: broken links");
            mXPUSHi(cur);
            next = tree_index_get_first_child(t, cur);
            while (!next && cur != start) {
                next = tree_index_get_next_sibling(t, cur);
                if (!next) {
                    cur = tree_index_get_parent(t, cur);
                    if (!cur) break;
                }
            }
            if (!next) break;
            cur = next;
        }
    }

int
depth(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    {
        int cur = (int)idx;
        RETVAL = 0;                 /* root = 0 */
        while ((cur = tree_index_get_parent(t, cur)) != 0) RETVAL++;
    }
OUTPUT:
    RETVAL

int
width(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_width(t, (int)idx);
OUTPUT:
    RETVAL

int
height(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_height(t, (int)idx);
OUTPUT:
    RETVAL

int
size(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = tree_index_get_size(t, (int)idx);
OUTPUT:
    RETVAL

int
cached_height(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = t->height[idx];
OUTPUT:
    RETVAL

int
cached_width(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    RETVAL = t->width[idx];
OUTPUT:
    RETVAL

void
set_metrics(tree_index *t, IV idx, IV height, IV width)
CODE:
    CHECK_NODE(t, idx);
    t->height[idx] = (int)height;
    t->width[idx] = (int)width;

void
track_metrics(tree_index *t, int on)
CODE:
    t->track_metrics = on;

void
release_node(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    if (idx == 1) croak("Cannot release the root node");
    tree_index_release_node(t, (int)idx);

void
refit_height(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    tree_index_refit_height(t, (int)idx);

void
refit_width(tree_index *t, IV idx)
CODE:
    CHECK_NODE(t, idx);
    tree_index_refit_width(t, (int)idx);
