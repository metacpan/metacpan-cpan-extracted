#ifndef STENCIL_COMPILE_H
#define STENCIL_COMPILE_H

/* Compiled program: one arena block holding bytecode, literal/name
 * pool, path table, segment array, include table, filter table and the
 * line side table. Everything below the arena is offsets and counts;
 * pointers are materialised against arena.base only at render time. */

/* Interned identifier: shared by path segments and by for/set bind
 * names, so scope lookups compare a u32 name_id instead of bytes. */
typedef struct stencil_cname {
    uint32_t off;    /* bytes in the pool */
    uint32_t len;
    uint32_t hash;   /* PERL_HASH, computed at compile time */
} stencil_cname;

typedef struct stencil_seg {
    uint32_t name_id;   /* valid when !is_index */
    uint8_t  is_index;
    SSize_t  index;     /* valid when is_index */
} stencil_seg;

typedef struct stencil_cpath {
    uint16_t n_segs;
    uint16_t loop_rooted;   /* first segment is `loop` */
    uint32_t seg_idx;       /* first seg in the global seg array */
    uint32_t full_off;      /* normalised full path string (diagnostics) */
    uint32_t full_len;
} stencil_cpath;

typedef struct stencil_cinc {
    uint32_t name_off;  /* filename bytes in the pool */
    uint32_t name_len;
    uint32_t line, col; /* include site, for link-time errors */
} stencil_cinc;

/* Built-in filter ids, resolved at compile time; VM dispatch is a jump
 * on this id, never a name compare. */
enum {
    STENCIL_FILT_UPPER = 0,
    STENCIL_FILT_LOWER,
    STENCIL_FILT_TRIM,
    STENCIL_FILT_HTML,
    STENCIL_FILT_URI,
    STENCIL_FILT_DEFAULT,
    STENCIL_FILT_FMT,       /* sprintf, one conversion, validated at parse */
    STENCIL_FILT_USER = -1  /* engine-registered coderef, linked later */
};

typedef struct stencil_cfilt {
    uint32_t name_off, name_len;
    int32_t  builtin_id;    /* STENCIL_FILT_* or STENCIL_FILT_USER */
    uint8_t  has_arg;
    uint8_t  arg_is_num;
    double   num_arg;
    uint32_t str_off, str_len;
} stencil_cfilt;

/* ---- {% switch %} ------------------------------------------------------
 *
 * A switch compiles to: <topic expression> (which stays on the value stack
 * for the whole block), then one SOP_CASE per arm, and a SOP_POP of the
 * topic at {% end %}. Each SOP_CASE names a case descriptor; the
 * descriptor names its literals (stencil_cval), its compiled regex (a
 * relocatable stencil_rx in the rx region), its path or its predicate. */
enum {
    STENCIL_CASE_VALUE = 0, /* a = cval index: == or eq, typed by spelling */
    STENCIL_CASE_RANGE,     /* a = cval index of lo; hi is a + 1 */
    STENCIL_CASE_LIST,      /* a = first cval, b = count */
    STENCIL_CASE_RX,        /* a = byte offset of the stencil_rx in the rx
                               region, b = STENCIL_RX_* flags, str = the
                               pattern source (diagnostics) */
    STENCIL_CASE_PATH_NUM,  /* == path    a = path id */
    STENCIL_CASE_PATH_STR,  /* eq path    a = path id */
    STENCIL_CASE_PATH_RX,   /* =~ path    a = path id */
    STENCIL_CASE_PRED,      /* \&name    a = filter-table index */
    STENCIL_CASE_UNDEF,
    STENCIL_CASE_REF,       /* b = 1 when a type is given, str = the type */
    STENCIL_CASE_REFTYPE,   /* likewise */
    STENCIL_CASE_ISA,       /* str = the class */
    STENCIL_CASE__MAX
};

typedef struct stencil_ccase {
    uint32_t kind;
    uint32_t a, b;
    uint32_t str_off, str_len;  /* pool bytes, per kind above */
} stencil_ccase;

/* Dispatch table for a run of consecutive string-literal arms: the keys
 * sorted by code point (the order stencil_str_cmp compares in, whatever
 * the topic's encoding), each with the code offset of its arm's body. A
 * key that occurs twice keeps its first arm. */
typedef struct stencil_ctab {
    uint32_t first;     /* first entry in the entry region */
    uint32_t n;
} stencil_ctab;

typedef struct stencil_ctent {
    uint32_t str_off, str_len;   /* the key, in the pool */
    uint32_t target;             /* the arm's body */
} stencil_ctent;

/* A case literal, typed by its spelling: a number compares with ==, a
 * quoted string with eq. An integral number literal that fits an IV or UV
 * also carries the exact integer, so large integers compare exactly. */
