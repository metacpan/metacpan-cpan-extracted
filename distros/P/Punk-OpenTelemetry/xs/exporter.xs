MODULE = Punk::OpenTelemetry    PACKAGE = Punk::OpenTelemetry::Exporter

PROTOTYPES: DISABLE

# new(%opt): endpoint, endpoints, protocol, headers, timeout, compression,
# max_retries, ua. The object is a blessed HASH with exactly those keys plus
# `stats`, because they are part of the interface - an application reads
# $e->{protocol} and bumps $e->{stats}{dropped}.
SV *
new(class, ...)
        SV *class
    CODE:
    {
        HV *self = newHV();
        HV *args = newHV();
        SV *proto, *ua, *tmo;
        const char *cls = (SvROK(class) && SvOBJECT(SvRV(class)))
                        ? HvNAME(SvSTASH(SvRV(class))) : SvPV_nolen(class);
        int i;
        /* Both are mortal while new() runs, so a croak below (an unknown
         * protocol, a gRPC endpoint that cannot work) leaks neither. The
         * blessed reference at the end takes its own count on self. */
        sv_2mortal((SV *)self);
        sv_2mortal((SV *)args);
        if ((items - 1) % 2)
            croak("Punk::OpenTelemetry::Exporter::new: odd number of options");
        for (i = 1; i + 1 < items; i += 2) {
            STRLEN kl;
            const char *k = SvPV_const(ST(i), kl);
            (void)hv_store(args, k, (I32)kl, newSVsv(ST(i + 1)), 0);
        }

        proto = otel_h(aTHX_ args, "protocol");
        if (!proto) proto = sv_2mortal(newSVpvs("http/protobuf"));
        {
            STRLEN pl;
            const char *pp = SvPV_const(proto, pl);
            if (!otel_exp_content_type(pp, pl))
                croak("Punk::OpenTelemetry::Exporter: unknown protocol '%s' "
                      "(http/protobuf, http/json or grpc)\n", pp);

            /* A gRPC endpoint is vetted now rather than at the first export.
             * One gRPC cannot use, plain http:// or one with a path, would
             * otherwise fail every batch at the collector with an error
             * about HTTP/1.1 that points at nothing in the configuration. */
            if (pl == 4 && memEQ(pp, "grpc", 4)) {
                HV *eps = otel_h_hv(aTHX_ args, "endpoints");
                otel_grpc_vet_endpoint(aTHX_ otel_h(aTHX_ args, "endpoint"),
                                       "the endpoint");
                if (eps) {
                    static const char *sig[] = { "traces", "metrics", "logs" };
                    int i;
                    for (i = 0; i < 3; i++) {
                        SV **e = hv_fetch(eps, sig[i], (I32)strlen(sig[i]), 0);
                        if (e && *e) {
                            char what[40];
                            snprintf(what, sizeof what, "the %s endpoint", sig[i]);
                            otel_grpc_vet_endpoint(aTHX_ *e, what);
                        }
                    }
                }
            }
        }

        (void)hv_stores(self, "endpoint",
            (tmo = otel_h(aTHX_ args, "endpoint")) ? newSVsv(tmo) : newSV(0));
        (void)hv_stores(self, "endpoints",
            otel_h_hv(aTHX_ args, "endpoints")
                ? newSVsv(*hv_fetchs(args, "endpoints", 0))
                : newRV_noinc((SV *)newHV()));
        (void)hv_stores(self, "protocol", newSVsv(proto));
        (void)hv_stores(self, "headers",
            otel_h_hv(aTHX_ args, "headers")
                ? newSVsv(*hv_fetchs(args, "headers", 0))
                : newRV_noinc((SV *)newHV()));
        tmo = otel_h(aTHX_ args, "timeout");
        (void)hv_stores(self, "timeout", tmo ? newSVsv(tmo) : newSViv(10));
        (void)hv_stores(self, "compression",
            (tmo = otel_h(aTHX_ args, "compression")) ? newSVsv(tmo)
                                                      : newSVpvs("none"));
        tmo = otel_h(aTHX_ args, "max_retries");
        (void)hv_stores(self, "max_retries", tmo ? newSVsv(tmo) : newSViv(5));

        {   /* what happened, so a telemetry layer can report its own losses -
             * one that cannot is asking to be trusted for no reason */
            HV *st = newHV();
            (void)hv_stores(st, "exported", newSViv(0));
            (void)hv_stores(st, "rejected", newSViv(0));
            (void)hv_stores(st, "dropped",  newSViv(0));
            (void)hv_stores(st, "failures", newSViv(0));
            (void)hv_stores(st, "retries",  newSViv(0));
            (void)hv_stores(st, "partial",  newSViv(0));
            (void)hv_stores(self, "stats", newRV_noinc((SV *)st));
        }

        ua = otel_h(aTHX_ args, "ua");
        if (ua) (void)hv_stores(self, "ua", newSVsv(ua));
        else {
            dSP; int count; SV *made = NULL;
            SV *t = otel_h(aTHX_ self, "timeout");
            /* Fetch has to be LOADED before it can be called. It is a runtime
             * prerequisite of this dist rather than a compile-time one, so
             * nothing else has necessarily pulled it in, and a caller who
             * passed no `ua` is precisely the caller who did not think about
             * the HTTP client at all. Failing here with "can't locate method
             * new via package Fetch" sends them looking for a typo. */
            eval_pv("require Fetch;", FALSE);
            SPAGAIN;
            ENTER; SAVETMPS;
            PUSHMARK(SP); EXTEND(SP, 3);
            PUSHs(sv_2mortal(newSVpvs("Fetch")));
            PUSHs(sv_2mortal(newSVpvs("timeout")));
            PUSHs(t ? t : sv_2mortal(newSViv(10)));
            PUTBACK;
            count = call_method("new", G_SCALAR | G_EVAL);
            SPAGAIN;
            if (!SvTRUE(ERRSV) && count > 0) made = newSVsv(POPs);
            else if (count > 0) (void)POPs;
            PUTBACK; FREETMPS; LEAVE;
            if (!made)
                croak("Punk::OpenTelemetry::Exporter: no `ua` given and "
                      "Fetch->new failed: %" SVf, SVfARG(ERRSV));
            (void)hv_stores(self, "ua", made);
        }

        RETVAL = sv_bless(newRV_inc((SV *)self), gv_stashpv(cls, GV_ADD));
    }
    OUTPUT:
        RETVAL

