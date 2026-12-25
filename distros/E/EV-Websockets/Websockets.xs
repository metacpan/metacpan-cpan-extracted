#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"

#include "EVAPI.h"

#include <libwebsockets.h>
#include <string.h>
#include <stddef.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/socket.h>
#include <netinet/in.h>

/* Magic numbers for use-after-free detection */
#define EV_WS_CTX_MAGIC  0xDEADBEEF
#define EV_WS_CTX_FREED  0xFEEDFACE
#define EV_WS_CONN_MAGIC 0xCAFEBABE
#define EV_WS_CONN_FREED 0xBADC0FFE

/* Forward declarations */
typedef struct ev_ws_ctx_s ev_ws_ctx_t;
typedef struct ev_ws_conn_s ev_ws_conn_t;
typedef struct ev_ws_fd_s ev_ws_fd_t;

#define EV_WS_SRV_MAGIC 0xFEEDCAFE
#define EV_WS_SRV_FREED 0xFEEDDEAD

typedef struct ev_ws_server_s {
    unsigned int magic;
    SV* on_connect;
    SV* on_message;
    SV* on_close;
    SV* on_error;
    SV* on_pong;
    SV* on_drain;
    SV* on_handshake;
    HV* response_headers; /* headers to inject into upgrade response */
    size_t max_message_size;
    int tls;
    char* protocol_name;
    struct lws_protocols vhost_protocols[2];
} ev_ws_server_t;

typedef ev_ws_ctx_t* EV__Websockets__Context;
typedef ev_ws_conn_t* EV__Websockets__Connection;
typedef struct ev_loop* EV__Loop;

/* File descriptor watcher tracking */
struct ev_ws_fd_s {
    ev_io io;
    ev_ws_ctx_t* ctx;
    int fd;
    int poll_events; /* registered POLLIN/POLLOUT interest mask */
};

/* Send buffer node for pending writes (FAM: data follows the struct) */
typedef struct ev_ws_send_s {
    struct ev_ws_send_s* next;
    size_t len;
    size_t sent;
    size_t piece;    /* being written after sent */
    enum lws_write_protocol write_mode;
    char data[1]; /* C89-compatible flexible array; LWS_PRE + payload */
} ev_ws_send_t;

/* Context structure - manages lws_context and connections */
struct ev_ws_ctx_s {
    unsigned int magic;
    int refcnt;      /* lifecycle refcount: Perl + each in-flight lws_service */
    int* alive_flag; /* points to caller's stack variable during lws_service */
    int service_depth; /* lws calls on the stack that may run user callbacks;
                          DESTROY defers lws_context_destroy while nonzero */
    struct ev_loop* loop;
    SV* loop_sv;     /* retained Perl loop object: DESTROY touches the loop,
                        so the loop must not die first */
    struct lws_context* lws_ctx;
    ev_ws_conn_t* connections;
    ev_ws_conn_t* flush_head; /* conns with a buffered, fully-received message
                                 awaiting delivery once the service call drains */
    ev_ws_conn_t* flush_tail; /* append point, so delivery across connections
                                 follows queue order; reset with flush_head */
    ev_ws_fd_t** fd_table;
    int fd_table_size;
    ev_timer timer;
};

/* Connection structure */
struct ev_ws_conn_s {
    unsigned int magic;
    ev_ws_ctx_t* ctx;
    struct lws* wsi;
    ev_ws_conn_t* next;  /* linked list */
    ev_ws_conn_t* prev;

    int refcnt;
    SV* perl_self; /* non-owning ptr to the blessed RV's target; its existence
                      holds one refcnt (added in get_conn_sv, dropped in DESTROY) */

    /* Callbacks */
    SV* on_connect;
    SV* on_message;
    SV* on_close;
    SV* on_error;
    SV* on_pong;
    SV* on_drain;

    /* Custom Headers */
    HV* custom_headers;

    /* Response Headers (client: response headers; server: request headers) */
    HV* response_headers;

    /* Receive buffer for reassembling a message across callbacks */
    char* recv_buf;
    size_t recv_len;
    size_t recv_alloc;
    int recv_is_binary;
    int recv_complete;       /* buffered message is fully received (final frame) */
    ev_ws_conn_t* flush_next; /* link in ctx->flush_head while pending delivery */
    int on_flush;            /* already queued on ctx->flush_head (dedup) */
    size_t max_message_size;

    /* Send queue */
    ev_ws_send_t* send_head;
    ev_ws_send_t* send_tail;
    size_t send_queue_bytes;
    int writing;     /* lws has a piece of send_head and may still read it */
    int drain_due;   /* something was sent since the last on_drain */

    /* Adopted handle, until register_adoption() hands it to the wsi */
    SV* adopted_fh;
    int adopted_fd;

    /* Connect timeout */
    ev_timer connect_timer;
    int connect_timer_active;
    struct ev_loop* loop;

    /* Fragmented send state */
    int in_fragmented_send;

    /* Per-connection metadata */
    HV* stash;

    /* Outbound URL, for error context (client conns only; NULL otherwise) */
    char* url;

    /* State */
    int connected;
    int closing;
    int aborted;     /* being dropped, not closed: no more I/O, reports 1006 */
    int initiating;  /* inside connect()/adopt(), which croak on failure */
    int closed;      /* came up and went down again: on_close was due */
    int connect_timed_out; /* timeout already reported; later error/close
                              from the requested kill are not re-emitted */
    int paused;      /* by pause_recv; applied at ESTABLISHED if set earlier */
    double validated; /* loop time of the last confirm_alive() */

    /* Peer's close code/reason, stashed on WS_PEER_INITIATED_CLOSE (CLOSED
       itself carries none) and delivered to on_close */
    int peer_close_seen;
    int peer_close_code;
    int peer_close_has_reason;
    char peer_close_reason[126];
};

/* What the typemap gives for a handle whose DESTROY has run: no magic, so
   every method takes its destroyed path */
static ev_ws_ctx_t destroyed_ctx;
static ev_ws_conn_t destroyed_conn;

#define EV_WS_PROTOCOL_NAME "ev-websockets"

#define RECV_BUF_KEEP 1048576    /* a larger receive buffer is not kept */
#define VALIDITY_REFRESH 15      /* s; lws pings after 40 and hangs up after 50 */
#define SEND_PIECE 262144        /* longer messages go out in fragments: lws 5.1
                                    refuses to buffer more than 2 MB */

/* Extensions support (compression) */
#ifdef LWS_HAS_EXTENSIONS
static const struct lws_extension extensions[] = {
    {
        "permessage-deflate",
        lws_extension_callback_pm_deflate,
        "permessage-deflate; client_no_context_takeover; client_max_window_bits"
    },
    { NULL, NULL, NULL }
};
#endif

static int ev_ws_debug = 0;

/* Strict decimal port parse: min..65535 with no trailing junk, else -1.
   atoi() silently yielded 0 for input like "notaport", which surfaced later
   as an obscure asynchronous connect failure instead of a clear error. */
static int parse_port_strict(const char* s, int min) {
    long v = 0;
    if (!s || !*s) return -1;
    for (; *s; s++) {
        if (*s < '0' || *s > '9') return -1;
        v = v * 10 + (*s - '0');
        if (v > 65535) return -1;
    }
    return v >= min ? (int)v : -1;
}

/* Split a close payload (2-byte code + reason) for on_close. No-op unless
   len >= 2; the reason is truncated to bufsz - 1. */
static void
parse_close_payload(void* in, size_t len, int* code, char* buf, size_t bufsz, int* has_reason) {
    if (!in || len < 2) return;
    *code = ((unsigned char *)in)[0] << 8 | ((unsigned char *)in)[1];
    *has_reason = 0;
    if (len > 2) {
        size_t rlen = len - 2;
        if (rlen > bufsz - 1) rlen = bufsz - 1;
        memcpy(buf, (char *)in + 2, rlen);
        buf[rlen] = '\0';
        *has_reason = 1;
    }
}

/* Bridges userdata into ws_callback() before lws_adopt returns. */
static ev_ws_conn_t* pending_adoption = NULL;
/* Fds currently owned by an adopted connection (fd number, as text, -> the
   Perl handle). Adopting one twice corrupts lws's fd table and hangs context
   destroy. */
static HV* adopted_fds = NULL;
/* Adopted wsis (wsi pointer, as text, -> fd number, as text). Detach paths
   clear the wsi user pointer, so WSI_DESTROY cannot reach the conn to learn
   its fd; this map lets it release the fd slot for any dying wsi. */
static HV* adopted_wsi = NULL;
static HV* handshake_headers_map = NULL; /* wsi-ptr → per-conn response headers HV */
static struct lws_context* ssl_keepalive_ctx = NULL; /* see ensure_ssl_keepalive() */

/* Copy an lws header token into a fresh SV, or return NULL if absent/empty */
static SV* hdr_to_sv(struct lws *wsi, enum lws_token_indexes tok) {
    int total = lws_hdr_total_length(wsi, tok);
    if (total > 0) {
        char *buf;
        int n;
        Newx(buf, total + 1, char);
        n = lws_hdr_copy(wsi, buf, total + 1, tok);
        if (n > 0) {
            SV *val = newSVpvn(buf, n);
            Safefree(buf);
            return val;
        }
        Safefree(buf);
    }
    return NULL;
}

/* Capture a header value into an HV under the given key */
static void capture_header(struct lws *wsi, HV *hv, enum lws_token_indexes tok,
                           const char *name, STRLEN nlen) {
    SV *val = hdr_to_sv(wsi, tok);
    if (val && !hv_store(hv, name, nlen, val, 0))
        SvREFCNT_dec(val);
}

typedef struct { enum lws_token_indexes tok; const char *name; STRLEN nlen; } header_def_t;

static const header_def_t request_hdrs[] = {
    { WSI_TOKEN_GET_URI, "Path", 4 },
    { WSI_TOKEN_HOST, "Host", 4 },
    { WSI_TOKEN_ORIGIN, "Origin", 6 },
    { WSI_TOKEN_HTTP_COOKIE, "Cookie", 6 },
    { WSI_TOKEN_HTTP_AUTHORIZATION, "Authorization", 13 },
    { WSI_TOKEN_PROTOCOL, "Sec-WebSocket-Protocol", 22 },
    { WSI_TOKEN_HTTP_USER_AGENT, "User-Agent", 10 },
    { WSI_TOKEN_X_FORWARDED_FOR, "X-Forwarded-For", 15 },
};
#define N_REQUEST_HDRS (int)(sizeof(request_hdrs)/sizeof(request_hdrs[0]))

static void capture_request_headers(struct lws *wsi, HV *hv) {
    int i;
    for (i = 0; i < N_REQUEST_HDRS; i++)
        capture_header(wsi, hv, request_hdrs[i].tok,
                       request_hdrs[i].name, request_hdrs[i].nlen);
}

/* warn() from inside an lws callback: a $SIG{__WARN__} handler that dies must
   not unwind through lws, so go through an eval. */
static void cb_warn(SV* what, SV* detail) {
    dSP;
    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(sv_2mortal(what));
    XPUSHs(detail ? sv_mortalcopy(detail) : &PL_sv_no);
    PUTBACK;
    call_pv("EV::Websockets::_warn", G_VOID | G_DISCARD | G_EVAL);
    sv_setsv(ERRSV, &PL_sv_undef);
    FREETMPS;
    LEAVE;
}

/* Inject all key/value pairs from an HV as HTTP headers via lws.
   Returns -1 if lws rejected a header; callers abort the handshake. */
static int inject_headers(struct lws *wsi, HV *hv,
                          unsigned char **p, unsigned char *end) {
    HE *entry;
    char kbuf[256];
    hv_iterinit(hv);
    while ((entry = hv_iternext(hv))) {
        I32 klen;
        const char *key = hv_iterkey(entry, &klen);
        SV *val_sv;
        STRLEN vlen;
        const char *val;
        if (klen >= 254) continue;
        val_sv = hv_iterval(hv, entry);
        if (!SvOK(val_sv))
            continue;
        if (SvROK(val_sv) && !SvAMAGIC(val_sv)) {
            cb_warn(newSVpvf("header '%.*s' value must be a string, not a reference; skipped",
                             (int)klen, key), NULL);
            continue;
        }
        val = SvPV(val_sv, vlen);
        if (memchr(key, '\r', klen) || memchr(key, '\n', klen) ||
            memchr(val, '\r', vlen) || memchr(val, '\n', vlen)) {
            cb_warn(newSVpvf("header '%.*s' contains CR or LF, skipped",
                             (int)klen, key), NULL);
            continue;
        }
        memcpy(kbuf, key, klen);
        kbuf[klen] = ':';
        kbuf[klen + 1] = '\0';
        if (lws_add_http_header_by_name(wsi, (unsigned char *)kbuf,
                (unsigned char *)val, vlen, p, end))
            return -1;
    }
    return 0;
}

/* Format a wsi pointer as the lookup key for handshake_headers_map.
   Callers must pass a buffer of at least 32 bytes; returns the key length. */
static int wsi_key(char *buf, struct lws *wsi) {
    return snprintf(buf, 32, "%p", (void*)wsi);
}

/* The IO behind a bare glob, glob ref or IO ref (including blessed IO::Socket
   handles), or NULL. sv_2io would croak on anything else. */
static IO* handle_io(SV* fh) {
    if (SvROK(fh)) {
        SV *rv = SvRV(fh);
        if (SvTYPE(rv) == SVt_PVGV) return GvIOp((GV*)rv);
        if (SvTYPE(rv) == SVt_PVIO) return (IO*)rv;
    } else if (SvTYPE(fh) == SVt_PVGV) {
        return GvIOp((GV*)fh);
    }
    return NULL;
}

/* lws has closed fd: close the Perl handle too, before the number is reused.
   A handle left open would close whatever gets the number next. */
static void close_adopted_handle(SV* fh, int fd) {
    IO *io = handle_io(fh);
    PerlIO *ifp = io ? IoIFP(io) : NULL;
    PerlIO *ofp = io ? IoOFP(io) : NULL;
    int saved_errno = errno;
    if (!ifp || PerlIO_fileno(ifp) != fd) return;
    IoIFP(io) = IoOFP(io) = NULL;
    IoTYPE(io) = IoTYPE_CLOSED;
    if (ofp && ofp != ifp) PerlIO_close(ofp);
    PerlIO_close(ifp);
    errno = saved_errno;
}

