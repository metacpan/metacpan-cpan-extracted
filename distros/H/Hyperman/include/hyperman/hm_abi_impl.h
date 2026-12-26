#ifndef HM_ABI_IMPL_H
#define HM_ABI_IMPL_H

/* Provider side of the public C ABI (hm_abi.h): thin wrappers translating
 * the stable table entries onto the hm_* / hmf_* internals, plus the filled
 * table itself. Consumers reach it via Hyperman::_abi_ptr (xs/abi.xs).
 * Requires hm_future.h and hm_core.h (included before this file). */

/*
 # uncoverable statement
 # uncoverable subroutine */
static void *hm_abi_cur_loop(pTHX) {
    PERL_UNUSED_CONTEXT;
    return (void *)hm_cur_loop; /* # uncoverable statement */
}

/*
 # uncoverable statement
 # uncoverable subroutine */
static void *hm_abi_loop_of_sv(pTHX_ SV *loop_sv) {
    return (void *)hm_loop_from_sv(aTHX_ loop_sv); /* # uncoverable statement */
}

/* Shared wrapper, same caching as psgix.loop: one blessed SV per loop, so a
 * consumer never holds a second independently-destroyed wrapper. */
/*
 # uncoverable statement
 # uncoverable subroutine */
static SV *hm_abi_sv_of_loop(pTHX_ void *vl) {
    hm_loop *loop = (hm_loop *)vl; /* # uncoverable statement */
    return hm_loop_to_sv(aTHX_ loop); /* # uncoverable statement */
}

static void hm_abi_io_watch(pTHX_ void *vl, int fd, int mask,
                            hm_abi_io_cb cb, void *ud) {
    hm_add_io_watch_c(aTHX_ (hm_loop *)vl, fd, mask, cb, ud);
}

static void hm_abi_io_unwatch(pTHX_ void *vl, int fd, int mask) {
    hm_del_io_watch(aTHX_ (hm_loop *)vl, fd, mask);
}

static hm_abi_timer *hm_abi_timer_add(pTHX_ void *vl, double secs,
                                      hm_abi_timer_cb cb, void *ud) {
    PERL_UNUSED_CONTEXT;
    return (hm_abi_timer *)hm_add_timer_watch_c((hm_loop *)vl, secs, cb, ud);
}

static void hm_abi_timer_cancel(pTHX_ void *vl, hm_abi_timer *t) {
    hm_del_timer_watch(aTHX_ (hm_loop *)vl, (hm_tw *)t);
}

static SV *hm_abi_future_new(pTHX) {
    return hmf_new(aTHX_ "Hyperman::Future");
}

static int hm_abi_is_future(pTHX_ SV *sv) {
    return hmf_is_future(aTHX_ sv);
}

/* The C doors never croak over something that is not a future: a croak is
 * a longjmp through the consumer's frames. A non-future reads as -1 from
 * state and is ignored by the rest; is_future is there to ask first. */
static IV hm_abi_future_state(pTHX_ SV *f) {
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!hmf_is_future(aTHX_ f)) return -1;
    return hmf_state(aTHX_ f);
}

static void hm_abi_future_done(pTHX_ SV *f, SV **vals, SSize_t n) {
    if (!hmf_is_future(aTHX_ f) || hmf_state(aTHX_ f) != HMF_PENDING) return; /* # uncoverable condition left count:1 class:ignore_covered_err */
    hmf_settle(aTHX_ f, HMF_DONE, vals, n);
}

static void hm_abi_future_fail(pTHX_ SV *f, SV *err) {
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err
     # uncoverable condition left count:2 class:ignore_covered_err */
    if (!hmf_is_future(aTHX_ f) || hmf_state(aTHX_ f) != HMF_PENDING) return;
    hmf_settle(aTHX_ f, HMF_FAILED, &err, 1);
}

/* on_ready continuation body: unbox the C fn + ud from the closure and call
 * it with the future (ST(0), pushed by the fire queue). */
XS_INTERNAL(hm_xs_abi_ready_cb);
XS_INTERNAL(hm_xs_abi_ready_cb) {
    dXSARGS;
    hm_clos *cl = hm_clos_of(aTHX_ cv);
    hm_abi_ready_cb cb;
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err
     # uncoverable condition left count:2 class:ignore_covered_err */
    if (!cl || items < 1) XSRETURN_EMPTY;
    cb = (hm_abi_ready_cb)INT2PTR(void *, cl->i);
    cb(aTHX_ ST(0), INT2PTR(void *, cl->u));
    XSRETURN_EMPTY;
}

static void hm_abi_future_on_ready(pTHX_ SV *f, hm_abi_ready_cb cb, void *ud) {
    SV *cbsv;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!hmf_is_future(aTHX_ f)) return;
    cbsv = hm_closure(aTHX_ hm_xs_abi_ready_cb, NULL, NULL, NULL, NULL,
                      PTR2IV(cb), PTR2UV(ud));
    hmf_on_ready(aTHX_ f, cbsv);
    SvREFCNT_dec(cbsv);
}

static void hm_abi_run_until(pTHX_ void *vl, SV *f) {
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err
     # uncoverable condition left count:2 class:ignore_covered_err */
    if (f && !hmf_is_future(aTHX_ f)) return;   /* would never become ready */
    hm_loop_run(aTHX_ (hm_loop *)vl, f);
}

