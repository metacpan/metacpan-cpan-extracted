/* otel_grpc.h - OTLP over gRPC.
 *
 * gRPC is not a framework here and is not a dependency. OTLP/gRPC is a narrow,
 * fixed use of HTTP/2 that can be implemented directly:
 *
 *   - POST over HTTP/2 to one fixed path per signal
 *   - content-type: application/grpc+proto, te: trailers
 *   - the body is LENGTH-PREFIXED FRAMES: one byte compressed flag, four
 *     bytes big-endian length, then the protobuf message from phase 2
 *   - the response is the same framing, and then the part that catches people
 *
 * THE STATUS IS IN THE TRAILERS.
 *
 * A gRPC call returns HTTP 200 even when it fails. The real outcome is in the
 * HTTP/2 trailing headers: `grpc-status` (a number) and `grpc-message`. A
 * transport that reads the HTTP status and stops will report every failure as
 * a success - which is worse than not implementing gRPC at all, because it
 * looks like it works.
 *
 * This needs Fetch 0.15 or newer. Before it, Fetch's HTTP/2 header callback
 * filtered to NGHTTP2_HCAT_RESPONSE and discarded trailers - which arrive as
 * a second HEADERS frame, category NGHTTP2_HCAT_HEADERS - so there was no
 * grpc-status to read and a client could only ever report success. Fetch now
 * captures them and exposes $res->trailers.
 */

#ifndef OTEL_GRPC_H
#define OTEL_GRPC_H

/* gRPC status codes. The names matter because grpc-message is free text and
 * the code is the only thing worth branching on. */
#define GRPC_OK                  0
#define GRPC_CANCELLED           1
#define GRPC_UNKNOWN             2
#define GRPC_INVALID_ARGUMENT    3
#define GRPC_DEADLINE_EXCEEDED   4
#define GRPC_NOT_FOUND           5
#define GRPC_ALREADY_EXISTS      6
#define GRPC_PERMISSION_DENIED   7
#define GRPC_RESOURCE_EXHAUSTED  8
#define GRPC_FAILED_PRECONDITION 9
#define GRPC_ABORTED            10
#define GRPC_OUT_OF_RANGE       11
#define GRPC_UNIMPLEMENTED      12
#define GRPC_INTERNAL           13
#define GRPC_UNAVAILABLE        14
#define GRPC_DATA_LOSS          15
#define GRPC_UNAUTHENTICATED    16

/* The OTLP spec's retryable set.
 *
 * RESOURCE_EXHAUSTED is the odd one: it is retryable ONLY when the server
 * sent RetryInfo in the details. Without it, the server is saying "you are
 * over quota", and retrying a quota refusal on a timer is how a client turns
 * its own rate limit into an outage. */
static int otel_grpc_retryable(int code, int has_retry_info) {
    switch (code) {
        case GRPC_CANCELLED:
        case GRPC_DEADLINE_EXCEEDED:
        case GRPC_ABORTED:
        case GRPC_OUT_OF_RANGE:
        case GRPC_UNAVAILABLE:
        case GRPC_DATA_LOSS:
            return 1;
        case GRPC_RESOURCE_EXHAUSTED:
            return has_retry_info ? 1 : 0;
        default:
            return 0;
    }
}

/* The service path for a signal. Fixed, and part of the protocol rather than
 * configuration - a gRPC endpoint is a host and port, and the path is derived
 * from the proto package and method. */
static const char *otel_grpc_path(const char *signal) {
    if (strEQ(signal, "traces"))
        return "/opentelemetry.proto.collector.trace.v1.TraceService/Export";
    if (strEQ(signal, "metrics"))
        return "/opentelemetry.proto.collector.metrics.v1.MetricsService/Export";
    if (strEQ(signal, "logs"))
        return "/opentelemetry.proto.collector.logs.v1.LogsService/Export";
    return NULL;
}

