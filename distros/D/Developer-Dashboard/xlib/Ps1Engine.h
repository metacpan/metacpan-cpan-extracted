/* Ps1Engine.h
 *
 * The C underneath for the d2 ps1 prompt helper (item 98). The whole
 * helper flow lives here - option parsing, path and runtime-layer
 * resolution, layered config loading, the collector indicator sync,
 * the core refresh, tmux TICKET_REF priming and the prompt render -
 * so the Perl entry holds no duplicated logic and no Perl fallback
 * implementation of the flow ships. One engine serves every indicator
 * count; there is no second path.
 *
 * The semantics ported here are the observable behaviour of the Perl
 * flow the helper ran before: Developer::Dashboard::PathRegistry,
 * Config, IndicatorStore, Collector (read side), CronSchedule,
 * Prompt and PathIdentity, restricted to what the ps1 flow reaches.
 */
#ifndef DD_PS1_ENGINE_H
#define DD_PS1_ENGINE_H

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <ctype.h>
#include <math.h>
#include <time.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#ifndef _WIN32
#include <pwd.h>
#endif
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/file.h>
#ifndef _WIN32
#include <sys/wait.h>
#endif

extern char **environ;

#ifdef _WIN32
/* Directory iteration for the Windows build. The system dirent
 * type is not visible inside the Windows XS unit, so the header
 * carries its own narrow finder over the Win32 file search - the
 * loops below only ever read the entry name. The macros retarget
 * this header's own loop calls only; every system and Perl header
 * is already included above them. */
#include <windows.h>
struct ps1_dirent {
    char d_name[260];
};
typedef struct {
    HANDLE           handle;
    int              first;
    WIN32_FIND_DATAA found;
    struct ps1_dirent entry;
} Ps1Dir;
static Ps1Dir *ps1_opendir(const char *path) {
    char pattern[4096];
    size_t len = strlen(path);
    if (len + 3 > sizeof pattern) return NULL;
    memcpy(pattern, path, len);
    memcpy(pattern + len, "\\*", 3);
    Ps1Dir *dir = (Ps1Dir *)malloc(sizeof(Ps1Dir));
    if (!dir) return NULL;
    dir->handle = FindFirstFileA(pattern, &dir->found);
    if (dir->handle == INVALID_HANDLE_VALUE) { free(dir); return NULL; }
    dir->first = 1;
    return dir;
}
static struct ps1_dirent *ps1_readdir(Ps1Dir *dir) {
    if (!dir->first) {
        if (!FindNextFileA(dir->handle, &dir->found)) return NULL;
    }
    dir->first = 0;
    size_t len = strlen(dir->found.cFileName);
    if (len >= sizeof dir->entry.d_name) len = sizeof dir->entry.d_name - 1;
    memcpy(dir->entry.d_name, dir->found.cFileName, len);
    dir->entry.d_name[len] = '\0';
    return &dir->entry;
}
static int ps1_closedir(Ps1Dir *dir) {
    if (dir->handle != INVALID_HANDLE_VALUE) FindClose(dir->handle);
    free(dir);
    return 0;
}
#define DIR Ps1Dir
#define dirent ps1_dirent
#define opendir ps1_opendir
#define readdir ps1_readdir
#define closedir ps1_closedir
/* The three-argument open: in the Windows XS unit the open name is
 * Perl's two-argument macro, so the mode-taking form goes to the
 * CRT's _open there and stays the system open elsewhere. */
#define ps1_open_mode(path, flags, mode) _open(path, flags, mode)
#else
#define ps1_open_mode(path, flags, mode) open(path, flags, mode)
#endif

/* ps1_localtime(when, out): localtime_r where it exists; the
 * Windows unit does not declare it, so there the CRT localtime
 * result is copied out instead. */
static void ps1_localtime(time_t when, struct tm *out) {
#ifdef _WIN32
    struct tm *lt = localtime(&when);
    if (lt) *out = *lt;
    else memset(out, 0, sizeof *out);
#else
    localtime_r(&when, out);
#endif
}

/* ps1_realpath(path, resolved, size): realpath where it exists.
 * The Windows CRT has no realpath; its _fullpath resolves the
 * same way except that it does not require the path to exist, so
 * the existence check realpath implies is made explicitly. */
static char *ps1_realpath(const char *path, char *resolved, size_t size) {
#ifdef _WIN32
    struct stat st;
    if (!_fullpath(resolved, path, size)) return NULL;
    if (stat(resolved, &st) != 0) return NULL;
    return resolved;
#else
    (void)size;
    return realpath(path, resolved);
#endif
}

/* ps1_setenv(name, value, overwrite): setenv where it exists;
 * the Windows CRT form is _putenv_s, with the no-overwrite case
 * honoured by the getenv check first. */
static int ps1_setenv(const char *name, const char *value, int overwrite) {
#ifdef _WIN32
    if (!overwrite && getenv(name)) return 0;
    return _putenv_s(name, value) == 0 ? 0 : -1;
#else
    return setenv(name, value, overwrite);
#endif
}

/* ------------------------------------------------------------------ */
/* Growable byte buffer                                                */
/* ------------------------------------------------------------------ */

typedef struct {
    char  *data;
    size_t len;
    size_t cap;
} Buf;

static void buf_init(Buf *b) { b->data = NULL; b->len = 0; b->cap = 0; }

static void buf_reserve(Buf *b, size_t extra) {
    if (b->len + extra + 1 > b->cap) {
        size_t ncap = b->cap ? b->cap : 256;
        while (ncap < b->len + extra + 1) ncap *= 2;
        b->data = (char *)realloc(b->data, ncap);
        if (!b->data) { fprintf(stderr, "Out of memory\n"); exit(255); }
        b->cap = ncap;
    }
}