/* Move the adopted handle from the conn to its wsi, which owns the fd. */
static void register_adoption(ev_ws_conn_t* conn, struct lws *wsi) {
    char fdkey[32], key[32];
    int fdklen, klen;
    SV *fdsv;
    if (!conn->adopted_fh) return;
    fdklen = snprintf(fdkey, 32, "%d", conn->adopted_fd);
    klen = wsi_key(key, wsi);
    if (!adopted_fds) adopted_fds = newHV();
    if (!adopted_wsi) adopted_wsi = newHV();
    if (!hv_store(adopted_fds, fdkey, fdklen, conn->adopted_fh, 0))
        SvREFCNT_dec(conn->adopted_fh);
    conn->adopted_fh = NULL;
    fdsv = newSVpvn(fdkey, fdklen);
    if (!hv_store(adopted_wsi, key, klen, fdsv, 0))
        SvREFCNT_dec(fdsv);
}

/* Release the fd slot and the Perl handle of a dying adopted wsi, if it is
   one. Runs for every WSI_DESTROY regardless of the user pointer (detach
   paths clear it), and must not wait for the conn: a retained $conn would
   hold on to a number that fresh sockets recycle. */
static void
release_adopted_wsi(struct lws *wsi) {
    if (adopted_wsi && wsi) {
        char key[32];
        int klen = wsi_key(key, wsi);
        SV **svp = hv_fetch(adopted_wsi, key, klen, 0);
        if (svp && *svp) {
            int fd = SvIV(*svp);
            char fdkey[32];
            int fdklen = snprintf(fdkey, 32, "%d", fd);
            SV **fhp = hv_fetch(adopted_fds, fdkey, fdklen, 0);
            SV *fh = fhp ? SvREFCNT_inc(*fhp) : NULL;
            hv_delete(adopted_wsi, key, klen, G_DISCARD);
            hv_delete(adopted_fds, fdkey, fdklen, G_DISCARD);
            if (fh) {
                close_adopted_handle(fh, fd);
                SvREFCNT_dec(fh);
            }
        }
    }
}

#define DEBUG_LOG(fmt, ...) do { if (ev_ws_debug) fprintf(stderr, "[EV::WS] " fmt "\n", ##__VA_ARGS__); } while(0)

static void ctx_ref(ev_ws_ctx_t* ctx) {
    ctx->refcnt++;
}

static void ctx_unref(ev_ws_ctx_t* ctx) {
    if (--ctx->refcnt == 0) {
        Safefree(ctx);
    }
}

/* Schedule the next lws housekeeping wake-up.

   lws_service_adjust_timeout returns the ms until lws next needs servicing; 0
   means "service as soon as possible". This timer only paces lws's time-based
   work (connection/handshake timeouts, TLS cert aging, draining buffered rx) --
   socket readability/writability is driven by the per-fd io watcher, not here.
   We deliberately floor the delay at 1ms rather than arming an ev_idle watcher
   on 0: do_lws_service is now non-blocking, so an always-ready idle watcher
   would busy-spin at 100% CPU whenever lws keeps asking for immediate service.
   A 1ms floor lets the loop block briefly so every other EV watcher still
   fires, at negligible latency for this coarse, time-based work. */
static void arm_timer(ev_ws_ctx_t* ctx, double delay_s) {
    ev_timer_stop(ctx->loop, &ctx->timer);
    ev_timer_set(&ctx->timer, delay_s, 0.);
    ev_timer_start(ctx->loop, &ctx->timer);
}

static void maybe_destroy_lws_ctx(ev_ws_ctx_t* ctx);

/* lws_service_adjust_timeout also runs lws timers that are due, and with them
   user callbacks, so it needs the same guards as a service call. */
static void schedule_timeout(ev_ws_ctx_t* ctx) {
    int alive = 1, delay_ms;
    int* prev_flag = ctx->alive_flag;
    ctx->alive_flag = &alive;
    ctx_ref(ctx);
    ctx->service_depth++;
    delay_ms = lws_service_adjust_timeout(ctx->lws_ctx, 1000, 0);
    ctx->service_depth--;
    if (alive) {
        ctx->alive_flag = prev_flag;
        arm_timer(ctx, (delay_ms < 1 ? 1 : delay_ms) / 1000.0);
    } else if (prev_flag) {
        *prev_flag = 0;
    }
    maybe_destroy_lws_ctx(ctx);
    ctx_unref(ctx);
}

static void flush_recv_messages(ev_ws_ctx_t* ctx);

/* Complete a DESTROY requested from inside an lws call. Destroying the lws
   context re-entrantly would leave the outer call looping over freed wsis,
   so DESTROY defers it; the outermost exit runs it here, where no lws call
   is on the stack and callbacks already no-op on the FREED magic. */
static void maybe_destroy_lws_ctx(ev_ws_ctx_t* ctx) {
    if (ctx->service_depth == 0 && ctx->magic != EV_WS_CTX_MAGIC && ctx->lws_ctx) {
        lws_context_destroy(ctx->lws_ctx);
        ctx->lws_ctx = NULL;
    }
}

static void do_lws_service(ev_ws_ctx_t* ctx) {
    if (ctx && ctx->magic == EV_WS_CTX_MAGIC && ctx->lws_ctx) {
        int alive = 1;
        int* prev_flag = ctx->alive_flag;
        ctx->alive_flag = &alive;
        ctx_ref(ctx);
        /* "Forced service": drive connections that need servicing with no
           pending socket event -- rx already read into lws's buflist, plus any
           due lws_sul timeouts. Counterintuitively a timeout_ms of 0 is NOT
           non-blocking here: lws maps it to its maximum internal poll wait, so
           the old lws_service(ctx, 0) blocked for seconds on an idle connection
           and starved every other EV watcher. A negative timeout_ms clamps the
           wait to 0, servicing only ready + forced-service work and returning at
           once (see the lws_service_adjust_timeout docs). lws_service_fd(ctx,
           NULL) is invalid since lws 3.2 and never drains buflists. Per-fd I/O
           is driven by io_cb via lws_service_fd(&pollfd). */
        ctx->service_depth++;
        lws_service_tsi(ctx->lws_ctx, -1, 0);
        ctx->service_depth--;
        if (alive)
            flush_recv_messages(ctx); /* deliver messages reassembled above */
        if (alive) {
            ctx->alive_flag = prev_flag;
            schedule_timeout(ctx);
        } else if (prev_flag) {
            *prev_flag = 0; /* propagate destruction up the alive_flag chain */
        }
        maybe_destroy_lws_ctx(ctx);
        ctx_unref(ctx);
    }
}

static void timer_cb(EV_P_ ev_timer* w, int revents) {
    (void)loop; (void)revents;
    do_lws_service((ev_ws_ctx_t*)w->data);
}

/* Forward declarations */
static void io_cb(EV_P_ ev_io* w, int revents);
static void add_fd_watcher(ev_ws_ctx_t* ctx, int fd, int events);
static void change_fd_watcher(ev_ws_ctx_t* ctx, int fd, int events);
static void conn_ref(ev_ws_conn_t* conn);
static void conn_unref(ev_ws_conn_t* conn);

static SV* get_conn_sv(ev_ws_conn_t* conn) {
    if (conn->perl_self) {
        /* The referent keeps its blessing (possibly a user subclass). */
        return newRV_inc(conn->perl_self);
    }
    SV* rv = newSV(0);
    sv_setref_pv(rv, "EV::Websockets::Connection", (void*)conn);
    conn->perl_self = SvRV(rv);
    
    /* We are creating a new Perl owner for this connection.
       Increment refcnt so DESTROY doesn't kill it prematurely if LWS still needs it. */
    conn_ref(conn);
    
    return rv;
}

/* All emit_* callbacks share this skeleton: guard on a registered handler,
   ref the conn across the call (a callback may close/destroy it), push $conn
   plus handler-specific args, invoke under G_EVAL, and warn — without
   recursing — on a die.  EMIT_BEGIN opens a block that EMIT_END closes;
   handler-specific args are XPUSHs'd in between. */
#define EMIT_BEGIN(conn, cb_field)                          \
    if ((conn) == NULL || (conn)->cb_field == NULL) return; \
    {                                                       \
        SV* _emit_cb = (conn)->cb_field;                    \
        dSP;                                                \
        ENTER;                                              \
        SAVETMPS;                                           \
        PUSHMARK(SP);                                       \
        conn_ref(conn);                                     \
        XPUSHs(sv_2mortal(get_conn_sv(conn)));

#define EMIT_END(conn, label)                               \
        PUTBACK;                                            \
        sv_setsv(ERRSV, &PL_sv_undef);                      \
        call_sv(_emit_cb, G_DISCARD | G_EVAL);              \
        if (SvROK(ERRSV) || SvTRUE(ERRSV))                  \
            cb_warn(newSVpvs("exception in " label ": "), ERRSV); \
        FREETMPS;                                           \
        LEAVE;                                              \
        conn_unref(conn);                                   \
    }

/* Guard shared by the send_* methods: croak if the connection has been
   destroyed or is not currently open for writing. */
#define CHECK_CONN_OPEN(method, self) STMT_START {                \
        if ((self)->magic != EV_WS_CONN_MAGIC)                    \
            croak("%s: Connection has been destroyed", method);   \
        if (!(self)->wsi || !(self)->connected || (self)->closing) \
            croak("%s: Connection is not open", method);          \
    } STMT_END

/* Guard for send/send_binary: a whole-message write must not interleave with
   an in-progress fragmented message. */
#define CHECK_NOT_FRAGMENTING(self) STMT_START {                    \
        if ((self)->in_fragmented_send)                             \
            croak("Cannot send while a fragmented message is in progress; " \
                  "finish the fragment with send_fragment(..., is_final => 1) first"); \
    } STMT_END

/* Guard for the send_* methods: a ref would ship as "HASH(0x..)", never a
   deliberate payload. Overloaded objects pass through to SvPV, which
   resolves (or rejects) them. */
#define CHECK_SEND_DATA(method, data) STMT_START {                  \
        if (SvROK(data) && !SvAMAGIC(data))                         \
            croak("%s: data must be a string, not a reference", method); \
    } STMT_END

static void emit_error(ev_ws_conn_t* conn, const char* error) {
    EMIT_BEGIN(conn, on_error);
    XPUSHs(sv_2mortal(newSVpv(error, 0)));
    EMIT_END(conn, "error handler");
}

/* lws reports only a bare cause ("conn fail: ..."); name the URL so a
   program juggling many outbound connects knows which one failed. */
static void emit_connect_error(ev_ws_conn_t* conn, const char* error) {
    EMIT_BEGIN(conn, on_error);
    if (conn->url)
        XPUSHs(sv_2mortal(newSVpvf("%s (%s)", error, conn->url)));
    else
        XPUSHs(sv_2mortal(newSVpv(error, 0)));
    EMIT_END(conn, "error handler");
}

/* Report a connection that never came up, unless connect()/adopt() is still
   on the stack to croak or the connect timeout already said so. */
static void emit_not_connected(ev_ws_conn_t* conn, const char* why) {
    if (!conn->initiating && !conn->connect_timed_out)
        emit_connect_error(conn, conn->aborted ? "aborted" : why);
}

static void emit_connect(ev_ws_conn_t* conn) {
    EMIT_BEGIN(conn, on_connect);
    if (conn->response_headers)
        XPUSHs(sv_2mortal(newRV_inc((SV*)conn->response_headers)));
    else
        XPUSHs(&PL_sv_undef);
    EMIT_END(conn, "connect handler");
}

static void emit_message(ev_ws_conn_t* conn, const char* data, size_t len, int is_binary, int is_final) {
    EMIT_BEGIN(conn, on_message);
    XPUSHs(sv_2mortal(newSVpvn(data, len)));
    XPUSHs(sv_2mortal(newSViv(is_binary)));
    XPUSHs(sv_2mortal(newSViv(is_final)));
    EMIT_END(conn, "message handler");
}

/* Deliver the buffered message. It leaves conn first, so that a loop run by
   the handler can receive the next one. The caller holds a conn ref. */
static void deliver_message(ev_ws_conn_t* conn) {
    char* buf = conn->recv_buf;
    size_t len = conn->recv_len, alloc = conn->recv_alloc;
    conn->recv_buf = NULL;
    conn->recv_len = conn->recv_alloc = 0;
    conn->recv_complete = 0;
    emit_message(conn, buf ? buf : "", len, conn->recv_is_binary, 1);
    if (conn->recv_buf || alloc > RECV_BUF_KEEP) {
        Safefree(buf);
    } else {
        conn->recv_buf = buf;
        conn->recv_alloc = alloc;
    }
}

/* Deliver buffered, fully-received messages once an lws service call has
   drained all currently-available input. The receive path reassembles a
   message across callbacks (necessary because permessage-deflate inflates one
   frame into several callbacks, each reporting lws_is_final_fragment() == 1)
   and queues the connection here; we emit only complete messages. The ref taken
   when queuing keeps each conn alive across its callback, so it is safe to
   touch conn after emit_message returns. */
static void flush_recv_messages(ev_ws_ctx_t* ctx) {
    ev_ws_conn_t* conn = ctx->flush_head;
    ctx->flush_head = NULL;
    ctx->flush_tail = NULL; /* must clear with the head: a stale tail would be
                               appended to (use-after-free) on the next queue */
    while (conn) {
        ev_ws_conn_t* next = conn->flush_next;
        conn->flush_next = NULL;
        conn->on_flush = 0;
        /* recv_complete (not recv_len>0): a zero-length message is a valid
           complete message and must still be delivered. */
        if (conn->recv_complete)
            deliver_message(conn);
        conn_unref(conn); /* release the flush-list ref */
        conn = next;
    }
}

static void emit_close(ev_ws_conn_t* conn, int code, const char* reason) {
    EMIT_BEGIN(conn, on_close);
    XPUSHs(sv_2mortal(newSViv(code)));
    XPUSHs(reason ? sv_2mortal(newSVpv(reason, 0)) : &PL_sv_undef);
    EMIT_END(conn, "close handler");
}

static void emit_pong(ev_ws_conn_t* conn, const char* data, size_t len) {
    EMIT_BEGIN(conn, on_pong);
    XPUSHs(sv_2mortal(newSVpvn(data ? data : "", len)));
    EMIT_END(conn, "pong handler");
}

static void emit_drain(ev_ws_conn_t* conn) {
    EMIT_BEGIN(conn, on_drain);
    EMIT_END(conn, "drain handler");
}

/* Stop the connect-timeout watcher if it is running */
static void stop_connect_timer(ev_ws_conn_t* conn) {
    if (conn->connect_timer_active && conn->loop) {
        ev_timer_stop(conn->loop, &conn->connect_timer);
        conn->connect_timer_active = 0;
    }
}

/* Retain a callback option; a repeated key replaces the earlier value. A new
   reference, because val may be the caller's variable, free to change. */
static void set_cb(SV** slot, SV* val) {
    SV* old = *slot;
    *slot = newRV_inc(SvRV(val));
    if (old) SvREFCNT_dec(old);
}

/* Reject a non-numeric or negative value for a numeric option, instead of
   coercing it to 0 or wrapping it. Called from pass 1 (pre-retain); NV judges
   the sign for every finite value. Overloaded objects coerce themselves. */