static int hm_abi_conn_detach(pTHX_ void *vl, int fd, UV id) {
    return hm_detach(aTHX_ (hm_loop *)vl, fd, id);
}

/* v3: abuse controls. Plain forwards onto the two maps in the Shared::Arena
 * (hm_sa_abuse.h); no pTHX, no SV - the maps are process-global. */
static int  hm_abi_deny_check(const char *ip)            { return hm_sa_deny_check(ip); }
static void hm_abi_deny_add(const char *ip, long ttl)    { hm_sa_deny_add(ip, ttl); }
static void hm_abi_deny_remove(const char *ip)           { hm_sa_deny_remove(ip); }
static int  hm_abi_ratelimit_hit(const void *key, STRLEN klen,
                                 IV limit, IV window, IV *remaining, IV *reset) {
    long rem = 0, rst = 0;
    int ok = hm_sa_ratelimit_hit(key, (size_t)klen, (long)limit, (long)window,
                                 &rem, &rst);
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err */
    if (remaining) *remaining = (IV)rem;
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err */
    if (reset)     *reset     = (IV)rst;
    return ok;
}

/* ---- v5: the bus -------------------------------------------------------- */

static int hm_abi_bus_publish(const char *topic, STRLEN tlen,
                              const char *payload, STRLEN plen) {
    int r = hm_sa_bus_publish(topic, (uint32_t)tlen, payload, (uint32_t)plen);
    return r == HM_BUS_OK ? 1 : r == HM_BUS_LOCAL ? 0 : -1; /* # uncoverable condition left count:2 class:ignore_covered_err */
}

/* The ABI's callback takes pTHX and no sequence; the ring's takes a sequence
 * and no pTHX. This is the shim between them, so the ABI can stay a stable C
 * surface while the ring's internals move. */
typedef struct { hm_abi_bus_cb cb; void *ud; } hm_abi_bus_sub;
static hm_abi_bus_sub hm_abi_bus_subs[HM_BUS_SUBS];

static void hm_abi_bus_trampoline(void *ud, uint64_t seq, const char *topic,
                                  uint32_t tlen, const char *payload,
                                  uint32_t plen) {
    dTHX;
    hm_abi_bus_sub *s = (hm_abi_bus_sub *)ud;
    (void)seq;
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err
     # uncoverable condition right count:2 class:ignore_covered_err */
    if (s && s->cb)
        s->cb(aTHX_ topic, (STRLEN)tlen, payload, (STRLEN)plen, s->ud);
}

static int hm_abi_bus_subscribe(pTHX_ const char *topic, STRLEN tlen,
                                const char *group, STRLEN glen,
                                hm_abi_bus_cb cb, void *ud) {
    int id;
    PERL_UNUSED_CONTEXT;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!cb) return -1;
    id = hm_sa_bus_subscribe(topic, (uint32_t)tlen, group, (uint32_t)glen,
                             hm_abi_bus_trampoline, NULL);
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (id < 0) return -1;
    hm_abi_bus_subs[id].cb = cb;
    hm_abi_bus_subs[id].ud = ud;
    hm_bus_subs[id].ud     = &hm_abi_bus_subs[id];
    return id;
}

static int hm_abi_bus_unsubscribe(pTHX_ int id) {
    PERL_UNUSED_CONTEXT;
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err
     # uncoverable condition right count:2 class:ignore_covered_err */
    if (id >= 0 && id < HM_BUS_SUBS) {
        hm_abi_bus_subs[id].cb = NULL;
        hm_abi_bus_subs[id].ud = NULL;
    }
    return hm_sa_bus_unsubscribe(id);
}

static int hm_abi_bus_dispatch(pTHX) {
    PERL_UNUSED_CONTEXT;
    return (int)hm_sa_bus_dispatch();
}

/* ---- v9: the arena and the scoreboard ------------------------------------ */

static void       *hm_abi_arena_region(void) { return (void *)hm_sa_region; }
/* The table goes out with the region or not at all: a provider that loads
 * and then refuses to make a region (a build with no atomics) has a table
 * and nothing for a consumer to use it on. */
static const void *hm_abi_arena_table(void)  { return hm_sa_region ? (const void *)HM_SA : NULL; }

static int hm_abi_pool_sum(hm_abi_pool_stats *out) {
    hm_sa_pool_stats p;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!out) return 0;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!hm_sa_board_pool(&p)) { memset(out, 0, sizeof *out); return 0; }
    out->workers   = (UV)p.workers;   out->alive     = (UV)p.alive;
    out->requests  = (UV)p.requests;  out->accepts   = (UV)p.accepts;
    out->denied    = (UV)p.denied;    out->conns     = (UV)p.conns;
    out->bytes_out = (UV)p.bytes_out; out->datagrams = (UV)p.datagrams;
    out->h3        = (UV)p.h3;
    return 1;
}

/* The selftest's bus subscriber: counts what reached it. */
static int hm_abi_selftest_bus_n = 0;
static void hm_abi_selftest_bus_cb(pTHX_ const char *topic, STRLEN tl,
                                   const char *payload, STRLEN pl, void *ud) {
    PERL_UNUSED_CONTEXT;
    (void)topic; (void)tl; (void)payload; (void)pl; (void)ud;
    hm_abi_selftest_bus_n++;
}