# stats(): a COPY of the counters, so a caller cannot edit the live hash by
# accident - and so a snapshot taken now still reads the same later.
SV *
stats(self)
        SV *self
    CODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        HV *st = h ? otel_h_hv(aTHX_ h, "stats") : NULL;
        HV *out = newHV();
        if (st) {
            HE *e;
            hv_iterinit(st);
            while ((e = hv_iternext(st))) {
                STRLEN kl;
                const char *k = HePV(e, kl);
                (void)hv_store(out, k, (I32)kl, newSVsv(HeVAL(e)), 0);
            }
        }
        RETVAL = newRV_noinc((SV *)out);
    }
    OUTPUT:
        RETVAL

# _endpoint_for($signal): the URL to post this signal to, or undef.
SV *
_endpoint_for(self, signal)
        SV *self
        SV *signal
    CODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        SV *u = h ? otel_exp_endpoint_for(aTHX_ h, signal) : NULL;
        if (!u) XSRETURN_UNDEF;
        RETVAL = newSVsv(u);
    }
    OUTPUT:
        RETVAL

# _classify($status, $headers, $body) -> ($verdict, $detail)
#
#   ok        - accepted in full
#   partial   - accepted, but some of it was rejected. NOT a failure and NOT
#               retryable; the count has to be surfaced or data disappears
#               while every dashboard stays green.
#   retry     - a transient refusal; detail is the Retry-After seconds, if any
#   permanent - a refusal that will not improve by being repeated
void
_classify(self, status, headers = &PL_sv_undef, body = &PL_sv_undef)
        SV *self
        SV *status
        SV *headers
        SV *body
    PPCODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        SV *detail;
        const char *v;
        if (!h) croak("Punk::OpenTelemetry::Exporter::_classify: not an exporter");
        v = otel_exp_classify_http(aTHX_ h, status, headers, body, &detail);
        EXTEND(SP, 2);
        mPUSHp(v, strlen(v));
        PUSHs(detail ? detail : &PL_sv_undef);
        XSRETURN(2);
    }