/* ---- message framing ---------------------------------------------------- *
 *
 *   byte 0      compressed flag (0 or 1)
 *   bytes 1..4  message length, BIG-endian
 *   bytes 5..   the protobuf message
 *
 * Big-endian, unlike every other length in this dist, which are protobuf
 * varints or little-endian fixed64. Getting the byte order wrong here
 * produces a length in the billions and a peer that closes the stream. */
static SV *otel_grpc_frame(pTHX_ SV *msg, int compressed) {
    STRLEN len;
    const char *p = SvPV_const(msg, len);
    SV *out = newSV(len + 5);
    char *d;
    SvPOK_on(out);
    d = SvPVX(out);
    d[0] = (char)(compressed ? 1 : 0);
    d[1] = (char)((len >> 24) & 0xff);
    d[2] = (char)((len >> 16) & 0xff);
    d[3] = (char)((len >>  8) & 0xff);
    d[4] = (char)( len        & 0xff);
    Copy(p, d + 5, len, char);
    SvCUR_set(out, len + 5);
    d[len + 5] = '\0';
    return out;
}

/* Read one frame. Returns 1 and fills *body / *blen / *compressed, or 0 when
 * the buffer does not hold a whole frame yet - which is not an error, only
 * "not yet". A length that would run past the buffer is treated the same way
 * rather than trusted, because it arrived over a network. */
static int otel_grpc_unframe(const char *buf, STRLEN len, const char **body,
                             STRLEN *blen, int *compressed, STRLEN *consumed) {
    U32 n;
    if (!buf || len < 5) return 0;
    n = ((U32)(unsigned char)buf[1] << 24)
      | ((U32)(unsigned char)buf[2] << 16)
      | ((U32)(unsigned char)buf[3] <<  8)
      |  (U32)(unsigned char)buf[4];
    if (len < (STRLEN)n + 5) return 0;
    if (compressed) *compressed = buf[0] ? 1 : 0;
    if (body)  *body  = buf + 5;
    if (blen)  *blen  = (STRLEN)n;
    if (consumed) *consumed = (STRLEN)n + 5;
    return 1;
}

/* ---- RetryInfo ---------------------------------------------------------- *
 * grpc-status-details-bin carries a base64 google.rpc.Status whose details
 * hold a RetryInfo { retry_delay: Duration { seconds, nanos } }. When the
 * server names a delay, it wins over any computed backoff: it knows when it
 * will be ready and the client does not. */

static int otel_b64_val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+' || c == '-') return 62;      /* URL-safe alphabet too: the */
    if (c == '/' || c == '_') return 63;      /* header is base64url in practice */
    return -1;
}

static STRLEN otel_b64_decode(const char *s, STRLEN len, char *out,
                              STRLEN cap) {
    STRLEN i, o = 0;
    int acc = 0, bits = 0;
    for (i = 0; i < len; i++) {
        int v;
        if (s[i] == '=' || s[i] == '\n' || s[i] == '\r') continue;
        v = otel_b64_val(s[i]);
        if (v < 0) return 0;                  /* not base64: no details */
        acc = (acc << 6) | v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (o >= cap) return 0;
            out[o++] = (char)((acc >> bits) & 0xff);
        }
    }
    return o;
}

#define OTEL_GRPC_DETAILS_MAX 1024

/* Find a RetryInfo delay in a grpc-status-details-bin value. Returns the
 * delay in seconds, or -1 for none.
 *
 * This walks the protobuf generically rather than decoding google.rpc.Status
 * properly: Status.details is an Any, whose type_url identifies RetryInfo and
 * whose value holds the Duration. Walking for the shape is enough to answer
 * the only question being asked - "did the server name a delay" - and avoids
 * a second protobuf reader in a dist whose encoder is deliberately one-way. */