static const hm_abi hm_abi_table = {
    HM_ABI_VERSION,
    hm_abi_cur_loop,
    hm_abi_loop_of_sv,
    hm_abi_sv_of_loop,
    hm_abi_io_watch,
    hm_abi_io_unwatch,
    hm_abi_timer_add,
    hm_abi_timer_cancel,
    hm_abi_future_new,
    hm_abi_is_future,
    hm_abi_future_state,
    hm_abi_future_done,
    hm_abi_future_fail,
    hm_abi_future_on_ready,
    hm_abi_run_until,
    hm_abi_conn_detach,          /* v2 */
    hm_abi_deny_check,           /* v3 */
    hm_abi_deny_add,
    hm_abi_deny_remove,
    hm_abi_ratelimit_hit,
    hm_worker_hook_add,          /* v4 */
    hm_abi_bus_publish,          /* v5 */
    hm_abi_bus_subscribe,
    hm_abi_bus_unsubscribe,
    hm_abi_bus_dispatch,
    hm_stream_open,              /* v6 - the registry lives in hm_stream.h, */
    hm_stream_write_h,           /* which owns the transport branch so the  */
    hm_stream_close_h,           /* table can stay four plain forwards      */
    hm_stream_on_drain,
    hm_stream_on_abort,
    hm_stream_abort_h,           /* v7 - the ending a failed producer needs */
    hm_stream_on_data,           /* v8 - the read half                     */
    hm_abi_arena_region,         /* v9 - the arena, its table, the board   */
    hm_abi_arena_table,
    hm_abi_pool_sum,
    hm_abi_stream_close_trailers, /* v10 - trailer fields after the body   */
};

/* ---- v4 on_worker_start, driven from C (t/33-worker-start.t) ------------ *
 * A Perl test cannot register a C callback, so the observable half lives
 * here: _abi_worker_hook_install registers this through the TABLE, and the
 * worker it fires in reports the count back through an ordinary request. The
 * count is a plain static, so it is inherited as 0 across the fork and each
 * worker increments its own copy - which is exactly the property being
 * tested. */
static IV  HM_ABI_ST_WORKER_N = 0;
static int HM_ABI_ST_WORKER_LOOP_OK = 1;

static void hm_abi_st_worker_cb(pTHX_ void *loop, void *ud) {
    PERL_UNUSED_ARG(ud);
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!loop) HM_ABI_ST_WORKER_LOOP_OK = 0;   /* must be handed a real loop */
    HM_ABI_ST_WORKER_N++;
}

/* Register through the table, not by calling hm_worker_hook_add directly -
 * the point of a selftest is to prove the function pointer works. */
static int hm_abi_worker_hook_install(pTHX) {
    const hm_abi *A = INT2PTR(const hm_abi *, PTR2IV(&hm_abi_table));
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err
     # uncoverable condition left count:2 class:ignore_covered_err */
    if (!A || A->abi_version != HM_ABI_VERSION) return 0;
    return A->on_worker_start(aTHX_ hm_abi_st_worker_cb, NULL);
}

/* ---- v6 stream handles, driven from C (t/41-stream-abi.t) --------------- *
 *
 * The static half - that the entries exist and that a stale handle is an
 * error return rather than a crash - is in hm_abi_selftest below. This is the
 * live half, which needs a real connection and therefore a real server: an
 * application calls these from inside a request, the C side does everything
 * through the TABLE, and a later request reads the counters back out.
 *
 * One handle at a time, in a process-global, because the tests that use it
 * run with workers => 1 and a single handle is what makes "did the abort
 * fire" answerable from Perl at all. */
static void *HM_ABI_ST_SH        = NULL;
static IV    HM_ABI_ST_SH_ABORTS = 0;
static IV    HM_ABI_ST_SH_DRAINS = 0;
static IV    HM_ABI_ST_SH_WRITES = 0;
static IV    HM_ABI_ST_SH_TODO   = 0;   /* chunks still owed on the stream */
static IV    HM_ABI_ST_SH_FULLS  = 0;   /* times the connection said stop  */

static void hm_abi_st_stream_abort(pTHX_ void *h, void *ud) {
    PERL_UNUSED_CONTEXT;
    PERL_UNUSED_ARG(ud);
    HM_ABI_ST_SH_ABORTS++;
    HM_ABI_ST_SH_TODO = 0;              /* nobody is listening any more */
    /* The handle survives an abort - only stream_close frees it - so it is
     * deliberately NOT released here. The test's next request closes it and
     * proves the release path copes with a stream that died first. */
    (void)h;
}

/* Produce until the connection says stop, then stop until it says go. This is
 * the whole backpressure contract, and it is the only honest way to test it:
 * a producer that only ever writes small chunks never reaches it. */
static void hm_abi_st_stream_pump(pTHX_ void *h) {
    const hm_abi *A = &hm_abi_table;
    char buf[4096];
    memset(buf, 'x', sizeof buf);
    while (HM_ABI_ST_SH_TODO > 0) {
        int r = A->stream_write(aTHX_ h, buf, sizeof(buf));
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err */
        if (r < 0) { HM_ABI_ST_SH_TODO = 0; return; }
        HM_ABI_ST_SH_TODO--;
        HM_ABI_ST_SH_WRITES++;
        if (r == HM_ABI_STREAM_FULL) { HM_ABI_ST_SH_FULLS++; return; }
    }
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err */
    if (HM_ABI_ST_SH == h) {
        A->stream_close(aTHX_ h);
        HM_ABI_ST_SH = NULL;
    }
}

