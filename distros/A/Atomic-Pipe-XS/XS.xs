#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <errno.h>
#include <limits.h>
#include <string.h>
#ifndef WIN32
#include <poll.h>
#include <unistd.h>
#endif

#ifdef __GNU__
#include <sys/socket.h>
#endif

/* Agent Note: every method here works on the same hash keys as the pure-Perl
 * code in Atomic::Pipe, and calls back into it for anything off the hot path:
 * flush, throw_invalid, _assemble for parts that break a message, and the saved
 * _pp_* methods for debug reads, failed reads, lost messages, and writes while
 * earlier output waits. ABI_VERSION in Atomic::Pipe::XS covers that contract. */

#define PSIZE          16
#define SIZE_UTF8_FLAG 0x40000000U
#define SIZE_CONT_FLAG 0x20000000U
#define SIZE_MASK      0x1FFFFFFFU

/* Atomic::Pipe gets PIPE_BUF from POSIX.pm, which returns this macro, or uses
 * 512. No frame is longer. */
#ifndef PIPE_BUF
#define PIPE_BUF 512
#endif

/* Mixed data mode frames. Keep in step with the constants in Atomic::Pipe. */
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

/* The object's hash. A signal handler may undef or replace the variable that
 * the method was called on, so hold the hash until the call has ended. */
static HV *self_hash(pTHX_ SV *self) {
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV)
        croak("Atomic::Pipe method called on a non-object");
    return (HV *)sv_2mortal(SvREFCNT_inc_simple_NN(SvRV(self)));
}

/* A new reference to the object, to call Perl code with. */
static SV *self_ref(pTHX_ HV *self) {
    return sv_2mortal(newRV_inc((SV *)self));
}

/* Call $self->$method($arg) in scalar context and return the result as a new
 * SV (not mortal), or NULL in void context. */
static SV *call_self(pTHX_ SV *self, const char *method, SV *arg, I32 flags) {
    dSP;
    SV *out = NULL;
    I32 n;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(self);
    if (arg) XPUSHs(arg);
    PUTBACK;

    n = call_method(method, flags);

    SPAGAIN;
    if (n && !(flags & G_DISCARD)) out = newSVsv(POPs);
    PUTBACK;
    FREETMPS;
    LEAVE;

    return out;
}

static void throw_invalid(pTHX_ HV *self, const char *msg) {
    call_self(aTHX_ self_ref(aTHX_ self), "throw_invalid", sv_2mortal(newSVpv(msg, 0)), G_VOID | G_DISCARD);
    croak("throw_invalid returned");
}

/* A method call, because a subclass may override fill_buffer(). */
static IV fill_buffer(pTHX_ HV *self) {
    SV *got = call_self(aTHX_ self_ref(aTHX_ self), "fill_buffer", NULL, G_SCALAR);
    IV out = SvIV(got);
    SvREFCNT_dec(got);
    return out;
}

/* Re-dispatch the current call to a saved pure-Perl method. The arguments are
 * already on the stack starting at base; results land there too. */
static I32 delegate(pTHX_ HV *self, SV **base, I32 items, const char *method, I32 gimme) {
    SV **sp = base - 1;
    base[0] = self_ref(aTHX_ self);
    PUSHMARK(sp);
    sp += items;
    PUTBACK;
    return call_method(method, gimme);
}

/* True if the named option was given and is true. As in a Perl hash, the last
 * of repeated names wins. */
