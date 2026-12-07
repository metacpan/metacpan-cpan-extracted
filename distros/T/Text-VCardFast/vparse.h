#ifndef VCARDFAST_H
#define VCARDFAST_H

#include <stdlib.h>

struct buf {
    char *s;
    size_t len;
    size_t alloc;
};

#define BUF_INITIALIZER { NULL, 0, 0 }

/* The parser recurses once per BEGIN, on the C stack: without a cap,
 * input nested tens of thousands deep overflows it and kills the
 * process.  Real data nests three or four deep. */
#define VPARSE_DEFAULT_MAX_DEPTH 64
/* a caller asking for more than this gets this: past it, a deep enough
 * input could overflow the stack again */
#define VPARSE_HARD_MAX_DEPTH 1000

enum parse_error {
PE_OK = 0,
PE_BACKQUOTE_EOF,
PE_BEGIN_PARAMS,
PE_ENTRY_MULTIGROUP,
PE_FINISHED_EARLY,
PE_KEY_EOF,
PE_KEY_EOL,
PE_MISMATCHED_CARD,
PE_NAME_EOF,
PE_NAME_EOL,
PE_PARAMVALUE_EOF,
PE_PARAMVALUE_EOL,
PE_QSTRING_EOF,
PE_QSTRING_EOL,
PE_QSTRING_COMMA,
PE_NESTING_TOO_DEEP,
PE_BEGIN_GROUP,
PE_NOMEM
};

struct vparse_list {
    char *s;
    size_t len; /* of s, in the parsed tree */
    struct vparse_list *next;
};

struct vparse_chunk;

struct vparse_state {
    struct buf buf;
    struct vparse_chunk *arena; /* where the tree is allocated */
    const char *base;
    const char *itemstart;
    const char *p;
    struct vparse_list *multival;
    struct vparse_list *multiparam;
    int barekeys;
    int max_depth; /* deepest BEGIN nesting allowed; 0 means the default */
    size_t taken; /* the length of the last string taken from buf */

    /* current items */
    struct vparse_card *card;
    struct vparse_param *param;
    struct vparse_entry *entry;
    struct vparse_list *value;
};

struct vparse_param {
    char *name;
    char *value;
    size_t valuelen;
    struct vparse_param *next;
};

struct vparse_entry {
    char *group;
    char *name;
    int multivalue;
    union {
	char *value;
	struct vparse_list *values;
    } v;
    size_t valuelen; /* of v.value */
    struct vparse_param *params;
    struct vparse_entry *next;
};

struct vparse_card {
    char *type;
    struct vparse_entry *properties;
    struct vparse_card *objects;
    struct vparse_card *next;
};

struct vparse_errorpos {
    int startpos;
    int startline;
    int startchar;
    int errorpos;
    int errorline;
    int errorchar;
};

extern int vparse_parse(struct vparse_state *state, int only_one);
extern void vparse_free(struct vparse_state *state);
/* frees a multival or multiparam list (vparse_free frees the state's) */
extern void vparse_free_list(struct vparse_list *list);
extern void vparse_fillpos(struct vparse_state *state, struct vparse_errorpos *pos);
extern const char *vparse_errstr(int err);

#endif /* VCARDFAST_H */