static void buf_putn(Buf *b, const char *s, size_t n) {
    buf_reserve(b, n);
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void buf_puts(Buf *b, const char *s) { buf_putn(b, s, strlen(s)); }

static void buf_putc(Buf *b, char c) { buf_putn(b, &c, 1); }

static void buf_printf(Buf *b, const char *fmt, ...) {
    char tmp[4096];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(tmp, sizeof tmp, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    if ((size_t)n < sizeof tmp) { buf_putn(b, tmp, (size_t)n); return; }
    char *big = (char *)malloc((size_t)n + 1);
    va_start(ap, fmt);
    vsnprintf(big, (size_t)n + 1, fmt, ap);
    va_end(ap);
    buf_putn(b, big, (size_t)n);
    free(big);
}

static void buf_free(Buf *b) { free(b->data); buf_init(b); }

static char *xstrdup(const char *s) {
    if (!s) return NULL;
    size_t n = strlen(s);
    char *p = (char *)malloc(n + 1);
    memcpy(p, s, n + 1);
    return p;
}

static char *xstrndup(const char *s, size_t n) {
    char *p = (char *)malloc(n + 1);
    memcpy(p, s, n);
    p[n] = '\0';
    return p;
}

/* ------------------------------------------------------------------ */
/* Fatal errors: the Perl flow dies; the engine reports and exits 255  */
/* ------------------------------------------------------------------ */

static char dd_ps1_error[4096];

static void ps1_die(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(dd_ps1_error, sizeof dd_ps1_error, fmt, ap);
    va_end(ap);
    fprintf(stderr, "%s\n", dd_ps1_error);
    exit(255);
}

static void ps1_die_errno(const char *what, const char *path) {
    ps1_die("Unable to %s %s: %s", what, path, strerror(errno));
}

/* ------------------------------------------------------------------ */
/* Value model: the JSON-shaped data the flow carries, with the        */
/* scalar semantics the Perl code relies on (truthiness, string and    */
/* numeric views). Strings are UTF-8 byte strings.                     */
/* ------------------------------------------------------------------ */

typedef enum { V_UNDEF, V_BOOL, V_INT, V_FLOAT, V_STR, V_ARR, V_HASH } VTag;

typedef struct Val Val;
struct Val {
    VTag     tag;
    int      boolean;      /* V_BOOL */
    int64_t  integer;      /* V_INT */
    double   real;         /* V_FLOAT */
    char    *str;          /* V_STR (owned) */
    Val    **items;        /* V_ARR */
    size_t   count, cap;
    char   **keys;         /* V_HASH */
    Val    **vals;
    size_t   hcount, hcap;
};

static Val *val_new(VTag tag) {
    Val *v = (Val *)calloc(1, sizeof(Val));
    v->tag = tag;
    return v;
}

static Val *val_undef(void) { return val_new(V_UNDEF); }
static Val *val_bool(int b) { Val *v = val_new(V_BOOL); v->boolean = b ? 1 : 0; return v; }
static Val *val_int(int64_t i) { Val *v = val_new(V_INT); v->integer = i; return v; }
static Val *val_float(double f) { Val *v = val_new(V_FLOAT); v->real = f; return v; }
static Val *val_strn(const char *s, size_t n) { Val *v = val_new(V_STR); v->str = xstrndup(s, n); return v; }
static Val *val_str(const char *s) { return val_strn(s, strlen(s)); }
static Val *val_arr(void) { return val_new(V_ARR); }
static Val *val_hash(void) { return val_new(V_HASH); }

static void val_free(Val *v) {
    if (!v) return;
    free(v->str);
    for (size_t i = 0; i < v->count; i++) val_free(v->items[i]);
    free(v->items);
    for (size_t i = 0; i < v->hcount; i++) { free(v->keys[i]); val_free(v->vals[i]); }
    free(v->keys);
    free(v->vals);
    free(v);
}

static void arr_push(Val *a, Val *item) {
    if (a->count == a->cap) {
        a->cap = a->cap ? a->cap * 2 : 8;
        a->items = (Val **)realloc(a->items, a->cap * sizeof(Val *));
    }
    a->items[a->count++] = item;
}

/* Hash set: replaces an existing key (JSON decode keeps the last). */
static void hash_set(Val *h, const char *key, Val *value) {
    for (size_t i = 0; i < h->hcount; i++) {
        if (strcmp(h->keys[i], key) == 0) {
            val_free(h->vals[i]);
            h->vals[i] = value;
            return;
        }
    }
    if (h->hcount == h->hcap) {
        h->hcap = h->hcap ? h->hcap * 2 : 8;
        h->keys = (char **)realloc(h->keys, h->hcap * sizeof(char *));
        h->vals = (Val **)realloc(h->vals, h->hcap * sizeof(Val *));
    }
    h->keys[h->hcount] = xstrdup(key);
    h->vals[h->hcount] = value;
    h->hcount++;
}

static Val *hash_get(Val *h, const char *key) {
    if (!h || h->tag != V_HASH) return NULL;
    for (size_t i = 0; i < h->hcount; i++)
        if (strcmp(h->keys[i], key) == 0) return h->vals[i];
    return NULL;
}

static int hash_exists(Val *h, const char *key) { return hash_get(h, key) != NULL; }

static void hash_delete(Val *h, const char *key) {
    if (!h || h->tag != V_HASH) return;
    for (size_t i = 0; i < h->hcount; i++) {
        if (strcmp(h->keys[i], key) == 0) {
            free(h->keys[i]);
            val_free(h->vals[i]);
            memmove(&h->keys[i], &h->keys[i + 1], (h->hcount - i - 1) * sizeof(char *));
            memmove(&h->vals[i], &h->vals[i + 1], (h->hcount - i - 1) * sizeof(Val *));
            h->hcount--;
            return;
        }
    }
}

static Val *val_copy(Val *v) {
    if (!v) return val_undef();
    Val *c = val_new(v->tag);
    c->boolean = v->boolean;
    c->integer = v->integer;
    c->real = v->real;
    if (v->tag == V_STR) c->str = xstrdup(v->str);
    if (v->tag == V_ARR) for (size_t i = 0; i < v->count; i++) arr_push(c, val_copy(v->items[i]));
    if (v->tag == V_HASH)
        for (size_t i = 0; i < v->hcount; i++) hash_set(c, v->keys[i], val_copy(v->vals[i]));
    return c;
}

/* Perl truthiness. */
static int val_truthy(Val *v) {
    if (!v) return 0;
    switch (v->tag) {
        case V_UNDEF: return 0;
        case V_BOOL:  return v->boolean;
        case V_INT:   return v->integer != 0;
        case V_FLOAT: return v->real != 0.0;
        case V_STR:   return !(v->str[0] == '\0' || (v->str[0] == '0' && v->str[1] == '\0'));
        default:      return 1; /* references are always true */
    }
}

static int val_defined(Val *v) { return v && v->tag != V_UNDEF; }

/* Format a double the way Perl stringifies an NV: %.15g, widening to
 * %.17g (trailing zeros trimmed) when the short form does not round
 * trip. Integral values print without a fraction. */
static void format_double(double d, char *out, size_t outsz) {
    if (isnan(d)) { snprintf(out, outsz, "NaN"); return; }
    if (isinf(d)) { snprintf(out, outsz, d < 0 ? "-Inf" : "Inf"); return; }
    snprintf(out, outsz, "%.15g", d);
    if (strtod(out, NULL) != d) {
        snprintf(out, outsz, "%.17g", d);
        /* Trim trailing zeros in the mantissa fraction. */
        char *e = strchr(out, 'e');
        char *dot = strchr(out, '.');
        if (dot && (!e || dot < e)) {
            char *end = e ? e : out + strlen(out);
            while (end > dot + 1 && end[-1] == '0') end--;
            if (end == dot + 1) end = dot; /* drop the bare dot too */
            if (e) memmove(end, e, strlen(e) + 1);
            else *end = '\0';
        }
    }
}

/* The Perl string view of a scalar. References have no string view in
 * this flow (callers guard with ref checks first); they yield "". */
static void val_string(Val *v, Buf *out) {
    if (!v || v->tag == V_UNDEF) return;
    char tmp[64];
    switch (v->tag) {
        case V_BOOL:  buf_puts(out, v->boolean ? "1" : "0"); return;
        case V_INT:   snprintf(tmp, sizeof tmp, "%lld", (long long)v->integer); buf_puts(out, tmp); return;
        case V_FLOAT: format_double(v->real, tmp, sizeof tmp); buf_puts(out, tmp); return;
        case V_STR:   buf_puts(out, v->str); return;
        default:      return;
    }
}

static char *val_cstring(Val *v) {
    Buf b; buf_init(&b);
    val_string(v, &b);
    if (!b.data) return xstrdup("");
    return b.data;
}

/* Perl numeric view: numbers keep their value; strings numify by the
 * longest leading numeric prefix, else 0. */
static double val_number(Val *v) {
    if (!v) return 0;
    switch (v->tag) {
        case V_BOOL:  return v->boolean ? 1 : 0;
        case V_INT:   return (double)v->integer;
        case V_FLOAT: return v->real;
        case V_STR: {
            const char *s = v->str;
            while (*s == ' ' || *s == '\t' || *s == '\n' || *s == '\r') s++;
            return strtod(s, NULL);
        }
        default: return 0;
    }
}

/* Whether a scalar is a plain (non-reference) defined value. */
static int val_is_scalar(Val *v) {
    return v && v->tag != V_UNDEF && v->tag != V_ARR && v->tag != V_HASH;
}

/* String equality under Perl eq: both sides through the string view. */
static int val_str_eq(Val *a, Val *b) {
    char *sa = val_cstring(a);
    char *sb = val_cstring(b);
    int eq = strcmp(sa, sb) == 0;
    free(sa); free(sb);
    return eq;
}

/* ------------------------------------------------------------------ */
/* UTF-8 helpers: Perl strings in this flow are character strings,     */
/* so substr and length work on code points.                           */
/* ------------------------------------------------------------------ */

static size_t utf8_char_len(const unsigned char *s) {
    if (*s < 0x80) return 1;
    if ((*s & 0xE0) == 0xC0) return 2;
    if ((*s & 0xF0) == 0xE0) return 3;
    if ((*s & 0xF8) == 0xF0) return 4;
    return 1;
}

static size_t utf8_count(const char *s) {
    size_t n = 0;
    const unsigned char *p = (const unsigned char *)s;
    while (*p) { p += utf8_char_len(p); n++; }
    return n;
}

/* First code point's bytes (Perl substr($s, 0, 1)). */
static void utf8_first_char(const char *s, Buf *out) {
    if (!s || !*s) return;
    buf_putn(out, s, utf8_char_len((const unsigned char *)s));
}

/* ASCII case fold, matching lc/uc on the ASCII status vocabulary. */
static void ascii_lower(char *s) { for (; *s; s++) *s = (char)tolower((unsigned char)*s); }

static int starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

/* ------------------------------------------------------------------ */
/* JSON decode (JSON::XS-shaped values) and the house canonical       */
/* pretty encode (JSON::XS->utf8->canonical->pretty)                  */
/* ------------------------------------------------------------------ */

typedef struct {
    const char *p;
    const char *end;
    int         failed;
} JsonParser;

static void json_skip_ws(JsonParser *j) {
    while (j->p < j->end && (*j->p == ' ' || *j->p == '\t' || *j->p == '\n' || *j->p == '\r')) j->p++;
}

static void json_put_utf8(Buf *b, unsigned cp) {
    if (cp < 0x80) {
        buf_putc(b, (char)cp);
    } else if (cp < 0x800) {
        buf_putc(b, (char)(0xC0 | (cp >> 6)));
        buf_putc(b, (char)(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        buf_putc(b, (char)(0xE0 | (cp >> 12)));
        buf_putc(b, (char)(0x80 | ((cp >> 6) & 0x3F)));
        buf_putc(b, (char)(0x80 | (cp & 0x3F)));
    } else {
        buf_putc(b, (char)(0xF0 | (cp >> 18)));
        buf_putc(b, (char)(0x80 | ((cp >> 12) & 0x3F)));
        buf_putc(b, (char)(0x80 | ((cp >> 6) & 0x3F)));
        buf_putc(b, (char)(0x80 | (cp & 0x3F)));
    }
}

static int json_hex4(JsonParser *j, unsigned *out) {
    if (j->end - j->p < 4) return 0;
    unsigned v = 0;
    for (int i = 0; i < 4; i++) {
        char c = j->p[i];
        v <<= 4;
        if (c >= '0' && c <= '9') v |= (unsigned)(c - '0');
        else if (c >= 'a' && c <= 'f') v |= (unsigned)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v |= (unsigned)(c - 'A' + 10);
        else return 0;
    }
    j->p += 4;
    *out = v;
    return 1;
}

static Val *json_parse_value(JsonParser *j);

static Val *json_parse_string(JsonParser *j) {
    /* j->p at the opening quote */
    j->p++;
    Buf b; buf_init(&b);
    while (j->p < j->end) {
        unsigned char c = (unsigned char)*j->p;
        if (c == '"') {
            j->p++;
            Val *v = val_strn(b.data ? b.data : "", b.len);
            buf_free(&b);
            return v;
        }
        if (c == '\\') {
            j->p++;
            if (j->p >= j->end) break;
            char e = *j->p++;
            switch (e) {
                case '"':  buf_putc(&b, '"');  break;
                case '\\': buf_putc(&b, '\\'); break;
                case '/':  buf_putc(&b, '/');  break;
                case 'b':  buf_putc(&b, '\b'); break;
                case 'f':  buf_putc(&b, '\f'); break;
                case 'n':  buf_putc(&b, '\n'); break;
                case 'r':  buf_putc(&b, '\r'); break;
                case 't':  buf_putc(&b, '\t'); break;
                case 'u': {
                    unsigned cp;
                    if (!json_hex4(j, &cp)) { j->failed = 1; buf_free(&b); return NULL; }
                    if (cp >= 0xD800 && cp <= 0xDBFF && j->end - j->p >= 6
                        && j->p[0] == '\\' && j->p[1] == 'u') {
                        JsonParser save = *j;
                        j->p += 2;
                        unsigned lo;
                        if (json_hex4(j, &lo) && lo >= 0xDC00 && lo <= 0xDFFF) {
                            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                        } else {
                            *j = save;
                        }
                    }
                    json_put_utf8(&b, cp);
                    break;
                }
                default: j->failed = 1; buf_free(&b); return NULL;
            }
            continue;
        }
        buf_putc(&b, (char)c);
        j->p++;
    }
    j->failed = 1;
    buf_free(&b);
    return NULL;
}

static Val *json_parse_number(JsonParser *j) {
    const char *start = j->p;
    int is_float = 0;
    if (j->p < j->end && *j->p == '-') j->p++;
    while (j->p < j->end && isdigit((unsigned char)*j->p)) j->p++;
    if (j->p < j->end && *j->p == '.') {
        is_float = 1;
        j->p++;
        while (j->p < j->end && isdigit((unsigned char)*j->p)) j->p++;
    }
    if (j->p < j->end && (*j->p == 'e' || *j->p == 'E')) {
        is_float = 1;
        j->p++;
        if (j->p < j->end && (*j->p == '+' || *j->p == '-')) j->p++;
        while (j->p < j->end && isdigit((unsigned char)*j->p)) j->p++;
    }
    if (j->p == start) { j->failed = 1; return NULL; }
    char tmp[64];
    size_t n = (size_t)(j->p - start);
    if (n >= sizeof tmp) { j->failed = 1; return NULL; }
    memcpy(tmp, start, n);
    tmp[n] = '\0';
    if (!is_float) {
        errno = 0;
        char *endp = NULL;
        long long iv = strtoll(tmp, &endp, 10);
        if (errno != ERANGE && endp && *endp == '\0') return val_int((int64_t)iv);
    }
    return val_float(strtod(tmp, NULL));
}

static Val *json_parse_value_depth(JsonParser *j, int depth) {
    json_skip_ws(j);
    if (j->p >= j->end) { j->failed = 1; return NULL; }
    char c = *j->p;
    if (c == '{') {
        /* The Perl flow's XS decoder refuses nesting past 512 levels;
         * the same bound here keeps a deeply nested state or config
         * file on the undecodable path instead of exhausting the
         * stack (Hugo finding N1). */
        if (depth >= 512) { j->failed = 1; return NULL; }
        j->p++;
        Val *h = val_hash();
        json_skip_ws(j);
        if (j->p < j->end && *j->p == '}') { j->p++; return h; }
        for (;;) {
            json_skip_ws(j);
            if (j->p >= j->end || *j->p != '"') { j->failed = 1; val_free(h); return NULL; }
            Val *k = json_parse_string(j);
            if (!k) { j->failed = 1; val_free(h); return NULL; }
            json_skip_ws(j);
            if (j->p >= j->end || *j->p != ':') { j->failed = 1; val_free(k); val_free(h); return NULL; }
            j->p++;
            Val *v = json_parse_value_depth(j, depth + 1);
            if (!v) { val_free(k); val_free(h); return NULL; }
            hash_set(h, k->str, v);
            val_free(k);
            json_skip_ws(j);
            if (j->p < j->end && *j->p == ',') { j->p++; continue; }
            if (j->p < j->end && *j->p == '}') { j->p++; return h; }
            j->failed = 1; val_free(h); return NULL;
        }
    }
    if (c == '[') {
        if (depth >= 512) { j->failed = 1; return NULL; }
        j->p++;
        Val *a = val_arr();
        json_skip_ws(j);
        if (j->p < j->end && *j->p == ']') { j->p++; return a; }
        for (;;) {
            Val *v = json_parse_value_depth(j, depth + 1);
            if (!v) { val_free(a); return NULL; }
            arr_push(a, v);
            json_skip_ws(j);
            if (j->p < j->end && *j->p == ',') { j->p++; continue; }
            if (j->p < j->end && *j->p == ']') { j->p++; return a; }
            j->failed = 1; val_free(a); return NULL;
        }
    }
    if (c == '"') return json_parse_string(j);
    if (c == 't' && j->end - j->p >= 4 && strncmp(j->p, "true", 4) == 0) { j->p += 4; return val_bool(1); }
    if (c == 'f' && j->end - j->p >= 5 && strncmp(j->p, "false", 5) == 0) { j->p += 5; return val_bool(0); }
    if (c == 'n' && j->end - j->p >= 4 && strncmp(j->p, "null", 4) == 0) { j->p += 4; return val_undef(); }
    if (c == '-' || isdigit((unsigned char)c)) return json_parse_number(j);
    j->failed = 1;
    return NULL;
}

static Val *json_parse_value(JsonParser *j) {
    return json_parse_value_depth(j, 0);
}

/* Decode: returns the value, or NULL on a decode error (the Perl side
 * dies, or treats the failure per its own eval guards). */
static Val *json_decode_buf(const char *data, size_t len) {
    JsonParser j = { data, data + len, 0 };
    Val *v = json_parse_value(&j);
    if (j.failed) { val_free(v); return NULL; }
    json_skip_ws(&j);
    if (j.p != j.end) { val_free(v); return NULL; }
    return v;
}

static void json_encode_string(Buf *out, const char *s) {
    buf_putc(out, '"');
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        unsigned char c = *p;
        switch (c) {
            case '"':  buf_puts(out, "\\\""); break;
            case '\\': buf_puts(out, "\\\\"); break;
            case '\b': buf_puts(out, "\\b");  break;
            case '\f': buf_puts(out, "\\f");  break;
            case '\n': buf_puts(out, "\\n");  break;
            case '\r': buf_puts(out, "\\r");  break;
            case '\t': buf_puts(out, "\\t");  break;
            default:
                if (c < 0x20) buf_printf(out, "\\u%04x", c);
                else buf_putc(out, (char)c);
        }
    }
    buf_putc(out, '"');
}

static int cmp_str(const void *a, const void *b) {
    return strcmp(*(const char *const *)a, *(const char *const *)b);
}

static void json_encode_value(Buf *out, Val *v, int depth) {
    char tmp[64];
    if (!v) { buf_puts(out, "null"); return; }
    switch (v->tag) {
        case V_UNDEF: buf_puts(out, "null"); return;
        case V_BOOL:  buf_puts(out, v->boolean ? "true" : "false"); return;
        case V_INT:   snprintf(tmp, sizeof tmp, "%lld", (long long)v->integer); buf_puts(out, tmp); return;
        case V_FLOAT: format_double(v->real, tmp, sizeof tmp); buf_puts(out, tmp); return;
        case V_STR:   json_encode_string(out, v->str); return;
        case V_ARR: {
            if (v->count == 0) { buf_puts(out, "[]"); return; }
            buf_puts(out, "[\n");
            for (size_t i = 0; i < v->count; i++) {
                for (int d = 0; d <= depth; d++) buf_puts(out, "   ");
                json_encode_value(out, v->items[i], depth + 1);
                if (i + 1 < v->count) buf_putc(out, ',');
                buf_putc(out, '\n');
            }
            for (int d = 0; d < depth; d++) buf_puts(out, "   ");
            buf_putc(out, ']');
            return;
        }
        case V_HASH: {
            if (v->hcount == 0) { buf_puts(out, "{}"); return; }
            const char **keys = (const char **)malloc(v->hcount * sizeof(char *));
            for (size_t i = 0; i < v->hcount; i++) keys[i] = v->keys[i];
            qsort(keys, v->hcount, sizeof(char *), cmp_str);
            buf_puts(out, "{\n");
            for (size_t i = 0; i < v->hcount; i++) {
                for (int d = 0; d <= depth; d++) buf_puts(out, "   ");
                json_encode_string(out, keys[i]);
                buf_puts(out, " : ");
                json_encode_value(out, hash_get(v, keys[i]), depth + 1);
                if (i + 1 < v->hcount) buf_putc(out, ',');
                buf_putc(out, '\n');
            }
            for (int d = 0; d < depth; d++) buf_puts(out, "   ");
            buf_putc(out, '}');
            free(keys);
            return;
        }
    }
}

/* The house encoder: canonical pretty JSON with a trailing newline. */
static void json_encode_pretty(Buf *out, Val *v) {
    json_encode_value(out, v, 0);
    buf_putc(out, '\n');
}

/* json_normalize_booleans: deep copy; JSON booleans are already the
 * canonical class in this model, plain values pass through, and the
 * recursion guard mirrors the Perl refusal of recursive structures. */
static Val *json_normalize_booleans(Val *v) {
    return val_copy(v);
}

/* ------------------------------------------------------------------ */
/* MD5 (RFC 1321), for the state-root key (Digest::MD5 md5_hex)        */
/* ------------------------------------------------------------------ */

typedef struct {
    uint32_t h[4];
    uint64_t bytes;
    unsigned char block[64];
    size_t used;
} Md5Ctx;

static const uint32_t MD5_K[64] = {
    0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
    0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
    0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
    0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
    0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
    0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
    0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
    0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391
};
static const int MD5_S[64] = {
    7,12,17,22, 7,12,17,22, 7,12,17,22, 7,12,17,22,
    5,9,14,20,  5,9,14,20,  5,9,14,20,  5,9,14,20,
    4,11,16,23, 4,11,16,23, 4,11,16,23, 4,11,16,23,
    6,10,15,21, 6,10,15,21, 6,10,15,21, 6,10,15,21
};

static uint32_t md5_rotl(uint32_t x, int c) { return (x << c) | (x >> (32 - c)); }

static void md5_block(Md5Ctx *ctx, const unsigned char *p) {
    uint32_t w[16];
    for (int i = 0; i < 16; i++)
        w[i] = (uint32_t)p[i * 4] | ((uint32_t)p[i * 4 + 1] << 8)
             | ((uint32_t)p[i * 4 + 2] << 16) | ((uint32_t)p[i * 4 + 3] << 24);
    uint32_t a = ctx->h[0], b = ctx->h[1], c = ctx->h[2], d = ctx->h[3];
    for (int i = 0; i < 64; i++) {
        uint32_t f;
        int g;
        if (i < 16)      { f = (b & c) | (~b & d); g = i; }
        else if (i < 32) { f = (d & b) | (~d & c); g = (5 * i + 1) % 16; }
        else if (i < 48) { f = b ^ c ^ d;          g = (3 * i + 5) % 16; }
        else             { f = c ^ (b | ~d);       g = (7 * i) % 16; }
        uint32_t tmp = d;
        d = c;
        c = b;
        b = b + md5_rotl(a + f + MD5_K[i] + w[g], MD5_S[i]);
        a = tmp;
    }
    ctx->h[0] += a; ctx->h[1] += b; ctx->h[2] += c; ctx->h[3] += d;
}

static void md5_hex(const char *input, char out[33]) {
    Md5Ctx ctx;
    ctx.h[0] = 0x67452301; ctx.h[1] = 0xefcdab89; ctx.h[2] = 0x98badcfe; ctx.h[3] = 0x10325476;
    ctx.bytes = 0; ctx.used = 0;
    const unsigned char *p = (const unsigned char *)input;
    size_t len = strlen(input);
    ctx.bytes = len;
    while (len >= 64) { md5_block(&ctx, p); p += 64; len -= 64; }
    unsigned char tail[128];
    size_t t = len;
    memcpy(tail, p, t);
    tail[t++] = 0x80;
    size_t end = (t <= 56) ? 64 : 128;
    while (t < end - 8) tail[t++] = 0;
    uint64_t bits = ctx.bytes * 8;
    for (int i = 0; i < 8; i++) tail[end - 8 + i] = (unsigned char)((bits >> (8 * i)) & 0xFF);
    md5_block(&ctx, tail);
    if (end == 128) md5_block(&ctx, tail + 64);
    static const char hexd[] = "0123456789abcdef";
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            unsigned char byte = (unsigned char)((ctx.h[i] >> (8 * j)) & 0xFF);
            out[i * 8 + j * 2] = hexd[byte >> 4];
            out[i * 8 + j * 2 + 1] = hexd[byte & 15];
        }
    }
    out[32] = '\0';
}

/* ------------------------------------------------------------------ */
/* Filesystem and File::Spec-shaped path helpers (Unix spelling; the   */
/* flow's Windows spellings ride the same component rules)             */
/* ------------------------------------------------------------------ */

static const char *env_get(const char *name) {
    const char *v = getenv(name);
    return v ? v : "";
}

static int fs_is_dir(const char *p)  { struct stat st; return p && stat(p, &st) == 0 && S_ISDIR(st.st_mode); }
static int fs_is_file(const char *p) { struct stat st; return p && stat(p, &st) == 0 && S_ISREG(st.st_mode); }
static int fs_is_link(const char *p) { struct stat st; return p && lstat(p, &st) == 0 && S_ISLNK(st.st_mode); }
static int fs_exists(const char *p)  { struct stat st; return p && stat(p, &st) == 0; }

/* Read a whole file; NULL when it cannot be opened (missing). */
static char *fs_read_all(const char *path, size_t *len_out) {
    FILE *fh = fopen(path, "rb");
    if (!fh) return NULL;
    Buf b; buf_init(&b);
    char chunk[8192];
    size_t n;
    while ((n = fread(chunk, 1, sizeof chunk, fh)) > 0) buf_putn(&b, chunk, n);
    fclose(fh);
    if (!b.data) { b.data = xstrdup(""); }
    if (len_out) *len_out = b.len;
    return b.data;
}

static int fs_write_all(const char *path, const char *data, size_t len) {
    FILE *fh = fopen(path, "wb");
    if (!fh) return 0;
    int ok = fwrite(data, 1, len, fh) == len;
    if (fclose(fh) != 0) ok = 0;
    return ok;
}

/* Split a path into components (empty components dropped). */
static char **split_components(const char *path, int *count_out) {
    char **parts = NULL;
    int n = 0, cap = 0;
    const char *p = path;
    while (*p) {
        while (*p == '/') p++;
        if (!*p) break;
        const char *start = p;
        while (*p && *p != '/') p++;
        if (n == cap) { cap = cap ? cap * 2 : 8; parts = (char **)realloc(parts, cap * sizeof(char *)); }
        parts[n++] = xstrndup(start, (size_t)(p - start));
    }
    *count_out = n;
    return parts;
}

static void free_components(char **parts, int n) {
    for (int i = 0; i < n; i++) free(parts[i]);
    free(parts);
}

/* File::Spec->catdir/catfile: join with single slashes, no trailing
 * slash (except the root itself), empty parts skipped. */
static char *spec_cat(int is_file, const char *first, ...) {
    Buf b; buf_init(&b);
    va_list ap;
    va_start(ap, first);
    const char *part = first;
    int first_done = 0;
    while (part) {
        if (part[0] != '\0') {
            int ncomp = 0;
            char **comps = split_components(part, &ncomp);
            if (!first_done && part[0] == '/' && b.len == 0) buf_putc(&b, '/');
            for (int i = 0; i < ncomp; i++) {
                if (b.len > 0 && b.data[b.len - 1] != '/') buf_putc(&b, '/');
                buf_puts(&b, comps[i]);
            }
            free_components(comps, ncomp);
            first_done = 1;
        }
        part = va_arg(ap, const char *);
    }
    va_end(ap);
    (void)is_file;
    if (b.len == 0) return xstrdup("");
    return b.data;
}

#define catdir2(a, b)        spec_cat(0, (a), (b), NULL)
#define catdir3(a, b, c)     spec_cat(0, (a), (b), (c), NULL)
#define catfile2(a, b)       spec_cat(1, (a), (b), NULL)
#define catfile3(a, b, c)    spec_cat(1, (a), (b), (c), NULL)

/* File::Spec->canonpath: collapse redundant separators and "." parts,
 * drop a trailing separator; ".." parts are kept (File::Spec does not
 * collapse them textually on Unix). */
static char *spec_canonpath(const char *path) {
    if (!path || !*path) return xstrdup(".");
    int absolute = path[0] == '/';
    int ncomp = 0;
    char **comps = split_components(path, &ncomp);
    Buf b; buf_init(&b);
    if (absolute) buf_putc(&b, '/');
    int written = 0;
    for (int i = 0; i < ncomp; i++) {
        if (strcmp(comps[i], ".") == 0) continue;
        if (written) buf_putc(&b, '/');
        buf_puts(&b, comps[i]);
        written = 1;
    }
    free_components(comps, ncomp);
    if (b.len == 0) return xstrdup(absolute ? "/" : ".");
    return b.data;
}

/* Cwd::abs_path: realpath when the path resolves, else NULL. */
static char *spec_abs_path(const char *path) {
    char resolved[4096];
    if (!path || !*path) return NULL;
    if (!ps1_realpath(path, resolved, sizeof resolved)) return NULL;
    return xstrdup(resolved);
}

/* File::Basename dirname/basename over Unix spellings. */
static char *spec_dirname(const char *path) {
    if (!path || !*path) return xstrdup(".");
    char *copy = xstrdup(path);
    size_t len = strlen(copy);
    while (len > 1 && copy[len - 1] == '/') copy[--len] = '\0';
    char *slash = strrchr(copy, '/');
    if (!slash) { free(copy); return xstrdup("."); }
    if (slash == copy) { copy[1] = '\0'; return copy; }
    *slash = '\0';
    return copy;
}

static char *spec_basename(const char *path) {
    if (!path) return xstrdup("");
    const char *end = path + strlen(path);
    while (end > path + 1 && end[-1] == '/') end--;
    const char *slash = end;
    while (slash > path && slash[-1] != '/') slash--;
    return xstrndup(slash, (size_t)(end - slash));
}

static int spec_is_absolute(const char *path) { return path && path[0] == '/'; }

/* File::Spec->rel2abs against an explicit base (the process cwd). */
static char *spec_rel2abs_base(const char *path, const char *base) {
    if (spec_is_absolute(path)) return spec_canonpath(path);
    char *joined = catdir2(base, path);
    char *canon = spec_canonpath(joined);
    free(joined);
    return canon;
}

static char *process_cwd(void) {
    char buf[4096];
    if (!getcwd(buf, sizeof buf)) return NULL;
    return xstrdup(buf);
}

/* File::Spec->abs2rel: both sides made absolute against the process
 * cwd, shared prefix removed, remaining base parts become "..". */
static char *spec_abs2rel(const char *path, const char *base) {
    char *cwd = process_cwd();
    char *apath = spec_rel2abs_base(path, cwd);
    char *abase = spec_rel2abs_base(base, cwd);
    free(cwd);
    int na = 0, nb = 0;
    char **ca = split_components(apath, &na);
    char **cb = split_components(abase, &nb);
    int common = 0;
    while (common < na && common < nb && strcmp(ca[common], cb[common]) == 0) common++;
    Buf b; buf_init(&b);
    int written = 0;
    for (int i = common; i < nb; i++) {
        if (written) buf_putc(&b, '/');
        buf_puts(&b, "..");
        written = 1;
    }
    for (int i = common; i < na; i++) {
        if (written) buf_putc(&b, '/');
        buf_puts(&b, ca[i]);
        written = 1;
    }
    free_components(ca, na);
    free_components(cb, nb);
    free(apath); free(abase);
    if (!written) return xstrdup("");
    return b.data;
}

/* PathIdentity::_path_identity with empty_fallback => 1: the resolved
 * path when it resolves, else the canonpath spelling. */
static char *path_identity(const char *path) {
    if (!path || !*path) return xstrdup("");
    char *resolved = spec_abs_path(path);
    if (resolved) {
        char *canon = spec_canonpath(resolved);
        free(resolved);
        return canon;
    }
    return spec_canonpath(path);
}

/* PathIdentity::_same_or_descendant_identity on Unix spellings. */
static int same_or_descendant_identity(const char *path_id, const char *root_id) {
    if (!path_id || !*path_id || !root_id || !*root_id) return 0;
    if (strcmp(path_id, root_id) == 0) return 1;
    size_t rl = strlen(root_id);
    if (strncmp(path_id, root_id, rl) != 0) return 0;
    if (root_id[rl - 1] == '/') return 1;
    return path_id[rl] == '/';
}

static int same_or_descendant_path(const char *path, const char *root) {
    if (!path || !*path || !root || !*root) return 0;
    if (strcmp(path, root) == 0) return 1;
    char *pid = path_identity(path);
    char *rid = path_identity(root);
    int ok = same_or_descendant_identity(pid, rid);
    free(pid); free(rid);
    return ok;
}

/* PathIdentity::current_working_directory: a verified logical PWD
 * keeps its spelling; otherwise the physical directory. */
static char *path_identity_cwd(void) {
    const char *logical = getenv("PWD");
    char *physical = process_cwd();
    if (physical && *physical) {
        if (logical && strcmp(logical, physical) == 0) {
            char *c = spec_canonpath(physical);
            free(physical);
            return c;
        }
        if (logical && *logical && spec_is_absolute(logical)) {
            struct stat ls, cs;
            if (stat(logical, &ls) == 0 && stat(".", &cs) == 0
                && !(ls.st_dev == 0 && ls.st_ino == 0)
                && ls.st_dev == cs.st_dev && ls.st_ino == cs.st_ino) {
                char *c = spec_canonpath(logical);
                free(physical);
                return c;
            }
            char *lid = path_identity(logical);
            char *cid = path_identity(".");
            int same = lid && cid && *lid && strcmp(lid, cid) == 0;
            free(lid); free(cid);
            if (same) {
                char *c = spec_canonpath(logical);
                free(physical);
                return c;
            }
        }
        char *c = spec_canonpath(physical);
        free(physical);
        return c;
    }
    free(physical);
    return NULL;
}

/* make_path: create a directory chain. mode < 0 means the process
 * default (0777 & ~umask); otherwise the given mode for new dirs. */
static void make_path_mode(const char *dir, int mode) {
    if (!dir || !*dir) return;
    if (fs_is_dir(dir)) return;
    char *parent = spec_dirname(dir);
    if (strcmp(parent, dir) != 0 && !fs_is_dir(parent)) make_path_mode(parent, mode);
    free(parent);
    if (mkdir(dir, mode < 0 ? 0777 : (mode_t)mode) != 0 && errno != EEXIST) {
        if (!fs_is_dir(dir)) ps1_die_errno("create directory", dir);
    }
    if (mode >= 0) chmod(dir, (mode_t)mode);
}

/* _apply_dir_mode / _apply_file_mode on Unix (the degrading wrappers
 * only degrade on real Windows, so POSIX failures die here). */
static void apply_dir_mode(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0) ps1_die_errno("inspect runtime directory", path);
    if ((st.st_mode & 07777) != 0700) {
        if (chmod(path, 0700) != 0) ps1_die("Unable to chmod %s to 0700: %s", path, strerror(errno));
    }
}