static bool param_true(pTHX_ SV **args, I32 items, const char *name) {
    SV *found = NULL;
    I32 i;
    for (i = 1; i + 1 < items; i += 2) {
        if (strEQ(SvPV_nolen(args[i]), name)) found = args[i + 1];
    }
    return found && SvTRUE(found);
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

/* The descriptor to write to. Dies for the same reasons as _check_writable()
 * in Atomic::Pipe, in the same order. */
static int write_fd(pTHX_ HV *self) {
    SV *wh = fetch(aTHX_ self, "wh");
    IO *io;
    PerlIO *fh;

    if (!wh) croak("Cannot call write on a pipe reader or a closed pipe");

    io = sv_2io(wh);
    fh = IoIFP(io);
    if (!fh) croak("Cannot call write on a closed pipe");

    if (truthy(aTHX_ self, "hit_epipe")) {
        if (truthy(aTHX_ self, "invalid_state")) throw_invalid(aTHX_ self, "");    /* dies with the first error */
        croak("Disconnected pipe");
    }

    /* Opened for input only: write(2) on -1 fails with EBADF, as perl's own
     * syswrite does for such a handle. Writing to the read end's descriptor
     * would succeed on systems with bidirectional pipes (FreeBSD). */
    if (IoTYPE(io) == IoTYPE_RDONLY) return -1;

    return PerlIO_fileno(fh);
}

static int tid(pTHX) {
    SV *got;
    int out;

    if (!hv_exists(GvHVn(PL_incgv), "threads.pm", 10)) return 0;

    got = call_self(aTHX_ sv_2mortal(newSVpvs("Atomic::Pipe")), "_get_tid", NULL, G_SCALAR);
    out = (int)SvIV(got);
    SvREFCNT_dec(got);
    return out;
}

/* Write one frame with a single write(2). Returns FALSE if the pipe is full or
 * a signal arrived. The caller must then queue this frame and all later ones
 * before the signal's handler can run, because a handler can die. */
static bool write_frame(pTHX_ HV *self, int fd, const char *frame, STRLEN size) {
    ssize_t wrote;
    int error;

    if (PL_sig_pending) return FALSE;

#ifdef __GNU__
    /* Hurd's blocking pipe writes are not atomic once the pipe is nearly full,
     * but a non-blocking send() is. A named FIFO is not a socket, so it gets a
     * plain write. */
    wrote = send(fd, frame, size, MSG_DONTWAIT);
    if (wrote < 0 && errno == ENOTSOCK) wrote = write(fd, frame, size);
#else
    wrote = write(fd, frame, size);
#endif

    if (wrote == (ssize_t)size) return TRUE;
    if (wrote == 0) return FALSE;
    error = errno;
#ifdef WIN32
    /* What Windows reports for a full pipe, and for one without a reader. */
    if (error == ENOSPC) error = EAGAIN;
    if (error == EINVAL) error = EPIPE;
#endif
    if (wrote < 0 && (error == EAGAIN || error == EWOULDBLOCK || error == EINTR)) return FALSE;

    /* The write failed for good, so no later one may send anything. After a
     * part of a frame, the reader cannot find the next frame. */
    store_iv(aTHX_ self, "hit_epipe", 1);
    if (wrote > 0) throw_invalid(aTHX_ self, form("partial write: %ld of %ld bytes", (long)wrote, (long)size));
    if (error == EPIPE) {
        /* Run a SIGPIPE handler now. If it dies, an eval around the write must
         * catch that. */
        PERL_ASYNC_CHECK();
        croak("Disconnected pipe");
    }
    SETERRNO(error, 0);
    throw_invalid(aTHX_ self, form("syswrite failed: %s", Strerror(error)));
    return FALSE;    /* not reached */
}

/* True when earlier output is waiting. The pure-Perl code then does the write,
 * because it keeps the order and drops what another process or thread queued. */
static bool has_queue(pTHX_ HV *self) {
    SV *slot = fetch(aTHX_ self, "out_buffer");
    return slot && SvROK(slot) && av_len((AV *)SvRV(slot)) >= 0;
}

/* The queue for frames that could not be sent. Nothing else is waiting, but keep
 * the array, because a signal handler can call this during a write or flush()
 * that goes on to use it. As in _out_queue() of Atomic::Pipe, another process or
 * thread gets a new one. Assign to the hash values and do not replace them,
 * because the interrupted Perl code can have them on its stack. */
static AV *out_queue(pTHX_ HV *self, int thread) {
    SV *me    = sv_2mortal(newSVpvf("%ld:%ld", (long)getpid(), (long)thread));
    SV *owner = fetch_lv(aTHX_ self, "out_owner");
    SV *queue = fetch_lv(aTHX_ self, "out_buffer");

    if (!SvROK(queue) || !SvOK(owner) || !sv_eq(owner, me)) {
        sv_setsv(queue, sv_2mortal(newRV_noinc((SV *)newAV())));
        sv_setsv(owner, me);
        (void)hv_delete(self, "_flushing", 9, G_DISCARD);
    }
    return (AV *)SvRV(queue);
}

/* Let the pure-Perl flush() send the queue. If a signal arrived, its handler
 * runs first, with the flag of flush() set. Without the flag, a close() in the
 * handler would wait for the reader to make room. */
static void flush_queue(pTHX_ HV *self) {
    if (PL_sig_pending) {
        ENTER;
        save_hdelete(self, sv_2mortal(newSVpvs("_flushing")));
        store_iv(aTHX_ self, "_flushing", 1);
        PERL_ASYNC_CHECK();
        LEAVE;
    }
    call_self(aTHX_ self_ref(aTHX_ self), "flush", NULL, G_VOID | G_DISCARD);
}

/* }}} Writing */

/* {{{ Reading */

static SV *in_buffer(pTHX_ HV *self) {
    SV *buf = fetch_lv(aTHX_ self, "in_buffer");
    if (!SvOK(buf)) sv_setpvs(buf, "");
    (void)SvPV_force_nolen(buf);
    return buf;
}

/* Wait until the descriptor has something to read, or only look if the reader
 * does not block. Returns 0 if there is nothing, and -1 with errno set for an
 * error. */
static int wait_readable(int fd, bool blocking) {
#ifdef WIN32
    /* Windows cannot wait for a pipe, so a blocking reader waits in the read
     * itself. Looking fails once every writer has closed the pipe. The read then
     * reports EOF without waiting. */
    DWORD avail = 0;
    if (blocking) return 1;
    if (!PeekNamedPipe((HANDLE)win32_get_osfhandle(fd), NULL, 0, NULL, &avail, NULL)) return 1;
    return avail > 0;
#else
    struct pollfd pfd;
    pfd.fd     = fd;
    pfd.events = POLLIN;
    return poll(&pfd, 1, blocking ? -1 : 0);
#endif
}

/* One read into the input buffer, as the pure-Perl fill_buffer() does it.
 * Returns the number of bytes, or -1 if that code has to report an error.
 * wait_readable() does the waiting, because other handles can share the
 * blocking mode of this one. */
static IV read_pipe(pTHX_ HV *self) {
    SV *setting   = fetch(aTHX_ self, "read_blocking");
    bool blocking = !setting || SvTRUE(setting);
    IV size       = fetch_iv(aTHX_ self, "read_size");

    if (size < 0 || fetch(aTHX_ self, "invalid_state")) return -1;
    if (!size) size = 65536;    /* the default of read_size() */

    for (;;) {
        SV *rh, *buf;
        IO *io;
        int fd;
        ssize_t got;

        /* A signal handler can close this pipe or read from it, so look up the
         * handle and the buffer after this. */
        PERL_ASYNC_CHECK();
        rh = fetch(aTHX_ self, "rh");
        if (!rh) return -1;
        if (truthy(aTHX_ self, "eof")) return 0;

        io = sv_2io(rh);
        fd = PerlIO_fileno(IoIFP(io));
        if (fd < 0) return -1;    /* poll() would ignore it */

        got = wait_readable(fd, blocking);
        if (got == 0) return 0;
        if (got > 0) {
            buf = in_buffer(aTHX_ self);
            got = read(fd, SvGROW(buf, SvCUR(buf) + size + 1) + SvCUR(buf), size);
            if (got > 0) {
                SvCUR_set(buf, SvCUR(buf) + got);
                *SvEND(buf) = '\0';
                /* In taint mode, perl's own reads mark the data like this. */
                if (!(IoFLAGS(io) & IOf_UNTAINT)) SvTAINTED_on(buf);
                return got;
            }
            if (got == 0) store_iv(aTHX_ self, "eof", 1);
            if (got == 0 || errno == EAGAIN || errno == EWOULDBLOCK) return 0;
        }
        if (errno != EINTR) return -1;
    }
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
 * those that start over or arrive without their first part. A signal handler
 * can run there and read from this object, so the part leaves the buffer
 * first. Returns the finished message (new SV) or NULL. */
static SV *pp_assemble(pTHX_ HV *self, header_t *h, SV *buf, const char *data) {
    SV *out = NULL;
    I32 n;
    dSP;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 6);
    PUSHs(self_ref(aTHX_ self));
    mPUSHi(h->pid);
    mPUSHi(h->tid);
    mPUSHu(h->id);
    mPUSHu(h->flags);
    mPUSHs(newSVpvn(data, h->size));
    PUTBACK;
    sv_chop(buf, data + h->size);

    n = call_method("_assemble", G_ARRAY);

    SPAGAIN;
    if (n && SvOK(*(SP - n + 1))) out = newSVsv(*(SP - n + 1));
    SP -= n;
    PUTBACK;
    FREETMPS;
    LEAVE;

    return out;
}

/* Take one part, whose data starts after skip bytes, off the front of the
 * buffer and add the data to the reassembly state, as _assemble does. Returns
 * the finished message (new SV) when this was the last part, else NULL. */
static SV *assemble(pTHX_ HV *self, header_t *h, SV *buf, STRLEN skip) {
    const char *data = SvPVX(buf) + skip;
    HV *state = sub_hash(aTHX_ self, "state");
    SV *bufs_sv = fetch(aTHX_ state, "buffers");
    HV *buffers = (bufs_sv && SvROK(bufs_sv)) ? (HV *)SvRV(bufs_sv) : NULL;
    SV *orphans = fetch(aTHX_ state, "orphans");
    bool cont = (h->flags & SIZE_CONT_FLAG) ? TRUE : FALSE;
    char tag[32];
    int tlen;
    AV *parts;
    SV *acc;

    if (h->id == 0 && !cont && !(buffers && HvUSEDKEYS(buffers))) {
        acc = newSVpvn(data, h->size);
        sv_chop(buf, data + h->size);
        return acc;
    }

    tlen = my_snprintf(tag, sizeof tag, "%ld:%ld", (long)h->pid, (long)h->tid);

    /* A continuation with nothing pending, a first part with something
     * pending, or more of a message whose first part never came. */
    if (cont != (buffers && hv_exists(buffers, tag, tlen))
        || (orphans && SvROK(orphans) && hv_exists((HV *)SvRV(orphans), tag, tlen)))
        return pp_assemble(aTHX_ self, h, buf, data);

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
        if (!last || SvUV(*last) != (UV)h->id + 1) return pp_assemble(aTHX_ self, h, buf, data);
    }
    av_push(parts, newSVuv(h->id));

    acc = *hv_fetch(buffers, tag, tlen, 1);
    if (!SvOK(acc)) sv_setpvs(acc, "");
    sv_catpvn(acc, data, h->size);
    sv_chop(buf, data + h->size);

    if (h->id != 0) return NULL;

    (void)hv_delete(sub_hash(aTHX_ state, "parts"), tag, tlen, G_DISCARD);
    acc = hv_delete(buffers, tag, tlen, 0);
    return SvREFCNT_inc(acc);
}

