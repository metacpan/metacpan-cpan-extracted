#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <errno.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifdef __GNU__
#include <sys/socket.h>
#endif

/* Agent Note: every method here works on the same hash keys as the pure-Perl
 * code in Atomic::Pipe, and calls back into it for anything off the hot path
 * (fill_buffer, throw_invalid, _assemble for parts that break a message, and
 * the saved _pp_* methods for debug reads and for reporting lost messages,
 * which they do from the same state). ABI_VERSION in
 * Atomic::Pipe::XS covers that contract. */

#define PSIZE          16
#define SIZE_UTF8_FLAG 0x40000000U
#define SIZE_CONT_FLAG 0x20000000U
#define SIZE_MASK      0x1FFFFFFFU
#define STACK_FRAME    8192

/* Mixed data mode frames, as in Atomic::Pipe. */
#define FRAME_START   '\x0E'
#define FRAME_MESSAGE '\x10'
#define FRAME_BURST   '\x11'
#define MAX_BURST     0xFFFF
#define FRAME_CHECK   0xA55A3CC3U
#define BURST_HEAD    8     /* FRAME_START, type, length, check */
#define MESSAGE_HEAD  22    /* FRAME_START, type, header, check */

/* Outcome of taking one message part off the input buffer. */
#define PART_NEED_DATA (-1)
#define PART_PARTIAL   0
#define PART_COMPLETE  1

/* {{{ Hash and call helpers */

static SV *fetch(pTHX_ HV *hv, const char *key) {
    SV **svp = hv_fetch(hv, key, strlen(key), 0);
    return (svp && SvOK(*svp)) ? *svp : NULL;
}

static SV *fetch_lv(pTHX_ HV *hv, const char *key) {
    return *hv_fetch(hv, key, strlen(key), 1);
}

static bool truthy(pTHX_ HV *hv, const char *key) {
    SV *sv = fetch(aTHX_ hv, key);
    return sv && SvTRUE(sv);
}

static IV fetch_iv(pTHX_ HV *hv, const char *key) {
    SV *sv = fetch(aTHX_ hv, key);
    return sv ? SvIV(sv) : 0;
}

static void store_iv(pTHX_ HV *hv, const char *key, IV val) {
    sv_setiv(fetch_lv(aTHX_ hv, key), val);
}

/* The hash a slot refers to, creating an empty one when the slot is unset. */
static HV *sub_hash(pTHX_ HV *hv, const char *key) {
    SV *slot = fetch_lv(aTHX_ hv, key);
    if (!SvROK(slot)) {
        HV *new_hv = newHV();
        sv_setsv(slot, sv_2mortal(newRV_noinc((SV *)new_hv)));
        return new_hv;
    }
    return (HV *)SvRV(slot);
}

static HV *self_hash(pTHX_ SV *self) {
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV)
        croak("Atomic::Pipe method called on a non-object");
    return (HV *)SvRV(self);
}

/* Call $self->$method(@args) in scalar context and return the result as a
 * new SV (not mortal), or NULL in void context. */
static SV *call_self(pTHX_ SV *self, const char *method, SV *arg1, SV *arg2, I32 flags) {
    dSP;
    SV *out = NULL;
    I32 n;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(self);
    if (arg1) XPUSHs(arg1);
    if (arg2) XPUSHs(arg2);
    PUTBACK;

    n = call_method(method, flags);

    SPAGAIN;
    if (n && !(flags & G_DISCARD)) out = newSVsv(POPs);
    PUTBACK;
    FREETMPS;
    LEAVE;

    return out;
}

static void throw_invalid(pTHX_ SV *self, const char *msg) {
    call_self(aTHX_ self, "throw_invalid", sv_2mortal(newSVpv(msg, 0)), NULL, G_VOID | G_DISCARD);
    croak("throw_invalid returned");
}

static IV fill_buffer(pTHX_ SV *self) {
    SV *got = call_self(aTHX_ self, "fill_buffer", NULL, NULL, G_SCALAR);
    IV out = SvIV(got);
    SvREFCNT_dec(got);
    return out;
}

/* Re-dispatch the current call to a saved pure-Perl method. The arguments are
 * already on the stack starting at base; results land there too. */
static I32 delegate(pTHX_ SV **base, I32 items, const char *method, I32 gimme) {
    SV **sp = base - 1;
    PUSHMARK(sp);
    sp += items;
    PUTBACK;
    return call_method(method, gimme);
}

/* Returns the value of a named option, or NULL if it was not given. As in a
 * Perl hash, the last of repeated names wins. */
static SV *param_sv(pTHX_ SV **args, I32 items, const char *name) {
    SV *found = NULL;
    I32 i;
    for (i = 1; i + 1 < items; i += 2) {
        if (strEQ(SvPV_nolen(args[i]), name)) found = args[i + 1];
    }
    return found;
}