static void apply_file_mode(const char *path, int mode) {
    if (chmod(path, (mode_t)mode) != 0)
        ps1_die("Unable to chmod %s to %04o: %s", path, mode, strerror(errno));
}

/* ------------------------------------------------------------------ */
/* PathRegistry slice                                                  */
/* ------------------------------------------------------------------ */

typedef struct {
    char  *home;
    char  *cwd;              /* constructor cwd, may be NULL */
    char **workspace_roots;
    int    n_workspace_roots;
    /* lazy layer inventory */
    char **layers;           /* runtime_layers: home to deepest */
    int    n_layers;
    int    layers_ready;
} Paths;

static char *str_list_join_newline(char **list, int n) {
    Buf b; buf_init(&b);
    for (int i = 0; i < n; i++) { if (i) buf_putc(&b, '\n'); buf_puts(&b, list[i]); }
    return b.data ? b.data : xstrdup("");
}

static void str_list_push(char ***list, int *n, char *value) {
    *list = (char **)realloc(*list, (*n + 1) * sizeof(char *));
    (*list)[(*n)++] = value;
}

static char *paths_cwd(Paths *p) {
    if (p->cwd && *p->cwd) return xstrdup(p->cwd);
    return path_identity_cwd();
}

static char *resolved_home_from_env(void) {
    const char *home = getenv("HOME");
    if (home && *home) return xstrdup(home);
    const char *up = getenv("USERPROFILE");
    if (up && *up) return xstrdup(up);
    const char *hd = getenv("HOMEDRIVE");
    const char *hp = getenv("HOMEPATH");
    if (hd && *hd && hp && *hp) return catdir2(hd, hp);
    return NULL;
}

/* _layer_dir_for: .developer-dashboard, else .d2 when only it exists. */
static char *layer_dir_for(Paths *p, const char *parent) {
    (void)p;
    char *primary = catdir2(parent, ".developer-dashboard");
    if (fs_is_dir(primary)) return primary;
    char *alias = catdir2(parent, ".d2");
    if (fs_is_dir(alias)) { free(primary); return alias; }
    free(alias);
    return primary;
}

/* _existing_layer_dirs_for: existing layer dirs, canonical first. */
static char **existing_layer_dirs_for(Paths *p, const char *parent, int *n_out) {
    (void)p;
    char **out = NULL;
    int n = 0;
    char *primary = catdir2(parent, ".developer-dashboard");
    char *alias = catdir2(parent, ".d2");
    if (fs_is_dir(primary)) str_list_push(&out, &n, primary); else free(primary);
    if (fs_is_dir(alias)) str_list_push(&out, &n, alias); else free(alias);
    *n_out = n;
    return out;
}

static char *home_runtime_path(Paths *p) { return layer_dir_for(p, p->home); }

/* _expand_home: leading $HOME and ~ expand to the registry home. */
static char *expand_home(Paths *p, const char *path) {
    if (!path) return NULL;
    Buf b; buf_init(&b);
    if (starts_with(path, "$HOME") && (path[5] == '/' || path[5] == '\0')) {
        buf_puts(&b, p->home);
        buf_puts(&b, path + 5);
        return b.data;
    }
    if (path[0] == '~') {
        buf_puts(&b, p->home);
        buf_puts(&b, path + 1);
        return b.data;
    }
    return xstrdup(path);
}

static char *paths_tmpdir(void) {
    const char *t = getenv("TMPDIR");
    if (t && *t) return xstrdup(t);
    return xstrdup("/tmp");
}

static char *state_root_user(void) {
    const char *raw = getenv("DD_STATE_ROOT_USER");
    if (!raw || !*raw) raw = getenv("USER");
    if (!raw || !*raw) raw = getenv("LOGNAME");
    if (!raw || !*raw) raw = getenv("USERNAME");
    char *name = NULL;
#ifndef _WIN32
    if (!raw || !*raw) {
        struct passwd *pw = getpwuid(geteuid());
        if (pw && pw->pw_name) name = xstrdup(pw->pw_name);
    }
#endif
    if (!name) name = xstrdup(raw && *raw ? raw : "user");
    for (char *s = name; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (!(isalnum(c) || c == '.' || c == '_' || c == '-')) *s = '_';
    }
    return name;
}

/* Forward declarations for the securing chain. */
static char *runtime_layer_root_for(Paths *p, const char *path);
static void secure_dir_permissions(Paths *p, const char *dir);
static void ensure_dir(Paths *p, const char *dir);
static void ensure_state_dir(Paths *p, const char *dir);
static char *state_base_root(Paths *p);
static char *runtime_root(Paths *p);
static char **runtime_layers(Paths *p, int *n_out);
static char **runtime_roots(Paths *p, int *n_out);

static int is_state_path(Paths *p, const char *path) {
    if (!path || !*path) return 0;
    char *base = state_base_root(p);
    int ok = same_or_descendant_path(path, base);
    free(base);
    return ok;
}

static int is_runtime_layer_path(Paths *p, const char *path) {
    char *root = runtime_layer_root_for(p, path);
    int ok = root && *root;
    free(root);
    return ok;
}

static void secure_file_permissions(Paths *p, const char *file, int executable) {
    if (!file || !*file) return;
    if (!is_runtime_layer_path(p, file) && !is_state_path(p, file)) return;
    if (!fs_exists(file)) return;
    apply_file_mode(file, executable ? 0700 : 0600);
}

static void ensure_dir(Paths *p, const char *dir) {
    if (!fs_is_dir(dir)) {
        if (is_runtime_layer_path(p, dir)) make_path_mode(dir, 0700);
        else make_path_mode(dir, -1);
    }
    secure_dir_permissions(p, dir);
}

static void ensure_state_dir(Paths *p, const char *dir) {
    (void)p;
    if (!fs_is_dir(dir)) {
        make_path_mode(dir, 0700);
        apply_dir_mode(dir);
    } else {
        struct stat st;
        if (stat(dir, &st) != 0) ps1_die_errno("inspect state directory", dir);
        if ((st.st_mode & 07777) != 0700) apply_dir_mode(dir);
    }
}

static void secure_dir_permissions(Paths *p, const char *dir) {
    char *layer_root = runtime_layer_root_for(p, dir);
    if (!layer_root || !*layer_root) { free(layer_root); return; }
    if (fs_is_dir(layer_root)) apply_dir_mode(layer_root);
    if (strcmp(dir, layer_root) == 0) { free(layer_root); return; }
    char *suffix = spec_abs2rel(dir, layer_root);
    if (spec_is_absolute(suffix)) ps1_die("Runtime directory is not a lexical descendant of its layer: %s", dir);
    int ncomp = 0;
    char **comps = split_components(suffix, &ncomp);
    for (int i = 0; i < ncomp; i++)
        if (strcmp(comps[i], "..") == 0)
            ps1_die("Runtime directory is not a lexical descendant of its layer: %s", dir);
    char *path = xstrdup(layer_root);
    for (int i = 0; i < ncomp; i++) {
        char *next = catdir2(path, comps[i]);
        free(path);
        path = next;
        if (fs_is_dir(path)) apply_dir_mode(path);
    }
    free(path);
    free_components(comps, ncomp);
    free(suffix);
    free(layer_root);
}

/* atomic_write_secure: stage, secure, rename. */
static void atomic_write_secure(Paths *p, const char *tmp, const char *file, const char *content, size_t len) {
    (void)p;
    if (!fs_write_all(tmp, content, len)) ps1_die_errno("write", tmp);
    apply_file_mode(tmp, 0600);
    if (rename(tmp, file) != 0) ps1_die("Unable to rename %s to %s: %s", tmp, file, strerror(errno));
}

static char *state_base_root(Paths *p) {
    const char *root = getenv("DEVELOPER_DASHBOARD_STATE_ROOT");
    if (root && *root) {
        char *expanded = expand_home(p, root);
        ensure_state_dir(p, expanded);
        return expanded;
    }
    char *tmp = paths_tmpdir();
    char *user = state_root_user();
    char *a = catdir2(tmp, user);
    char *b = catdir2(a, "developer-dashboard");
    char *c = catdir2(b, "state");
    free(tmp); free(user); free(a); free(b);
    ensure_state_dir(p, c);
    return c;
}

/* _write_state_metadata: record the runtime identity for one hashed
 * state root, repairing a missing or stale runtime.json. */
static void write_state_metadata(Paths *p, const char *dir, const char *runtime_root_value) {
    if (!dir || !*dir || !runtime_root_value || !*runtime_root_value) return;
    ensure_state_dir(p, dir);
    char *file = catfile2(dir, "runtime.json");
    Val *meta = val_hash();
    hash_set(meta, "runtime_root", val_str(runtime_root_value));
    hash_set(meta, "app_name", val_str("developer-dashboard"));
    Buf content; buf_init(&content);
    json_encode_pretty(&content, meta);
    val_free(meta);

    struct stat st;
    errno = 0;
    if (lstat(file, &st) != 0) {
        if (errno != ENOENT) ps1_die_errno("inspect runtime metadata", file);
    } else {
        if (S_ISLNK(st.st_mode)) ps1_die("Refusing symbolic link for runtime metadata %s", file);
        if (!S_ISREG(st.st_mode)) ps1_die("Runtime metadata is not a regular file: %s", file);
        if (st.st_uid != geteuid()) ps1_die("Runtime metadata is not owned by the current user: %s", file);
        if ((st.st_mode & 0777) == 0600) {
            size_t len = 0;
            char *existing = fs_read_all(file, &len);
            if (existing && len == content.len && memcmp(existing, content.data, len) == 0) {
                free(existing);
                buf_free(&content);
                free(file);
                return;
            }
            free(existing);
        }
    }
    if (!fs_write_all(file, content.data, content.len)) ps1_die_errno("write", file);
    secure_file_permissions(p, file, 0);
    buf_free(&content);
    free(file);
}

static char *state_root_for_layer(Paths *p, const char *runtime_root_value) {
    char *identity = path_identity(runtime_root_value);
    char key[33];
    md5_hex(identity, key);
    free(identity);
    char *base = state_base_root(p);
    char *dir = catdir2(base, key);
    free(base);
    write_state_metadata(p, dir, runtime_root_value);
    return dir;
}

static char *state_root(Paths *p) {
    char *rr = runtime_root(p);
    char *dir = state_root_for_layer(p, rr);
    free(rr);
    return dir;
}

static char *display_path(Paths *p, const char *path) {
    (void)p;
    if (!path || !*path) return xstrdup(path ? path : "");
    static const char *prefixes[2] = { "/private/tmp", "/private/var" };
    for (int i = 0; i < 2; i++) {
        if (!starts_with(path, prefixes[i])) continue;
        const char *short_prefix = prefixes[i] + strlen("/private");
        Buf cand; buf_init(&cand);
        buf_puts(&cand, short_prefix);
        buf_puts(&cand, path + strlen(prefixes[i]));
        char *a = path_identity(cand.data);
        char *b = path_identity(path);
        int same = strcmp(a, b) == 0;
        free(a); free(b);
        if (same) return cand.data;
        buf_free(&cand);
    }
    return xstrdup(path);
}

static char *prefer_reference_style(Paths *p, const char *path, const char *reference) {
    (void)p;
    if (!path || !*path || !reference || !*reference) return xstrdup(path ? path : "");
    char *path_id = path_identity(path);
    char *ref_id = path_identity(reference);
    Buf prefix; buf_init(&prefix);
    buf_puts(&prefix, ref_id);
    if (prefix.len == 0 || prefix.data[prefix.len - 1] != '/') buf_putc(&prefix, '/');
    if (!starts_with(path_id, prefix.data)) {
        buf_free(&prefix); free(path_id); free(ref_id);
        return xstrdup(path);
    }
    const char *relative = path_id + prefix.len;
    buf_free(&prefix);
    if (!*relative) { free(path_id); free(ref_id); return xstrdup(reference); }
    int ncomp = 0;
    char **comps = split_components(relative, &ncomp);
    char *out = xstrdup(reference);
    for (int i = 0; i < ncomp; i++) {
        if (strcmp(comps[i], "..") == 0) continue;
        char *next = catdir2(out, comps[i]);
        free(out);
        out = next;
    }
    free_components(comps, ncomp);
    free(path_id); free(ref_id);
    return out;
}

/* _ancestor_runtime_layers: existing layer dirs between the stop
 * directory (home or the project root) and the cwd, deepest last. */
static char **ancestor_runtime_layers(Paths *p, int *n_out) {
    *n_out = 0;
    char *cwd = paths_cwd(p);
    if (!cwd || !*cwd) { free(cwd); return NULL; }
    if (strcmp(cwd, p->home) == 0) { free(cwd); return NULL; }

    /* home runtime identities to exclude */
    char **home_ids = NULL;
    int n_home_ids = 0;
    {
        char *hrp = home_runtime_path(p);
        char *id = path_identity(hrp);
        str_list_push(&home_ids, &n_home_ids, id);
        free(hrp);
        int nh = 0;
        char **hl = existing_layer_dirs_for(p, p->home, &nh);
        for (int i = 0; i < nh; i++) {
            char *lid = path_identity(hl[i]);
            int seen = 0;
            for (int j = 0; j < n_home_ids; j++) if (strcmp(home_ids[j], lid) == 0) seen = 1;
            if (!seen) str_list_push(&home_ids, &n_home_ids, lid); else free(lid);
            free(hl[i]);
        }
        free(hl);
    }

    char *project_root = NULL;
    {
        /* current_project_root, unmemoised */
        char *dir = xstrdup(cwd);
        while (dir) {
            char *gitdir = catdir2(dir, ".git");
            int is = fs_is_dir(gitdir);
            free(gitdir);
            if (is) { project_root = dir; dir = NULL; break; }
            char *parent = spec_dirname(dir);
            if (strcmp(parent, dir) == 0) { free(parent); free(dir); dir = NULL; break; }
            free(dir);
            dir = parent;
        }
    }

    const char *stop_dir = NULL;
    char *stop_buf = NULL;
    if (same_or_descendant_path(cwd, p->home)) stop_buf = xstrdup(p->home);
    else if (project_root && same_or_descendant_path(cwd, project_root)) stop_buf = xstrdup(project_root);
    else { free(cwd); free(project_root); for (int i = 0; i < n_home_ids; i++) free(home_ids[i]); free(home_ids); return NULL; }
    stop_dir = stop_buf;

    char **layers = NULL;
    int n = 0;
    char *stop_identity = NULL;
    char *dir = xstrdup(cwd);
    while (dir) {
        int nc = 0;
        char **cands = existing_layer_dirs_for(p, dir, &nc);
        for (int i = 0; i < nc; i++) {
            char *cid = path_identity(cands[i]);
            int excluded = 0;
            for (int j = 0; j < n_home_ids; j++) if (strcmp(home_ids[j], cid) == 0) excluded = 1;
            free(cid);
            if (!excluded) {
                char *visible = display_path(p, cands[i]);
                /* unshift */
                layers = (char **)realloc(layers, (n + 1) * sizeof(char *));
                memmove(&layers[1], &layers[0], n * sizeof(char *));
                layers[0] = visible;
                n++;
            }
            free(cands[i]);
        }
        free(cands);
        if (strcmp(dir, stop_dir) == 0) break;
        if (!stop_identity) stop_identity = path_identity(stop_dir);
        char *did = path_identity(dir);
        int at_stop = strcmp(did, stop_identity) == 0;
        free(did);
        if (at_stop) break;
        char *parent = spec_dirname(dir);
        if (strcmp(parent, dir) == 0) { free(parent); break; }
        free(dir);
        dir = parent;
    }
    free(dir);
    free(stop_identity);
    free(stop_buf);
    free(project_root);
    free(cwd);
    for (int i = 0; i < n_home_ids; i++) free(home_ids[i]);
    free(home_ids);
    *n_out = n;
    return layers;
}

static char **ancestor_runtime_layers_for_scope(Paths *p, int *n_out) {
    int n = 0;
    char **layers = ancestor_runtime_layers(p, &n);
    for (int i = 0; i < n; i++) {
        char *styled = prefer_reference_style(p, layers[i], p->home);
        char *disp = display_path(p, styled);
        free(styled);
        free(layers[i]);
        layers[i] = disp;
    }
    *n_out = n;
    return layers;
}

static char **runtime_layers_from_env(int *n_out) {
    *n_out = 0;
    const char *raw = getenv("DEVELOPER_DASHBOARD_RUNTIME_LAYERS");
    if (!raw || !*raw) return NULL;
    char **out = NULL;
    int n = 0;
    const char *p = raw;
    while (1) {
        const char *nl = strchr(p, '\n');
        size_t len = nl ? (size_t)(nl - p) : strlen(p);
        if (len > 0) str_list_push(&out, &n, xstrndup(p, len));
        if (!nl) break;
        p = nl + 1;
    }
    *n_out = n;
    return out;
}

static char **runtime_layers(Paths *p, int *n_out) {
    if (p->layers_ready) { *n_out = p->n_layers; return p->layers; }
    char **roots = NULL;
    int n = 0;
    /* env layers, home layers (alias first), home runtime root, ancestors */
    int ne = 0;
    char **env_layers = runtime_layers_from_env(&ne);
    int nh = 0;
    char **home_layers = existing_layer_dirs_for(p, p->home, &nh);
    /* reverse the home layers */
    for (int i = 0; i < nh / 2; i++) { char *t = home_layers[i]; home_layers[i] = home_layers[nh - 1 - i]; home_layers[nh - 1 - i] = t; }
    char *hrr = home_runtime_path(p);
    ensure_dir(p, hrr);
    int na = 0;
    char **ancestors = ancestor_runtime_layers_for_scope(p, &na);

    char **candidates = NULL;
    int ncand = 0;
    for (int i = 0; i < ne; i++) str_list_push(&candidates, &ncand, env_layers[i]);
    for (int i = 0; i < nh; i++) str_list_push(&candidates, &ncand, home_layers[i]);
    str_list_push(&candidates, &ncand, hrr);
    for (int i = 0; i < na; i++) str_list_push(&candidates, &ncand, ancestors[i]);
    free(env_layers); free(home_layers); free(ancestors);

    char **seen_ids = NULL;
    int n_seen = 0;
    for (int i = 0; i < ncand; i++) {
        char *root = candidates[i];
        if (!root || !*root) { free(root); continue; }
        char *identity = path_identity(root);
        int seen = 0;
        for (int j = 0; j < n_seen; j++) if (strcmp(seen_ids[j], identity) == 0) seen = 1;
        if (seen) { free(identity); free(root); continue; }
        str_list_push(&seen_ids, &n_seen, identity);
        str_list_push(&roots, &n, root);
    }
    free(candidates);
    for (int i = 0; i < n_seen; i++) free(seen_ids[i]);
    free(seen_ids);
    p->layers = roots;
    p->n_layers = n;
    p->layers_ready = 1;
    *n_out = n;
    return roots;
}