/* Take one part off the input buffer. Keep in step with _take_part() in
 * Atomic::Pipe. The header stays in the buffer until the whole part is there,
 * so nothing is held in state between calls. Sets *msg (new SV) and *flags
 * when a message completes. PART_NEED_DATA at EOF leaves the reporting of
 * leftover bytes and unfinished messages to the pure-Perl reader. */
static int take_message_part(pTHX_ HV *self, SV **msg, U32 *flags) {
    header_t h;
    SV *buf;

    /* A signal handler can run in fill_buffer() and read from this object, so
     * start over with whatever is in the buffer after it. */
    for (;;) {
        buf = in_buffer(aTHX_ self);
        if (SvCUR(buf) >= PSIZE) {
            parse_header(SvPVX(buf), &h);

            /* Plain mode has no frame marker to find the next part by, so a size
             * no writer could have sent means the stream is misaligned for good. */
            if (h.size > PIPE_BUF - PSIZE)
                throw_invalid(aTHX_ self, form("Impossible message part size %lu, the stream is misaligned", (unsigned long)h.size));

            if (SvCUR(buf) >= PSIZE + h.size) break;
        }

        if (!fill_buffer(aTHX_ self)) return PART_NEED_DATA;
    }

    *msg = assemble(aTHX_ self, &h, buf, PSIZE);

    if (!*msg) return PART_PARTIAL;
    *flags = h.flags;
    return PART_COMPLETE;
}