static void
check_num_opt(const char *method, const char *key, SV *val) {
    int is_num = SvAMAGIC(val) || looks_like_number(val);
    if (strcmp(key, "max_message_size") == 0) {
        if (!is_num)
            croak("%s: option '%s' must be a non-negative integer", method, key);
        if (SvNV(val) < 0)
            croak("%s: option '%s' must not be negative", method, key);
    } else if (strcmp(key, "connect_timeout") == 0) {
        /* A negative or NaN deadline would silently disable the timer. */
        double t = is_num ? SvNV(val) : -1;
        if (t < 0 || t != t)
            croak("%s: option '%s' must be a non-negative number of seconds", method, key);
    }
}

/* Drop references to the (up to seven) callback SVs collected while parsing
   options, on an error path that croaks before they are owned elsewhere.
   Pass NULL for absent slots; SvREFCNT_dec of NULL is guarded out. */
static void free_cb_svs(SV* on_connect, SV* on_message, SV* on_close,
                        SV* on_error, SV* on_pong, SV* on_drain,
                        SV* on_handshake) {
    if (on_connect)   SvREFCNT_dec(on_connect);
    if (on_message)   SvREFCNT_dec(on_message);
    if (on_close)     SvREFCNT_dec(on_close);
    if (on_error)     SvREFCNT_dec(on_error);
    if (on_pong)      SvREFCNT_dec(on_pong);
    if (on_drain)     SvREFCNT_dec(on_drain);
    if (on_handshake) SvREFCNT_dec(on_handshake);
}

/* Keys accepted by connect()/listen()/adopt(). Anything else is a typo;
   warn rather than croak so pass-through hashes keep working. Matched on
   the key alone, before value validation runs. */
static int
ev_ws_opt_known(const char *key, const char *const *opts) {
    for (; *opts; opts++)
        if (strcmp(key, *opts) == 0)
            return 1;
    return 0;
}

/* Coercion used for an option: 'i' SvIV, 'u' SvUV, 'n' SvNV, 'b' SvTRUE,
   0 for anything else. SvTRUE needs its own kind: a value whose stringify
   lives but bool dies would otherwise die in pass 2, after retains. */
static char
ev_ws_opt_numkind(const char *key) {
    if (strcmp(key, "port") == 0) return 'i';
    if (strcmp(key, "max_message_size") == 0) return 'u';
    if (strcmp(key, "connect_timeout") == 0) return 'n';
    if (strcmp(key, "ssl_verify") == 0) return 'b';
    return 0;
}

/* Expected reference type for options that take one: 'c' for a code
   reference, 'h' for a hash reference, 0 for anything else. */
static char
ev_ws_opt_reftype(const char *key) {
    static const char *const cbs[] = {
        "on_connect", "on_message", "on_close", "on_error", "on_pong",
        "on_drain", "on_handshake", NULL
    };
    const char *const *cb;
    if (strcmp(key, "headers") == 0)
        return 'h';
    for (cb = cbs; *cb; cb++)
        if (strcmp(key, *cb) == 0)
            return 'c';
    return 0;
}

/* Warn on an unknown option key or a mistyped reference value. Undef stays
   silent for known options so callers can pass conditional options
   straight through; unknown keys warn even when undef (typo detection). */
static void
ev_ws_check_opt(const char *method, const char *key, SV *val,
                const char *const *opts) {
    char want;
    if (!ev_ws_opt_known(key, opts)) {
        warn("%s: unknown option '%s' ignored", method, key);
        return;
    }
    if (!SvOK(val))
        return;
    want = ev_ws_opt_reftype(key);
    if (want == 'c' && !(SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV))
        warn("%s: option '%s' is not a code reference, ignored", method, key);
    else if (want == 'h' && !(SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV))
        warn("%s: option '%s' is not a hash reference, ignored", method, key);
}

/* Reject CR/LF in a static headers HV: lws passes them through, splitting
   the header block on the wire. Called from pass 1 (pre-retain), so
   croaking here leaks nothing. Undef values are skipped, like inject. */
static void
check_headers_opt(const char *method, HV *hv) {
    HE *entry;
    hv_iterinit(hv);
    while ((entry = hv_iternext(hv))) {
        I32 klen;
        const char *key = hv_iterkey(entry, &klen);
        SV *val_sv = hv_iterval(hv, entry);
        STRLEN vlen;
        const char *val;
        if (memchr(key, '\r', klen) || memchr(key, '\n', klen))
            croak("%s: header name contains CR or LF", method);
        if (!SvOK(val_sv))
            continue;
        if (SvROK(val_sv) && !SvAMAGIC(val_sv))
            croak("%s: header '%.*s' value must be a string, not a reference",
                  method, (int)klen, key);
        val = SvPV(val_sv, vlen);
        if (memchr(val, '\r', vlen) || memchr(val, '\n', vlen))
            croak("%s: header '%.*s' value contains CR or LF",
                  method, (int)klen, key);
    }
}

/* Reject CR/LF in a string option emitted onto the wire (request splitting).
   Called from pass 1 (pre-retain). Never echoes the value: urls may carry
   userinfo. */
static void
check_str_opt(const char *method, const char *opt, SV *val) {
    STRLEN len;
    const char *s;
    if (SvROK(val) && !SvAMAGIC(val))
        croak("%s: %s must be a string, not a reference", method, opt);
    s = SvPV(val, len);
    if (memchr(s, '\r', len) || memchr(s, '\n', len))
        croak("%s: %s contains CR or LF", method, opt);
}

static const char *const ev_ws_connect_opts[] = {
    "url", "protocol", "ssl_verify", "max_message_size", "connect_timeout",
    "headers", "on_connect", "on_message", "on_close", "on_error", "on_pong",
    "on_drain", NULL
};

static const char *const ev_ws_listen_opts[] = {
    "port", "name", "protocol", "ssl_cert", "ssl_key", "ssl_ca",
    "max_message_size", "headers", "on_connect", "on_message", "on_close",
    "on_error", "on_pong", "on_drain", "on_handshake", NULL
};

static const char *const ev_ws_adopt_opts[] = {
    "fh", "initial_data", "max_message_size", "on_connect", "on_message",
    "on_close", "on_error", "on_pong", "on_drain", NULL
};

/* Drop the server's callback/header SV references (not protocol_name, which the
   live vhost still points at, nor the struct itself). Idempotent via NULL-out. */
static void free_server_svs(ev_ws_server_t* srv) {
    if (srv->on_connect)   { SvREFCNT_dec(srv->on_connect);   srv->on_connect = NULL; }
    if (srv->on_message)   { SvREFCNT_dec(srv->on_message);   srv->on_message = NULL; }
    if (srv->on_close)     { SvREFCNT_dec(srv->on_close);     srv->on_close = NULL; }
    if (srv->on_error)     { SvREFCNT_dec(srv->on_error);     srv->on_error = NULL; }
    if (srv->on_pong)      { SvREFCNT_dec(srv->on_pong);      srv->on_pong = NULL; }
    if (srv->on_drain)     { SvREFCNT_dec(srv->on_drain);     srv->on_drain = NULL; }
    if (srv->on_handshake) { SvREFCNT_dec(srv->on_handshake); srv->on_handshake = NULL; }
    if (srv->response_headers) {
        SvREFCNT_dec((SV*)srv->response_headers);
        srv->response_headers = NULL;
    }
}

/* lws counts only a PONG as life, and that can be stuck behind a long
   transfer in either direction: let progress count as well. */
static void confirm_alive(ev_ws_conn_t* conn) {
    double now = ev_now(conn->loop);
    if (now - conn->validated > VALIDITY_REFRESH) {
        conn->validated = now;
        lws_validity_confirmed(conn->wsi);
    }
}

/* Stop reading. The peer's PONGs go unread too, so keep telling lws that the
   connection is alive, or it hangs up; repeated from LWS_CALLBACK_TIMER. */
static void hold_recv(ev_ws_conn_t* conn) {
    lws_rx_flow_control(conn->wsi, 0);
    lws_validity_confirmed(conn->wsi);
    lws_set_timer_usecs(conn->wsi, VALIDITY_REFRESH * LWS_US_PER_SEC);
}

static void free_send_queue(ev_ws_conn_t* conn) {
    ev_ws_send_t* send;
    while ((send = conn->send_head)) {
        conn->send_head = send->next;
        Safefree(send);
    }
    conn->send_tail = NULL;
    conn->send_queue_bytes = 0;
    conn->writing = 0;
}

/* lws is done with the piece it was given */
static void piece_written(ev_ws_conn_t* conn) {
    ev_ws_send_t* send = conn->send_head;
    conn->writing = 0;
    conn->send_queue_bytes -= send->piece;
    send->sent += send->piece;
    if (send->sent == send->len) {
        conn->send_head = send->next;
        if (conn->send_head == NULL)
            conn->send_tail = NULL;
        Safefree(send);
    }
}

/* Free a connection's resources (not the struct itself) */
static void free_conn_resources(ev_ws_conn_t* conn) {
    DEBUG_LOG("Freeing connection resources: conn=%p", conn);

    stop_connect_timer(conn);

    if (conn->on_connect) { SvREFCNT_dec(conn->on_connect); conn->on_connect = NULL; }
    if (conn->on_message) { SvREFCNT_dec(conn->on_message); conn->on_message = NULL; }
    if (conn->on_close) { SvREFCNT_dec(conn->on_close); conn->on_close = NULL; }
    if (conn->on_error) { SvREFCNT_dec(conn->on_error); conn->on_error = NULL; }
    if (conn->on_pong) { SvREFCNT_dec(conn->on_pong); conn->on_pong = NULL; }
    if (conn->on_drain) { SvREFCNT_dec(conn->on_drain); conn->on_drain = NULL; }

    if (conn->custom_headers) {
        SvREFCNT_dec((SV*)conn->custom_headers);
        conn->custom_headers = NULL;
    }

    if (conn->response_headers) {
        SvREFCNT_dec((SV*)conn->response_headers);
        conn->response_headers = NULL;
    }

    if (conn->stash) { SvREFCNT_dec((SV*)conn->stash); conn->stash = NULL; }

    if (conn->url) { Safefree(conn->url); conn->url = NULL; }

    if (conn->adopted_fh) { SvREFCNT_dec(conn->adopted_fh); conn->adopted_fh = NULL; }

    if (conn->recv_buf) { Safefree(conn->recv_buf); conn->recv_buf = NULL; conn->recv_alloc = 0; }

    free_send_queue(conn);
}

static void conn_ref(ev_ws_conn_t* conn) {
    conn->refcnt++;
    DEBUG_LOG("conn_ref: %p refcnt=%d", conn, conn->refcnt);
}

static void conn_unref(ev_ws_conn_t* conn) {
    DEBUG_LOG("conn_unref: %p refcnt=%d", conn, conn->refcnt);
    if (--conn->refcnt == 0) {
        DEBUG_LOG("Actually freeing conn: %p", conn);
        free_conn_resources(conn);
        conn->magic = EV_WS_CONN_FREED;
        Safefree(conn);
    }
}

static void link_conn(ev_ws_ctx_t* ctx, ev_ws_conn_t* conn) {
    conn->ctx = ctx;
    conn->next = ctx->connections;
    if (ctx->connections) {
        ctx->connections->prev = conn;
    }
    ctx->connections = conn;
}

static void unlink_conn(ev_ws_conn_t* conn) {
    if (conn->ctx == NULL) return;

    if (conn->prev) {
        conn->prev->next = conn->next;
    } else {
        conn->ctx->connections = conn->next;
    }
    if (conn->next) {
        conn->next->prev = conn->prev;
    }
    conn->prev = NULL;
    conn->next = NULL;
    conn->ctx = NULL;
}

static void queue_send(ev_ws_conn_t* conn, const char* data, size_t len, enum lws_write_protocol write_mode) {
    int was_empty = (conn->send_head == NULL);
    size_t alloc = offsetof(ev_ws_send_t, data) + LWS_PRE + len;
    ev_ws_send_t* send = (ev_ws_send_t*)safemalloc(alloc);

    if (data && len > 0) {
        memcpy(send->data + LWS_PRE, data, len);
    }
    send->len = len;
    send->sent = 0;
    send->write_mode = write_mode;
    send->next = NULL;

    if (conn->send_tail) {
        conn->send_tail->next = send;
        conn->send_tail = send;
    } else {
        conn->send_head = send;
        conn->send_tail = send;
    }
    conn->send_queue_bytes += len;
    conn->drain_due = 1;

    if (was_empty && conn->wsi) {
        lws_callback_on_writable(conn->wsi);
    }
}

static void io_cb(EV_P_ ev_io* w, int revents) {
    ev_ws_fd_t* fdw = (ev_ws_fd_t*)w;
    ev_ws_ctx_t* ctx = fdw->ctx;
    struct lws_pollfd pollfd;

    (void)loop;

    if (ctx == NULL || ctx->magic != EV_WS_CTX_MAGIC || ctx->lws_ctx == NULL) {
        return;
    }

    pollfd.fd = fdw->fd;
    pollfd.events = fdw->poll_events;
    pollfd.revents = 0;

    if (revents & EV_READ)  pollfd.revents |= POLLIN;
    if (revents & EV_WRITE) pollfd.revents |= POLLOUT;
    if (revents & EV_ERROR) pollfd.revents |= POLLERR | POLLHUP;

    {
        int alive = 1;
        int* prev_flag = ctx->alive_flag;
        ctx->alive_flag = &alive;
        ctx_ref(ctx);
        ctx->service_depth++;
        lws_service_fd(ctx->lws_ctx, &pollfd);
        ctx->service_depth--;
        if (alive)
            flush_recv_messages(ctx); /* deliver messages reassembled above */
        if (alive) {
            ctx->alive_flag = prev_flag;
            schedule_timeout(ctx);
        } else if (prev_flag) {
            *prev_flag = 0; /* propagate destruction up the alive_flag chain */
        }
        maybe_destroy_lws_ctx(ctx);
        ctx_unref(ctx);
    }
}

#define FD_TABLE_INIT_SIZE 64

static void fd_table_grow(ev_ws_ctx_t* ctx, int needed) {
    int new_size = ctx->fd_table_size ? ctx->fd_table_size : FD_TABLE_INIT_SIZE;
    while (new_size <= needed) new_size *= 2;
    Renew(ctx->fd_table, new_size, ev_ws_fd_t*);
    Zero(ctx->fd_table + ctx->fd_table_size, new_size - ctx->fd_table_size, ev_ws_fd_t*);
    ctx->fd_table_size = new_size;
}