typedef struct stencil_cval {
    uint8_t  is_num;
    uint8_t  is_int;    /* iv holds the exact value */
    uint8_t  is_uv;     /* ... as a UV (above IV_MAX) */
    uint8_t  pad;
    uint32_t str_off, str_len;  /* !is_num: the string, in the pool */
    IV       iv;
    NV       nv;        /* is_num: the value */
} stencil_cval;

/* The arena alignment for a stencil_cval: its real alignment, which is a
 * power of two even where sizeof(NV) is not (a 12-byte long double on
 * 32-bit x86). */
typedef struct stencil_cval_align_probe {
    char         c;
    stencil_cval v;
} stencil_cval_align_probe;
#define STENCIL_CVAL_ALIGN offsetof(stencil_cval_align_probe, v)

/* Line side table entry: first op at or after code offset `off` came
 * from source line `line`. Binary-searched only on error paths. */
typedef struct stencil_cline {
    uint32_t off;
    uint32_t line;
} stencil_cline;

#define STENCIL_PROG_IS_WRAPPER 0x1u
#define STENCIL_PROG_SRC_UTF8   0x2u  /* template source SV was UTF-8 */
/* a compile input, never stored in a program: refuse include and content */
#define STENCIL_COMPILE_NO_FILES 0x80000000u

typedef struct stencil_program {
    stencil_arena arena;
    uint32_t code_off,  code_len;
    uint32_t pool_off,  pool_len;
    uint32_t names_off, n_names;
    uint32_t paths_off, n_paths;
    uint32_t segs_off,  n_segs;
    uint32_t incs_off,  n_incs;
    uint32_t filts_off, n_filts;
    uint32_t lines_off, n_lines;
    uint32_t cases_off, n_cases;  /* switch: case descriptors */
    uint32_t cvals_off, n_cvals;  /* switch: case literals */
    uint32_t rxs_off,   rxs_len;  /* switch: compiled regexes (bytes) */
    uint32_t ctabs_off, n_ctabs;  /* switch: dispatch tables */
    uint32_t ctents_off, n_ctents;
    uint32_t max_stack;   /* value-stack high water, static */
    uint32_t max_frames;  /* for-loop nesting high water */
    uint32_t max_binds;   /* live set-bind high water */
    uint32_t flags;
    size_t   profiled_size;   /* phase 04 fills after first render */
    void    *jit;             /* reserved function-pointer slot */
} stencil_program;

#define stencil_prog_code(pr)  ((const uint8_t *)((pr)->arena.base + (pr)->code_off))
#define stencil_prog_pool(pr)  ((const char *)((pr)->arena.base + (pr)->pool_off))
#define stencil_prog_names(pr) ((const stencil_cname *)((pr)->arena.base + (pr)->names_off))
#define stencil_prog_paths(pr) ((const stencil_cpath *)((pr)->arena.base + (pr)->paths_off))
#define stencil_prog_segs(pr)  ((const stencil_seg *)((pr)->arena.base + (pr)->segs_off))
#define stencil_prog_incs(pr)  ((const stencil_cinc *)((pr)->arena.base + (pr)->incs_off))
#define stencil_prog_filts(pr) ((const stencil_cfilt *)((pr)->arena.base + (pr)->filts_off))
#define stencil_prog_lines(pr) ((const stencil_cline *)((pr)->arena.base + (pr)->lines_off))
#define stencil_prog_cases(pr) ((const stencil_ccase *)((pr)->arena.base + (pr)->cases_off))
#define stencil_prog_cvals(pr) ((const stencil_cval *)((pr)->arena.base + (pr)->cvals_off))
#define stencil_prog_ctabs(pr)  ((const stencil_ctab *)((pr)->arena.base + (pr)->ctabs_off))
#define stencil_prog_ctents(pr) ((const stencil_ctent *)((pr)->arena.base + (pr)->ctents_off))
#define stencil_prog_rx(pr, off) \
    ((const stencil_rx *)((pr)->arena.base + (pr)->rxs_off + (off)))

/* Compile src[0..len) under the diagnostic name `name`. On success
 * returns the program; on failure returns NULL and sets *err to a
 * mortal SV holding "name:line:col: message". */
stencil_program *stencil_compile(pTHX_ const char *src, STRLEN len,
                                 const char *name, uint32_t flags,
                                 SV **err);
void stencil_program_free(stencil_program *prog);

/* Debug/test hook: decoded op stream + tables as a Perl hashref. */
SV *stencil_program_inspect(pTHX_ const stencil_program *prog);

#endif /* STENCIL_COMPILE_H */