/* Turn the bytes of a message sent with SIZE_UTF8_FLAG back into the string
 * the writer had, stored as UTF-8 just as it was sent. Keep in step with
 * _mark_utf8() in Atomic::Pipe. */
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
static bool frame_ok(const char *pv, char type) {
    if (type == FRAME_BURST) {
        U32 size = ((U32)(U8)pv[2] << 8) | (U8)pv[3];
        return size + BURST_HEAD <= PIPE_BUF && get_be32(pv + 4) == (size ^ FRAME_CHECK);
    }
    else {
        U32 size;
        Copy(pv + 14, &size, 1, U32);
        return (size & SIZE_MASK) <= PIPE_BUF - MESSAGE_HEAD && get_be32(pv + 18) == header_check(pv + 2);
    }
}

/* Take the frame at the front of the input buffer, as _take_frame does. It
 * starts with FRAME_START. At EOF this never returns TAKE_NEED: a frame cut
 * short returns TAKE_DELEGATE for the pure-Perl reader to report, and a
 * FRAME_START that does not start a frame is line data. */
static int take_frame(pTHX_ HV *self, SV *buf, bool eof, SV *lines, mixed_result_t *res) {
    const char *pv = SvPVX(buf);
    STRLEN have = SvCUR(buf);
    char type = have > 1 ? pv[1] : 0;
    STRLEN head = type == FRAME_BURST ? BURST_HEAD : type == FRAME_MESSAGE ? MESSAGE_HEAD : 0;

    if (head) {
        /* A real frame is one atomic write, so a header cut short at EOF was
         * printed text. */
        if (have < head && !eof) return TAKE_NEED;
        if (have < head || !frame_ok(pv, type)) type = 0;
    }

    if (type == FRAME_BURST) {
        STRLEN size = ((STRLEN)(U8)pv[2] << 8) | (U8)pv[3];
        if (have >= BURST_HEAD + size) {
            res->type  = "burst";
            res->value = sv_2mortal(newSVpvn(pv + BURST_HEAD, size));
            sv_chop(buf, pv + BURST_HEAD + size);
            return TAKE_ITEM;
        }
        return eof ? TAKE_DELEGATE : TAKE_NEED;
    }

    if (type == FRAME_MESSAGE) {
        header_t h;
        parse_header(pv + 2, &h);
        if (have >= MESSAGE_HEAD + h.size) {
            SV *msg = assemble(aTHX_ self, &h, buf, MESSAGE_HEAD);
            if (!msg) return TAKE_PROGRESS;
            mixed_message(aTHX_ sv_2mortal(msg), h.flags, res);
            return TAKE_ITEM;
        }
        return eof ? TAKE_DELEGATE : TAKE_NEED;
    }

    /* Not a frame, or the type byte has not arrived yet. */
    if (have < 2 && !eof) return TAKE_NEED;
    sv_catpvn(lines, pv, 1);
    sv_chop(buf, pv + 1);
    return TAKE_PROGRESS;
}