static double otel_grpc_retry_after(const char *b64, STRLEN len) {
    char buf[OTEL_GRPC_DETAILS_MAX];
    STRLEN n, pos = 0;
    if (!b64 || !len) return -1;
    n = otel_b64_decode(b64, len, buf, sizeof buf);
    if (!n) return -1;

    /* look for the Any whose type_url mentions RetryInfo, then read the
     * Duration inside its value */
    while (pos + 1 < n) {
        if ((STRLEN)(pos + 9) <= n && memEQ(buf + pos, "RetryInfo", 9)) {
            STRLEN q = pos + 9;
            double secs = -1;
            /* the Duration follows within the same Any value; its seconds is
             * field 1 varint, nanos field 2 varint */
            while (q + 1 < n && q < pos + 64) {
                unsigned char tag = (unsigned char)buf[q];
                if ((tag >> 3) == 1 && (tag & 7) == 0) {
                    UV v = 0;
                    int shift = 0;
                    q++;
                    while (q < n) {
                        unsigned char b = (unsigned char)buf[q++];
                        v |= (UV)(b & 0x7f) << shift;
                        if (!(b & 0x80)) break;
                        shift += 7;
                        if (shift > 56) break;
                    }
                    secs = (double)v;
                    break;
                }
                q++;
            }
            return secs >= 0 ? secs : 0;   /* named, even if zero seconds */
        }
        pos++;
    }
    return -1;
}

/* ---- the classification a caller acts on -------------------------------- *
 * Mirrors the HTTP transport's verdicts so a caller branches once:
 *   0 ok, 1 retry, 2 permanent
 *
 * `have_status` is 0 when no grpc-status trailer was seen at all. That is NOT
 * success: it means the stream ended without the server saying how it went,
 * which is a transport failure and is retryable. Treating a missing status as
 * OK is the specific bug that makes a broken gRPC client look healthy. */
static int otel_grpc_verdict(int have_status, int code, int has_retry_info) {
    if (!have_status) return 1;
    if (code == GRPC_OK) return 0;
    return otel_grpc_retryable(code, has_retry_info) ? 1 : 2;
}

/* ASCII equality without regard to case, over n bytes. Perl's foldEQ would
 * serve, but it arrived in 5.14 and this dist builds on 5.10. */
static int otel_eq_nocase(const char *a, const char *b, I32 n) {
    I32 i;
    for (i = 0; i < n; i++)
        if (toLOWER((unsigned char)a[i]) != toLOWER((unsigned char)b[i])) return 0;
    return 1;
}

/* ---- reading the status off a response ---------------------------------- *
 *
 * Fetch 0.15 exposes HTTP/2 trailers as $res->trailers
 *
 * TWO PLACES TO LOOK, and both are normal:
 *
 *   - the TRAILERS, for an ordinary call: HEADERS, then DATA, then a second
 *     HEADERS carrying grpc-status.
 *   - the response HEADERS, for a TRAILERS-ONLY response: a server that fails
 *     before producing a body sends ONE HEADERS frame with :status, the
 *     grpc-status and END_STREAM, and no DATA at all. nghttp2 reports that
 *     first frame as HCAT_RESPONSE, so the status lands in the ordinary
 *     header list. A client that only looked at trailers would see no status
 *     and - if it treated that as success - would report every fast failure
 *     as a successful export.
 *
 * Found nowhere is NOT success; see otel_grpc_verdict. */
static SV *otel_grpc_hdr(pTHX_ SV *list, const char *want, STRLEN wlen) {
    AV *av;
    SSize_t i, n;
    if (!list || !SvROK(list) || SvTYPE(SvRV(list)) != SVt_PVAV) return NULL;
    av = (AV *)SvRV(list);
    n = av_len(av) + 1;
    for (i = 0; i + 1 < n; i += 2) {
        SV **k = av_fetch(av, i, 0);
        STRLEN kl;
        const char *ks;
        if (!(k && *k)) continue;
        ks = SvPV_const(*k, kl);
        /* Matched without regard to case. HTTP/2 lowercases names, but an
         * HTTP/1.1 trailer section arrives in the server's own case, and
         * field names are case-insensitive on every transport anyway. */
        if (kl == wlen && otel_eq_nocase(ks, want, (I32)wlen)) {
            SV **v = av_fetch(av, i + 1, 0);
            return (v && *v) ? *v : NULL;
        }
    }
    return NULL;
}