static bool param_true(pTHX_ SV **args, I32 items, const char *name) {
    SV *val = param_sv(aTHX_ args, items, name);
    return val ? SvTRUE(val) : FALSE;
}

/* }}} Hash and call helpers */

/* {{{ Frame checks. Keep in step with Atomic::Pipe. */

static U32 get_be32(const char *at) {
    const U8 *b = (const U8 *)at;
    return (U32)b[0] << 24 | (U32)b[1] << 16 | (U32)b[2] << 8 | (U32)b[3];
}

static void put_be32(char *at, U32 val) {
    at[0] = (char)(val >> 24);
    at[1] = (char)(val >> 16);
    at[2] = (char)(val >> 8);
    at[3] = (char)val;
}

/* The check of a message part's 16-byte header: the sum of its big-endian
 * 32-bit words, XOR FRAME_CHECK. */
static U32 header_check(const char *header) {
    return (get_be32(header) + get_be32(header + 4) + get_be32(header + 8) + get_be32(header + 12)) ^ FRAME_CHECK;
}

/* }}} Frame checks */

/* {{{ Writing */

/* BOOT sets this if Atomic::Pipe is already loaded, so threads do not race
 * to set it. Otherwise the first get_pipe_buf() call sets it. */
static IV pipe_buf = 0;

