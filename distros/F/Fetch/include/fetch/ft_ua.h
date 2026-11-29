#ifndef FT_UA_H
#define FT_UA_H

/* The Fetch user agent, fully in C. A Fetch object is a blessed IV holding an
 * ft_ua*; new() resolves the event-loop adapter and builds the default header
 * set / cookie jar / connection pool, and request()/get()/... run the HTTP
 * exchange - URL parsing, header merge, cookie application, request
 * serialisation, and redirect following (a Future chain built with the C
 * Future API in ft_future.h). The foreign event-loop adapters stay in Perl;
 * everything else here is C.
 *
 * Included from Fetch.xs after the ft_loop_from_sv / ft_pool_from_sv /
 * ft_obj_can statics it depends on. */

typedef struct {
    SV     *loop;         /* resolved Fetch::Loop adapter */
    /* Hyperman-direct mode (ft_hm.h): set at UA build when `loop` is a
     * Fetch::Loop::Hyperman and Hyperman's C ABI resolved; connections then
     * arm interest/deadlines through the table instead of _ft_arm/_ft_timer.
     * The adapter (held in `loop`) owns the Hyperman::Loop SV, which keeps
     * hm_loop valid for the UA's lifetime. */
    const hm_abi *hm;     /* the resolved table, or NULL */
    void   *hm_loop;      /* opaque Hyperman loop handle */
    SV     *pool;         /* Fetch::_Pool, or NULL when keep_alive is off */
    SV     *headers;      /* default headers, a Fetch::Headers */
    SV     *agent;        /* User-Agent string */
    SV     *cookie_jar;   /* Fetch::CookieJar, or NULL */
    int     tls_verify;
    int     max_redirects;
    int     keep_alive;
    int     simple_response;   /* resolve to a raw hash, not a Fetch::Response */
    double  timeout;
} ft_ua;

static ft_ua *ft_ua_of(pTHX_ SV *sv) {
    if (!(SvROK(sv) && SvIOK(SvRV(sv))))
        croak("Fetch: not a Fetch user agent");
    return INT2PTR(ft_ua *, SvIV(SvRV(sv)));
}

/* ---- URL parsing -------------------------------------------------------- */

typedef struct { char *scheme, *host, *path; int port; } ft_url;

static void ft_url_free(ft_url *u) {
    free(u->scheme); free(u->host); free(u->path);
    u->scheme = u->host = u->path = NULL;
}

/* Parse scheme://host[:port][path]. Mirrors Fetch::_parse_url; returns 1 on
 * success (fields malloc'd), 0 if there is no "://". */
static int ft_parse_url(const char *url, ft_url *u) {
    const char *sep = strstr(url, "://");
    const char *h, *p, *rest;
    size_t i;
    memset(u, 0, sizeof *u);
    if (!sep) return 0;
    u->scheme = ft_lc_dup(url, (STRLEN)(sep - url));
    h = sep + 3;
    p = h;
    while (*p && *p != '/' && *p != ':' && *p != '?' && *p != '#') p++;
    u->host = ft_strdup_n(h, (size_t)(p - h));
    if (*p == ':') {
        p++;
        u->port = 0;
        while (*p >= '0' && *p <= '9') { u->port = u->port * 10 + (*p - '0'); p++; }
    } else {
        u->port = 0;
    }
    if (u->port == 0)
        u->port = (strcmp(u->scheme, "https") == 0) ? 443 : 80;
    rest = p;
    u->path = (*rest) ? ft_strdup0(rest) : ft_strdup0("/");
    if (!u->path[0]) { free(u->path); u->path = ft_strdup0("/"); }
    (void)i;
    return 1;
}

/* authority for the Host header / :authority: host, or host:port off-default */
static char *ft_authority(const char *host, int port, int tls) {
    if (port == (tls ? 443 : 80)) return ft_strdup0(host);
    {
        char buf[300];
        snprintf(buf, sizeof buf, "%s:%d", host, port);
        return ft_strdup0(buf);
    }
}

/* Same origin = same scheme, host (case-insensitive) and effective port.
 * Used to decide whether a redirect may carry credential headers along. */
static int ft_same_origin(const char *a, const char *b) {
    ft_url ua, ub;
    int pa = ft_parse_url(a, &ua), pb = ft_parse_url(b, &ub);
    int same = pa && pb
            && strcmp(ua.scheme, ub.scheme) == 0
            && strcasecmp(ua.host, ub.host) == 0
            && ua.port == ub.port;
    ft_url_free(&ua);   /* memset-zeroed on parse failure, so free is safe */
    ft_url_free(&ub);
    return same;
}

/* ---- redirect helpers --------------------------------------------------- */

/* 307/308 keep method+body; 303 or POST become GET without a body; otherwise
 * the method (and body) are preserved. Returns the (possibly new) method and
 * sets *drop_body when the body must be dropped. */
static const char *ft_redirect_method(const char *method, int status,
                                      int *drop_body) {
    *drop_body = 0;
    if (status == 307 || status == 308) return method;
    if (status == 303 || strcasecmp(method, "POST") == 0) {
        *drop_body = 1;
        return "GET";
    }
    return method;
}