/* Pull one named field from a response, looking in the trailers first and
 * then the headers. `res` is a Fetch::Response or the raw simple_response
 * hash; both are hashes with `headers` and possibly `trailers`. */
static SV *otel_grpc_field(pTHX_ SV *res, const char *want, STRLEN wlen) {
    HV *h;
    SV **e;
    SV *found;
    if (!res || !SvROK(res) || SvTYPE(SvRV(res)) != SVt_PVHV) return NULL;
    h = (HV *)SvRV(res);
    e = hv_fetchs(h, "trailers", 0);
    if (e && *e) {
        found = otel_grpc_hdr(aTHX_ *e, want, wlen);
        if (found) return found;
    }
    e = hv_fetchs(h, "headers", 0);
    if (e && *e) return otel_grpc_hdr(aTHX_ *e, want, wlen);
    return NULL;
}

/* ---- an HTTP status and no grpc-status ------------------------------------ *
 *
 * Something in front of the collector answered in HTTP rather than gRPC: an
 * auth gateway with a 401, a load balancer with a 503 and nothing healthy
 * behind it. Such a reply carries no grpc-status, and reading it as "no
 * status, so retry" would retry the 401 until the end of time. The gRPC
 * spec maps HTTP statuses to codes, and that mapping is applied here, but
 * only to a reply with no grpc-status of its own, which always takes
 * precedence. */
static int otel_grpc_code_for_http(IV status) {
    switch (status) {
        case 400: return GRPC_INTERNAL;
        case 401: return GRPC_UNAUTHENTICATED;
        case 403: return GRPC_PERMISSION_DENIED;
        case 404: return GRPC_UNIMPLEMENTED;
        case 429: case 502: case 503: case 504: return GRPC_UNAVAILABLE;
        default:  return GRPC_UNKNOWN;
    }
}

/* A defined slot of a response hash, or NULL. */
static SV *otel_res_slot(pTHX_ SV *res, const char *k, I32 kl) {
    SV **e;
    if (!res || !SvROK(res) || SvTYPE(SvRV(res)) != SVt_PVHV) return NULL;
    e = hv_fetch((HV *)SvRV(res), k, kl, 0);
    return (e && *e && SvOK(*e)) ? *e : NULL;
}

/* The outcome of a gRPC exchange, read once here for both GRPC::classify
 * and the exporter so the two cannot disagree:
 *
 *   1. grpc-status, from the trailers or else the headers (Trailers-Only)
 *   2. with none, an HTTP status other than 200 is mapped to a code.
 *      *mapped is set and *msg names the HTTP status
 *   3. with neither there is no status, which is a retryable failure and
 *      never a success. That covers HTTP 200 with no grpc-status, a stream
 *      the server ended without saying how the call went, and status 0,
 *      an agent's way of reporting that nothing came back at all (Fetch
 *      before 0.30 did that for a reset HTTP/2 stream)
 *
 * *code is -1 when there was no status of either kind. *after is the delay
 * from RetryInfo, or -1. *msg is borrowed or mortal, or NULL. */
