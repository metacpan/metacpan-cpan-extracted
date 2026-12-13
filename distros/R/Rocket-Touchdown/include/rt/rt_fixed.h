#ifndef RT_FIXED_H
#define RT_FIXED_H

/* The only arithmetic in the engine.
 *
 * Every quantity is Q31.32 in an int64_t: metres, metres a second, newtons,
 * kilograms and radians all fit in +-2^31 with a resolution of 2.3e-10, so
 * there is one format and nothing to rescale.
 *
 * There is no floating point here or in any header that includes this one.
 * That, and not care, is what makes a flight the same on every machine.
 *
 * A product is four 32 bit products and a quotient is long division, which
 * every C compiler computes the same way. Where there is a 128 bit type they
 * are one of each, to the same bits and sooner; -DRT_PORTABLE is without.
 *
 * A product or quotient is the caller's to keep in range. A build with
 * -DRT_CHECKED checks each one against a 128 bit result and aborts on the
 * first that does not fit; the acceptance flights are flown under it. */

#include <stdint.h>

typedef int64_t rt_fx;

#if defined(__SIZEOF_INT128__) && !defined(RT_PORTABLE)
#define RT_WIDE 1
#endif

#define RT_ONE        ((rt_fx)4294967296LL)
#define RT_HALF       ((rt_fx)2147483648LL)
#define RT_I(n)       ((rt_fx)(n) * RT_ONE)

/* n/d for constants, n not negative and below 2^31, rounded to nearest. */
#define RT_Q(n, d)    (((rt_fx)(n) * RT_ONE + (d) / 2) / (d))

#define RT_PI         ((rt_fx)13493037705LL)
#define RT_HALF_PI    ((rt_fx)6746518852LL)
#define RT_DEG(n)     ((rt_fx)(n) * (rt_fx)74961321)

/* The text forms keep six decimals, and a quantity that came in as text goes
 * out as the same text. */
#define RT_MICRO      1000000

#ifdef RT_CHECKED
#include <stdio.h>
#include <stdlib.h>
static void rt_check_die(const char *what, rt_fx a, rt_fx b) {
    fprintf(stderr, "rt: %s of %lld and %lld does not fit\n", what,
            (long long)a, (long long)b);
    abort();
}
#endif

/* A signed shift right that rounds down, spelled so that it does not rest on
 * what the compiler makes of a negative operand. */
static inline rt_fx rt_shr(rt_fx a, int n) {
    return a < 0 ? ~(~a >> n) : a >> n;
}

static inline rt_fx rt_abs(rt_fx a) { return a < 0 ? -a : a; }
static inline rt_fx rt_min(rt_fx a, rt_fx b) { return a < b ? a : b; }
static inline rt_fx rt_max(rt_fx a, rt_fx b) { return a > b ? a : b; }

static inline rt_fx rt_clamp(rt_fx a, rt_fx lo, rt_fx hi) {
    return a < lo ? lo : a > hi ? hi : a;
}

/* The product, rounded to nearest. */
static inline rt_fx rt_mul(rt_fx a, rt_fx b) {
#ifdef RT_CHECKED
    __int128 full = ((__int128)a * b + RT_HALF) >> 32;
    if (full != (__int128)(rt_fx)full) rt_check_die("product", a, b);
#endif
    {
#ifdef RT_WIDE
    return (rt_fx)(uint64_t)((unsigned __int128)((__int128)a * b + RT_HALF) >> 32);
#else
    uint64_t ah = (uint64_t)rt_shr(a, 32), al = (uint64_t)a & 0xffffffffu;
    uint64_t bh = (uint64_t)rt_shr(b, 32), bl = (uint64_t)b & 0xffffffffu;
    return (rt_fx)((ah * bh << 32) + ah * bl + al * bh
                 + ((al * bl + (uint64_t)RT_HALF) >> 32));
#endif
    }
}

