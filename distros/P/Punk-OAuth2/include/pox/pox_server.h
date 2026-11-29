#ifndef POX_SERVER_H
#define POX_SERVER_H

#include "pox_abi.h"
#include "pox_util.h"
#include "pox_store.h"
#include "pox_checker.h"   /* pox_bearer, request helpers */

/* The authorization server. A blessed config HV holds: issuer, store,
 * key (Crypt::JWS::Key), kid, prefix, at_ttl, rt_ttl, oidc,
 * authenticate, consent, claims, userinfo. Endpoint handlers build
 * responses as PSGI triplets or via $c helpers. All protocol logic is here
 * in C. */

static HV *pox_srv_hv(pTHX_ SV *self) {
  if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV)
    croak("Punk::OAuth2::Server: not a server");
  return (HV *)SvRV(self);
}
static SV *pox_srv_get(pTHX_ HV *h, const char *k) {
  SV **v = hv_fetch(h, k, (I32)strlen(k), 0);
  return (v && *v && SvOK(*v)) ? *v : NULL;
}
static const char *pox_srv_str(pTHX_ HV *h, const char *k) {
  SV *v = pox_srv_get(aTHX_ h, k);
  return v ? SvPV_nolen(v) : NULL;
}

/* ---- request helpers ------------------------------------------------------ */

/* $c->req->query as an HV*, or NULL. */
static HV *pox_req_query(pTHX_ SV *c) {
  SV *req = NULL, *q = NULL;
  dSP; int count;
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(c); PUTBACK;
  count = call_method("req", G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) req = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (!req) return NULL;
  sv_2mortal(req);
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(req); PUTBACK;
  count = call_method("query", G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) q = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (!q || !SvROK(q) || SvTYPE(SvRV(q)) != SVt_PVHV) { SvREFCNT_dec(q); return NULL; }
  sv_2mortal(q);
  return (HV *)SvRV(q);
}

/* $c->req->body as a mortal SV, or NULL. */
static SV *pox_req_body(pTHX_ SV *c) {
  SV *req = NULL, *b = NULL;
  dSP; int count;
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(c); PUTBACK;
  count = call_method("req", G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) req = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (!req) return NULL;
  sv_2mortal(req);
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(req); PUTBACK;
  count = call_method("body", G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) b = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (!b) return NULL;
  return sv_2mortal(b);
}

/* Parse an x-www-form-urlencoded body into a fresh HV (mortal). */
/* Store one decoded pair, keeping repeats.
 *
 * RFC 8707 makes `resource` repeatable, and the old body of this simply
 * overwrote: resource=A&resource=B arrived as B alone, with A silently gone.
 * A second occurrence promotes the value to an arrayref, which is exactly what
 * Punk's own query parser does, so a handler reading either side of this
 * server sees one convention rather than two. */
static void pox_form_add(pTHX_ HV *out, SV *key, SV *val) {
  HE *he = hv_fetch_ent(out, key, 0, 0);
  if (he) {
    SV *have = HeVAL(he);
    AV *list;
    if (SvROK(have) && SvTYPE(SvRV(have)) == SVt_PVAV)
      list = (AV *)SvRV(have);
    else {
      list = newAV();
      av_push(list, newSVsv(have));
      (void)hv_store_ent(out, key, newRV_noinc((SV *)list), 0);
    }
    av_push(list, SvREFCNT_inc(val));
    return;
  }
  (void)hv_store_ent(out, key, SvREFCNT_inc(val), 0);
}

static HV *pox_parse_form(pTHX_ SV *bodysv) {
  HV *out = newHV();
  STRLEN n;
  const char *s;
  STRLEN i, kstart = 0, eq = 0;
  int have_eq = 0;
  sv_2mortal((SV *)out);
  if (!bodysv || !SvOK(bodysv)) return out;
  s = SvPV_const(bodysv, n);
  for (i = 0; i <= n; i++) {
    if (i == n || s[i] == '&') {
      if (i > kstart) {
        STRLEN klen = have_eq ? eq - kstart : i - kstart;
        const char *vp = have_eq ? s + eq + 1 : "";
        STRLEN vlen = have_eq ? i - eq - 1 : 0;
        SV *kd = pox_urldecode(aTHX_ s + kstart, klen);
        SV *vd = pox_urldecode(aTHX_ vp, vlen);
        pox_form_add(aTHX_ out, kd, vd);
      }
      kstart = i + 1; have_eq = 0;
    }
    else if (s[i] == '=' && !have_eq) { eq = i; have_eq = 1; }
  }
  return out;
}

/* form field or query field as a mortal SV, or NULL. */
static SV *pox_field(pTHX_ HV *h, const char *k) {
  SV **v = h ? hv_fetch(h, k, (I32)strlen(k), 0) : NULL;
  return (v && *v && SvOK(*v)) ? *v : NULL;
}

/* $c->req->$meth as a mortal SV, or NULL. A failure in the request object
 * (an unreadable body, say) is absence, not an exception: every caller
 * treats a missing value the same way it treats one never sent. */
static SV *pox_req_call(pTHX_ SV *c, const char *meth) {
  SV *req = NULL, *r = NULL;
  dSP; int count;
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(c); PUTBACK;
  count = call_method("req", G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) req = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (!req) return NULL;
  sv_2mortal(req);
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(req); PUTBACK;
  count = call_method(meth, G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  sv_setpvs(ERRSV, "");
  if (!r) return NULL;
  if (POX_IMMORTAL(r)) return r;
  return sv_2mortal(r);
}

/* The authorization request's parameters, as one mortal HV.
 *
 * OIDC Core 3.1.2.1 requires /authorize to accept GET and POST, the latter
 * form-serialized. This used to read the query string alone, so a
 * form-encoded POST - which is what an RP sends when its request is too long
 * for a URL - reached it with nothing in it and was answered 400 "missing
 * client_id".
 *
 * A POST is still allowed to carry its parameters in the query string, which
 * is how a consent page usually posts back: action="/authorize?<original
 * query>" with only its own fields (a CSRF token, an approve button) in the
 * body. So the two are merged, and the rule that makes merging safe is RFC
 * 6749 3.1's "MUST NOT be included more than once": a parameter repeated
 * within one source, or sent in both with different values, is refused
 * rather than resolved. Choosing either copy would let whoever wrote the
 * other one pick the redirect_uri, the client, or the PKCE challenge.
 *
 * `resource` is the exception, being repeatable (RFC 8707): its values from
 * both sources are collected into one list. */
static const char *POX_AUTHZ_PARAMS[] = {
  "response_type", "client_id", "redirect_uri", "scope", "state", "nonce",
  "code_challenge", "code_challenge_method",
  "prompt", "max_age", "acr_values", "login_hint", NULL
};

/* RP-Initiated Logout 1.0, section 2: the logout request's parameters, read
 * the same way and under the same rule. */
static const char *POX_LOGOUT_PARAMS[] = {
  "id_token_hint", "logout_hint", "client_id", "post_logout_redirect_uri",
  "state", "ui_locales", NULL
};

static AV *pox_sv_list(pTHX_ SV *v);   /* below, with the other list helpers */

/* A browser-facing request's parameters: the query string, merged with the
 * form body on a POST, each of `names` at most once (see above), and
 * `repeatable` - when not NULL - collected from both. */
static HV *pox_request_params(pTHX_ SV *c, const char **names,
                              const char *repeatable, const char **err) {
  HV *out = (HV *)sv_2mortal((SV *)newHV());
  HV *q = pox_req_query(aTHX_ c);
  HV *f = NULL;
  int i;
  *err = NULL;
  {
    SV *m = pox_req_call(aTHX_ c, "method");
    if (m && SvOK(m) && strEQ(SvPV_nolen(m), "POST")) {
      SV *fr = pox_req_call(aTHX_ c, "form");
      if (fr && SvROK(fr) && SvTYPE(SvRV(fr)) == SVt_PVHV)
        f = (HV *)SvRV(fr);
    }
  }
  for (i = 0; names[i]; i++) {
    const char *k = names[i];
    SV *qv = pox_field(aTHX_ q, k);
    SV *fv = pox_field(aTHX_ f, k);
    if ((qv && SvROK(qv)) || (fv && SvROK(fv))) {
      *err = "invalid_request: a parameter was sent more than once";
      return NULL;
    }
    if (qv && fv && sv_cmp(qv, fv) != 0) {
      *err = "invalid_request: a parameter was sent more than once";
      return NULL;
    }
    if (qv || fv)
      (void)hv_store(out, k, (I32)strlen(k), newSVsv(qv ? qv : fv), 0);
  }
  if (repeatable) {
    SV *qv = pox_field(aTHX_ q, repeatable);
    SV *fv = pox_field(aTHX_ f, repeatable);
    if (qv && fv) {
      AV *all = newAV();
      AV *a = pox_sv_list(aTHX_ qv), *b = pox_sv_list(aTHX_ fv);
      SSize_t j;
      for (j = 0; a && j < (SSize_t)av_count(a); j++) {
        SV **e = av_fetch(a, j, 0);
        if (e && *e) av_push(all, newSVsv(*e));
      }
      for (j = 0; b && j < (SSize_t)av_count(b); j++) {
        SV **e = av_fetch(b, j, 0);
        if (e && *e) av_push(all, newSVsv(*e));
      }
      (void)hv_store(out, repeatable, (I32)strlen(repeatable),
                     newRV_noinc((SV *)all), 0);
    }
    else if (qv || fv)
      (void)hv_store(out, repeatable, (I32)strlen(repeatable),
                     newSVsv(qv ? qv : fv), 0);
  }
  return out;
}

static HV *pox_authz_params(pTHX_ SV *c, const char **err) {
  return pox_request_params(aTHX_ c, POX_AUTHZ_PARAMS, "resource", err);
}

/* ---- responses ------------------------------------------------------------ */

/* A JSON PSGI triplet (owned) with Cache-Control: no-store. */
static SV *pox_json_response(pTHX_ int status, SV *data) {
  SV *body;
  AV *hdrs = newAV(), *barr = newAV(), *trip = newAV();
  dSP; int count; SV *ret;
  ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(data); PUTBACK;
  count = call_pv("File::Raw::JSON::file_json_encode", G_SCALAR | G_EVAL);
  SPAGAIN;
  ret = count > 0 ? POPs : NULL;   /* always balance the stack */
  body = (ret && !SvTRUE(ERRSV)) ? SvREFCNT_inc(ret) : newSVpvs("{}");
  PUTBACK; FREETMPS; LEAVE;
  av_push(hdrs, newSVpvs("Content-Type"));
  av_push(hdrs, newSVpvs("application/json"));
  av_push(hdrs, newSVpvs("Cache-Control"));
  av_push(hdrs, newSVpvs("no-store"));
  av_push(hdrs, newSVpvs("Pragma"));
  av_push(hdrs, newSVpvs("no-cache"));
  av_push(barr, body);
  av_push(trip, newSViv(status));
  av_push(trip, newRV_noinc((SV *)hdrs));
  av_push(trip, newRV_noinc((SV *)barr));
  return newRV_noinc((SV *)trip);
}

static SV *pox_error_json(pTHX_ int status, const char *error,
                          const char *desc) {
  HV *e = newHV();
  sv_2mortal((SV *)e);
  (void)hv_stores(e, "error", newSVpv(error, 0));
  if (desc) (void)hv_stores(e, "error_description", newSVpv(desc, 0));
  return pox_json_response(aTHX_ status, sv_2mortal(newRV_inc((SV *)e)));
}

/* A plain-text error page (for /authorize failures that must NOT
 * redirect). */
static SV *pox_text_response(pTHX_ int status, const char *text) {
  AV *hdrs = newAV(), *barr = newAV(), *trip = newAV();
  av_push(hdrs, newSVpvs("Content-Type"));
  av_push(hdrs, newSVpvs("text/plain; charset=utf-8"));
  av_push(barr, newSVpv(text, 0));
  av_push(trip, newSViv(status));
  av_push(trip, newRV_noinc((SV *)hdrs));
  av_push(trip, newRV_noinc((SV *)barr));
  return newRV_noinc((SV *)trip);
}

/* A 302 redirect triplet to url (owned). */
static SV *pox_redirect_response(pTHX_ SV *url) {
  AV *hdrs = newAV(), *barr = newAV(), *trip = newAV();
  av_push(hdrs, newSVpvs("Location"));
  av_push(hdrs, SvREFCNT_inc(url));
  av_push(hdrs, newSVpvs("Content-Length"));
  av_push(hdrs, newSVpvs("0"));
  av_push(trip, newSViv(302));
  av_push(trip, newRV_noinc((SV *)hdrs));
  av_push(trip, newRV_noinc((SV *)barr));
  return newRV_noinc((SV *)trip);
}

/* ---- store method calls --------------------------------------------------- */

static SV *pox_store_call(pTHX_ SV *store, const char *meth,
                          SV **args, int nargs) {
  dSP; int count, i; SV *r = NULL;
  ENTER; SAVETMPS; PUSHMARK(SP);
  EXTEND(SP, nargs + 1);
  PUSHs(store);
  for (i = 0; i < nargs; i++) PUSHs(args[i]);
  PUTBACK;
  count = call_method(meth, G_SCALAR | G_EVAL);
  SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) {
    r = POPs;
    /* an immortal (the store returned undef) is borrowed, not owned */
    if (!POX_IMMORTAL(r)) r = SvREFCNT_inc(r);
  }
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  return !r ? NULL : POX_IMMORTAL(r) ? r : sv_2mortal(r);
}

/* ---- JWT access token ----------------------------------------------------- */

/* Encode a claims hash and sign it with the server's key, as a mortal compact
 * JWS. `typ` goes in the protected header, which is what tells an access
 * token (at+jwt, RFC 9068) from an id_token (JWT) signed by the same key;
 * `what` names the token in the croak. */
static SV *pox_srv_sign(pTHX_ HV *srv, HV *claims, const char *typ,
                        const char *what) {
  SV *key = pox_srv_get(aTHX_ srv, "key");
  SV *kid = pox_srv_get(aTHX_ srv, "kid");
  SV *payload, *token = NULL;
  /* payload = File::Raw::JSON::file_json_encode(\%claims) */
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(sv_2mortal(newRV_inc((SV *)claims))); PUTBACK;
    count = call_pv("File::Raw::JSON::file_json_encode", G_SCALAR | G_EVAL);
    SPAGAIN;
    payload = (!SvTRUE(ERRSV) && count > 0) ? SvREFCNT_inc(POPs) : NULL;
    if (count > 0 && !payload) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (!payload) croak("Punk::OAuth2::Server: failed to encode %s claims", what);
  sv_2mortal(payload);

  /* Crypt::JWS::sign($key, $payload, alg=>?, kid=>?, typ=>$typ) */
  {
    dSP; int count;
    const char *alg = pox_srv_str(aTHX_ srv, "alg");
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(key);
    XPUSHs(payload);
    XPUSHs(sv_2mortal(newSVpvs("alg")));
    XPUSHs(sv_2mortal(newSVpv(alg ? alg : "ES256", 0)));
    XPUSHs(sv_2mortal(newSVpvs("kid")));
    XPUSHs(kid ? kid : &PL_sv_undef);
    XPUSHs(sv_2mortal(newSVpvs("typ")));
    XPUSHs(sv_2mortal(newSVpv(typ, 0)));
    PUTBACK;
    count = call_pv("Crypt::JWS::sign", G_SCALAR | G_EVAL);
    SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) token = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (!token) croak("Punk::OAuth2::Server: %s signing failed: %s", what,
                    SvPV_nolen(ERRSV));
  return sv_2mortal(token);
}

/* Mint a JWT access token (Crypt::JWS::sign) with the standard claims. */
static SV *pox_mint_at(pTHX_ HV *srv, SV *client_id, SV *user_id,
                       const char *scope, AV *resources, SV *extra) {
  HV *claims = newHV();
  IV now = (IV)time(NULL);
  IV ttl = pox_hv_iv(aTHX_ srv, "at_ttl", 600);
  SV *jti = pox_random_b64(aTHX_ 16);
  sv_2mortal((SV *)claims);
  (void)hv_stores(claims, "iss", newSVsv(pox_srv_get(aTHX_ srv, "issuer")));
  (void)hv_stores(claims, "sub",
                  user_id && SvOK(user_id) ? newSVsv(user_id)
                                           : newSVsv(client_id));
  /* RFC 8707: the audience is what this token may be spent on.
   *
   * Bound to the requested resource when the grant named one, so a token
   * minted for one resource server is refused by another that checks `aud`.
   * With no resource it stays the issuer, which is what every token carried
   * before resource indicators existed, so nothing already deployed moves. */
  if (resources && av_count(resources) == 1) {
    SV **e = av_fetch(resources, 0, 0);
    (void)hv_stores(claims, "aud",
                    newSVsv((e && *e) ? *e : &PL_sv_undef));
  }
  else if (resources && av_count(resources) > 1) {
    AV *aud = newAV();
    SSize_t i, n = av_count(resources);
    for (i = 0; i < n; i++) {
      SV **e = av_fetch(resources, i, 0);
      if (e && *e && SvOK(*e)) av_push(aud, newSVsv(*e));
    }
    (void)hv_stores(claims, "aud", newRV_noinc((SV *)aud));
  }
  else
    (void)hv_stores(claims, "aud", newSVsv(pox_srv_get(aTHX_ srv, "issuer")));
  (void)hv_stores(claims, "client_id", newSVsv(client_id));
  (void)hv_stores(claims, "exp", newSViv(now + ttl));
  (void)hv_stores(claims, "iat", newSViv(now));
  (void)hv_stores(claims, "jti", newSVsv(jti));
  if (scope && *scope) (void)hv_stores(claims, "scope", newSVpv(scope, 0));

  /* Private claims, merged last but NEVER over a registered one.
   *
   * Everything above is the protocol's: the issuer, the subject, the
   * audience, the expiry. A hook that could overwrite any of them could move
   * a token's audience to another resource server or push its expiry out,
   * which would make the hook a way around the checks rather than an addition
   * to them. So a collision leaves the registered claim standing. */
  if (extra && SvOK(extra)) {
    SV *decoded = SvROK(extra) ? extra : pox_decode_json_hash(aTHX_ extra);
    if (decoded && SvROK(decoded) && SvTYPE(SvRV(decoded)) == SVt_PVHV) {
      HV *eh = (HV *)SvRV(decoded);
      HE *he;
      hv_iterinit(eh);
      while ((he = hv_iternext(eh))) {
        I32 kl;
        const char *k = hv_iterkey(he, &kl);
        if (hv_exists(claims, k, kl)) continue;
        (void)hv_store(claims, k, kl, newSVsv(hv_iterval(eh, he)), 0);
      }
    }
  }

  return pox_srv_sign(aTHX_ srv, claims, "at+jwt", "AT");
}

/* ---- OpenID Connect --------------------------------------------------------- */

/* OIDC is on unless the server was built with a false `oidc`. With it on, a
 * code whose scope names `openid` is redeemed for an id_token as well, and
 * /userinfo answers. */
static int pox_oidc_on(pTHX_ HV *srv) {
  SV **v = hv_fetchs(srv, "oidc", 0);
  return !(v && *v && SvOK(*v)) || SvTRUE(*v);
}