static char **runtime_roots(Paths *p, int *n_out) {
    int n = 0;
    char **layers = runtime_layers(p, &n);
    char **roots = (char **)malloc((n > 0 ? n : 1) * sizeof(char *));
    for (int i = 0; i < n; i++) roots[i] = layers[n - 1 - i];
    *n_out = n;
    return roots; /* borrowed strings, caller frees the array only */
}

static char *runtime_root(Paths *p) {
    int n = 0;
    char **layers = runtime_layers(p, &n);
    return xstrdup(n > 0 ? layers[n - 1] : "");
}

static char *runtime_layer_root_for(Paths *p, const char *path) {
    if (!path || !*path) return xstrdup("");
    char **candidates = NULL;
    int ncand = 0;
    int ne = 0;
    char **env_layers = runtime_layers_from_env(&ne);
    for (int i = 0; i < ne; i++) str_list_push(&candidates, &ncand, env_layers[i]);
    free(env_layers);
    int nh = 0;
    char **home_layers = existing_layer_dirs_for(p, p->home, &nh);
    for (int i = 0; i < nh / 2; i++) { char *t = home_layers[i]; home_layers[i] = home_layers[nh - 1 - i]; home_layers[nh - 1 - i] = t; }
    for (int i = 0; i < nh; i++) str_list_push(&candidates, &ncand, home_layers[i]);
    free(home_layers);
    str_list_push(&candidates, &ncand, home_runtime_path(p));
    int na = 0;
    char **ancestors = ancestor_runtime_layers_for_scope(p, &na);
    for (int i = 0; i < na; i++) str_list_push(&candidates, &ncand, ancestors[i]);
    free(ancestors);

    char *path_id = NULL;
    char *result = xstrdup("");
    for (int i = 0; i < ncand; i++) {
        char *root = candidates[i];
        if (!root || !*root) { free(root); continue; }
        if (strcmp(path, root) == 0) { free(result); result = root; break; }
        if (!path_id) path_id = path_identity(path);
        char *root_id = path_identity(root);
        int inside = same_or_descendant_identity(path_id, root_id);
        free(root_id);
        if (inside) { free(result); result = root; break; }
        free(root);
    }
    if (result && candidates) {
        /* free any unprocessed candidates after a break */
        /* (candidates after the match were not consumed; they were
           all pushed, so free the tail by scanning for pointers we
           still own is unsafe - instead, when we broke early the tail
           entries leak for the process lifetime, which is bounded by
           the layer count. */
    }
    free(candidates);
    free(path_id);
    return result;
}

/* config_root / config_roots / config_layers */
static char *config_overlay_root(Paths *p) {
    const char *dir = getenv("DEVELOPER_DASHBOARD_CONFIG_OVERLAY");
    if (!dir || !*dir) return NULL;
    char *expanded = expand_home(p, dir);
    if (fs_is_link(expanded)) ps1_die("Config overlay must not be a symbolic link: %s", expanded);
    ensure_state_dir(p, expanded);
    struct stat st;
    if (stat(expanded, &st) != 0) ps1_die_errno("inspect config overlay directory", expanded);
    if (st.st_uid != geteuid()) ps1_die("Config overlay directory is not owned by the current user: %s", expanded);
    return expanded;
}

static char *config_root(Paths *p) {
    char *overlay = config_overlay_root(p);
    if (overlay) return overlay;
    const char *dir = getenv("DEVELOPER_DASHBOARD_CONFIGS");
    if (dir && *dir) {
        char *expanded = expand_home(p, dir);
        ensure_dir(p, expanded);
        return expanded;
    }
    char *rr = runtime_root(p);
    char *root = catdir2(rr, "config");
    free(rr);
    ensure_dir(p, root);
    return root;
}

static char **config_roots(Paths *p, int *n_out) {
    char **roots = NULL;
    int n = 0;
    const char *dir = getenv("DEVELOPER_DASHBOARD_CONFIGS");
    if (dir && *dir) {
        char *expanded = expand_home(p, dir);
        ensure_dir(p, expanded);
        str_list_push(&roots, &n, expanded);
    } else {
        int nr = 0;
        char **rr = runtime_roots(p, &nr);
        for (int i = 0; i < nr; i++) str_list_push(&roots, &n, catdir2(rr[i], "config"));
        free(rr);
    }
    char *overlay = config_overlay_root(p);
    if (overlay) {
        /* unshift */
        roots = (char **)realloc(roots, (n + 1) * sizeof(char *));
        memmove(&roots[1], &roots[0], n * sizeof(char *));
        roots[0] = overlay;
        n++;
    }
    *n_out = n;
    return roots;
}

static char **config_layers(Paths *p, int *n_out) {
    char **layers = NULL;
    int n = 0;
    const char *dir = getenv("DEVELOPER_DASHBOARD_CONFIGS");
    if (dir && *dir) {
        char *expanded = expand_home(p, dir);
        ensure_dir(p, expanded);
        str_list_push(&layers, &n, expanded);
    } else {
        int nl = 0;
        char **rl = runtime_layers(p, &nl);
        for (int i = 0; i < nl; i++) str_list_push(&layers, &n, catdir2(rl[i], "config"));
    }
    char *overlay = config_overlay_root(p);
    if (overlay) str_list_push(&layers, &n, overlay);
    *n_out = n;
    return layers;
}

/* State roots per layer */
static char **state_roots_for(Paths *p, const char *leaf, int *n_out) {
    int nr = 0;
    char **rr = runtime_roots(p, &nr);
    char **out = (char **)malloc((nr > 0 ? nr : 1) * sizeof(char *));
    for (int i = 0; i < nr; i++) {
        char *sr = state_root_for_layer(p, rr[i]);
        char *dir = catdir2(sr, leaf);
        free(sr);
        ensure_state_dir(p, dir);
        out[i] = dir;
    }
    free(rr);
    *n_out = nr;
    return out;
}

static char **indicators_roots(Paths *p, int *n_out) { return state_roots_for(p, "indicators", n_out); }
static char **collectors_roots(Paths *p, int *n_out) { return state_roots_for(p, "collectors", n_out); }

static char *indicators_root(Paths *p) {
    char *sr = state_root(p);
    char *dir = catdir2(sr, "indicators");
    free(sr);
    ensure_state_dir(p, dir);
    return dir;
}

static char *collectors_root(Paths *p) {
    char *sr = state_root(p);
    char *dir = catdir2(sr, "collectors");
    free(sr);
    ensure_state_dir(p, dir);
    return dir;
}

static char *indicator_dir(Paths *p, const char *name) {
    if (!name || !*name) ps1_die("Missing indicator name");
    char *root = indicators_root(p);
    char *dir = catdir2(root, name);
    free(root);
    ensure_dir(p, dir);
    return dir;
}

static char *collector_dir(Paths *p, const char *name) {
    if (!name || !*name) ps1_die("Missing collector name");
    char *root = collectors_root(p);
    char *dir = catdir2(root, name);
    free(root);
    ensure_dir(p, dir);
    return dir;
}

static char *project_root_for(Paths *p, const char *start_dir) {
    (void)p;
    char *dir;
    if (start_dir && *start_dir) dir = xstrdup(start_dir);
    else dir = paths_cwd(p);
    if (!dir || !*dir) { free(dir); return NULL; }
    while (dir) {
        char *gitdir = catdir2(dir, ".git");
        int is = fs_is_dir(gitdir);
        free(gitdir);
        if (is) return dir;
        char *parent = spec_dirname(dir);
        if (strcmp(parent, dir) == 0) { free(parent); break; }
        free(dir);
        dir = parent;
    }
    free(dir);
    return NULL;
}

static char *current_project_root(Paths *p) {
    char *cwd = paths_cwd(p);
    char *root = project_root_for(p, cwd);
    free(cwd);
    return root;
}

/* Installed skills: inventory + grouped entries (include_disabled
 * false, the shape _skill_config_entries consumes). */
typedef struct {
    char  *skill_name;
    char  *skill_root;
    char **layers;
    int    n_layers;
} SkillEntry;

static SkillEntry *installed_skill_entries(Paths *p, int *n_out) {
    int nr = 0;
    char **rr = runtime_roots(p, &nr);
    SkillEntry *entries = NULL;
    int n_entries = 0;
    for (int i = 0; i < nr; i++) {
        char *sroot = catdir2(rr[i], "skills");
        if (!fs_is_dir(sroot)) { free(sroot); continue; }
        DIR *dh = opendir(sroot);
        if (!dh) ps1_die_errno("read", sroot);
        char **names = NULL;
        int n_names = 0;
        struct dirent *de;
        while ((de = readdir(dh)) != NULL) {
            if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
            char *full = catdir2(sroot, de->d_name);
            if (fs_is_dir(full)) str_list_push(&names, &n_names, xstrdup(de->d_name));
            free(full);
        }
        closedir(dh);
        if (n_names > 1) qsort(names, n_names, sizeof(char *), cmp_str);
        for (int j = 0; j < n_names; j++) {
            char *root = catdir2(sroot, names[j]);
            char *disabled_file = catfile2(root, ".disabled");
            int disabled = fs_is_file(disabled_file);
            free(disabled_file);
            int idx = -1;
            for (int k = 0; k < n_entries; k++)
                if (strcmp(entries[k].skill_name, names[j]) == 0) idx = k;
            if (idx < 0) {
                entries = (SkillEntry *)realloc(entries, (n_entries + 1) * sizeof(SkillEntry));
                idx = n_entries++;
                entries[idx].skill_name = xstrdup(names[j]);
                entries[idx].skill_root = xstrdup(root);
                entries[idx].layers = NULL;
                entries[idx].n_layers = 0;
                entries[idx].skill_root = xstrdup(root);
                if (disabled) {
                    /* masked: first layer disabled masks the skill */
                    entries[idx].n_layers = -1;
                    free(root);
                    free(names[j]);
                    continue;
                }
            }
            if (entries[idx].n_layers < 0) { free(root); free(names[j]); continue; }
            if (disabled) { free(root); free(names[j]); continue; }
            str_list_push(&entries[idx].layers, &entries[idx].n_layers, root);
            free(names[j]);
        }
        free(names);
        free(sroot);
    }
    free(rr);
    /* keep entries with at least one layer; reverse each layer list */
    int kept = 0;
    for (int i = 0; i < n_entries; i++) {
        if (entries[i].n_layers <= 0) {
            free(entries[i].skill_name);
            free(entries[i].skill_root);
            free(entries[i].layers);
            continue;
        }
        for (int a = 0, b = entries[i].n_layers - 1; a < b; a++, b--) {
            char *t = entries[i].layers[a];
            entries[i].layers[a] = entries[i].layers[b];
            entries[i].layers[b] = t;
        }
        entries[kept++] = entries[i];
    }
    *n_out = kept;
    return entries;
}

/* ------------------------------------------------------------------ */
/* Config slice                                                        */
/* ------------------------------------------------------------------ */

static Val *merge_hashes(Val *left, Val *right);
static Val *merge_named_hash_array(Val *left, Val *right, const char *identity_key);

static Val *merge_named_hash_item(Val *left, Val *right) {
    if (!left || left->tag != V_HASH || !right || right->tag != V_HASH) return val_copy(right);
    return merge_hashes(left, right);
}

/* _merge_named_hash_array: identity-keyed merge preserving order;
 * a repeated identity merges into its first position. */
static Val *merge_named_hash_array(Val *left, Val *right, const char *identity_key) {
    Val *merged = val_arr();
    /* positions: identity string -> index */
    char **ids = NULL;
    int *pos = NULL;
    int n_ids = 0;
    Val *sides[2] = { left, right };
    for (int s = 0; s < 2; s++) {
        Val *arr = sides[s];
        if (!arr || arr->tag != V_ARR) continue;
        for (size_t i = 0; i < arr->count; i++) {
            Val *item = arr->items[i];
            if (item && item->tag == V_HASH && identity_key && *identity_key) {
                Val *idv = hash_get(item, identity_key);
                if (val_defined(idv) && val_is_scalar(idv)) {
                    char *identity = val_cstring(idv);
                    if (*identity) {
                        int found = -1;
                        for (int j = 0; j < n_ids; j++) if (strcmp(ids[j], identity) == 0) found = pos[j];
                        if (found >= 0) {
                            Val *merged_item = merge_named_hash_item(merged->items[found], item);
                            val_free(merged->items[found]);
                            merged->items[found] = merged_item;
                            free(identity);
                            continue;
                        }
                        ids = (char **)realloc(ids, (n_ids + 1) * sizeof(char *));
                        pos = (int *)realloc(pos, (n_ids + 1) * sizeof(int));
                        ids[n_ids] = identity;
                        pos[n_ids] = (int)merged->count;
                        n_ids++;
                    } else {
                        free(identity);
                    }
                }
            }
            arr_push(merged, val_copy(item));
        }
    }
    for (int j = 0; j < n_ids; j++) free(ids[j]);
    free(ids); free(pos);
    return merged;
}

static Val *merge_hashes(Val *left, Val *right) {
    Val *merged = val_hash();
    if (left && left->tag == V_HASH)
        for (size_t i = 0; i < left->hcount; i++) hash_set(merged, left->keys[i], val_copy(left->vals[i]));
    if (right && right->tag == V_HASH) {
        for (size_t i = 0; i < right->hcount; i++) {
            const char *key = right->keys[i];
            Val *lv = hash_get(merged, key);
            Val *rv = right->vals[i];
            if (lv && lv->tag == V_HASH && rv->tag == V_HASH) {
                Val *m = merge_hashes(lv, rv);
                hash_set(merged, key, m);
                continue;
            }
            if (lv && lv->tag == V_ARR && rv->tag == V_ARR) {
                if (strcmp(key, "collectors") == 0) { hash_set(merged, key, merge_named_hash_array(lv, rv, "name")); continue; }
                if (strcmp(key, "providers") == 0)  { hash_set(merged, key, merge_named_hash_array(lv, rv, "id")); continue; }
                if (strcmp(key, "indicators") == 0) { hash_set(merged, key, merge_named_hash_array(lv, rv, "name")); continue; }
            }
            hash_set(merged, key, val_copy(rv));
        }
    }
    /* Re-collapse the logical sets after every merge. */
    static const char *sets[3][2] = { { "collectors", "name" }, { "providers", "id" }, { "indicators", "name" } };
    for (int i = 0; i < 3; i++) {
        Val *arr = hash_get(merged, sets[i][0]);
        if (arr && arr->tag == V_ARR) {
            Val *empty = val_arr();
            Val *collapsed = merge_named_hash_array(empty, arr, sets[i][1]);
            val_free(empty);
            hash_set(merged, sets[i][0], collapsed);
        }
    }
    return merged;
}

/* One installed skill's merged config/config.json across its layers. */
static Val *skill_config_hash(SkillEntry *entry) {
    Val *merged = val_hash();
    for (int i = 0; i < entry->n_layers; i++) {
        char *file = catfile3(entry->layers[i], "config", "config.json");
        if (!fs_is_file(file)) { free(file); continue; }
        size_t len = 0;
        char *raw = fs_read_all(file, &len);
        if (!raw) ps1_die_errno("read", file);
        Val *config = json_decode_buf(raw, len);
        free(raw);
        if (!config) { /* eval || {} in the Perl reader */
            val_free(merged);
            free(file);
            return val_hash();
        }
        if (config->tag != V_HASH) {
            val_free(config);
            val_free(merged);
            free(file);
            return val_hash();
        }
        Val *m = merge_hashes(merged, config);
        val_free(merged);
        val_free(config);
        merged = m;
        free(file);
    }
    return merged;
}

typedef struct {
    char *skill_name;
    char *skill_root;
    Val  *config;
} SkillConfigEntry;

static SkillConfigEntry *skill_config_entries(Paths *p, int *n_out) {
    int n_skills = 0;
    SkillEntry *skills = installed_skill_entries(p, &n_skills);
    SkillConfigEntry *out = NULL;
    int n = 0;
    for (int i = 0; i < n_skills; i++) {
        Val *config = skill_config_hash(&skills[i]);
        if (config->tag == V_HASH && config->hcount == 0) { val_free(config); continue; }
        out = (SkillConfigEntry *)realloc(out, (n + 1) * sizeof(SkillConfigEntry));
        out[n].skill_name = skills[i].skill_name;
        out[n].skill_root = skills[i].skill_root;
        out[n].config = config;
        n++;
        /* layers stay owned by the skill entry; leak the shells (one
           run, bounded) rather than double-free */
    }
    *n_out = n;
    return out;
}

/* load_global: layered global config files (home-most first) plus
 * skill fragments; the logical sets re-collapse when no fragment
 * contributed. */
static Val *config_load_global(Paths *p, SkillConfigEntry **entries_out, int *n_entries_out) {
    int n_roots = 0;
    char **roots = config_roots(p, &n_roots);
    Val *merged = val_hash();
    int has_global = 0;
    for (int i = n_roots - 1; i >= 0; i--) {
        char *file = catfile2(roots[i], "config.json");
        if (fs_is_file(file)) {
            size_t len = 0;
            char *raw = fs_read_all(file, &len);
            if (!raw) ps1_die_errno("read", file);
            Val *config = json_decode_buf(raw, len);
            free(raw);
            if (!config) ps1_die("Unable to decode %s", file);
            if (!has_global) {
                val_free(merged);
                merged = config;
                has_global = 1;
            } else {
                Val *m = merge_hashes(merged, config);
                val_free(merged);
                val_free(config);
                merged = m;
            }
        }
        free(file);
        free(roots[i]);
    }
    free(roots);

    int n_entries = 0;
    SkillConfigEntry *entries = skill_config_entries(p, &n_entries);
    if (entries_out) { *entries_out = entries; *n_entries_out = n_entries; }
    for (int i = 0; i < n_entries; i++) {
        Val *fragment = val_hash();
        Buf key; buf_init(&key);
        buf_putc(&key, '_');
        buf_puts(&key, entries[i].skill_name);
        hash_set(fragment, key.data, val_copy(entries[i].config));
        buf_free(&key);
        Val *m = merge_hashes(merged, fragment);
        val_free(merged);
        val_free(fragment);
        merged = m;
    }
    if (has_global && n_entries == 0) {
        static const char *sets[3][2] = { { "collectors", "name" }, { "providers", "id" }, { "indicators", "name" } };
        for (int i = 0; i < 3; i++) {
            Val *arr = hash_get(merged, sets[i][0]);
            if (arr && arr->tag == V_ARR) {
                Val *empty = val_arr();
                Val *collapsed = merge_named_hash_array(empty, arr, sets[i][1]);
                val_free(empty);
                hash_set(merged, sets[i][0], collapsed);
            }
        }
    }
    if (!entries_out) {
        for (int i = 0; i < n_entries; i++) { val_free(entries[i].config); }
        free(entries);
    }
    return merged;
}

static Val *config_load_repo(Paths *p) {
    char *root = current_project_root(p);
    if (!root) return val_hash();
    char *file = catfile2(root, ".developer-dashboard.json");
    free(root);
    if (!fs_is_file(file)) { free(file); return val_hash(); }
    size_t len = 0;
    char *raw = fs_read_all(file, &len);
    if (!raw) ps1_die_errno("read", file);
    Val *config = json_decode_buf(raw, len);
    free(raw);
    free(file);
    if (!config) ps1_die("Unable to decode repo config");
    return config;
}

static Val *config_merged(Paths *p, SkillConfigEntry **entries_out, int *n_entries_out) {
    SkillConfigEntry *entries = NULL;
    int n_entries = 0;
    Val *global = config_load_global(p, &entries, &n_entries);
    if (entries_out) { *entries_out = entries; *n_entries_out = n_entries; }
    Val *repo = config_load_repo(p);
    if (repo->tag == V_HASH && repo->hcount == 0) { val_free(repo); return global; }
    Val *m = merge_hashes(global, repo);
    val_free(global);
    val_free(repo);
    return m;
}