static int otel_grpc_outcome(pTHX_ SV *res, int *code, SV **msg,
                             double *after, int *mapped) {
    SV *st  = otel_grpc_field(aTHX_ res, "grpc-status", 11);
    SV *det = otel_grpc_field(aTHX_ res, "grpc-status-details-bin", 23);
    SV *hs  = otel_res_slot(aTHX_ res, "status", 6);
    int have = (st && SvOK(st)) ? 1 : 0;
    int has_ri = 0;
    *mapped = 0;
    *after  = -1;
    *msg    = otel_grpc_field(aTHX_ res, "grpc-message", 12);
    if (*msg && !SvOK(*msg)) *msg = NULL;
    *code   = have ? (int)SvIV(st) : -1;
    if (det && SvOK(det)) {
        STRLEN dl;
        const char *ds = SvPV_const(det, dl);
        *after = otel_grpc_retry_after(ds, dl);
        has_ri = *after >= 0;
    }
    if (!have && hs) {
        IV h = SvIV(hs);
        if (h != 0 && h != 200) {
            *code   = otel_grpc_code_for_http(h);
            *mapped = 1;
            have    = 1;
            if (!*msg) *msg = sv_2mortal(newSVpvf("HTTP %" IVdf, h));
        }
    }
    return otel_grpc_verdict(have, have ? *code : 0, has_ri);
}

/* ---- the exporter's gRPC path ----------------------------------------------- *
 *
 * Punk::OpenTelemetry::Exporter->new(protocol => 'grpc') sends the message
 * OTLP/HTTP sends. Everything around the message is different. */

/* The offset at which a URL's path starts: the first '/' after "scheme://",
 * or the length when there is no path. */
static STRLEN otel_url_path_start(const char *u, STRLEN l) {
    STRLEN i = 0;
    while (i + 2 < l && !(u[i] == ':' && u[i + 1] == '/' && u[i + 2] == '/')) i++;
    i = (i + 2 < l) ? i + 3 : 0;
    while (i < l && u[i] != '/') i++;
    return i;
}

/* An endpoint gRPC cannot use is refused when the exporter is built, with
 * the reason. Left until the first export it would surface as every batch
 * failing at the collector with a complaint about HTTP/1.1 that points at
 * nothing in the configuration.
 *
 *   The scheme must be https. gRPC is HTTP/2, Fetch negotiates HTTP/2 only
 *   through ALPN in the TLS handshake, and a plain http connection speaks
 *   HTTP/1.1, which a gRPC server turns away.
 *
 *   There must be no path. A gRPC endpoint is scheme://host:port and the
 *   path is the service's own, so a configured one could not be honoured,
 *   and dropping it quietly would send to a place the operator did not
 *   write. A trailing slash does not count as a path. */
static void otel_grpc_vet_endpoint(pTHX_ SV *url, const char *what) {
    STRLEN l, at, j;
    const char *u;
    if (!url || !SvTRUE(url)) return;          /* unset: nothing to check */
    u = SvPV_const(url, l);
    if (!(l >= 8 && otel_eq_nocase(u, "https://", 8)))
        croak("Punk::OpenTelemetry::Exporter: OTLP/gRPC needs an https:// "
              "endpoint, and %s is '%" SVf "'.\n"
              "  gRPC is HTTP/2, and HTTP/2 is negotiated only during the TLS "
              "handshake:\n"
              "  over plain http:// the connection is HTTP/1.1, which a gRPC "
              "server refuses.\n"
              "  Use https://host:4317, or protocol => 'http/protobuf' "
              "(port 4318) for plain http.\n", what, SVfARG(url));
    at = otel_url_path_start(u, l);
    for (j = at; j < l; j++)
        if (u[j] != '/')
            croak("Punk::OpenTelemetry::Exporter: a gRPC endpoint is "
                  "https://host:port, and %s is '%" SVf "'.\n"
                  "  The path is fixed by the protocol (for traces, "
                  "/opentelemetry.proto.collector.trace.v1.TraceService/Export),"
                  "\n  so the one given here could not be honoured.\n",
                  what, SVfARG(url));
}

/* The URL a signal is exported to: its own endpoint when one is configured,
 * otherwise the general one, cut back to scheme://host:port and given the
 * service path. There is no "used as given" here as there is for OTLP/HTTP,
 * since the path is the protocol's and new() refused any other. Mortal, or
 * NULL when nothing is configured or the signal is not one of the three. */