static void add_fd_watcher(ev_ws_ctx_t* ctx, int fd, int events) {
    ev_ws_fd_t* fdw;
    int ev_events = 0;

    if (fd < 0) return;
    if (fd >= ctx->fd_table_size) fd_table_grow(ctx, fd);

    fdw = ctx->fd_table[fd];
    if (fdw != NULL) {
        change_fd_watcher(ctx, fd, events);
        return;
    }

    Newxz(fdw, 1, ev_ws_fd_t);
    fdw->ctx = ctx;
    fdw->fd = fd;
    fdw->poll_events = events;

    if (events & POLLIN) ev_events |= EV_READ;
    if (events & POLLOUT) ev_events |= EV_WRITE;

    DEBUG_LOG("add_fd_watcher: fd=%d poll_events=%d ev_events=%d", fd, events, ev_events);

    ev_io_init(&fdw->io, io_cb, fd, ev_events ? ev_events : EV_READ);
    if (ev_events)
        ev_io_start(ctx->loop, &fdw->io);

    ctx->fd_table[fd] = fdw;
}

static void del_fd_watcher(ev_ws_ctx_t* ctx, int fd) {
    ev_ws_fd_t* fdw;
    if (fd < 0 || fd >= ctx->fd_table_size) return;
    fdw = ctx->fd_table[fd];
    if (fdw == NULL) return;

    ev_io_stop(ctx->loop, &fdw->io);
    ctx->fd_table[fd] = NULL;
    Safefree(fdw);
}

static void change_fd_watcher(ev_ws_ctx_t* ctx, int fd, int events) {
    ev_ws_fd_t* fdw;
    int ev_events = 0;

    if (fd < 0) return;
    if (fd >= ctx->fd_table_size) {
        add_fd_watcher(ctx, fd, events);
        return;
    }
    fdw = ctx->fd_table[fd];
    if (fdw == NULL) {
        add_fd_watcher(ctx, fd, events);
        return;
    }

    fdw->poll_events = events;

    if (events & POLLIN) ev_events |= EV_READ;
    if (events & POLLOUT) ev_events |= EV_WRITE;

    DEBUG_LOG("change_fd_watcher: fd=%d poll_events=%d ev_events=%d", fd, events, ev_events);

    ev_io_stop(ctx->loop, &fdw->io);
    if (ev_events == 0) return;
    ev_io_set(&fdw->io, fd, ev_events);
    ev_io_start(ctx->loop, &fdw->io);
}

static void free_all_fd_watchers(ev_ws_ctx_t* ctx) {
    int i;
    for (i = 0; i < ctx->fd_table_size; i++) {
        ev_ws_fd_t* fdw = ctx->fd_table[i];
        if (fdw) {
            if (ctx->loop) ev_io_stop(ctx->loop, &fdw->io);
            Safefree(fdw);
            ctx->fd_table[i] = NULL;
        }
    }
    Safefree(ctx->fd_table);
    ctx->fd_table = NULL;
    ctx->fd_table_size = 0;
}

static void connect_timeout_cb(EV_P_ ev_timer* w, int revents) {
    ev_ws_conn_t* conn = (ev_ws_conn_t*)w->data;
    (void)loop; (void)revents;
    conn->connect_timer_active = 0;
    conn->closing = 1;
    conn->connect_timed_out = 1;
    conn_ref(conn);
    emit_connect_error(conn, "connect timeout");
    if (conn->magic == EV_WS_CONN_MAGIC && conn->wsi) {
        /* A stuck handshake never delivers a writable, so requesting one
           used to leave the conn unreaped until lws's own ~15s timeout
           (which then fired a second on_error). Ask lws to kill the wsi
           at its next timeout check instead. */
        lws_wsi_close(conn->wsi, LWS_TO_KILL_ASYNC);
        lws_callback_on_writable(conn->wsi);
    }
    conn_unref(conn);
}

/* libwebsockets callback */
static int ws_callback(struct lws* wsi, enum lws_callback_reasons reason,
                       void* user, void* in, size_t len) {
    struct lws_context* lws_ctx = wsi ? lws_get_context(wsi) : NULL;
    ev_ws_ctx_t* ctx = lws_ctx ? (ev_ws_ctx_t*)lws_context_user(lws_ctx) : NULL;
    ev_ws_conn_t* conn = (ev_ws_conn_t*)user;

    if (!conn && wsi && pending_adoption) {
        DEBUG_LOG("Associating pending adoption: conn=%p", pending_adoption);
        lws_set_wsi_user(wsi, pending_adoption);
        conn = pending_adoption;
        /* Bridge once: a synchronously-rejected handshake clears the user
           pointer (CLOSED), and re-bridging a later callback would unref the
           same conn twice at WSI_DESTROY. */
        pending_adoption = NULL;
        if (!conn->wsi) conn->wsi = wsi;
        register_adoption(conn, wsi);
    }

    if (ctx && ctx->magic != EV_WS_CTX_MAGIC) {
        /* Context is being destroyed. Only handle cleanup callbacks. */
        if (reason != LWS_CALLBACK_WSI_DESTROY &&
            reason != LWS_CALLBACK_PROTOCOL_DESTROY) {
            return 0;
        }
    }

    DEBUG_LOG("callback reason=%d user=%p ctx=%p wsi=%p conn=%p", (int)reason, user, ctx, wsi, conn);

    switch (reason) {
        /* Poll fd management callbacks */
        case LWS_CALLBACK_ADD_POLL_FD: {
            struct lws_pollargs* pa = (struct lws_pollargs*)in;
            DEBUG_LOG("ADD_POLL_FD: ctx=%p fd=%d events=%d", ctx, pa->fd, pa->events);
            if (ctx && ctx->magic == EV_WS_CTX_MAGIC) {
                add_fd_watcher(ctx, pa->fd, pa->events);
            }
            break;
        }

        case LWS_CALLBACK_DEL_POLL_FD: {
            struct lws_pollargs* pa = (struct lws_pollargs*)in;
            if (ctx && ctx->magic == EV_WS_CTX_MAGIC) {
                del_fd_watcher(ctx, pa->fd);
            }
            break;
        }

        case LWS_CALLBACK_CHANGE_MODE_POLL_FD: {
            struct lws_pollargs* pa = (struct lws_pollargs*)in;
            if (ctx && ctx->magic == EV_WS_CTX_MAGIC) {
                change_fd_watcher(ctx, pa->fd, pa->events);
            }
            break;
        }

        case LWS_CALLBACK_CLIENT_APPEND_HANDSHAKE_HEADER: {
            if (conn && conn->magic == EV_WS_CONN_MAGIC && conn->custom_headers) {
                unsigned char **p = (unsigned char **)in;
                unsigned char *end = (*p) + len;
                if (inject_headers(wsi, conn->custom_headers, p, end)) {
                    /* Headers exceeded the handshake buffer. lws aborts
                       without any error callback, so detach and report
                       exactly like CLIENT_CONNECTION_ERROR (no on_close
                       follows, and user code never sees the zombie). */
                    stop_connect_timer(conn);
                    lws_set_wsi_user(wsi, NULL);
                    conn->wsi = NULL;
                    conn->connected = 0;
                    unlink_conn(conn);
                    conn_ref(conn);
                    emit_error(conn, "request headers too large");
                    conn_unref(conn);
                    conn_unref(conn); /* drop wsi ref */
                    return -1;
                }
            }
            break;
        }
        
        case LWS_CALLBACK_CLIENT_FILTER_PRE_ESTABLISH: {
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                static const header_def_t resp_hdrs[] = {
                    { WSI_TOKEN_HTTP_SET_COOKIE, "Set-Cookie", 10 },
                    { WSI_TOKEN_HTTP_CONTENT_TYPE, "Content-Type", 12 },
                    { WSI_TOKEN_HTTP_SERVER, "Server", 6 },
                    { WSI_TOKEN_PROTOCOL, "Sec-WebSocket-Protocol", 22 },
#ifdef WSI_TOKEN_HTTP_LOCATION
                    { WSI_TOKEN_HTTP_LOCATION, "Location", 8 },
#endif
#ifdef WSI_TOKEN_HTTP_WWW_AUTHENTICATE
                    { WSI_TOKEN_HTTP_WWW_AUTHENTICATE, "WWW-Authenticate", 16 },
#endif
                };
                int hi;
                if (!conn->response_headers) conn->response_headers = newHV();
                for (hi = 0; hi < (int)(sizeof(resp_hdrs)/sizeof(resp_hdrs[0])); hi++) {
                    capture_header(wsi, conn->response_headers, resp_hdrs[hi].tok,
                                   resp_hdrs[hi].name, resp_hdrs[hi].nlen);
                }
            }
            break;
        }

        case LWS_CALLBACK_FILTER_PROTOCOL_CONNECTION: {
            struct lws_vhost *vh = lws_get_vhost(wsi);
            ev_ws_server_t *srv = vh ? (ev_ws_server_t *)lws_get_vhost_user(vh) : NULL;
            if (srv && srv->magic == EV_WS_SRV_MAGIC && srv->on_handshake) {
                HV *hdrs = newHV();
                int count;
                SV *result;
                capture_request_headers(wsi, hdrs);

                dSP;
                ENTER;
                SAVETMPS;
                PUSHMARK(SP);
                XPUSHs(sv_2mortal(newRV_noinc((SV*)hdrs)));
                PUTBACK;
                sv_setsv(ERRSV, &PL_sv_undef);
                count = call_sv(srv->on_handshake, G_SCALAR | G_EVAL);
                SPAGAIN;
                if (SvROK(ERRSV) || SvTRUE(ERRSV)) {
                    if (count) (void)POPs;
                    PUTBACK;
                    cb_warn(newSVpvs("exception in on_handshake: "), ERRSV);
                    FREETMPS;
                    LEAVE;
                    return -1;
                }
                result = count ? POPs : &PL_sv_undef;
                if (!SvROK(result) && !SvTRUE(result)) {
                    PUTBACK;
                    FREETMPS;
                    LEAVE;
                    return -1;
                }
                if (SvROK(result) && SvTYPE(SvRV(result)) == SVt_PVHV) {
                    char key[32];
                    int klen = wsi_key(key, wsi);
                    SV *val = newRV_inc(SvRV(result));
                    if (!handshake_headers_map)
                        handshake_headers_map = newHV();
                    if (!hv_store(handshake_headers_map, key, klen, val, 0))
                        SvREFCNT_dec(val);
                }
                PUTBACK;
                FREETMPS;
                LEAVE;
            }
            break;
        }

        /* Connection callbacks */
        case LWS_CALLBACK_ESTABLISHED:
            if (!conn) {
                struct lws_vhost *vh = lws_get_vhost(wsi);
                ev_ws_server_t *srv = vh ? (ev_ws_server_t *)lws_get_vhost_user(vh) : NULL;
                if (ctx && srv && srv->magic == EV_WS_SRV_MAGIC) {
                    ev_ws_conn_t *c;
                    Newxz(c, 1, ev_ws_conn_t);
                    c->magic = EV_WS_CONN_MAGIC;
                    c->wsi = wsi;
                    c->refcnt = 1; /* For LWS */
                    c->max_message_size = srv->max_message_size;
                    c->loop = ctx->loop;
                    link_conn(ctx, c);
                    c->on_connect = srv->on_connect ? SvREFCNT_inc(srv->on_connect) : NULL;
                    c->on_message = srv->on_message ? SvREFCNT_inc(srv->on_message) : NULL;
                    c->on_close = srv->on_close ? SvREFCNT_inc(srv->on_close) : NULL;
                    c->on_error = srv->on_error ? SvREFCNT_inc(srv->on_error) : NULL;
                    c->on_pong = srv->on_pong ? SvREFCNT_inc(srv->on_pong) : NULL;
                    c->on_drain = srv->on_drain ? SvREFCNT_inc(srv->on_drain) : NULL;

                    c->response_headers = newHV();
                    capture_request_headers(wsi, c->response_headers);

                    lws_set_wsi_user(wsi, c);
                    conn = c;
                }
            }
            /* fallthrough */
        case LWS_CALLBACK_CLIENT_ESTABLISHED:
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                DEBUG_LOG("Connected (reason %d): conn=%p", (int)reason, conn);
                stop_connect_timer(conn);
                /* Too late: it timed out or was aborted, and the kill is
                   on its way. */
                if (conn->closing)
                    break;
                conn->connected = 1;
                if (conn->paused)
                    hold_recv(conn);
                emit_connect(conn);
            }
            break;

        case LWS_CALLBACK_TIMER:
            if (conn && conn->magic == EV_WS_CONN_MAGIC && conn->paused && !conn->closing)
                hold_recv(conn);
            break;

        case LWS_CALLBACK_ADD_HEADERS: {
            struct lws_process_html_args *args = (struct lws_process_html_args *)in;
            unsigned char *p_end = (unsigned char *)args->p + args->max_len;
            struct lws_vhost *vh = lws_get_vhost(wsi);
            ev_ws_server_t *srv = vh ? (ev_ws_server_t *)lws_get_vhost_user(vh) : NULL;
            if (srv && srv->magic == EV_WS_SRV_MAGIC && srv->response_headers)
                if (inject_headers(wsi, srv->response_headers,
                                   (unsigned char **)&args->p, p_end))
                    return 1;
            if (handshake_headers_map) {
                char key[32];
                int klen = wsi_key(key, wsi);
                SV *val;
                /* hv_delete mortalizes its return; without a scope the
                   headers HV pins until EV::run exits (never, in a daemon). */
                ENTER;
                SAVETMPS;
                val = hv_delete(handshake_headers_map, key, klen, 0);
                if (val && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV)
                    if (inject_headers(wsi, (HV*)SvRV(val), (unsigned char **)&args->p, p_end)) {
                        FREETMPS;
                        LEAVE;
                        return 1;
                    }
                FREETMPS;
                LEAVE;
            }
            break;
        }

        case LWS_CALLBACK_RECEIVE_PONG:
        case LWS_CALLBACK_CLIENT_RECEIVE_PONG:
            if (conn && conn->magic == EV_WS_CONN_MAGIC && !conn->aborted) {
                emit_pong(conn, (const char *)in, len);
            }
            break;

        case LWS_CALLBACK_RECEIVE:
        case LWS_CALLBACK_CLIENT_RECEIVE:
            if (conn && conn->magic == EV_WS_CONN_MAGIC && !conn->aborted) {
                int is_final = lws_is_final_fragment(wsi);
                int is_binary = lws_frame_is_binary(wsi);
                DEBUG_LOG("Received data (reason %d): len=%zu final=%d binary=%d", (int)reason, len, is_final, is_binary);

                /* Not while sends are pending: a peer that never reads must
                   still time out. */
                if (!conn->closing && conn->send_queue_bytes == 0)
                    confirm_alive(conn);

                if (lws_is_first_fragment(wsi)) {
                    /* A new message begins. If a completed message is still
                       buffered, deliver it first: with permessage-deflate lws
                       inflates one frame into several callbacks each flagged
                       "final", so we must reassemble across callbacks rather
                       than treat every final callback as a whole message. */
                    if (conn->recv_complete) {
                        conn_ref(conn);
                        deliver_message(conn);
                        /* Only our guard ref remains (the handler dropped
                           every outside ref): the new fragment has no
                           delivery path, so stop here instead of accumulating
                           into freed memory below. */
                        if (conn->refcnt == 1 || conn->aborted) {
                            conn_unref(conn);
                            break;
                        }
                        conn_unref(conn);
                    }
                    conn->recv_len = 0;
                    conn->recv_complete = 0;
                    conn->recv_is_binary = is_binary;
                }

                /* Enforce max message size */
                if (conn->max_message_size > 0 && conn->recv_len + len > conn->max_message_size) {
                    int rc;
                    conn_ref(conn);
                    emit_error(conn, "message exceeds max_message_size");
                    if (conn->magic == EV_WS_CONN_MAGIC) {
                        Safefree(conn->recv_buf);
                        conn->recv_buf = NULL;
                        conn->recv_len = 0;
                        conn->recv_alloc = 0;
                        conn->recv_complete = 0;
                    }
                    /* An ordinary close would replace the kill abort() asked for */
                    rc = conn->aborted ? 0 : -1;
                    conn_unref(conn);
                    return rc;
                }

                /* Accumulate data */
                if (conn->recv_len + len > conn->recv_alloc) {
                    size_t new_alloc = conn->recv_alloc ? conn->recv_alloc * 2 : 4096;
                    while (new_alloc < conn->recv_len + len) new_alloc *= 2;
                    if (conn->max_message_size > 0 && new_alloc > conn->max_message_size)
                        new_alloc = conn->max_message_size;
                    Renew(conn->recv_buf, new_alloc, char);
                    conn->recv_alloc = new_alloc;
                }
                if (len) /* guard: recv_buf may still be NULL for an empty frame */
                    memcpy(conn->recv_buf + conn->recv_len, in, len);
                conn->recv_len += len;
                conn->recv_complete = is_final;

                /* Queue the connection so its completed message is delivered
                   once the current lws service call drains all available input
                   (see flush_recv_messages). is_final alone is unreliable under
                   permessage-deflate, so we defer delivery: a fully-received
                   message (recv_complete) is emitted either in the first-fragment
                   branch above when the next message starts, or at flush time.
                   The flush-list ref keeps conn alive until then. */
                /* The sync emit above may have destroyed the context (conn->ctx
                   is then NULL, and no flush will ever run); the fragment is
                   undeliverable, so drop it instead of queueing. */
                if (!conn->on_flush && conn->ctx) {
                    ev_ws_ctx_t* fctx = conn->ctx;
                    conn_ref(conn);
                    conn->flush_next = NULL;
                    if (fctx->flush_tail)
                        fctx->flush_tail->flush_next = conn;
                    else
                        fctx->flush_head = conn;
                    fctx->flush_tail = conn;
                    conn->on_flush = 1;
                }
            }
            break;

        case LWS_CALLBACK_SERVER_WRITEABLE:
        case LWS_CALLBACK_CLIENT_WRITEABLE:
            if (conn && conn->magic == EV_WS_CONN_MAGIC && !conn->aborted) {
                ev_ws_send_t* send;
                int n;
                /* lws calls back only once it has compressed and flushed all
                   it was given */
                if (conn->writing) {
                    piece_written(conn);
                    confirm_alive(conn);
                }
                while ((send = conn->send_head)) {
                    int mode = (int)send->write_mode;
                    if (send->sent)
                        mode = LWS_WRITE_CONTINUATION | (mode & LWS_WRITE_NO_FIN);
                    send->piece = send->len - send->sent;
                    if (send->piece > SEND_PIECE) {
                        send->piece = SEND_PIECE;
                        mode |= LWS_WRITE_NO_FIN;
                    }
                    DEBUG_LOG("Writing data: len=%zu mode=%d", send->piece, mode);
                    conn->writing = 1;
                    n = lws_write(wsi, (unsigned char*)send->data + LWS_PRE + send->sent,
                                  send->piece, (enum lws_write_protocol)mode);

                    if (n < 0) {
                        /* Stay attached: -1 makes lws close the wsi, and
                           CLOSED emits on_close and drops the wsi ref. */
                        if (!conn->closing)
                            conn->aborted = 1;
                        conn->closing = 1;
                        emit_error(conn, "write failed");
                        return -1;
                    }

                    /* Choked: lws may hold the rest of the piece, and closing
                       now would lose it and the Close frame. */
                    if (lws_send_pipe_choked(wsi)) {
                        lws_callback_on_writable(wsi);
                        return 0;
                    }
                    piece_written(conn);
                }
                if (conn->closing) {
                    DEBUG_LOG("Closing connection via writeable callback");
                    return -1;
                }
                if (conn->drain_due) {
                    conn->drain_due = 0;
                    emit_drain(conn); /* self-guards on a registered on_drain */
                }
            }
            break;

        case LWS_CALLBACK_CLIENT_CONNECTION_ERROR:
            DEBUG_LOG("CLIENT_CONNECTION_ERROR: conn=%p", conn);
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                const char* err = in ? (const char*)in : "connection error";
                stop_connect_timer(conn);
                /* Clear wsi user pointer so WSI_DESTROY (which follows) sees NULL
                   and skips — we handle cleanup here to avoid double conn_unref
                   if Context::DESTROY fires from within the callback. */
                lws_set_wsi_user(wsi, NULL);
                conn->wsi = NULL;
                conn->connected = 0;
                conn->initiating = 0;
                unlink_conn(conn);
                conn_ref(conn);
                emit_not_connected(conn, err);
                conn_unref(conn);
                conn_unref(conn); /* drop wsi ref */
            }
            break;

        case LWS_CALLBACK_WS_PEER_INITIATED_CLOSE:
            /* lws delivers the peer's close payload only here; CLOSED
               arrives later with in=NULL. Stash for on_close. A codeless
               frame reports 1005 (no status received) and a 1-byte payload
               1002 (a code needs 0 or 2+ bytes), so neither is conflated
               with abnormal teardown (1006). */
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                if (in && len >= 2) {
                    parse_close_payload(in, len, &conn->peer_close_code,
                        conn->peer_close_reason, sizeof(conn->peer_close_reason),
                        &conn->peer_close_has_reason);
                } else {
                    conn->peer_close_code = (len == 0) ? 1005 : 1002;
                    conn->peer_close_has_reason = 0;
                }
                conn->peer_close_seen = 1;
                /* lws 5.1 can wait 15 s for the peer to hang up before CLOSED.
                   Take no more data; first deliver a message that came along,
                   as its handler may call send(). */
                conn_ref(conn);
                if (conn->recv_complete && !conn->aborted)
                    deliver_message(conn);
                conn->closing = 1;
                conn_unref(conn);
            }
            break;

        case LWS_CALLBACK_CLIENT_CLOSED:
        case LWS_CALLBACK_CLOSED:
            DEBUG_LOG("CLOSED: conn=%p", conn);
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                int close_code = 1000;
                int was_connected = conn->connected;
                stop_connect_timer(conn);
                const char* close_reason = NULL;
                char reason_buf[126];
                int has_reason = 0;

                if (conn->peer_close_seen) {
                    close_code = conn->peer_close_code;
                    if (conn->peer_close_has_reason)
                        close_reason = conn->peer_close_reason;
                } else if (in && len >= 2) {
                    parse_close_payload(in, len, &close_code, reason_buf,
                        sizeof(reason_buf), &has_reason);
                    if (has_reason)
                        close_reason = reason_buf;
                } else if (!conn->closing || conn->aborted) {
                    /* No close frame from the peer and we didn't initiate:
                       abnormal teardown (1006), not a clean close. */
                    close_code = 1006;
                }

                DEBUG_LOG("Emitting close: code=%d", close_code);
                lws_set_wsi_user(wsi, NULL);
                conn->connected = 0;
                conn->closed = was_connected;
                conn->wsi = NULL;
                free_send_queue(conn);
                unlink_conn(conn);
                conn_ref(conn);
                /* on_close only for a connection the user saw connect: lws
                   also gets here from a rejected upgrade. */
                if (!was_connected) {
                    emit_not_connected(conn, "handshake failed");
                } else {
                    /* Deliver a fully-received-but-not-yet-flushed message before
                       on_close, so on_message precedes on_close even when the data
                       and the close arrive in the same lws service pass (delivery is
                       otherwise deferred to flush_recv_messages, which runs after the
                       service returns -- i.e. after this CLOSED callback). */
                    if (conn->recv_complete)
                        deliver_message(conn);
                    emit_close(conn, close_code, close_reason);
                }
                conn_unref(conn);
                conn_unref(conn); /* drop wsi ref */
            }
            break;

        case LWS_CALLBACK_PROTOCOL_DESTROY: {
            struct lws_vhost *vh = wsi ? lws_get_vhost(wsi) : NULL;
            if (vh) {
                ev_ws_server_t *srv = (ev_ws_server_t *)lws_get_vhost_user(vh);
                if (srv && (srv->magic == EV_WS_SRV_MAGIC || srv->magic == EV_WS_SRV_FREED)) {
                    /* SRV_FREED means a failed listen() already dropped the SV
                       refs but deliberately left protocol_name alive (the vhost
                       still pointed at it); free it here, once, at teardown. */
                    if (srv->magic == EV_WS_SRV_MAGIC)
                        free_server_svs(srv);
                    if (srv->protocol_name) Safefree(srv->protocol_name);
                    Safefree(srv);
                }
            }
            break;
        }

        case LWS_CALLBACK_WSI_DESTROY:
            if (handshake_headers_map) {
                char key[32];
                int klen = wsi_key(key, wsi);
                hv_delete(handshake_headers_map, key, klen, G_DISCARD);
            }
            release_adopted_wsi(wsi);
            if (conn && conn->magic == EV_WS_CONN_MAGIC) {
                /* Still attached, so nothing above reported its end */
                DEBUG_LOG("WSI destroyed: conn=%p", conn);
                stop_connect_timer(conn);
                conn->wsi = NULL;
                conn->connected = 0;
                unlink_conn(conn);
                emit_not_connected(conn, "handshake failed");
                conn_unref(conn); /* drop wsi ref; frees resources when refcnt hits 0 */
            }
            break;

        case LWS_CALLBACK_HTTP:
            /* A plain (non-upgrade) HTTP request arrived on a WebSocket
               listener. Without this case it fell through to "default: return
               0", which tells lws the transaction was handled -- but we never
               send a response, so the connection sat open until the peer gave
               up. Port scanners, health checks and browsers all hit this and
               accumulated half-open connections. Answer 426 and close. */
            lws_return_http_status(wsi, 426, "Upgrade Required");
            return -1;

        default:
            break;
    }

    return 0;
}