/* Does a space-separated scope string carry exactly this token? */
static int pox_scope_has(pTHX_ SV *scope, const char *tok) {
  STRLEN sl, tl = strlen(tok), a = 0, b;
  const char *s;
  if (!scope || !SvOK(scope) || SvROK(scope)) return 0;
  s = SvPV_const(scope, sl);
  for (b = 0; b <= sl; b++)
    if (b == sl || s[b] == ' ') {
      if (b - a == tl && memEQ(s + a, tok, tl)) return 1;
      a = b + 1;
    }
  return 0;
}

/* A space-separated scope as a mortal AV of its tokens (empty, never NULL). */
static AV *pox_scope_list(pTHX_ SV *scope) {
  AV *out = (AV *)sv_2mortal((SV *)newAV());
  STRLEN sl, a = 0, b;
  const char *s;
  if (!scope || !SvOK(scope) || SvROK(scope)) return out;
  s = SvPV_const(scope, sl);
  for (b = 0; b <= sl; b++)
    if (b == sl || s[b] == ' ') {
      if (b > a) av_push(out, newSVpvn(s + a, b - a));
      a = b + 1;
    }
  return out;
}

/* An SV as a JSON string. A user id handed back by a hook or a store may well
 * be an integer, and OIDC Core 2 makes `sub` a string: an RP comparing the
 * id_token's "42" with userinfo's 42 would see two different users. */
static SV *pox_as_string(pTHX_ SV *v) {
  STRLEN l;
  const char *p = SvPV_const(v, l);
  SV *out = newSVpvn(p, l);
  if (SvUTF8(v)) SvUTF8_on(out);
  return out;
}

/* at_hash (OIDC Core 3.1.3.6): base64url of the left half of the hash of the
 * access token, the hash being the one the signing alg uses. Mortal, or NULL
 * for an alg this does not know the hash of - the claim is optional in the
 * code flow, and a wrong one would be worse than none. */
static SV *pox_at_hash(pTHX_ HV *srv, SV *at) {
  const char *alg = pox_srv_str(aTHX_ srv, "alg");
  STRLEN al, tl;
  const char *bits, *tp;
  SV *dig = NULL;
  if (!alg) alg = "ES256";
  al = strlen(alg);
  if (al < 5) return NULL;
  bits = alg + al - 3;
  tp = SvPVbyte(at, tl);
  if (strEQ(bits, "256"))
    dig = pox_sha256(aTHX_ (const unsigned char *)tp, tl);
  else if (strEQ(bits, "384") || strEQ(bits, "512")) {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVpvn(tp, tl))); PUTBACK;
    count = call_pv(strEQ(bits, "384") ? "Crypt::JWS::sha384"
                                       : "Crypt::JWS::sha512",
                    G_SCALAR | G_EVAL);
    SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) dig = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
    if (dig) sv_2mortal(dig);
  }
  if (!dig || !SvOK(dig) || SvCUR(dig) < 2) return NULL;
  return pox_b64url(aTHX_ (const unsigned char *)SvPVX(dig), SvCUR(dig) / 2);
}

/* ASCII case-insensitive equality (media types are case-insensitive). */
static int pox_ieq(const char *a, const char *b) {
  for (; *a && *b; a++, b++)
    if (toLOWER(*a) != toLOWER(*b)) return 0;
  return *a == *b;
}

/* Verify a JWT's signature against this server's own key and alg, and that
 * its protected header's typ is `typ` or `typ2` (case-insensitively; typ2
 * may be NULL). Returns the decoded claims HV (mortal) or NULL. The typ is
 * covered by the signature, so once that holds it is the server's word about
 * what kind of token this is, not the presenter's. */
static HV *pox_srv_verify_own(pTHX_ HV *srv, SV *token, const char *typ,
                              const char *typ2) {
  SV *key = pox_srv_get(aTHX_ srv, "key");
  SV *header = NULL, *payload = NULL, *claims;
  AV *algs = (AV *)sv_2mortal((SV *)newAV());
  if (!token || !SvOK(token) || SvROK(token) || !key) return NULL;
  av_push(algs, newSVpv(pox_srv_str(aTHX_ srv, "alg")
                        ? pox_srv_str(aTHX_ srv, "alg") : "ES256", 0));
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(token); XPUSHs(key);
    XPUSHs(sv_2mortal(newSVpvs("algs")));
    XPUSHs(sv_2mortal(newRV_inc((SV *)algs)));
    PUTBACK;
    count = call_pv("Crypt::JWS::verify", G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) payload = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (!payload) return NULL;
  sv_2mortal(payload);
  if (!SvOK(payload)) return NULL;
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(token); PUTBACK;
    count = call_pv("Crypt::JWS::peek", G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) header = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (!header) return NULL;
  sv_2mortal(header);
  if (!SvROK(header) || SvTYPE(SvRV(header)) != SVt_PVHV) return NULL;
  {
    SV **t = hv_fetchs((HV *)SvRV(header), "typ", 0);
    const char *tp;
    if (!t || !*t || !SvOK(*t) || SvROK(*t)) return NULL;
    tp = SvPV_nolen(*t);
    if (!pox_ieq(tp, typ) && !(typ2 && pox_ieq(tp, typ2))) return NULL;
  }
  claims = pox_decode_json_hash(aTHX_ payload);
  return claims ? (HV *)SvRV(claims) : NULL;
}

/* Verify a token as one of THIS server's access tokens: our key and alg, a
 * `typ` of at+jwt, our issuer, unexpired, and - when `audience` is given - an
 * `aud` that includes it. Returns the claims HV (mortal) or NULL.
 *
 * The typ check is what the id_token made necessary. Both are JWTs signed by
 * the same key and carrying a `sub`, so before it an id_token - which is
 * handed to the client, and travels onwards in places an access token never
 * goes - would have passed here as a bearer credential. The typ is in the
 * protected header, so once the signature holds it is the server's word, not
 * the presenter's. */
static HV *pox_srv_verify_at(pTHX_ HV *srv, SV *token, SV *audience) {
  HV *claims = pox_srv_verify_own(aTHX_ srv, token, "at+jwt",
                                  "application/at+jwt");
  if (!claims) return NULL;
  if (!pox_at_claims_ok(aTHX_ claims,
                        pox_srv_get(aTHX_ srv, "issuer")
                          ? pox_srv_get(aTHX_ srv, "issuer") : &PL_sv_undef,
                        audience ? audience : &PL_sv_undef, 0))
    return NULL;
  return claims;
}

/* Verify an id_token this server issued, as an id_token_hint (RP-Initiated
 * Logout 1.0, section 2): our key, typ JWT, our issuer, and a sub and aud.
 * Expiry is deliberately NOT checked - the specification asks the OP to
 * accept an expired hint, because an RP logs a user out long after the
 * id_token it holds has expired. The hint identifies; it authorizes nothing
 * beyond where the user may be sent afterwards. */
static HV *pox_srv_verify_idt(pTHX_ HV *srv, SV *token) {
  HV *claims = pox_srv_verify_own(aTHX_ srv, token, "JWT", NULL);
  SV *iss = pox_srv_get(aTHX_ srv, "issuer");
  SV *sub, *aud;
  if (!claims || !iss) return NULL;
  if (!pox_hv_str_eq(aTHX_ claims, "iss", iss)) return NULL;
  sub = pox_row_get(aTHX_ claims, "sub");
  aud = pox_row_get(aTHX_ claims, "aud");
  if (!sub || SvROK(sub) || !aud) return NULL;
  return claims;
}

/* The claims a scope releases (OIDC Core 5.4). */
static const char *POX_STD_CLAIMS[][2] = {
  { "name", "profile" }, { "family_name", "profile" },
  { "given_name", "profile" }, { "middle_name", "profile" },
  { "nickname", "profile" }, { "preferred_username", "profile" },
  { "profile", "profile" }, { "picture", "profile" },
  { "website", "profile" }, { "gender", "profile" },
  { "birthdate", "profile" }, { "zoneinfo", "profile" },
  { "locale", "profile" }, { "updated_at", "profile" },
  { "email", "email" }, { "email_verified", "email" },
  { "address", "address" },
  { "phone_number", "phone" }, { "phone_number_verified", "phone" },
  { NULL, NULL }
};

/* Claims that are the protocol's, and never the hook's to set. */
static const char *POX_RESERVED_CLAIMS[] = {
  "iss", "sub", "aud", "exp", "iat", "nbf", "jti", "nonce", "azp",
  "at_hash", "c_hash", "auth_time", "acr", "amr", "sid", "cnf",
  "client_id", "scope", NULL
};

/* The `userinfo` hook's answer, cut down to what the granted scope releases.
 * Returns a mortal HV, or NULL for nothing. *failed is set when the hook died,
 * which the callers turn into an error rather than a quietly thinner answer.
 *
 * The hook is told the scopes, and is expected to honour them. This is the
 * net under it: the easy mistake is to return the whole user record, and
 * without this a client granted `openid profile` would be handed the user's
 * email and phone number anyway. A standard claim whose scope was not granted
 * is dropped; a protocol claim is dropped, `sub` included, because the
 * subject is the token's and not the hook's to restate; anything else is the
 * application's own claim, passed as given. */
static HV *pox_user_claims(pTHX_ HV *srv, SV *c, SV *client, SV *user_id,
                           SV *scope, int *failed) {
  SV *hook = pox_srv_get(aTHX_ srv, "userinfo");
  AV *scopes;
  SV *r = NULL;
  HV *in, *out;
  HE *he;
  *failed = 0;
  if (!hook) return NULL;
  scopes = pox_scope_list(aTHX_ scope);
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(c); XPUSHs(client ? client : &PL_sv_undef); XPUSHs(user_id);
    XPUSHs(sv_2mortal(newRV_inc((SV *)scopes)));
    PUTBACK;
    count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (SvTRUE(ERRSV)) {
    warn("Punk::OAuth2::Server: userinfo hook died: %" SVf, SVfARG(ERRSV));
    sv_setpvs(ERRSV, "");
    SvREFCNT_dec(r);
    *failed = 1;
    return NULL;
  }
  if (!r) return NULL;
  sv_2mortal(r);
  if (!SvROK(r) || SvTYPE(SvRV(r)) != SVt_PVHV) return NULL;
  in = (HV *)SvRV(r);
  out = (HV *)sv_2mortal((SV *)newHV());
  hv_iterinit(in);
  while ((he = hv_iternext(in))) {
    I32 kl;
    const char *k = hv_iterkey(he, &kl);
    SV *v = hv_iterval(in, he);
    int i, skip = 0, is_bool = 0;
    if (!SvOK(v)) continue;
    for (i = 0; POX_RESERVED_CLAIMS[i]; i++)
      if ((I32)strlen(POX_RESERVED_CLAIMS[i]) == kl
          && memEQ(k, POX_RESERVED_CLAIMS[i], kl)) { skip = 1; break; }
    if (skip) continue;
    for (i = 0; POX_STD_CLAIMS[i][0]; i++)
      if ((I32)strlen(POX_STD_CLAIMS[i][0]) == kl
          && memEQ(k, POX_STD_CLAIMS[i][0], kl)) {
        if (!pox_scope_has(aTHX_ scope, POX_STD_CLAIMS[i][1])) skip = 1;
        is_bool = strEQ(POX_STD_CLAIMS[i][0], "email_verified")
               || strEQ(POX_STD_CLAIMS[i][0], "phone_number_verified");
        break;
      }
    if (skip) continue;
    /* the two booleans OIDC defines, as booleans: a Perl 1 would encode as a
     * JSON number, which strict RPs refuse */
    if (is_bool && !SvROK(v))
      (void)hv_store(out, k, kl, newRV_noinc(newSViv(SvTRUE(v) ? 1 : 0)), 0);
    else
      (void)hv_store(out, k, kl, newSVsv(v), 0);
  }
  return out;
}

/* Mint an id_token (OIDC Core 2) for a code redeemed by `client_id`, as a
 * mortal compact JWS. `aud` is the client and nothing else: an id_token says
 * who logged in to THAT client, and is not a credential for anything.
 * `idinfo` carries the sub this client is told (public or pairwise), and the
 * nonce, auth_time and acr bound to the code; `uclaims` is what
 * pox_user_claims released. */
static SV *pox_mint_id_token(pTHX_ HV *srv, SV *client_id, HV *idinfo,
                             SV *at, HV *uclaims) {
  HV *claims = (HV *)sv_2mortal((SV *)newHV());
  IV now = (IV)time(NULL);
  SV *ah = at ? pox_at_hash(aTHX_ srv, at) : NULL;
  SV *v;
  (void)hv_stores(claims, "iss", newSVsv(pox_srv_get(aTHX_ srv, "issuer")));
  (void)hv_stores(claims, "sub",
                  newSVsv(pox_row_get(aTHX_ idinfo, "sub")));
  (void)hv_stores(claims, "aud", pox_as_string(aTHX_ client_id));
  (void)hv_stores(claims, "exp",
                  newSViv(now + pox_hv_iv(aTHX_ srv, "at_ttl", 600)));
  (void)hv_stores(claims, "iat", newSViv(now));
  if ((v = pox_row_get(aTHX_ idinfo, "nonce")))
    (void)hv_stores(claims, "nonce", newSVsv(v));
  if ((v = pox_row_get(aTHX_ idinfo, "auth_time")))
    (void)hv_stores(claims, "auth_time", newSViv(SvIV(v)));
  if ((v = pox_row_get(aTHX_ idinfo, "acr")))
    (void)hv_stores(claims, "acr", pox_as_string(aTHX_ v));
  if (ah) (void)hv_stores(claims, "at_hash", newSVsv(ah));
  if (uclaims) {
    HE *he;
    hv_iterinit(uclaims);
    while ((he = hv_iternext(uclaims))) {
      I32 kl;
      const char *k = hv_iterkey(he, &kl);
      if (hv_exists(claims, k, kl)) continue;
      (void)hv_store(claims, k, kl, newSVsv(hv_iterval(uclaims, he)), 0);
    }
  }
  return pox_srv_sign(aTHX_ srv, claims, "JWT", "id_token");
}

/* Exact-string URI match against one of a client's registered sets -
 * redirect_uris, or post_logout_redirect_uris. The row's value may be a JSON
 * array string (the shipped DBI store) or already an arrayref (a custom
 * store) - both are accepted. Nothing registered matches nothing. */
static int pox_uri_registered(pTHX_ HV *client, const char *field,
                              SV *redirect_uri) {
  SV *uris = pox_row_get(aTHX_ client, field);
  SV *decoded = NULL;
  STRLEN want_l;
  const char *want;
  int ok = 0;
  if (!uris || !SvOK(redirect_uri)) return 0;
  want = SvPV_const(redirect_uri, want_l);
  if (SvROK(uris) && SvTYPE(SvRV(uris)) == SVt_PVAV) {
    decoded = SvREFCNT_inc(uris);   /* already an arrayref */
  }
  else {
    STRLEN jl;
    const char *jp = SvPV_const(uris, jl);
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVpvn(jp, jl))); PUTBACK;
    count = call_pv("File::Raw::JSON::file_json_decode", G_SCALAR | G_EVAL);
    SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) decoded = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (decoded && SvROK(decoded) && SvTYPE(SvRV(decoded)) == SVt_PVAV) {
    AV *av = (AV *)SvRV(decoded);
    SSize_t i, n = av_count(av);
    for (i = 0; i < n; i++) {
      SV **e = av_fetch(av, i, 0);
      STRLEN el;
      const char *ep;
      if (!e || !*e || !SvOK(*e)) continue;
      ep = SvPV_const(*e, el);
      if (el == want_l && memEQ(ep, want, want_l)) { ok = 1; break; }
    }
  }
  SvREFCNT_dec(decoded);
  return ok;
}

static int pox_redirect_ok(pTHX_ HV *client, SV *redirect_uri) {
  return pox_uri_registered(aTHX_ client, "redirect_uris", redirect_uri);
}

/* Read a registered list off a client row into a fresh mortal AV.
 *
 * The column is documented as space-separated, custom stores may hand back
 * an arrayref, and redirect_uris has always been allowed to be a JSON array,
 * so all three are accepted here. Returns NULL when the client registered
 * nothing at all, which the callers read as "nothing is allowed" - the same
 * way an empty redirect_uris matches no redirect_uri. */
static AV *pox_client_list(pTHX_ HV *client, const char *field, I32 flen) {
  SV **sp = hv_fetch(client, field, flen, 0);
  SV *v = sp ? *sp : NULL;
  AV *out;
  if (!v || !SvOK(v)) return NULL;
  out = (AV *)sv_2mortal((SV *)newAV());
  if (SvROK(v) && SvTYPE(SvRV(v)) == SVt_PVAV) {
    AV *src = (AV *)SvRV(v);
    SSize_t i, n = av_count(src);
    for (i = 0; i < n; i++) {
      SV **e = av_fetch(src, i, 0);
      if (e && *e && SvOK(*e)) av_push(out, newSVsv(*e));
    }
    return av_count(out) ? out : NULL;
  }
  {
    STRLEN sl;
    const char *s = SvPV_const(v, sl);
    STRLEN a = 0, b;
    if (sl && s[0] == '[') {                      /* a JSON array of names */
      dSP; int count; SV *dec = NULL;
      ENTER; SAVETMPS; PUSHMARK(SP);
      XPUSHs(sv_2mortal(newSVpvn(s, sl))); PUTBACK;
      count = call_pv("File::Raw::JSON::file_json_decode", G_SCALAR | G_EVAL);
      SPAGAIN;
      if (!SvTRUE(ERRSV) && count > 0) dec = SvREFCNT_inc(POPs);
      else if (count > 0) (void)POPs;
      PUTBACK; FREETMPS; LEAVE;
      if (dec) {
        sv_2mortal(dec);
        if (SvROK(dec) && SvTYPE(SvRV(dec)) == SVt_PVAV) {
          AV *src = (AV *)SvRV(dec);
          SSize_t i, n = av_count(src);
          for (i = 0; i < n; i++) {
            SV **e = av_fetch(src, i, 0);
            if (e && *e && SvOK(*e)) av_push(out, newSVsv(*e));
          }
          return av_count(out) ? out : NULL;
        }
      }
    }
    for (b = 0; b <= sl; b++)                     /* space or comma separated */
      if (b == sl || s[b] == ' ' || s[b] == ',' || s[b] == '\t') {
        if (b > a) av_push(out, newSVpvn(s + a, b - a));
        a = b + 1;
      }
  }
  return av_count(out) ? out : NULL;
}

/* exact membership of a registered list */
static int pox_list_has(pTHX_ AV *av, const char *want, STRLEN wl) {
  SSize_t i, n;
  if (!av) return 0;
  n = av_count(av);
  for (i = 0; i < n; i++) {
    SV **e = av_fetch(av, i, 0);
    STRLEN el;
    const char *ep;
    if (!e || !*e || !SvOK(*e)) continue;
    ep = SvPV_const(*e, el);
    if (el == wl && memEQ(ep, want, wl)) return 1;
  }
  return 0;
}

/* Is this client registered for this grant type? A client registered for
 * nothing may use nothing: the token endpoint dispatches on a grant_type the
 * client puts in the request body, so without this a client registered for
 * authorization_code alone can ask for client_credentials and be handed a
 * signed token for it. */
/* A parameter that may have arrived once or many times, as a mortal AV.
 *
 * Both parsers in front of this hand back a plain scalar for a single value
 * and an arrayref for a repeat, so every caller of a repeatable parameter
 * goes through here rather than guessing which it got. */