static IV get_pipe_buf(pTHX) {
    if (!pipe_buf) {
        dSP;
        I32 n;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        PUTBACK;
        n = call_pv("Atomic::Pipe::PIPE_BUF", G_SCALAR | G_NOARGS);
        SPAGAIN;
        pipe_buf = n ? POPi : 512;
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    return pipe_buf;
}

static int write_fd(pTHX_ HV *self) {
    SV *wh = fetch(aTHX_ self, "wh");
    IO *io;
    PerlIO *fh;

    if (!wh) croak("Cannot call write on a pipe reader");

    io = sv_2io(wh);
    fh = IoIFP(io);
    if (!fh) croak("Cannot call write on a closed pipe");

    /* Opened for input only: write(2) on -1 fails with EBADF, as perl's own
     * syswrite does for such a handle. Writing to the read end's descriptor
     * would succeed on systems with bidirectional pipes (FreeBSD). */
    if (IoTYPE(io) == IoTYPE_RDONLY) return -1;

    return PerlIO_fileno(fh);
}

static bool write_blocking(pTHX_ HV *self, SV *param) {
    SV *flag;
    if (param) {
        SvGETMAGIC(param);
        if (SvOK(param)) return SvTRUE_nomg(param);
    }
    flag = fetch(aTHX_ self, "write_blocking");
    return flag ? SvTRUE(flag) : TRUE;
}

static int tid(pTHX) {
    SV *got;
    int out;

    if (!hv_exists(GvHVn(PL_incgv), "threads.pm", 10)) return 0;

    got = call_self(aTHX_ sv_2mortal(newSVpvs("Atomic::Pipe")), "_get_tid", NULL, NULL, G_SCALAR);
    out = (int)SvIV(got);
    SvREFCNT_dec(got);
    return out;
}

/* Outcome of one write_frame() call. */
#define FRAME_INTERRUPTED (-1)
#define FRAME_FULL        0
#define FRAME_WRITTEN     1

/* Write one frame with a single write(2).
 * Signal handlers only run when dispatch is set: one that dies must not
 * abandon parts that are not queued yet, so callers holding unqueued parts
 * get FRAME_INTERRUPTED instead. Callers that take the frame from the head of
 * a queue pass that queue, and write_frame() removes the frame from it before
 * croaking on a partial write. */
static int write_frame(pTHX_ SV *self_sv, HV *self, int fd, const char *frame, STRLEN size, bool dispatch, AV *queue) {
    if (truthy(aTHX_ self, "hit_epipe")) croak("Disconnected pipe");

    for (;;) {
        ssize_t wrote;

        /* A signal may be pending, from an earlier interrupted write or one
         * that arrived between writes. Run it now, or hand back so the caller
         * queues its parts first, so it does not wait behind a write that may
         * block. A signal landing between this check and write(2) still
         * waits, as in the pure-Perl writer. */
        if (dispatch) {
            PERL_ASYNC_CHECK();
        }
        else if (PL_sig_pending) {
            return FRAME_INTERRUPTED;
        }

#ifdef __GNU__
        /* Hurd's blocking pipe writes are not atomic once the pipe is nearly
         * full, but a non-blocking send() is. A named FIFO is not a socket,
         * so it gets a plain write. */
        wrote = send(fd, frame, size, MSG_DONTWAIT);
        if (wrote < 0 && errno == ENOTSOCK) wrote = write(fd, frame, size);
#else
        wrote = write(fd, frame, size);
#endif

        if (wrote < 0) {
            if (errno == EPIPE) {
                store_iv(aTHX_ self, "hit_epipe", 1);
                (void)hv_delete(self, "out_buffer", 10, G_DISCARD);
                croak("Disconnected pipe");
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) return FRAME_FULL;
            if (errno == EINTR) {
                if (!dispatch) return FRAME_INTERRUPTED;
                PERL_ASYNC_CHECK();
                continue;
            }
            SETERRNO(errno, 0);
            throw_invalid(aTHX_ self_sv, form("syswrite failed: %s", Strerror(errno)));
        }

        /* If nothing was written, the pipe has no room yet. If only part of the
         * frame was written, the reader is misaligned for good, and sending
         * the frame again would only add more bytes the reader cannot use. */
        if (wrote == 0) return FRAME_FULL;
        if ((STRLEN)wrote == size) return FRAME_WRITTEN;
        if (queue) SvREFCNT_dec(av_shift(queue));
        throw_invalid(aTHX_ self_sv, form("partial write: %ld of %ld bytes", (long)wrote, (long)size));
    }
}

/* A writer set to block whose handle is non-blocking (always the case on
 * Hurd, where write_frame() never blocks) waits here when the pipe is full,
 * for the reader to make room, instead of spinning. */
static void wait_for_room(void) {
    struct timespec ts = { 0, 1000000 };
    nanosleep(&ts, NULL);
}

/* A buffer for one framed part, on the stack unless PIPE_BUF is unusually
 * large. The heap copy is freed when the caller's enclosing scope is left. */
static char *frame_buffer(pTHX_ char *stack, STRLEN need) {
    char *heap;
    if (need <= STACK_FRAME) return stack;
    Newx(heap, need, char);
    SAVEFREEPV(heap);
    return heap;
}

static AV *out_queue(pTHX_ HV *self, bool create) {
    SV *slot = create ? fetch_lv(aTHX_ self, "out_buffer") : fetch(aTHX_ self, "out_buffer");
    if (!slot) return NULL;
    if (!SvROK(slot)) {
        AV *av = newAV();
        sv_setsv(slot, sv_2mortal(newRV_noinc((SV *)av)));
        return av;
    }
    return (AV *)SvRV(slot);
}

/* "pid:tid" of the caller, the owner of any output it queues. The caller
 * passes its thread id from tid(), so no Perl code runs here. */
static int queue_owner(pTHX_ char *buf, size_t size, int thread) {
    /* The size is not named len: older perls' my_snprintf() macro declares a
     * local of that name, which would shadow it. */
    return my_snprintf(buf, size, "%ld:%ld", (long)getpid(), (long)thread);
}

/* Queued output belongs to the process and thread that queued it, as in
 * _out_queue: a forked child or a cloned thread drops what it inherited,
 * because the original still holds those frames and sends them itself. */
static void drop_inherited_output(pTHX_ HV *self, int thread) {
    AV *queue = out_queue(aTHX_ self, FALSE);
    SV *stored;
    char owner[48];
    int len;
    STRLEN slen;
    const char *spv;

    if (!queue || av_len(queue) < 0) return;

    len    = queue_owner(aTHX_ owner, sizeof owner, thread);
    stored = fetch(aTHX_ self, "out_owner");
    if (!stored) return;

    spv = SvPV(stored, slen);
    if (slen != (STRLEN)len || memNE(spv, owner, len)) av_clear(queue);
}

/* Queue a frame the same way the pure-Perl writer does. */
static void queue_frame(pTHX_ HV *self, int thread, const char *frame, STRLEN size) {
    AV *queue = out_queue(aTHX_ self, TRUE);

    if (av_len(queue) < 0) {
        char owner[48];
        int len = queue_owner(aTHX_ owner, sizeof owner, thread);
        (void)hv_stores(self, "out_owner", newSVpvn(owner, len));
    }
    av_push(queue, newSVpvn(frame, size));
}

static void flush_queue(pTHX_ SV *self_sv, HV *self, bool blocking) {
    AV *queue = out_queue(aTHX_ self, FALSE);
    int fd = -1;

    /* A signal handler that writes to this pipe while a flush is blocked would
     * otherwise send the head entry a second time and drop the next one. Its
     * parts stay queued, and this loop sends them in order. The flag is
     * removed when this scope ends, even if a handler dies. */
    if (!queue || truthy(aTHX_ self, "_flushing")) return;
    drop_inherited_output(aTHX_ self, tid(aTHX));
    queue = out_queue(aTHX_ self, FALSE);    /* tid() may run Perl */
    if (!queue) return;

    ENTER;
    save_hdelete(self, sv_2mortal(newSVpvs("_flushing")));
    store_iv(aTHX_ self, "_flushing", 1);

    while (av_len(queue) >= 0) {
        SV **entry = av_fetch(queue, 0, 0);
        STRLEN size;
        const char *frame;

        if (!entry) croak("Corrupt output queue");
        frame = SvPVbyte(*entry, size);

        if (fd < 0) fd = write_fd(aTHX_ self);

        if (write_frame(aTHX_ self_sv, self, fd, frame, size, TRUE, queue) != FRAME_WRITTEN) {
            if (!blocking) break;
            wait_for_room();
            continue;
        }

        SvREFCNT_dec(av_shift(queue));
    }

    LEAVE;
}

/* Send one frame now, or queue it behind earlier output. Returns FALSE
 * once it had to queue (a full non-blocking pipe, or a signal arrived), after
 * which every later frame is queued too and flush_queue() sends them. */
static bool send_frame(pTHX_ SV *self_sv, HV *self, int fd, int thread, bool blocking, bool queue_only, const char *frame, STRLEN size) {
    if (!queue_only) {
        for (;;) {
            int got = write_frame(aTHX_ self_sv, self, fd, frame, size, FALSE, NULL);
            if (got == FRAME_WRITTEN) return TRUE;
            if (got == FRAME_INTERRUPTED || !blocking) break;
            wait_for_room();
        }
    }
    queue_frame(aTHX_ self, thread, frame, size);
    return FALSE;
}

/* }}} Writing */

/* {{{ Reading */

static SV *in_buffer(pTHX_ HV *self) {
    SV *buf = fetch_lv(aTHX_ self, "in_buffer");
    if (!SvOK(buf)) sv_setpvs(buf, "");
    (void)SvPV_force_nolen(buf);
    return buf;
}

static IV in_size(pTHX_ HV *self) {
    return fetch_iv(aTHX_ self, "in_buffer_size");
}

/* Drop n bytes off the front of the input buffer. */
static void consume(pTHX_ HV *self, STRLEN n) {
    SV *buf = in_buffer(aTHX_ self);
    if (n) sv_chop(buf, SvPVX(buf) + n);
    store_iv(aTHX_ self, "in_buffer_size", SvCUR(buf));
}

/* Make sure n bytes are buffered, reading while reads return data. Returns
 * FALSE when they are not there. */
static bool ensure(pTHX_ SV *self_sv, HV *self, STRLEN n) {
    IV have = in_size(aTHX_ self);

    if (have && (STRLEN)have >= n) return TRUE;

    while ((STRLEN)have < n && fill_buffer(aTHX_ self_sv)) have = in_size(aTHX_ self);

    return (STRLEN)have >= n;
}

typedef struct {
    I32 pid;
    I32 tid;
    U32 id;
    U32 size;
    U32 flags;
} header_t;

static void parse_header(const char *at, header_t *h) {
    U32 size;
    Copy(at, &h->pid, 1, I32);
    Copy(at + 4, &h->tid, 1, I32);
    Copy(at + 8, &h->id, 1, U32);
    Copy(at + 12, &size, 1, U32);
    h->flags   = size & (SIZE_UTF8_FLAG | SIZE_CONT_FLAG);
    h->size    = size & SIZE_MASK;
}

static bool hash_has_keys(pTHX_ HV *hv, const char *key) {
    SV *sv = fetch(aTHX_ hv, key);
    return sv && SvROK(sv) && HvUSEDKEYS((HV *)SvRV(sv));
}

/* True when the pure-Perl code has queued an error to report. */
static bool has_errors(pTHX_ HV *self) {
    SV *state = fetch(aTHX_ self, "state");
    return state && SvROK(state) && fetch(aTHX_ (HV *)SvRV(state), "errors");
}

/* Hand one part to _assemble, which handles the parts that break a message:
 * those that start over or arrive without their first part. Returns the
 * finished message (new SV) or NULL. */
static SV *pp_assemble(pTHX_ SV *self_sv, header_t *h, const char *data) {
    SV *out = NULL;
    I32 n;
    dSP;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 6);
    PUSHs(self_sv);
    mPUSHi(h->pid);
    mPUSHi(h->tid);
    mPUSHu(h->id);
    mPUSHu(h->flags);
    mPUSHs(newSVpvn(data, h->size));
    PUTBACK;

    n = call_method("_assemble", G_ARRAY);

    SPAGAIN;
    if (n && SvOK(*(SP - n + 1))) out = newSVsv(*(SP - n + 1));
    SP -= n;
    PUTBACK;
    FREETMPS;
    LEAVE;

    return out;
}

