#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "perl_mldsa_adapter.h"

#define PRIVATE_KEY "Crypt::MLDSA::PrivateKey"
#define PUBLIC_KEY  "Crypt::MLDSA::PublicKey"

typedef char fits_size_t[sizeof(STRLEN) <= sizeof(size_t) ? 1 : -1];
typedef const pm_key *PrivateKey;
typedef const pm_key *PublicKey;
typedef pm_bytes SeedBytes;
typedef pm_bytes Context;

static const Context empty_context = { (const uint8_t *)"", 0 };
static const char *const set_names[PM_COUNT] = {
    [PM_44] = "ML-DSA-44", [PM_65] = "ML-DSA-65", [PM_87] = "ML-DSA-87",
};

/* A tied FETCH can remove later arguments from their container. */
static void pin_arguments(pTHX_ SV **args, I32 count)
{
    for (I32 i = 0; i < count; ++i)
        sv_2mortal(SvREFCNT_inc(args[i]));
}

static SV *snapshot(pTHX_ SV *arg)
{
    return sv_mortalcopy(arg);
}

static SV *byte_string(pTHX_ SV *s)
{
    if (!SvOK(s) || SvROK(s) || isGV_with_GP(s))
        croak("Expected a byte string");
    return s;
}

static pm_bytes octets(pTHX_ SV *arg)
{
    SV *s = snapshot(aTHX_ arg);
    STRLEN len;
    const char *data = SvPVbyte(byte_string(aTHX_ s), len);
    return (pm_bytes){ (const uint8_t *)data, len };
}

static Context context_bytes(pTHX_ SV *arg)
{
    Context ctx = octets(aTHX_ arg);
    if (ctx.len > 255) croak("Context exceeds 255 bytes");
    return ctx;
}

static enum pm_set parameter_set(pTHX_ SV *arg)
{
    pm_bytes s = octets(aTHX_ arg);
    for (int n = 0; n < PM_COUNT; ++n)
        if (s.len == strlen(set_names[n]) && memEQ(s.data, set_names[n], s.len))
            return (enum pm_set)n;
    croak("Unsupported parameter set");
}

static void wipe_scalar(pTHX_ void *ptr)
{
    SV *s = ptr;
    pm_wipe(SvPVX(s), SvLEN(s));
    SvREFCNT_dec(s);
}

static pm_bytes secret_bytes(pTHX_ SV *s)
{
    STRLEN len;
    /* Detach copy-on-write storage before scheduling the wipe. */
    const char *data = SvPVbyte_force(s, len);
    SAVEDESTRUCTOR_X(wipe_scalar, SvREFCNT_inc(s));
    return (pm_bytes){ (const uint8_t *)data, len };
}

static pm_bytes entropy(pTHX)
{
    dSP;
    PUSHMARK(SP);
    mXPUSHi(PM_SEED);
    PUTBACK;
    int count = call_pv("Crypt::SysRandom::random_bytes", G_SCALAR);
    SPAGAIN;
    SV *s = count == 1 ? POPs : NULL;
    PUTBACK;
    if (s && (SvMAGICAL(s) || !SvTEMP(s) || SvREADONLY(s) || SvREFCNT(s) != 1))
        s = sv_mortalcopy(s);
    if (!s || !SvPOK(s) || SvROK(s) || SvUTF8(s) || SvCUR(s) != PM_SEED)
        croak("Crypt::SysRandom failed to return 32 bytes");
    return secret_bytes(aTHX_ s);
}

static int invalidate_cloned_key(pTHX_ MAGIC *mg, CLONE_PARAMS *params)
{
    PERL_UNUSED_ARG(params);
    mg->mg_ptr = NULL;
    return 0;
}

static int release_key(pTHX_ SV *sv, MAGIC *mg)
{
    PERL_UNUSED_ARG(sv);
    pm_free((pm_key *)mg->mg_ptr);
    return 0;
}

static MGVTBL key_magic = {
    .svt_free = release_key,
    .svt_dup = invalidate_cloned_key,
};

static MAGIC *find_key_magic(pTHX_ SV *self)
{
    if (!SvROK(self) || !SvMAGICAL(SvRV(self))) return NULL;
    return mg_findext(SvRV(self), PERL_MAGIC_ext, &key_magic);
}

static const pm_key *unwrap_key(pTHX_ SV *self, bool secret)
{
    SvGETMAGIC(self);
    MAGIC *mg = find_key_magic(aTHX_ self);
    const pm_key *key = mg ? (const pm_key *)mg->mg_ptr : NULL;
    if (!key || !!pm_seed(key) != secret || !SvOBJECT(SvRV(self)) ||
        SvSTASH(SvRV(self)) != gv_stashpv(secret ? PRIVATE_KEY : PUBLIC_KEY, 0))
        croak("Invalid ML-DSA key");
    return key;
}

static SV *construct_key(pTHX_ enum pm_set set, bool secret, pm_bytes input)
{
    if (input.len != (secret ? PM_SEED : pm_public_size(set)))
        croak("Invalid %s length", secret ? "seed" : "public key");

    HV *stash = gv_stashpv(secret ? PRIVATE_KEY : PUBLIC_KEY, GV_ADD);
    SV *inner = sv_newmortal();
    MAGIC *mg = sv_magicext(inner, NULL, PERL_MAGIC_ext, &key_magic, NULL, 0);
    mg->mg_flags |= MGf_DUP;
    pm_key *key;
    int rc = pm_create(&key, set, secret, input);
    if (rc) croak("Key creation: %s", pm_error(rc));
    mg->mg_ptr = (char *)key;

    SV *self = sv_bless(newRV_inc(inner), stash);
    SvREADONLY_on(inner);
    return self;
}