/* How far the top bit of a non-zero word is from the top. */
static inline int rt_clz(uint64_t a) {
    int n = 0;
    if (!(a >> 32)) { n += 32; a <<= 32; }
    if (!(a >> 48)) { n += 16; a <<= 16; }
    if (!(a >> 56)) { n += 8;  a <<= 8;  }
    if (!(a >> 60)) { n += 4;  a <<= 4;  }
    if (!(a >> 62)) { n += 2;  a <<= 2;  }
    return n + !(a >> 63);
}

/* The quotient, truncated towards zero; b is never zero. Less than one over
 * anything is one division; without a wide type the rest is long division, as
 * many bits of the fraction at a time as the divisor leaves room for. */
static inline rt_fx rt_div(rt_fx a, rt_fx b) {
    uint64_t n = (uint64_t)rt_abs(a), d = (uint64_t)rt_abs(b), q;
#ifdef RT_CHECKED
    __int128 full = (__int128)a * RT_ONE / (b ? b : 1);
    if (!b || full != (__int128)(rt_fx)full) rt_check_die("quotient", a, b);
#endif
    if (!(n >> 32)) q = (n << 32) / d;
    else {
#ifdef RT_WIDE
        q = (uint64_t)(((unsigned __int128)n << 32) / d);
#else
        uint64_t r = n % d;
        int left = 32, room = rt_clz(d);
        q = n / d;
        while (left) {
            int take = room < left ? room : left;
            r <<= take;
            q = (q << take) | (r / d);
            r %= d;
            left -= take;
        }
#endif
    }
    return (a < 0) != (b < 0) ? -(rt_fx)q : (rt_fx)q;
}

/* The integer square root, exact: Newton from above, four steps from a start
 * that is at most an eighth out, and then down to the floor. */
static inline uint64_t rt_isqrt(uint64_t a) {
    uint64_t x;
    int sh;
    if (!a) return 0;
    sh = rt_clz(a) & ~1;
    x = (((uint64_t)1 << 32) + ((a << sh) >> 32)) >> 1;
    x = (x + (a << sh) / x) >> 1;
    x = (x + (a << sh) / x) >> 1;
    x = (x + (a << sh) / x) >> 1;
    x = (x + (a << sh) / x) >> 1;
    x >>= sh >> 1;
    x -= x >> 32;               /* so that its square fits */
    while (x * x > a) x--;
    return x;
}

/* Square root of a non-negative number, to 32 significant bits. */
static inline rt_fx rt_sqrt(rt_fx a) {
    int up;
    if (a <= 0) return 0;
    up = rt_clz((uint64_t)a) & ~1;
    if (up > 32) up = 32;
    return (rt_fx)(rt_isqrt((uint64_t)a << up) << ((32 - up) >> 1));
}

/* sqrt(x^2 + y^2), to 30 significant bits and with nothing to overflow, and
 * the direction, which is up when there is none. */
static inline rt_fx rt_unit(rt_fx x, rt_fx y, rt_fx *ex, rt_fx *ey) {
    uint64_t a = (uint64_t)rt_abs(x), b = (uint64_t)rt_abs(y), n;
    uint64_t top = a > b ? a : b;
    int sh;
    *ex = 0; *ey = RT_ONE;
    if (!top) return 0;
    sh = rt_clz(top) - 33;
    if (sh >= 0) { a <<= sh; b <<= sh; }
    else { a >>= -sh; b >>= -sh; }
    n = rt_isqrt(a * a + b * b);
    a = (a << 32) / n;
    b = (b << 32) / n;
    *ex = x < 0 ? -(rt_fx)a : (rt_fx)a;
    *ey = y < 0 ? -(rt_fx)b : (rt_fx)b;
    return (rt_fx)(sh >= 0 ? n >> sh : n << -sh);
}

static inline rt_fx rt_hypot(rt_fx x, rt_fx y) {
    rt_fx ex, ey;
    return rt_unit(x, y, &ex, &ey);
}