/* Add one part's data to the reassembly state, as _assemble does. Returns
 * the finished message (new SV) when this was the last part, else NULL. */
static SV *assemble(pTHX_ SV *self_sv, HV *self, header_t *h, const char *data) {
    HV *state = sub_hash(aTHX_ self, "state");
    SV *bufs_sv = fetch(aTHX_ state, "buffers");
    HV *buffers = (bufs_sv && SvROK(bufs_sv)) ? (HV *)SvRV(bufs_sv) : NULL;
    SV *orphans = fetch(aTHX_ state, "orphans");
    bool cont = (h->flags & SIZE_CONT_FLAG) ? TRUE : FALSE;
    char tag[32];
    int tlen;
    AV *parts;
    SV *acc;

    if (h->id == 0 && !cont && !(buffers && HvUSEDKEYS(buffers)))
        return newSVpvn(data, h->size);

    tlen = my_snprintf(tag, sizeof tag, "%ld:%ld", (long)h->pid, (long)h->tid);

    /* A continuation with nothing pending, a first part with something
     * pending, or more of a message whose first part never came. */
    if (cont != (buffers && hv_exists(buffers, tag, tlen))
        || (orphans && SvROK(orphans) && hv_exists((HV *)SvRV(orphans), tag, tlen)))
        return pp_assemble(aTHX_ self_sv, h, data);

    if (!buffers) buffers = sub_hash(aTHX_ state, "buffers");
    {
        SV **slot = hv_fetch(sub_hash(aTHX_ state, "parts"), tag, tlen, 1);
        if (!SvROK(*slot)) sv_setsv(*slot, sv_2mortal(newRV_noinc((SV *)newAV())));
        parts = (AV *)SvRV(*slot);
    }

    /* Part ids count down by one. A part that is missing or came twice is
     * reported by the pure-Perl code. */
    if (cont) {
        SV **last = av_fetch(parts, av_len(parts), 0);
        if (!last || SvUV(*last) != (UV)h->id + 1) return pp_assemble(aTHX_ self_sv, h, data);
    }
    av_push(parts, newSVuv(h->id));

    acc = *hv_fetch(buffers, tag, tlen, 1);
    if (!SvOK(acc)) sv_setpvs(acc, "");
    sv_catpvn(acc, data, h->size);

    if (h->id != 0) return NULL;

    (void)hv_delete(sub_hash(aTHX_ state, "parts"), tag, tlen, G_DISCARD);
    acc = hv_delete(buffers, tag, tlen, 0);
    return SvREFCNT_inc(acc);
}