# _classify_response($res) -> ($verdict, $detail), whatever the protocol.
#
# The plugin calls this with the agent's whole response, a Fetch::Response,
# or with undef when the request itself failed. For OTLP/HTTP it is _classify
# applied to the response's status, headers and body. OTLP/gRPC has to read
# the whole response, since its status is in the trailers and the HTTP status
# is 200 for a failed call as much as a successful one.
void
_classify_response(self, res = &PL_sv_undef)
        SV *self
        SV *res
    PPCODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        SV *detail = NULL;
        const char *v;
        if (!h) croak("Punk::OpenTelemetry::Exporter::_classify_response: not an exporter");
        if (!SvROK(res) || SvTYPE(SvRV(res)) != SVt_PVHV)
            v = "retry";                     /* no response: the transport failed */
        else if (otel_exp_is_grpc(aTHX_ h))
            v = otel_grpc_export_verdict(aTHX_ res, &detail);
        else {
            HV *rh = (HV *)SvRV(res);
            SV **st = hv_fetchs(rh, "status", 0);
            SV **hd = hv_fetchs(rh, "headers", 0);
            SV **bd = hv_fetchs(rh, "content", 0);
            v = otel_exp_classify_http(aTHX_ h, st ? *st : NULL,
                                       hd ? *hd : &PL_sv_undef,
                                       bd ? *bd : &PL_sv_undef, &detail);
        }
        EXTEND(SP, 2);
        mPUSHp(v, strlen(v));
        PUSHs(detail ? detail : &PL_sv_undef);
        XSRETURN(2);
    }

# backoff($attempt, $retry_after): the delay before this attempt. Pure, so the
# policy is tested directly rather than inferred from timings.
NV
backoff(self, attempt, retry_after = &PL_sv_undef)
        SV *self
        IV attempt
        SV *retry_after
    CODE:
        PERL_UNUSED_VAR(self);
        RETVAL = otel_exp_backoff(aTHX_ attempt, retry_after);
    OUTPUT:
        RETVAL

# _retry_after($headers): exposed so the header parse is tested on its own
# rather than only through a 503.
SV *
_retry_after(headers)
        SV *headers
    CODE:
    {
        SV *v = otel_exp_retry_after(aTHX_ headers);
        if (!v) XSRETURN_UNDEF;
        RETVAL = newSVsv(v);
    }
    OUTPUT:
        RETVAL

# _parse_partial($bytes) / _parse_partial_json($bytes)
SV *
_parse_partial(body)
        SV *body
    CODE:
    {
        SV *p = otel_exp_parse_partial(aTHX_ body);
        if (!p) XSRETURN_UNDEF;
        RETVAL = newSVsv(p);
    }
    OUTPUT:
        RETVAL

SV *
_parse_partial_json(body)
        SV *body
    CODE:
    {
        SV *p = otel_exp_parse_partial_json(aTHX_ body);
        if (!p) XSRETURN_UNDEF;
        RETVAL = newSVsv(p);
    }
    OUTPUT:
        RETVAL

# encode($signal, $payload): the payload as bytes for the configured protocol.
SV *
encode(self, signal, payload)
        SV *self
        SV *signal
        SV *payload
    CODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        STRLEN sl;
        const char *sp = SvOK(signal) ? SvPV_const(signal, sl) : "";
        if (!SvOK(signal)) sl = 0;
        int is_traces  = (sl == 6 && memEQ(sp, "traces",  6));
        int is_metrics = (sl == 7 && memEQ(sp, "metrics", 7));
        int is_logs    = (sl == 4 && memEQ(sp, "logs",    4));

        if (!h) croak("Punk::OpenTelemetry::Exporter::encode: not an exporter");
        if (!(is_traces || is_metrics || is_logs))
            croak("Punk::OpenTelemetry::Exporter: unknown signal '%.*s' - "
                  "traces, metrics and logs exist\n", (int)sl, sp);
        if (!(payload && SvROK(payload) && SvTYPE(SvRV(payload)) == SVt_PVHV))
            croak("Punk::OpenTelemetry::Exporter::encode: "
                  "expected a hashref payload");
        if (otel_exp_is_json(aTHX_ h)) {
            frj_opts o;
            SV *tree;
            /* Only traces have a JSON rendering. Refused by NAME rather than
             * silently sent as protobuf under a JSON content type, which
             * would be a body the far side cannot parse and an error message
             * blaming the receiver. */
            if (!is_traces)
                croak("Punk::OpenTelemetry::Exporter: %.*s over OTLP/JSON is "
                      "not implemented - use http/protobuf for this signal\n",
                      (int)sl, sp);
            Zero(&o, 1, frj_opts);
            o.sort_keys = 1;      /* same reason as Encode::traces_json */
            tree = sv_2mortal(otel_json_traces_sv(aTHX_ (HV *)SvRV(payload)));
            RETVAL = otel_frj(aTHX)->encode(aTHX_ tree, &o);
        }
        else if (is_metrics) RETVAL = otel_encode_metrics(aTHX_ (HV *)SvRV(payload));
        else if (is_logs)    RETVAL = otel_encode_logs(aTHX_ (HV *)SvRV(payload));
        else                 RETVAL = otel_encode_traces(aTHX_ (HV *)SvRV(payload));
    }
    OUTPUT:
        RETVAL