/* One get_line_burst_or_data() step. Returns TRUE when there is an error to
 * report, which the pure-Perl reader does from the same state. */
static bool mixed_step(pTHX_ HV *self, bool peek_line, bool no_read, mixed_result_t *res) {
    SV *lines = fetch_lv(aTHX_ self, "lines");
    IV nread = 0;

    if (!SvOK(lines)) sv_setpvs(lines, "");

    for (;;) {
        SV *buf;
        STRLEN have;
        IV limit;
        bool eof;

        if (has_errors(aTHX_ self)) return TRUE;

        /* Everything before the next frame is line data. */
        buf = in_buffer(aTHX_ self);
        if (SvCUR(buf)) {
            const char *at = (const char *)memchr(SvPVX(buf), FRAME_START, SvCUR(buf));
            STRLEN n = at ? (STRLEN)(at - SvPVX(buf)) : SvCUR(buf);
            if (n) {
                sv_catpvn(lines, SvPVX(buf), n);
                sv_chop(buf, SvPVX(buf) + n);
            }
        }
        have = SvCUR(buf);
        eof = truthy(aTHX_ self, "eof");

        if (SvCUR(lines)) {
            STRLEN len;
            const char *pv = SvPVbyte(lines, len);
            /* An unfinished line can be long, so start where the last search
             * ended. The object holds that position, because a signal handler
             * can read from it during fill_buffer(). */
            SV *searched = fetch_lv(aTHX_ self, "searched");
            STRLEN i   = SvIOK(searched) ? (STRLEN)SvIVX(searched) : 0;
            STRLEN end = eof && !have ? len : 0;    /* at EOF, the rest is a line */

            while (i < len && pv[i] != '\n' && pv[i] != '\r') i++;

            /* A lone \r at the very end may be the first half of a \r\n split
             * across reads, so wait for the next byte. Not when a frame
             * already follows it, or no more data is coming. */
            if (i < len && (pv[i] == '\n' || i + 1 < len || have || eof)) {
                end = i + 1;
                if (pv[i] == '\r' && end < len && pv[end] == '\n') end++;
            }

            sv_setiv(searched, end ? 0 : (IV)i);
            if (end) {
                res->type  = "line";
                res->value = sv_2mortal(newSVpvn(pv, end));
                sv_chop(lines, SvPVX(lines) + end);
                return FALSE;
            }
        }

        if (have) {
            int got = take_frame(aTHX_ self, buf, eof, lines, res);
            if (got == TAKE_ITEM) return FALSE;
            if (got == TAKE_DELEGATE) return TRUE;
            if (got == TAKE_PROGRESS) continue;
        }

        /* An empty list tells a blocking caller the pipe is at EOF, so only a
         * non-blocking read may stop early. */
        limit = fetch_iv(aTHX_ self, "max_read");
        if (!no_read && (limit <= 0 || nread < limit || !fetch(aTHX_ self, "read_blocking") || truthy(aTHX_ self, "read_blocking"))) {
            IV got = fill_buffer(aTHX_ self);
            nread += got;
            if (got) continue;
        }
        if (has_errors(aTHX_ self)) return TRUE;    /* from a signal handler that read */

        /* At EOF, take_frame and the line code above always make progress. */
        eof = truthy(aTHX_ self, "eof");
        if (eof && (SvCUR(in_buffer(aTHX_ self)) || SvCUR(lines))) continue;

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

void
write_message(self_sv, data_sv = &PL_sv_undef, ...)
        SV *self_sv
        SV *data_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        STRLEN lead, dlen, chunk, parts, p;
        const char *data;
        U32 utf8;
        AV *queue = NULL;
        char frame[PIPE_BUF];
        int fd, pid, thread;

        SvGETMAGIC(data_sv);
        if (!SvOK(data_sv)) croak("write_message requires a defined message");

        /* tid() may call into Perl, where a signal handler can change the
         * caller's string, so it runs before the string is read. Send the bytes
         * the string is stored as, and flag a UTF-8 string so the reader can
         * hand back the same string. */
        thread = tid(aTHX);
        data   = SvPV_nomg(data_sv, dlen);
        utf8   = SvUTF8(data_sv);

        /* A handler, or the code behind an object's string, can also close the
         * pipe, queue output or fork, so look at all of that now. Nothing below
         * runs Perl code until every frame is sent or queued. */
        if (has_queue(aTHX_ self)) {
            ST(1) = newSVpvn_flags(data, dlen, SVs_TEMP | utf8);
            XSRETURN(delegate(aTHX_ self, &ST(0), 2, "_pp_write_message", GIMME_V));
        }

        fd    = write_fd(aTHX_ self);
        pid   = (int)getpid();
        lead  = truthy(aTHX_ self, "mixed_data_mode") ? 2 : 0;
        chunk = PIPE_BUF - (lead ? MESSAGE_HEAD : PSIZE);
        parts = dlen / chunk + ((dlen % chunk) ? 1 : 0);
        if (!parts) parts = 1;    /* an empty message is still one part */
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
            tail[1] = (U32)size | (utf8 ? SIZE_UTF8_FLAG : 0) | (p ? SIZE_CONT_FLAG : 0);    /* all but the first part */

            Copy(head, at, 8, char);                at += 8;
            Copy(tail, at, 8, char);                at += 8;
            if (lead) {
                put_be32(at, header_check(frame + lead));
                at += 4;
            }
            Copy(data + p * chunk, at, size, char); at += size;

            if (!queue && !write_frame(aTHX_ self, fd, frame, at - frame)) queue = out_queue(aTHX_ self, thread);
            if (queue) av_push(queue, newSVpvn(frame, at - frame));
        }

        if (queue) flush_queue(aTHX_ self);

        SP = PL_stack_base + ax - 1;
        XPUSHs(sv_2mortal(newSVuv(parts)));
    }