static void hm_abi_st_stream_drain(pTHX_ void *h, void *ud) {
    PERL_UNUSED_ARG(ud);
    HM_ABI_ST_SH_DRAINS++;
    hm_abi_st_stream_pump(aTHX_ h);
}

/* Open a stream on the request this env names, over whichever transport it
 * arrived on. 1 = open, 0 = refused. */
static int hm_abi_st_stream_open(pTHX_ SV *env, int status, SV *headers) {
    const hm_abi *A = &hm_abi_table;
    int fd;
    UV id;
    int64_t sid;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (HM_ABI_ST_SH) return 0;                  /* one at a time */
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!hm_stream_ticket(aTHX_ env, &fd, &id, &sid)) return 0;
    HM_ABI_ST_SH = A->stream_open(aTHX_ (void *)hm_cur_loop, fd, id, sid,
                                  status, headers);
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return 0;
    HM_ABI_ST_SH_WRITES = 0;
    A->stream_on_abort(aTHX_ HM_ABI_ST_SH, hm_abi_st_stream_abort, NULL);
    A->stream_on_drain(aTHX_ HM_ABI_ST_SH, hm_abi_st_stream_drain, NULL);
    return 1;
}

static int hm_abi_st_stream_write(pTHX_ SV *data) {
    const hm_abi *A = &hm_abi_table;
    STRLEN l;
    const char *p;
    int r;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return HM_ABI_STREAM_STALE;
    p = SvPV(data, l);
    r = A->stream_write(aTHX_ HM_ABI_ST_SH, p, l);
    if (r >= 0) HM_ABI_ST_SH_WRITES++;
    return r;
}

/* Owe the stream n chunks of 4KiB and start producing them. */
static void hm_abi_st_stream_produce(pTHX_ IV n) {
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return;
    HM_ABI_ST_SH_TODO = n;
    hm_abi_st_stream_pump(aTHX_ HM_ABI_ST_SH);
}

/* v8: what the read half delivered, echoed back so a Perl test can see it.
 * Bounded - this is a test hook on an unbounded stream, and an unbounded
 * buffer behind a test hook is still an unbounded buffer. */
static char HM_ABI_ST_SH_RX[4096];
static IV   HM_ABI_ST_SH_RXLEN = 0;
static IV   HM_ABI_ST_SH_RXN   = 0;

static void hm_abi_st_stream_data(pTHX_ void *h, const char *buf, STRLEN len,
                                  int fin, void *ud) {
    PERL_UNUSED_CONTEXT;
    PERL_UNUSED_ARG(ud);
    (void)h; (void)fin;
    HM_ABI_ST_SH_RXN++;
    /*
     # uncoverable branch true class:ignore_covered_err
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (len > sizeof(HM_ABI_ST_SH_RX) - (size_t)HM_ABI_ST_SH_RXLEN)
        len = sizeof(HM_ABI_ST_SH_RX) - (size_t)HM_ABI_ST_SH_RXLEN; /* # uncoverable statement */
    /*
     # uncoverable branch false class:ignore_covered_err
     # uncoverable condition right count:1 class:ignore_covered_err */
    if (len) {
        memcpy(HM_ABI_ST_SH_RX + HM_ABI_ST_SH_RXLEN, buf, len);
        HM_ABI_ST_SH_RXLEN += (IV)len;
    }
}

/* Register the read half on the open handle, through the TABLE. */
static int hm_abi_st_stream_read(pTHX) {
    const hm_abi *A = &hm_abi_table;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return HM_ABI_STREAM_STALE;
    HM_ABI_ST_SH_RXLEN = 0;
    HM_ABI_ST_SH_RXN   = 0;
    return A->stream_on_data(aTHX_ HM_ABI_ST_SH, hm_abi_st_stream_data, NULL);
}

static int hm_abi_st_stream_close(pTHX) {
    const hm_abi *A = &hm_abi_table;
    int r;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return HM_ABI_STREAM_STALE;
    r = A->stream_close(aTHX_ HM_ABI_ST_SH);
    HM_ABI_ST_SH = NULL;
    return r;
}

/* v10 through the TABLE. ARG means the list was refused and the handle is
 * still open and still ours, which is the contract t/75 checks, so the
 * handle is forgotten only when the call released it. */
static int hm_abi_st_stream_close_trailers(pTHX_ SV *trailers) {
    const hm_abi *A = &hm_abi_table;
    int r;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return HM_ABI_STREAM_STALE;
    r = A->stream_close_trailers(aTHX_ HM_ABI_ST_SH, trailers);
    if (r != HM_ABI_STREAM_ARG) HM_ABI_ST_SH = NULL;
    return r;
}

/* The other ending, so t/41-stream-abi.t can drive it over both transports.
 * Releases the handle exactly as close does - a producer calls one or the
 * other, and the selftest must not be the thing that gets that wrong. */
static int hm_abi_st_stream_do_abort(pTHX) {
    const hm_abi *A = &hm_abi_table;
    int r;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (!HM_ABI_ST_SH) return HM_ABI_STREAM_STALE;
    r = A->stream_abort(aTHX_ HM_ABI_ST_SH);
    HM_ABI_ST_SH = NULL;
    return r;
}