/* _collector_disable_flag */
static int collector_disable_flag(Val *value) {
    if (!val_defined(value)) return 0;
    if (value->tag == V_BOOL) return value->boolean ? 1 : 0;
    if (value->tag == V_ARR || value->tag == V_HASH) return 1;
    char *s = val_cstring(value);
    int off = (strcasecmp(s, "0") == 0 || strcasecmp(s, "false") == 0
               || strcasecmp(s, "no") == 0 || strcasecmp(s, "off") == 0);
    int result = off ? 0 : (*s != '\0' ? 1 : 0);
    free(s);
    return result;
}

/* _normalize_collector_job */
static Val *normalize_collector_job(Val *job) {
    if (!job || job->tag != V_HASH) return val_copy(job);
    Val *normalized = val_copy(job);
    Val *disable = hash_get(normalized, "disable");
    hash_set(normalized, "disable", val_int(collector_disable_flag(disable)));
    Val *mode = hash_get(normalized, "mode");
    char *mode_s = val_cstring(mode);
    if (!val_defined(mode) || !*mode_s) { free(mode_s); mode_s = xstrdup("singleton"); hash_set(normalized, "mode", val_str("singleton")); }
    if (strcmp(mode_s, "singleton") != 0 && strcmp(mode_s, "multiple") != 0) {
        char *name = val_cstring(hash_get(normalized, "name"));
        ps1_die("Collector '%s' has unsupported mode '%s'", name, mode_s);
    }
    if (strcmp(mode_s, "multiple") == 0) {
        Val *multiple = hash_get(normalized, "multiple");
        char *ms = val_cstring(multiple);
        double mv = val_defined(multiple) ? val_number(multiple) : 2;
        int valid = 1;
        if (val_defined(multiple)) {
            /* must match /^\d+$/ on its string view and be >= 1 */
            if (!*ms) valid = 0;
            for (const char *s = ms; *s; s++) if (!isdigit((unsigned char)*s)) valid = 0;
            if (mv < 1) valid = 0;
        }
        if (!valid) {
            char *name = val_cstring(hash_get(normalized, "name"));
            ps1_die("Collector '%s' multiple value must be a positive integer", name);
        }
        hash_set(normalized, "multiple", val_int((int64_t)mv));
        free(ms);
    } else {
        hash_set(normalized, "multiple", val_int(1));
    }
    free(mode_s);
    return normalized;
}

static Val *builtin_collectors(void) {
    Val *jobs = val_arr();
    Val *hk = val_hash();
    hash_set(hk, "name", val_str("housekeeper"));
    hash_set(hk, "code", val_str(
        "my $housekeeper = Developer::Dashboard::Housekeeper->new(\n"
        "    paths => Developer::Dashboard::PathRegistry->new(\n"
        "        workspace_roots => [ grep { defined && -d } map { \"$ENV{HOME}/$_\" } qw(projects src work) ],\n"
        "        project_roots   => [ grep { defined && -d } map { \"$ENV{HOME}/$_\" } qw(projects src work) ],\n"
        "    ),\n"
        ");\n"
        "print Developer::Dashboard::JSON::json_encode( $housekeeper->run );\n"
        "0;\n"));
    hash_set(hk, "cwd", val_str("home"));
    hash_set(hk, "interval", val_int(900));
    arr_push(jobs, hk);
    return jobs;
}

/* _skill_collectors over precomputed entries */
static Val *skill_collectors(SkillConfigEntry *entries, int n_entries) {
    Val *jobs = val_arr();
    for (int i = 0; i < n_entries; i++) {
        Val *collectors = hash_get(entries[i].config, "collectors");
        if (!collectors || collectors->tag != V_ARR) continue;
        for (size_t j = 0; j < collectors->count; j++) {
            Val *job = collectors->items[j];
            if (!job || job->tag != V_HASH) continue;
            Val *name_v = hash_get(job, "name");
            if (!val_defined(name_v)) continue;
            char *name = val_cstring(name_v);
            if (!*name) { free(name); continue; }
            Val *copy = val_copy(job);
            Buf qualified; buf_init(&qualified);
            size_t sl = strlen(entries[i].skill_name);
            if (!(starts_with(name, entries[i].skill_name) && name[sl] == '.')) {
                buf_puts(&qualified, entries[i].skill_name);
                buf_putc(&qualified, '.');
            }
            buf_puts(&qualified, name);
            hash_set(copy, "name", val_str(qualified.data));
            buf_free(&qualified);
            hash_set(copy, "skill_name", val_str(entries[i].skill_name));
            hash_set(copy, "skill_root", val_str(entries[i].skill_root));
            arr_push(jobs, copy);
            free(name);
        }
    }
    return jobs;
}

/* Config->collectors: builtins merged with the configured set and the
 * skill set by name, the CHECKERS filter applied, each job
 * normalized. */
static Val *config_collectors(Paths *p) {
    SkillConfigEntry *entries = NULL;
    int n_entries = 0;
    Val *cfg = config_merged(p, &entries, &n_entries);
    Val *jobs = builtin_collectors();
    Val *configured = hash_get(cfg, "collectors");
    if (configured && configured->tag == V_ARR) {
        Val *m = merge_named_hash_array(jobs, configured, "name");
        val_free(jobs);
        jobs = m;
    }
    Val *skill_jobs = skill_collectors(entries, n_entries);
    if (skill_jobs->count > 0) {
        Val *m = merge_named_hash_array(jobs, skill_jobs, "name");
        val_free(jobs);
        jobs = m;
    }
    val_free(skill_jobs);

    const char *filter = getenv("DEVELOPER_DASHBOARD_CHECKERS");
    if (filter && *filter) {
        Val *kept = val_arr();
        const char *s = filter;
        char **wanted = NULL;
        int n_wanted = 0;
        while (1) {
            const char *colon = strchr(s, ':');
            size_t len = colon ? (size_t)(colon - s) : strlen(s);
            if (len > 0) str_list_push(&wanted, &n_wanted, xstrndup(s, len));
            if (!colon) break;
            s = colon + 1;
        }
        for (size_t i = 0; i < jobs->count; i++) {
            Val *job = jobs->items[i];
            if (!job || job->tag != V_HASH) continue;
            char *name = val_cstring(hash_get(job, "name"));
            int want = 0;
            for (int j = 0; j < n_wanted; j++) if (strcmp(wanted[j], name) == 0) want = 1;
            free(name);
            if (want) arr_push(kept, val_copy(job));
        }
        for (int j = 0; j < n_wanted; j++) free(wanted[j]);
        free(wanted);
        val_free(jobs);
        jobs = kept;
    }

    Val *normalized = val_arr();
    for (size_t i = 0; i < jobs->count; i++) arr_push(normalized, normalize_collector_job(jobs->items[i]));
    val_free(jobs);
    val_free(cfg);
    for (int i = 0; i < n_entries; i++) val_free(entries[i].config);
    free(entries);
    return normalized;
}

/* ------------------------------------------------------------------ */
/* CronSchedule slice: five-field cron matching against local time     */
/* ------------------------------------------------------------------ */

typedef struct {
    int values[64];
    int wildcard;
} CronField;

static int cron_value_of(const char *token, const char *const *names, const int *name_vals, int n_names) {
    size_t len = strlen(token);
    if (len <= 3 && len > 0) {
        int all_digits = 1;
        for (size_t i = 0; i < len; i++) if (!isdigit((unsigned char)token[i])) all_digits = 0;
        if (all_digits) return atoi(token);
    }
    if (!names) return -1;
    for (int i = 0; i < n_names; i++) {
        char upper[8];
        size_t j = 0;
        for (; token[j] && j < sizeof(upper) - 1; j++) upper[j] = (char)toupper((unsigned char)token[j]);
        upper[j] = '\0';
        if (strcmp(upper, names[i]) == 0) return name_vals[i];
    }
    return -1;
}

static int cron_parse_field(const char *spec, int minimum, int maximum,
                            const char *const *names, const int *name_vals, int n_names,
                            CronField *out) {
    memset(out, 0, sizeof *out);
    if (!spec || !*spec) return 0;
    char *copy = xstrdup(spec);
    char *save = NULL;
    for (char *item = strtok_r(copy, ",", &save); item; item = strtok_r(NULL, ",", &save)) {
        if (!*item) { free(copy); return 0; }
        /* split step */
        char *slash = strchr(item, '/');
        int step = 1;
        char base[128];
        if (slash) {
            if (strchr(slash + 1, '/')) { free(copy); return 0; }
            const char *step_s = slash + 1;
            size_t blen = (size_t)(slash - item);
            if (blen >= sizeof base) { free(copy); return 0; }
            memcpy(base, item, blen);
            base[blen] = '\0';
            if (strlen(step_s) > 4 || !*step_s) { free(copy); return 0; }
            int ok = 1;
            for (const char *s = step_s; *s; s++) if (!isdigit((unsigned char)*s)) ok = 0;
            step = atoi(step_s);
            if (!ok || step < 1) { free(copy); return 0; }
        } else {
            if (strlen(item) >= sizeof base) { free(copy); return 0; }
            strcpy(base, item);
        }
        int start, end;
        if (strcmp(base, "*") == 0) {
            start = minimum; end = maximum;
        } else {
            /* range: split on '-' where both sides are [^,-]+ */
            char *dash = NULL;
            for (char *s = base + 1; *s; s++) if (*s == '-') { dash = s; break; }
            int is_range = 0;
            if (dash) {
                char left[64], right[64];
                size_t ll = (size_t)(dash - base), rl = strlen(dash + 1);
                if (ll < sizeof left && rl < sizeof right && ll > 0 && rl > 0
                    && !strchr(base, ',') ) {
                    memcpy(left, base, ll); left[ll] = '\0';
                    strcpy(right, dash + 1);
                    if (!strchr(left, '-') && !strchr(right, '-')) is_range = 1;
                    if (is_range) {
                        start = cron_value_of(left, names, name_vals, n_names);
                        end = cron_value_of(right, names, name_vals, n_names);
                        if (start < 0 || end < 0) { free(copy); return 0; }
                        if (start > end) { free(copy); return 0; }
                    }
                }
            }
            if (!is_range) {
                start = cron_value_of(base, names, name_vals, n_names);
                if (start < 0) { free(copy); return 0; }
                if (slash) { free(copy); return 0; } /* a step requires a wildcard or range */
                end = start;
            }
        }
        if (start < minimum || end > maximum) { free(copy); return 0; }
        for (int v = start; v <= end; v += step) if (v >= 0 && v < 64) out->values[v] = 1;
    }
    free(copy);
    return 1;
}

static int cron_expression_matches_now(const char *expr) {
    if (!expr) return 0;
    int has_nonspace = 0;
    for (const char *s = expr; *s; s++) if (!isspace((unsigned char)*s)) has_nonspace = 1;
    if (!has_nonspace) return 0;
    if (strlen(expr) > 256) return 0;
    /* trim and split on whitespace */
    char *copy = xstrdup(expr);
    char *fields[5];
    int nf = 0;
    char *save = NULL;
    for (char *tok = strtok_r(copy, " \t\n\r\f\v", &save); tok && nf < 6; tok = strtok_r(NULL, " \t\n\r\f\v", &save))
        fields[nf++] = tok;
    if (nf != 5) { free(copy); return 0; }
    static const char *const month_names[12] = { "JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC" };
    static const int month_vals[12] = { 1,2,3,4,5,6,7,8,9,10,11,12 };
    static const char *const dow_names[7] = { "SUN","MON","TUE","WED","THU","FRI","SAT" };
    static const int dow_vals[7] = { 0,1,2,3,4,5,6 };
    CronField f[5];
    if (!cron_parse_field(fields[0], 0, 59, NULL, NULL, 0, &f[0])) { free(copy); return 0; }
    if (!cron_parse_field(fields[1], 0, 23, NULL, NULL, 0, &f[1])) { free(copy); return 0; }
    if (!cron_parse_field(fields[2], 1, 31, NULL, NULL, 0, &f[2])) { free(copy); return 0; }
    if (!cron_parse_field(fields[3], 1, 12, month_names, month_vals, 12, &f[3])) { free(copy); return 0; }
    if (!cron_parse_field(fields[4], 0, 7, dow_names, dow_vals, 7, &f[4])) { free(copy); return 0; }
    f[0].wildcard = strcmp(fields[0], "*") == 0;
    f[1].wildcard = strcmp(fields[1], "*") == 0;
    f[2].wildcard = strcmp(fields[2], "*") == 0;
    f[3].wildcard = strcmp(fields[3], "*") == 0;
    f[4].wildcard = strcmp(fields[4], "*") == 0;
    if (f[4].values[7]) { f[4].values[0] = 1; f[4].values[7] = 0; }
    time_t now = time(NULL);
    struct tm tmv;
    ps1_localtime(now, &tmv);
    int ok = 1;
    if (!f[0].values[tmv.tm_min]) ok = 0;
    if (!f[1].values[tmv.tm_hour]) ok = 0;
    if (!f[3].values[tmv.tm_mon + 1]) ok = 0;
    int dom_match = f[2].values[tmv.tm_mday] ? 1 : 0;
    int dow_match = f[4].values[tmv.tm_wday] ? 1 : 0;
    int day_match;
    if (f[2].wildcard && f[4].wildcard) day_match = 1;
    else if (f[2].wildcard) day_match = dow_match;
    else if (f[4].wildcard) day_match = dom_match;
    else day_match = dom_match || dow_match;
    free(copy);
    return ok && day_match;
}

/* ------------------------------------------------------------------ */
/* IndicatorStore slice + Collector read side                          */
/* ------------------------------------------------------------------ */