/* Take one part off the input buffer, as _extract_message does without
 * debug. The header stays in the buffer until the whole part is there, so
 * nothing is held in state between calls. Sets *msg (new SV) and *flags when
 * a message completes. PART_NEED_DATA at EOF leaves the reporting of
 * leftover bytes and unfinished messages to the pure-Perl reader. */
static int take_message_part(pTHX_ SV *self_sv, HV *self, SV **msg, U32 *flags) {
    header_t h;

    if (!ensure(aTHX_ self_sv, self, PSIZE)) return PART_NEED_DATA;

    parse_header(SvPVX(in_buffer(aTHX_ self)), &h);

    /* Plain mode has no frame marker to find the next part by, so a size no
     * writer could have sent means the stream is misaligned for good. */
    if (h.size > (U32)(get_pipe_buf(aTHX) - PSIZE))
        throw_invalid(aTHX_ self_sv, form("Impossible message part size %lu, the stream is misaligned", (unsigned long)h.size));

    if (!ensure(aTHX_ self_sv, self, PSIZE + h.size)) return PART_NEED_DATA;

    *msg = assemble(aTHX_ self_sv, self, &h, SvPVX(in_buffer(aTHX_ self)) + PSIZE);
    consume(aTHX_ self, PSIZE + h.size);

    if (!*msg) return PART_PARTIAL;
    *flags = h.flags;
    return PART_COMPLETE;
}

/* Turn the bytes of a message sent with SIZE_UTF8_FLAG back into the string
 * the writer had, stored as UTF-8 just as it was sent, as _mark_utf8 does. */
static void mark_utf8(pTHX_ SV *sv) {
    (void)sv_utf8_decode(sv);
    sv_utf8_upgrade(sv);
}

/* }}} Reading */

/* Result of get_line_burst_or_data: up to one key/value pair. */
typedef struct {
    const char *type;
    SV *value;
} mixed_result_t;

static void mixed_message(pTHX_ SV *msg, U32 flags, mixed_result_t *res) {
    if (flags & SIZE_UTF8_FLAG) mark_utf8(aTHX_ msg);
    res->type  = "message";
    res->value = msg;
}

#define TAKE_NEED     0
#define TAKE_PROGRESS 1
#define TAKE_ITEM     2
#define TAKE_DELEGATE 3

/* True when the frame header at pv could have come from a writer: its length
 * fits in one atomic write, and its check matches. Keep in step with
 * _frame_ok() in Atomic::Pipe. */
static bool frame_ok(pTHX_ const char *pv, char type) {
    if (type == FRAME_BURST) {
        U32 size = ((U32)(U8)pv[2] << 8) | (U8)pv[3];
        return (IV)(size + BURST_HEAD) <= get_pipe_buf(aTHX) && get_be32(pv + 4) == (size ^ FRAME_CHECK);
    }
    else {
        U32 size;
        Copy(pv + 14, &size, 1, U32);
        return (IV)(size & SIZE_MASK) <= get_pipe_buf(aTHX) - MESSAGE_HEAD && get_be32(pv + 18) == header_check(pv + 2);
    }
}