/* ---- _abi_selftest: drive the whole table from C (t/22-abi.t) ----------- */

static void hm_abi_st_ready(pTHX_ SV *f, void *ud) {
    PERL_UNUSED_VAR(f);
    *(int *)ud = 1;
}

static void hm_abi_st_timer(pTHX_ void *ud) {
    hm_abi_table.future_done(aTHX_ (SV *)ud, NULL, 0);
}

typedef struct { SV *f; void *loop; } hm_abi_st_io;

static void hm_abi_st_io_cb(pTHX_ int fd, int mask, void *ud) {
    hm_abi_st_io *st = (hm_abi_st_io *)ud;
    char b;
    PERL_UNUSED_VAR(mask);
    if (read(fd, &b, 1) < 0) { /* settle anyway; the test checks the future */ }
    hm_abi_table.io_unwatch(aTHX_ st->loop, fd, HM_ABI_READ);
    hm_abi_table.future_done(aTHX_ st->f, NULL, 0);
}

/* The same-batch cancel case: the canceller cancels the victim only if the
 * victim has not fired (a handle dies on fire, so cancelling one that has
 * would itself be the misuse). */
typedef struct {
    void *loop;
    hm_abi_timer *victim;
    SV *f;
    int victim_fired;
    int cancelled;
} hm_abi_st_cx;
static void hm_abi_st_cx_victim(pTHX_ void *ud) {
    hm_abi_st_cx *cx = (hm_abi_st_cx *)ud;
    PERL_UNUSED_CONTEXT;
    cx->victim_fired = 1;
    cx->victim = NULL;
}
static void hm_abi_st_cx_cancel(pTHX_ void *ud) {
    hm_abi_st_cx *cx = (hm_abi_st_cx *)ud;
    if (cx->victim && !cx->victim_fired) { /* # uncoverable condition right count:2 class:ignore_covered_err */
        hm_abi_table.timer_cancel(aTHX_ cx->loop, cx->victim);
        cx->victim = NULL;
        cx->cancelled = 1;
    }
    hm_abi_table.future_done(aTHX_ cx->f, NULL, 0);
}