static AV *pox_sv_list(pTHX_ SV *v) {
  AV *out;
  if (!v || !SvOK(v)) return NULL;
  out = (AV *)sv_2mortal((SV *)newAV());
  if (SvROK(v) && SvTYPE(SvRV(v)) == SVt_PVAV) {
    AV *src = (AV *)SvRV(v);
    SSize_t i, n = av_count(src);
    for (i = 0; i < n; i++) {
      SV **e = av_fetch(src, i, 0);
      if (e && *e && SvOK(*e)) av_push(out, newSVsv(*e));
    }
  }
  else av_push(out, newSVsv(v));
  return av_count(out) ? out : NULL;
}

/* RFC 8707: is every requested resource one this client registered?
 *
 * Deny by default, the same rule redirect_uris follows: a client that
 * registered no resources may ask for none. Without that, any client could
 * name any resource and be handed a token audienced for it, which is the
 * whole thing resource indicators exist to prevent. */
static int pox_resources_ok(pTHX_ HV *client, AV *want) {
  AV *have;
  SSize_t i, n;
  if (!want || !av_count(want)) return 1;    /* asked for nothing */
  have = pox_client_list(aTHX_ client, "resources", 9);
  if (!have) return 0;                       /* registered nothing */
  n = av_count(want);
  for (i = 0; i < n; i++) {
    SV **e = av_fetch(want, i, 0);
    STRLEN wl;
    const char *wp;
    if (!e || !*e || !SvOK(*e)) continue;
    wp = SvPV_const(*e, wl);
    if (!pox_list_has(aTHX_ have, wp, wl)) return 0;
  }
  return 1;
}

/* A hashref as JSON bytes (mortal), or NULL. The private claims a `claims`
 * hook returns are stored and carried as JSON, because the columns that hold
 * them are TEXT and because what is minted has to be exactly what was
 * approved, not a structure rebuilt later. */
static SV *pox_claims_json(pTHX_ SV *ref) {
  dSP; int count; SV *out = NULL;
  if (!ref || !SvOK(ref) || !SvROK(ref)
      || SvTYPE(SvRV(ref)) != SVt_PVHV) return NULL;
  ENTER; SAVETMPS; PUSHMARK(SP);
  XPUSHs(ref); PUTBACK;
  count = call_pv("File::Raw::JSON::file_json_encode", G_SCALAR | G_EVAL);
  SPAGAIN;
  if (count > 0) { SV *r = POPs; if (!SvTRUE(ERRSV)) out = newSVsv(r); }
  PUTBACK; FREETMPS; LEAVE;
  return out ? sv_2mortal(out) : NULL;
}

/* The space-separated form a resource list is stored and re-read in. */
static SV *pox_join_list(pTHX_ AV *av) {
  SV *out = sv_2mortal(newSVpvs(""));
  SSize_t i, n;
  if (!av) return out;
  n = av_count(av);
  for (i = 0; i < n; i++) {
    SV **e = av_fetch(av, i, 0);
    if (!e || !*e || !SvOK(*e)) continue;
    if (SvCUR(out)) sv_catpvs(out, " ");
    sv_catsv(out, *e);
  }
  return out;
}

static int pox_grant_ok(pTHX_ HV *client, const char *gt) {
  AV *av = pox_client_list(aTHX_ client, "grant_types", 11);
  return pox_list_has(aTHX_ av, gt, strlen(gt));
}

/* Is every space-separated token of `scope` registered to this client?
 * An absent or empty request scope is always fine; it asks for nothing. */
static int pox_client_scope_ok(pTHX_ HV *client, SV *scope) {
  AV *av;
  STRLEN sl, a = 0, b;
  const char *s;
  if (!scope || !SvOK(scope)) return 1;
  s = SvPV_const(scope, sl);
  av = pox_client_list(aTHX_ client, "scopes", 6);
  for (b = 0; b <= sl; b++)
    if (b == sl || s[b] == ' ') {
      if (b > a && !pox_list_has(aTHX_ av, s + a, b - a)) return 0;
      a = b + 1;
    }
  return 1;
}

/* Redirect back to the client with error+state (RFC 6749). */
static SV *pox_authorize_error(pTHX_ SV *redirect_uri, const char *error,
                               SV *state, SV *iss) {
  SV *url = newSVsv(redirect_uri);
  STRLEN ul;
  const char *up = SvPV_const(url, ul);
  sv_catpvn(url, memchr(up, '?', ul) ? "&" : "?", 1);
  sv_catpvs(url, "error=");
  sv_catpv(url, error);
  if (state && SvOK(state)) {
    STRLEN sl; const char *sp = SvPV_const(state, sl);
    sv_catpvs(url, "&state=");
    sv_catsv(url, pox_uri_escape(aTHX_ sp, sl));
  }
  if (iss && SvOK(iss)) {
    STRLEN il; const char *ip = SvPV_const(iss, il);
    sv_catpvs(url, "&iss=");
    sv_catsv(url, pox_uri_escape(aTHX_ ip, il));
  }
  sv_2mortal(url);
  return pox_redirect_response(aTHX_ url);
}

/* ---- OpenID Connect: subjects, prompt, authentication freshness ----------- */

/* The host of an absolute URL: lowercased, without userinfo or port. Mortal,
 * or NULL when there is none. OIDC Core 8.1 computes pairwise subjects over
 * the "host component", so https://rp.example:8443/cb and https://rp.example/x
 * are one sector. */
static SV *pox_url_host(pTHX_ const char *u, STRLEN l) {
  const char *p = NULL, *end = u + l, *a, *h, *he;
  STRLEN i;
  SV *out;
  for (i = 0; i + 2 < l && i < 32; i++)
    if (u[i] == ':' && u[i + 1] == '/' && u[i + 2] == '/') { p = u + i + 3; break; }
  if (!p) return NULL;
  a = p;
  while (a < end && *a != '/' && *a != '?' && *a != '#') a++;
  h = p;
  { const char *at;                                 /* drop any userinfo */
    for (at = p; at < a; at++) if (*at == '@') h = at + 1; }
  if (h < a && *h == '[') {                          /* an IPv6 literal */
    he = h;
    while (he < a && *he != ']') he++;
    if (he < a) he++;
  }
  else {
    he = h;
    while (he < a && *he != ':') he++;
  }
  if (he <= h) return NULL;
  out = sv_2mortal(newSVpvn(h, he - h));
  { char *s = SvPVX(out); STRLEN n = SvCUR(out);
    for (i = 0; i < n; i++) s[i] = toLOWER(s[i]); }
  return out;
}

/* The sector a pairwise client's subjects belong to (OIDC Core 8.1): its
 * registered sector_identifier - a host, or a URL whose host is taken - or
 * else the one host all of its redirect_uris share. Mortal, or NULL with
 * *why set.
 *
 * Clients in one sector see one subject per user; that is what a sector is
 * for (one RP on several hosts). So the sector is never inferred from a
 * client whose redirect URIs span hosts: the spec makes that a registration
 * error, and guessing would either split one RP's users or merge two RPs'. */
static SV *pox_client_sector(pTHX_ HV *client, const char **why) {
  SV *si = pox_row_get(aTHX_ client, "sector_identifier");
  AV *uris;
  SV *sector = NULL;
  SSize_t i, n;
  if (si && SvCUR(si)) {
    STRLEN l;
    const char *s = SvPV_const(si, l);
    SV *h = pox_url_host(aTHX_ s, l);
    if (!h) {
      if (memchr(s, '/', l) || memchr(s, ':', l)) {
        *why = "sector_identifier is neither a host nor a URL";
        return NULL;
      }
      h = sv_2mortal(newSVpvn(s, l));
      { char *p = SvPVX(h); STRLEN k;
        for (k = 0; k < l; k++) p[k] = toLOWER(p[k]); }
    }
    return h;
  }
  uris = pox_client_list(aTHX_ client, "redirect_uris", 13);
  n = uris ? av_count(uris) : 0;
  for (i = 0; i < n; i++) {
    SV **e = av_fetch(uris, i, 0);
    STRLEN l;
    const char *s;
    SV *h;
    if (!e || !*e || !SvOK(*e)) continue;
    s = SvPV_const(*e, l);
    h = pox_url_host(aTHX_ s, l);
    if (!h) { *why = "a redirect_uri has no host"; return NULL; }
    if (!sector) sector = h;
    else if (sv_cmp(sector, h) != 0) {
      *why = "pairwise client's redirect_uris span hosts and it has no "
             "sector_identifier";
      return NULL;
    }
  }
  if (!sector) *why = "pairwise client has no redirect_uris";
  return sector;
}

/* Is this client's subject configuration usable? 0 with *why when not. Run
 * at /authorize, before the user is involved, so a misconfigured pairwise
 * client fails there rather than after a login. */
static int pox_subject_ok(pTHX_ HV *srv, HV *client, const char **why) {
  SV *st = pox_row_get(aTHX_ client, "subject_type");
  const char *sp;
  if (!st || !SvCUR(st)) return 1;
  sp = SvPV_nolen(st);
  if (strEQ(sp, "public")) return 1;
  /* Anything but the two known values fails closed: a typo for "pairwise"
   * silently treated as public would hand every RP the same identifier,
   * which is the one thing the client asked not to happen. */
  if (strNE(sp, "pairwise")) { *why = "unknown subject_type"; return 0; }
  if (!pox_srv_get(aTHX_ srv, "pairwise_salt")) {
    *why = "a pairwise client needs the server's pairwise_salt";
    return 0;
  }
  return pox_client_sector(aTHX_ client, why) != NULL;
}

/* The `sub` this client is told for this user (OIDC Core 8): the user id
 * itself for a public client, and for a pairwise one
 *
 *     base64url(HMAC-SHA256(pairwise_salt, sector || 0x00 || user_id))
 *
 * An HMAC rather than the spec's example of a plain hash over a salted
 * concatenation, because the key is then a key: without the salt nobody can
 * compute a user's subject for another sector, or test a guessed user id
 * against one. The NUL keeps "a.example"+"1x" and "a.example1"+"x" apart (a
 * host cannot contain one). Mortal, or NULL with *why set. */
static SV *pox_subject(pTHX_ HV *srv, HV *client, SV *user_id,
                       const char **why) {
  SV *st = pox_row_get(aTHX_ client, "subject_type");
  SV *salt, *sector, *msg, *uid, *mac;
  STRLEN kl, ml;
  const char *kp, *mp;
  if (!pox_subject_ok(aTHX_ srv, client, why)) return NULL;
  uid = sv_2mortal(pox_as_string(aTHX_ user_id));
  if (!st || !SvCUR(st) || strEQ(SvPV_nolen(st), "public")) return uid;
  salt = pox_srv_get(aTHX_ srv, "pairwise_salt");
  sector = pox_client_sector(aTHX_ client, why);
  msg = sv_2mortal(newSVsv(sector));
  sv_catpvn(msg, "\0", 1);
  { STRLEN ul; const char *up = SvPVutf8(uid, ul); sv_catpvn(msg, up, ul); }
  kp = SvPVbyte(salt, kl);
  mp = SvPVbyte(msg, ml);
  mac = sv_2mortal(pox_jws(aTHX)->hmac_sha256(aTHX_
          (const unsigned char *)kp, kl, (const unsigned char *)mp, ml));
  return pox_b64url(aTHX_ (const unsigned char *)SvPVX(mac), SvCUR(mac));
}

/* prompt (OIDC Core 3.1.2.1), as flags. `none` with anything else is an
 * invalid request; a value this server does not know is ignored, which is
 * what lets the set grow (the Prompt Create spec added `create`). */
#define POX_PROMPT_NONE    1
#define POX_PROMPT_LOGIN   2
#define POX_PROMPT_CONSENT 4
static int pox_prompt_flags(pTHX_ AV *prompt, int *bad) {
  int flags = 0;
  SSize_t i, n = av_count(prompt);
  *bad = 0;
  for (i = 0; i < n; i++) {
    SV **e = av_fetch(prompt, i, 0);
    const char *v = (e && *e) ? SvPV_nolen(*e) : "";
    if (strEQ(v, "none")) flags |= POX_PROMPT_NONE;
    else if (strEQ(v, "login")) flags |= POX_PROMPT_LOGIN;
    else if (strEQ(v, "consent")) flags |= POX_PROMPT_CONSENT;
  }
  if ((flags & POX_PROMPT_NONE) && n > 1) *bad = 1;
  return flags;
}

/* A decimal max_age: 1 and *out on success, 0 for anything else. */
static int pox_parse_max_age(pTHX_ SV *v, IV *out) {
  STRLEN l, i;
  const char *s = SvPV_const(v, l);
  IV n = 0;
  if (!l || l > 9) return 0;
  for (i = 0; i < l; i++) {
    if (s[i] < '0' || s[i] > '9') return 0;
    n = n * 10 + (s[i] - '0');
  }
  *out = n;
  return 1;
}

/* ---- hooks shared by /authorize and the device verification page --------- */

#define POX_AUTH_USER 0
#define POX_AUTH_PAGE 1
#define POX_AUTH_DENY 2
#define POX_AUTH_DIED 3
#define POX_AUTH_NONE 4

/* Call the authenticate hook as ($c, \%ri). On POX_AUTH_USER, *user_id (and
 * *auth_time and *acr, when an authenticated() result carried them) are set,
 * mortal. On POX_AUTH_PAGE, *page is the hook's response, OWNED: the caller
 * returns it from an SV* XSUB, whose RETVAL is mortalised for it, or
 * decrements it - never both (see the 0.08 Changes entry). */
static int pox_call_authenticate(pTHX_ HV *srv, SV *c, HV *ri, SV **user_id,
                                 SV **auth_time, SV **acr, SV **page) {
  SV *hook = pox_srv_get(aTHX_ srv, "authenticate");
  dSP; int count; SV *r = NULL;
  *user_id = *auth_time = *acr = *page = NULL;
  if (!hook) return POX_AUTH_NONE;
  ENTER; SAVETMPS; PUSHMARK(SP);
  XPUSHs(c); XPUSHs(sv_2mortal(newRV_inc((SV *)ri))); PUTBACK;
  count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (SvTRUE(ERRSV)) { SvREFCNT_dec(r); return POX_AUTH_DIED; }
  if (r && sv_isobject(r)
      && sv_derived_from(r, "Punk::OAuth2::Server::Authenticated")) {
    HV *ah = (HV *)SvRV(r);
    SV *u = pox_row_get(aTHX_ ah, "user_id");
    SV *t = pox_row_get(aTHX_ ah, "auth_time");
    SV *a = pox_row_get(aTHX_ ah, "acr");
    *user_id = u ? sv_2mortal(newSVsv(u)) : NULL;
    *auth_time = t ? sv_2mortal(newSViv(SvIV(t))) : NULL;
    *acr = a ? sv_2mortal(newSVsv(a)) : NULL;
    SvREFCNT_dec(r);
    return *user_id ? POX_AUTH_USER : POX_AUTH_DENY;
  }
  if (r && SvROK(r)) { *page = r; return POX_AUTH_PAGE; }
  if (!r || !SvOK(r)) { SvREFCNT_dec(r); return POX_AUTH_DENY; }
  *user_id = sv_2mortal(r);
  return POX_AUTH_USER;
}

/* The claims hook (optional), as ($c, $client, $user_id, \@scopes): the
 * private claims for the access token, as JSON (mortal), or NULL.
 *
 * Called where the user and the client are both known and the user has just
 * approved, and NOT at token time: the token request is the client talking,
 * and a claim it could influence then would be a claim the user never agreed
 * to. What comes back is bound to the code (or device authorization).
 *
 * This exists because a resource server usually needs to know something the
 * standard claims cannot say - which of the user's own credentials this
 * token acts as, which of their projects it is for. */
static SV *pox_call_claims_hook(pTHX_ HV *srv, SV *c, SV *client,
                                SV *user_id, SV *scope) {
  SV *hook = pox_srv_get(aTHX_ srv, "claims");
  SV *r = NULL, *out = NULL;
  dSP; int count;
  if (!hook) return NULL;
  ENTER; SAVETMPS; PUSHMARK(SP);
  XPUSHs(c); XPUSHs(client); XPUSHs(user_id);
  XPUSHs(sv_2mortal(newRV_inc((SV *)pox_scope_list(aTHX_ scope))));
  PUTBACK;
  count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
  if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
  else if (count > 0) (void)POPs;
  PUTBACK; FREETMPS; LEAVE;
  if (r) {
    out = pox_claims_json(aTHX_ r);
    SvREFCNT_dec(r);
  }
  return out;
}

/* GET or POST /authorize: validate client + exact redirect_uri (no redirect on
 * failure), require PKCE S256, run authenticate + consent hooks, mint a
 * code, 302 back with code+state+iss. */