# _attempt($signal, $bytes): one POST, over whichever protocol the exporter
# was built for. Returns the ua's future, or undef when no endpoint is
# configured for the signal. The two paths are otel_http_post and
# otel_grpc_post, which send the same message with different framing.
SV *
_attempt(self, signal, bytes)
        SV *self
        SV *signal
        SV *bytes
    CODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        SV *f;
        if (!h) croak("Punk::OpenTelemetry::Exporter::_attempt: not an exporter");
        f = otel_exp_is_grpc(aTHX_ h) ? otel_grpc_post(aTHX_ h, signal, bytes)
                                      : otel_http_post(aTHX_ h, signal, bytes);
        if (!f) XSRETURN_UNDEF;
        RETVAL = f;
    }
    OUTPUT:
        RETVAL

# _sleep($secs, $cb): wait, then call back. On a loop that can time (Fetch's
# adapters) this parks; with no loop it blocks, which is the honest thing for a
# retry in a script. Returns 1 when it parked, 0 when it blocked.
IV
_sleep(self, secs, cb)
        SV *self
        NV secs
        SV *cb
    CODE:
    {
        HV *h = otel_hv_of(aTHX_ self);
        SV *ua = h ? otel_h(aTHX_ h, "ua") : NULL;
        SV *loop = NULL;
        RETVAL = 0;
        if (ua) {
            dSP; int count;
            ENTER; SAVETMPS;
            PUSHMARK(SP); EXTEND(SP, 1); PUSHs(ua); PUTBACK;
            count = call_method("loop", G_SCALAR | G_EVAL);
            SPAGAIN;
            if (!SvTRUE(ERRSV) && count > 0) { SV *l = POPs; if (SvOK(l)) loop = newSVsv(l); }
            else if (count > 0) (void)POPs;
            PUTBACK; FREETMPS; LEAVE;
        }
        if (loop) sv_2mortal(loop);
        if (loop && SvROK(loop) && SvOBJECT(SvRV(loop))
            && gv_fetchmethod_autoload(SvSTASH(SvRV(loop)), "_ft_timer", 0)) {
            dSP;
            ENTER; SAVETMPS;
            PUSHMARK(SP); EXTEND(SP, 3);
            PUSHs(loop);
            PUSHs(sv_2mortal(newSVnv(secs)));
            PUSHs(cb);
            PUTBACK;
            (void)call_method("_ft_timer", G_VOID | G_DISCARD);
            SPAGAIN; PUTBACK; FREETMPS; LEAVE;
            RETVAL = 1;
        }
        else {
            dSP;
            {   /* select undef,undef,undef,$secs - the same blocking wait */
                struct timeval tv;
                NV s = secs > 0 ? secs : 0;
                tv.tv_sec  = (long)s;
                tv.tv_usec = (long)((s - (NV)tv.tv_sec) * 1000000.0);
                PerlSock_select(0, NULL, NULL, NULL, &tv);
            }
            ENTER; SAVETMPS;
            PUSHMARK(SP); PUTBACK;
            (void)call_sv(cb, G_VOID | G_DISCARD);
            SPAGAIN; PUTBACK; FREETMPS; LEAVE;
        }
    }
    OUTPUT:
        RETVAL