/* Take the frame at the front of the input buffer, as _take_frame does. It
 * starts with FRAME_START. At EOF this never returns TAKE_NEED: a frame cut
 * short returns TAKE_DELEGATE for the pure-Perl reader to report, and a
 * FRAME_START that does not start a frame is line data. */
static int take_frame(pTHX_ SV *self_sv, HV *self, SV *lines, mixed_result_t *res) {
    SV *buf = in_buffer(aTHX_ self);
    const char *pv = SvPVX(buf);
    STRLEN have = SvCUR(buf);
    bool eof = truthy(aTHX_ self, "eof");
    char type = have > 1 ? pv[1] : 0;
    STRLEN head = type == FRAME_BURST ? BURST_HEAD : type == FRAME_MESSAGE ? MESSAGE_HEAD : 0;

    if (head) {
        /* A real frame is one atomic write, so a header cut short at EOF was
         * printed text. */
        if (have < head && !eof) return TAKE_NEED;
        if (have < head || !frame_ok(aTHX_ pv, type)) type = 0;
    }

    if (type == FRAME_BURST) {
        STRLEN size = ((STRLEN)(U8)pv[2] << 8) | (U8)pv[3];
        if (have >= BURST_HEAD + size) {
            res->type  = "burst";
            res->value = sv_2mortal(newSVpvn(pv + BURST_HEAD, size));
            consume(aTHX_ self, BURST_HEAD + size);
            return TAKE_ITEM;
        }
        return eof ? TAKE_DELEGATE : TAKE_NEED;
    }

    if (type == FRAME_MESSAGE) {
        header_t h;
        parse_header(pv + 2, &h);
        if (have >= MESSAGE_HEAD + h.size) {
            SV *msg = assemble(aTHX_ self_sv, self, &h, pv + MESSAGE_HEAD);
            consume(aTHX_ self, MESSAGE_HEAD + h.size);
            if (!msg) return TAKE_PROGRESS;
            mixed_message(aTHX_ sv_2mortal(msg), h.flags, res);
            return TAKE_ITEM;
        }
        return eof ? TAKE_DELEGATE : TAKE_NEED;
    }

    /* Not a frame, or the type byte has not arrived yet. */
    if (have < 2 && !eof) return TAKE_NEED;
    sv_catpvn(lines, pv, 1);
    consume(aTHX_ self, 1);
    return TAKE_PROGRESS;
}

/* One get_line_burst_or_data() step. Returns TRUE when there is an error to
 * report, which the pure-Perl reader does from the same state. */
static bool mixed_step(pTHX_ SV *self_sv, HV *self, bool peek_line, mixed_result_t *res) {
    SV *mb_sv = fetch_lv(aTHX_ self, "mixed_buffer");
    SV *lines;
    /* An empty list tells a blocking caller the pipe is at EOF, so only a
     * non-blocking read may stop early. */
    bool blocking = !fetch(aTHX_ self, "read_blocking") || truthy(aTHX_ self, "read_blocking");
    IV limit = blocking ? 0 : fetch_iv(aTHX_ self, "max_read");
    IV nread = 0;

    if (!SvROK(mb_sv)) {
        HV *hv = newHV();
        (void)hv_stores(hv, "lines", newSVpvs(""));
        sv_setsv(mb_sv, sv_2mortal(newRV_noinc((SV *)hv)));
    }
    lines = fetch_lv(aTHX_ (HV *)SvRV(mb_sv), "lines");
    if (!SvOK(lines)) sv_setpvs(lines, "");

    for (;;) {
        IV have;
        bool eof;

        if (has_errors(aTHX_ self)) return TRUE;
        have = in_size(aTHX_ self);

        /* Everything before the next frame is line data. */
        if (have) {
            SV *buf = in_buffer(aTHX_ self);
            const char *at = (const char *)memchr(SvPVX(buf), FRAME_START, SvCUR(buf));
            STRLEN n = at ? (STRLEN)(at - SvPVX(buf)) : SvCUR(buf);
            if (n) {
                sv_catpvn(lines, SvPVX(buf), n);
                consume(aTHX_ self, n);
                have = in_size(aTHX_ self);
            }
        }
        eof = truthy(aTHX_ self, "eof");

        if (SvCUR(lines)) {
            STRLEN len;
            const char *pv = SvPVbyte(lines, len);
            STRLEN i;

            for (i = 0; i < len; i++) {
                if (pv[i] == '\n' || pv[i] == '\r') break;
            }

            /* A lone \r at the very end may be the first half of a \r\n split
             * across reads, so wait for the next byte. Not when a frame
             * already follows it, or no more data is coming. */
            if (i + 1 == len && pv[i] == '\r' && !have && !eof) i = len;

            if (i < len) {
                /* A \r takes a following \n with it. */
                STRLEN tl = (pv[i] == '\r' && i + 1 < len && pv[i + 1] == '\n') ? 2 : 1;
                res->type  = "line";
                res->value = sv_2mortal(newSVpvn(pv, i + tl));
                sv_chop(lines, SvPVX(lines) + i + tl);
                return FALSE;
            }

            if (eof && !have) {
                res->type  = "line";
                res->value = sv_2mortal(newSVsv(lines));
                sv_setpvs(lines, "");
                return FALSE;
            }
        }

        if (have) {
            int got = take_frame(aTHX_ self_sv, self, lines, res);
            if (got == TAKE_ITEM) return FALSE;
            if (got == TAKE_DELEGATE) return TRUE;
            if (got == TAKE_PROGRESS) continue;
        }

        if (limit <= 0 || nread < limit) {
            IV got = fill_buffer(aTHX_ self_sv);
            nread += got;
            if (got) continue;
        }
        if (has_errors(aTHX_ self)) return TRUE;    /* a timeout */

        /* At EOF, take_frame and the line code above always make progress. */
        eof = truthy(aTHX_ self, "eof");
        if (eof && (in_size(aTHX_ self) || SvCUR(lines))) continue;

        /* Messages still being assembled at EOF will never finish. */
        if (eof) {
            SV *state = fetch(aTHX_ self, "state");
            if (state && SvROK(state) && hash_has_keys(aTHX_ (HV *)SvRV(state), "buffers")) return TRUE;
        }

        /* Copy the unfinished line only here: a copy per pass would pile up
         * until this call returns. */
        if (peek_line && SvCUR(lines)) {
            res->type  = "peek";
            res->value = sv_2mortal(newSVsv(lines));
        }
        return FALSE;
    }
}