static SV *pox_srv_authorize(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  const char *perr = NULL;
  /* GET: the query string. POST: the query string and the form body, with
   * a parameter sent twice refused here - before anything has been looked
   * up, so there is no verified redirect_uri yet and the answer is a page,
   * not a redirect. */
  HV *q = pox_authz_params(aTHX_ c, &perr);
  SV *client_id, *redirect_uri, *state, *scope, *nonce, *challenge, *method;
  SV *rtype, *resource;
  SV *iss = pox_srv_get(aTHX_ srv, "issuer");
  AV *rlist = NULL;
  SV *claims_json = NULL;
  SV *client, *user_id;
  /* OpenID Connect: what the request asks of the authentication, and what
   * the authenticate hook reports about it */
  AV *prompt_av;
  int prompt = 0, fresh = 0;
  IV max_age = 0, auth_after = 0;
  SV *max_age_sv, *auth_time = NULL, *acr = NULL;

  if (!q) return pox_text_response(aTHX_ 400, perr);
  client_id = pox_field(aTHX_ q, "client_id");
  redirect_uri = pox_field(aTHX_ q, "redirect_uri");
  state = pox_field(aTHX_ q, "state");
  scope = pox_field(aTHX_ q, "scope");
  nonce = pox_field(aTHX_ q, "nonce");
  challenge = pox_field(aTHX_ q, "code_challenge");
  method = pox_field(aTHX_ q, "code_challenge_method");
  rtype = pox_field(aTHX_ q, "response_type");
  /* RFC 8707, repeatable: a scalar for one and an arrayref for several, and
   * pox_sv_list flattens that difference. */
  resource = pox_field(aTHX_ q, "resource");

  if (!client_id)
    return pox_text_response(aTHX_ 400, "missing client_id");
  { SV *a[1]; a[0] = client_id;
    client = pox_store_call(aTHX_ store, "client_get", a, 1); }
  if (!client || !SvROK(client))
    return pox_text_response(aTHX_ 400, "unknown client");

  /* exact redirect_uri match, or a single registered URI as default */
  if (!redirect_uri)
    return pox_text_response(aTHX_ 400, "missing redirect_uri");
  if (!pox_redirect_ok(aTHX_ (HV *)SvRV(client), redirect_uri))
    return pox_text_response(aTHX_ 400, "redirect_uri mismatch");

  /* from here, errors go back to the client via redirect */
  if (!rtype || strNE(SvPV_nolen(rtype), "code"))
    return pox_authorize_error(aTHX_ redirect_uri, "unsupported_response_type",
                               state, iss);
  if (!challenge || !method || strNE(SvPV_nolen(method), "S256"))
    return pox_authorize_error(aTHX_ redirect_uri, "invalid_request",
                               state, iss);

  /* The registration decides what this client may ask for. Without these
   * two the query string did: a client registered for nothing but
   * authorization_code could name any scope it liked and have it copied into
   * the code record and signed into the access token, with the optional
   * consent hook the only thing in the way. */
  if (!pox_grant_ok(aTHX_ (HV *)SvRV(client), "authorization_code"))
    return pox_authorize_error(aTHX_ redirect_uri, "unauthorized_client",
                               state, iss);
  if (!pox_client_scope_ok(aTHX_ (HV *)SvRV(client), scope))
    return pox_authorize_error(aTHX_ redirect_uri, "invalid_scope",
                               state, iss);

  /* The registration decides which resources this client may be audienced
   * for, exactly as it decides redirect_uris and scopes. Deny by default: a
   * client that registered none may request none. */
  rlist = pox_sv_list(aTHX_ resource);
  if (rlist && !pox_resources_ok(aTHX_ (HV *)SvRV(client), rlist))
    return pox_authorize_error(aTHX_ redirect_uri, "invalid_target",
                               state, iss);

  /* OpenID Connect's request parameters. prompt=none with anything else is
   * invalid, and so is a max_age that is not a number of seconds. */
  {
    int bad = 0;
    prompt_av = pox_scope_list(aTHX_ pox_field(aTHX_ q, "prompt"));
    prompt = pox_prompt_flags(aTHX_ prompt_av, &bad);
    if (bad)
      return pox_authorize_error(aTHX_ redirect_uri, "invalid_request",
                                 state, iss);
    max_age_sv = pox_field(aTHX_ q, "max_age");
    if (max_age_sv && !pox_parse_max_age(aTHX_ max_age_sv, &max_age))
      return pox_authorize_error(aTHX_ redirect_uri, "invalid_request",
                                 state, iss);
  }

  /* A client whose `sub` cannot be computed - pairwise with no salt
   * configured, or with no sector to compute it for - fails here, before
   * anyone is asked to log in for a token that could not be issued. */
  {
    const char *why = NULL;
    if (!pox_subject_ok(aTHX_ srv, (HV *)SvRV(client), &why)) {
      warn("Punk::OAuth2::Server: client %" SVf ": %s",
           SVfARG(client_id), why);
      return pox_authorize_error(aTHX_ redirect_uri, "server_error",
                                 state, iss);
    }
  }

  /* How recent the authentication has to be. max_age asks for one no older
   * than that many seconds, and prompt=login for a fresh one, which OIDC
   * Core makes the same thing as max_age=0. The server holds no session, so
   * it cannot re-authenticate anyone itself: it tells the authenticate hook
   * the earliest acceptable auth_time, and then checks what the hook
   * reports. The leeway is what lets a login that has just happened count,
   * since the user arrives back here a few seconds after it. */
  if (max_age_sv || (prompt & POX_PROMPT_LOGIN)) {
    IV age = (prompt & POX_PROMPT_LOGIN) ? 0 : max_age;
    fresh = 1;
    auth_after = (IV)time(NULL) - age
               - pox_hv_iv(aTHX_ srv, "max_age_leeway", 60);
  }

  /* authenticate hook: called as ($c, \%request). Returns a user id, a
   * Punk::OAuth2::Server->authenticated(...) result carrying the user id
   * with auth_time and acr, or a reference (a login redirect) that
   * short-circuits. */
  {
    HV *ri = (HV *)sv_2mortal((SV *)newHV());
    SV *page = NULL;
    int rc;
    (void)hv_stores(ri, "client_id", newSVsv(client_id));
    (void)hv_stores(ri, "scopes",
                    newRV_inc((SV *)pox_scope_list(aTHX_ scope)));
    (void)hv_stores(ri, "prompt", newRV_inc((SV *)prompt_av));
    if (max_age_sv) (void)hv_stores(ri, "max_age", newSViv(max_age));
    if (fresh) (void)hv_stores(ri, "auth_after", newSViv(auth_after));
    { SV *v = pox_field(aTHX_ q, "acr_values");
      if (v) (void)hv_stores(ri, "acr_values",
                             newRV_inc((SV *)pox_scope_list(aTHX_ v))); }
    { SV *v = pox_field(aTHX_ q, "login_hint");
      if (v) (void)hv_stores(ri, "login_hint", newSVsv(v)); }
    rc = pox_call_authenticate(aTHX_ srv, c, ri, &user_id, &auth_time, &acr,
                               &page);
    if (rc == POX_AUTH_NONE)
      return pox_text_response(aTHX_ 500, "no authenticate hook");
    if (rc == POX_AUTH_DIED)
      return pox_text_response(aTHX_ 500, "authenticate failed");
    if (rc == POX_AUTH_PAGE) {
      /* A response means the hook wants to show the user something - a
       * login page. prompt=none forbids exactly that (OIDC Core 3.1.2.6),
       * so the RP is told login_required instead of being sent the page. */
      if (prompt & POX_PROMPT_NONE) {
        SvREFCNT_dec(page);
        return pox_authorize_error(aTHX_ redirect_uri, "login_required",
                                   state, iss);
      }
      return page;   /* owned: the XSUB's RETVAL mortalises it */
    }
    if (rc == POX_AUTH_DENY)
      return pox_authorize_error(aTHX_ redirect_uri, "access_denied",
                                 state, iss);
  }

  /* The hook was told the earliest acceptable auth_time. A hook that
   * answered without one, or with an older one, has not honoured it, and
   * an id_token claiming an authentication the RP did not get would be
   * worse than no id_token. Under prompt=none that is simply a user who has
   * to log in; otherwise it is the hook ignoring the request, and is warned
   * about. */
  if (fresh && (!auth_time || SvIV(auth_time) < auth_after)) {
    if (!(prompt & POX_PROMPT_NONE))
      warn("Punk::OAuth2::Server: the authenticate hook returned %s for a "
           "request that needs an authentication at or after %" IVdf
           " (max_age or prompt=login); answering login_required",
           auth_time ? "an older auth_time" : "no auth_time", auth_after);
    return pox_authorize_error(aTHX_ redirect_uri, "login_required",
                               state, iss);
  }

  /* consent hook (optional): called as ($c, $client, \@scopes, \@granted),
   * returns 1 approve / 0 deny / a reference to render.
   *
   * Consent is by scope. The recorded consent is the set of scopes the user
   * has approved for this client, and the hook is asked again whenever the
   * request reaches past it - so approving `openid` once does not approve
   * `openid email` later. \@granted is what was approved before, so a
   * consent page can show only what is new. An approval adds the requested
   * scopes to the record rather than replacing it. prompt=consent asks even
   * when nothing is new. */
  {
    SV *hook = pox_srv_get(aTHX_ srv, "consent");
    if (hook) {
      SV *prev = NULL;
      AV *want = pox_scope_list(aTHX_ scope);
      AV *granted;
      int covered = 1;
      SSize_t i, n;
      { SV *a[2]; a[0] = user_id; a[1] = client_id;
        prev = pox_store_call(aTHX_ store, "consent_get", a, 2); }
      if (prev && (!SvROK(prev) || SvTYPE(SvRV(prev)) != SVt_PVHV))
        prev = NULL;
      granted = pox_scope_list(aTHX_ prev
                  ? pox_row_get(aTHX_ (HV *)SvRV(prev), "scopes") : NULL);
      n = av_count(want);
      for (i = 0; i < n; i++) {
        SV **e = av_fetch(want, i, 0);
        STRLEN el;
        const char *ep = SvPV_const(*e, el);
        if (!pox_list_has(aTHX_ granted, ep, el)) { covered = 0; break; }
      }
      if (!prev || !covered || (prompt & POX_PROMPT_CONSENT)) {
        dSP; int count; SV *r = NULL;
        ENTER; SAVETMPS; PUSHMARK(SP);
        XPUSHs(c); XPUSHs(client);
        XPUSHs(sv_2mortal(newRV_inc((SV *)want)));
        XPUSHs(sv_2mortal(newRV_inc((SV *)granted)));
        PUTBACK;
        count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
        if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
        else if (count > 0) (void)POPs;
        PUTBACK; FREETMPS; LEAVE;
        /* Returned OWNED and not mortalised, exactly as the authenticate
         * hook's reference branch above does, and as every response helper
         * here does with newRV_noinc.
         *
         * The caller is an `SV *` XSUB, and xsubpp mortalises RETVAL itself.
         * Mortalising here as well scheduled a second decrement against the
         * one reference this holds, so the response was freed while the
         * server that called us still held it - a SIGSEGV in the host's
         * free_tmps, on a poisoned pointer, nowhere near this line. */
        if (r && SvROK(r)) {                       /* render consent */
          /* ...unless the RP asked for no UI at all (OIDC Core 3.1.2.6) */
          if (prompt & POX_PROMPT_NONE) {
            SvREFCNT_dec(r);
            return pox_authorize_error(aTHX_ redirect_uri,
                                       "consent_required", state, iss);
          }
          return r;
        }
        if (!r || !SvTRUE(r)) { SvREFCNT_dec(r);
          return pox_authorize_error(aTHX_ redirect_uri, "access_denied",
                                     state, iss); }
        SvREFCNT_dec(r);
        {
          SV *all = sv_2mortal(newSVsv(pox_join_list(aTHX_ granted)));
          for (i = 0; i < n; i++) {
            SV **e = av_fetch(want, i, 0);
            STRLEN el;
            const char *ep = SvPV_const(*e, el);
            if (pox_list_has(aTHX_ granted, ep, el)) continue;
            if (SvCUR(all)) sv_catpvs(all, " ");
            sv_catpvn(all, ep, el);
          }
          { SV *a[3]; a[0] = user_id; a[1] = client_id; a[2] = all;
            (void)pox_store_call(aTHX_ store, "consent_put", a, 3); }
        }
      }
    }
  }

  /* claims hook (optional): private claims for the access token. Called
   * here, where the user has just approved, and bound to the code: see
   * pox_call_claims_hook. */
  claims_json = pox_call_claims_hook(aTHX_ srv, c, client, user_id, scope);

  /* mint the code */
  {
    SV *code = pox_random_b64(aTHX_ 32);
    HV *rec = newHV();
    sv_2mortal((SV *)rec);
    (void)hv_stores(rec, "client_id", newSVsv(client_id));
    (void)hv_stores(rec, "user_id", newSVsv(user_id));
    (void)hv_stores(rec, "redirect_uri", newSVsv(redirect_uri));
    if (scope) (void)hv_stores(rec, "scope", newSVsv(scope));
    if (nonce) (void)hv_stores(rec, "nonce", newSVsv(nonce));
    /* Bound to the code, so the token exchanged for it cannot name a
     * resource the user never approved. */
    if (rlist)
      (void)hv_stores(rec, "resource", newSVsv(pox_join_list(aTHX_ rlist)));
    if (claims_json)
      (void)hv_stores(rec, "claims", newSVsv(claims_json));
    /* when and how the user authenticated, for the id_token's auth_time
     * and acr */
    if (auth_time) (void)hv_stores(rec, "auth_time", newSViv(SvIV(auth_time)));
    if (acr) (void)hv_stores(rec, "acr", newSVsv(acr));
    (void)hv_stores(rec, "code_challenge", newSVsv(challenge));
    (void)hv_stores(rec, "expires", newSViv((IV)time(NULL) + 600));
    { SV *a[2]; a[0] = code; a[1] = sv_2mortal(newRV_inc((SV *)rec));
      (void)pox_store_call(aTHX_ store, "code_put", a, 2); }
    {
      SV *url = newSVsv(redirect_uri);
      STRLEN ul; const char *up = SvPV_const(url, ul);
      STRLEN cl; const char *cp = SvPV_const(code, cl);
      sv_catpvn(url, memchr(up, '?', ul) ? "&" : "?", 1);
      sv_catpvs(url, "code=");
      sv_catsv(url, pox_uri_escape(aTHX_ cp, cl));
      if (state) { STRLEN sl; const char *sp = SvPV_const(state, sl);
        sv_catpvs(url, "&state="); sv_catsv(url, pox_uri_escape(aTHX_ sp, sl)); }
      if (iss) { STRLEN il; const char *ip = SvPV_const(iss, il);
        sv_catpvs(url, "&iss="); sv_catsv(url, pox_uri_escape(aTHX_ ip, il)); }
      sv_2mortal(url);
      return pox_redirect_response(aTHX_ url);
    }
  }
}

/* ---- OAuth 2.0 Device Authorization Grant (RFC 8628): codes -------------- */

#define POX_DEVICE_GRANT "urn:ietf:params:oauth:grant-type:device_code"

/* The user code alphabet: twenty consonants. No vowels, so no code spells a
 * word, and none of 0/O or 1/I to misread - RFC 8628 section 6.1's own
 * suggestion. Eight of them is log2(20^8) = 34.6 bits: enough only together
 * with the attempt limit, which is why the verification page refuses to
 * look a code up at all when it cannot count attempts. */
static const char POX_UC_ALPHABET[] = "BCDFGHJKLMNPQRSTVWXZ";
#define POX_UC_LEN 8

static int pox_device_on(pTHX_ HV *srv) {
  SV *v = pox_srv_get(aTHX_ srv, "device_on");
  return v && SvTRUE(v);
}

/* A fresh user code, 8 letters, mortal. Bytes >= 240 are drawn again rather
 * than reduced mod 20, which would make the first 16 letters likelier. */
static SV *pox_user_code_new(pTHX) {
  const jws_abi *J = pox_jws(aTHX);
  char buf[POX_UC_LEN];
  int n = 0;
  while (n < POX_UC_LEN) {
    SV *raw = sv_2mortal(J->random_bytes(aTHX_ 32));
    STRLEN rl, i;
    const unsigned char *rp = (const unsigned char *)SvPVbyte(raw, rl);
    for (i = 0; i < rl && n < POX_UC_LEN; i++)
      if (rp[i] < 240) buf[n++] = POX_UC_ALPHABET[rp[i] % 20];
  }
  return sv_2mortal(newSVpvn(buf, POX_UC_LEN));
}

/* A user code as typed - any case, with or without the dash or spaces - in
 * its canonical 8-letter form (mortal), or NULL when it cannot be one. */
static SV *pox_user_code_norm(pTHX_ SV *in) {
  char buf[POX_UC_LEN];
  STRLEN l, i;
  const char *s;
  int n = 0;
  if (!in || !SvOK(in) || SvROK(in)) return NULL;
  s = SvPV_const(in, l);
  if (l > 64) return NULL;
  for (i = 0; i < l; i++) {
    char ch = toUPPER(s[i]);
    if (ch == '-' || ch == ' ') continue;
    if (!strchr(POX_UC_ALPHABET, ch) || ch == '\0') return NULL;
    if (n == POX_UC_LEN) return NULL;
    buf[n++] = ch;
  }
  return n == POX_UC_LEN ? sv_2mortal(newSVpvn(buf, POX_UC_LEN)) : NULL;
}

/* XXXX-XXXX, as it is shown to the user and on the device. */
static SV *pox_user_code_display(pTHX_ SV *code) {
  const char *p = SvPV_nolen(code);
  SV *out = sv_2mortal(newSVpvn(p, 4));
  sv_catpvs(out, "-");
  sv_catpvn(out, p + 4, 4);
  return out;
}

/* Client authentication for the token/revoke/introspect endpoints:
 * Basic header or body client_id/client_secret. Returns the client row
 * (mortal) on success, NULL on failure. For a public client (no secret
 * registered), body client_id alone authenticates. */
static HV *pox_client_auth(pTHX_ HV *srv, SV *c, HV *form) {
  SV *store = pox_srv_get(aTHX_ srv, "store");
  SV *cid = NULL, *csecret = NULL;
  SV *client;
  SV *auth;

  /* Basic header */
  { SV *req = NULL, *hv = NULL;
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(c); PUTBACK;
    count = call_method("req", G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) req = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
    if (req) { sv_2mortal(req);
      ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(req);
      XPUSHs(sv_2mortal(newSVpvs("Authorization"))); PUTBACK;
      count = call_method("header", G_SCALAR | G_EVAL); SPAGAIN;
      if (!SvTRUE(ERRSV) && count > 0) hv = SvREFCNT_inc(POPs);
      else if (count > 0) (void)POPs;
      PUTBACK; FREETMPS; LEAVE;
      if (hv) sv_2mortal(hv);
    }
    auth = hv;
  }
  if (auth && SvOK(auth)) {
    STRLEN al; const char *ap = SvPV_const(auth, al);
    if (al > 6 && strnEQ(ap, "Basic ", 6)) {
      dSP; int count; SV *dec = NULL;
      ENTER; SAVETMPS; PUSHMARK(SP);
      XPUSHs(sv_2mortal(newSVpvn(ap + 6, al - 6))); PUTBACK;
      count = call_pv("MIME::Base64::decode_base64", G_SCALAR | G_EVAL);
      SPAGAIN;
      if (!SvTRUE(ERRSV) && count > 0) dec = SvREFCNT_inc(POPs);
      else if (count > 0) (void)POPs;
      PUTBACK; FREETMPS; LEAVE;
      if (dec) { sv_2mortal(dec);
        STRLEN dl; const char *dp = SvPV_const(dec, dl);
        const char *colon = memchr(dp, ':', dl);
        if (colon) {
          /* pox_urldecode already returns a mortal SV */
          cid = pox_urldecode(aTHX_ dp, colon - dp);
          csecret = pox_urldecode(aTHX_ colon + 1, dl - (colon - dp) - 1);
        }
      }
    }
  }
  if (!cid) {
    cid = pox_field(aTHX_ form, "client_id");
    csecret = pox_field(aTHX_ form, "client_secret");
  }
  if (!cid) return NULL;

  { SV *a[1]; a[0] = cid;
    client = pox_store_call(aTHX_ store, "client_get", a, 1); }
  if (!client || !SvROK(client)) return NULL;
  {
    HV *ch = (HV *)SvRV(client);
    SV *digest = pox_row_get(aTHX_ ch, "secret_digest");
    if (!digest || !SvOK(digest) || !SvCUR(digest)) {
      /* public client: no secret required */
      return ch;
    }
    if (!csecret) return NULL;
    {
      SV *given = pox_digest(aTHX_ csecret);
      if (!pox_ct_eq_sv(aTHX_ given, digest)) return NULL;
    }
    return ch;
  }
}

/* Build a token response hash (access_token/token_type/expires_in/
 * refresh_token/scope, and an id_token when idinfo is given) and issue a
 * rotated refresh token. */