static const struct lws_protocols protocols[] = {
    {
        EV_WS_PROTOCOL_NAME,
        ws_callback,
        0,
        65536, /* rx buffer size */
        0,
        NULL,
        0
    },
    { NULL, NULL, 0, 0, 0, NULL, 0 }
};

/* Pin libwebsockets' global TLS init for the whole process.

   lws refcounts the global OpenSSL init across contexts created with
   LWS_SERVER_OPTION_DO_SSL_GLOBAL_INIT. When that refcount falls to zero (the
   last such context is destroyed) lws runs OPENSSL_cleanup(), which OpenSSL
   1.1+/3.x cannot undo: creating another TLS context then fails, and lws's own
   error reporting dereferences torn-down state and crashes. So a program that
   destroys its TLS context and makes a new one (reconnect-with-fresh-ctx,
   worker recycling, test suites) would break.

   A TLS-using context still needs its own GLOBAL_INIT flag for its TLS to work
   (the flag is per-context: "initialize the SSL library at all"); we keep that.
   This keepalive is a single extra flagged context, created on first TLS use
   and never destroyed or serviced, that holds the refcount floor at >= 1 so no
   user context's teardown can trigger the cleanup. Returns 1 if held.

   Idempotent; single-threaded use only (like the rest of this module). */
static int ensure_ssl_keepalive(void) {
    struct lws_context_creation_info info;
    if (ssl_keepalive_ctx)
        return 1;
    memset(&info, 0, sizeof(info));
    info.port = CONTEXT_PORT_NO_LISTEN;
    info.protocols = protocols;
    info.gid = -1;
    info.uid = -1;
    info.options = LWS_SERVER_OPTION_DO_SSL_GLOBAL_INIT;
    ssl_keepalive_ctx = lws_create_context(&info);
    return ssl_keepalive_ctx != NULL;
}

/* Best-effort EADDRINUSE probe for the listen-failure croak: bind the port
   ourselves with server semantics; EADDRINUSE means something really holds it. */
static int port_held_on_family(int family, int port) {
    int fd, on = 1, held = 0;
    struct sockaddr_storage ss;
    socklen_t len;
    memset(&ss, 0, sizeof(ss));
    if (family == AF_INET) {
        struct sockaddr_in* s4 = (struct sockaddr_in*)&ss;
        s4->sin_family = AF_INET;
        s4->sin_port = htons((unsigned short)port);
        len = sizeof(*s4);
    } else {
        struct sockaddr_in6* s6 = (struct sockaddr_in6*)&ss;
        s6->sin6_family = AF_INET6;
        s6->sin6_port = htons((unsigned short)port);
        len = sizeof(*s6);
    }
    fd = socket(family, SOCK_STREAM, 0);
    if (fd < 0)
        return 0;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
    if (bind(fd, (struct sockaddr*)&ss, len) < 0 && errno == EADDRINUSE)
        held = 1;
    close(fd);
    return held;
}

MODULE = EV::Websockets  PACKAGE = EV::Websockets

BOOT:
{
    I_EV_API("EV::Websockets");
    lws_set_log_level(LLL_ERR | LLL_WARN, NULL);
}

void
_warn(SV* what, SV* detail);
CODE:
    warn("EV::Websockets: %" SVf "%" SVf, SVfARG(what), SVfARG(detail));

void
_set_debug(int enable);
CODE:
{
    ev_ws_debug = enable;
    if (enable)
        lws_set_log_level(LLL_ERR | LLL_WARN | LLL_NOTICE | LLL_INFO | LLL_DEBUG, NULL);
    else
        lws_set_log_level(LLL_ERR | LLL_WARN, NULL);
}

MODULE = EV::Websockets  PACKAGE = EV::Websockets::Context