static SV *otel_grpc_url_for(pTHX_ HV *self, SV *signal) {
    const char *path = (signal && SvOK(signal)) ? otel_grpc_path(SvPV_nolen(signal)) : NULL;
    HV *eps;
    SV *base = NULL, *out;
    STRLEN bl;
    const char *bp;
    if (!path) return NULL;
    eps = otel_h_hv(aTHX_ self, "endpoints");
    if (eps) {
        STRLEN sl;
        const char *sp = SvPV_const(signal, sl);
        SV **e = hv_fetch(eps, sp, (I32)sl, 0);
        if (e && *e && SvTRUE(*e)) base = *e;
    }
    if (!base) base = otel_h(aTHX_ self, "endpoint");
    if (!base || !SvTRUE(base)) return NULL;
    bp = SvPV_const(base, bl);
    out = sv_2mortal(newSVpvn(bp, otel_url_path_start(bp, bl)));
    sv_catpv(out, path);
    return out;
}

/* Header names the exporter writes itself. A configured header under one of
 * them would sit beside the exporter's copy and contradict it. */
static int otel_grpc_owns_header(const char *k, STRLEN kl) {
    switch (kl) {
        case 2:  return otel_eq_nocase(k, "te", 2);
        case 12: return otel_eq_nocase(k, "content-type", 12)
                     || otel_eq_nocase(k, "grpc-timeout", 12);
        case 13: return otel_eq_nocase(k, "grpc-encoding", 13);
        case 16: return otel_eq_nocase(k, "content-encoding", 16);
        default: return 0;
    }
}

/* grpc-timeout for the request. A TimeoutValue has at most eight digits, so
 * the deadline goes in milliseconds while that fits and in whole seconds
 * past it. No deadline is sent for a timeout of zero or less. */
static void otel_grpc_push_deadline(pTHX_ AV *hdrs, NV secs) {
    NV ms;
    if (!(secs > 0)) return;
    ms = secs * 1000.0;
    if (ms < 1) ms = 1;
    av_push(hdrs, newSVpvs("grpc-timeout"));
    if (ms <= 99999999.0)
        av_push(hdrs, newSVpvf("%lum", (unsigned long)(ms + 0.5)));
    else
        av_push(hdrs, newSVpvf("%luS", (unsigned long)(secs < 99999999.0 ? secs + 0.5 : 99999999.0)));
}

/* One export over gRPC: the payload in a gRPC frame, POSTed over HTTP/2 to
 * the signal's service path. The agent's future as a new SV, or NULL when
 * no endpoint is configured for the signal. The request carries
 *
 *   content-type: application/grpc+proto
 *   te: trailers           the client's promise to read the trailing
 *                          metadata, which is where the status comes back
 *   grpc-timeout           the exporter's timeout, so the collector can
 *                          abandon a call nobody is waiting for any more
 *   grpc-encoding: gzip    when compressed, together with the frame flag.
 *                          HTTP's content-encoding is never used
 *   the configured headers as metadata, with lowercased names */