/* The same of three: up, when there is no direction. */
static inline rt_fx rt_unit3(rt_fx x, rt_fx y, rt_fx z, rt_fx *ex, rt_fx *ey, rt_fx *ez) {
    rt_fx hx, hy, h = rt_unit(x, y, &hx, &hy), e, n = rt_unit(h, z, &e, ez);
    *ex = rt_mul(hx, e);
    *ey = rt_mul(hy, e);
    return n;
}

/* Sine and cosine, error below 2e-9 for any angle the vehicle reaches. */
static inline void rt_sincos(rt_fx a, rt_fx *sine, rt_fx *cosine) {
    rt_fx quarter = rt_abs(a) < RT_Q(3, 4) ? 0 : rt_shr(rt_div(a, RT_HALF_PI) + RT_HALF, 32);
    rt_fx r = a - quarter * RT_HALF_PI, q = rt_mul(r, r), s, c;
    s = RT_ONE - rt_mul(q, RT_Q(1, 110));
    s = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 72)), s);
    s = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 42)), s);
    s = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 20)), s);
    s = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 6)), s);
    s = rt_mul(r, s);
    c = RT_ONE - rt_mul(q, RT_Q(1, 90));
    c = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 56)), c);
    c = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 30)), c);
    c = RT_ONE - rt_mul(rt_mul(q, RT_Q(1, 12)), c);
    c = RT_ONE - (rt_mul(q, c) >> 1);
    switch (quarter & 3) {
    case 0:  *sine =  s; *cosine =  c; break;
    case 1:  *sine =  c; *cosine = -s; break;
    case 2:  *sine = -s; *cosine = -c; break;
    default: *sine = -c; *cosine =  s; break;
    }
}

/* The angle whose sine is x/h and cosine is z/h: from straight up, positive
 * to the right. Error below 2e-9. */
static inline rt_fx rt_lean(rt_fx x, rt_fx z) {
    rt_fx ax = rt_abs(x), az = rt_abs(z), t, q, a, base = 0;
    int steep = ax > az;
    if (!ax && !az) return 0;
    t = steep ? rt_div(az, ax) : rt_div(ax, az);
    if (t > RT_Q(267949192, 1000000000)) {      /* tan(15 degrees) */
        rt_fx root3 = RT_Q(1732050808, 1000000000);
        t = rt_div(rt_mul(t, root3) - RT_ONE, root3 + t);
        base = RT_PI / 6;
    }
    q = rt_mul(t, t);
    a = RT_Q(1, 11) - rt_mul(q, RT_Q(1, 13));
    a = RT_Q(1, 9) - rt_mul(q, a);
    a = RT_Q(1, 7) - rt_mul(q, a);
    a = RT_Q(1, 5) - rt_mul(q, a);
    a = RT_Q(1, 3) - rt_mul(q, a);
    a = base + rt_mul(t, RT_ONE - rt_mul(q, a));
    if (steep) a = RT_HALF_PI - a;
    if (z < 0) a = RT_PI - a;
    return x < 0 ? -a : a;
}

/* e^x; x is held to [-22, 20], where the answer fits. */
static inline rt_fx rt_exp(rt_fx x) {
    rt_fx ln2 = (rt_fx)2977044472LL, k, r, e;
    x = rt_clamp(x, RT_I(-22), RT_I(20));
    k = rt_shr(rt_div(x, ln2) + RT_HALF, 32);
    r = x - k * ln2;
    e = RT_ONE + rt_mul(r, RT_Q(1, 10));
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 9)), e);
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 8)), e);
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 7)), e);
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 6)), e);
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 5)), e);
    e = RT_ONE + rt_mul(r >= 0 ? r >> 2 : -(-r >> 2), e);
    e = RT_ONE + rt_mul(rt_mul(r, RT_Q(1, 3)), e);
    e = RT_ONE + rt_mul(r >= 0 ? r >> 1 : -(-r >> 1), e);
    e = RT_ONE + rt_mul(r, e);
    return k < 0 ? e >> -k : e << k;
}

/* ---- decimal text ------------------------------------------------------ */