EV::Websockets::Context
_new(char* class, EV::Loop loop, const char* proxy = NULL, int proxy_port = 0, const char* ssl_cert = NULL, const char* ssl_key = NULL, const char* ssl_ca = NULL, int ssl_init = -1);
CODE:
{
    struct lws_context_creation_info info;
    void* foreign_loops[1];

    Newxz(RETVAL, 1, ev_ws_ctx_t);
    RETVAL->magic = EV_WS_CTX_MAGIC;
    RETVAL->refcnt = 1; /* Perl owns the context */
    RETVAL->loop = loop;
    RETVAL->loop_sv = SvREFCNT_inc(ST(1));

    foreign_loops[0] = loop;

    memset(&info, 0, sizeof(info));
    info.port = CONTEXT_PORT_NO_LISTEN;
    info.protocols = protocols;
#ifdef LWS_HAS_EXTENSIONS
    info.extensions = extensions;
#endif
    info.gid = -1;
    info.uid = -1;
    /* ssl_init: -1 = manage OpenSSL init (default); 1 = force; 0 = coexist
       (leave it to another TLS library). When we manage it, flag this context
       so its own TLS works, and also pin the global init in a process-lifetime
       keepalive so destroying this context can't drop lws's TLS refcount to
       zero (which would run OPENSSL_cleanup() and break later TLS use). */
    info.options = 0;
    if (ssl_init != 0) {
        info.options = LWS_SERVER_OPTION_DO_SSL_GLOBAL_INIT;
        ensure_ssl_keepalive();
    }
    info.user = RETVAL;
    info.foreign_loops = foreign_loops;
    info.vhost_name = "default";
    
    if (proxy && strlen(proxy) > 0) {
        const char *shown = strrchr(proxy, '@');
        /* Log the host only: the string may carry user:password@. */
        DEBUG_LOG("Context using proxy: %s:%d", shown ? shown + 1 : proxy, proxy_port);
        info.http_proxy_address = proxy;
        info.http_proxy_port = proxy_port;
    }

    if (ssl_cert && strlen(ssl_cert) > 0) {
        info.ssl_cert_filepath = ssl_cert;
        info.ssl_private_key_filepath = ssl_key;
        if (ssl_ca && strlen(ssl_ca) > 0)
            info.ssl_ca_filepath = ssl_ca;
    }

    DEBUG_LOG("Creating context (manual integration)");

    RETVAL->lws_ctx = lws_create_context(&info);
    if (RETVAL->lws_ctx == NULL) {
        SvREFCNT_dec(RETVAL->loop_sv);
        Safefree(RETVAL);
        croak("Failed to create libwebsockets context");
    }
    ev_timer_init(&RETVAL->timer, timer_cb, 0.00001, 0.);
    RETVAL->timer.data = (void*)RETVAL;

    schedule_timeout(RETVAL);

    DEBUG_LOG("Context created successfully");
}
OUTPUT:
    RETVAL

void
DESTROY(EV::Websockets::Context self);
CODE:
{
    ev_ws_conn_t* conn;
    ev_ws_conn_t* next;

    if (self->magic != EV_WS_CTX_MAGIC) return;

    sv_setiv(SvRV(ST(0)), 0);
    self->magic = EV_WS_CTX_FREED;

    ev_timer_stop(self->loop, &self->timer);

    free_all_fd_watchers(self);

    /* Release connections still queued for message delivery (no delivery during
       teardown); each holds a flush-list ref. They remain in self->connections
       and are torn down by the loop below. */
    while (self->flush_head) {
        conn = self->flush_head;
        self->flush_head = conn->flush_next;
        conn->on_flush = 0;
        conn->flush_next = NULL;
        conn_unref(conn); /* release the flush-list ref */
    }
    self->flush_tail = NULL;

    /* Close all connections */
    for (conn = self->connections; conn != NULL; conn = next) {
        next = conn->next;
        conn->ctx = NULL;
        conn->prev = NULL;
        conn->next = NULL;
        /* The loop may die with us: stop conn timers and detach conns from
           it now, so a surviving $conn never touches a freed loop. */
        stop_connect_timer(conn);
        conn->loop = NULL;
        if (conn->wsi) {
            lws_set_wsi_user(conn->wsi, NULL);
            conn->wsi = NULL;
        }
        free_send_queue(conn);
        conn_unref(conn); /* drop wsi ref — may free conn */
    }
    self->connections = NULL;

    /* With an lws call on the stack (a callback destroyed us), destroying
       re-entrantly would strand the outer call over freed wsis; the
       outermost exit runs it via maybe_destroy_lws_ctx instead. */
    if (self->lws_ctx && self->service_depth == 0) {
        lws_context_destroy(self->lws_ctx);
        self->lws_ctx = NULL;
    }

    self->loop = NULL;
    if (self->loop_sv) { SvREFCNT_dec(self->loop_sv); self->loop_sv = NULL; }
    if (self->alive_flag) *self->alive_flag = 0;
    ctx_unref(self); /* drops Perl ref; Safefree happens when refcnt==0 */
}

EV::Websockets::Connection
connect(EV::Websockets::Context self, ...);
PREINIT:
    struct lws_client_connect_info ccinfo;
    const char* url = NULL;
    const char* protocol = NULL;
    char* host = NULL;
    char* host_header = NULL; /* for IPv6: "[::1]" form */
    char* path = NULL;
    int port = 80;
    int use_ssl = 0;
    int ssl_verify = 1;
    char* url_copy = NULL;
    char* p;
    char* path_start;
    SV* on_connect = NULL;
    SV* on_message = NULL;
    SV* on_close = NULL;
    SV* on_error = NULL;
    SV* on_pong = NULL;
    SV* on_drain = NULL;
    SV* headers_hv = NULL;
    size_t max_message_size = 0;
    double connect_timeout = 0;
    int i;
CODE:
{
    if (self->magic != EV_WS_CTX_MAGIC) {
        croak("Context has been destroyed");
    }

    /* Options are key => value pairs. A dangling key used to be silently
       ignored, hiding typos and truncated argument lists. Checked before any
       callback SV is retained, so croaking here leaks nothing. */
    if (((items - 1) % 2) != 0) {
        SV* dangling = ST(items - 1);
        croak("odd number of options: key '%s' has no value",
              SvOK(dangling) ? SvPV_nolen(dangling) : "undef");
    }

    /* Two passes: warnings and stringification first, retains second. A
       dying $SIG{__WARN__} handler or a value that dies on stringify would
       otherwise strand callbacks retained from earlier options. */
    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        ev_ws_check_opt("connect", key, val, ev_ws_connect_opts);
        if (SvOK(val) && ev_ws_opt_known(key, ev_ws_connect_opts)) {
            if (ev_ws_opt_reftype(key) == 0)
                SvPV_nolen(val);
            check_num_opt("connect", key, val);
            switch (ev_ws_opt_numkind(key)) {
                /* Garbage warns nothing here (pass 2 croaks precisely);
                   magic still pre-coerces so deaths stay pre-retain. */
                case 'i': if (SvGMAGICAL(val) || SvAMAGIC(val) || looks_like_number(val)) SvIV(val); break;
                case 'u': SvUV(val); break;
                case 'n': SvNV(val); break;
                case 'b': SvTRUE(val); break;
            }
            if (strcmp(key, "headers") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV)
                check_headers_opt("connect", (HV*)SvRV(val));
            if (strcmp(key, "url") == 0 || strcmp(key, "protocol") == 0)
                check_str_opt("connect", key, val);
        }
    }

    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        /* Undef means absent (conditional passthrough): skip coercion so no
           "uninitialized" warning fires and the defaults stand (in
           particular ssl_verify stays on: undef must verify, like omitted,
           not silently disable verification). */
        if (strcmp(key, "url") == 0) {
            if (SvOK(val)) url = SvPV_nolen(val);
        } else if (strcmp(key, "protocol") == 0) {
            if (SvOK(val)) protocol = SvPV_nolen(val);
        } else if (strcmp(key, "ssl_verify") == 0) {
            if (SvOK(val)) ssl_verify = SvTRUE(val);
        } else if (strcmp(key, "max_message_size") == 0) {
            if (SvOK(val)) max_message_size = (size_t)SvUV(val);
        } else if (strcmp(key, "connect_timeout") == 0) {
            if (SvOK(val)) connect_timeout = SvNV(val);
        } else if (strcmp(key, "headers") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV) {
            headers_hv = val;
        } else if (strcmp(key, "on_connect") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_connect, val);
        } else if (strcmp(key, "on_message") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_message, val);
        } else if (strcmp(key, "on_close") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_close, val);
        } else if (strcmp(key, "on_error") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_error, val);
        } else if (strcmp(key, "on_pong") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_pong, val);
        } else if (strcmp(key, "on_drain") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_drain, val);
        }
    }

    if (url == NULL) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("url parameter is required");
    }

    Newx(url_copy, strlen(url) + 1, char);
    strcpy(url_copy, url);

    if (strncasecmp(url_copy, "wss://", 6) == 0) {
        use_ssl = LCCSCF_USE_SSL;
        if (!ssl_verify) {
            use_ssl |= LCCSCF_ALLOW_SELFSIGNED
                     | LCCSCF_SKIP_SERVER_CERT_HOSTNAME_CHECK
                     | LCCSCF_ALLOW_INSECURE;
        }
        port = 443;
        host = url_copy + 6;
    } else if (strncasecmp(url_copy, "ws://", 5) == 0) {
        host = url_copy + 5;
    } else {
        /* Echo the scheme, not the URL: the URL may carry userinfo. */
        const char *colon = strchr(url_copy, ':');
        if (colon && colon - url_copy >= 1 && colon - url_copy <= 32) {
            char scheme[33];
            size_t slen = (size_t)(colon - url_copy);
            memcpy(scheme, url_copy, slen);
            scheme[slen] = '\0';
            Safefree(url_copy);
            free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
            croak("URL must start with ws:// or wss:// (got scheme '%s')", scheme);
        }
        Safefree(url_copy);
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("URL must start with ws:// or wss://");
    }

    path_start = strpbrk(host, "/?");
    if (path_start) {
        size_t pathlen = strlen(path_start);
        Newx(path, pathlen + 2, char);
        path[0] = '/'; /* ws://host?query has none */
        memcpy(path + (*path_start == '?'), path_start, pathlen + 1);
        *path_start = '\0';  /* Terminate host */
    } else {
        Newx(path, 2, char);
        strcpy(path, "/");
    }

    /* Reject userinfo (ws://user:pass@host/): lws has no URL-auth path, so
       passing it through would silently drop credentials, and the port
       parse below would misdiagnose them while echoing the password. */
    if (strchr(host, '@')) {
        Safefree(url_copy); Safefree(path);
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("connect: userinfo in URL is not supported");
    }

    /* Find port in host (handle IPv6 bracket notation) */
    if (host[0] == '[') {
        p = strchr(host, ']');
        if (!p) {
            Safefree(url_copy); Safefree(path);
            free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
            croak("connect: unclosed '[' in url");
        }
        {
            size_t iplen = p - host - 1;
            int hport = 0;
            host++;    /* skip '[' */
            if (*(p + 1) == ':') {
                hport = parse_port_strict(p + 2, 1);
                if (hport < 0) {
                    char badport[65];
                    size_t plen = strlen(p + 2);
                    if (plen > 64) plen = 64;
                    memcpy(badport, p + 2, plen);
                    badport[plen] = '\0';
                    Safefree(url_copy); Safefree(path);
                    free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
                    croak("connect: invalid port '%s' in url (expected 1-65535)", badport);
                }
                port = hport;
            } else if (*(p + 1) != '\0') {
                /* A trailer like "[::1]junk:8080" used to be silently
                   dropped, connecting to the default port instead. */
                char badtrail[65];
                size_t tlen = strlen(p + 1);
                if (tlen > 64) tlen = 64;
                memcpy(badtrail, p + 1, tlen);
                badtrail[tlen] = '\0';
                Safefree(url_copy); Safefree(path);
                free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
                croak("connect: unexpected '%s' after IPv6 address in url", badtrail);
            }
            *p = '\0'; /* terminate IPv6 address */
            Newx(host_header, iplen + 10, char); /* [addr]:port\0 */
            if (hport && hport != (use_ssl ? 443 : 80))
                snprintf(host_header, iplen + 10, "[%s]:%d", host, hport);
            else
                snprintf(host_header, iplen + 10, "[%s]", host);
        }
    } else {
        p = strchr(host, ':');
        if (p) {
            *p = '\0';
            port = parse_port_strict(p + 1, 1);
            if (port < 0) {
                char badport[65];
                size_t plen = strlen(p + 1);
                if (plen > 64) plen = 64;
                memcpy(badport, p + 1, plen);
                badport[plen] = '\0';
                Safefree(url_copy); Safefree(path);
                free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
                croak("connect: invalid port '%s' in url (expected 1-65535)", badport);
            }
        }
    }
    if (*host == '\0') {
        Safefree(url_copy); Safefree(path); Safefree(host_header);
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("connect: no host in url");
    }

    Newxz(RETVAL, 1, ev_ws_conn_t);
    RETVAL->magic = EV_WS_CONN_MAGIC;
    RETVAL->refcnt = 2; /* wsi ref + sentinel (protects against sync WSI_DESTROY) */
    RETVAL->on_connect = on_connect;
    RETVAL->on_message = on_message;
    RETVAL->on_close = on_close;
    RETVAL->on_error = on_error;
    RETVAL->on_pong = on_pong;
    RETVAL->on_drain = on_drain;
    RETVAL->max_message_size = max_message_size;
    RETVAL->loop = self->loop;
    RETVAL->initiating = 1;
    Newx(RETVAL->url, strlen(url) + 1, char);
    strcpy(RETVAL->url, url);

    link_conn(self, RETVAL);

    memset(&ccinfo, 0, sizeof(ccinfo));
    ccinfo.context = self->lws_ctx;
    ccinfo.address = host;
    ccinfo.port = port;
    ccinfo.path = path;
    ccinfo.host = host_header ? host_header : host;
    ccinfo.origin = host_header ? host_header : host;
    ccinfo.protocol = protocol;
#ifdef LWS_HAS_EXTENSIONS
    ccinfo.client_exts = extensions;
#endif
    ccinfo.ssl_connection = use_ssl;
    ccinfo.userdata = RETVAL;

    if (headers_hv) {
        RETVAL->custom_headers = (HV*)SvREFCNT_inc(SvRV(headers_hv));
    }

    /* A synchronous failure can emit CLIENT_CONNECTION_ERROR, running user
       code that may destroy this context; guard like the service calls. */
    ctx_ref(self);
    self->service_depth++;
    RETVAL->wsi = lws_client_connect_via_info(&ccinfo);
    self->service_depth--;
    maybe_destroy_lws_ctx(self);
    ctx_unref(self);

    Safefree(path);
    Safefree(host_header);
    Safefree(url_copy);

    if (RETVAL->wsi == NULL) {
        unlink_conn(RETVAL);
        if (RETVAL->perl_self == NULL) {
            free_conn_resources(RETVAL);
            RETVAL->magic = EV_WS_CONN_FREED;
            Safefree(RETVAL);
        } else {
            conn_unref(RETVAL); /* drop sentinel; Perl DESTROY will handle final cleanup */
        }
        croak("Failed to initiate WebSocket connection");
    }
    RETVAL->initiating = 0;
    conn_unref(RETVAL); /* drop sentinel */

    if (connect_timeout > 0) {
        ev_now_update(self->loop); /* or busy time before the call would count */
        ev_timer_init(&RETVAL->connect_timer, connect_timeout_cb, connect_timeout, 0.);
        RETVAL->connect_timer.data = (void*)RETVAL;
        ev_timer_start(self->loop, &RETVAL->connect_timer);
        RETVAL->connect_timer_active = 1;
    }
}
OUTPUT:
    RETVAL