/* Resolve a Location against the request URL (absolute / scheme-relative /
 * root-relative / path-relative). Returns a fresh SV. */
static SV *ft_resolve_location(pTHX_ const char *base, SV *loc_sv) {
    STRLEN ll;
    const char *loc = SvPV_const(loc_sv, ll);
    ft_url u;
    char *authority;
    SV *out;

    /* absolute: scheme://... */
    {
        const char *s = loc;
        if (isALPHA((unsigned char)*s)) {
            const char *q = s + 1;
            while (*q && (isALNUM((unsigned char)*q) || *q=='+' || *q=='.' || *q=='-')) q++;
            if (q[0]==':' && q[1]=='/' && q[2]=='/')
                return newSVpvn(loc, ll);
        }
    }
    if (!ft_parse_url(base, &u)) return newSVpvn(loc, ll);
    authority = ft_authority(u.host, u.port, strcmp(u.scheme, "https") == 0);

    if (ll >= 2 && loc[0]=='/' && loc[1]=='/') {          /* scheme-relative */
        out = newSVpvf("%s:%.*s", u.scheme, (int)ll, loc);
    } else if (ll >= 1 && loc[0]=='/') {                  /* root-relative */
        out = newSVpvf("%s://%s%.*s", u.scheme, authority, (int)ll, loc);
    } else {                                              /* path-relative */
        /* dir = request path up to and including the last '/' before any '?' */
        const char *q = strchr(u.path, '?');
        size_t plen = q ? (size_t)(q - u.path) : strlen(u.path);
        long last = -1; size_t i;
        for (i = 0; i < plen; i++) if (u.path[i] == '/') last = (long)i;
        out = newSVpvf("%s://%s", u.scheme, authority);
        if (last <= 0) sv_catpvs(out, "/");
        else sv_catpvn(out, u.path, (STRLEN)(last + 1));
        sv_catpvn(out, loc, ll);
    }
    free(authority);
    ft_url_free(&u);
    return out;
}

/* ---- request serialisation --------------------------------------------- */

/* Serialize the HTTP/1.1 request bytes from the merged header list. */
static SV *ft_build_request(pTHX_ ft_ua *ua, const char *method,
                            const char *host, int port, const char *path,
                            AV *hav, SV *body) {
    SV *req = newSV(256);   /* preallocate: most request heads fit, no realloc */
    SSize_t n, i;
    SvPOK_on(req);
    SvCUR_set(req, 0);
    *SvPVX(req) = '\0';
    sv_catpv(req, method); sv_catpvs(req, " ");
    sv_catpv(req, path);   sv_catpvs(req, " HTTP/1.1\r\n");
    if (!ft_hdr_exists(aTHX_ hav, "Host", 4)) {
        if (port == 80 || port == 443) {
            sv_catpvs(req, "Host: "); sv_catpv(req, host); sv_catpvs(req, "\r\n");
        } else {
            sv_catpvf(req, "Host: %s:%d\r\n", host, port);
        }
    }
    if (!ua->keep_alive && !ft_hdr_exists(aTHX_ hav, "Connection", 10))
        sv_catpvs(req, "Connection: close\r\n");
    if (body && SvOK(body)) {
        STRLEN bl; (void)SvPV(body, bl);
        if (bl && !ft_hdr_exists(aTHX_ hav, "Content-Length", 14))
            sv_catpvf(req, "Content-Length: %lu\r\n", (unsigned long)bl);
    }
    n = av_len(hav) + 1;
    for (i = 0; i + 1 < n; i += 2) {
        SV **k = av_fetch(hav, i, 0);
        SV **v = av_fetch(hav, i + 1, 0);
        STRLEN kl, vl;
        const char *ks = (k && *k) ? SvPV_const(*k, kl) : (kl = 0, "");
        const char *vs = (v && *v) ? SvPV_const(*v, vl) : (vl = 0, "");
        sv_catpvn(req, ks, kl); sv_catpvs(req, ": ");
        sv_catpvn(req, vs, vl); sv_catpvs(req, "\r\n");
    }
    sv_catpvs(req, "\r\n");
    if (body && SvOK(body)) sv_catsv(req, body);
    return req;
}

/* The settle half of the v2 outbound observer. Attached with on_ready, so it
 * runs however the hop ended - resolved, failed, or cancelled - and therefore
 * exactly once per ft_obs_start. A timeout, a refused connection and a DNS
 * failure all arrive here as a failure rather than as silence, which is the
 * whole reason a client observer is worth having. The token travels as an IV
 * in the closure because it is a C pointer the consumer owns and no SV should
 * ever be holding it. */
XS_INTERNAL(ft_obs_done_cb_xs);
XS_INTERNAL(ft_obs_done_cb_xs) {
    dXSARGS;
    hm_clos *cl = hm_clos_of(aTHX_ cv);
    ft_obs_tokens *t;
    SV *f;
    if (!cl || items < 1) XSRETURN_EMPTY;
    t = INT2PTR(ft_obs_tokens *, cl->i);
    f = ST(0);
    if (!t) XSRETURN_EMPTY;
    {
        /* a settled future carries its value in the same place either way:
         * the response when it resolved, the error when it did not */
        AV  *vals = hmf_values_av(aTHX_ f);
        SV **vp   = (vals && av_len(vals) >= 0) ? av_fetch(vals, 0, 0) : NULL;
        SV  *v    = (vp && *vp) ? *vp : NULL;
        if (hmf_state(aTHX_ f) == HMF_DONE) ft_obs_done(aTHX_ t, v, NULL);
        else                                ft_obs_done(aTHX_ t, NULL, v);
    }
    XSRETURN_EMPTY;
}