static SV *pox_token_success(pTHX_ HV *srv, SV *client_id, SV *user_id,
                             const char *scope, int with_refresh,
                             AV *resources, SV *extra,
                             HV *idinfo, HV *uclaims) {
  SV *store = pox_srv_get(aTHX_ srv, "store");
  HV *resp = newHV();
  SV *at = pox_mint_at(aTHX_ srv, client_id, user_id, scope, resources, extra);
  IV at_ttl = pox_hv_iv(aTHX_ srv, "at_ttl", 600);
  sv_2mortal((SV *)resp);
  (void)hv_stores(resp, "access_token", newSVsv(at));
  if (idinfo)
    (void)hv_stores(resp, "id_token",
                    newSVsv(pox_mint_id_token(aTHX_ srv, client_id, idinfo,
                                              at, uclaims)));
  (void)hv_stores(resp, "token_type", newSVpvs("Bearer"));
  (void)hv_stores(resp, "expires_in", newSViv(at_ttl));
  if (scope && *scope) (void)hv_stores(resp, "scope", newSVpv(scope, 0));
  if (with_refresh) {
    SV *rt = pox_random_b64(aTHX_ 32);
    SV *family = pox_random_b64(aTHX_ 16);
    HV *rec = newHV();
    sv_2mortal((SV *)rec);
    (void)hv_stores(rec, "family_id", newSVsv(family));
    (void)hv_stores(rec, "client_id", newSVsv(client_id));
    if (user_id && SvOK(user_id))
      (void)hv_stores(rec, "user_id", newSVsv(user_id));
    if (scope && *scope) (void)hv_stores(rec, "scope", newSVpv(scope, 0));
    /* Carried on the refresh token so a rotation mints for the same
     * audience. Without it, refreshing would quietly widen a token back to
     * the issuer. */
    if (resources && av_count(resources))
      (void)hv_stores(rec, "resource",
                      newSVsv(pox_join_list(aTHX_ resources)));
    if (extra && SvOK(extra) && !SvROK(extra))
      (void)hv_stores(rec, "claims", newSVsv(extra));
    (void)hv_stores(rec, "expires",
      newSViv((IV)time(NULL) + pox_hv_iv(aTHX_ srv, "rt_ttl", 30*86400)));
    { SV *a[2]; a[0] = rt; a[1] = sv_2mortal(newRV_inc((SV *)rec));
      (void)pox_store_call(aTHX_ store, "refresh_put", a, 2); }
    (void)hv_stores(resp, "refresh_token", newSVsv(rt));
  }
  return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)resp)));
}

/* OpenID Connect: when a grant carrying `openid` is redeemed for a user, the
 * id_token's inputs. *idinfo gets the sub this client is told (public or
 * pairwise) and the nonce, auth_time and acr the grant's record `rh` carries;
 * *uclaims what the userinfo hook releases. Both stay NULL when no id_token
 * is due. Returns 0 when the token cannot be issued (a subject that cannot be
 * computed, a userinfo hook that died), which the caller answers with
 * server_error rather than a quietly incomplete identity. */
static int pox_build_idinfo(pTHX_ HV *srv, SV *c, HV *client, SV *uid,
                            SV *scope, HV *rh, HV **idinfo, HV **uclaims) {
  int failed = 0;
  const char *why = NULL;
  SV *sub, *v;
  *idinfo = NULL;
  *uclaims = NULL;
  if (!uid || !pox_oidc_on(aTHX_ srv) || !pox_scope_has(aTHX_ scope, "openid"))
    return 1;
  sub = pox_subject(aTHX_ srv, client, uid, &why);
  if (!sub) {
    SV *cid = pox_row_get(aTHX_ client, "client_id");
    warn("Punk::OAuth2::Server: client %" SVf ": %s",
         SVfARG(cid ? cid : &PL_sv_undef), why);
    return 0;
  }
  *uclaims = pox_user_claims(aTHX_ srv, c,
               sv_2mortal(newRV_inc((SV *)client)), uid, scope, &failed);
  if (failed) return 0;
  *idinfo = (HV *)sv_2mortal((SV *)newHV());
  (void)hv_stores(*idinfo, "sub", newSVsv(sub));
  if ((v = pox_row_get(aTHX_ rh, "nonce")))
    (void)hv_stores(*idinfo, "nonce", newSVsv(v));
  if ((v = pox_row_get(aTHX_ rh, "auth_time")))
    (void)hv_stores(*idinfo, "auth_time", newSVsv(v));
  if ((v = pox_row_get(aTHX_ rh, "acr")))
    (void)hv_stores(*idinfo, "acr", newSVsv(v));
  return 1;
}

/* POST /token: the grants. */
static SV *pox_srv_token(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  HV *form = pox_parse_form(aTHX_ pox_req_body(aTHX_ c));
  HV *client = pox_client_auth(aTHX_ srv, c, form);
  SV *grant = pox_field(aTHX_ form, "grant_type");
  const char *gt;

  if (!client)
    return pox_error_json(aTHX_ 401, "invalid_client", NULL);
  gt = grant ? SvPV_nolen(grant) : "";
  /* The grant type arrives in the request body, so it is the client's choice
   * of arm, not the registration's, unless this says otherwise. */
  if (*gt && !pox_grant_ok(aTHX_ client, gt))
    return pox_error_json(aTHX_ 400, "unauthorized_client", NULL);
  {
    SV *cid = pox_row_get(aTHX_ client, "client_id");

    if (strEQ(gt, "authorization_code")) {
      SV *code = pox_field(aTHX_ form, "code");
      SV *ruri = pox_field(aTHX_ form, "redirect_uri");
      SV *verifier = pox_field(aTHX_ form, "code_verifier");
      SV *rec;
      if (!code) return pox_error_json(aTHX_ 400, "invalid_request", NULL);
      { SV *a[1]; a[0] = code;
        rec = pox_store_call(aTHX_ store, "code_take", a, 1); }
      if (!rec || !SvROK(rec))
        return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
      {
        HV *rh = (HV *)SvRV(rec);
        SV *rcid = pox_row_get(aTHX_ rh, "client_id");
        SV *rruri = pox_row_get(aTHX_ rh, "redirect_uri");
        SV *chal = pox_row_get(aTHX_ rh, "code_challenge");
        SV *exp = pox_row_get(aTHX_ rh, "expires");
        SV *scope = pox_row_get(aTHX_ rh, "scope");
        SV *uid = pox_row_get(aTHX_ rh, "user_id");
        /* bindings must match */
        if (!rcid || sv_cmp(rcid, cid) != 0)
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        if (exp && SvIV(exp) < (IV)time(NULL))
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        if (!ruri || !rruri || sv_cmp(ruri, rruri) != 0)
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        /* PKCE: S256(verifier) == stored challenge (constant time) */
        if (!verifier) return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        {
          STRLEN vl; const char *vp = SvPVbyte(verifier, vl);
          SV *dig = pox_sha256(aTHX_ (const unsigned char *)vp, vl);
          SV *got = pox_b64url(aTHX_ (const unsigned char *)SvPVX(dig),
                               SvCUR(dig));
          if (!chal || !pox_ct_eq_sv(aTHX_ got, chal))
            return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        }
        /* the scope was checked when the code was minted; check it again in
         * case the registration has been narrowed since */
        if (!pox_client_scope_ok(aTHX_ client, scope))
          return pox_error_json(aTHX_ 400, "invalid_scope", NULL);
        /* RFC 8707: a token request may narrow to a resource the code was
         * issued for, and may not reach past it. Naming one the code does
         * not carry is invalid_target, not a quietly wider token. */
        {
          AV *granted = pox_client_list(aTHX_ rh, "resource", 8);
          AV *want = pox_sv_list(aTHX_ pox_field(aTHX_ form, "resource"));
          if (want) {
            SSize_t i, n = av_count(want);
            for (i = 0; i < n; i++) {
              SV **e = av_fetch(want, i, 0);
              STRLEN wl;
              const char *wp;
              if (!e || !*e || !SvOK(*e)) continue;
              wp = SvPV_const(*e, wl);
              if (!granted || !pox_list_has(aTHX_ granted, wp, wl))
                return pox_error_json(aTHX_ 400, "invalid_target", NULL);
            }
          }
          /* OpenID Connect: a code issued for `openid` is redeemed for an
           * id_token too. The userinfo hook runs here, on the client's
           * back-channel request - so it looks the user up by id, not by
           * any session - and if it dies the exchange fails rather than
           * issuing an identity with the profile silently missing. The code
           * is already spent by then; the client starts again. */
          {
            HV *uclaims = NULL, *idinfo = NULL;
            if (!pox_build_idinfo(aTHX_ srv, c, client, uid, scope, rh,
                                  &idinfo, &uclaims))
              return pox_error_json(aTHX_ 500, "server_error", NULL);
            return pox_token_success(aTHX_ srv, cid, uid,
                                     scope ? SvPV_nolen(scope) : "", 1,
                                     want ? want : granted,
                                     pox_row_get(aTHX_ rh, "claims"),
                                     idinfo, uclaims);
          }
        }
      }
    }

    if (strEQ(gt, "refresh_token")) {
      SV *rt = pox_field(aTHX_ form, "refresh_token");
      SV *rec;
      if (!rt) return pox_error_json(aTHX_ 400, "invalid_request", NULL);
      { SV *a[1]; a[0] = rt;
        rec = pox_store_call(aTHX_ store, "refresh_take", a, 1); }
      if (!rec || !SvROK(rec))
        return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
      {
        HV *rh = (HV *)SvRV(rec);
        SV *revoked = pox_row_get(aTHX_ rh, "revoked");
        SV *rotated = pox_row_get(aTHX_ rh, "rotated_to");
        SV *family = pox_row_get(aTHX_ rh, "family_id");
        SV *rcid = pox_row_get(aTHX_ rh, "client_id");
        SV *uid = pox_row_get(aTHX_ rh, "user_id");
        SV *scope = pox_row_get(aTHX_ rh, "scope");
        SV *exp = pox_row_get(aTHX_ rh, "expires");
        if (!rcid || sv_cmp(rcid, cid) != 0)
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        if (revoked && SvTRUE(revoked))
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        /* reuse detection: an already-rotated token means theft ->
         * revoke the whole family */
        if (rotated && SvOK(rotated) && SvCUR(rotated)) {
          if (family) { SV *a[1]; a[0] = family;
            (void)pox_store_call(aTHX_ store, "refresh_revoke_family", a, 1); }
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        }
        if (exp && SvIV(exp) < (IV)time(NULL))
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        /* a refresh token outlives a registration change, so the scope it
         * carries has to be re-checked rather than trusted */
        if (!pox_client_scope_ok(aTHX_ client, scope))
          return pox_error_json(aTHX_ 400, "invalid_scope", NULL);
        /* rotate: mint a new refresh in the same family, mark old
         * rotated */
        {
          SV *newrt = pox_random_b64(aTHX_ 32);
          HV *nrec = newHV();
          HV *resp = newHV();
          /* The audience the original grant was issued for, re-read from the
           * refresh record rather than from the request, so a rotation can
           * never widen it. */
          AV *rres = pox_client_list(aTHX_ rh, "resource", 8);
          SV *rclaims = pox_row_get(aTHX_ rh, "claims");
          SV *at = pox_mint_at(aTHX_ srv, cid, uid,
                               scope ? SvPV_nolen(scope) : "", rres, rclaims);
          sv_2mortal((SV *)nrec);
          sv_2mortal((SV *)resp);
          (void)hv_stores(nrec, "family_id", newSVsv(family));
          (void)hv_stores(nrec, "client_id", newSVsv(cid));
          if (uid && SvOK(uid)) (void)hv_stores(nrec, "user_id", newSVsv(uid));
          if (scope) (void)hv_stores(nrec, "scope", newSVsv(scope));
          /* Copied onto the replacement, or the SECOND rotation would mint
           * for the issuer again: the audience would survive one refresh and
           * silently widen on the next. */
          if (rres && av_count(rres))
            (void)hv_stores(nrec, "resource",
                            newSVsv(pox_join_list(aTHX_ rres)));
          /* Copied for the same reason, and with the same failure mode if it
           * is not: the claims would survive one rotation and vanish on the
           * next. */
          if (rclaims && SvOK(rclaims))
            (void)hv_stores(nrec, "claims", newSVsv(rclaims));
          (void)hv_stores(nrec, "expires",
            newSViv((IV)time(NULL) + pox_hv_iv(aTHX_ srv, "rt_ttl", 30*86400)));
          { SV *a[2]; a[0] = newrt; a[1] = sv_2mortal(newRV_inc((SV *)nrec));
            (void)pox_store_call(aTHX_ store, "refresh_put", a, 2); }
          { SV *nd = pox_digest(aTHX_ newrt);
            SV *a[2]; a[0] = rt; a[1] = nd;
            (void)pox_store_call(aTHX_ store, "refresh_rotate", a, 2); }
          (void)hv_stores(resp, "access_token", newSVsv(at));
          (void)hv_stores(resp, "token_type", newSVpvs("Bearer"));
          (void)hv_stores(resp, "expires_in",
                          newSViv(pox_hv_iv(aTHX_ srv, "at_ttl", 600)));
          if (scope) (void)hv_stores(resp, "scope", newSVsv(scope));
          (void)hv_stores(resp, "refresh_token", newSVsv(newrt));
          return pox_json_response(aTHX_ 200,
                                   sv_2mortal(newRV_inc((SV *)resp)));
        }
      }
    }

    if (strEQ(gt, "client_credentials")) {
      SV *scope = pox_field(aTHX_ form, "scope");
      /* RFC 6749 4.4: this grant is for a confidential client. A public
       * client authenticates on a client_id anyone can read out of a browser,
       * so it must not be able to trade one for a token of its own. */
      SV *digest = pox_row_get(aTHX_ client, "secret_digest");
      SV *pub = pox_row_get(aTHX_ client, "is_public");
      if (!digest || !SvOK(digest) || !SvCUR(digest) || (pub && SvTRUE(pub)))
        return pox_error_json(aTHX_ 401, "invalid_client", NULL);
      if (!pox_client_scope_ok(aTHX_ client, scope))
        return pox_error_json(aTHX_ 400, "invalid_scope", NULL);
      /* `openid` asks for the end-user's identity, and this grant has no
       * end-user. It is refused rather than ignored because it is what
       * /userinfo admits a token on: a client_credentials token carrying it
       * would read back a profile for a `sub` that is a client id, which is
       * somebody's profile as soon as a user id and a client id coincide. */
      if (pox_oidc_on(aTHX_ srv) && pox_scope_has(aTHX_ scope, "openid"))
        return pox_error_json(aTHX_ 400, "invalid_scope",
                              "openid needs an end-user");
      /* RFC 8707 on this grant: there is no code to have bound a resource
       * and no user to have approved one, so the registration is the only
       * authority over what this token may be audienced for. */
      {
        AV *want = pox_sv_list(aTHX_ pox_field(aTHX_ form, "resource"));
        if (want && !pox_resources_ok(aTHX_ client, want))
          return pox_error_json(aTHX_ 400, "invalid_target", NULL);
        return pox_token_success(aTHX_ srv, cid, &PL_sv_undef,
                                 scope ? SvPV_nolen(scope) : "", 0, want,
                                 NULL, NULL, NULL);
      }
    }

    /* RFC 8628 section 3.4: the device polling for the outcome of its
     * authorization. Four answers other than tokens (section 3.5), all 400:
     * authorization_pending while the user has not decided, slow_down when
     * it polls faster than it was told (and the interval grows by 5s, for
     * this and every later poll), access_denied once the user has said no,
     * and expired_token once the code's lifetime is over. */
    if (strEQ(gt, POX_DEVICE_GRANT) && pox_device_on(aTHX_ srv)) {
      SV *dc = pox_field(aTHX_ form, "device_code");
      SV *rec;
      HV *rh;
      SV *rcid, *status, *exp, *did;
      IV now = (IV)time(NULL);
      const char *st;
      if (!dc) return pox_error_json(aTHX_ 400, "invalid_request", NULL);
      { SV *a[1]; a[0] = dc;
        rec = pox_store_call(aTHX_ store, "device_get", a, 1); }
      if (!rec || !SvROK(rec) || SvTYPE(SvRV(rec)) != SVt_PVHV)
        return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
      rh = (HV *)SvRV(rec);
      rcid = pox_row_get(aTHX_ rh, "client_id");
      status = pox_row_get(aTHX_ rh, "status");
      exp = pox_row_get(aTHX_ rh, "expires");
      did = pox_row_get(aTHX_ rh, "device_id");
      /* bound to the client it was issued to, like a code */
      if (!rcid || !did || sv_cmp(rcid, cid) != 0)
        return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
      if (exp && SvIV(exp) < now)
        return pox_error_json(aTHX_ 400, "expired_token", NULL);
      st = status ? SvPV_nolen(status) : "";
      if (strEQ(st, "denied"))
        return pox_error_json(aTHX_ 400, "access_denied", NULL);
      if (strEQ(st, "pending")) {
        IV interval = pox_row_get(aTHX_ rh, "poll_interval")
                    ? SvIV(pox_row_get(aTHX_ rh, "poll_interval")) : 5;
        SV *last = pox_row_get(aTHX_ rh, "last_poll");
        HV *set = (HV *)sv_2mortal((SV *)newHV());
        int slow = last && now - SvIV(last) < interval;
        if (slow) interval += 5;
        (void)hv_stores(set, "last_poll", newSViv(now));
        (void)hv_stores(set, "poll_interval", newSViv(interval));
        { SV *a[2]; a[0] = did; a[1] = sv_2mortal(newRV_inc((SV *)set));
          (void)pox_store_call(aTHX_ store, "device_update", a, 2); }
        return pox_error_json(aTHX_ 400,
                              slow ? "slow_down" : "authorization_pending",
                              NULL);
      }
      if (strEQ(st, "approved")) {
        SV *uid = pox_row_get(aTHX_ rh, "user_id");
        SV *scope = pox_row_get(aTHX_ rh, "scope");
        SV *del;
        HV *uclaims = NULL, *idinfo = NULL;
        /* Single use. Deleted before anything is minted, and only the one
         * caller whose delete removed the row goes on: two polls racing
         * for one approval get one set of tokens between them. */
        { SV *a[1]; a[0] = did;
          del = pox_store_call(aTHX_ store, "device_delete", a, 1); }
        if (!del || !SvOK(del) || SvIV(del) != 1 || !uid)
          return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
        /* the registration may have narrowed since the device asked */
        if (!pox_client_scope_ok(aTHX_ client, scope))
          return pox_error_json(aTHX_ 400, "invalid_scope", NULL);
        if (!pox_build_idinfo(aTHX_ srv, c, client, uid, scope, rh,
                              &idinfo, &uclaims))
          return pox_error_json(aTHX_ 500, "server_error", NULL);
        return pox_token_success(aTHX_ srv, cid, uid,
                                 scope ? SvPV_nolen(scope) : "", 1,
                                 pox_client_list(aTHX_ rh, "resource", 8),
                                 pox_row_get(aTHX_ rh, "claims"),
                                 idinfo, uclaims);
      }
      return pox_error_json(aTHX_ 400, "invalid_grant", NULL);
    }

    return pox_error_json(aTHX_ 400, "unsupported_grant_type", NULL);
  }
}

/* POST /revoke (RFC 7009): always 200; a refresh token revokes its
 * family. */
static SV *pox_srv_revoke(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  HV *form = pox_parse_form(aTHX_ pox_req_body(aTHX_ c));
  HV *client = pox_client_auth(aTHX_ srv, c, form);
  SV *token = pox_field(aTHX_ form, "token");
  if (!client) return pox_error_json(aTHX_ 401, "invalid_client", NULL);
  if (token) {
    SV *rec;
    { SV *a[1]; a[0] = token;
      rec = pox_store_call(aTHX_ store, "refresh_take", a, 1); }
    if (rec && SvROK(rec)) {
      SV *family = pox_row_get(aTHX_ (HV *)SvRV(rec), "family_id");
      if (family) { SV *a[1]; a[0] = family;
        (void)pox_store_call(aTHX_ store, "refresh_revoke_family", a, 1); }
    }
  }
  { HV *e = newHV(); sv_2mortal((SV *)e);
    return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)e))); }
}

/* POST /introspect (RFC 7662): client-authenticated; uniform
 * {"active":false} for anything not live. */