/* Millionths to Q31.32 and back; each undoes the other. */
static inline rt_fx rt_from_micro(int64_t u) {
    int neg = u < 0;
    uint64_t a = (uint64_t)(neg ? -u : u);
    rt_fx v = (rt_fx)(((a / RT_MICRO) << 32)
            + ((((a % RT_MICRO) << 32) + RT_MICRO / 2) / RT_MICRO));
    return neg ? -v : v;
}

static inline int64_t rt_to_micro(rt_fx v) {
    uint64_t a = (uint64_t)rt_abs(v);
    int64_t u = (int64_t)((a >> 32) * RT_MICRO
              + (((a & 0xffffffffu) * RT_MICRO + (uint64_t)RT_HALF) >> 32));
    return v < 0 ? -u : u;
}

/* Decimal text to Q31.32 with no floating point on the way. Up to nine
 * digits before the point; the fraction is rounded to six. Returns 0 for
 * anything that is not such a number. */
static inline int rt_parse(const char *s, size_t len, rt_fx *out) {
    size_t i = 0, digits = 0, whole;
    int64_t u = 0;
    int neg = 0, round = 0;
    if (i < len && (s[i] == '-' || s[i] == '+')) neg = s[i++] == '-';
    for (; i < len && s[i] >= '0' && s[i] <= '9'; i++) {
        if (++digits > 9) return 0;
        u = u * 10 + (s[i] - '0');
    }
    whole = digits;
    if (i < len && s[i] == '.') {
        for (i++; i < len && s[i] >= '0' && s[i] <= '9'; i++) {
            digits++;
            if (digits <= whole + 6) u = u * 10 + (s[i] - '0');
            else if (digits == whole + 7) round = s[i] >= '5';
        }
    }
    if (i != len || !digits) return 0;
    for (; digits < whole + 6; digits++) u *= 10;
    u += round;
    *out = rt_from_micro(neg ? -u : u);
    return 1;
}

/* ---- chance ------------------------------------------------------------ */

/* xoshiro256** by Blackman and Vigna, seeded through splitmix64. */
typedef struct { uint64_t s[4]; } rt_rng;

static inline uint64_t rt_rng_next(rt_rng *r) {
    uint64_t x = r->s[1] * 5, t = r->s[1] << 17;
    x = (x << 7 | x >> 57) * 9;
    r->s[2] ^= r->s[0];
    r->s[3] ^= r->s[1];
    r->s[1] ^= r->s[2];
    r->s[0] ^= r->s[3];
    r->s[2] ^= t;
    r->s[3] = r->s[3] << 45 | r->s[3] >> 19;
    return x;
}

static inline void rt_rng_seed(rt_rng *r, uint64_t seed) {
    int i;
    for (i = 0; i < 4; i++) {
        uint64_t z = (seed += 0x9e3779b97f4a7c15u);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
        r->s[i] = z ^ (z >> 31);
    }
}

/* Uniform in [lo, hi). */
static inline rt_fx rt_rng_range(rt_rng *r, rt_fx lo, rt_fx hi) {
    return lo + rt_mul(hi - lo, (rt_fx)(rt_rng_next(r) >> 32));
}

/* Near enough normal: mean 0, variance 1, never past +-3. */
static inline rt_fx rt_rng_normal(rt_rng *r) {
    return rt_rng_range(r, -RT_ONE, RT_ONE) + rt_rng_range(r, -RT_ONE, RT_ONE)
         + rt_rng_range(r, -RT_ONE, RT_ONE);
}

/* ---- the fingerprint of a state ---------------------------------------- */

/* 64 bit FNV-1a, a word at a time, low byte first on every machine. */
#define RT_HASH_START ((uint64_t)0xcbf29ce484222325u)

static inline uint64_t rt_hash(uint64_t h, int64_t word) {
    uint64_t w = (uint64_t)word;
    int i;
    for (i = 0; i < 8; i++, w >>= 8) {
        h ^= w & 0xff;
        h *= 0x100000001b3u;
    }
    return h;
}

#endif