/* ---- response peeking (for redirects/cookies) --------------------------- */

static int ft_response_status(pTHX_ SV *res) {
    if (res && SvROK(res) && SvTYPE(SvRV(res)) == SVt_PVHV) {
        SV **e = hv_fetchs((HV *)SvRV(res), "status", 0);
        if (e && *e) return (int)SvIV(*e);
    }
    return 0;
}

/* borrowed value SV of the first matching header, or NULL */
static SV *ft_response_header(pTHX_ SV *res, const char *name, STRLEN nl) {
    if (res && SvROK(res) && SvTYPE(SvRV(res)) == SVt_PVHV) {
        SV **hp = hv_fetchs((HV *)SvRV(res), "headers", 0);
        if (hp && *hp && SvROK(*hp) && SvTYPE(SvRV(*hp)) == SVt_PVAV) {
            AV *av = (AV *)SvRV(*hp);
            SSize_t idx = ft_hdr_find(aTHX_ av, name, nl);
            if (idx >= 0) { SV **v = av_fetch(av, idx + 1, 0); return (v && *v) ? *v : NULL; }
        }
    }
    return NULL;
}

/* ---- loop resolution + object construction ------------------------------ */

static SV *ft_load_new(pTHX_ const char *class, SV *arg) {
    SV *obj;
    dSP;
    int n;
    load_module(PERL_LOADMOD_NOIMPORT, newSVpv(class, 0), NULL);
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVpv(class, 0)));
    if (arg) XPUSHs(arg);
    PUTBACK;
    n = call_method("new", G_SCALAR);
    SPAGAIN;
    obj = n ? SvREFCNT_inc(POPs) : newSV(0);   /* survive the FREETMPS below */
    PUTBACK; FREETMPS; LEAVE;
    return obj;
}

/* The implicit loop - the one you get when you do not pass `loop` - is a
 * per-process singleton. Every Fetch->new used to mint its own, so two agents
 * in one program ran two loops that could not see each other's sockets, and
 * since install_await writes a process global, whichever agent was built last
 * owned the await path for both. Sharing one loop also lets independent agents
 * multiplex: awaiting on one now drives the other's transfers rather than
 * stalling them for the duration.
 *
 * Kept in a package global rather than a C static so that each interpreter
 * gets its own under ithreads, and rebuilt after a fork - a child inheriting
 * the parent's kqueue/epoll descriptor shares its readiness state, which is
 * its own class of hang. */
static SV *ft_default_loop(pTHX) {
    SV *slot = get_sv("Fetch::Loop::Standalone::DEFAULT", GV_ADD);
    SV *pidv = get_sv("Fetch::Loop::Standalone::DEFAULT_PID", GV_ADD);
    IV  pid  = (IV)PerlProc_getpid();
    SV *l;

    if (SvROK(slot) && SvIOK(pidv) && SvIV(pidv) == pid)
        return SvREFCNT_inc(slot);

    l = ft_load_new(aTHX_ "Fetch::Loop::Standalone", NULL);
    sv_setsv(slot, l);       /* the global holds it for the life of the process */
    sv_setiv(pidv, pid);
    return l;                /* owned reference for the caller */
}

/* Turn whatever was passed as `loop` into a Fetch::Loop adapter (see
 * Fetch::_resolve_loop). Returns an owned reference. */
static SV *ft_resolve_loop(pTHX_ SV *loop) {
    if (!loop || !SvOK(loop))
        return ft_default_loop(aTHX);
    if (sv_isobject(loop)) {
        if (sv_derived_from(loop, "Fetch::Loop::Standalone")
            || sv_derived_from(loop, "Fetch::Loop"))
            return SvREFCNT_inc(loop);
        if (sv_derived_from(loop, "IO::Async::Loop"))
            return ft_load_new(aTHX_ "Fetch::Loop::IOAsync", loop);
        if (sv_derived_from(loop, "Hyperman::Loop"))
            return ft_load_new(aTHX_ "Fetch::Loop::Hyperman", loop);
        if (ft_obj_can(aTHX_ loop, "_ft_arm"))
            return SvREFCNT_inc(loop);
        croak("Fetch: don't know how to drive loop '%s'",
              sv_reftype(SvRV(loop), 1));
    }
    if (SvPOK(loop) && strEQ(SvPV_nolen(loop), "AnyEvent"))
        return ft_load_new(aTHX_ "Fetch::Loop::AnyEvent", NULL);
    croak("Fetch: unrecognised loop '%s'", SvPV_nolen(loop));
}

/* forward declarations for the redirect chain */
static SV *ft_request_once(pTHX_ SV *self_sv, ft_ua *ua, const char *method,
                           const char *url, HV *opt);