static SV *pox_srv_introspect(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  HV *form = pox_parse_form(aTHX_ pox_req_body(aTHX_ c));
  HV *client = pox_client_auth(aTHX_ srv, c, form);
  SV *token = pox_field(aTHX_ form, "token");
  HV *out = newHV();
  sv_2mortal((SV *)out);
  if (!client) return pox_error_json(aTHX_ 401, "invalid_client", NULL);
  if (token) {
    /* One of our access tokens, verified locally. An id_token is signed by
     * the same key and has a sub and an exp, so it used to come back
     * "active" here - and a resource server behind the introspection
     * checker would have taken it as an access token. The typ check in
     * pox_srv_verify_at is what tells them apart. */
    HV *ch = pox_srv_verify_at(aTHX_ srv, token, NULL);
    if (ch) {
      SV *exp = pox_row_get(aTHX_ ch, "exp");
      (void)hv_stores(out, "active", newRV_noinc(newSViv(1)));
      { SV *v = pox_row_get(aTHX_ ch, "sub");
        if (v) (void)hv_stores(out, "sub", newSVsv(v)); }
      { SV *v = pox_row_get(aTHX_ ch, "scope");
        if (v) (void)hv_stores(out, "scope", newSVsv(v)); }
      { SV *v = pox_row_get(aTHX_ ch, "client_id");
        if (v) (void)hv_stores(out, "client_id", newSVsv(v)); }
      if (exp) (void)hv_stores(out, "exp", newSVsv(exp));
      return pox_json_response(aTHX_ 200,
                               sv_2mortal(newRV_inc((SV *)out)));
    }
    else {
      /* maybe an opaque refresh token */
      SV *rec;
      { SV *a[1]; a[0] = token;
        rec = pox_store_call(aTHX_ store, "refresh_take", a, 1); }
      if (rec && SvROK(rec)) {
        HV *rh = (HV *)SvRV(rec);
        SV *revoked = pox_row_get(aTHX_ rh, "revoked");
        SV *exp = pox_row_get(aTHX_ rh, "expires");
        SV *rotated = pox_row_get(aTHX_ rh, "rotated_to");
        if ((!revoked || !SvTRUE(revoked))
            && (!rotated || !SvOK(rotated) || !SvCUR(rotated))
            && (!exp || SvIV(exp) > (IV)time(NULL))) {
          (void)hv_stores(out, "active", newRV_noinc(newSViv(1)));
          { SV *v = pox_row_get(aTHX_ rh, "client_id");
            if (v) (void)hv_stores(out, "client_id", newSVsv(v)); }
          { SV *v = pox_row_get(aTHX_ rh, "scope");
            if (v) (void)hv_stores(out, "scope", newSVsv(v)); }
          return pox_json_response(aTHX_ 200,
                                   sv_2mortal(newRV_inc((SV *)out)));
        }
      }
    }
  }
  (void)hv_stores(out, "active", newRV_noinc(newSViv(0)));
  return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)out)));
}

/* An RFC 6750 refusal: JSON body plus WWW-Authenticate (owned). With no
 * error at all it is the bare challenge a request without a token gets
 * (RFC 6750 3.1 says not to name an error when none was presented). */
static SV *pox_bearer_refusal(pTHX_ int status, const char *error,
                              const char *scope) {
  SV *r;
  AV *scopes = NULL;
  if (error) r = pox_error_json(aTHX_ status, error, NULL);
  else {
    HV *e = (HV *)sv_2mortal((SV *)newHV());
    r = pox_json_response(aTHX_ status, sv_2mortal(newRV_inc((SV *)e)));
  }
  if (scope) {
    scopes = (AV *)sv_2mortal((SV *)newAV());
    av_push(scopes, newSVpv(scope, 0));
  }
  {
    AV *trip = (AV *)SvRV(r);
    SV **h = av_fetch(trip, 1, 0);
    AV *hdrs = (AV *)SvRV(*h);
    av_push(hdrs, newSVpvs("WWW-Authenticate"));
    av_push(hdrs, pox_www_authenticate(aTHX_ "userinfo", error, scopes, NULL));
  }
  return r;
}

/* GET or POST /userinfo (OIDC Core 5.3): the end-user's claims, for an access
 * token issued with `openid`.
 *
 * The token must be one of ours as an ACCESS token (typ at+jwt - an id_token
 * is refused), audienced for this issuer (a token minted for another resource
 * server under RFC 8707 is that server's, not this one's), and must carry
 * `openid`. The client it was issued to must still be registered. `sub` is
 * computed from the token's user and client exactly as the id_token's was,
 * so the two always match, pairwise or not; the rest comes from the
 * `userinfo` hook, cut down to the granted scopes. */
static SV *pox_srv_userinfo(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  SV *token, *scope, *sub, *cid, *client, *psub;
  HV *ch, *uclaims, *out;
  int failed = 0;
  if (!pox_oidc_on(aTHX_ srv))
    return pox_text_response(aTHX_ 404, "not found");
  token = pox_bearer(aTHX_ c);
  if (!token || !SvCUR(token))
    return pox_bearer_refusal(aTHX_ 401, NULL, NULL);
  ch = pox_srv_verify_at(aTHX_ srv, token, pox_srv_get(aTHX_ srv, "issuer"));
  if (!ch) return pox_bearer_refusal(aTHX_ 401, "invalid_token", NULL);
  sub = pox_row_get(aTHX_ ch, "sub");
  cid = pox_row_get(aTHX_ ch, "client_id");
  scope = pox_row_get(aTHX_ ch, "scope");
  if (!sub || !cid || SvROK(sub) || SvROK(cid))
    return pox_bearer_refusal(aTHX_ 401, "invalid_token", NULL);
  if (!pox_scope_has(aTHX_ scope, "openid"))
    return pox_bearer_refusal(aTHX_ 403, "insufficient_scope", "openid");
  { SV *a[1]; a[0] = cid;
    client = pox_store_call(aTHX_ store, "client_get", a, 1); }
  if (!client || !SvROK(client))
    return pox_bearer_refusal(aTHX_ 401, "invalid_token", NULL);
  /* the subject this client is told: the id_token's, public or pairwise */
  {
    const char *why = NULL;
    psub = pox_subject(aTHX_ srv, (HV *)SvRV(client), sub, &why);
    if (!psub) {
      warn("Punk::OAuth2::Server: client %" SVf ": %s", SVfARG(cid), why);
      return pox_error_json(aTHX_ 500, "server_error", NULL);
    }
  }
  /* the hook is told the user id, never the pairwise subject */
  uclaims = pox_user_claims(aTHX_ srv, c, client, sub, scope, &failed);
  if (failed) return pox_error_json(aTHX_ 500, "server_error", NULL);
  out = (HV *)sv_2mortal((SV *)newHV());
  if (uclaims) {
    HE *he;
    hv_iterinit(uclaims);
    while ((he = hv_iternext(uclaims))) {
      I32 kl;
      const char *k = hv_iterkey(he, &kl);
      (void)hv_store(out, k, kl, newSVsv(hv_iterval(uclaims, he)), 0);
    }
  }
  (void)hv_stores(out, "sub", newSVsv(psub));
  return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)out)));
}

/* Does this aud claim (a string or an array) name this client? */
static int pox_aud_has(pTHX_ HV *claims, SV *client_id) {
  SV *aud = pox_row_get(aTHX_ claims, "aud");
  STRLEN cl;
  const char *cp;
  if (!aud || !client_id) return 0;
  cp = SvPV_const(client_id, cl);
  if (SvROK(aud) && SvTYPE(SvRV(aud)) == SVt_PVAV) {
    AV *av = (AV *)SvRV(aud);
    return pox_list_has(aTHX_ av, cp, cl);
  }
  {
    STRLEN al;
    const char *ap = SvPV_const(aud, al);
    return al == cl && memEQ(ap, cp, cl);
  }
}

/* GET or POST /logout: OpenID Connect RP-Initiated Logout 1.0.
 *
 * The server holds no session, so it cannot log anybody out: the `logout`
 * hook does, and this endpoint's job is everything around it that is
 * protocol - reading the request, deciding what the id_token_hint proves,
 * and deciding whether the user may be sent back to the RP afterwards, and
 * where.
 *
 * The id_token_hint is checked as one of ours (key, typ JWT, issuer) but not
 * for expiry, which the specification asks for. A client_id that contradicts
 * the hint is refused outright: that is a request naming one client and
 * carrying another's token. A hint that fails verification is treated as no
 * hint, so a token signed by a key since rotated still lets the user log out
 * - it just cannot send them anywhere.
 *
 * Post-logout redirection needs a valid hint AND an exact match among the
 * client's registered post_logout_redirect_uris (section 3: the OP "MUST
 * NOT perform post-logout redirection" otherwise). Anything less is not an
 * error - the user still wants to log out - it is just no redirect. Without
 * that rule this endpoint would be an open redirector reachable by a link.
 *
 * The hook is called as ($c, $request), $request being a
 * Punk::OAuth2::Server::LogoutRequest, and returns a reference (a response:
 * typically a "log out of the IdP too?" page), true (the user is logged
 * out), or false (they are not). */
static SV *pox_srv_logout(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  SV *hook = pox_srv_get(aTHX_ srv, "logout");
  const char *perr = NULL;
  HV *q, *claims = NULL, *req;
  SV *hint, *cid, *pluri, *state, *client = NULL, *redirect = NULL, *r = NULL;
  SV *reqrv;

  if (!pox_oidc_on(aTHX_ srv) || !hook)
    return pox_text_response(aTHX_ 404, "not found");
  q = pox_request_params(aTHX_ c, POX_LOGOUT_PARAMS, NULL, &perr);
  if (!q) return pox_text_response(aTHX_ 400, perr);
  hint = pox_field(aTHX_ q, "id_token_hint");
  cid = pox_field(aTHX_ q, "client_id");
  pluri = pox_field(aTHX_ q, "post_logout_redirect_uri");
  state = pox_field(aTHX_ q, "state");

  if (hint) claims = pox_srv_verify_idt(aTHX_ srv, hint);
  /* section 2: "When both client_id and id_token_hint are present, the OP
   * MUST verify that the Client Identifier matches the one used when issuing
   * the ID Token." */
  if (claims && cid && !pox_aud_has(aTHX_ claims, cid))
    return pox_text_response(aTHX_ 400,
      "invalid_request: client_id does not match the id_token_hint");
  /* the client: named, or the one the hint was issued to */
  if (!cid && claims) {
    SV *aud = pox_row_get(aTHX_ claims, "aud");
    if (aud && !SvROK(aud)) cid = aud;
  }
  if (cid) {
    SV *a[1]; a[0] = cid;
    client = pox_store_call(aTHX_ store, "client_get", a, 1);
    if (!client || !SvROK(client) || SvTYPE(SvRV(client)) != SVt_PVHV)
      client = NULL;
  }
  if (pox_field(aTHX_ q, "client_id") && !client)
    return pox_text_response(aTHX_ 400, "invalid_request: unknown client");

  /* where the user goes afterwards, if anywhere */
  if (pluri && claims && client
      && pox_uri_registered(aTHX_ (HV *)SvRV(client),
                            "post_logout_redirect_uris", pluri)) {
    STRLEN ul;
    const char *up;
    redirect = sv_2mortal(newSVsv(pluri));
    up = SvPV_const(redirect, ul);
    if (state) {
      STRLEN sl; const char *sp = SvPV_const(state, sl);
      sv_catpvn(redirect, memchr(up, '?', ul) ? "&" : "?", 1);
      sv_catpvs(redirect, "state=");
      sv_catsv(redirect, pox_uri_escape(aTHX_ sp, sl));
    }
  }

  req = newHV();
  reqrv = sv_2mortal(newRV_noinc((SV *)req));
  sv_bless(reqrv, gv_stashpvs("Punk::OAuth2::Server::LogoutRequest", GV_ADD));
  if (cid) (void)hv_stores(req, "client_id", newSVsv(cid));
  if (client) (void)hv_stores(req, "client", newSVsv(client));
  if (claims) (void)hv_stores(req, "subject",
                              newSVsv(pox_row_get(aTHX_ claims, "sub")));
  { const char *ks[] = { "logout_hint", "ui_locales", "state", NULL };
    int k;
    for (k = 0; ks[k]; k++) {
      SV *v = pox_field(aTHX_ q, ks[k]);
      if (v) (void)hv_store(req, ks[k], (I32)strlen(ks[k]), newSVsv(v), 0);
    } }
  if (redirect) (void)hv_stores(req, "redirect", newSVsv(redirect));
  /* for hint_matches: the server (salt) and, through `client`, the sector */
  (void)hv_stores(req, "_server", newSVsv(self));

  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(c); XPUSHs(reqrv); PUTBACK;
    count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (SvTRUE(ERRSV)) {
    warn("Punk::OAuth2::Server: logout hook died: %" SVf, SVfARG(ERRSV));
    sv_setpvs(ERRSV, "");
    SvREFCNT_dec(r);
    return pox_text_response(aTHX_ 500, "logout failed");
  }
  /* a response (a confirmation page): returned owned, as in authorize */
  if (r && SvROK(r)) return r;
  if (!r || !SvTRUE(r)) {
    SvREFCNT_dec(r);
    return pox_text_response(aTHX_ 200, "You have not been logged out.");
  }
  SvREFCNT_dec(r);
  if (redirect) return pox_redirect_response(aTHX_ redirect);
  return pox_text_response(aTHX_ 200, "You have been logged out.");
}

/* $request->hint_matches($user_id): did the id_token_hint name this user?
 * The hook's test for whether it may log the user out without asking
 * (section 2: the OP MUST ask when there is no hint, or the hint is not for
 * the logged-in user). The hint carries the sub this client was told -
 * pairwise, perhaps - so the comparison is made by computing that sub for
 * the candidate user, in constant time. */
static int pox_logout_hint_matches(pTHX_ SV *reqrv, SV *user_id) {
  HV *req;
  SV **sub, **srv, **client;
  SV *computed;
  const char *why = NULL;
  if (!SvROK(reqrv) || SvTYPE(SvRV(reqrv)) != SVt_PVHV) return 0;
  if (!user_id || !SvOK(user_id) || SvROK(user_id)) return 0;
  req = (HV *)SvRV(reqrv);
  sub = hv_fetchs(req, "subject", 0);
  srv = hv_fetchs(req, "_server", 0);
  client = hv_fetchs(req, "client", 0);
  if (!sub || !*sub || !SvOK(*sub) || !srv || !*srv) return 0;
  if (client && *client && SvROK(*client)
      && SvTYPE(SvRV(*client)) == SVt_PVHV)
    computed = pox_subject(aTHX_ pox_srv_hv(aTHX_ *srv),
                           (HV *)SvRV(*client), user_id, &why);
  else
    /* the client is gone: nothing says it was pairwise, so only a public
     * subject - the user id itself - can match */
    computed = sv_2mortal(pox_as_string(aTHX_ user_id));
  if (!computed) return 0;
  return pox_ct_eq_sv(aTHX_ computed, *sub);
}

/* ---- OAuth 2.0 Device Authorization Grant (RFC 8628): endpoints ---------- */

/* The verification page's parameters: the code, the user's decision, and the
 * signed confirmation the decision must carry. */
static const char *POX_DEVICE_PARAMS[] = { "user_code", "decision", "confirm",
                                           NULL };

/* $c->rate_hit($key, $limit, $window), Punk's limiter over Hyperman's shared
 * arena. 1 and *ok on a call that worked, 0 when it could not be made. */
static int pox_rate_hit(pTHX_ SV *c, SV *key, IV limit, IV window, int *ok) {
  dSP; int count, done = 0;
  SV *first = NULL;
  ENTER; SAVETMPS; PUSHMARK(SP);
  EXTEND(SP, 4);
  PUSHs(c); PUSHs(key);
  PUSHs(sv_2mortal(newSViv(limit))); PUSHs(sv_2mortal(newSViv(window)));
  PUTBACK;
  count = call_method("rate_hit", G_ARRAY | G_EVAL);
  SPAGAIN;
  if (!SvTRUE(ERRSV) && count >= 1) {
    SP -= count;                      /* the first of the list is $ok */
    first = *(SP + 1);
    *ok = SvTRUE(first) ? 1 : 0;
    done = 1;
  }
  else if (count > 0) SP -= count;
  PUTBACK; FREETMPS; LEAVE;
  sv_setpvs(ERRSV, "");
  return done;
}

/* Is Punk's limiter enforcing, in this process?
 *
 * It fails OPEN by design: with no Hyperman arena under the application
 * (plackup, Starman, a test harness) rate_hit allows every hit, and says so
 * in exactly the words it uses for a genuine first hit. For most limits that
 * is the right trade. For the user code it is not - the code is short because
 * people type it, and the attempt limit is what makes it safe - so the
 * verification page has to know.
 *
 * It finds out from the documented contract alone: two hits on a fresh key
 * with a limit of one. An enforcing limiter refuses the second; a failing-open
 * one allows it. Cached on the server per process (a forked worker probes its
 * own), a live answer for good and a dead one for a minute, after which the
 * probe runs again - the arena's table can be full for a while, and is then
 * failing open too. */
static int pox_punk_limiter_live(pTHX_ HV *srv, SV *c) {
  SV *state = pox_srv_get(aTHX_ srv, "_rl_state");
  SV *at = pox_srv_get(aTHX_ srv, "_rl_at");
  SV *pid = pox_srv_get(aTHX_ srv, "_rl_pid");
  IV mypid = (IV)PerlProc_getpid(), now = (IV)time(NULL);
  int ok1 = 0, ok2 = 1, live;
  SV *key;
  if (state && pid && SvIV(pid) == mypid) {
    if (SvIV(state) == 1) return 1;
    if (at && now - SvIV(at) < 60) return 0;
  }
  key = sv_2mortal(newSVpvf("pox:device:probe:%" IVdf ":%" IVdf ":", mypid,
                            now));
  sv_catsv(key, pox_random_b64(aTHX_ 6));
  live = pox_rate_hit(aTHX_ c, key, 1, 3600, &ok1)
      && pox_rate_hit(aTHX_ c, key, 1, 3600, &ok2)
      && ok1 && !ok2;
  (void)hv_stores(srv, "_rl_state", newSViv(live ? 1 : 0));
  (void)hv_stores(srv, "_rl_at", newSViv(now));
  (void)hv_stores(srv, "_rl_pid", newSViv(mypid));
  if (!live)
    warn("Punk::OAuth2::Server: the device verification page is refusing "
         "codes: Punk's rate limiter is not enforcing here (it needs "
         "Hyperman's shared arena), and user codes are only safe with an "
         "attempt limit. Run under Hyperman, or give device => { rate_limit "
         "=> sub { ... } }.");
  return live;
}

/* Count one user-code attempt against `kind`:`id`. 1 allowed, 0 over the
 * limit, -1 no limiter that enforces. A custom limiter that dies counts as a
 * refusal: this is a security control, and it fails closed. */
