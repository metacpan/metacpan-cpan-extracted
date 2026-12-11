/* SPDX-License-Identifier: MIT */
/*
 * steriol_core.h - the Perl-free core of Steriol's XS backend.
 *
 * Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License.
 *
 * Written from the Steriol specification (Steriol::Spec) and the pure-Perl
 * reference implementation; no code is taken from any other project.
 *
 * What is here works on bytes only, never on Perl values:
 *   - varints (any length on the wire; native up to 64 bits here),
 *   - strict UTF-8 validation (shortest forms, no surrogates, at most
 *     U+10FFFF), single-threaded and, for long strings, in parallel,
 *   - the largest byte of a string, copied in the same pass (NEON or SSE2
 *     where the compiler has them), for the encoder's check of text,
 *   - an open-addressing map from 64-bit keys to small records,
 *   - a map from byte strings (held elsewhere, by offset) to offsets,
 *   - a lazily started pool of worker threads.
 *
 * Define STERIOL_NO_THREADS to build without pthreads: the parallel paths
 * then run on the calling thread.
 */
#ifndef STERIOL_CORE_H
#define STERIOL_CORE_H

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(__aarch64__) && defined(__ARM_NEON)
#  include <arm_neon.h>
#  define STL_NEON 1
#elif defined(__SSE2__)
#  include <emmintrin.h>
#  define STL_SSE2 1
#endif

#ifndef STERIOL_NO_THREADS
#  include <pthread.h>
#  include <unistd.h>
#endif

#if defined(__GNUC__) || defined(__clang__)
#  define STL_LIKELY(x)   __builtin_expect(!!(x), 1)
#  define STL_UNLIKELY(x) __builtin_expect(!!(x), 0)
#  define STL_INLINE      static inline __attribute__((always_inline))
#else
#  define STL_LIKELY(x)   (x)
#  define STL_UNLIKELY(x) (x)
#  define STL_INLINE      static inline
#endif

/* ------------------------------------------------------------------ */
/* Varints                                                            */
/* ------------------------------------------------------------------ */

#define STL_VARINT_MAX 10  /* bytes of a 64-bit varint */

/* Writes the shortest varint of v at d; returns the end. */
STL_INLINE unsigned char *
stl_varint_put(unsigned char *d, uint64_t v)
{
    while (v >= 0x80) {
        *d++ = (unsigned char)(v | 0x80);
        v >>= 7;
    }
    *d++ = (unsigned char)v;
    return d;
}

STL_INLINE int
stl_varint_len(uint64_t v)
{
    int n = 1;
    while (v >= 0x80) { v >>= 7; n++; }
    return n;
}

enum {
    STL_VI_OK = 0,
    STL_VI_TRUNCATED,   /* runs past the end */
    STL_VI_OVERLONG,    /* more than one byte, last byte 0 */
    STL_VI_BIG          /* valid, but above 2**64 - 1 */
};

/* Reads a varint at *pp (before end). On STL_VI_OK, *out holds the value
 * and *pp is past it. On STL_VI_BIG, *pp is past it and *out is unset. */
STL_INLINE int
stl_varint_get(const unsigned char **pp, const unsigned char *end, uint64_t *out)
{
    const unsigned char *p = *pp;
    uint64_t v;
    unsigned shift;
    const unsigned char *start = p;
    if (STL_UNLIKELY(p >= end)) return STL_VI_TRUNCATED;
    if (STL_LIKELY(*p < 0x80)) { *out = *p; *pp = p + 1; return STL_VI_OK; }
    v = 0; shift = 0;
    for (;;) {
        unsigned char b;
        if (STL_UNLIKELY(p >= end)) return STL_VI_TRUNCATED;
        b = *p++;
        if (!(b & 0x80)) {
            if (b == 0) return STL_VI_OVERLONG;
            if (shift > 63 || (shift == 63 && b > 1)) {
                *pp = p;
                return STL_VI_BIG;
            }
            v |= (uint64_t)b << shift;
            break;
        }
        if (shift < 64) v |= (uint64_t)(b & 0x7f) << shift;
        shift += 7;
    }
    (void)start;
    *out = v; *pp = p;
    return STL_VI_OK;
}