static SV *ft_follow(pTHX_ SV *self_sv, ft_ua *ua, const char *method,
                     const char *url, HV *opt, IV left);

/* ---- cookie-extract continuation (attached like Perl's on_done) --------- */

XS_INTERNAL(ft_extract_cb);
XS_INTERNAL(ft_extract_cb) {
    dXSARGS;
    hm_clos *cl = hm_clos_of(aTHX_ cv);
    SV *f;
    if (!cl || items < 1) XSRETURN_EMPTY;
    f = ST(0);
    if (hmf_state(aTHX_ f) == HMF_DONE) {
        AV *vals = hmf_values_av(aTHX_ f);
        SV **rp = (vals && av_len(vals) >= 0) ? av_fetch(vals, 0, 0) : NULL;
        SV *res = rp ? *rp : NULL;
        if (res && SvROK(res) && SvTYPE(SvRV(res)) == SVt_PVHV) {
            ft_jar *j = ft_jar_of(aTHX_ cl->a);
            const char *host = SvPV_nolen(cl->b);
            const char *path = SvPV_nolen(cl->c);
            SV **hp = hv_fetchs((HV *)SvRV(res), "headers", 0);
            if (hp && *hp && SvROK(*hp) && SvTYPE(SvRV(*hp)) == SVt_PVAV) {
                AV *av = (AV *)SvRV(*hp);
                SSize_t n = av_len(av) + 1, i;
                for (i = 0; i + 1 < n; i += 2) {
                    SV **k = av_fetch(av, i, 0);
                    if (k && *k) {
                        STRLEN kl;
                        const char *ks = SvPV_const(*k, kl);
                        if (ft_ci_eq(ks, kl, "set-cookie", 10)) {
                            SV **v = av_fetch(av, i + 1, 0);
                            if (v && *v) {
                                STRLEN vl;
                                const char *vs = SvPV_const(*v, vl);
                                if (vl) ft_jar_set_cookie(j, vs, host, path);
                            }
                        }
                    }
                }
            }
        }
    }
    XSRETURN_EMPTY;
}

/* ---- one request (no redirect) ------------------------------------------ */