MODULE = Atomic::Pipe::XS  PACKAGE = Atomic::Pipe::XS

PROTOTYPES: DISABLE

BOOT:
    if (get_cv("Atomic::Pipe::PIPE_BUF", 0)) (void)get_pipe_buf(aTHX);

void
write_message(self_sv, data_sv = &PL_sv_undef)
        SV *self_sv
        SV *data_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        STRLEN lead, dlen, chunk, parts, p;
        const char *data;
        U32 utf8;
        AV *queue;
        bool blocking, queue_only;
        char stack[STACK_FRAME];
        char *frame;
        int fd, pid, thread;

        SvGETMAGIC(data_sv);
        if (!SvOK(data_sv)) croak("write_message requires a defined message");

        lead  = truthy(aTHX_ self, "mixed_data_mode") ? 2 : 0;
        chunk = (STRLEN)get_pipe_buf(aTHX) - (lead ? MESSAGE_HEAD : PSIZE);

        fd         = write_fd(aTHX_ self);
        blocking   = write_blocking(aTHX_ self, NULL);
        pid        = (int)getpid();
        /* tid() may call into Perl, where a signal handler can queue output or
         * change the caller's string, so it runs before the string is read,
         * and the queue is checked after it. Nothing below runs Perl code
         * while data points into the string. */
        thread     = tid(aTHX);
        drop_inherited_output(aTHX_ self, thread);

        /* Send the bytes the string is stored as, and flag a UTF-8 string so the
         * reader can hand back the same string. */
        data       = SvPV_nomg(data_sv, dlen);
        utf8       = SvUTF8(data_sv) ? SIZE_UTF8_FLAG : 0;
        queue      = out_queue(aTHX_ self, FALSE);
        queue_only = queue && av_len(queue) >= 0;
        parts      = dlen / chunk + ((dlen % chunk) ? 1 : 0);
        if (!parts) parts = 1;    /* an empty message is still one part */
        frame      = frame_buffer(aTHX_ stack, (lead ? MESSAGE_HEAD : PSIZE) + chunk);
        if (lead) {
            frame[0] = FRAME_START;
            frame[1] = FRAME_MESSAGE;
        }

        for (p = 0; p < parts; p++) {
            STRLEN size = dlen - p * chunk;
            I32 head[2];
            U32 tail[2];
            char *at = frame + lead;

            if (size > chunk) size = chunk;
            head[0] = pid;
            head[1] = thread;
            tail[0] = (U32)(parts - 1 - p);
            tail[1] = (U32)size | utf8 | (p ? SIZE_CONT_FLAG : 0);    /* all but the first part */

            Copy(head, at, 8, char);                at += 8;
            Copy(tail, at, 8, char);                at += 8;
            if (lead) {
                put_be32(at, header_check(frame + lead));
                at += 4;
            }
            Copy(data + p * chunk, at, size, char); at += size;

            if (!send_frame(aTHX_ self_sv, self, fd, thread, blocking, queue_only, frame, at - frame))
                queue_only = TRUE;
        }

        queue = out_queue(aTHX_ self, FALSE);
        if (queue && av_len(queue) >= 0) flush_queue(aTHX_ self_sv, self, blocking);

        SP = PL_stack_base + ax - 1;
        XPUSHs(sv_2mortal(newSVuv(parts)));
    }