/* Skips a varint of any length; returns the status as stl_varint_get. */
STL_INLINE int
stl_varint_skip(const unsigned char **pp, const unsigned char *end)
{
    const unsigned char *p = *pp;
    const unsigned char *start = p;
    for (;;) {
        if (p >= end) return STL_VI_TRUNCATED;
        if (!(*p++ & 0x80)) break;
    }
    if (p - start > 1 && p[-1] == 0) return STL_VI_OVERLONG;
    *pp = p;
    return STL_VI_OK;
}

/* The varint of the unsigned integer m * 2**shift, m != 0. */
static unsigned char *
stl_varint_put_shifted(unsigned char *d, uint64_t m, unsigned shift)
{
    unsigned bits = 64;
    unsigned total, j;
    while (bits > 1 && !(m >> (bits - 1))) bits--;
    total = bits + shift;
    for (j = 0; j < total; j += 7) {
        unsigned b = 0, k;
        for (k = 0; k < 7; k++) {
            unsigned bit = j + k;
            if (bit >= shift && bit - shift < 64 && ((m >> (bit - shift)) & 1)) b |= 1u << k;
        }
        if (j + 7 < total) b |= 0x80;
        *d++ = (unsigned char)b;
    }
    return d;
}

STL_INLINE unsigned
stl_varint_len_shifted(uint64_t m, unsigned shift)
{
    unsigned bits = 64;
    while (bits > 1 && !(m >> (bits - 1))) bits--;
    return (bits + shift + 6) / 7;
}

/* ------------------------------------------------------------------ */
/* Strict UTF-8                                                       */
/* ------------------------------------------------------------------ */

/* Validates n bytes. Returns 1 when they are strict UTF-8, else 0 with
 * *bad set to the offset of the first byte of the first invalid
 * sequence (as the reference decoder reports it). */
static int
stl_utf8_valid(const unsigned char *s, size_t n, size_t *bad)
{
    const unsigned char *p = s, *end = s + n;
    while (p < end) {
        unsigned char c;
        /* ASCII runs, eight bytes at a time */
        while (end - p >= 8) {
            uint64_t w;
            memcpy(&w, p, 8);
            if (w & UINT64_C(0x8080808080808080)) break;
            p += 8;
        }
        while (p < end && *p < 0x80) p++;
        if (p >= end) break;
        c = *p;
        if (c >= 0xC2 && c <= 0xDF) {
            if (end - p < 2 || (p[1] & 0xC0) != 0x80) goto fail;
            p += 2;
        }
        else if (c >= 0xE0 && c <= 0xEF) {
            unsigned char lo = 0x80, hi = 0xBF;
            if (c == 0xE0) lo = 0xA0;
            else if (c == 0xED) hi = 0x9F;
            if (end - p < 3 || p[1] < lo || p[1] > hi || (p[2] & 0xC0) != 0x80) goto fail;
            p += 3;
        }
        else if (c >= 0xF0 && c <= 0xF4) {
            unsigned char lo = 0x80, hi = 0xBF;
            if (c == 0xF0) lo = 0x90;
            else if (c == 0xF4) hi = 0x8F;
            if (end - p < 4 || p[1] < lo || p[1] > hi || (p[2] & 0xC0) != 0x80
                || (p[3] & 0xC0) != 0x80) goto fail;
            p += 4;
        }
        else goto fail;
    }
    return 1;
fail:
    if (bad) *bad = (size_t)(p - s);
    return 0;
}

/* Whether any byte is >= 0x80. */
STL_INLINE int
stl_has_high(const unsigned char *p, size_t n)
{
    const unsigned char *end = p + n;
    while (end - p >= 8) {
        uint64_t w;
        memcpy(&w, p, 8);
        if (w & UINT64_C(0x8080808080808080)) return 1;
        p += 8;
    }
    while (p < end) if (*p++ & 0x80) return 1;
    return 0;
}

/* The largest byte of n bytes at s; when d is not NULL, the bytes are also
 * copied there, in the same pass (one trip through memory, not two). */