static SV *ft_request_once(pTHX_ SV *self_sv, ft_ua *ua, const char *method,
                           const char *url, HV *opt) {
    ft_url u;
    int tls, verify;
    double timeout;
    AV *hav, *h2;
    char *authority;
    char portbuf[16];
    SV *req, *hdrs2_rv, *m_sv, *sc_sv, *au_sv, *pa_sv, *f;
    SV *body = NULL, *on_body = NULL, *on_headers = NULL, *json_body = NULL;
    ft_loop *l = NULL; SV *lsv = NULL;
    ft_pool *pl;
    ft_obs_tokens *obs = NULL;
    SSize_t n, i;

    if (!ft_parse_url(url, &u))
        croak("Fetch: cannot parse URL '%s'", url);
    if (strcmp(u.scheme, "http") != 0 && strcmp(u.scheme, "https") != 0) {
        SV *fu = hmf_new(aTHX_ "Fetch::Future");
        SV *e  = sv_2mortal(newSVpvf("Fetch: unsupported scheme '%s'\n", u.scheme));
        hmf_settle(aTHX_ fu, HMF_FAILED, &e, 1);
        ft_url_free(&u);
        return fu;
    }
    tls    = (strcmp(u.scheme, "https") == 0);
    verify = ua->tls_verify;
    if (opt) {
        SV **tv = hv_fetchs(opt, "tls_verify", 0);
        if (tv && *tv) verify = SvTRUE(*tv) ? 1 : 0;
    }

    /* merged headers: defaults, overlaid with this request's headers */
    hav = newAV();
    sv_2mortal((SV *)hav);
    ft_hdr_pairs_into(aTHX_ hav, ua->headers);
    if (opt) {
        SV **oh = hv_fetchs(opt, "headers", 0);
        if (oh && *oh) ft_hdr_merge(aTHX_ hav, *oh);
    }
    /* Redirect crossing origin: drop credential-bearing headers so a token or
     * explicit cookie set for the original host is never sent to another one
     * (jar cookies are re-scoped to u.host below, so they stay safe).
     * _redirect_from carries the previous hop's URL; absent on the first hop. */
    if (opt) {
        SV **rf = hv_fetchs(opt, "_redirect_from", 0);
        if (rf && *rf && SvOK(*rf)
            && !ft_same_origin(SvPV_nolen(*rf), url)) {
            AV *keep = newAV();
            SSize_t hn = av_len(hav) + 1, j;
            sv_2mortal((SV *)keep);
            for (j = 0; j + 1 < hn; j += 2) {
                SV **k = av_fetch(hav, j, 0);
                SV **v = av_fetch(hav, j + 1, 0);
                STRLEN kl; const char *ks = (k && *k) ? SvPV_const(*k, kl) : (kl = 0, "");
                if ((kl == 13 && strncasecmp(ks, "Authorization", 13) == 0)
                 || (kl ==  6 && strncasecmp(ks, "Cookie", 6) == 0)
                 || (kl == 19 && strncasecmp(ks, "Proxy-Authorization", 19) == 0))
                    continue;                    /* strip on the cross-origin hop */
                av_push(keep, k && *k ? newSVsv(*k) : newSV(0));
                av_push(keep, v && *v ? newSVsv(*v) : newSV(0));
            }
            hav = keep;
        }
    }
    if (!ft_hdr_exists(aTHX_ hav, "User-Agent", 10)) {
        av_push(hav, newSVpvs("User-Agent"));
        av_push(hav, newSVsv(ua->agent));
    }
    if (ua->cookie_jar && SvOK(ua->cookie_jar)
        && !ft_hdr_exists(aTHX_ hav, "Cookie", 6)) {
        char *ck = ft_jar_cookie_str(ft_jar_of(aTHX_ ua->cookie_jar),
                                     u.host, u.path, tls);
        if (ck && *ck) {
            av_push(hav, newSVpvs("Cookie"));
            av_push(hav, newSVpv(ck, 0));
        }
        free(ck);
    }

    /* json => $data: encode to the body and default Content-Type. Done before
     * the h2 list so the header is carried on either protocol. */
    if (opt) {
        SV **jp = hv_fetchs(opt, "json", 0);
        if (jp && *jp && SvOK(*jp)) {
            json_body = sv_2mortal(ft_json_encode(aTHX_ *jp));
            if (!ft_hdr_exists(aTHX_ hav, "Content-Type", 12)) {
                av_push(hav, newSVpvs("Content-Type"));
                av_push(hav, newSVpvs("application/json"));
            }
        }
    }

    /* v2 outbound observers, here because it is the last moment the header
     * list is still one list: after this the h2 pass copies it, so a header
     * added later would ride HTTP/1.1 and vanish over h2. Once per hop, which
     * is what a redirect chain should look like to anything measuring it. */
    obs = ft_obs_start(aTHX_ method, strlen(method), url, strlen(url), hav);

    /* The h2 header list is used only if ALPN picks h2, or Alt-Svc moves the
     * request to h3, and both need TLS, so for cleartext this second pass
     * over the headers is skipped.
     *
     * HTTP/2 and HTTP/3 impose rules on the field list that HTTP/1.1 does
     * not (RFC 9113 8.2, RFC 9114 4.2), and a server must reset a request
     * that breaks one. A header that is harmless over HTTP/1.1 can thus kill
     * the same request over h2, so the list is adjusted rather than copied:
     *
     *   names are lowercased, an uppercase letter being malformed there
     *   the names ft_h2_omits_header lists are left out
     *   te is sent as "te: trailers", its one permitted value, when the
     *     caller's TE listed trailers, and is left out otherwise. gRPC
     *     needs this, since its status comes back as a trailer
     *   a name starting with ':' is left out. The pseudo-headers are
     *     Fetch's to write, and one in the regular list is malformed */
    h2 = NULL;
    if (tls) {
        h2 = newAV();
        n = av_len(hav) + 1;
        for (i = 0; i + 1 < n; i += 2) {
            SV **k = av_fetch(hav, i, 0);
            SV **v = av_fetch(hav, i + 1, 0);
            STRLEN kl, vl;
            const char *ks = (k && *k) ? SvPV_const(*k, kl) : (kl = 0, "");
            if (!kl || ks[0] == ':' || ft_h2_omits_header(ks, kl)) continue;
            if (ft_ci_eq(ks, kl, "te", 2)) {
                const char *vs = (v && *v && SvOK(*v)) ? SvPV_const(*v, vl) : (vl = 0, "");
                if (ft_te_lists_trailers(vs, vl)) {
                    av_push(h2, newSVpvs("te"));
                    av_push(h2, newSVpvs("trailers"));
                }
                continue;
            }
            {
                char *lc = ft_lc_dup(ks, kl);
                av_push(h2, newSVpvn(lc, kl));
                free(lc);
                av_push(h2, (v && *v) ? newSVsv(*v) : newSV(0));
            }
        }
    }

    timeout = ua->timeout;
    if (opt) {
        SV **to = hv_fetchs(opt, "timeout", 0);
        if (to && *to) timeout = SvNV(*to);
        body    = hv_fetchs(opt, "body", 0)    ? *hv_fetchs(opt, "body", 0)    : NULL;
        on_body = hv_fetchs(opt, "on_body", 0) ? *hv_fetchs(opt, "on_body", 0) : NULL;
        on_headers = hv_fetchs(opt, "on_headers", 0) ? *hv_fetchs(opt, "on_headers", 0) : NULL;
        if (body && !SvOK(body)) body = NULL;
    }
    if (json_body) body = json_body;   /* json => wins over an explicit body */

    req = sv_2mortal(ft_build_request(aTHX_ ua, method, u.host, u.port, u.path,
                                      hav, body));
    snprintf(portbuf, sizeof portbuf, "%d", u.port);

    if (sv_isobject(ua->loop) && sv_derived_from(ua->loop, "Fetch::Loop::Standalone"))
        l = ft_loop_from_sv(aTHX_ ua->loop);
    else
        lsv = ua->loop;
    pl = ua->pool ? ft_pool_from_sv(aTHX_ ua->pool) : NULL;

    /* the pseudo-header pieces (method/scheme/:authority/path) and the h2 nva
     * are h2-only too; pass undef for cleartext so ft_h1_start stores nothing. */
    authority = NULL;
    if (tls) {
        authority = ft_authority(u.host, u.port, tls);
        m_sv  = sv_2mortal(newSVpv(method, 0));
        sc_sv = sv_2mortal(newSVpv(u.scheme, 0));
        au_sv = sv_2mortal(newSVpv(authority, 0));
        pa_sv = sv_2mortal(newSVpv(u.path, 0));
        hdrs2_rv = sv_2mortal(newRV_noinc((SV *)h2));
    } else {
        m_sv = sc_sv = au_sv = pa_sv = hdrs2_rv = &PL_sv_undef;
    }

    {
        STRLEN rl;
        const char *rb = SvPV_const(req, rl);
        ft_conn_simple_next = ua->simple_response;   /* inherited by a fresh conn */
        ft_conn_hm_next      = ua->hm;
        ft_conn_hm_loop_next = ua->hm_loop;
        ft_conn_on_headers_next =
            (on_headers && SvROK(on_headers)) ? on_headers : NULL;
        /* HTTP/3, when this origin has said it speaks it.
         *
         * There is no h3:// scheme, so nothing about the URL can ask for
         * this: the only way to know is an Alt-Svc header on an earlier
         * response over TCP (ft_altsvc.h). A cache miss is the ordinary case
         * for a first request and takes the TCP path below, which is also
         * what records the header for next time.
         *
         * The h3 attempt is not a commitment. If it fails - the libraries are
         * not built in, the loop has no timer fine enough for loss detection,
         * the UDP port is blocked, which is common enough on real networks to
         * be the reason Alt-Svc is advisory - the future comes back failed
         * rather than throwing, and the request falls back to TCP with
         * nothing lost but the attempt. */
        f = NULL;
        if (tls && FT_H3_AVAILABLE) {
            char origin[300];
            ft_altsvc *alt;
            snprintf(origin, sizeof origin, "%s:%d", u.host, u.port);
            alt = ft_altsvc_get(origin);
            if (alt) {
                char h3port[16];
                SV *hf;
                snprintf(h3port, sizeof h3port, "%d", alt->port);
                hf = ft_h3_start(aTHX_ l, lsv, pl, alt->host, h3port, verify,
                                 timeout, m_sv, sc_sv, au_sv, pa_sv, hdrs2_rv,
                                 body ? body : &PL_sv_undef,
                                 on_body ? on_body : &PL_sv_undef);
                if (hmf_state(aTHX_ hf) == HMF_FAILED) {
                    /* it could not even be started; forget the advertisement
                     * so the next request does not pay for this again */
                    ft_altsvc_forget(origin);
                    SvREFCNT_dec(hf);
                } else {
                    f = hf;
                }
            }
        }
        if (!f)
            f = ft_h1_start(aTHX_ l, lsv, pl, u.host, portbuf, rb, rl, tls, verify,
                            timeout, m_sv, sc_sv, au_sv, pa_sv, hdrs2_rv,
                            body ? body : &PL_sv_undef,
                            on_body ? on_body : &PL_sv_undef, NULL);
        ft_conn_on_headers_next = NULL;   /* borrowed; do not keep past the call */
        hmf_pin_loop(aTHX_ f, ua->loop);  /* only this loop can resolve it */
    }

    if (obs) {   /* settle the observers when this hop ends, however it ends */
        SV *cb = hm_closure(aTHX_ ft_obs_done_cb_xs, NULL, NULL, NULL, NULL,
                            PTR2IV(obs), 0);
        hmf_on_ready(aTHX_ f, cb);
        SvREFCNT_dec(cb);
    }

    /* store any Set-Cookie before the caller/redirect-follower runs */
    if (ua->cookie_jar && SvOK(ua->cookie_jar)) {
        SV *hostsv = newSVpv(u.host, 0);
        SV *pathsv = newSVpv(u.path, 0);
        SV *cb = hm_closure(aTHX_ ft_extract_cb, ua->cookie_jar, hostsv, pathsv,
                            NULL, 0, 0);
        SvREFCNT_dec(hostsv);
        SvREFCNT_dec(pathsv);
        hmf_on_ready(aTHX_ f, cb);
        SvREFCNT_dec(cb);
    }

    free(authority);
    ft_url_free(&u);
    return f;
}