static int hm_abi_selftest(pTHX) {
    const hm_abi *A = &hm_abi_table;
    int ok = 1;
    /*
     # uncoverable branch true
     # uncoverable condition left count:1 class:ignore_covered_err */
    if (A->abi_version != HM_ABI_VERSION) return 0;

    /* future lifecycle: new -> pending -> on_ready (C) -> done -> fired */
    {
        SV *f = A->future_new(aTHX);
        int fired = 0;
        SV *val = sv_2mortal(newSViv(42));
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err */
        if (!A->is_future(aTHX_ f))                      ok = 0;
        /*
         # uncoverable statement class:ignore_covered_err
         # uncoverable branch true
         # uncoverable condition left count:1 */
        if (A->future_state(aTHX_ f) != HM_ABI_PENDING)  ok = 0;
        A->future_on_ready(aTHX_ f, hm_abi_st_ready, &fired); /* # uncoverable statement class:ignore_covered_err */
        A->future_done(aTHX_ f, &val, 1); /* # uncoverable statement class:ignore_covered_err */
        A->future_done(aTHX_ f, &val, 1);   /* second settle: no-op */ /* # uncoverable statement class:ignore_covered_err */
        /*
         # uncoverable statement class:ignore_covered_err
         # uncoverable branch true
         # uncoverable condition left count:1 */
        if (!fired)                                      ok = 0;
        /*
         # uncoverable statement class:ignore_covered_err
         # uncoverable branch true
         # uncoverable condition left count:1 */
        if (A->future_state(aTHX_ f) != HM_ABI_DONE)     ok = 0;
        SvREFCNT_dec(f); /* # uncoverable statement class:ignore_covered_err */
    }

    /* failure path */
    {
        SV *f = A->future_new(aTHX); /* # uncoverable statement class:ignore_covered_err */
        SV *err = sv_2mortal(newSVpvs("nope")); /* # uncoverable statement class:ignore_covered_err */
        A->future_fail(aTHX_ f, err); /* # uncoverable statement class:ignore_covered_err */
        /*
         # uncoverable statement class:ignore_covered_err
         # uncoverable branch true
         # uncoverable condition left count:1 */
        if (A->future_state(aTHX_ f) != HM_ABI_FAILED)   ok = 0;
        SvREFCNT_dec(f);
    }

    /* loop: C io watcher on a readable pipe, a cancelled timer that must not
     * fire, and a live C timer settling the second future */
    {
        hm_loop *loop = hm_loop_new(aTHX_ NULL);
        int fds[2];
        /*
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        if (!loop) return 0;
        /* hm_os_selfpipe, not pipe(2): on Windows the readiness backend
         * polls sockets only, so the pair has to be a loopback connection
         * there. hm_os_send/hm_os_close write and close either kind. */
        /*
         # uncoverable branch false
         # uncoverable condition right count:1 class:ignore_covered_err */
        if (hm_os_selfpipe(&fds[0], &fds[1]) == 0) {
            SV *fio = A->future_new(aTHX);
            SV *ftw = A->future_new(aTHX);
            hm_abi_st_io st;
            hm_abi_timer *dead;
            st.f    = fio;
            st.loop = (void *)loop;
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (hm_os_send(fds[1], "x", 1) < 0) ok = 0;
            A->io_watch(aTHX_ (void *)loop, fds[0], HM_ABI_READ, /* # uncoverable statement class:ignore_covered_err */
                        hm_abi_st_io_cb, &st);
            dead = A->timer(aTHX_ (void *)loop, 3600.0, hm_abi_st_timer, ftw); /* # uncoverable statement class:ignore_covered_err */
            A->timer_cancel(aTHX_ (void *)loop, dead); /* # uncoverable statement class:ignore_covered_err */
            A->timer(aTHX_ (void *)loop, 0.01, hm_abi_st_timer, ftw); /* # uncoverable statement class:ignore_covered_err */
            A->run_until(aTHX_ (void *)loop, fio); /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->future_state(aTHX_ fio) != HM_ABI_DONE) ok = 0;
            A->run_until(aTHX_ (void *)loop, ftw); /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->future_state(aTHX_ ftw) != HM_ABI_DONE) ok = 0;
            SvREFCNT_dec(fio);
            SvREFCNT_dec(ftw);
            hm_os_close(fds[0]);
            hm_os_close(fds[1]);
        } else ok = 0; /* # uncoverable statement class:ignore_covered_err */

        /* timer_cancel from a callback in the SAME BATCH as the victim: two
         * timers due together, the first to fire cancels the other. The
         * other's event is already in the array the backend returned, so
         * freeing it at cancel was a use after free at its dispatch (and a
         * double free). Twenty rounds, alternating registration order,
         * because which of two due timers a backend reports first is its
         * business: the victim must never fire after the cancel, and under
         * ASan the dispatch of a cancelled one must touch nothing freed. */
        {
            int round;
            for (round = 0; round < 20 && ok; round++) { /* # uncoverable condition right count:2 class:ignore_covered_err */
                hm_abi_st_cx cx;
                SV *f = A->future_new(aTHX);
                cx.loop = (void *)loop;
                cx.f = f;
                cx.victim_fired = 0;
                cx.cancelled = 0;
                if (round & 1) {
                    cx.victim = A->timer(aTHX_ (void *)loop, 0.0, hm_abi_st_cx_victim, &cx);
                    A->timer(aTHX_ (void *)loop, 0.0, hm_abi_st_cx_cancel, &cx);
                } else {
                    A->timer(aTHX_ (void *)loop, 0.0, hm_abi_st_cx_cancel, &cx);
                    cx.victim = A->timer(aTHX_ (void *)loop, 0.0, hm_abi_st_cx_victim, &cx);
                }
                A->run_until(aTHX_ (void *)loop, f);
                /* a second turn, so a victim wrongly left armed would fire */
                {
                    SV *f2 = A->future_new(aTHX);
                    A->timer(aTHX_ (void *)loop, 0.005, hm_abi_st_timer, f2);
                    A->run_until(aTHX_ (void *)loop, f2);
                    SvREFCNT_dec(f2);
                }
                /*
                 # uncoverable branch true class:ignore_covered_err
                 # uncoverable condition left count:1 class:ignore_covered_err
                 # uncoverable condition left count:2 class:ignore_covered_err */
                if (cx.cancelled && cx.victim_fired) ok = 0;
                SvREFCNT_dec(f);
            }
        }

        /* v2 conn_detach: the entry is present and rejects tickets that
         * name no connection. The success path needs a live HTTP
         * connection and is covered end to end by t/23-detach.t. */
        /*
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        if (!A->conn_detach)                                      ok = 0;
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err */
        else if (A->conn_detach(aTHX_ (void *)loop, 4094, 1) != -1) ok = 0;

        /* v6 stream handles. The success path needs a live request and is
         * covered end to end by t/41-stream-abi.t, over HTTP/1.1 and over
         * HTTP/2. What is provable with no connection is the half that
         * matters most for memory safety: a ticket naming nothing hands
         * back no handle, and every entry point given a pointer that is not
         * a live handle SAYS SO instead of dereferencing it. The address
         * below is deliberately a plausible-looking one. */
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err
         # uncoverable condition left count:2 class:ignore_covered_err
         # uncoverable condition left count:3 class:ignore_covered_err
         # uncoverable condition left count:4 class:ignore_covered_err
         # uncoverable condition left count:5 class:ignore_covered_err
         # uncoverable condition left count:6 class:ignore_covered_err */
        if (!A->stream_open || !A->stream_write || !A->stream_close
            || !A->stream_on_drain || !A->stream_on_abort
            || !A->stream_abort)                                  ok = 0;
        else {
            void *bogus = (void *)&hm_abi_table;    /* real memory, no handle */
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (A->stream_abort(aTHX_ bogus) != HM_ABI_STREAM_STALE) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_abort(aTHX_ NULL)  != HM_ABI_STREAM_STALE) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_open(aTHX_ (void *)loop, 4094, 1, -1, 200, NULL))
                                                                  ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_open(aTHX_ (void *)loop, 4094, 1, 3, 200, NULL))
                                                                  ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_write(aTHX_ bogus, "x", 1) != HM_ABI_STREAM_STALE)
                                                                  ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_write(aTHX_ NULL, "x", 1) != HM_ABI_STREAM_STALE)
                                                                  ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_close(aTHX_ bogus) != HM_ABI_STREAM_STALE) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_on_drain(aTHX_ bogus, NULL, NULL)
                != HM_ABI_STREAM_STALE)                           ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_on_abort(aTHX_ bogus, NULL, NULL)
                != HM_ABI_STREAM_STALE)                           ok = 0; /* # uncoverable statement */
        }

        hm_loop_free(aTHX_ loop);
    }

    /* v3 abuse controls, driven through the table. Init the arena here so the
     * selftest exercises them even with no server running (idempotent). */
    {
        IV rem = 0, rst = 0;
        /* The Shared::Arena and its two maps, with the defaults: Punk's
         * no-server tests get Hyperman->arena and a working ratelimit_hit
         * from this call. Idempotent. */
        /* Asked before the arena is opened too: with no region yet, no table.
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        if ((A->arena_region() != NULL) != (A->arena_table() != NULL)) ok = 0;
        hm_sa_open(aTHX_ NULL, 0, hm_sa_bytes(0, 0, 0, 0));
        (void)hm_sa_abuse_open(0, 0, NULL, NULL);
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err
         # uncoverable condition left count:2 class:ignore_covered_err
         # uncoverable condition left count:3 class:ignore_covered_err
         # uncoverable condition left count:4 class:ignore_covered_err */
        if (!A->deny_check || !A->deny_add || !A->deny_remove
            || !A->ratelimit_hit)                                 ok = 0;
        /*
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        else if (!hm_sa_abuse_live()) {
            /* No arena: the contract is that every entry point FAILS OPEN,
             * and that is what gets asserted. Anything else here would be
             * testing a feature the build does not have. (Shared::Arena
             * absent, or a compiler without the atomics it needs.) */
            A->deny_add("203.0.113.7", 0); /* # uncoverable statement */
            /*
             # uncoverable statement
             # uncoverable branch true
             # uncoverable branch false
             # uncoverable condition left count:1
             # uncoverable condition right count:1 */
            if (A->deny_check("203.0.113.7") != 0)                ok = 0;
            A->deny_remove("203.0.113.7"); /* # uncoverable statement */
            /*
             # uncoverable statement
             # uncoverable branch true
             # uncoverable branch false
             # uncoverable condition left count:1
             # uncoverable condition right count:1 */
            if (A->ratelimit_hit("st", 2, 1, 60, &rem, &rst) != 1) ok = 0;
            /*
             # uncoverable statement
             # uncoverable branch true
             # uncoverable branch false
             # uncoverable condition left count:1
             # uncoverable condition right count:1 */
            if (A->ratelimit_hit("st", 2, 1, 60, &rem, &rst) != 1) ok = 0;
        }
        else {
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (A->deny_check("203.0.113.7") != 0)                ok = 0;
            A->deny_add("203.0.113.7", 0); /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->deny_check("203.0.113.7") != 1)                ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->deny_check("203.0.113.8") != 0)                ok = 0;
            A->deny_remove("203.0.113.7"); /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->deny_check("203.0.113.7") != 0)                ok = 0;

            /* 2 per window: two allowed, the third over */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->ratelimit_hit("st", 2, 2, 60, &rem, &rst) != 1) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->ratelimit_hit("st", 2, 2, 60, &rem, &rst) != 1) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->ratelimit_hit("st", 2, 2, 60, &rem, &rst) != 0) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (rem != 0)                                          ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (rst <= 0)                                          ok = 0;
            /* unlimited is always allowed */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->ratelimit_hit("st2", 3, 0, 60, &rem, &rst) != 1) ok = 0;
        }
    }

    /* v5 the bus, driven through the table. The ring is opened here with the
     * defaults when the arena exists (idempotent), so Punk's no-server tests
     * get a working bus from this call as they get the maps. */
    {
        int e = 0;
        (void)hm_sa_bus_open(0, 0, &e);
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err
         # uncoverable condition left count:2 class:ignore_covered_err
         # uncoverable condition left count:3 class:ignore_covered_err
         # uncoverable condition left count:4 class:ignore_covered_err */
        if (!A->bus_publish || !A->bus_subscribe || !A->bus_unsubscribe
            || !A->bus_dispatch)                                  ok = 0;
        /*
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        else if (!hm_sa_bus_live()) {
            /* No ring: publish is local-only, and says so. */
            /*
             # uncoverable statement
             # uncoverable branch true
             # uncoverable branch false
             # uncoverable condition left count:1
             # uncoverable condition right count:1 */
            if (A->bus_publish("selft", 5, "x", 1) != 0)          ok = 0;
        }
        else {
            static char big[HM_BUS_SLOT_SIZE + 64];
            int id, g1, g2, i;
            memset(big, 'x', sizeof big);

            /* fanout: one record, one subscriber, delivered once */
            hm_abi_selftest_bus_n = 0;
            id = A->bus_subscribe(aTHX_ "selft", 5, NULL, 0,
                                  hm_abi_selftest_bus_cb, NULL);
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (id < 0)                                           ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->bus_publish("selft", 5, "one", 3) != 1)        ok = 0;
            /* the ceiling: one byte over is refused, never truncated */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->bus_publish("selft", 5, big,
                               (STRLEN)hm_sa_bus_max_msg - 5 + 1) != -1) ok = 0; /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->bus_publish("selft", 5, big,
                               (STRLEN)hm_sa_bus_max_msg - 5) != 1)      ok = 0; /* # uncoverable statement class:ignore_covered_err */
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err
             # uncoverable condition left count:2 class:ignore_covered_err */
            if (A->bus_dispatch(aTHX) < 2 || hm_abi_selftest_bus_n != 2) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (!A->bus_unsubscribe(aTHX_ id))                    ok = 0;

            /* a queue group: ten records, two handles in this process, each
             * record delivered exactly once between them */
            hm_abi_selftest_bus_n = 0;
            g1 = A->bus_subscribe(aTHX_ "selfg", 5, "pool", 4,
                                  hm_abi_selftest_bus_cb, NULL);
            g2 = A->bus_subscribe(aTHX_ "selfg", 5, "pool", 4,
                                  hm_abi_selftest_bus_cb, NULL);
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err
             # uncoverable condition left count:2 class:ignore_covered_err */
            if (g1 < 0 || g2 < 0)                                 ok = 0;
            for (i = 0; i < 10; i++)
                /*
                 # uncoverable branch true class:ignore_covered_err
                 # uncoverable condition left count:1 class:ignore_covered_err */
                if (A->bus_publish("selfg", 5, "job", 3) != 1)    ok = 0;
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err
             # uncoverable condition left count:2 class:ignore_covered_err */
            if (A->bus_dispatch(aTHX) != 10 || hm_abi_selftest_bus_n != 10) ok = 0;
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->bus_dispatch(aTHX) != 0)                       ok = 0;
            (void)A->bus_unsubscribe(aTHX_ g1);
            (void)A->bus_unsubscribe(aTHX_ g2);
        }
    }

    /* v9: the arena and its table are handed out together or not at all,
     * and the scoreboard sums once it exists. Opened here with two rows so
     * a no-server process (t/22) sees the same board a server would. */
    {
        int e = 0;
        hm_abi_pool_stats ps;
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err
         # uncoverable condition left count:2 class:ignore_covered_err
         # uncoverable condition left count:3 class:ignore_covered_err */
        if (!A->arena_region || !A->arena_table || !A->pool_stats) ok = 0;
        /*
         # uncoverable branch true
         # uncoverable condition left count:1 class:ignore_covered_err */
        else if ((A->arena_region() != NULL) != (A->arena_table() != NULL)) ok = 0;
        /*
         # uncoverable branch false
         # uncoverable condition right count:1 class:ignore_covered_err */
        else if (A->arena_region()) {
            (void)hm_sa_board_open(2, &e);
            /*
             # uncoverable branch true
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (!hm_sa_board_live())                                ok = 0;
            else {
                /*
                 # uncoverable branch true class:ignore_covered_err
                 # uncoverable condition left count:1 class:ignore_covered_err */
                if (A->pool_stats(&ps) != 1)                        ok = 0;
                /*
                 # uncoverable statement class:ignore_covered_err
                 # uncoverable branch true
                 # uncoverable condition left count:1 */
                if (hm_sa_board_take() < 0)                         ok = 0;
                hm_sa_board_mirror(7, 3, 1, 0, 512, 0, 0);
                /*
                 # uncoverable branch true class:ignore_covered_err
                 # uncoverable condition left count:1 class:ignore_covered_err
                 # uncoverable condition left count:2 class:ignore_covered_err
                 # uncoverable condition left count:3 class:ignore_covered_err
                 # uncoverable condition left count:4 class:ignore_covered_err */
                if (A->pool_stats(&ps) != 1 || ps.workers < 1
                    || ps.requests < 7 || ps.alive < 1)             ok = 0;
            }
        }
        /*
         # uncoverable statement
         # uncoverable branch true
         # uncoverable branch false
         # uncoverable condition left count:1
         # uncoverable condition right count:1 */
        else if (A->pool_stats(&ps) != 0)                           ok = 0;
    }

    /* v10. The handle is checked before the list: a pointer that is not a
     * live handle is STALE even beside a malformed list, and is never
     * dereferenced. What a live handle does with a list, and that a refused
     * list leaves it open, is t/75-trailers.t on both transports. */
    {
        void *bogus = (void *)&hm_abi_table;        /* real memory, no handle */
        AV *odd = newAV();
        SV *badrv;
        av_push(odd, newSVpvs("odd"));
        badrv = sv_2mortal(newRV_noinc((SV *)odd));
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left count:1 class:ignore_covered_err */
        if (!A->stream_close_trailers)                              ok = 0;
        else {
            /*
             # uncoverable branch true class:ignore_covered_err
             # uncoverable condition left count:1 class:ignore_covered_err */
            if (A->stream_close_trailers(aTHX_ bogus, NULL) != HM_ABI_STREAM_STALE)
                                                                    ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_close_trailers(aTHX_ bogus, badrv) != HM_ABI_STREAM_STALE)
                                                                    ok = 0; /* # uncoverable statement */
            /*
             # uncoverable statement class:ignore_covered_err
             # uncoverable branch true
             # uncoverable condition left count:1 */
            if (A->stream_close_trailers(aTHX_ NULL, badrv) != HM_ABI_STREAM_STALE)
                                                                    ok = 0; /* # uncoverable statement */
        }
    }

    return ok;
}

#endif /* HM_ABI_IMPL_H */