static SV *otel_grpc_post(pTHX_ HV *h, SV *signal, SV *bytes) {
    SV *url = otel_grpc_url_for(aTHX_ h, signal);
    SV *ua, *timeout, *message = bytes;
    AV *hdrs;
    HV *extra;
    int compressed = 0;
    if (!url) return NULL;
    ua = otel_h(aTHX_ h, "ua");
    if (!ua) croak("Punk::OpenTelemetry::Exporter::_attempt: no ua");
    if (otel_exp_wants_gzip(aTHX_ h)) {
        SV *gz = otel_exp_gzip(aTHX_ bytes);
        if (gz) { message = gz; compressed = 1; }
    }
    hdrs = (AV *)sv_2mortal((SV *)newAV());
    av_push(hdrs, newSVpvs("content-type"));
    av_push(hdrs, newSVpvs("application/grpc+proto"));
    av_push(hdrs, newSVpvs("te"));
    av_push(hdrs, newSVpvs("trailers"));
    if (compressed) {
        av_push(hdrs, newSVpvs("grpc-encoding"));
        av_push(hdrs, newSVpvs("gzip"));
    }
    timeout = otel_h(aTHX_ h, "timeout");
    otel_grpc_push_deadline(aTHX_ hdrs, timeout ? SvNV(timeout) : 10);
    extra = otel_h_hv(aTHX_ h, "headers");
    if (extra) {
        HE *e;
        hv_iterinit(extra);
        while ((e = hv_iternext(extra))) {
            STRLEN kl, j;
            const char *k = HePV(e, kl);
            SV *name;
            char *lc;
            if (otel_grpc_owns_header(k, kl)) continue;
            name = newSVpvn(k, kl);
            lc = SvPVX(name);
            for (j = 0; j < kl; j++) lc[j] = (char)toLOWER((unsigned char)lc[j]);
            av_push(hdrs, name);
            av_push(hdrs, newSVsv(HeVAL(e)));
        }
    }
    return otel_exp_request(aTHX_ ua, url, hdrs,
                            sv_2mortal(otel_grpc_frame(aTHX_ message, compressed)),
                            timeout);
}

/* The partial-success report in a gRPC response body: the same
 * Export*ServiceResponse that OTLP/HTTP returns, inside one gRPC frame. A
 * compressed frame is inflated first, though a server should not send one
 * to a client that never offered grpc-accept-encoding, and without
 * IO::Uncompress::Gunzip it goes unread. A body that will not parse means
 * no partial success was reported, the same safe reading OTLP/HTTP takes.
 * Mortal, or NULL. */
static SV *otel_grpc_partial_success(pTHX_ SV *res) {
    SV *content = otel_res_slot(aTHX_ res, "content", 7);
    const char *p, *mb;
    STRLEN l, ml, used;
    int compressed = 0;
    SV *message;
    if (!content) return NULL;
    p = SvPV_const(content, l);
    if (!otel_grpc_unframe(p, l, &mb, &ml, &compressed, &used)) return NULL;
    message = sv_2mortal(newSVpvn(mb, ml));
    if (compressed && !(message = otel_exp_gunzip(aTHX_ message))) return NULL;
    return otel_exp_parse_partial(aTHX_ message);
}

/* The verdict on a gRPC export in the words the HTTP side uses, so the
 * plugin has one set of branches: ok, partial, retry or permanent, with
 * *detail as _classify would give it, the partial-success hash or the retry
 * delay. A retry's delay is the server's RetryInfo when it sent one. When
 * the status was mapped from HTTP, that is a proxy answering, and its
 * Retry-After is used instead. */
static const char *otel_grpc_export_verdict(pTHX_ SV *res, SV **detail) {
    int code, mapped, v;
    SV *msg;
    double after;
    *detail = NULL;
    if (!res || !SvROK(res) || SvTYPE(SvRV(res)) != SVt_PVHV) return "retry";
    v = otel_grpc_outcome(aTHX_ res, &code, &msg, &after, &mapped);
    if (v == 0) {
        SV *p = otel_grpc_partial_success(aTHX_ res);
        if (otel_exp_rejected_some(aTHX_ p)) { *detail = p; return "partial"; }
        return "ok";
    }
    if (v == 1) {
        if (after >= 0) *detail = sv_2mortal(newSVnv(after));
        else if (mapped) {
            SV **hd = hv_fetchs((HV *)SvRV(res), "headers", 0);
            *detail = otel_exp_retry_after(aTHX_ hd ? *hd : NULL);
        }
        return "retry";
    }
    return "permanent";
}

#endif /* OTEL_GRPC_H */