/* ---- redirect continuation ---------------------------------------------- */

XS_INTERNAL(ft_redirect_cb);
XS_INTERNAL(ft_redirect_cb) {
    dXSARGS;
    hm_clos *cl = hm_clos_of(aTHX_ cv);
    SV *f, *next, *self_sv;
    AV *pack;
    IV left, st;
    const char *method, *url;
    HV *opt = NULL;
    if (!cl || items < 1) XSRETURN_EMPTY;
    f       = ST(0);
    next    = cl->a;
    self_sv = cl->b;
    pack    = (AV *)SvRV(cl->c);
    left    = cl->i;
    method  = SvPV_nolen(*av_fetch(pack, 0, 0));
    url     = SvPV_nolen(*av_fetch(pack, 1, 0));
    {
        SV **op = av_fetch(pack, 2, 0);
        if (op && *op && SvROK(*op) && SvTYPE(SvRV(*op)) == SVt_PVHV)
            opt = (HV *)SvRV(*op);
    }

    st = hmf_state(aTHX_ f);
    if (st != HMF_DONE) {                       /* propagate failure/cancel */
        if (st == HMF_FAILED) {
            AV *vals = hmf_values_av(aTHX_ f);
            SSize_t n = vals ? av_len(vals) + 1 : 0, i;
            AV *out = newAV();
            for (i = 0; i < n; i++) {
                SV **e = av_fetch(vals, i, 0);
                av_push(out, e ? newSVsv(*e) : newSV(0));
            }
            hmf_settle_av(aTHX_ next, HMF_FAILED, out);
        } else {
            hmf_cancel(aTHX_ next);
        }
        XSRETURN_EMPTY;
    }

    {
        AV *vals = hmf_values_av(aTHX_ f);
        SV **rp = (vals && av_len(vals) >= 0) ? av_fetch(vals, 0, 0) : NULL;
        SV *res = rp ? *rp : &PL_sv_undef;
        int status = ft_response_status(aTHX_ res);
        SV *loc = (status >= 300 && status < 400)
                ? ft_response_header(aTHX_ res, "location", 8) : NULL;

        if (!(loc && SvOK(loc) && SvCUR(loc) > 0)) {   /* not a redirect */
            SV *cp = newSVsv(res);
            hmf_settle(aTHX_ next, HMF_DONE, &cp, 1);
            SvREFCNT_dec(cp);
            XSRETURN_EMPTY;
        }
        {
            int drop_body;
            const char *m2 = ft_redirect_method(method, status, &drop_body);
            SV *u2 = ft_resolve_location(aTHX_ url, loc);
            HV *o2 = newHV();
            SV *child, *cb2;
            if (opt) {
                HE *he;
                hv_iterinit(opt);
                while ((he = hv_iternext(opt))) {
                    I32 kl;
                    char *k = hv_iterkey(he, &kl);
                    (void)hv_store(o2, k, kl, newSVsv(hv_iterval(opt, he)), 0);
                }
            }
            if (drop_body) (void)hv_delete(o2, "body", 4, G_DISCARD);
            /* record the origin we are leaving so ft_request_once can strip
             * credential headers if this hop crosses to a different origin */
            (void)hv_store(o2, "_redirect_from", 14, newSVpv(url, 0), 0);

            child = ft_follow(aTHX_ self_sv, ft_ua_of(aTHX_ self_sv),
                              m2, SvPV_nolen(u2), o2, left - 1);
            cb2 = hm_closure(aTHX_ hm_xs_chain_cb, next, NULL, NULL, NULL, 0, 0);
            hm_any_on_ready(aTHX_ child, cb2);
            SvREFCNT_dec(cb2);
            SvREFCNT_dec(child);
            SvREFCNT_dec(u2);
            SvREFCNT_dec((SV *)o2);
        }
    }
    XSRETURN_EMPTY;
}