static int pox_device_allow(pTHX_ HV *srv, SV *c, const char *kind, SV *id) {
  SV *custom = pox_srv_get(aTHX_ srv, "device_rate_limit");
  IV limit = pox_hv_iv(aTHX_ srv, "device_attempts", 5);
  IV window = pox_hv_iv(aTHX_ srv, "device_expires", 600);
  SV *key = sv_2mortal(newSVpvf("pox:device:%s:", kind));
  int ok = 0;
  sv_catsv(key, id);
  if (custom) {
    dSP; int count; SV *r = NULL;
    ENTER; SAVETMPS; PUSHMARK(SP);
    EXTEND(SP, 4);
    PUSHs(c); PUSHs(key);
    PUSHs(sv_2mortal(newSViv(limit))); PUSHs(sv_2mortal(newSViv(window)));
    PUTBACK;
    count = call_sv(custom, G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
    if (SvTRUE(ERRSV)) {
      warn("Punk::OAuth2::Server: device rate_limit died: %" SVf,
           SVfARG(ERRSV));
      sv_setpvs(ERRSV, "");
      SvREFCNT_dec(r);
      return 0;
    }
    ok = r && SvTRUE(r);
    SvREFCNT_dec(r);
    return ok;
  }
  if (!pox_punk_limiter_live(aTHX_ srv, c)) return -1;
  if (!pox_rate_hit(aTHX_ c, key, limit, window, &ok)) return 0;
  return ok;
}

/* The confirmation the verification page's decision must carry.
 *
 * Approving a device binds the user's account to it, so the approval cannot
 * be something a link does: a logged-in user sent to /device with an
 * attacker's code would otherwise hand the attacker's device a token for
 * their account. The decision is a POST carrying this token, which only the
 * confirmation page - shown to this user, for this device authorization - has:
 * signed by the server key, bound to both, ten minutes long, with a typ no
 * other verifier here accepts and no aud a resource server would. */
static SV *pox_device_confirm_token(pTHX_ HV *srv, SV *user_id, SV *did) {
  HV *claims = (HV *)sv_2mortal((SV *)newHV());
  IV now = (IV)time(NULL);
  (void)hv_stores(claims, "iss", newSVsv(pox_srv_get(aTHX_ srv, "issuer")));
  (void)hv_stores(claims, "sub", pox_as_string(aTHX_ user_id));
  (void)hv_stores(claims, "did", newSVsv(did));
  (void)hv_stores(claims, "iat", newSViv(now));
  (void)hv_stores(claims, "exp", newSViv(now + 600));
  return pox_srv_sign(aTHX_ srv, claims, "device-confirm+jwt",
                      "device confirmation");
}

static int pox_device_confirm_ok(pTHX_ HV *srv, SV *tok, SV *user_id,
                                 SV *did) {
  HV *ch;
  SV *v;
  if (!tok || !user_id || !did) return 0;
  ch = pox_srv_verify_own(aTHX_ srv, tok, "device-confirm+jwt", NULL);
  if (!ch) return 0;
  if (!pox_hv_str_eq(aTHX_ ch, "iss", pox_srv_get(aTHX_ srv, "issuer")))
    return 0;
  v = pox_row_get(aTHX_ ch, "exp");
  if (!v || SvIV(v) <= (IV)time(NULL)) return 0;
  v = pox_row_get(aTHX_ ch, "sub");
  if (!v || !pox_ct_eq_sv(aTHX_ v, sv_2mortal(pox_as_string(aTHX_ user_id))))
    return 0;
  v = pox_row_get(aTHX_ ch, "did");
  return v && pox_ct_eq_sv(aTHX_ v, did);
}

/* HTML-escape s onto out. */
static void pox_html_cat(pTHX_ SV *out, const char *s, STRLEN l) {
  STRLEN i;
  for (i = 0; i < l; i++) {
    switch (s[i]) {
      case '&': sv_catpvs(out, "&amp;"); break;
      case '<': sv_catpvs(out, "&lt;"); break;
      case '>': sv_catpvs(out, "&gt;"); break;
      case '"': sv_catpvs(out, "&quot;"); break;
      case '\'': sv_catpvs(out, "&#39;"); break;
      default: sv_catpvn(out, s + i, 1);
    }
  }
}
static void pox_html_cat_sv(pTHX_ SV *out, SV *v) {
  STRLEN l;
  const char *s;
  if (!v || !SvOK(v)) return;
  s = SvPV_const(v, l);
  pox_html_cat(aTHX_ out, s, l);
}

static const char *pox_device_message(const char *error) {
  if (!error) return NULL;
  if (strEQ(error, "invalid_code"))
    return "That code is not valid. Check it and try again.";
  if (strEQ(error, "expired_code"))
    return "That code has expired. Start again on your device.";
  if (strEQ(error, "slow_down"))
    return "Too many attempts. Wait a few minutes and try again.";
  if (strEQ(error, "unavailable"))
    return "Connecting a device is not available right now.";
  if (strEQ(error, "invalid_confirmation"))
    return "That confirmation has expired. Enter the code again.";
  return "Something went wrong. Enter the code again.";
}

/* A verification page: the application's `page` hook, called as
 * ($c, \%info), or a plain built-in one. `info` carries stage (enter,
 * confirm, done), error, action, and for confirm user_code, client,
 * client_name, scopes and confirm; for done, approved. Returned OWNED. */
static SV *pox_device_page(pTHX_ HV *srv, SV *c, HV *info, int status) {
  SV *hook = pox_srv_get(aTHX_ srv, "device_page");
  SV **stv = hv_fetchs(info, "stage", 0);
  SV **erv = hv_fetchs(info, "error", 0);
  const char *stage = stv && *stv ? SvPV_nolen(*stv) : "enter";
  const char *error = erv && *erv && SvOK(*erv) ? SvPV_nolen(*erv) : NULL;
  SV *html;
  AV *hdrs, *barr, *trip;
  if (hook) {
    dSP; int count; SV *r = NULL;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(c); XPUSHs(sv_2mortal(newRV_inc((SV *)info))); PUTBACK;
    count = call_sv(hook, G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) r = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
    if (SvTRUE(ERRSV)) {
      warn("Punk::OAuth2::Server: device page hook died: %" SVf,
           SVfARG(ERRSV));
      sv_setpvs(ERRSV, "");
      SvREFCNT_dec(r);
      return pox_text_response(aTHX_ 500, "device page failed");
    }
    if (r && SvROK(r)) return r;
    SvREFCNT_dec(r);
    return pox_text_response(aTHX_ 500, "device page hook returned no page");
  }

  html = sv_2mortal(newSVpvs(
    "<!doctype html><meta charset=utf-8>"
    "<meta name=viewport content=\"width=device-width\">"
    "<title>Connect a device</title><h1>Connect a device</h1>\n"));
  if (pox_device_message(error)) {
    sv_catpvs(html, "<p role=alert><strong>");
    sv_catpv(html, pox_device_message(error));
    sv_catpvs(html, "</strong></p>\n");
  }
  if (strEQ(stage, "confirm")) {
    SV **cn = hv_fetchs(info, "client_name", 0);
    SV **uc = hv_fetchs(info, "user_code", 0);
    SV **sc = hv_fetchs(info, "scopes", 0);
    SV **cf = hv_fetchs(info, "confirm", 0);
    SV **ac = hv_fetchs(info, "action", 0);
    sv_catpvs(html, "<p><strong>");
    pox_html_cat_sv(aTHX_ html, cn ? *cn : NULL);
    sv_catpvs(html, "</strong> is asking to connect to your account.</p>\n"
                    "<p>Only continue if this is the code your device is "
                    "showing: <strong>");
    pox_html_cat_sv(aTHX_ html, uc ? *uc : NULL);
    sv_catpvs(html, "</strong></p>\n");
    if (sc && *sc && SvROK(*sc) && av_count((AV *)SvRV(*sc))) {
      AV *av = (AV *)SvRV(*sc);
      SSize_t i, n = av_count(av);
      sv_catpvs(html, "<p>It is asking for:</p><ul>");
      for (i = 0; i < n; i++) {
        SV **e = av_fetch(av, i, 0);
        sv_catpvs(html, "<li>");
        pox_html_cat_sv(aTHX_ html, e ? *e : NULL);
        sv_catpvs(html, "</li>");
      }
      sv_catpvs(html, "</ul>\n");
    }
    sv_catpvs(html, "<form method=post action=\"");
    pox_html_cat_sv(aTHX_ html, ac ? *ac : NULL);
    sv_catpvs(html, "\"><input type=hidden name=user_code value=\"");
    pox_html_cat_sv(aTHX_ html, uc ? *uc : NULL);
    sv_catpvs(html, "\"><input type=hidden name=confirm value=\"");
    pox_html_cat_sv(aTHX_ html, cf ? *cf : NULL);
    sv_catpvs(html, "\">");
    /* the application's own csrf token, when it has csrf on */
    {
      dSP; int count;
      ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(c); PUTBACK;
      count = call_method("csrf_field", G_SCALAR | G_EVAL); SPAGAIN;
      if (!SvTRUE(ERRSV) && count > 0) {
        SV *f = POPs;
        if (SvOK(f)) sv_catsv(html, f);
      }
      else if (count > 0) (void)POPs;
      PUTBACK; FREETMPS; LEAVE;
      sv_setpvs(ERRSV, "");
    }
    sv_catpvs(html, "<button name=decision value=approve>Allow</button> "
                    "<button name=decision value=deny>Deny</button>"
                    "</form>\n");
  }
  else if (strEQ(stage, "done")) {
    SV **ap = hv_fetchs(info, "approved", 0);
    if (ap && *ap && SvTRUE(*ap))
      sv_catpvs(html, "<p>Your device is connected. You can return to it "
                      "now.</p>\n");
    else
      sv_catpvs(html, "<p>The device was not connected.</p>\n");
  }
  else {
    SV **ac = hv_fetchs(info, "action", 0);
    sv_catpvs(html, "<form method=get action=\"");
    pox_html_cat_sv(aTHX_ html, ac ? *ac : NULL);
    sv_catpvs(html, "\"><label>Enter the code shown on your device: "
                    "<input name=user_code autocomplete=off "
                    "autocapitalize=characters autofocus required></label> "
                    "<button>Continue</button></form>\n");
  }

  hdrs = newAV(); barr = newAV(); trip = newAV();
  av_push(hdrs, newSVpvs("Content-Type"));
  av_push(hdrs, newSVpvs("text/html; charset=utf-8"));
  av_push(hdrs, newSVpvs("Cache-Control"));
  av_push(hdrs, newSVpvs("no-store"));
  /* Not to be framed: the Allow button approves a device for the user's
   * account, and a page that can be framed can be clicked through. */
  av_push(hdrs, newSVpvs("X-Frame-Options"));
  av_push(hdrs, newSVpvs("DENY"));
  av_push(hdrs, newSVpvs("Content-Security-Policy"));
  av_push(hdrs, newSVpvs("frame-ancestors 'none'"));
  av_push(barr, newSVsv(html));
  av_push(trip, newSViv(status));
  av_push(trip, newRV_noinc((SV *)hdrs));
  av_push(trip, newRV_noinc((SV *)barr));
  return newRV_noinc((SV *)trip);
}

/* The issuer with its trailing slash dropped, plus prefix and path. */
static SV *pox_srv_url(pTHX_ HV *srv, const char *path) {
  const char *iss = pox_srv_str(aTHX_ srv, "issuer");
  const char *prefix = pox_srv_str(aTHX_ srv, "prefix");
  SV *u = sv_2mortal(newSVpv(iss ? iss : "", 0));
  STRLEN ul;
  const char *up = SvPV_const(u, ul);
  if (ul > 1 && up[ul - 1] == '/') SvCUR_set(u, ul - 1);
  sv_catpv(u, prefix ? prefix : "");
  sv_catpv(u, path);
  return u;
}

/* POST /device_authorization (RFC 8628 section 3.1-3.2): a device asks to be
 * authorized. Client-authenticated like /token (a public client by its
 * client_id), and held to its registration: it must be registered for the
 * device grant, and what it asks for in scope and resource must be
 * registered too, exactly as at /authorize. */
static SV *pox_srv_device_authorization(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  HV *form, *client, *rec, *resp;
  SV *cid, *scope, *device_code, *user_code = NULL;
  AV *want;
  IV expires_in = pox_hv_iv(aTHX_ srv, "device_expires", 600);
  IV interval = pox_hv_iv(aTHX_ srv, "device_interval", 5);
  int tries;
  if (!pox_device_on(aTHX_ srv))
    return pox_text_response(aTHX_ 404, "not found");
  form = pox_parse_form(aTHX_ pox_req_body(aTHX_ c));
  client = pox_client_auth(aTHX_ srv, c, form);
  if (!client) return pox_error_json(aTHX_ 401, "invalid_client", NULL);
  cid = pox_row_get(aTHX_ client, "client_id");
  if (!pox_grant_ok(aTHX_ client, POX_DEVICE_GRANT))
    return pox_error_json(aTHX_ 400, "unauthorized_client", NULL);
  scope = pox_field(aTHX_ form, "scope");
  if (scope && SvROK(scope))
    return pox_error_json(aTHX_ 400, "invalid_request", NULL);
  if (!pox_client_scope_ok(aTHX_ client, scope))
    return pox_error_json(aTHX_ 400, "invalid_scope", NULL);
  want = pox_sv_list(aTHX_ pox_field(aTHX_ form, "resource"));
  if (want && !pox_resources_ok(aTHX_ client, want))
    return pox_error_json(aTHX_ 400, "invalid_target", NULL);
  {
    const char *why = NULL;
    if (!pox_subject_ok(aTHX_ srv, client, &why)) {
      warn("Punk::OAuth2::Server: client %" SVf ": %s", SVfARG(cid), why);
      return pox_error_json(aTHX_ 500, "server_error", NULL);
    }
  }

  device_code = pox_random_b64(aTHX_ 32);
  rec = (HV *)sv_2mortal((SV *)newHV());
  (void)hv_stores(rec, "client_id", newSVsv(cid));
  if (scope) (void)hv_stores(rec, "scope", newSVsv(scope));
  if (want)
    (void)hv_stores(rec, "resource", newSVsv(pox_join_list(aTHX_ want)));
  (void)hv_stores(rec, "status", newSVpvs("pending"));
  (void)hv_stores(rec, "poll_interval", newSViv(interval));
  (void)hv_stores(rec, "expires", newSViv((IV)time(NULL) + expires_in));
  /* A user code is short, so two live ones can collide; the store refuses a
   * duplicate and another is drawn. */
  for (tries = 0; tries < 5; tries++) {
    SV *a[3], *r;
    SV *uc = pox_user_code_new(aTHX);
    a[0] = device_code; a[1] = uc; a[2] = sv_2mortal(newRV_inc((SV *)rec));
    r = pox_store_call(aTHX_ store, "device_put", a, 3);
    if (r && SvTRUE(r)) { user_code = uc; break; }
  }
  if (!user_code) return pox_error_json(aTHX_ 500, "server_error", NULL);

  resp = (HV *)sv_2mortal((SV *)newHV());
  {
    SV *display = pox_user_code_display(aTHX_ user_code);
    SV *uri = pox_srv_url(aTHX_ srv, "/device");
    SV *complete = sv_2mortal(newSVsv(uri));
    sv_catpvs(complete, "?user_code=");
    sv_catsv(complete, display);
    (void)hv_stores(resp, "device_code", newSVsv(device_code));
    (void)hv_stores(resp, "user_code", newSVsv(display));
    (void)hv_stores(resp, "verification_uri", newSVsv(uri));
    (void)hv_stores(resp, "verification_uri_complete", newSVsv(complete));
    (void)hv_stores(resp, "expires_in", newSViv(expires_in));
    (void)hv_stores(resp, "interval", newSViv(interval));
  }
  return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)resp)));
}

/* GET or POST /device: the verification page (RFC 8628 section 3.3), where
 * the user, logged in here, enters the code their device shows and approves
 * or denies it.
 *
 *   - The user is authenticated first (the authenticate hook, as at
 *     /authorize, told `device => 1`), so an attacker has to hold an account
 *     to guess codes at all, and the attempts can be counted per user.
 *   - Every lookup is counted BEFORE the code is looked up, against the
 *     client address and against the user, and refused past the limit
 *     (RFC 8628 section 5.1). Counting only the failures would let the
 *     guess that happens to be right through however many came before it.
 *     With no limiter that enforces, no code is looked up at all.
 *   - A code that is found is confirmed, not approved: the page names the
 *     client and the scopes and asks the user to check the code against
 *     their device (section 5.4), and the approval is a POST carrying a
 *     signed confirmation bound to this user and this device authorization.
 *   - An approval lands only while the authorization is still pending, so
 *     one code cannot be approved twice, or by two users. */