void
write_burst(self_sv, data_sv)
        SV *self_sv
        SV *data_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        STRLEN dlen;
        const char *data;
        AV *queue;
        bool blocking;
        char stack[STACK_FRAME];
        char *frame;
        int thread;

        SvGETMAGIC(data_sv);
        if (!SvOK(data_sv)) croak("write_burst requires defined data");

        /* tid() and get_pipe_buf() may call into Perl, where a signal handler
         * can change the caller's string, so call them before reading it. */
        blocking = write_blocking(aTHX_ self, NULL);
        thread   = tid(aTHX);
        drop_inherited_output(aTHX_ self, thread);
        (void)get_pipe_buf(aTHX);

        /* The stored bytes, as they are. A burst has no header to mark UTF-8. */
        data  = SvPV_nomg(data_sv, dlen);
        queue = out_queue(aTHX_ self, FALSE);

        if (truthy(aTHX_ self, "mixed_data_mode")) {
            if (dlen > MAX_BURST || dlen + BURST_HEAD > (STRLEN)get_pipe_buf(aTHX)) XSRETURN_UNDEF;
            frame    = frame_buffer(aTHX_ stack, dlen + BURST_HEAD);
            frame[0] = FRAME_START;
            frame[1] = FRAME_BURST;
            frame[2] = (char)(dlen >> 8);
            frame[3] = (char)(dlen & 0xFF);
            put_be32(frame + 4, (U32)dlen ^ FRAME_CHECK);
            Copy(data, frame + BURST_HEAD, dlen, char);
            data = frame;
            dlen += BURST_HEAD;
        }
        else if (dlen > (STRLEN)get_pipe_buf(aTHX)) {
            XSRETURN_UNDEF;
        }
        else if (!dlen) {
            /* An empty plain burst sends nothing, but still needs a writer. */
            (void)write_fd(aTHX_ self);
            if (truthy(aTHX_ self, "hit_epipe")) croak("Disconnected pipe");
            XSRETURN_IV(1);
        }

        send_frame(aTHX_ self_sv, self, write_fd(aTHX_ self), thread, blocking, queue && av_len(queue) >= 0, data, dlen);
        queue = out_queue(aTHX_ self, FALSE);
        if (queue && av_len(queue) >= 0) flush_queue(aTHX_ self_sv, self, blocking);

        SP = PL_stack_base + ax - 1;
        XPUSHs(sv_2mortal(newSViv(1)));
    }

void
flush(self_sv, ...)
        SV *self_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        flush_queue(aTHX_ self_sv, self, write_blocking(aTHX_ self, param_sv(aTHX_ &ST(0), items, "blocking")));
        XSRETURN_EMPTY;
    }

void
read_message(self_sv, ...)
        SV *self_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        SV *msg = NULL;
        U32 flags = 0;
        int got;

        /* Frames would be parsed as plain message headers. */
        if (truthy(aTHX_ self, "mixed_data_mode")) croak("read_message cannot be used in mixed_data_mode");

        /* The pure-Perl reader reports errors, and at EOF any leftover bytes
         * and unfinished messages, from the same state. */
        if (param_true(aTHX_ &ST(0), items, "debug") || has_errors(aTHX_ self))
            XSRETURN(delegate(aTHX_ &ST(0), items, "_pp_read_message", GIMME_V));

        do {
            got = take_message_part(aTHX_ self_sv, self, &msg, &flags);
            if (got == PART_PARTIAL && has_errors(aTHX_ self))
                XSRETURN(delegate(aTHX_ &ST(0), items, "_pp_read_message", GIMME_V));
        } while (got == PART_PARTIAL);

        if (got == PART_NEED_DATA) {
            if (truthy(aTHX_ self, "eof") || has_errors(aTHX_ self))
                XSRETURN(delegate(aTHX_ &ST(0), items, "_pp_read_message", GIMME_V));
            XSRETURN_EMPTY;
        }

        msg = sv_2mortal(msg);
        SP  = PL_stack_base + ax - 1;

        if (flags & SIZE_UTF8_FLAG) mark_utf8(aTHX_ msg);
        XPUSHs(msg);
    }

void
get_line_burst_or_data(self_sv, ...)
        SV *self_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        mixed_result_t res = { NULL, NULL };

        if (!fetch(aTHX_ self, "rh")) croak("Not a read handle");
        if (!truthy(aTHX_ self, "mixed_data_mode")) croak("Not in mixed_data_mode");

        if (mixed_step(aTHX_ self_sv, self, param_true(aTHX_ &ST(0), items, "peek_line"), &res))
            XSRETURN(delegate(aTHX_ &ST(0), items, "_pp_get_line_burst_or_data", GIMME_V));

        SP = PL_stack_base + ax - 1;
        if (res.type) {
            XPUSHs(sv_2mortal(newSVpv(res.type, 0)));
            XPUSHs(res.value);
        }
    }