/* ---- follow: request, then chain a redirect if there are hops left ------ */

static SV *ft_follow(pTHX_ SV *self_sv, ft_ua *ua, const char *method,
                     const char *url, HV *opt, IV left) {
    SV *f = ft_request_once(aTHX_ self_sv, ua, method, url, opt);
    if (left <= 0) return f;
    {
        SV *next = hmf_new(aTHX_ hmf_class_of(aTHX_ f));
        AV *pack = newAV();
        SV *pack_rv, *cb;
        av_push(pack, newSVpv(method, 0));
        av_push(pack, newSVpv(url, 0));
        av_push(pack, opt ? newRV_inc((SV *)opt) : newSV(0));
        pack_rv = newRV_noinc((SV *)pack);
        hmf_set_upstream(aTHX_ next, f);
        cb = hm_closure(aTHX_ ft_redirect_cb, next, self_sv, pack_rv, NULL,
                        left, 0);
        SvREFCNT_dec(pack_rv);              /* hm_closure took its own ref */
        hmf_on_ready(aTHX_ f, cb);
        SvREFCNT_dec(cb);
        SvREFCNT_dec(f);                    /* the connection keeps f alive */
        return next;
    }
}

/* ---- verb dispatch ------------------------------------------------------ */

static SV *ft_dispatch(pTHX_ SV *self_sv, const char *method, const char *url,
                       SV **opt_args, int nopt) {
    HV *opt = newHV();
    ft_ua *ua = ft_ua_of(aTHX_ self_sv);
    IV max;
    int i;
    SV *f;
    for (i = 0; i + 1 < nopt; i += 2) {
        STRLEN kl;
        const char *k = SvPV_const(opt_args[i], kl);
        (void)hv_store(opt, k, (I32)kl, newSVsv(opt_args[i + 1]), 0);
    }
    if (hv_exists(opt, "max_redirects", 13)) {
        SV **m = hv_fetchs(opt, "max_redirects", 0);
        max = (m && *m && SvOK(*m)) ? SvIV(*m) : 0;
    } else {
        max = ua->max_redirects;
    }
    if (max < 0) max = 0;
    f = ft_follow(aTHX_ self_sv, ua, method, url, opt, max);
    SvREFCNT_dec((SV *)opt);
    return f;
}