int
listen(EV::Websockets::Context self, ...);
PREINIT:
    struct lws_context_creation_info info;
    int port = 0;
    const char *badport = NULL;
    const char *name = "server";
    const char *ssl_cert = NULL;
    const char *ssl_key = NULL;
    const char *ssl_ca = NULL;
    SV* on_connect = NULL;
    SV* on_message = NULL;
    SV* on_close = NULL;
    SV* on_error = NULL;
    SV* on_pong = NULL;
    SV* on_drain = NULL;
    SV* on_handshake = NULL;
    SV* headers_hv = NULL;
    size_t max_message_size = 0;
    const char *protocol_name = NULL;
    const char *undef_opt = NULL;
    ev_ws_server_t *srv;
    struct lws_vhost *vh;
    int i;
CODE:
{
    if (self->magic != EV_WS_CTX_MAGIC) {
        croak("Context has been destroyed");
    }

    /* Options are key => value pairs. A dangling key used to be silently
       ignored, hiding typos and truncated argument lists. Checked before any
       callback SV is retained, so croaking here leaks nothing. */
    if (((items - 1) % 2) != 0) {
        SV* dangling = ST(items - 1);
        croak("odd number of options: key '%s' has no value",
              SvOK(dangling) ? SvPV_nolen(dangling) : "undef");
    }

    /* Two passes: warnings and stringification first, retains second. A
       dying $SIG{__WARN__} handler or a value that dies on stringify would
       otherwise strand callbacks retained from earlier options. */
    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        ev_ws_check_opt("listen", key, val, ev_ws_listen_opts);
        if (SvOK(val) && ev_ws_opt_known(key, ev_ws_listen_opts)) {
            if (ev_ws_opt_reftype(key) == 0)
                SvPV_nolen(val);
            check_num_opt("listen", key, val);
            if (strncmp(key, "ssl_", 4) == 0 && SvROK(val) && !SvAMAGIC(val))
                croak("listen: %s must be a string, not a reference", key);
            switch (ev_ws_opt_numkind(key)) {
                /* Garbage warns nothing here (pass 2 croaks precisely);
                   magic still pre-coerces so deaths stay pre-retain. */
                case 'i': if (SvGMAGICAL(val) || SvAMAGIC(val) || looks_like_number(val)) SvIV(val); break;
                case 'u': SvUV(val); break;
                case 'n': SvNV(val); break;
                case 'b': SvTRUE(val); break;
            }
            if (strcmp(key, "headers") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV)
                check_headers_opt("listen", (HV*)SvRV(val));
            if (strcmp(key, "protocol") == 0 || strcmp(key, "name") == 0)
                check_str_opt("listen", key, val);
        }
    }

    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        if (strcmp(key, "port") == 0) {
            /* Undef means absent; anything else must be a strict decimal
               port ("abc" stringified to 0 and bound an ephemeral port). */
            if (SvOK(val)) {
                const char *pstr = SvPV_nolen(val);
                int p = parse_port_strict(pstr, 0);
                if (p < 0) badport = pstr;
                else { port = p; badport = NULL; }
            }
        } else if (strcmp(key, "name") == 0) {
            if (!SvOK(val)) { if (!undef_opt) undef_opt = "name"; }
            else name = SvPV_nolen(val);
        } else if (strcmp(key, "protocol") == 0) {
            if (!SvOK(val)) { if (!undef_opt) undef_opt = "protocol"; }
            else protocol_name = SvPV_nolen(val);
        } else if (strcmp(key, "ssl_cert") == 0) {
            if (SvOK(val)) ssl_cert = SvPV_nolen(val);
        } else if (strcmp(key, "ssl_key") == 0) {
            if (SvOK(val)) ssl_key = SvPV_nolen(val);
        } else if (strcmp(key, "ssl_ca") == 0) {
            if (SvOK(val)) ssl_ca = SvPV_nolen(val);
        } else if (strcmp(key, "max_message_size") == 0) {
            if (SvOK(val)) max_message_size = (size_t)SvUV(val);
        } else if (strcmp(key, "headers") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVHV) {
            headers_hv = val;
        } else if (strcmp(key, "on_connect") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_connect, val);
        } else if (strcmp(key, "on_message") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_message, val);
        } else if (strcmp(key, "on_close") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_close, val);
        } else if (strcmp(key, "on_error") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_error, val);
        } else if (strcmp(key, "on_pong") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_pong, val);
        } else if (strcmp(key, "on_drain") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_drain, val);
        } else if (strcmp(key, "on_handshake") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_handshake, val);
        }
    }

    /* An undef string option used to stringify to "" (with an "uninitialized
       value" warning), e.g. name => undef silently created a vhost named "". */
    if (undef_opt) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, on_handshake);
        croak("listen: option '%s' must be a defined string", undef_opt);
    }

    /* lws truncates the port to 16 bits, so 70000 used to silently bind 4464.
       0 asks the OS for an ephemeral port. */
    if (badport) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, on_handshake);
        croak("listen: invalid port '%s' (expected 0-65535)", badport);
    }

    if (strcmp(name, "default") == 0) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, on_handshake);
        croak("listen: vhost name 'default' is reserved");
    }

    /* TLS needs both halves. Accepting just one used to silently create a
       PLAINTEXT listener, serving cleartext on a port the caller believes is
       encrypted -- fail loudly instead. */
    if ((ssl_cert && *ssl_cert) != (ssl_key && *ssl_key)) {
        int have_cert = ssl_cert && *ssl_cert;
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, on_handshake);
        croak("listen: ssl_cert and ssl_key must both be set for TLS (only %s was given)",
              have_cert ? "ssl_cert" : "ssl_key");
    }

    /* Name unreadable files now: vhost creation would fail with only the
       port in the message, hiding which path broke TLS. */
    {
        const char *paths[3] = { ssl_cert, ssl_key, ssl_ca };
        const char *names[3] = { "ssl_cert", "ssl_key", "ssl_ca" };
        int pi;
        for (pi = 0; pi < 3; pi++) {
            if (paths[pi] && *paths[pi] && access(paths[pi], R_OK) != 0) {
                free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, on_handshake);
                croak("listen: %s '%s' is not readable", names[pi], paths[pi]);
            }
        }
    }

    Newxz(srv, 1, ev_ws_server_t);
    srv->magic = EV_WS_SRV_MAGIC;
    srv->on_connect = on_connect;
    srv->on_message = on_message;
    srv->on_close = on_close;
    srv->on_error = on_error;
    srv->on_pong = on_pong;
    srv->on_drain = on_drain;
    srv->on_handshake = on_handshake;
    srv->max_message_size = max_message_size;
    if (headers_hv)
        srv->response_headers = (HV*)SvREFCNT_inc(SvRV(headers_hv));

    if (protocol_name) {
        STRLEN pnlen = strlen(protocol_name);
        Newx(srv->protocol_name, pnlen + 1, char);
        memcpy(srv->protocol_name, protocol_name, pnlen + 1);
        srv->vhost_protocols[0] = protocols[0];
        srv->vhost_protocols[0].name = srv->protocol_name;
        srv->vhost_protocols[1] = protocols[1];
    }

    memset(&info, 0, sizeof(info));
    info.port = port;
    info.protocols = srv->protocol_name ? srv->vhost_protocols : protocols;
    info.vhost_name = name;
    info.user = srv;
    info.options = 0;

    if (ssl_cert && *ssl_cert && ssl_key && *ssl_key) {
        srv->tls = 1;
        info.ssl_cert_filepath = ssl_cert;
        info.ssl_private_key_filepath = ssl_key;
        if (ssl_ca && *ssl_ca)
            info.ssl_ca_filepath = ssl_ca;
        info.options |= LWS_SERVER_OPTION_DO_SSL_GLOBAL_INIT;
        ensure_ssl_keepalive(); /* pin global init so vhost/context teardown won't OPENSSL_cleanup */
    }

    vh = lws_create_vhost(self->lws_ctx, &info);
    if (vh == NULL) {
        /* lws clobbers errno on some failure paths, so disambiguate directly. */
        const char* why = "";
        if (port > 0 && port < 1024 && geteuid() != 0)
            why = ": permission denied (ports < 1024 usually require root)";
        else if (port_held_on_family(AF_INET, port) ||
                 port_held_on_family(AF_INET6, port))
            why = ": address already in use";
        else if (info.ssl_cert_filepath)
            why = ": check ssl_cert, ssl_key and ssl_ca";
        free_server_svs(srv);
        if (srv->protocol_name) Safefree(srv->protocol_name);
        Safefree(srv);
        croak("Failed to create vhost for listening on port %d%s", port, why);
    }

    RETVAL = lws_get_vhost_listen_port(vh);
    if (RETVAL <= 0) {
        /* Vhost created but port bind failed. Release the SV refs now, but
           leave protocol_name alive — the live vhost still points at it via
           vhost_protocols[0].name, so freeing it here would dangle. Do NOT
           Safefree(srv): the vhost retains the pointer. PROTOCOL_DESTROY frees
           protocol_name and srv at context teardown; the SRV_FREED sentinel
           tells it to skip the (already-released) SV refs. */
        free_server_svs(srv);
        srv->magic = EV_WS_SRV_FREED;
        croak("listen: failed to bind port %d", port);
    }
    DEBUG_LOG("Server listening on port %d", RETVAL);
}
OUTPUT:
    RETVAL

EV::Websockets::Connection
adopt(EV::Websockets::Context self, ...);
PREINIT:
    int fd = -1;
    SV* fh_sv = NULL;
    SV* initial_data_sv = NULL;
    SV* on_connect = NULL;
    SV* on_message = NULL;
    SV* on_close = NULL;
    SV* on_error = NULL;
    SV* on_pong = NULL;
    SV* on_drain = NULL;
    size_t max_message_size = 0;
    int i;