static unsigned char
stl_max_copy(unsigned char *d, const unsigned char *s, size_t n)
{
    size_t i = 0;
    unsigned char m = 0;
#if defined(STL_NEON)
    if (n >= 64) {
        uint8x16_t m0 = vdupq_n_u8(0), m1 = m0, m2 = m0, m3 = m0;
        for (; n - i >= 64; i += 64) {
            uint8x16_t a = vld1q_u8(s + i), b = vld1q_u8(s + i + 16);
            uint8x16_t c = vld1q_u8(s + i + 32), e = vld1q_u8(s + i + 48);
            if (d) {
                vst1q_u8(d + i, a); vst1q_u8(d + i + 16, b);
                vst1q_u8(d + i + 32, c); vst1q_u8(d + i + 48, e);
            }
            m0 = vmaxq_u8(m0, a); m1 = vmaxq_u8(m1, b);
            m2 = vmaxq_u8(m2, c); m3 = vmaxq_u8(m3, e);
        }
        m = vmaxvq_u8(vmaxq_u8(vmaxq_u8(m0, m1), vmaxq_u8(m2, m3)));
    }
#elif defined(STL_SSE2)
    if (n >= 64) {
        __m128i m0 = _mm_setzero_si128(), m1 = m0, m2 = m0, m3 = m0, x;
        unsigned char t[16];
        int k;
        for (; n - i >= 64; i += 64) {
            __m128i a = _mm_loadu_si128((const __m128i *)(s + i));
            __m128i b = _mm_loadu_si128((const __m128i *)(s + i + 16));
            __m128i c = _mm_loadu_si128((const __m128i *)(s + i + 32));
            __m128i e = _mm_loadu_si128((const __m128i *)(s + i + 48));
            if (d) {
                _mm_storeu_si128((__m128i *)(d + i), a);
                _mm_storeu_si128((__m128i *)(d + i + 16), b);
                _mm_storeu_si128((__m128i *)(d + i + 32), c);
                _mm_storeu_si128((__m128i *)(d + i + 48), e);
            }
            m0 = _mm_max_epu8(m0, a); m1 = _mm_max_epu8(m1, b);
            m2 = _mm_max_epu8(m2, c); m3 = _mm_max_epu8(m3, e);
        }
        x = _mm_max_epu8(_mm_max_epu8(m0, m1), _mm_max_epu8(m2, m3));
        _mm_storeu_si128((__m128i *)t, x);
        for (k = 0; k < 16; k++) if (t[k] > m) m = t[k];
    }
#else
    if (d) memcpy(d, s, n);
    d = NULL;
#endif
    if (d) for (; i < n; i++) { d[i] = s[i]; if (s[i] > m) m = s[i]; }
    else for (; i < n; i++) if (s[i] > m) m = s[i];
    return m;
}

/* For UTF-8 that Perl made: whether it holds no surrogate and no code
 * point above U+10FFFF, the only things Perl allows that UTF-8 does not.
 * Both start with a byte of 0xED or above, which is rare in text: when
 * the largest byte (m, from stl_max_copy) is below, all is well. */
static int
stl_perl_utf8_ok_m(const unsigned char *s, size_t n, unsigned char m)
{
    size_t i;
    if (m < 0xED) return 1;
    for (i = 0; i < n; i++) {
        /* ED A0..BF is a surrogate, F4 90.. and F5.. are above */
        if (s[i] < 0xED) continue;
        if (s[i] == 0xED) { if (i + 1 < n && s[i + 1] >= 0xA0) return 0; }
        else if (s[i] >= 0xF5 || (s[i] == 0xF4 && i + 1 < n && s[i + 1] >= 0x90)) return 0;
    }
    return 1;
}

STL_INLINE int
stl_perl_utf8_ok(const unsigned char *s, size_t n)
{
    return stl_perl_utf8_ok_m(s, n, stl_max_copy(NULL, s, n));
}

/* The number of characters of valid UTF-8. */
STL_INLINE size_t
stl_utf8_chars(const unsigned char *p, size_t n)
{
    size_t c = 0, i;
    for (i = 0; i < n; i++) c += (p[i] & 0xC0) != 0x80;
    return c;
}

/* ------------------------------------------------------------------ */
/* A map from nonzero 64-bit keys to records                          */
/* ------------------------------------------------------------------ */

typedef struct {
    uint64_t key;      /* 0: empty */
    uint32_t a, b;     /* encoder: count, strong; decoder: kind */
    uint64_t c;        /* encoder: offset */
    void    *p;        /* decoder: the value */
    uint32_t d;        /* encoder: on the stack (rud1) */
} stl_ent;