/* ---- WebSocket ---------------------------------------------------------- */

/* the ft_conn behind a Fetch::WebSocket (a blessed IV over the connection) */
static ft_conn *ft_ws_of(pTHX_ SV *sv) {
    if (!(SvROK(sv) && SvIOK(SvRV(sv))))
        croak("Fetch::WebSocket: not a websocket");
    return INT2PTR(ft_conn *, SvIV(SvRV(sv)));
}

/* Open a WebSocket: send the HTTP/1.1 Upgrade handshake with a fresh key and
 * return a Future resolving to a Fetch::WebSocket once the 101 is verified.
 * Accepts ws:// wss:// http:// https:// (ws/http cleartext, wss/https TLS). */
static SV *ft_websocket(pTHX_ ft_ua *ua, const char *url, HV *opt) {
    ft_url u;
    int tls, verify;
    double timeout;
    AV *hav;
    char portbuf[16], wskey[25];
    char *authority;
    SV *req, *m_sv, *sc_sv, *au_sv, *pa_sv, *empty_rv, *f;
    ft_loop *l = NULL; SV *lsv = NULL;

    if (!ft_parse_url(url, &u))
        croak("Fetch: cannot parse URL '%s'", url);
    tls = (strcmp(u.scheme, "wss") == 0 || strcmp(u.scheme, "https") == 0);
    if (strcmp(u.scheme, "ws") && strcmp(u.scheme, "wss")
        && strcmp(u.scheme, "http") && strcmp(u.scheme, "https")) {
        SV *fu = hmf_new(aTHX_ "Fetch::Future");
        SV *e  = sv_2mortal(newSVpvf("Fetch: not a websocket URL scheme '%s'\n", u.scheme));
        hmf_settle(aTHX_ fu, HMF_FAILED, &e, 1);
        ft_url_free(&u);
        return fu;
    }
    if (tls && u.port == 80) u.port = 443;   /* default wss/https port */

    verify  = ua->tls_verify;
    timeout = ua->timeout;
    if (opt) {
        SV **tv = hv_fetchs(opt, "tls_verify", 0);
        SV **to = hv_fetchs(opt, "timeout", 0);
        if (tv && *tv) verify = SvTRUE(*tv) ? 1 : 0;
        if (to && *to) timeout = SvNV(*to);
    }

    ft_ws_genkey(wskey);

    hav = newAV();
    sv_2mortal((SV *)hav);
    ft_hdr_pairs_into(aTHX_ hav, ua->headers);
    if (opt) {
        SV **oh = hv_fetchs(opt, "headers", 0);
        if (oh && *oh) ft_hdr_merge(aTHX_ hav, *oh);
    }
    if (!ft_hdr_exists(aTHX_ hav, "User-Agent", 10)) {
        av_push(hav, newSVpvs("User-Agent")); av_push(hav, newSVsv(ua->agent));
    }
    if (!ft_hdr_exists(aTHX_ hav, "Upgrade", 7)) {
        av_push(hav, newSVpvs("Upgrade"));    av_push(hav, newSVpvs("websocket"));
    }
    if (!ft_hdr_exists(aTHX_ hav, "Connection", 10)) {
        av_push(hav, newSVpvs("Connection")); av_push(hav, newSVpvs("Upgrade"));
    }
    av_push(hav, newSVpvs("Sec-WebSocket-Key"));     av_push(hav, newSVpv(wskey, 0));
    av_push(hav, newSVpvs("Sec-WebSocket-Version")); av_push(hav, newSVpvs("13"));

    req = sv_2mortal(ft_build_request(aTHX_ ua, "GET", u.host, u.port, u.path,
                                      hav, NULL));
    authority = ft_authority(u.host, u.port, tls);
    snprintf(portbuf, sizeof portbuf, "%d", u.port);

    if (sv_isobject(ua->loop) && sv_derived_from(ua->loop, "Fetch::Loop::Standalone"))
        l = ft_loop_from_sv(aTHX_ ua->loop);
    else
        lsv = ua->loop;

    m_sv  = sv_2mortal(newSVpvs("GET"));
    sc_sv = sv_2mortal(newSVpv(u.scheme, 0));
    au_sv = sv_2mortal(newSVpv(authority, 0));
    pa_sv = sv_2mortal(newSVpv(u.path, 0));
    empty_rv = sv_2mortal(newRV_noinc((SV *)newAV()));

    {
        STRLEN rl;
        const char *rb = SvPV_const(req, rl);
        ft_conn_hm_next      = ua->hm;
        ft_conn_hm_loop_next = ua->hm_loop;
        /* pool = NULL (never pooled); ws_key drives want_ws + the 101 check */
        f = ft_h1_start(aTHX_ l, lsv, NULL, u.host, portbuf, rb, rl, tls, verify,
                        timeout, m_sv, sc_sv, au_sv, pa_sv, empty_rv,
                        &PL_sv_undef, &PL_sv_undef, wskey);
        hmf_pin_loop(aTHX_ f, ua->loop);  /* only this loop can resolve it */
    }

    free(authority);
    ft_url_free(&u);
    return f;
}

#endif /* FT_UA_H */