void
write_burst(self_sv, data_sv = &PL_sv_undef, ...)
        SV *self_sv
        SV *data_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        bool mixed = truthy(aTHX_ self, "mixed_data_mode");
        STRLEN dlen;
        const char *data;
        char frame[PIPE_BUF];
        int fd, thread;

        SvGETMAGIC(data_sv);
        if (!SvOK(data_sv)) croak("write_burst requires defined data");

        /* The stored bytes, as they are. A burst has no header to mark UTF-8.
         * The comments in write_message() explain the order. */
        thread = tid(aTHX);
        data   = SvPV_nomg(data_sv, dlen);
        if (mixed ? dlen > MAX_BURST || dlen + BURST_HEAD > PIPE_BUF : dlen > PIPE_BUF) XSRETURN_UNDEF;
        if (has_queue(aTHX_ self)) {
            ST(1) = newSVpvn_flags(data, dlen, SVs_TEMP | SvUTF8(data_sv));
            XSRETURN(delegate(aTHX_ self, &ST(0), 2, "_pp_write_burst", GIMME_V));
        }

        fd = write_fd(aTHX_ self);
        if (mixed) {
            frame[0] = FRAME_START;
            frame[1] = FRAME_BURST;
            frame[2] = (char)(dlen >> 8);
            frame[3] = (char)(dlen & 0xFF);
            put_be32(frame + 4, (U32)dlen ^ FRAME_CHECK);
            Copy(data, frame + BURST_HEAD, dlen, char);
            data = frame;
            dlen += BURST_HEAD;
        }

        /* An empty plain burst sends nothing. */
        if (dlen && !write_frame(aTHX_ self, fd, data, dlen)) {
            av_push(out_queue(aTHX_ self, thread), newSVpvn(data, dlen));
            flush_queue(aTHX_ self);
        }

        SP = PL_stack_base + ax - 1;
        XPUSHs(sv_2mortal(newSViv(1)));
    }