CODE:
{
    if (self->magic != EV_WS_CTX_MAGIC) {
        croak("Context has been destroyed");
    }

    /* Options are key => value pairs. A dangling key used to be silently
       ignored, hiding typos and truncated argument lists. Checked before any
       callback SV is retained, so croaking here leaks nothing. */
    if (((items - 1) % 2) != 0) {
        SV* dangling = ST(items - 1);
        croak("odd number of options: key '%s' has no value",
              SvOK(dangling) ? SvPV_nolen(dangling) : "undef");
    }

    /* Two passes: warnings and stringification first, retains second. A
       dying $SIG{__WARN__} handler or a value that dies on stringify would
       otherwise strand callbacks retained from earlier options. */
    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        ev_ws_check_opt("adopt", key, val, ev_ws_adopt_opts);
        if (SvOK(val) && ev_ws_opt_known(key, ev_ws_adopt_opts)) {
            if (ev_ws_opt_reftype(key) == 0)
                SvPV_nolen(val);
            check_num_opt("adopt", key, val);
            switch (ev_ws_opt_numkind(key)) {
                /* Garbage warns nothing here (pass 2 croaks precisely);
                   magic still pre-coerces so deaths stay pre-retain. */
                case 'i': if (SvGMAGICAL(val) || SvAMAGIC(val) || looks_like_number(val)) SvIV(val); break;
                case 'u': SvUV(val); break;
                case 'n': SvNV(val); break;
                case 'b': SvTRUE(val); break;
            }
        }
    }

    for (i = 1; i < items; i += 2) {
        if (i + 1 >= items) break;
        const char* key = SvOK(ST(i)) ? SvPV_nolen(ST(i)) : "undef";
        SV* val = ST(i + 1);

        if (strcmp(key, "fh") == 0) {
            fh_sv = val;
        } else if (strcmp(key, "initial_data") == 0) {
            initial_data_sv = val;
        } else if (strcmp(key, "max_message_size") == 0) {
            if (SvOK(val)) max_message_size = (size_t)SvUV(val);
        } else if (strcmp(key, "on_connect") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_connect, val);
        } else if (strcmp(key, "on_message") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_message, val);
        } else if (strcmp(key, "on_close") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_close, val);
        } else if (strcmp(key, "on_error") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_error, val);
        } else if (strcmp(key, "on_pong") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_pong, val);
        } else if (strcmp(key, "on_drain") == 0 && SvROK(val) && SvTYPE(SvRV(val)) == SVt_PVCV) {
            set_cb(&on_drain, val);
        }
    }

    if (fh_sv == NULL) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("fh parameter is required");
    }

    IO* io = handle_io(fh_sv);
    PerlIO *ifp = io ? IoIFP(io) : NULL;
    if (!ifp || (fd = PerlIO_fileno(ifp)) < 0) {
        free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
        croak("Invalid filehandle");
    }

    {   /* A second adopt of the same fd "succeeds", starves one connection
           and hangs context destroy inside lws. Fail fast instead, before the
           peer checks: the peer may be gone while we still hold the fd. */
        char fdkey[32];
        int fdklen = snprintf(fdkey, 32, "%d", fd);
        if (adopted_fds && hv_exists(adopted_fds, fdkey, fdklen)) {
            free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
            croak("adopt: file handle is already adopted");
        }
    }

    {   /* lws happily adopts a pipe (or any fd it can poll) and then takes it
           over -- adopting STDOUT, for instance, breaks the process's stdout.
           getsockname() fails with ENOTSOCK for non-sockets, so use it to fail
           fast on misuse. */
        struct sockaddr_storage ss;
        socklen_t sslen = (socklen_t)sizeof(ss);
        if (getsockname(fd, (struct sockaddr*)&ss, &sslen) != 0) {
            free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
            croak("adopt: file handle is not a socket");
        }
        /* A listening socket passes getsockname, but adopting it would steal
           the listener without ever producing events. getpeername() fails for
           anything without a peer, which is exactly the connected sockets we
           accept. */
        sslen = (socklen_t)sizeof(ss);
        if (getpeername(fd, (struct sockaddr*)&ss, &sslen) != 0) {
            free_cb_svs(on_connect, on_message, on_close, on_error, on_pong, on_drain, NULL);
            croak("adopt: file handle is not a connected socket");
        }
    }

    Newxz(RETVAL, 1, ev_ws_conn_t);
    RETVAL->magic = EV_WS_CONN_MAGIC;
    RETVAL->refcnt = 2; /* wsi ref + sentinel (protects against sync WSI_DESTROY) */
    RETVAL->on_connect = on_connect;
    RETVAL->on_message = on_message;
    RETVAL->on_close = on_close;
    RETVAL->on_error = on_error;
    RETVAL->on_pong = on_pong;
    RETVAL->on_drain = on_drain;
    RETVAL->max_message_size = max_message_size;
    RETVAL->loop = self->loop;
    RETVAL->initiating = 1;
    /* Hold a reference to the underlying glob/IO to prevent Perl
     * from closing the fd while lws owns it.  For blessed glob refs
     * (IO::Socket etc.) we ref the glob itself so framework DESTROY
     * methods see it as still alive. */
    RETVAL->adopted_fh = SvROK(fh_sv) ? newRV_inc(SvRV(fh_sv))
                                       : SvREFCNT_inc(fh_sv);
    RETVAL->adopted_fd = fd;

    int ctx_alive;
    link_conn(self, RETVAL);

    {
        const char *vname = "server";
        struct lws_vhost *vh = lws_get_vhost_by_name(self->lws_ctx, vname);
        ev_ws_server_t *srv = vh ? (ev_ws_server_t *)lws_get_vhost_user(vh) : NULL;
        if (srv && srv->tls) {
            /* A TLS listener's vhost would expect TLS on the adopted socket */
            vname = "ev-websockets-adopt";
            vh = lws_get_vhost_by_name(self->lws_ctx, vname);
        }
        if (!vh) {
            /* Auto-create a server vhost for adoption (no listener needed) */
            struct lws_context_creation_info vinfo;
            memset(&vinfo, 0, sizeof(vinfo));
            vinfo.port = CONTEXT_PORT_NO_LISTEN_SERVER;
            vinfo.protocols = protocols;
            vinfo.vhost_name = vname;
            vh = lws_create_vhost(self->lws_ctx, &vinfo);
        }
        if (!vh) {
            unlink_conn(RETVAL);
            free_conn_resources(RETVAL);
            RETVAL->magic = EV_WS_CONN_FREED;
            Safefree(RETVAL);
            croak("Failed to create vhost for adoption");
        }
        pending_adoption = RETVAL;
        /* Sync handshake callbacks below run user code that may destroy
           this context; hold a ref and a depth slot so our teardown of
           the lws context waits until this call returns. The alive flag
           tells us afterwards: a destroy leaves RETVAL->wsi NULL (detach
           cleared it), so skipping the assignment falls into the failure
           path below, which drops our sentinel ref and croaks. */
        struct lws *wsi;
        int alive = 1;
        int* prev_flag = self->alive_flag;
        ctx_ref(self);
        self->alive_flag = &alive;
        self->service_depth++;
        if (initial_data_sv && SvOK(initial_data_sv)) {
            STRLEN rdlen;
            const char *rdbuf = SvPV(initial_data_sv, rdlen);
            wsi = lws_adopt_socket_vhost_readbuf(vh,
                (lws_sockfd_type)fd, rdbuf, rdlen);
        } else {
            wsi = lws_adopt_socket_vhost(vh, (lws_sockfd_type)fd);
        }
        pending_adoption = NULL;
        self->service_depth--;
        if (alive) {
            self->alive_flag = prev_flag;
            /* lws 5.1 can refuse a socket yet hold it until the peer hangs up */
            if (!wsi && RETVAL->wsi)
                lws_set_wsi_user(RETVAL->wsi, NULL);
            RETVAL->wsi = wsi;
        } else if (prev_flag) {
            *prev_flag = 0;
        }
        maybe_destroy_lws_ctx(self);
        ctx_unref(self);
        ctx_alive = alive; /* if not, self may be gone */
    }

    if (RETVAL->wsi == NULL && !RETVAL->closed) {
        /* lws can refuse the socket, closing it, without any callback */
        if (RETVAL->adopted_fh && fcntl(fd, F_GETFD) < 0)
            close_adopted_handle(RETVAL->adopted_fh, fd);
        unlink_conn(RETVAL);
        if (RETVAL->perl_self == NULL) {
            free_conn_resources(RETVAL);
            RETVAL->magic = EV_WS_CONN_FREED;
            Safefree(RETVAL);
        } else {
            conn_unref(RETVAL);
        }
        croak("Failed to adopt socket");
    }
    if (RETVAL->wsi)
        register_adoption(RETVAL, RETVAL->wsi);

    /* Kick lws to process the adopted socket's readbuf (needed for lws 4.5+).
     * Use the same non-blocking forced-service call as do_lws_service: the
     * readbuf is pending work, so lws_service_tsi(ctx, -1, 0) drains it without
     * blocking. A plain lws_service(ctx, 0) would block the EV loop here when a
     * socket is adopted with no immediately-pending data.
     * The sentinel and a ctx ref guard it: the service call may synchronously
     * fire error/destroy callbacks that would free RETVAL or ctx. */
    if (ctx_alive) {
        int alive = 1;
        int* prev_flag = self->alive_flag;
        ctx_ref(self);
        self->alive_flag = &alive;
        self->service_depth++;
        lws_service_tsi(self->lws_ctx, -1, 0);
        self->service_depth--;
        if (alive)
            flush_recv_messages(self); /* deliver any reassembled message */
        if (alive) {
            self->alive_flag = prev_flag;
            schedule_timeout(self);
        } else if (prev_flag) {
            /* Context destroyed during inner lws_service.
               Propagate destruction up the alive_flag chain. */
            *prev_flag = 0;
        }
        maybe_destroy_lws_ctx(self);
        ctx_unref(self);
    }
    RETVAL->initiating = 0;
    if (RETVAL->wsi == NULL) {
        if (!RETVAL->closed) {
            conn_unref(RETVAL);
            croak("Failed to adopt socket");
        }
        /* Came up and closed already, as its callbacks have told: hand it
           back closed. The mortal keeps it past the sentinel. */
        sv_2mortal(get_conn_sv(RETVAL));
    }
    conn_unref(RETVAL); /* drop sentinel */
}
OUTPUT:
    RETVAL

void
connections(EV::Websockets::Context self);
PPCODE:
{
    ev_ws_conn_t* conn;
    if (self->magic != EV_WS_CTX_MAGIC) XSRETURN_EMPTY;
    for (conn = self->connections; conn != NULL; conn = conn->next) {
        /* "connected" stays set during the "closing" drain (close() never
           clears it), and is cleared together with wsi on teardown — so this
           single predicate covers both the "connected" and "closing" states. */
        if (conn->magic == EV_WS_CONN_MAGIC && conn->connected) {
            XPUSHs(sv_2mortal(get_conn_sv(conn)));
        }
    }
}

MODULE = EV::Websockets  PACKAGE = EV::Websockets::Connection

void
DESTROY(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC) return;

    DEBUG_LOG("Perl object DESTROY: self=%p wsi=%p", self, self->wsi);

    sv_setiv(SvRV(ST(0)), 0);
    self->perl_self = NULL;

    conn_unref(self); /* drop Perl ref */
}

void
send(EV::Websockets::Connection self, SV* data);
CODE:
{
    STRLEN len;
    const char* buf;

    CHECK_CONN_OPEN("send", self);
    CHECK_NOT_FRAGMENTING(self);
    CHECK_SEND_DATA("send", data);

    buf = SvPV(data, len);
    queue_send(self, buf, len, LWS_WRITE_TEXT);
}

void
send_binary(EV::Websockets::Connection self, SV* data);
CODE:
{
    STRLEN len;
    const char* buf;

    CHECK_CONN_OPEN("send_binary", self);
    CHECK_NOT_FRAGMENTING(self);
    CHECK_SEND_DATA("send_binary", data);

    buf = SvPV(data, len);
    queue_send(self, buf, len, LWS_WRITE_BINARY);
}

void
send_ping(EV::Websockets::Connection self, SV* data = NULL);
CODE:
{
    STRLEN len = 0;
    const char* buf = NULL;
    
    CHECK_CONN_OPEN("send_ping", self);

    if (data && SvOK(data)) {
        CHECK_SEND_DATA("send_ping", data);
        buf = SvPV(data, len);
        if (len > 125) len = 125; /* PING payload limit */
    }
    
    queue_send(self, buf, len, LWS_WRITE_PING);
}

SV*
get_protocol(EV::Websockets::Connection self);
CODE:
{
    SV* val = NULL;
    if (self->magic == EV_WS_CONN_MAGIC && self->wsi)
        val = hdr_to_sv(self->wsi, WSI_TOKEN_PROTOCOL);
    if (val && !self->url) {
        /* On a server the header is the client's offer, not the choice */
        const struct lws_protocols *chosen = lws_get_protocol(self->wsi);
        if (chosen && chosen->name)
            sv_setpv(val, chosen->name);
    }
    RETVAL = val ? val : newSV(0);
}
OUTPUT:
    RETVAL

SV*
peer_address(EV::Websockets::Connection self);
CODE:
{
    char buf[128];
    buf[0] = '\0';
    RETVAL = newSV(0);
    if (self->magic == EV_WS_CONN_MAGIC && self->wsi) {
        lws_get_peer_simple(self->wsi, buf, sizeof(buf));
        if (buf[0])
            sv_setpv(RETVAL, buf);
    }
}
OUTPUT:
    RETVAL

void
send_pong(EV::Websockets::Connection self, SV* data = NULL);
CODE:
{
    STRLEN len = 0;
    const char* buf = NULL;

    CHECK_CONN_OPEN("send_pong", self);

    if (data && SvOK(data)) {
        CHECK_SEND_DATA("send_pong", data);
        buf = SvPV(data, len);
        if (len > 125) len = 125;
    }

    queue_send(self, buf, len, LWS_WRITE_PONG);
}

void
pause_recv(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC || !self->wsi)
        return;
    if (self->paused || self->closing)
        return;
    self->paused = 1;
    if (self->connected)
        hold_recv(self);
}

void
resume_recv(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC || !self->wsi)
        return;
    if (!self->paused)
        return;
    self->paused = 0;
    if (self->connected) {
        lws_set_timer_usecs(self->wsi, LWS_SET_TIMER_USEC_CANCEL);
        lws_validity_confirmed(self->wsi);
        lws_rx_flow_control(self->wsi, 1);
    }
}

void
close(EV::Websockets::Connection self, int code = 1000, SV* reason = NULL);
CODE:
{
    const char* rstr = NULL;
    /* RFC 6455 7.4: only these may be sent on the wire. 1004/1005/1006/1015 are
       reserved and MUST NOT be sent, and anything outside the ranges is invalid
       -- previously any int was passed straight through, so close(1005) went out
       verbatim and close(70000) silently wrapped to 4464. */
    if (!((code >= 1000 && code <= 1003) ||
          (code >= 1007 && code <= 1014) ||
          (code >= 3000 && code <= 4999))) {
        croak("close: invalid close code %d "
              "(RFC 6455 allows 1000-1003, 1007-1014, 3000-4999)", code);
    }
    if (reason && SvOK(reason)) {
        CHECK_SEND_DATA("close", reason);
        rstr = SvPV_nolen(reason);
    }

    if (self->magic != EV_WS_CONN_MAGIC) {
        return;
    }
    if (!self->wsi || !self->connected || self->closing) {
        return;
    }

    DEBUG_LOG("Closing connection: code=%d reason=%s", code, rstr ? rstr : "none");
    if (self->in_fragmented_send) {
        queue_send(self, NULL, 0, LWS_WRITE_CONTINUATION);
        self->in_fragmented_send = 0;
    }
    self->closing = 1;
    /* lws cuts the reason at 123 bytes raw, possibly mid-char; back up to a
       UTF-8 boundary (RFC 6455 7.1.6: reason must be valid UTF-8). */
    STRLEN rlen = rstr ? strlen(rstr) : 0;
    if (rlen > 123) {
        rlen = 123;
        while (rlen > 0 && (((unsigned char)rstr[rlen] & 0xC0) == 0x80))
            rlen--;
    }
    lws_close_reason(self->wsi, (enum lws_close_status)code,
                     rstr ? (unsigned char*)rstr : NULL, rlen);
    lws_callback_on_writable(self->wsi);
}

void
abort(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC || !self->wsi || self->aborted)
        return;
    self->aborted = 1;
    self->closing = 1;
    self->recv_len = 0;
    self->recv_complete = 0;
    stop_connect_timer(self);
    /* Not LWS_TO_KILL_SYNC: we may be inside a callback of this very wsi */
    lws_wsi_close(self->wsi, LWS_TO_KILL_ASYNC);
    if (self->ctx)
        arm_timer(self->ctx, 0.);
}

int
is_connected(EV::Websockets::Connection self);
CODE:
{
    /* False once closing starts: send() already croaks there, so reporting
       connected would invite exactly the race the eval guidance warns about. */
    RETVAL = (self->magic == EV_WS_CONN_MAGIC && self->wsi != NULL && self->connected && !self->closing) ? 1 : 0;
}
OUTPUT:
    RETVAL

int
is_connecting(EV::Websockets::Connection self);
CODE:
{
    RETVAL = (self->magic == EV_WS_CONN_MAGIC && self->wsi != NULL && !self->connected && !self->closing) ? 1 : 0;
}
OUTPUT:
    RETVAL

const char*
state(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC) RETVAL = "destroyed";
    else if (!self->wsi) RETVAL = "closed";
    else if (self->closing) RETVAL = "closing";
    else if (self->connected) RETVAL = "connected";
    else RETVAL = "connecting";
}
OUTPUT:
    RETVAL

UV
send_queue_size(EV::Websockets::Connection self);
CODE:
{
    RETVAL = (self->magic == EV_WS_CONN_MAGIC) ? (UV)self->send_queue_bytes : 0;
}
OUTPUT:
    RETVAL

void
send_fragment(EV::Websockets::Connection self, SV* data, int is_binary = 0, int is_final = 1);
CODE:
{
    STRLEN len;
    const char* buf;
    enum lws_write_protocol mode;

    CHECK_CONN_OPEN("send_fragment", self);
    CHECK_SEND_DATA("send_fragment", data);

    buf = SvPV(data, len);

    if (!self->in_fragmented_send) {
        mode = is_binary ? LWS_WRITE_BINARY : LWS_WRITE_TEXT;
        if (!is_final) {
            mode |= LWS_WRITE_NO_FIN;
            self->in_fragmented_send = 1;
        }
    } else {
        mode = LWS_WRITE_CONTINUATION;
        if (!is_final) {
            mode |= LWS_WRITE_NO_FIN;
        } else {
            self->in_fragmented_send = 0;
        }
    }

    queue_send(self, buf, len, mode);
}

SV*
stash(EV::Websockets::Connection self);
CODE:
{
    if (self->magic != EV_WS_CONN_MAGIC)
        croak("Connection has been destroyed");
    if (!self->stash)
        self->stash = newHV();
    RETVAL = newRV_inc((SV*)self->stash);
}
OUTPUT:
    RETVAL