typedef struct {
    stl_ent *t;
    size_t   cap, used;  /* cap: a power of 2 */
} stl_map;

STL_INLINE size_t
stl_hash64(uint64_t k)
{
    k ^= k >> 33;
    k *= UINT64_C(0xff51afd7ed558ccd);
    k ^= k >> 33;
    return (size_t)k;
}

static void
stl_map_free(stl_map *m)
{
    free(m->t);
    m->t = NULL; m->cap = m->used = 0;
}

static int
stl_map_grow(stl_map *m)
{
    size_t ncap = m->cap ? m->cap * 2 : 64, i;
    stl_ent *nt = (stl_ent *)calloc(ncap, sizeof(stl_ent));
    if (!nt) return 0;
    for (i = 0; i < m->cap; i++) {
        if (m->t[i].key) {
            size_t j = stl_hash64(m->t[i].key) & (ncap - 1);
            while (nt[j].key) j = (j + 1) & (ncap - 1);
            nt[j] = m->t[i];
        }
    }
    free(m->t);
    m->t = nt; m->cap = ncap;
    return 1;
}

/* The record of key, or NULL. */
STL_INLINE stl_ent *
stl_map_find(const stl_map *m, uint64_t key)
{
    size_t j;
    if (!m->cap || !key) return NULL;    /* 0 marks an empty record */
    j = stl_hash64(key) & (m->cap - 1);
    for (;;) {
        stl_ent *e = &m->t[j];
        if (e->key == key) return e;
        if (!e->key) return NULL;
        j = (j + 1) & (m->cap - 1);
    }
}

/* The record of key, made (zeroed) when new; NULL when out of memory. */
static stl_ent *
stl_map_get(stl_map *m, uint64_t key)
{
    size_t j;
    stl_ent *e;
    if ((m->used + 1) * 4 > m->cap * 3 && !stl_map_grow(m)) return NULL;
    j = stl_hash64(key) & (m->cap - 1);
    for (;;) {
        e = &m->t[j];
        if (e->key == key) return e;
        if (!e->key) break;
        j = (j + 1) & (m->cap - 1);
    }
    memset(e, 0, sizeof *e);
    e->key = key;
    m->used++;
    return e;
}

/* ------------------------------------------------------------------ */
/* A map from byte strings to offsets                                 */
/* ------------------------------------------------------------------ */

/* The strings themselves live in one buffer that only grows (the
 * encoder's output): a record holds the position of the bytes there. */
typedef struct {
    uint64_t hash;     /* 0: empty */
    size_t   pos, len; /* where the bytes are in the base buffer */
    uint64_t off;      /* the document offset to refer to */
    uint32_t flag;     /* 1: text */
} stl_sent;

typedef struct {
    stl_sent *t;
    size_t    cap, used;
} stl_smap;

STL_INLINE uint64_t
stl_hash_bytes(const unsigned char *p, size_t n, uint32_t flag)
{
    uint64_t h = UINT64_C(0xcbf29ce484222325) ^ flag;
    size_t i = 0;
    while (n - i >= 8) {
        uint64_t w;
        memcpy(&w, p + i, 8);
        h ^= w;
        h *= UINT64_C(0x100000001b3);
        h ^= h >> 29;
        i += 8;
    }
    for (; i < n; i++) { h ^= p[i]; h *= UINT64_C(0x100000001b3); }
    h ^= n;
    h ^= h >> 31;
    return h | 1;
}

static void
stl_smap_free(stl_smap *m)
{
    free(m->t);
    m->t = NULL; m->cap = m->used = 0;
}

static int
stl_smap_grow(stl_smap *m)
{
    size_t ncap = m->cap ? m->cap * 2 : 64, i;
    stl_sent *nt = (stl_sent *)calloc(ncap, sizeof(stl_sent));
    if (!nt) return 0;
    for (i = 0; i < m->cap; i++) {
        if (m->t[i].hash) {
            size_t j = (size_t)m->t[i].hash & (ncap - 1);
            while (nt[j].hash) j = (j + 1) & (ncap - 1);
            nt[j] = m->t[i];
        }
    }
    free(m->t);
    m->t = nt; m->cap = ncap;
    return 1;
}