static SV *pox_srv_device(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  const char *perr = NULL;
  HV *q, *info;
  SV *user_id, *auth_time, *acr, *page = NULL;
  SV *ucraw, *uc, *decision, *rec, *did, *client;
  HV *rh;
  int rc, is_post;
  if (!pox_device_on(aTHX_ srv))
    return pox_text_response(aTHX_ 404, "not found");
  q = pox_request_params(aTHX_ c, POX_DEVICE_PARAMS, NULL, &perr);
  if (!q) return pox_text_response(aTHX_ 400, perr);
  info = (HV *)sv_2mortal((SV *)newHV());
  (void)hv_stores(info, "action",
                  newSVpv(pox_srv_str(aTHX_ srv, "prefix")
                            ? pox_srv_str(aTHX_ srv, "prefix") : "", 0));
  sv_catpvs(*hv_fetchs(info, "action", 0), "/device");

  {
    HV *ri = (HV *)sv_2mortal((SV *)newHV());
    (void)hv_stores(ri, "device", newSViv(1));
    (void)hv_stores(ri, "scopes", newRV_noinc((SV *)newAV()));
    (void)hv_stores(ri, "prompt", newRV_noinc((SV *)newAV()));
    rc = pox_call_authenticate(aTHX_ srv, c, ri, &user_id, &auth_time, &acr,
                               &page);
    if (rc == POX_AUTH_NONE)
      return pox_text_response(aTHX_ 500, "no authenticate hook");
    if (rc == POX_AUTH_DIED)
      return pox_text_response(aTHX_ 500, "authenticate failed");
    if (rc == POX_AUTH_PAGE) return page;     /* owned: a login redirect */
    if (rc == POX_AUTH_DENY)
      return pox_text_response(aTHX_ 403, "access denied");
  }

  ucraw = pox_field(aTHX_ q, "user_code");
  if (!ucraw) {
    (void)hv_stores(info, "stage", newSVpvs("enter"));
    return pox_device_page(aTHX_ srv, c, info, 200);
  }
  decision = pox_field(aTHX_ q, "decision");
  {
    SV *m = pox_req_call(aTHX_ c, "method");
    is_post = m && SvOK(m) && strEQ(SvPV_nolen(m), "POST") && decision;
  }

#define POX_DEVICE_ERR(err, status) do { \
    (void)hv_stores(info, "stage", newSVpvs("enter")); \
    (void)hv_stores(info, "error", newSVpvs(err)); \
    return pox_device_page(aTHX_ srv, c, info, status); } while (0)

  if (!is_post) {
    /* count the attempt - malformed or not, right or wrong - first */
    SV *addr = pox_req_call(aTHX_ c, "address");
    int a1 = pox_device_allow(aTHX_ srv, c, "addr",
                              addr && SvOK(addr) ? addr
                                                 : sv_2mortal(newSVpvs("-")));
    int a2 = a1 == 1 ? pox_device_allow(aTHX_ srv, c, "user",
                         sv_2mortal(pox_as_string(aTHX_ user_id))) : a1;
    if (a1 < 0 || a2 < 0) POX_DEVICE_ERR("unavailable", 503);
    if (!a1 || !a2) POX_DEVICE_ERR("slow_down", 429);
  }

  uc = pox_user_code_norm(aTHX_ ucraw);
  if (!uc) POX_DEVICE_ERR("invalid_code", 400);
  { SV *a[1]; a[0] = uc;
    rec = pox_store_call(aTHX_ store, "device_get_by_user_code", a, 1); }
  if (!rec || !SvROK(rec) || SvTYPE(SvRV(rec)) != SVt_PVHV)
    POX_DEVICE_ERR("invalid_code", 400);
  rh = (HV *)SvRV(rec);
  did = pox_row_get(aTHX_ rh, "device_id");
  {
    SV *st = pox_row_get(aTHX_ rh, "status");
    SV *exp = pox_row_get(aTHX_ rh, "expires");
    if (!did) POX_DEVICE_ERR("invalid_code", 400);
    if (exp && SvIV(exp) < (IV)time(NULL))
      POX_DEVICE_ERR("expired_code", 400);
    if (!st || strNE(SvPV_nolen(st), "pending"))
      POX_DEVICE_ERR("invalid_code", 400);
  }
  { SV *a[1]; a[0] = pox_row_get(aTHX_ rh, "client_id");
    client = a[0] ? pox_store_call(aTHX_ store, "client_get", a, 1) : NULL; }
  if (!client || !SvROK(client) || SvTYPE(SvRV(client)) != SVt_PVHV)
    POX_DEVICE_ERR("invalid_code", 400);

  if (!is_post) {
    SV *cname = pox_row_get(aTHX_ (HV *)SvRV(client), "name");
    (void)hv_stores(info, "stage", newSVpvs("confirm"));
    (void)hv_stores(info, "user_code",
                    newSVsv(pox_user_code_display(aTHX_ uc)));
    (void)hv_stores(info, "client", newSVsv(client));
    (void)hv_stores(info, "client_name",
                    newSVsv(cname ? cname
                                  : pox_row_get(aTHX_ rh, "client_id")));
    (void)hv_stores(info, "scopes",
                    newRV_inc((SV *)pox_scope_list(aTHX_
                               pox_row_get(aTHX_ rh, "scope"))));
    (void)hv_stores(info, "confirm",
                    newSVsv(pox_device_confirm_token(aTHX_ srv, user_id,
                                                     did)));
    return pox_device_page(aTHX_ srv, c, info, 200);
  }

  /* the decision: only with this page's confirmation, for this user */
  if (!pox_device_confirm_ok(aTHX_ srv, pox_field(aTHX_ q, "confirm"),
                             user_id, did))
    POX_DEVICE_ERR("invalid_confirmation", 400);
  {
    const char *d = SvPV_nolen(decision);
    HV *set = (HV *)sv_2mortal((SV *)newHV());
    SV *changed;
    int approve = strEQ(d, "approve");
    if (!approve && strNE(d, "deny")) POX_DEVICE_ERR("invalid_request", 400);
    if (approve) {
      SV *claims_json = pox_call_claims_hook(aTHX_ srv, c, client, user_id,
                          pox_row_get(aTHX_ rh, "scope"));
      (void)hv_stores(set, "status", newSVpvs("approved"));
      (void)hv_stores(set, "user_id", newSVsv(user_id));
      if (auth_time) (void)hv_stores(set, "auth_time", newSViv(SvIV(auth_time)));
      if (acr) (void)hv_stores(set, "acr", newSVsv(acr));
      if (claims_json) (void)hv_stores(set, "claims", newSVsv(claims_json));
    }
    else (void)hv_stores(set, "status", newSVpvs("denied"));
    { SV *a[3]; a[0] = did; a[1] = sv_2mortal(newRV_inc((SV *)set));
      a[2] = sv_2mortal(newSVpvs("pending"));
      changed = pox_store_call(aTHX_ store, "device_update", a, 3); }
    if (!changed || !SvOK(changed) || SvIV(changed) != 1)
      POX_DEVICE_ERR("invalid_code", 400);
    (void)hv_stores(info, "stage", newSVpvs("done"));
    (void)hv_stores(info, "approved", newSViv(approve ? 1 : 0));
    (void)hv_stores(info, "client", newSVsv(client));
    return pox_device_page(aTHX_ srv, c, info, 200);
  }
#undef POX_DEVICE_ERR
}

/* GET /jwks.json: the active public key. */
static SV *pox_srv_jwks(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *key = pox_srv_get(aTHX_ srv, "key");
  SV *kid = pox_srv_get(aTHX_ srv, "kid");
  HV *doc = newHV();
  AV *keys = newAV();
  SV *jwk = NULL;
  PERL_UNUSED_ARG(c);
  sv_2mortal((SV *)doc);
  /* $key->to_jwk(kid => $kid, use => 'sig', alg => $alg) */
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(key);
    XPUSHs(sv_2mortal(newSVpvs("kid")));
    XPUSHs(kid ? kid : &PL_sv_undef);
    XPUSHs(sv_2mortal(newSVpvs("use")));
    XPUSHs(sv_2mortal(newSVpvs("sig")));
    XPUSHs(sv_2mortal(newSVpvs("alg")));
    XPUSHs(sv_2mortal(newSVpv(pox_srv_str(aTHX_ srv, "alg")
                             ? pox_srv_str(aTHX_ srv, "alg") : "ES256", 0)));
    PUTBACK;
    count = call_method("to_jwk", G_SCALAR | G_EVAL); SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) jwk = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (jwk) av_push(keys, jwk);
  (void)hv_stores(doc, "keys", newRV_noinc((SV *)keys));
  {
    /* jwks.json is public, cacheable */
    SV *r = pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)doc)));
    return r;
  }
}

/* Is this a redirect_uri a self-registering client may have?
 *
 * https anywhere, or plain http on the loopback names, which is how a native
 * or command-line client receives its code. OAuth 2.1 forbids http elsewhere,
 * and since this endpoint is open to anyone, it is the one place that rule has
 * to be enforced rather than written down. */
static int pox_reg_uri_ok(pTHX_ const char *u, STRLEN l) {
  PERL_UNUSED_CONTEXT;
  if (l > 8 && memEQ(u, "https://", 8)) return 1;
  if (l >= 16 && memEQ(u, "http://localhost", 16)
      && (l == 16 || u[16] == '/' || u[16] == ':')) return 1;
  if (l >= 16 && memEQ(u, "http://127.0.0.1", 16)
      && (l == 16 || u[16] == '/' || u[16] == ':')) return 1;
  return 0;
}

/* POST /register (RFC 7591): dynamic client registration.
 *
 * What it is for: an agent that has never met this server cannot be given a
 * client_id out of band, so it registers itself and gets one. That is how a
 * connector in somebody else's product reaches an authorization server nobody
 * configured it for.
 *
 * Everything it may register is deliberately narrow. The client is PUBLIC and
 * gets no secret, because a secret handed out over an open endpoint protects
 * nothing. It gets the code flow and refresh only: client_credentials is a
 * confidential-client grant, and issuing it here would let anyone mint tokens
 * in their own right simply by asking.
 *
 * This endpoint is open by construction. Mount it behind whatever per-address
 * quota the surrounding application already uses; this dist deliberately does
 * not invent one, because the application owns that policy. */
static SV *pox_srv_register(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  SV *store = pox_srv_get(aTHX_ srv, "store");
  SV *body = pox_req_body(aTHX_ c);
  SV *dec = NULL;
  HV *m, *spec, *out;
  AV *uris, *grants, *rtypes;
  SSize_t i, n;
  SV *client_id;
  const char *subject_type = "public";
  AV *plo = NULL;

  if (!body || !SvOK(body) || !SvCUR(body))
    return pox_error_json(aTHX_ 400, "invalid_client_metadata", NULL);
  {
    dSP; int count;
    ENTER; SAVETMPS; PUSHMARK(SP);
    XPUSHs(body); PUTBACK;
    count = call_pv("File::Raw::JSON::file_json_decode", G_SCALAR | G_EVAL);
    SPAGAIN;
    if (!SvTRUE(ERRSV) && count > 0) dec = SvREFCNT_inc(POPs);
    else if (count > 0) (void)POPs;
    PUTBACK; FREETMPS; LEAVE;
  }
  if (!dec || !SvROK(dec) || SvTYPE(SvRV(dec)) != SVt_PVHV) {
    SvREFCNT_dec(dec);
    return pox_error_json(aTHX_ 400, "invalid_client_metadata", NULL);
  }
  sv_2mortal(dec);
  m = (HV *)SvRV(dec);

  {
    SV **ru = hv_fetchs(m, "redirect_uris", 0);
    if (!ru || !*ru || !SvROK(*ru) || SvTYPE(SvRV(*ru)) != SVt_PVAV)
      return pox_error_json(aTHX_ 400, "invalid_redirect_uri", NULL);
    uris = (AV *)SvRV(*ru);
    n = av_count(uris);
    if (!n) return pox_error_json(aTHX_ 400, "invalid_redirect_uri", NULL);
    for (i = 0; i < n; i++) {
      SV **e = av_fetch(uris, i, 0);
      STRLEN ul;
      const char *up;
      if (!e || !*e || !SvOK(*e))
        return pox_error_json(aTHX_ 400, "invalid_redirect_uri", NULL);
      up = SvPV_const(*e, ul);
      if (!pox_reg_uri_ok(aTHX_ up, ul))
        return pox_error_json(aTHX_ 400, "invalid_redirect_uri", NULL);
    }
  }

  /* RP-Initiated Logout: where the client may ask for the user to be sent
   * after logging out. Held to the same rule as redirect_uris - https, or
   * http on loopback - since an open endpoint is registering them. */
  {
    SV **pl = hv_fetchs(m, "post_logout_redirect_uris", 0);
    if (pl && *pl && SvOK(*pl)) {
      if (!SvROK(*pl) || SvTYPE(SvRV(*pl)) != SVt_PVAV)
        return pox_error_json(aTHX_ 400, "invalid_client_metadata",
                              "post_logout_redirect_uris must be an array");
      plo = (AV *)SvRV(*pl);
      n = av_count(plo);
      for (i = 0; i < n; i++) {
        SV **e = av_fetch(plo, i, 0);
        STRLEN ul;
        const char *up;
        if (!e || !*e || !SvOK(*e) || SvROK(*e))
          return pox_error_json(aTHX_ 400, "invalid_client_metadata",
                                "a post_logout_redirect_uri is not a URI");
        up = SvPV_const(*e, ul);
        if (!pox_reg_uri_ok(aTHX_ up, ul))
          return pox_error_json(aTHX_ 400, "invalid_client_metadata",
                                "a post_logout_redirect_uri must be https, "
                                "or http on loopback");
      }
    }
  }

  /* OpenID Connect Registration: the subject type. A sector_identifier_uri
   * is refused rather than trusted: the spec has the server fetch it and
   * check it lists every redirect_uri, and taking one unchecked from an open
   * endpoint would let a client claim another RP's sector and be told that
   * RP's pairwise subjects - the correlation pairwise exists to prevent. A
   * pairwise client registered here is therefore sectored by the one host
   * its redirect_uris share. */
  if (hv_exists(m, "sector_identifier_uri", 21))
    return pox_error_json(aTHX_ 400, "invalid_client_metadata",
                          "sector_identifier_uri is not supported");
  {
    SV **st = hv_fetchs(m, "subject_type", 0);
    if (st && *st && SvOK(*st)) {
      const char *sp = SvROK(*st) ? "" : SvPV_nolen(*st);
      if (strEQ(sp, "pairwise")) {
        HV *probe = (HV *)sv_2mortal((SV *)newHV());
        const char *why = NULL;
        (void)hv_stores(probe, "subject_type", newSVpvs("pairwise"));
        (void)hv_stores(probe, "redirect_uris", newRV_inc((SV *)uris));
        if (!pox_subject_ok(aTHX_ srv, probe, &why))
          return pox_error_json(aTHX_ 400, "invalid_client_metadata", why);
        subject_type = "pairwise";
      }
      else if (strNE(sp, "public"))
        return pox_error_json(aTHX_ 400, "invalid_client_metadata",
                              "subject_type must be public or pairwise");
    }
  }

  client_id = pox_random_b64(aTHX_ 16);
  spec = newHV();
  sv_2mortal((SV *)spec);
  (void)hv_stores(spec, "subject_type", newSVpv(subject_type, 0));
  if (plo)
    (void)hv_stores(spec, "post_logout_redirect_uris", newRV_inc((SV *)plo));
  (void)hv_stores(spec, "client_id", newSVsv(client_id));
  (void)hv_stores(spec, "redirect_uris", newRV_inc((SV *)uris));
  (void)hv_stores(spec, "public", newSViv(1));
  (void)hv_stores(spec, "auth_method", newSVpvs("none"));
  (void)hv_stores(spec, "grant_types",
                  newSVpvs("authorization_code refresh_token"));
  { SV **v = hv_fetchs(m, "client_name", 0);
    if (v && *v && SvOK(*v)) (void)hv_stores(spec, "name", newSVsv(*v)); }
  { SV **v = hv_fetchs(m, "scope", 0);
    if (v && *v && SvOK(*v)) (void)hv_stores(spec, "scopes", newSVsv(*v)); }
  { SV *a[1];
    a[0] = sv_2mortal(newRV_inc((SV *)spec));
    (void)pox_store_call(aTHX_ store, "client_put", a, 1); }

  out = newHV();
  sv_2mortal((SV *)out);
  grants = newAV();
  av_push(grants, newSVpvs("authorization_code"));
  av_push(grants, newSVpvs("refresh_token"));
  rtypes = newAV();
  av_push(rtypes, newSVpvs("code"));
  (void)hv_stores(out, "client_id", newSVsv(client_id));
  (void)hv_stores(out, "client_id_issued_at", newSViv((IV)time(NULL)));
  (void)hv_stores(out, "token_endpoint_auth_method", newSVpvs("none"));
  (void)hv_stores(out, "grant_types", newRV_noinc((SV *)grants));
  (void)hv_stores(out, "response_types", newRV_noinc((SV *)rtypes));
  (void)hv_stores(out, "redirect_uris", newRV_inc((SV *)uris));
  (void)hv_stores(out, "subject_type", newSVpv(subject_type, 0));
  if (plo)
    (void)hv_stores(out, "post_logout_redirect_uris", newRV_inc((SV *)plo));
  { SV **v = hv_fetchs(m, "client_name", 0);
    if (v && *v && SvOK(*v)) (void)hv_stores(out, "client_name", newSVsv(*v)); }
  { SV **v = hv_fetchs(m, "scope", 0);
    if (v && *v && SvOK(*v)) (void)hv_stores(out, "scope", newSVsv(*v)); }
  return pox_json_response(aTHX_ 201, sv_2mortal(newRV_inc((SV *)out)));
}

/* GET /.well-known metadata (RFC 8414). */
static SV *pox_srv_metadata(pTHX_ SV *self, SV *c) {
  HV *srv = pox_srv_hv(aTHX_ self);
  const char *iss = pox_srv_str(aTHX_ srv, "issuer");
  const char *prefix = pox_srv_str(aTHX_ srv, "prefix");
  HV *m = newHV();
  AV *grants = newAV(), *methods = newAV(), *rtypes = newAV(), *algs = newAV();
  SV *base;
  PERL_UNUSED_ARG(c);
  sv_2mortal((SV *)m);
  base = sv_2mortal(newSVpv(iss ? iss : "", 0));
  { STRLEN bl; const char *bp = SvPV_const(base, bl);
    if (bl > 1 && bp[bl-1] == '/') SvCUR_set(base, bl - 1); }
  (void)hv_stores(m, "issuer", newSVsv(base));
#define POX_EP(name, path) do { \
    SV *u = newSVsv(base); sv_catpv(u, prefix ? prefix : ""); \
    sv_catpv(u, path); (void)hv_stores(m, name, u); } while (0)
  POX_EP("authorization_endpoint", "/authorize");
  POX_EP("token_endpoint", "/token");
  POX_EP("revocation_endpoint", "/revoke");
  POX_EP("introspection_endpoint", "/introspect");
  POX_EP("jwks_uri", "/jwks.json");
  /* RFC 7591, advertised so a client that has no client_id can find the one
   * endpoint that will give it one. */
  POX_EP("registration_endpoint", "/register");
  /* RFC 8628: an OAuth grant, so not under the OIDC switch below */
  if (pox_device_on(aTHX_ srv))
    POX_EP("device_authorization_endpoint", "/device_authorization");
  /* OIDC Discovery: where the claims are, and what a `sub` is. Only `openid`
   * is named as a scope, because it is the only one this server gives a
   * meaning to; which profile claims exist is the application's business. */
  if (pox_oidc_on(aTHX_ srv)) {
    AV *subj = newAV(), *scopes = newAV(), *claims = newAV();
    static const char *std_claims[] = { "sub", "iss", "aud", "exp", "iat",
      "auth_time", "nonce", "acr", "at_hash", NULL };
    int k;
    POX_EP("userinfo_endpoint", "/userinfo");
    /* RP-Initiated Logout: only with a hook to do the logging out */
    if (pox_srv_get(aTHX_ srv, "logout"))
      POX_EP("end_session_endpoint", "/logout");
    av_push(subj, newSVpvs("public"));
    /* pairwise only where it can be computed */
    if (pox_srv_get(aTHX_ srv, "pairwise_salt"))
      av_push(subj, newSVpvs("pairwise"));
    (void)hv_stores(m, "subject_types_supported", newRV_noinc((SV *)subj));
    av_push(scopes, newSVpvs("openid"));
    (void)hv_stores(m, "scopes_supported", newRV_noinc((SV *)scopes));
    /* the claims this server itself puts in an id_token; the application's
     * own come from its userinfo hook and are its to advertise */
    for (k = 0; std_claims[k]; k++) av_push(claims, newSVpv(std_claims[k], 0));
    (void)hv_stores(m, "claims_supported", newRV_noinc((SV *)claims));
    { SV *acrs = pox_srv_get(aTHX_ srv, "acr_values_supported");
      AV *al = acrs ? (SvROK(acrs) ? pox_sv_list(aTHX_ acrs)
                                   : pox_scope_list(aTHX_ acrs)) : NULL;
      if (al && av_count(al))
        (void)hv_stores(m, "acr_values_supported", newRV_inc((SV *)al)); }
  }
#undef POX_EP
  av_push(grants, newSVpvs("authorization_code"));
  av_push(grants, newSVpvs("refresh_token"));
  av_push(grants, newSVpvs("client_credentials"));
  /* RFC 8628 */
  if (pox_device_on(aTHX_ srv))
    av_push(grants, newSVpvs(POX_DEVICE_GRANT));
  (void)hv_stores(m, "grant_types_supported", newRV_noinc((SV *)grants));
  av_push(methods, newSVpvs("S256"));
  (void)hv_stores(m, "code_challenge_methods_supported",
                  newRV_noinc((SV *)methods));
  av_push(rtypes, newSVpvs("code"));
  (void)hv_stores(m, "response_types_supported", newRV_noinc((SV *)rtypes));
  av_push(algs, newSVpv(pox_srv_str(aTHX_ srv, "alg")
                        ? pox_srv_str(aTHX_ srv, "alg") : "ES256", 0));
  (void)hv_stores(m, "id_token_signing_alg_values_supported",
                  newRV_noinc((SV *)algs));
  return pox_json_response(aTHX_ 200, sv_2mortal(newRV_inc((SV *)m)));
}

#endif

