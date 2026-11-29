MODULE = Punk::OAuth2  PACKAGE = Punk::OAuth2::Server

# new(%opts): issuer, store, key (a Crypt::JWS::Key; generated ES256 if
# absent), alg, at_ttl, rt_ttl, prefix, oidc, authenticate, consent, claims,
# userinfo, logout, pairwise_salt, max_age_leeway, acr_values_supported,
# device.
SV *
new(class, ...)
        SV *class
    CODE:
        HV *self = newHV();
        HV *opts = newHV();
        int i;
        SV *obj, **v, *key = NULL;
        const char *alg;
        PERL_UNUSED_VAR(class);
        sv_2mortal((SV *)opts);
        if ((items - 1) % 2)
            croak("Punk::OAuth2::Server->new: uneven options");
        for (i = 1; i < items; i += 2)
            (void)hv_store_ent(opts, ST(i), newSVsv(ST(i + 1)), 0);

        if (!(v = hv_fetchs(opts, "issuer", 0)) || !SvOK(*v)) {
            SvREFCNT_dec((SV *)self);
            croak("Punk::OAuth2::Server->new: an issuer is required");
        }
        (void)hv_stores(self, "issuer", newSVsv(*v));
        if (!(v = hv_fetchs(opts, "store", 0)) || !SvOK(*v)) {
            SvREFCNT_dec((SV *)self);
            croak("Punk::OAuth2::Server->new: a store is required");
        }
        (void)hv_stores(self, "store", newSVsv(*v));

        alg = (v = hv_fetchs(opts, "alg", 0)) && SvOK(*v)
            ? SvPV_nolen(*v) : "ES256";
        (void)hv_stores(self, "alg", newSVpv(alg, 0));
        (void)hv_stores(self, "at_ttl",
            (v = hv_fetchs(opts, "at_ttl", 0)) && SvOK(*v)
              ? newSVsv(*v) : newSViv(600));
        (void)hv_stores(self, "rt_ttl",
            (v = hv_fetchs(opts, "rt_ttl", 0)) && SvOK(*v)
              ? newSVsv(*v) : newSViv(30 * 86400));
        (void)hv_stores(self, "prefix",
            (v = hv_fetchs(opts, "prefix", 0)) && SvOK(*v)
              ? newSVsv(*v) : newSVpvs("/oauth"));
        if ((v = hv_fetchs(opts, "oidc", 0)) && SvOK(*v))
            (void)hv_stores(self, "oidc", newSVsv(*v));
        if ((v = hv_fetchs(opts, "authenticate", 0)) && SvOK(*v))
            (void)hv_stores(self, "authenticate", newSVsv(*v));
        if ((v = hv_fetchs(opts, "consent", 0)) && SvOK(*v))
            (void)hv_stores(self, "consent", newSVsv(*v));
        if ((v = hv_fetchs(opts, "claims", 0)) && SvOK(*v))
            (void)hv_stores(self, "claims", newSVsv(*v));
        if ((v = hv_fetchs(opts, "userinfo", 0)) && SvOK(*v))
            (void)hv_stores(self, "userinfo", newSVsv(*v));
        if ((v = hv_fetchs(opts, "logout", 0)) && SvOK(*v))
            (void)hv_stores(self, "logout", newSVsv(*v));
        /* OpenID Connect pairwise subjects: the HMAC key. Short enough to
         * guess is short enough to compute every user's subject for every
         * sector with, so it is refused rather than accepted. */
        if ((v = hv_fetchs(opts, "pairwise_salt", 0)) && SvOK(*v)) {
            STRLEN sl;
            (void)SvPVbyte(*v, sl);
            if (sl < 16) {
                SvREFCNT_dec((SV *)self);
                croak("Punk::OAuth2::Server->new: pairwise_salt must be at "
                      "least 16 bytes");
            }
            (void)hv_stores(self, "pairwise_salt", newSVsv(*v));
        }
        /* RFC 8628: device => 1, or device => { page, expires_in, interval,
         * attempts, rate_limit }. Refused rather than half-working on a
         * store without the device methods, and on a key it does not know -
         * a misspelt rate_limit would otherwise be the limiter silently not
         * configured. */
        if ((v = hv_fetchs(opts, "device", 0)) && SvOK(*v) && SvTRUE(*v)) {
            static const char *known[] = { "page", "expires_in", "interval",
                                           "attempts", "rate_limit", NULL };
            static const char *meths[] = { "device_put", "device_get",
                "device_get_by_user_code", "device_update", "device_delete",
                NULL };
            HV *d = (SvROK(*v) && SvTYPE(SvRV(*v)) == SVt_PVHV)
                  ? (HV *)SvRV(*v) : NULL;
            SV **sv;
            int k;
            if (d) {
                HE *he;
                hv_iterinit(d);
                while ((he = hv_iternext(d))) {
                    I32 kl;
                    const char *kp = hv_iterkey(he, &kl);
                    int found = 0;
                    for (k = 0; known[k]; k++)
                        if ((I32)strlen(known[k]) == kl
                            && memEQ(kp, known[k], kl)) found = 1;
                    if (!found) {
                        SvREFCNT_dec((SV *)self);
                        croak("Punk::OAuth2::Server->new: unknown device "
                              "option '%s'", kp);
                    }
                }
                if ((sv = hv_fetchs(d, "page", 0)) && SvOK(*sv))
                    (void)hv_stores(self, "device_page", newSVsv(*sv));
                if ((sv = hv_fetchs(d, "rate_limit", 0)) && SvOK(*sv)) {
                    if (!SvROK(*sv) || SvTYPE(SvRV(*sv)) != SVt_PVCV) {
                        SvREFCNT_dec((SV *)self);
                        croak("Punk::OAuth2::Server->new: device rate_limit "
                              "must be a code reference");
                    }
                    (void)hv_stores(self, "device_rate_limit", newSVsv(*sv));
                }
                if ((sv = hv_fetchs(d, "expires_in", 0)) && SvOK(*sv))
                    (void)hv_stores(self, "device_expires",
                                    newSViv(SvIV(*sv) > 0 ? SvIV(*sv) : 600));
                if ((sv = hv_fetchs(d, "interval", 0)) && SvOK(*sv))
                    (void)hv_stores(self, "device_interval",
                                    newSViv(SvIV(*sv) > 0 ? SvIV(*sv) : 5));
                if ((sv = hv_fetchs(d, "attempts", 0)) && SvOK(*sv))
                    (void)hv_stores(self, "device_attempts",
                                    newSViv(SvIV(*sv) > 0 ? SvIV(*sv) : 5));
            }
            {
                SV **st = hv_fetchs(self, "store", 0);
                for (k = 0; meths[k]; k++) {
                    dSP; int count; int can = 0;
                    ENTER; SAVETMPS; PUSHMARK(SP);
                    XPUSHs(*st);
                    XPUSHs(sv_2mortal(newSVpv(meths[k], 0)));
                    PUTBACK;
                    count = call_method("can", G_SCALAR | G_EVAL); SPAGAIN;
                    if (count > 0) { SV *r = POPs; can = SvTRUE(r); }
                    PUTBACK; FREETMPS; LEAVE;
                    if (!can) {
                        SvREFCNT_dec((SV *)self);
                        croak("Punk::OAuth2::Server->new: device needs a store "
                              "with %s", meths[k]);
                    }
                }
            }
            (void)hv_stores(self, "device_on", newSViv(1));
        }
        if ((v = hv_fetchs(opts, "max_age_leeway", 0)) && SvOK(*v))
            (void)hv_stores(self, "max_age_leeway", newSViv(SvIV(*v)));
        if ((v = hv_fetchs(opts, "acr_values_supported", 0)) && SvOK(*v))
            (void)hv_stores(self, "acr_values_supported", newSVsv(*v));

        /* the signing key: a supplied Crypt::JWS::Key, or a fresh one */
        if ((v = hv_fetchs(opts, "key", 0)) && SvOK(*v)
            && SvROK(*v) && sv_isobject(*v)) {
            key = SvREFCNT_inc(*v);
        }
        else {
            dSP; int count;
            ENTER; SAVETMPS; PUSHMARK(SP);
            XPUSHs(sv_2mortal(newSVpvs("Crypt::JWS::Key")));
            XPUSHs(sv_2mortal(newSVpv(alg, 0)));
            PUTBACK;
            count = call_method("generate", G_SCALAR | G_EVAL); SPAGAIN;
            if (!SvTRUE(ERRSV) && count > 0) key = SvREFCNT_inc(POPs);
            else if (count > 0) (void)POPs;
            PUTBACK; FREETMPS; LEAVE;
            if (!key) { SvREFCNT_dec((SV *)self);
                croak("Punk::OAuth2::Server: key generation failed"); }
        }
        (void)hv_stores(self, "key", key);
        /* kid = key->thumbprint */
        {
            dSP; int count; SV *kid = NULL;
            ENTER; SAVETMPS; PUSHMARK(SP); XPUSHs(key); PUTBACK;
            count = call_method("thumbprint", G_SCALAR | G_EVAL); SPAGAIN;
            if (!SvTRUE(ERRSV) && count > 0) kid = SvREFCNT_inc(POPs);
            else if (count > 0) (void)POPs;
            PUTBACK; FREETMPS; LEAVE;
            (void)hv_stores(self, "kid", kid ? kid : newSVpvs("1"));
        }

        obj = newRV_noinc((SV *)self);
        sv_bless(obj, gv_stashpvs("Punk::OAuth2::Server", GV_ADD));
        RETVAL = obj;
    OUTPUT:
        RETVAL

SV *
authorize(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_authorize(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
token(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_token(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
revoke(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_revoke(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
introspect(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_introspect(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
userinfo(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_userinfo(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
logout(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_logout(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
device_authorization(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_device_authorization(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
device(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_device(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
jwks(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_jwks(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
metadata(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_metadata(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
register(self, c)
        SV *self
        SV *c
    CODE:
        RETVAL = pox_srv_register(aTHX_ self, c);
    OUTPUT:
        RETVAL

SV *
prefix(self)
        SV *self
    CODE:
        SV *p = pox_srv_get(aTHX_ pox_srv_hv(aTHX_ self), "prefix");
        RETVAL = p ? newSVsv(p) : newSVpvs("/oauth");
    OUTPUT:
        RETVAL

MODULE = Punk::OAuth2  PACKAGE = Punk::OAuth2::Server::LogoutRequest

# $request->hint_matches($user_id): whether the id_token_hint named this
# user, computed as the sub this client was told (public or pairwise).
int
hint_matches(self, user_id)
        SV *self
        SV *user_id
    CODE:
        RETVAL = pox_logout_hint_matches(aTHX_ self, user_id);
    OUTPUT:
        RETVAL