/* Finds the string (p, n, flag) whose bytes lie in base; returns its
 * record, or NULL. With add, a missing string gets a new record whose
 * pos, len and off the caller fills in (hash set, off 0). *oom is set
 * when memory runs out. */
static stl_sent *
stl_smap_lookup(stl_smap *m, const unsigned char *base, const unsigned char *p, size_t n,
                uint32_t flag, int add, int *oom)
{
    uint64_t h = stl_hash_bytes(p, n, flag);
    size_t j;
    if (add && (m->used + 1) * 4 > m->cap * 3 && !stl_smap_grow(m)) { *oom = 1; return NULL; }
    if (!m->cap) return NULL;
    j = (size_t)h & (m->cap - 1);
    for (;;) {
        stl_sent *e = &m->t[j];
        if (!e->hash) {
            if (!add) return NULL;
            e->hash = h; e->len = n; e->flag = flag; e->off = 0; e->pos = 0;
            m->used++;
            return e;
        }
        if (e->hash == h && e->len == n && e->flag == flag && e->off
            && memcmp(base + e->pos, p, n) == 0) return e;
        j = (j + 1) & (m->cap - 1);
    }
}

/* ------------------------------------------------------------------ */
/* Worker threads                                                     */
/* ------------------------------------------------------------------ */

/* A job is fn(ctx, i) for i in 0 .. n-1, spread over the pool and the
 * calling thread. The pool starts on first use and lives as long as the
 * process; its threads only ever see byte buffers. */

typedef void (*stl_task_fn)(void *ctx, size_t i);

#define STL_MAX_THREADS 16

#ifndef STERIOL_NO_THREADS

typedef struct {
    pthread_mutex_t mu;
    pthread_cond_t  work, done;
    int             started, nthreads;
    stl_task_fn     fn;
    void           *ctx;
    size_t          n, next, finished;
    unsigned long   gen;
    pthread_mutex_t job_mu;   /* one job at a time */
} stl_pool_t;

static stl_pool_t stl_pool = {
    PTHREAD_MUTEX_INITIALIZER, PTHREAD_COND_INITIALIZER, PTHREAD_COND_INITIALIZER,
    0, 0, NULL, NULL, 0, 0, 0, 0, PTHREAD_MUTEX_INITIALIZER
};

static void *
stl_worker(void *arg)
{
    stl_pool_t *P = (stl_pool_t *)arg;
    unsigned long seen = 0;
    pthread_mutex_lock(&P->mu);
    for (;;) {
        while (P->gen == seen || P->next >= P->n) {
            if (P->gen != seen && P->next >= P->n) seen = P->gen;
            pthread_cond_wait(&P->work, &P->mu);
        }
        while (P->next < P->n) {
            size_t i = P->next++;
            stl_task_fn fn = P->fn;
            void *ctx = P->ctx;
            pthread_mutex_unlock(&P->mu);
            fn(ctx, i);
            pthread_mutex_lock(&P->mu);
            if (++P->finished == P->n) pthread_cond_broadcast(&P->done);
        }
        seen = P->gen;
    }
    return NULL;
}

static int
stl_ncpu(void)
{
    long n = -1;
#  ifdef _SC_NPROCESSORS_ONLN
    n = sysconf(_SC_NPROCESSORS_ONLN);
#  endif
    if (n < 1) n = 1;
    if (n > STL_MAX_THREADS) n = STL_MAX_THREADS;
    return (int)n;
}

/* In a forked child-process only the forking thread lives: the pool
 * starts afresh, its locks new (another thread may have held them). */
static void
stl_pool_after_fork(void)
{
    stl_pool_t *P = &stl_pool;
    pthread_mutex_init(&P->mu, NULL);
    pthread_mutex_init(&P->job_mu, NULL);
    pthread_cond_init(&P->work, NULL);
    pthread_cond_init(&P->done, NULL);
    P->nthreads = 0;
    P->n = P->next = P->finished = 0;
}