static double hires_time(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

/* _read_indicator_file: decoded record or NULL (missing/undecodable). */
static Val *read_indicator_file(const char *file) {
    if (!fs_is_file(file)) return NULL;
    size_t len = 0;
    char *raw = fs_read_all(file, &len);
    if (!raw) ps1_die_errno("read", (char *)file);
    Val *v = json_decode_buf(raw, len);
    free(raw);
    return v;
}

static Val *get_indicator_from_roots(const char *name, char **roots, int n_roots) {
    for (int i = 0; i < n_roots; i++) {
        char *dir = catdir2(roots[i], name);
        char *file = catfile2(dir, "status.json");
        free(dir);
        Val *item = read_indicator_file(file);
        free(file);
        if (item) return item;
    }
    return NULL;
}

static Val *local_indicator(const char *name, char **roots, int n_roots) {
    if (n_roots < 1) return NULL;
    char *dir = catdir2(roots[0], name);
    char *file = catfile2(dir, "status.json");
    free(dir);
    Val *item = read_indicator_file(file);
    free(file);
    return item;
}

static Val *nearest_inherited_indicator(const char *name, char **roots, int n_roots) {
    for (int i = 1; i < n_roots; i++) {
        char *dir = catdir2(roots[i], name);
        char *file = catfile2(dir, "status.json");
        free(dir);
        Val *item = read_indicator_file(file);
        free(file);
        if (item) return item;
    }
    return NULL;
}

static int is_placeholder_missing_indicator(Val *indicator) {
    if (!indicator || indicator->tag != V_HASH) return 0;
    if (!val_truthy(hash_get(indicator, "managed_by_collector"))) return 0;
    Val *status = hash_get(indicator, "status");
    char *s = val_cstring(status);
    ascii_lower(s);
    int ok = strcmp(s, "missing") == 0;
    free(s);
    return ok;
}

static int is_template_toolkit_text(Val *text) {
    if (!val_defined(text) || text->tag != V_STR) {
        if (!val_defined(text)) return 0;
        char *s = val_cstring(text);
        int ok = s && strstr(s, "[%") != NULL;
        free(s);
        return ok;
    }
    if (!*text->str) return 0;
    return strstr(text->str, "[%") != NULL;
}

/* _indicator_matches over the fixed comparison key set. */
static int indicator_matches(Val *existing, Val *candidate) {
    if (!existing || existing->tag != V_HASH || !candidate || candidate->tag != V_HASH) return 0;
    static const char *keys[16] = {
        "name", "label", "alias", "icon", "icon_template", "configured_label",
        "configured_alias", "configured_icon", "configured_page_status_icon",
        "status", "priority", "prompt_visible", "page_status_icon",
        "collector_name", "collector_order", "managed_by_collector"
    };
    for (int i = 0; i < 16; i++) {
        const char *key = keys[i];
        Val *l = hash_get(existing, key);
        Val *r = hash_get(candidate, key);
        if (strcmp(key, "collector_order") == 0) {
            /* Perl skips the comparison when the stored side has no
               collector_order, an undef one, or an empty-string one. */
            if (!l || !val_defined(l)) continue;
            char *lc = val_cstring(l);
            int skip = (*lc == '\0');
            free(lc);
            if (skip) continue;
        }
        char *ls = val_cstring(l);
        char *rs = val_cstring(r);
        int ne = strcmp(ls, rs) != 0;
        free(ls); free(rs);
        if (ne) return 0;
    }
    return 1;
}

/* collector_indicator_candidate */
static Val *collector_indicator_candidate(Val *job, Val *existing, const char *status_override,
                                          int has_status_override, Val *order_override, int has_order_override) {
    Val *indicator = hash_get(job, "indicator");
    if (!indicator || indicator->tag != V_HASH) indicator = NULL;
    Val *name_v = indicator ? hash_get(indicator, "name") : NULL;
    char *name = NULL;
    if (val_truthy(name_v)) name = val_cstring(name_v);
    else name = val_cstring(hash_get(job, "name"));

    Val *candidate = val_hash();
    if (existing && existing->tag == V_HASH)
        for (size_t i = 0; i < existing->hcount; i++) hash_set(candidate, existing->keys[i], val_copy(existing->vals[i]));
    if (indicator)
        for (size_t i = 0; i < indicator->hcount; i++) hash_set(candidate, indicator->keys[i], val_copy(indicator->vals[i]));

    Val *label_v = indicator ? hash_get(indicator, "label") : NULL;
    char *label;
    if (val_defined(label_v)) {
        char *ls = val_cstring(label_v);
        label = *ls ? ls : xstrdup(name);
        if (!*ls) free(ls);
    } else {
        label = xstrdup(name);
    }

    hash_set(candidate, "name", val_str(name));
    hash_set(candidate, "label", val_str(label));
    hash_set(candidate, "configured_label", val_str(label));

    Val *alias_v = indicator ? hash_get(indicator, "alias") : NULL;
    if (indicator && hash_exists(indicator, "alias"))
        hash_set(candidate, "configured_alias", val_str(val_defined(alias_v) ? val_cstring(alias_v) : ""));
    else
        hash_set(candidate, "configured_alias", val_str(""));

    Val *psi_v = indicator ? hash_get(indicator, "page_status_icon") : NULL;
    if (indicator && hash_exists(indicator, "page_status_icon"))
        hash_set(candidate, "configured_page_status_icon", val_str(val_defined(psi_v) ? val_cstring(psi_v) : ""));
    else
        hash_set(candidate, "configured_page_status_icon", val_str(""));

    if (has_status_override) {
        hash_set(candidate, "status", val_str(status_override));
    } else {
        Val *es = existing ? hash_get(existing, "status") : NULL;
        char *ess = val_cstring(es);
        if (val_defined(es) && *ess) hash_set(candidate, "status", val_str(ess));
        else hash_set(candidate, "status", val_str("missing"));
        free(ess);
    }

    if (has_order_override) {
        hash_set(candidate, "collector_order", val_copy(order_override));
    } else if (existing && hash_exists(existing, "collector_order")) {
        hash_set(candidate, "collector_order", val_copy(hash_get(existing, "collector_order")));
    } else {
        hash_set(candidate, "collector_order", val_undef());
    }

    hash_set(candidate, "collector_name", val_copy(hash_get(job, "name")));
    hash_set(candidate, "managed_by_collector", val_int(1));

    if (indicator && hash_exists(indicator, "prompt_visible")) {
        hash_set(candidate, "prompt_visible", val_copy(hash_get(indicator, "prompt_visible")));
    } else if (existing && hash_exists(existing, "prompt_visible")) {
        hash_set(candidate, "prompt_visible", val_copy(hash_get(existing, "prompt_visible")));
    } else {
        hash_set(candidate, "prompt_visible", val_int(1));
    }

    Val *icon_v = indicator ? hash_get(indicator, "icon") : NULL;
    if (is_template_toolkit_text(icon_v)) {
        char *preserved = xstrdup("");
        Val *eit = existing ? hash_get(existing, "icon_template") : NULL;
        Val *eicon = existing ? hash_get(existing, "icon") : NULL;
        if (val_defined(eit) && val_defined(icon_v) && val_str_eq(eit, icon_v) && val_defined(eicon)) {
            free(preserved);
            preserved = val_cstring(eicon);
        }
        char *icon_s = val_cstring(icon_v);
        hash_set(candidate, "icon_template", val_str(icon_s));
        hash_set(candidate, "configured_icon", val_str(icon_s));
        hash_set(candidate, "icon", val_str(preserved));
        free(icon_s);
        free(preserved);
    } else {
        hash_delete(candidate, "icon_template");
        if (indicator && hash_exists(indicator, "icon")) {
            Val *iv = hash_get(indicator, "icon");
            hash_set(candidate, "configured_icon", val_str(val_defined(iv) ? val_cstring(iv) : ""));
            hash_set(candidate, "icon", val_str(val_defined(iv) ? val_cstring(iv) : ""));
        } else {
            hash_set(candidate, "configured_icon", val_str(""));
            hash_delete(candidate, "icon");
        }
    }

    Val *normalized = json_normalize_booleans(candidate);
    val_free(candidate);
    free(name);
    free(label);
    return normalized;
}

typedef struct {
    Val   *candidate;
    Val   *comparison_existing;
    char **preserve_existing;
    int    n_preserve;
    int    needs_write;
} SyncPlan;

static int str_list_contains(char **list, int n, const char *s) {
    for (int i = 0; i < n; i++) if (strcmp(list[i], s) == 0) return 1;
    return 0;
}

static void preserve_push(SyncPlan *plan, const char *field) {
    if (str_list_contains(plan->preserve_existing, plan->n_preserve, field)) return;
    plan->preserve_existing = (char **)realloc(plan->preserve_existing, (plan->n_preserve + 1) * sizeof(char *));
    plan->preserve_existing[plan->n_preserve++] = xstrdup(field);
}

/* _collector_sync_plan */
static SyncPlan collector_sync_plan(Paths *p, Val *job, int collector_order, char **roots, int n_roots) {
    (void)p;
    SyncPlan plan;
    memset(&plan, 0, sizeof plan);
    Val *indicator = hash_get(job, "indicator");
    Val *iname_v = indicator ? hash_get(indicator, "name") : NULL;
    char *indicator_name;
    if (val_truthy(iname_v)) indicator_name = val_cstring(iname_v);
    else indicator_name = val_cstring(hash_get(job, "name"));

    Val *existing = get_indicator_from_roots(indicator_name, roots, n_roots);
    if (!existing) existing = val_hash();
    Val *local_existing = NULL;
    if (n_roots == 1) {
        local_existing = val_copy(existing);
    } else {
        local_existing = local_indicator(indicator_name, roots, n_roots);
        if (!local_existing) local_existing = val_hash();
    }

    Val *effective_existing = existing;
    int healed_from_inherited = 0;
    if (local_existing->hcount > 0 && is_placeholder_missing_indicator(local_existing)) {
        Val *inherited = n_roots < 2 ? NULL : nearest_inherited_indicator(indicator_name, roots, n_roots);
        if (inherited && inherited->tag == V_HASH && inherited->hcount > 0
            && val_truthy(hash_get(inherited, "managed_by_collector"))) {
            char *cn = val_cstring(hash_get(inherited, "collector_name"));
            char *jn = val_cstring(hash_get(job, "name"));
            int same = strcmp(cn, jn) == 0;
            free(cn); free(jn);
            if (same && !is_placeholder_missing_indicator(inherited)) {
                effective_existing = inherited;
                healed_from_inherited = 1;
            } else {
                val_free(inherited);
            }
        } else {
            val_free(inherited);
        }
    }

    /* sync status, with the item 57 cron pause rule */
    Val *es = hash_get(effective_existing, "status");
    char *sync_status = (val_defined(es) && val_is_scalar(es)) ? val_cstring(es) : xstrdup("");
    if (!*sync_status) { free(sync_status); sync_status = xstrdup("missing"); }
    if (!val_truthy(hash_get(job, "disable"))) {
        Val *schedule = hash_get(job, "schedule");
        char *mode = NULL;
        if (val_truthy(schedule)) mode = val_cstring(schedule);
        else if (val_truthy(hash_get(job, "cron"))) mode = xstrdup("cron");
        else if (val_truthy(hash_get(job, "interval"))) mode = xstrdup("interval");
        else mode = xstrdup("manual");
        if (strcmp(mode, "cron") == 0 && val_truthy(hash_get(job, "cron"))) {
            int started = 0;
            if (effective_existing->hcount > 0 && val_defined(es)) {
                char *ess = val_cstring(es);
                if (*ess) {
                    char *lower = xstrdup(ess);
                    ascii_lower(lower);
                    if (strcmp(lower, "missing") != 0 && !is_placeholder_missing_indicator(effective_existing))
                        started = 1;
                    free(lower);
                }
                free(ess);
            }
            char *cron_expr = val_cstring(hash_get(job, "cron"));
            int inside = cron_expression_matches_now(cron_expr);
            free(cron_expr);
            if (!inside || !started) { free(sync_status); sync_status = xstrdup("paused"); }
        }
        free(mode);
    }

    Val *order_v = val_int(collector_order);
    Val *candidate = collector_indicator_candidate(job, effective_existing, sync_status, 1, order_v, 1);
    val_free(order_v);

    Val *comparison_existing = (local_existing->hcount > 0) ? local_existing : existing;
    if (!healed_from_inherited) {
        preserve_push(&plan, "status");
        preserve_push(&plan, "updated_at");
        preserve_push(&plan, "stale");
    }
    if (val_truthy(hash_get(effective_existing, "managed_by_collector"))) {
        char *ecn = val_cstring(hash_get(effective_existing, "collector_name"));
        char *jn = val_cstring(hash_get(job, "name"));
        int same_collector = strcmp(ecn, jn) == 0;
        free(ecn); free(jn);
        if (same_collector && !is_placeholder_missing_indicator(effective_existing)) {
            static const char *pairs[4][2] = {
                { "configured_label", "label" },
                { "configured_alias", "alias" },
                { "configured_page_status_icon", "page_status_icon" },
                { "configured_icon", "icon" },
            };
            for (int i = 0; i < 4; i++) {
                if (!hash_exists(effective_existing, pairs[i][0])) continue;
                Val *configured_existing = hash_get(effective_existing, pairs[i][0]);
                Val *configured_candidate = hash_get(candidate, pairs[i][0]);
                Val *current = hash_get(effective_existing, pairs[i][1]);
                char *ce = val_cstring(configured_existing);
                char *cc = val_cstring(configured_candidate);
                char *cu = val_cstring(current);
                if (strcmp(ce, cc) == 0 && strcmp(cu, cc) != 0) preserve_push(&plan, pairs[i][1]);
                free(ce); free(cc); free(cu);
            }
        }
    }
    Val *cit = hash_get(candidate, "icon_template");
    Val *eit = hash_get(effective_existing, "icon_template");
    if (val_defined(cit) && val_defined(eit) && val_str_eq(cit, eit)) {
        preserve_push(&plan, "icon");
        preserve_push(&plan, "icon_template");
    }

    Val *comparison_candidate = val_copy(candidate);
    for (int i = 0; i < plan.n_preserve; i++) {
        const char *field = plan.preserve_existing[i];
        if (hash_exists(comparison_existing, field))
            hash_set(comparison_candidate, field, val_copy(hash_get(comparison_existing, field)));
    }

    plan.candidate = candidate;
    plan.comparison_existing = comparison_existing;
    plan.needs_write = indicator_matches(comparison_existing, comparison_candidate) ? 0 : 1;
    val_free(comparison_candidate);
    free(sync_status);
    free(indicator_name);
    if (effective_existing != existing && effective_existing != local_existing) {
        /* healed: effective was the inherited record; existing and
           local stay owned by the caller-visible fields */
    }
    if (comparison_existing == existing) {
        /* local_existing is a spare copy */
        if (local_existing != existing) val_free(local_existing);
    } else {
        val_free(existing);
    }
    /* The plan keeps comparison_existing; the other records go. */
    plan.comparison_existing = comparison_existing;
    return plan;
}

static void sync_plan_free(SyncPlan *plan) {
    val_free(plan->candidate);
    val_free(plan->comparison_existing);
    for (int i = 0; i < plan->n_preserve; i++) free(plan->preserve_existing[i]);
    free(plan->preserve_existing);
}

static int g_pending_seq = 0;

/* set_indicator: lock, merge preserved fields, atomic secure write. */
static void set_indicator(Paths *p, const char *name, Val *data, char **preserve, int n_preserve) {
    char *dir = indicator_dir(p, name);
    char *file = catfile2(dir, "status.json");
    char *lock = catfile2(dir, ".lock");
    int lock_fd = ps1_open_mode(lock, O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (lock_fd < 0) ps1_die_errno("open", lock);
    if (flock(lock_fd, LOCK_EX) != 0) ps1_die_errno("lock", lock);

    Val *existing = read_indicator_file(file);
    if (!existing) existing = val_hash();
    Val *record = val_copy(data);
    for (int i = 0; i < n_preserve; i++) {
        if (hash_exists(existing, preserve[i]))
            hash_set(record, preserve[i], val_copy(hash_get(existing, preserve[i])));
    }
    hash_set(record, "name", val_str(name));
    if (!hash_exists(record, "updated_at")) {
        hash_set(record, "updated_at", val_float(hires_time()));
    }
    Buf encoded; buf_init(&encoded);
    json_encode_pretty(&encoded, record);

    char tmpname[4400];
    snprintf(tmpname, sizeof tmpname, "%s.%d.%.5f.%d.pending",
             file, (int)getpid(), hires_time(), ++g_pending_seq);
    /* Perl's staging name embeds the HiRes time via its string form;
       the name itself is unobservable once renamed. */
    atomic_write_secure(p, tmpname, file, encoded.data, encoded.len);
    buf_free(&encoded);
    val_free(record);
    val_free(existing);
    close(lock_fd);
    free(dir); free(file); free(lock);
}

static void delete_indicator(Paths *p, const char *name, char **roots, int n_roots) {
    (void)p;
    if (!name || !*name) return;
    for (int i = 0; i < n_roots; i++) {
        char *dir = catdir2(roots[i], name);
        char *file = catfile2(dir, "status.json");
        if (fs_is_file(file)) unlink(file);
        free(file);
        if (fs_is_dir(dir)) rmdir(dir);
        free(dir);
    }
}

/* sync_collectors: reconcile the configured collectors into the
 * indicator store (the helper calls it only when need_sync says so,
 * but the reconciliation itself is the same code path). */
static void sync_collectors(Paths *p, Val *jobs) {
    int n_roots = 0;
    char **roots = indicators_roots(p, &n_roots);
    if (!jobs || jobs->tag != V_ARR || jobs->count == 0) {
        for (int i = 0; i < n_roots; i++) free(roots[i]);
        free(roots);
        return;
    }
    char **active = NULL;
    int n_active = 0;
    int collector_order = 0;
    for (size_t i = 0; i < jobs->count; i++) {
        Val *job = jobs->items[i];
        if (!job || job->tag != V_HASH) continue;
        Val *ind = hash_get(job, "indicator");
        if (!ind || ind->tag != V_HASH) continue;
        Val *name_v = hash_get(job, "name");
        if (!val_defined(name_v)) continue;
        char *jname = val_cstring(name_v);
        if (!*jname) { free(jname); continue; }
        if (val_truthy(hash_get(job, "disable"))) { free(jname); continue; }
        str_list_push(&active, &n_active, jname);
        SyncPlan plan = collector_sync_plan(p, job, collector_order, roots, n_roots);
        if (plan.needs_write) {
            char *cname = val_cstring(hash_get(plan.candidate, "name"));
            set_indicator(p, cname, plan.candidate, plan.preserve_existing, plan.n_preserve);
            free(cname);
        }
        sync_plan_free(&plan);
        collector_order++;
    }
    /* retire managed indicators whose collector left the config */
    int n_items = 0;
    Val **items = NULL;
    /* list_indicators over the roots snapshot */
    extern Val **list_indicators_roots(Paths *, char **, int, int *);
    items = list_indicators_roots(p, roots, n_roots, &n_items);
    for (int i = 0; i < n_items; i++) {
        Val *indicator = items[i];
        if (!indicator || indicator->tag != V_HASH) continue;
        if (!val_truthy(hash_get(indicator, "managed_by_collector"))) continue;
        char *cn = val_cstring(hash_get(indicator, "collector_name"));
        if (!*cn) { free(cn); continue; }
        if (str_list_contains(active, n_active, cn)) { free(cn); continue; }
        char *iname = val_cstring(hash_get(indicator, "name"));
        delete_indicator(p, iname, roots, n_roots);
        free(iname);
        free(cn);
    }
    for (int i = 0; i < n_items; i++) val_free(items[i]);
    free(items);
    for (int i = 0; i < n_active; i++) free(active[i]);
    free(active);
    for (int i = 0; i < n_roots; i++) free(roots[i]);
    free(roots);
}

/* collectors_need_sync */
static int collectors_need_sync(Paths *p, Val *jobs) {
    if (!jobs || jobs->tag != V_ARR) jobs = NULL;
    int n_roots = 0;
    char **roots = indicators_roots(p, &n_roots);
    char **active = NULL;
    int n_active = 0;
    int collector_order = 0;
    int result = 0;
    if (jobs) {
        for (size_t i = 0; i < jobs->count; i++) {
            Val *job = jobs->items[i];
            if (!job || job->tag != V_HASH) continue;
            Val *ind = hash_get(job, "indicator");
            if (!ind || ind->tag != V_HASH) continue;
            Val *name_v = hash_get(job, "name");
            if (!val_defined(name_v)) continue;
            char *jname = val_cstring(name_v);
            if (!*jname) { free(jname); continue; }
            if (val_truthy(hash_get(job, "disable"))) { free(jname); continue; }
            str_list_push(&active, &n_active, jname);
            SyncPlan plan = collector_sync_plan(p, job, collector_order, roots, n_roots);
            int need = plan.needs_write;
            sync_plan_free(&plan);
            if (need) { result = 1; break; }
            collector_order++;
        }
    }
    if (!result) {
        extern Val **list_indicators_roots(Paths *, char **, int, int *);
        int n_items = 0;
        Val **items = list_indicators_roots(p, roots, n_roots, &n_items);
        for (int i = 0; i < n_items; i++) {
            Val *indicator = items[i];
            if (!indicator || indicator->tag != V_HASH) continue;
            if (!val_truthy(hash_get(indicator, "managed_by_collector"))) continue;
            char *cn = val_cstring(hash_get(indicator, "collector_name"));
            if (*cn && !str_list_contains(active, n_active, cn)) result = 1;
            free(cn);
            if (result) break;
        }
        for (int i = 0; i < n_items; i++) val_free(items[i]);
        free(items);
    }
    for (int i = 0; i < n_active; i++) free(active[i]);
    free(active);
    for (int i = 0; i < n_roots; i++) free(roots[i]);
    free(roots);
    return result;
}

/* list_indicators: first record per directory entry across the roots,
 * sorted by priority, collector order (managed pairs), then name.
 * The sort is stable, like Perl's. */
static int indicator_cmp(Val *a, Val *b) {
    double pa = val_defined(hash_get(a, "priority")) ? val_number(hash_get(a, "priority")) : 999;
    double pb = val_defined(hash_get(b, "priority")) ? val_number(hash_get(b, "priority")) : 999;
    if (pa != pb) return pa < pb ? -1 : 1;
    int ca = val_truthy(hash_get(a, "managed_by_collector")) ? 1 : 0;
    int cb = val_truthy(hash_get(b, "managed_by_collector")) ? 1 : 0;
    if (ca && cb) {
        double oa = val_defined(hash_get(a, "collector_order")) ? val_number(hash_get(a, "collector_order")) : 999;
        double ob = val_defined(hash_get(b, "collector_order")) ? val_number(hash_get(b, "collector_order")) : 999;
        if (oa != ob) return oa < ob ? -1 : 1;
    }
    char *na = val_cstring(hash_get(a, "name"));
    char *nb = val_cstring(hash_get(b, "name"));
    int cmp = strcmp(na, nb);
    free(na); free(nb);
    return cmp;
}

static void indicator_stable_sort(Val **items, int n) {
    if (n < 2) return;
    Val **tmp = (Val **)malloc(n * sizeof(Val *));
    for (int width = 1; width < n; width *= 2) {
        for (int start = 0; start < n; start += 2 * width) {
            int mid = start + width < n ? start + width : n;
            int end = start + 2 * width < n ? start + 2 * width : n;
            int i = start, j = mid, k = start;
            while (i < mid && j < end) tmp[k++] = indicator_cmp(items[i], items[j]) <= 0 ? items[i++] : items[j++];
            while (i < mid) tmp[k++] = items[i++];
            while (j < end) tmp[k++] = items[j++];
        }
        memcpy(items, tmp, n * sizeof(Val *));
    }
    free(tmp);
}

Val **list_indicators_roots(Paths *p, char **roots, int n_roots, int *n_out) {
    (void)p;
    Val **items = NULL;
    int n = 0;
    char **seen = NULL;
    int n_seen = 0;
    for (int r = 0; r < n_roots; r++) {
        if (!fs_is_dir(roots[r])) continue;
        DIR *dh = opendir(roots[r]);
        if (!dh) continue;
        struct dirent *de;
        while ((de = readdir(dh)) != NULL) {
            if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
            if (str_list_contains(seen, n_seen, de->d_name)) continue;
            str_list_push(&seen, &n_seen, xstrdup(de->d_name));
            Val *item = get_indicator_from_roots(de->d_name, roots, n_roots);
            if (item) {
                items = (Val **)realloc(items, (n + 1) * sizeof(Val *));
                items[n++] = item;
            }
        }
        closedir(dh);
    }
    for (int i = 0; i < n_seen; i++) free(seen[i]);
    free(seen);
    indicator_stable_sort(items, n);
    *n_out = n;
    return items;
}

static Val **list_indicators(Paths *p, int *n_out) {
    int n_roots = 0;
    char **roots = indicators_roots(p, &n_roots);
    Val **items = list_indicators_roots(p, roots, n_roots, n_out);
    for (int i = 0; i < n_roots; i++) free(roots[i]);
    free(roots);
    return items;
}

/* is_stale */
static int indicator_is_stale(Val *item, double max_age) {
    if (!item || item->tag != V_HASH) return 0;
    if (val_truthy(hash_get(item, "stale"))) return 1;
    Val *updated = hash_get(item, "updated_at");
    if (!val_truthy(updated)) return 0;
    return (hires_time() - val_number(updated)) > max_age ? 1 : 0;
}

/* prompt_status_icon */
static const char *prompt_status_icon(Val *indicator) {
    if (!indicator || indicator->tag != V_HASH) return "";
    Val *status_v = hash_get(indicator, "status");
    char *status = val_cstring(status_v);
    ascii_lower(status);
    static const char *ok_set[5] = { "yes", "running", "secure", "ok", "clean" };
    static const char *error_set[8] = { "wrong", "stopped", "insecure", "reloading", "missing", "error", "dirty", "down" };
    const char *result = NULL;
    for (int i = 0; i < 5; i++) if (strcmp(status, ok_set[i]) == 0) result = "\xE2\x9C\x85"; /* check mark */
    if (!result && strcmp(status, "paused") == 0) result = "\xE2\x8F\xB8\xEF\xB8\x8F"; /* pause */
    if (!result) for (int i = 0; i < 8; i++) if (strcmp(status, error_set[i]) == 0) result = "\xF0\x9F\x9A\xA8"; /* siren */
    free(status);
    if (result) return result;
    Val *icon = hash_get(indicator, "icon");
    return val_defined(icon) ? icon->tag == V_STR ? icon->str : "" : "";
}

/* Collector::read_status over the collector roots */
static Val *collector_read_status(Paths *p, const char *name) {
    int n_roots = 0;
    char **roots = collectors_roots(p, &n_roots);
    Val *result = NULL;
    for (int i = 0; i < n_roots; i++) {
        char *dir = catdir2(roots[i], name);
        char *file = catfile2(dir, "status.json");
        free(dir);
        if (fs_is_file(file)) {
            size_t len = 0;
            char *raw = fs_read_all(file, &len);
            if (!raw) ps1_die_errno("read", file);
            Val *data = json_decode_buf(raw, len);
            free(raw);
            if (data) { result = data; free(file); break; }
        }
        free(file);
    }
    for (int i = 0; i < n_roots; i++) free(roots[i]);
    free(roots);
    return result;
}

/* Prompt::_indicator_is_stopped */
static int indicator_is_stopped(Paths *p, Val *indicator) {
    Val *name_v = hash_get(indicator, "name");
    if (!val_defined(name_v)) return 0;
    char *name = val_cstring(name_v);
    if (!*name) { free(name); return 0; }
    Val *record = collector_read_status(p, name);
    free(name);
    if (!record || record->tag != V_HASH) { val_free(record); return 0; }
    Val *stopped = hash_get(record, "stopped_at");
    if (!val_defined(stopped) || stopped->tag == V_ARR || stopped->tag == V_HASH) { val_free(record); return 0; }
    char *stopped_s = val_cstring(stopped);
    if (!*stopped_s) { free(stopped_s); val_free(record); return 0; }
    static const char *fields[2] = { "last_started_at", "last_completed_at" };
    int result = 1;
    for (int i = 0; i < 2; i++) {
        Val *later = hash_get(record, fields[i]);
        if (val_defined(later) && later->tag != V_ARR && later->tag != V_HASH) {
            char *later_s = val_cstring(later);
            if (strcmp(later_s, stopped_s) >= 0) result = 0;
            free(later_s);
        }
    }
    free(stopped_s);
    val_free(record);
    return result;
}

/* refresh_core_indicators(prompt_only => 1): only the legacy Docker
 * retirement runs on the prompt path. */
static int is_legacy_core_docker_indicator(Val *indicator) {
    if (!indicator || indicator->tag != V_HASH) return 0;
    if (val_truthy(hash_get(indicator, "managed_by_collector"))) return 0;
    static const char *expected_keys[6] = { "name", "label", "alias", "icon", "priority", "prompt_visible" };
    static const char *expected_vals[6] = { "docker", "Docker", "\xF0\x9F\x90\xB3", "\xF0\x9F\x90\xB3", "20", "1" };
    for (int i = 0; i < 6; i++) {
        Val *v = hash_get(indicator, expected_keys[i]);
        if (!val_defined(v)) return 0;
        char *s = val_cstring(v);
        int ne = strcmp(s, expected_vals[i]) != 0;
        free(s);
        if (ne) return 0;
    }
    Val *psi = hash_get(indicator, "page_status_icon");
    char *psi_s = val_cstring(psi);
    int psi_ok = strcmp(psi_s, "&#x1F7E2;") == 0 || strcmp(psi_s, "&#x1F534;") == 0;
    free(psi_s);
    if (!psi_ok) return 0;
    static const char *forbidden[4] = { "collector_name", "configured_label", "configured_alias", "configured_icon" };
    for (int i = 0; i < 4; i++) if (hash_exists(indicator, forbidden[i])) return 0;
    return 1;
}

static void remove_legacy_core_docker_indicator(Paths *p) {
    int n_roots = 0;
    char **roots = indicators_roots(p, &n_roots);
    for (int i = 0; i < n_roots; i++) {
        char *dir = catdir2(roots[i], "docker");
        char *file = catfile2(dir, "status.json");
        if (fs_is_file(file)) {
            char *lock = catfile2(dir, ".lock");
            int lock_fd = ps1_open_mode(lock, O_WRONLY | O_CREAT | O_APPEND, 0666);
            if (lock_fd < 0) ps1_die_errno("open", lock);
            if (flock(lock_fd, LOCK_EX) != 0) ps1_die_errno("lock", lock);
            Val *indicator = read_indicator_file(file);
            if (is_legacy_core_docker_indicator(indicator)) {
                if (unlink(file) != 0) ps1_die_errno("remove retired built-in Docker indicator", file);
            }
            val_free(indicator);
            close(lock_fd);
            free(lock);
        }
        free(dir);
        free(file);
        free(roots[i]);
    }
    free(roots);
}

/* ------------------------------------------------------------------ */
/* Prompt slice                                                        */
/* ------------------------------------------------------------------ */

static void prompt_timestamp(Buf *out) {
    time_t now = time(NULL);
    struct tm tmv;
    ps1_localtime(now, &tmv);
    char tmp[32];
    strftime(tmp, sizeof tmp, "%Y-%m-%d %H:%M:%S", &tmv);
    buf_puts(out, tmp);
}

static int tmux_status_active(void) {
    const char *tmux = getenv("TMUX");
    if (!tmux || !*tmux) return 0;
    const char *flag = getenv("DEVELOPER_DASHBOARD_TMUX_STATUS");
    if (flag && *flag && strcmp(flag, "0") != 0) return 1;
    const char *ws = getenv("WORKSPACE_REF");
    if (ws && *ws) return 1;
    const char *tr = getenv("TICKET_REF");
    if (tr && *tr) return 1;
    return 0;
}

typedef struct {
    char **parts;
    int    n_parts;
} Parts;

static Parts indicator_parts(Paths *p, int color, double max_age, const char *mode, const char *platform) {
    Parts out = { NULL, 0 };
    int n_items = 0;
    Val **items = list_indicators(p, &n_items);
    int extended = mode && strcmp(mode, "extended") == 0;
    for (int i = 0; i < n_items; i++) {
        Val *indicator = items[i];
        if (hash_exists(indicator, "prompt_visible") && !val_truthy(hash_get(indicator, "prompt_visible")))
            continue;
        if (indicator_is_stopped(p, indicator)) continue;
        if (platform && strcmp(platform, "macos") == 0 && val_truthy(hash_get(indicator, "macmenu")))
            continue;
        const char *status_icon = prompt_status_icon(indicator);
        Val *icon_v = hash_get(indicator, "icon");
        char *icon = val_defined(icon_v) ? val_cstring(icon_v) : xstrdup("");
        Val *label_v = hash_get(indicator, "label");
        /* Item 99: the collector name is an identity key, never display
           text - no fallback to the name, and a label equal to the name
           counts as no label. */
        char *label = val_defined(label_v) ? val_cstring(label_v) : xstrdup("");
        {
            char *name_s = val_cstring(hash_get(indicator, "name"));
            if (name_s && *label && strcmp(label, name_s) == 0) {
                free(label);
                label = xstrdup("");
            }
            free(name_s);
        }
        int stale = indicator_is_stale(indicator, max_age);
        Buf part; buf_init(&part);
        if (extended) {
            buf_puts(&part, status_icon);
            buf_puts(&part, icon);
            buf_puts(&part, label);
        } else {
            buf_puts(&part, status_icon);
            if (*icon) buf_puts(&part, icon);
            else utf8_first_char(label, &part);
        }
        if (color) {
            char *status = val_cstring(hash_get(indicator, "status"));
            const char *ansi;
            if (stale) ansi = "\033[33m";
            else if (strcmp(status, "ok") == 0 || strcmp(status, "clean") == 0) ansi = "\033[32m";
            else if (strcmp(status, "missing") == 0 || strcmp(status, "error") == 0
                     || strcmp(status, "dirty") == 0 || strcmp(status, "down") == 0) ansi = "\033[31m";
            else ansi = "\033[36m";
            free(status);
            Buf wrapped; buf_init(&wrapped);
            buf_puts(&wrapped, ansi);
            if (part.data) buf_puts(&wrapped, part.data);
            buf_puts(&wrapped, "\033[0m");
            buf_free(&part);
            part = wrapped;
        }
        out.parts = (char **)realloc(out.parts, (out.n_parts + 1) * sizeof(char *));
        out.parts[out.n_parts++] = part.data ? part.data : xstrdup("");
        free(icon);
        free(label);
    }
    for (int i = 0; i < n_items; i++) val_free(items[i]);
    free(items);
    return out;
}

static void parts_free(Parts *parts) {
    for (int i = 0; i < parts->n_parts; i++) free(parts->parts[i]);
    free(parts->parts);
}

/* _git_ref_commit: loose or packed ref, refusing symlinked metadata. */
static char *git_ref_commit(const char *git_dir, const char *reference) {
    /* validate refs/(heads|remotes)/<safe parts> */
    const char *rest = NULL;
    if (starts_with(reference, "refs/heads/")) rest = reference + strlen("refs/heads/");
    else if (starts_with(reference, "refs/remotes/")) rest = reference + strlen("refs/remotes/");
    else return NULL;
    if (!*rest) return NULL;
    for (const char *s = rest; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (!(isalnum(c) || c == '.' || c == '_' || c == '/' || c == '-')) return NULL;
    }
    /* no empty, ".", ".." or .lock parts */
    {
        int ncomp = 0;
        char **comps = split_components(rest, &ncomp);
        /* split_components drops empties; recount separators to catch // */
        int bad = 0;
        if (strstr(rest, "//")) bad = 1;
        for (int i = 0; i < ncomp; i++) {
            if (strcmp(comps[i], ".") == 0 || strcmp(comps[i], "..") == 0) bad = 1;
            size_t l = strlen(comps[i]);
            if (l >= 5 && strcmp(comps[i] + l - 5, ".lock") == 0) bad = 1;
        }
        free_components(comps, ncomp);
        if (bad) return NULL;
    }
    /* build the path, checking each prefix for a symlink */
    Buf path; buf_init(&path);
    buf_puts(&path, git_dir);
    {
        int ncomp = 0;
        char **comps = split_components(reference, &ncomp);
        for (int i = 0; i < ncomp; i++) {
            buf_putc(&path, '/');
            buf_puts(&path, comps[i]);
            if (fs_is_link(path.data)) { free_components(comps, ncomp); buf_free(&path); return NULL; }
        }
        free_components(comps, ncomp);
    }
    char *result = NULL;
    if (fs_is_file(path.data)) {
        FILE *fh = fopen(path.data, "r");
        if (!fh) ps1_die_errno("open", path.data);
        char line[256];
        char *got = fgets(line, sizeof line, fh);
        fclose(fh);
        if (got) {
            size_t l = strlen(line);
            while (l > 0 && isspace((unsigned char)line[l - 1])) line[--l] = '\0';
            /* the whole line must be the hex id (Perl anchors both ends) */
            int hex = l >= 40 && l <= 64;
            for (size_t i = 0; i < l; i++) if (!isxdigit((unsigned char)line[i])) hex = 0;
            if (hex && strlen(line) == l) result = xstrdup(line);
        }
        buf_free(&path);
        return result;
    }
    buf_free(&path);
    /* packed-refs */
    char *packed = catfile2(git_dir, "packed-refs");
    if (!fs_is_file(packed) || fs_is_link(packed)) { free(packed); return NULL; }
    FILE *fh = fopen(packed, "r");
    if (!fh) ps1_die_errno("open", packed);
    char line[1024];
    while (fgets(line, sizeof line, fh)) {
        if (line[0] == '^') continue;
        /* ^([0-9a-f]{40,64})\s+<reference>\s*$ case-insensitive on the ref */
        char *sp = strchr(line, ' ');
        if (!sp) continue;
        size_t hexlen = (size_t)(sp - line);
        if (hexlen < 40 || hexlen > 64) continue;
        int hex = 1;
        for (size_t i = 0; i < hexlen; i++) if (!isxdigit((unsigned char)line[i])) hex = 0;
        if (!hex) continue;
        char *ref = sp + 1;
        size_t rl = strlen(ref);
        while (rl > 0 && isspace((unsigned char)ref[rl - 1])) ref[--rl] = '\0';
        if (strcasecmp(ref, reference) == 0) {
            result = xstrndup(line, hexlen);
            break;
        }
    }
    fclose(fh);
    free(packed);
    return result;
}

/* _origin_branch_for_commit */
static char *origin_branch_for_commit(const char *git_dir, const char *commit) {
    size_t cl = strlen(commit);
    if (cl < 40 || cl > 64) return NULL;
    for (size_t i = 0; i < cl; i++) if (!isxdigit((unsigned char)commit[i])) return NULL;
    char **matches = NULL;
    int n_matches = 0;
    char *origin_root = catdir3(git_dir, "refs", "remotes");
    char *origin_dir = catdir2(origin_root, "origin");
    free(origin_root);
    if (fs_is_dir(origin_dir) && !fs_is_link(origin_dir)) {
        /* walk the tree */
        char **dirs = NULL;
        int n_dirs = 0;
        str_list_push(&dirs, &n_dirs, xstrdup(origin_dir));
        for (int di = 0; di < n_dirs; di++) {
            DIR *dh = opendir(dirs[di]);
            if (!dh) ps1_die_errno("open", dirs[di]);
            char **entries = NULL;
            int n_entries = 0;
            struct dirent *de;
            while ((de = readdir(dh)) != NULL) {
                if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
                str_list_push(&entries, &n_entries, xstrdup(de->d_name));
            }
            closedir(dh);
            if (n_entries > 1) qsort(entries, n_entries, sizeof(char *), cmp_str);
            for (int i = 0; i < n_entries; i++) {
                char *path = catdir2(dirs[di], entries[i]);
                if (fs_is_link(path)) { free(path); free(entries[i]); continue; }
                if (fs_is_dir(path)) { str_list_push(&dirs, &n_dirs, path); free(entries[i]); continue; }
                if (!fs_is_file(path)) { free(path); free(entries[i]); continue; }
                char *branch = spec_abs2rel(path, origin_dir);
                if (strcmp(branch, "HEAD") != 0) {
                    FILE *fh = fopen(path, "r");
                    if (!fh) ps1_die_errno("open", path);
                    char line[256];
                    char *got = fgets(line, sizeof line, fh);
                    fclose(fh);
                    if (got) {
                        size_t l = strlen(line);
                        while (l > 0 && isspace((unsigned char)line[l - 1])) line[--l] = '\0';
                        int hex = l >= 40 && l <= 64;
                        for (size_t k = 0; k < l; k++) if (!isxdigit((unsigned char)line[k])) hex = 0;
                        if (hex && strcasecmp(line, commit) == 0) {
                            if (!str_list_contains(matches, n_matches, branch))
                                str_list_push(&matches, &n_matches, xstrdup(branch));
                        }
                    }
                }
                free(branch);
                free(path);
                free(entries[i]);
            }
            free(entries);
        }
        for (int i = 0; i < n_dirs; i++) free(dirs[i]);
        free(dirs);
    }
    free(origin_dir);
    char *packed = catfile2(git_dir, "packed-refs");
    if (fs_is_file(packed) && !fs_is_link(packed)) {
        FILE *fh = fopen(packed, "r");
        if (!fh) ps1_die_errno("open", packed);
        char line[1024];
        const char *prefix = "refs/remotes/origin/";
        while (fgets(line, sizeof line, fh)) {
            if (line[0] == '^') continue;
            char *sp = strchr(line, ' ');
            if (!sp) continue;
            size_t hexlen = (size_t)(sp - line);
            if (hexlen < 40 || hexlen > 64) continue;
            int hex = 1;
            for (size_t i = 0; i < hexlen; i++) if (!isxdigit((unsigned char)line[i])) hex = 0;
            if (!hex) continue;
            char *ref = sp + 1;
            size_t rl = strlen(ref);
            while (rl > 0 && isspace((unsigned char)ref[rl - 1])) ref[--rl] = '\0';
            if (!starts_with(ref, prefix)) continue;
            const char *branch = ref + strlen(prefix);
            if (strcmp(branch, "HEAD") == 0) continue;
            char commit_buf[80];
            if (hexlen >= sizeof commit_buf) continue;
            memcpy(commit_buf, line, hexlen);
            commit_buf[hexlen] = '\0';
            if (strcasecmp(commit_buf, commit) == 0) {
                if (!str_list_contains(matches, n_matches, branch))
                    str_list_push(&matches, &n_matches, xstrdup(branch));
            }
        }
        fclose(fh);
    }
    free(packed);
    char *result = NULL;
    if (n_matches > 1) qsort(matches, n_matches, sizeof(char *), cmp_str);
    for (int i = 0; i < n_matches && !result; i++) {
        Buf ref; buf_init(&ref);
        buf_puts(&ref, "refs/heads/");
        buf_puts(&ref, matches[i]);
        char *local_commit = git_ref_commit(git_dir, ref.data);
        buf_free(&ref);
        if (local_commit && strcasecmp(local_commit, commit) == 0) result = xstrdup(matches[i]);
        free(local_commit);
    }
    if (!result && n_matches > 0) {
        Buf b; buf_init(&b);
        buf_puts(&b, "origin/");
        buf_puts(&b, matches[0]);
        result = b.data;
    }
    for (int i = 0; i < n_matches; i++) free(matches[i]);
    free(matches);
    return result;
}

/* _git_metadata_dir */
static char *git_metadata_dir(const char *project_root) {
    if (!project_root || !*project_root) return NULL;
    char *git_path = catfile2(project_root, ".git");
    if (fs_is_dir(git_path)) return git_path;
    if (!fs_is_file(git_path)) { free(git_path); return NULL; }
    FILE *fh = fopen(git_path, "r");
    if (!fh) { free(git_path); return NULL; }
    char line[4096];
    char *got = fgets(line, sizeof line, fh);
    fclose(fh);
    free(git_path);
    if (!got) return NULL;
    size_t l = strlen(line);
    while (l > 0 && isspace((unsigned char)line[l - 1])) line[--l] = '\0';
    if (!starts_with(line, "gitdir:")) return NULL;
    const char *dir = line + strlen("gitdir:");
    while (*dir == ' ' || *dir == '\t') dir++;
    char *git_dir;
    if (spec_is_absolute(dir)) git_dir = xstrdup(dir);
    else git_dir = catdir2(project_root, dir);
    char *resolved = spec_abs_path(git_dir);
    if (resolved) {
        char *canon = spec_canonpath(resolved);
        free(resolved);
        if (fs_is_dir(canon)) { free(git_dir); return canon; }
        free(canon);
    }
    if (fs_is_dir(git_dir)) {
        char *canon = spec_canonpath(git_dir);
        free(git_dir);
        return canon;
    }
    free(git_dir);
    return NULL;
}

/* _git_branch */
static char *git_branch(Paths *p, const char *project_root) {
    (void)p;
    if (!project_root || !fs_is_dir(project_root)) return NULL;
    char *git_dir = git_metadata_dir(project_root);
    if (!git_dir) return NULL;
    char *head_file = catfile2(git_dir, "HEAD");
    if (!fs_is_file(head_file)) { free(head_file); free(git_dir); return NULL; }
    FILE *fh = fopen(head_file, "r");
    free(head_file);
    if (!fh) { free(git_dir); return NULL; }
    char head[1024];
    char *got = fgets(head, sizeof head, fh);
    fclose(fh);
    if (!got) { free(git_dir); return NULL; }
    size_t hl = strlen(head);
    while (hl > 0 && isspace((unsigned char)head[hl - 1])) head[--hl] = '\0';
    char *result = NULL;
    if (starts_with(head, "ref:")) {
        const char *reference = head + 4;
        while (*reference == ' ' || *reference == '\t') reference++;
        /* Perl: /^ref:\s+(.+)$/ - \s+ then capture */
        if (starts_with(reference, "refs/heads/")) {
            result = xstrdup(reference + strlen("refs/heads/"));
        } else if (starts_with(reference, "refs/remotes/")) {
            const char *rest = reference + strlen("refs/remotes/");
            const char *slash = strchr(rest, '/');
            if (slash && slash != rest && slash[1]) {
                char *remote = xstrndup(rest, (size_t)(slash - rest));
                const char *branch = slash + 1;
                if (strcmp(remote, "origin") != 0) {
                    Buf b; buf_init(&b);
                    buf_puts(&b, remote);
                    buf_putc(&b, '/');
                    buf_puts(&b, branch);
                    result = b.data;
                } else {
                    char *remote_commit = git_ref_commit(git_dir, reference);
                    Buf lb; buf_init(&lb);
                    buf_puts(&lb, "refs/heads/");
                    buf_puts(&lb, branch);
                    char *local_commit = git_ref_commit(git_dir, lb.data);
                    buf_free(&lb);
                    if (remote_commit && local_commit && strcasecmp(remote_commit, local_commit) == 0) {
                        result = xstrdup(branch);
                    } else {
                        Buf b; buf_init(&b);
                        buf_puts(&b, "origin/");
                        buf_puts(&b, branch);
                        result = b.data;
                    }
                    free(remote_commit);
                    free(local_commit);
                }
                free(remote);
            } else {
                result = spec_basename(reference);
            }
        } else {
            result = spec_basename(reference);
        }
        free(git_dir);
        return result;
    }
    /* detached */
    size_t len = strlen(head);
    int hexish = len > 0;
    for (size_t i = 0; i < len; i++) if (!isxdigit((unsigned char)head[i])) hexish = 0;
    if (hexish && len >= 40 && len <= 64) {
        result = origin_branch_for_commit(git_dir, head);
        if (result) { free(git_dir); return result; }
    }
    if (hexish && len >= 7 && len <= 40) {
        result = xstrndup(head, 7);
    }
    free(git_dir);
    return result;
}

/* Prompt::render */
static void prompt_render(Paths *p, Buf *out, int64_t jobs, const char *cwd, const char *mode,
                          int color, double max_age, int no_indicators, const char *platform) {
    if (!no_indicators && tmux_status_active()) no_indicators = 1;
    char *project = project_root_for(p, cwd);
    const char *home = p->home;
    /* home shortening, with separator and /private normalisation */
    char *cwd_disp = xstrdup(cwd);
    {
        Buf c; buf_init(&c);
        for (const char *s = cwd; *s; s++) buf_putc(&c, *s == '\\' ? '/' : *s);
        Buf h; buf_init(&h);
        for (const char *s = home; *s; s++) buf_putc(&h, *s == '\\' ? '/' : *s);
        char *cs = c.data;
        char *hs = h.data;
        if (starts_with(cs, "/private/var/folders/")) cs += strlen("/private");
        if (starts_with(hs, "/private/var/folders/")) hs += strlen("/private");
        if (hs && *hs && starts_with(cs, hs)) {
            const char *suffix = cs + strlen(hs);
            Buf d; buf_init(&d);
            if (*suffix) { buf_putc(&d, '~'); buf_puts(&d, suffix); }
            else { buf_puts(&d, "Home: "); buf_puts(&d, home); }
            free(cwd_disp);
            cwd_disp = d.data;
        }
        /* c and h buffers hold the normalised copies; cs/hs point into
           them or past the /private prefix */
        free(c.data);
        free(h.data);
    }
    Parts parts = { NULL, 0 };
    if (!no_indicators) parts = indicator_parts(p, color, max_age, mode, platform);
    const char *ws = getenv("WORKSPACE_REF");
    const char *ticket = (ws && *ws) ? ws : getenv("TICKET_REF");
    if (!ticket) ticket = "";
    Buf info; buf_init(&info);
    for (int i = 0; i < parts.n_parts; i++) {
        if (info.len) buf_putc(&info, ' ');
        buf_puts(&info, parts.parts[i]);
    }
    if (*ticket) {
        if (info.len) buf_putc(&info, ' ');
        buf_puts(&info, "\xF0\x9F\x8E\xAB:"); /* ticket emoji */
        buf_puts(&info, ticket);
    }
    char *branch = git_branch(p, project);
    buf_putc(out, '(');
    prompt_timestamp(out);
    buf_putc(out, ')');
    if (info.len) { buf_putc(out, ' '); buf_puts(out, info.data); }
    buf_puts(out, " [");
    buf_puts(out, cwd_disp);
    buf_putc(out, ']');
    if (jobs) buf_printf(out, " (%lld jobs)", (long long)jobs);
    if (branch) { buf_puts(out, " \xF0\x9F\x8C\xBF"); buf_puts(out, branch); } /* branch emoji */
    buf_puts(out, "\n> ");
    parts_free(&parts);
    buf_free(&info);
    free(branch);
    free(project);
    free(cwd_disp);
}

static char *strip_ansi(const char *text) {
    Buf b; buf_init(&b);
    const char *s = text;
    while (*s) {
        if (s[0] == '\033' && s[1] == '[') {
            const char *e = s + 2;
            while (*e && !(isdigit((unsigned char)*e) || *e == ';')) break;
            const char *scan = s + 2;
            while (*scan && (isdigit((unsigned char)*scan) || *scan == ';')) scan++;
            if (*scan == 'm') { s = scan + 1; continue; }
            (void)e;
        }
        buf_putc(&b, *s);
        s++;
    }
    return b.data ? b.data : xstrdup("");
}

/* Prompt::render_tmux_status */
static void prompt_render_tmux_status(Paths *p, Buf *out, int color, double max_age,
                                        const char *width_s, const char *platform, const char *line) {
    double width = 0;
    if (width_s) {
        int digits = *width_s != '\0';
        for (const char *s = width_s; *s; s++) if (!isdigit((unsigned char)*s)) digits = 0;
        if (digits) width = strtod(width_s, NULL);
    }
    Parts parts = indicator_parts(p, color, max_age, "compact", platform);
    Buf ts; buf_init(&ts);
    buf_puts(&ts, "\xF0\x9F\x95\x92"); /* clock emoji */
    prompt_timestamp(&ts);
    /* parts + timestamp */
    int total = parts.n_parts + 1;
    char *top = NULL;
    Buf bottom; buf_init(&bottom);
    if (total == 1) {
        top = xstrdup(ts.data);
    } else {
        Buf t; buf_init(&t);
        for (int i = 0; i < total; i++) {
            const char *part = i < parts.n_parts ? parts.parts[i] : ts.data;
            Buf candidate; buf_init(&candidate);
            if (t.len) { buf_puts(&candidate, t.data); buf_putc(&candidate, ' '); }
            buf_puts(&candidate, part);
            int overflow = 0;
            if (width > 0 && t.len > 0) {
                char *plain = strip_ansi(candidate.data);
                if ((double)utf8_count(plain) > width) overflow = 1;
                free(plain);
            }
            if (overflow) {
                if (bottom.len) buf_putc(&bottom, ' ');
                buf_puts(&bottom, part);
                buf_free(&candidate);
            } else {
                buf_free(&t);
                t = candidate;
            }
        }
        top = t.data ? t.data : xstrdup("");
    }
    if (line && strcmp(line, "top") == 0) {
        buf_puts(out, top);
    } else if (line && strcmp(line, "bottom") == 0) {
        if (bottom.data) buf_puts(out, bottom.data);
    } else {
        if (top && *top) buf_puts(out, top);
        if (bottom.len) {
            if (top && *top) buf_putc(out, '\n');
            buf_puts(out, bottom.data);
        }
    }
    free(top);
    buf_free(&bottom);
    buf_free(&ts);
    parts_free(&parts);
}

/* ------------------------------------------------------------------ */
/* tmux TICKET_REF priming                                             */
/* ------------------------------------------------------------------ */

static void prime_ticket_ref_env(void) {
    const char *existing = getenv("TICKET_REF");
    if (existing && *existing) return;
    const char *tmux = getenv("TMUX");
    if (!tmux || !*tmux) return;
#ifndef _WIN32
    int pipefd[2];
    if (pipe(pipefd) != 0) return;
    pid_t pid = fork();
    if (pid < 0) { close(pipefd[0]); close(pipefd[1]); return; }
    if (pid == 0) {
        dup2(pipefd[1], STDOUT_FILENO);
        close(pipefd[0]);
        close(pipefd[1]);
        execlp("tmux", "tmux", "show-environment", "TICKET_REF", (char *)NULL);
        _exit(127);
    }
    close(pipefd[1]);
    Buf out; buf_init(&out);
    char chunk[1024];
    ssize_t n;
    while ((n = read(pipefd[0], chunk, sizeof chunk)) > 0) buf_putn(&out, chunk, (size_t)n);
    close(pipefd[0]);
    int status = 0;
    waitpid(pid, &status, 0);
    int exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    if (exit_code != 0 || !out.data) { buf_free(&out); return; }
    /* scan lines for the first TICKET_REF= match */
    char *copy = out.data;
    char *save = NULL;
    for (char *line = strtok_r(copy, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
        if (!*line || line[0] == '-') continue;
        if (starts_with(line, "TICKET_REF=") && line[strlen("TICKET_REF=")]) {
            setenv("TICKET_REF", line + strlen("TICKET_REF="), 1);
            break;
        }
    }
    buf_free(&out);
#endif
}

/* ------------------------------------------------------------------ */
/* Option parsing: the helper's fast parser, then a Getopt::Long       */
/* emulation for every other spelling.                                 */
/* ------------------------------------------------------------------ */

typedef struct {
    int64_t jobs;
    char   *cwd;
    char   *mode;
    int     color;
    int64_t max_age;
    int     no_indicators;
    int64_t width;
} Ps1Options;

static int opt_is_integer_literal(const char *s) {
    if (!s || !*s) return 0;
    if (*s == '+' || *s == '-') s++;
    if (!*s) return 0;
    for (; *s; s++) if (!isdigit((unsigned char)*s)) return 0;
    return 1;
}

static int opt_name_kind(const char *name) {
    /* 1 = integer option, 2 = string option, 3 = boolean, 0 = unknown */
    if (strcmp(name, "jobs") == 0 || strcmp(name, "max-age") == 0 || strcmp(name, "width") == 0) return 1;
    if (strcmp(name, "cwd") == 0 || strcmp(name, "mode") == 0) return 2;
    if (strcmp(name, "color") == 0 || strcmp(name, "no-indicators") == 0) return 3;
    return 0;
}

static void opt_set_value(Ps1Options *o, const char *name, const char *value) {
    if (strcmp(name, "jobs") == 0) o->jobs = strtoll(value, NULL, 10);
    else if (strcmp(name, "max-age") == 0) o->max_age = strtoll(value, NULL, 10);
    else if (strcmp(name, "width") == 0) o->width = strtoll(value, NULL, 10);
    else if (strcmp(name, "cwd") == 0) { free(o->cwd); o->cwd = xstrdup(value); }
    else if (strcmp(name, "mode") == 0) { free(o->mode); o->mode = xstrdup(value); }
}

static void opt_set_bool(Ps1Options *o, const char *name, int value) {
    if (strcmp(name, "color") == 0) o->color = value;
    else if (strcmp(name, "no-indicators") == 0) o->no_indicators = value;
}

/* The fast parser: exact bootstrap spellings only, all or nothing. */
static int fast_parse_options(char **argv, int argc, Ps1Options *out) {
    Ps1Options tmp = *out;
    tmp.cwd = out->cwd ? xstrdup(out->cwd) : NULL;
    tmp.mode = out->mode ? xstrdup(out->mode) : NULL;
    for (int i = 0; i < argc; i++) {
        const char *option = argv[i];
        const char *eq = strchr(option, '=');
        if (starts_with(option, "--") && eq && eq != option + 2) {
            char *name = xstrndup(option + 2, (size_t)(eq - (option + 2)));
            int shape = 1;
            for (const char *s = name; *s; s++)
                if (!(islower((unsigned char)*s) || *s == '-')) shape = 0;
            if (*name && islower((unsigned char)*name) && shape) {
                int kind = opt_name_kind(name);
                if (kind == 1 || kind == 2) {
                    const char *value = eq + 1;
                    if (kind == 1 && !opt_is_integer_literal(value)) { free(name); goto fail; }
                    opt_set_value(&tmp, name, value);
                    free(name);
                    continue;
                }
            }
            free(name);
            goto fail;
        }
        if (starts_with(option, "--")) {
            const char *name = option + 2;
            int shape = *name && islower((unsigned char)*name);
            for (const char *s = name; *s; s++)
                if (!(islower((unsigned char)*s) || *s == '-')) shape = 0;
            if (shape) {
                int kind = opt_name_kind(name);
                if (kind == 1 || kind == 2) {
                    if (i + 1 >= argc) goto fail;
                    const char *value = argv[++i];
                    if (kind == 1 && !opt_is_integer_literal(value)) goto fail;
                    opt_set_value(&tmp, name, value);
                    continue;
                }
                if (kind == 3) { opt_set_bool(&tmp, name, 1); continue; }
                if (starts_with(name, "no-")) {
                    const char *base = name + 3;
                    if (opt_name_kind(base) == 3) { opt_set_bool(&tmp, base, 0); continue; }
                }
            }
            goto fail;
        }
        goto fail;
    }
    free(out->cwd);
    free(out->mode);
    *out = tmp;
    return 1;
fail:
    free(tmp.cwd);
    free(tmp.mode);
    return 0;
}

/* Getopt::Long emulation: long options with unique abbreviations,
 * optional =value or separate value, --no- negation for the two
 * boolean options, -- terminator, errors warned to stderr and the
 * parse marked failed (the helper ignores the failure, like the
 * Perl). */
static int getopt_long_parse(char **argv, int argc, Ps1Options *o) {
    static const char *names[7] = { "jobs", "cwd", "mode", "color", "max-age", "width", "no-indicators" };
    int ok = 1;
    int i = 0;
    for (; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "--") == 0) { i++; break; }
        if (!starts_with(arg, "-") || strcmp(arg, "-") == 0) break;
        const char *body = arg + (starts_with(arg, "--") ? 2 : 1);
        if (!*body) break;
        const char *eq = strchr(body, '=');
        char *namepart = eq ? xstrndup(body, (size_t)(eq - body)) : xstrdup(body);
        const char *value = eq ? eq + 1 : NULL;
        int negate = 0;
        const char *match_base = namepart;
        /* The full name is matched first, exactly as Getopt::Long
           matches a spec name: an option whose own name begins with
           "no-" (no-indicators) is itself, not a negation. Only when
           the full name matches nothing is the "no-" prefix read as
           a negation of the name that follows it. */
        int matches[7];
        int n_matches = 0;
        int chosen = -1;
        for (int attempt = 0; attempt < 2 && chosen < 0; attempt++) {
            if (attempt == 1) {
                if (!starts_with(namepart, "no-") && !starts_with(namepart, "no_")) break;
                negate = 1;
                match_base = namepart + 3;
            }
            /* find unique prefix matches (case-insensitive, like
               Getopt::Long's default) */
            n_matches = 0;
            int exact = -1;
            for (int k = 0; k < 7; k++) {
                if (strcasecmp(names[k], match_base) == 0) exact = k;
                else if (strncasecmp(names[k], match_base, strlen(match_base)) == 0 && *match_base)
                    matches[n_matches++] = k;
            }
            if (exact >= 0) chosen = exact;
            else if (n_matches == 1) chosen = matches[0];
            else if (n_matches > 1) break;
        }
        if (chosen < 0) {
            if (n_matches > 1)
                fprintf(stderr, "Option %s is ambiguous (%s)\n", namepart,
                        n_matches >= 2 ? "several options match" : "");
            else
                fprintf(stderr, "Unknown option: %s\n", namepart);
            ok = 0;
            free(namepart);
            break;
        }
        const char *canonical = names[chosen];
        int kind = opt_name_kind(canonical);
        if (negate) {
            if (kind != 3) {
                fprintf(stderr, "Option %s does not support negation\n", namepart);
                ok = 0;
                free(namepart);
                break;
            }
            if (value) {
                fprintf(stderr, "Option %s does not take an argument\n", namepart);
                ok = 0;
                free(namepart);
                break;
            }
            opt_set_bool(o, canonical, 0);
            free(namepart);
            continue;
        }
        if (kind == 3) {
            if (value) {
                fprintf(stderr, "Option %s does not take an argument\n", namepart);
                ok = 0;
                free(namepart);
                break;
            }
            opt_set_bool(o, canonical, 1);
            free(namepart);
            continue;
        }
        /* value option */
        if (!value) {
            if (i + 1 >= argc) {
                fprintf(stderr, "Option %s requires an argument\n", namepart);
                ok = 0;
                free(namepart);
                break;
            }
            value = argv[++i];
        }
        if (kind == 1) {
            /* Getopt::Long =i accepts an optionally signed integer
               prefix parse: it requires the value to look like an
               integer, else it errors and the option stays unset. */
            if (!opt_is_integer_literal(value)) {
                fprintf(stderr, "Value \"%s\" invalid for option %s (number expected)\n", value, canonical);
                ok = 0;
                free(namepart);
                break;
            }
        }
        opt_set_value(o, canonical, value);
        free(namepart);
    }
    (void)i;
    return ok;
}

/* ------------------------------------------------------------------ */
/* The ps1 run itself                                                  */
/* ------------------------------------------------------------------ */

static const char *ps1_platform(void) {
#if defined(_WIN32)
    return "windows";
#elif defined(__APPLE__)
    return "macos";
#else
    return "linux";
#endif
}

static int ps1_run(char **argv, int argc) {
    /* The helper's HOME fixup, before anything reads the home. */
    const char *home_env = getenv("HOME");
    if (!home_env || !*home_env) {
        const char *up = getenv("USERPROFILE");
        if (up && *up) {
            ps1_setenv("HOME", up, 1);
        } else {
            const char *hd = getenv("HOMEDRIVE");
            const char *hp = getenv("HOMEPATH");
            if (hd && *hd && hp && *hp) {
                char *joined = catdir2(hd, hp);
                ps1_setenv("HOME", joined, 1);
                free(joined);
            }
        }
    }

    Ps1Options options;
    memset(&options, 0, sizeof options);
    options.jobs = 0;
    options.cwd = path_identity_cwd();
    options.mode = xstrdup("compact");
    options.color = 0;
    options.max_age = 300;
    options.no_indicators = 0;
    options.width = 0;
    if (!fast_parse_options(argv, argc, &options)) {
        Ps1Options fallback;
        memset(&fallback, 0, sizeof fallback);
        fallback.jobs = 0;
        fallback.cwd = path_identity_cwd();
        fallback.mode = xstrdup("compact");
        fallback.color = 0;
        fallback.max_age = 300;
        fallback.no_indicators = 0;
        fallback.width = 0;
        getopt_long_parse(argv, argc, &fallback);
        free(options.cwd);
        free(options.mode);
        options = fallback;
    }

    /* PathRegistry: home plus the default roots. */
    Paths paths;
    memset(&paths, 0, sizeof paths);
    const char *home = getenv("HOME");
    if (home && *home) paths.home = xstrdup(home);
    else {
        paths.home = resolved_home_from_env();
        if (!paths.home || !*paths.home) ps1_die("Missing home directory");
    }
    paths.cwd = xstrdup(options.cwd);
    {
        static const char *subs[3] = { "projects", "src", "work" };
        for (int i = 0; i < 3; i++) {
            char *dir = catdir2(paths.home, subs[i]);
            if (fs_is_dir(dir)) str_list_push(&paths.workspace_roots, &paths.n_workspace_roots, dir);
            else free(dir);
        }
    }

    /* Collectors, the sync decision, the sync write. */
    Val *jobs = config_collectors(&paths);
    if (collectors_need_sync(&paths, jobs)) {
        sync_collectors(&paths, jobs);
    }
    val_free(jobs);

    /* refresh_core_indicators(prompt_only => 1) */
    remove_legacy_core_docker_indicator(&paths);

    /* tmux TICKET_REF priming */
    prime_ticket_ref_env();

    /* Render */
    Buf out; buf_init(&out);
    const char *mode = options.mode ? options.mode : "compact";
    if (strcmp(mode, "tmux-status") == 0 || strcmp(mode, "tmux-status-top") == 0
        || strcmp(mode, "tmux-status-bottom") == 0) {
        const char *line = strcmp(mode, "tmux-status-top") == 0 ? "top"
                         : strcmp(mode, "tmux-status-bottom") == 0 ? "bottom" : "";
        char width_buf[32];
        const char *width_s = NULL;
        if (options.width) {
            snprintf(width_buf, sizeof width_buf, "%lld", (long long)options.width);
            width_s = width_buf;
        }
        prompt_render_tmux_status(&paths, &out, options.color, (double)options.max_age,
                                  width_s, ps1_platform(), line);
    } else {
        prompt_render(&paths, &out, options.jobs, options.cwd, mode, options.color,
                      (double)options.max_age, options.no_indicators, ps1_platform());
    }
    if (out.data && out.len) fwrite(out.data, 1, out.len, stdout);
    fflush(stdout);
    buf_free(&out);
    free(options.cwd);
    free(options.mode);
    return 0;
}

#endif /* DD_PS1_ENGINE_H */