static SV *mldsa_sign(pTHX_ PrivateKey key, pm_bytes message, Context context, pm_bytes rnd)
{
    size_t len = pm_signature_size(key);
    SV *sig = newSV(len);
    int rc = pm_sign(key, (uint8_t *)SvPVX(sig), len, message, context, rnd);
    if (rc) {
        SvREFCNT_dec(sig);
        croak("Signing: %s", pm_error(rc));
    }
    SvCUR_set(sig, len);
    SvPOK_only(sig);
    *SvEND(sig) = '\0';
    return sig;
}

static bool mldsa_verify(pTHX_ PublicKey key, pm_bytes signature, pm_bytes message, Context context)
{
    int valid;
    int rc = pm_verify(key, signature, message, context, &valid);
    if (rc) croak("Verification: %s", pm_error(rc));
    return valid;
}

MODULE = Crypt::MLDSA   PACKAGE = Crypt::MLDSA   PREFIX = pm
PROTOTYPES: DISABLE

#ifdef PM_NATIVE

const char *pm_implementation()

#endif

TYPEMAP: <<END
enum pm_set   T_PARAMETER_SET
pm_bytes      T_OCTETS
SeedBytes     T_SEED
PrivateKey    T_PRIVATE_KEY
PublicKey     T_PUBLIC_KEY

INPUT
T_PARAMETER_SET
    $var = parameter_set(aTHX_ $arg)
T_OCTETS
    $var = octets(aTHX_ $arg)
T_SEED
    $var = secret_bytes(aTHX_ byte_string(aTHX_ snapshot(aTHX_ $arg)))
T_PRIVATE_KEY
    $var = unwrap_key(aTHX_ $arg, TRUE)
T_PUBLIC_KEY
    $var = unwrap_key(aTHX_ $arg, FALSE)
END

MODULE = Crypt::MLDSA   PACKAGE = Crypt::MLDSA::PrivateKey   PREFIX = mldsa_

SCOPE: ENABLE
SV *generate(class, enum pm_set set)
  CODE:
    RETVAL = construct_key(aTHX_ set, TRUE, entropy(aTHX));
  OUTPUT: RETVAL

SCOPE: ENABLE
SV *from_seed(class, enum pm_set set, SeedBytes seed)
  PREINIT:
    pin_arguments(aTHX_ &ST(0), items);
  CODE:
    RETVAL = construct_key(aTHX_ set, TRUE, seed);
  OUTPUT: RETVAL

const char *parameter_set(PrivateKey key)
  CODE:
    RETVAL = set_names[pm_parameter_set(key)];
  OUTPUT: RETVAL

SV *export_seed(PrivateKey key)
  CODE:
    RETVAL = newSVpvn((const char *)pm_seed(key), PM_SEED);
  OUTPUT: RETVAL

SV *public_key(PrivateKey key)
  CODE:
    RETVAL = construct_key(aTHX_ pm_parameter_set(key), FALSE, pm_public(key));
  OUTPUT: RETVAL

SCOPE: ENABLE
SV *mldsa_sign(SV *self, SV *message, SV *context = NULL)
  PREINIT:
    pin_arguments(aTHX_ &ST(0), items);
  CODE:
    /* The RNG runs Perl, so call it before reading the arguments. */
    pm_bytes rnd = entropy(aTHX);
    SV *owner = snapshot(aTHX_ self);
    pm_bytes msg = octets(aTHX_ message);
    Context ctx = context ? context_bytes(aTHX_ context) : empty_context;
    PrivateKey key = unwrap_key(aTHX_ owner, TRUE);
    RETVAL = mldsa_sign(aTHX_ key, msg, ctx, rnd);
  OUTPUT: RETVAL

MODULE = Crypt::MLDSA   PACKAGE = Crypt::MLDSA::PublicKey   PREFIX = mldsa_

SV *from_raw(class, enum pm_set set, pm_bytes raw)
  PREINIT:
    pin_arguments(aTHX_ &ST(0), items);
  CODE:
    RETVAL = construct_key(aTHX_ set, FALSE, raw);
  OUTPUT: RETVAL

const char *parameter_set(PublicKey key)
  CODE:
    RETVAL = set_names[pm_parameter_set(key)];
  OUTPUT: RETVAL

SV *export_raw(PublicKey key)
  CODE:
    pm_bytes raw = pm_public(key);
    RETVAL = newSVpvn((const char *)raw.data, raw.len);
  OUTPUT: RETVAL

bool mldsa_verify(SV *self, SV *signature, SV *message, SV *context = NULL)
  PREINIT:
    pin_arguments(aTHX_ &ST(0), items);
  CODE:
    SV *owner = snapshot(aTHX_ self);
    pm_bytes sig = octets(aTHX_ signature);
    pm_bytes msg = octets(aTHX_ message);
    Context ctx = context ? context_bytes(aTHX_ context) : empty_context;
    PublicKey key = unwrap_key(aTHX_ owner, FALSE);
    RETVAL = mldsa_verify(aTHX_ key, sig, msg, ctx);
  OUTPUT: RETVAL