/* Starts up to want - 1 workers (the caller is the last one). */
static int
stl_pool_start(int want)
{
    stl_pool_t *P = &stl_pool;
    pthread_mutex_lock(&P->mu);
    if (!P->started) pthread_atfork(NULL, NULL, stl_pool_after_fork);
    while (P->nthreads < want - 1 && P->nthreads < STL_MAX_THREADS - 1) {
        pthread_t t;
        pthread_attr_t at;
        pthread_attr_init(&at);
        pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
        pthread_attr_setstacksize(&at, 64 * 1024);
        if (pthread_create(&t, &at, stl_worker, P) != 0) { pthread_attr_destroy(&at); break; }
        pthread_attr_destroy(&at);
        P->nthreads++;
    }
    P->started = 1;
    pthread_mutex_unlock(&P->mu);
    return P->nthreads + 1;
}

/* Runs fn(ctx, 0 .. n-1) with up to `threads` threads in all. */
static void
stl_parallel(int threads, stl_task_fn fn, void *ctx, size_t n)
{
    stl_pool_t *P = &stl_pool;
    size_t i;
    if (threads <= 1 || n <= 1 || pthread_mutex_trylock(&P->job_mu) != 0) {
        for (i = 0; i < n; i++) fn(ctx, i);
        return;
    }
    stl_pool_start(threads);
    pthread_mutex_lock(&P->mu);
    P->fn = fn; P->ctx = ctx; P->n = n; P->next = 0; P->finished = 0; P->gen++;
    pthread_cond_broadcast(&P->work);
    while (P->next < P->n) {
        size_t k = P->next++;
        pthread_mutex_unlock(&P->mu);
        fn(ctx, k);
        pthread_mutex_lock(&P->mu);
        if (++P->finished == P->n) pthread_cond_broadcast(&P->done);
    }
    while (P->finished < P->n) pthread_cond_wait(&P->done, &P->mu);
    P->n = 0;
    pthread_mutex_unlock(&P->mu);
    pthread_mutex_unlock(&P->job_mu);
}

#else  /* STERIOL_NO_THREADS */

static int stl_ncpu(void) { return 1; }

static void
stl_parallel(int threads, stl_task_fn fn, void *ctx, size_t n)
{
    size_t i;
    (void)threads;
    for (i = 0; i < n; i++) fn(ctx, i);
}

#endif

/* ------------------------------------------------------------------ */
/* Validating long text in parallel                                   */
/* ------------------------------------------------------------------ */

/* Text at least this long is validated by several threads when threads
 * are allowed; below it one thread is faster. Chosen by measurement (see
 * the report of this release). */
#ifndef STL_PAR_MIN
#  define STL_PAR_MIN ((size_t)1 << 20)
#endif
#define STL_PAR_CHUNK ((size_t)1 << 18)    /* at least this much per thread */

typedef struct {
    const unsigned char *src;
    size_t               n, chunk;
    volatile int         bad;
} stl_pcheck;

/* One chunk: from its first byte that starts a character to the first
 * byte that starts one in the next chunk. A chunk that starts or ends
 * with no such byte within 3 bytes is invalid anyway. */
static void
stl_pcheck_task(void *vctx, size_t i)
{
    stl_pcheck *c = (stl_pcheck *)vctx;
    size_t a = i * c->chunk, b = a + c->chunk;
    int k;
    if (b > c->n) b = c->n;
    for (k = 0; k < 3 && a > 0 && a < c->n && (c->src[a] & 0xC0) == 0x80; k++) a++;
    for (k = 0; k < 3 && b < c->n && (c->src[b] & 0xC0) == 0x80; k++) b++;
    if ((a > 0 && a < c->n && (c->src[a] & 0xC0) == 0x80)
        || (b < c->n && (c->src[b] & 0xC0) == 0x80)
        || (a < b && !stl_utf8_valid(c->src + a, b - a, NULL)))
        c->bad = 1;
}

/* Whether n bytes are strict UTF-8, using up to `threads` threads. */
static int
stl_utf8_check(int threads, const unsigned char *src, size_t n)
{
    stl_pcheck c;
    if (threads < 2 || n < STL_PAR_MIN) return stl_utf8_valid(src, n, NULL);
    if ((size_t)threads > n / STL_PAR_CHUNK) threads = (int)(n / STL_PAR_CHUNK);
    c.src = src; c.n = n; c.bad = 0;
    c.chunk = (n + (size_t)threads - 1) / (size_t)threads;
    stl_parallel(threads, stl_pcheck_task, &c, (size_t)threads);
    return !c.bad;
}

#endif /* STERIOL_CORE_H */