void
fill_buffer(self_sv, ...)
        SV *self_sv
    PPCODE:
    {
        HV *self = self_hash(aTHX_ self_sv);
        IV got   = read_pipe(aTHX_ self);
        if (got < 0) XSRETURN(delegate(aTHX_ self, &ST(0), items, "_pp_fill_buffer", GIMME_V));
        XSRETURN_IV(got);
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
        if (truthy(aTHX_ self, "mixed_data_mode"))
            croak("read_message cannot be used in mixed_data_mode, use get_line_burst_or_data() instead");

        /* The pure-Perl reader reports errors, and at EOF any leftover bytes
         * and unfinished messages, from the same state. */
        if (param_true(aTHX_ &ST(0), items, "debug") || has_errors(aTHX_ self))
            XSRETURN(delegate(aTHX_ self, &ST(0), items, "_pp_read_message", GIMME_V));

        do {
            got = take_message_part(aTHX_ self, &msg, &flags);
            if (got == PART_PARTIAL && has_errors(aTHX_ self))
                XSRETURN(delegate(aTHX_ self, &ST(0), items, "_pp_read_message", GIMME_V));
        } while (got == PART_PARTIAL);

        if (got == PART_NEED_DATA) {
            if (truthy(aTHX_ self, "eof") || has_errors(aTHX_ self))
                XSRETURN(delegate(aTHX_ self, &ST(0), items, "_pp_read_message", GIMME_V));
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
        bool peek_line = param_true(aTHX_ &ST(0), items, "peek_line");
        bool no_read   = param_true(aTHX_ &ST(0), items, "no_read");
        mixed_result_t res = { NULL, NULL };

        if (!fetch(aTHX_ self, "rh")) croak("Not a read handle");
        if (!truthy(aTHX_ self, "mixed_data_mode")) croak("Not in mixed_data_mode, use read_message() instead");

        if (mixed_step(aTHX_ self, peek_line, no_read, &res))
            XSRETURN(delegate(aTHX_ self, &ST(0), items, "_pp_get_line_burst_or_data", GIMME_V));

        SP = PL_stack_base + ax - 1;
        if (res.type) {
            XPUSHs(sv_2mortal(newSVpv(res.type, 0)));
            XPUSHs(res.value);
        }
    }
