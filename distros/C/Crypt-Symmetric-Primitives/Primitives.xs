#define PERL_NO_GET_CONTEXT
/* Where perl was built to keep a heap for each interpreter, XSUB.h turns
 * malloc and free into calls that need an interpreter in hand, and the
 * allocator a test installs below has none. What is allocated in this file
 * is freed in this file, so the plain ones are the right ones. */
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "symprim/config.h"
#include "symprim/symprim.h"
#include "symprim/abi.h"
#include "symprim/argon2id.h"
#include "symprim/blake2b.h"
#include "symprim/random.h"
#include "symprim/wipe.h"
#include "symprim/xchacha20poly1305.h"

/* ---- hooks for tests ------------------------------------------------------ */

static int failing_random(void *buf, size_t len)
{
    PERL_UNUSED_ARG(buf);
    PERL_UNUSED_ARG(len);
    return SYMPRIM_E_RANDOM;
}

/* An allocator a test can make fail on the Nth call, and that counts what is
 * still held. Not per interpreter: tests only. What it hands out is filled
 * with a pattern: fresh memory from the system is often all zero, and code
 * that reads what it never wrote, or frees a pointer it never set, then
 * passes by luck. */
static IV hook_fail_after = -1;
static IV hook_calls = 0;
static IV hook_live = 0;

static void *hooked_malloc(size_t size)
{
    void *p;

    hook_calls++;
    if (hook_fail_after == 0)
        return NULL;
    if (hook_fail_after > 0)
        hook_fail_after--;
    p = malloc(size);
    /* The system refusing a test the few bytes it asks for is not something
     * a test can arrange.
     # uncoverable branch false
     # uncoverable condition right */
    if (p) {
        hook_live++;
        memset(p, 0xA5, size);
    }
    return p;
}

/* Growing what a test holds. From nothing it is a malloc, and is counted,
 * refused and filled as one. */
static void *hooked_realloc(void *ptr, size_t size)
{
    if (!ptr)
        return hooked_malloc(size);
    hook_calls++;
    if (hook_fail_after == 0)
        return NULL;
    if (hook_fail_after > 0)
        hook_fail_after--;
    return realloc(ptr, size);
}

static void hooked_free(void *ptr)
{
    hook_live--;
    free(ptr);
}

static const symprim_allocator hooked_allocator = { hooked_malloc, hooked_realloc, hooked_free };

/* ---- what the engine refuses, by name ------------------------------------- */

/* Every answer the engine has, in the order of its numbers. */
static const struct { int code; const char *name; } error_names[] = {
    { SYMPRIM_OK, "SYMPRIM_OK" },
    { SYMPRIM_E_ARGUMENT, "SYMPRIM_E_ARGUMENT" },
    { SYMPRIM_E_MEMORY, "SYMPRIM_E_MEMORY" },
    { SYMPRIM_E_RANDOM, "SYMPRIM_E_RANDOM" },
    { SYMPRIM_E_NOLOCK, "SYMPRIM_E_NOLOCK" },
    { SYMPRIM_E_AUTH, "SYMPRIM_E_AUTH" },
};

/* ---- the two halves of a door --------------------------------------------- *
 *
 * A door reads its arguments in two halves, and the order is the rule.
 *
 * In the FIRST half every argument is read. Reading can run Perl code: the
 * FETCH of a tied scalar or array, an object turning itself into a string or
 * a number, a warning handler when undef or a word is used as a number. That
 * code can change, shrink or free any scalar the caller still owns, the
 * other arguments among them. So in this half nothing is pointed at: a
 * number is turned into a C number at once, clicks are copied out of their
 * arrays, and a byte string is either the caller's own scalar, already plain
 * bytes, or a private copy that no Perl code can reach.
 *
 * In the SECOND half pointers are taken, by bytes_at alone, which looks at
 * a scalar and runs nothing. From the first pointer to the engine's return
 * no Perl code runs. If the first half left a caller's scalar no longer
 * plain bytes, bytes_at says so and the call croaks.
 *
 * settled, text_of and bytes_of are the first half. bytes_at is the second. */

/* A copy made in the first half is this call's own, and nothing is to be
 * hung on it. Under -T a copy of what came from outside is marked as its
 * source was, and before perl 5.18 a marked scalar shows only the private
 * flags of what it holds, so that every test below would take it for
 * nothing at all. The mark comes off the copy. The caller's own scalar keeps
 * its own. */
static SV *unmarked(pTHX_ SV *copy)
{
    if (SvMAGICAL(copy))
        sv_unmagic(copy, PERL_MAGIC_taint);
    return copy;
}

/* A scalar whose value is fetched when it is read (a tied one, a capture
 * variable such as $1, a substr, an element of a tied array) is fetched
 * once, here, into a plain copy, and every later read is of the copy. A
 * test of whether such an argument is defined would otherwise see what the
 * read before last left behind, and a key given in $1 would count as no
 * key. From perl 5.18 a scalar whose only magic is the mark of -T is read
 * where it stands: its flags are true, and copying it would double every
 * input of a program run under -T. Before 5.18 its flags do not say what it
 * holds, and it is copied as the rest are. */
static SV *settled(pTHX_ SV *sv)
{
    /* Kept alive for as long as the call lasts, whatever the caller's code
     * does with its own reference meanwhile. */
    sv = sv_2mortal(SvREFCNT_inc_simple_NN(sv));
    if (!SvGMAGICAL(sv))
        return sv;
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 18)
    {
        MAGIC *mg = SvMAGIC(sv);

        /* A scalar that says its value is fetched has something hung on it,
         * so there is always a first thing here to look at.
         # uncoverable condition right count:1 */
        if (mg && mg->mg_type == PERL_MAGIC_taint && !mg->mg_moremagic) {
            SvGETMAGIC(sv);
            return sv;
        }
    }
#endif
    return unmarked(aTHX_ sv_mortalcopy(sv));
}

/* The same, and an object that turns itself into a string does that once,
 * here, as well. A reference that does not is refused. Its text would be
 * an address in memory: as a password it is one that can never be given
 * again, and as a message it is nothing its sender meant. */
static SV *text_of(pTHX_ SV *sv)
{
    SV *said, *copy;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv))
        return sv;
    said = SvAMAGIC(sv) ? amagic_call(sv, &PL_sv_undef, string_amg, AMGf_noright | AMGf_unary) : NULL;
    if (!said)
        croak("a reference is not bytes");
    copy = sv_newmortal();
    sv_copypv(copy, said);
    return unmarked(aTHX_ copy);
}

/* An argument read as bytes. What comes back is plain bytes now: the
 * caller's own scalar when it already is, and otherwise a private copy made
 * so. Making it so warns for undef, which becomes no bytes, and croaks for
 * a character above 255, as every byte argument of every door does. */
static SV *bytes_of(pTHX_ SV *sv)
{
    STRLEN len;

    sv = text_of(aTHX_ sv);
    if (SvPOK(sv) && !SvUTF8(sv))
        return sv;
    sv = unmarked(aTHX_ sv_mortalcopy(sv));
    (void)SvPVbyte_force(sv, len);
    return sv;
}

/* The second half: where the bytes of an argument are, and how many. Runs
 * no Perl code and changes nothing. */
static const uint8_t *bytes_at(pTHX_ SV *sv, STRLEN *len)
{
    if (!SvPOK(sv) || SvUTF8(sv))
        croak("an argument was changed while the others were being read");
    *len = SvCUR(sv);
    return (const uint8_t *)SvPVX_const(sv);
}

/* The same without the croak, for a door that has something to wipe first:
 * NULL where bytes_at would croak. */
static const uint8_t *bytes_at_or_null(SV *sv, STRLEN *len)
{
    if (!SvPOK(sv) || SvUTF8(sv))
        return NULL;
    *len = SvCUR(sv);
    return (const uint8_t *)SvPVX_const(sv);
}

/* ---- numbers -------------------------------------------------------------- */

/* A whole number spelt as text: an optional sign and digits, then at most a
 * point with nothing but zeros behind it, with spaces allowed before and
 * after as perl allows them. Nothing else is one: no other fraction and no
 * exponent. Text is judged by what it says and never by the floating point
 * number nearest to it, which would take 411.99999999999999999 for 412 on
 * one perl and not on another. */
static int whole_text(const char *p, STRLEN len, int64_t *out)
{
    const int64_t most = INT64_C(9007199254740992);
    STRLEN at = 0;
    int64_t value = 0;
    int negative = 0;

    while (at < len && isSPACE(p[at]))
        at++;
    if (at < len && (p[at] == '-' || p[at] == '+'))
        negative = p[at++] == '-';
    if (at >= len || !isDIGIT(p[at]))
        return 0;
    for (; at < len && isDIGIT(p[at]); at++) {
        value = value * 10 + (p[at] - '0');
        if (value > most)
            return 0;
    }
    if (at < len && p[at] == '.')
        for (at++; at < len && p[at] == '0'; at++)
            ;
    while (at < len && isSPACE(p[at]))
        at++;
    if (at != len)
        return 0;
    *out = negative ? -value : value;
    return 1;
}

/* A number from Perl is a whole number and nothing else: a fraction is
 * refused, never rounded, since two programs that round differently would
 * be two different keys, and a word or undef is not taken for 0. Nor is a
 * reference, whatever it would turn itself into. The answer is 64 bits wide
 * whatever an integer is on this perl, and is held to 2**53 either way, past
 * which a floating point number no longer holds every whole number: so the
 * same value is a number, or is not one, on every perl alike. A string that
 * has never been used as a number is read as text. Runs no Perl code when sv
 * is plain, as a settled one is. */
static int whole_number(pTHX_ SV *sv, int64_t *out)
{
    const int64_t most = INT64_C(9007199254740992);
    NV nv;

    sv = settled(aTHX_ sv);
    if (!SvOK(sv) || SvROK(sv))
        return 0;
    if (SvPOK(sv) && !SvIOKp(sv) && !SvNOKp(sv))
        return whole_text(SvPVX_const(sv), SvCUR(sv), out);
    if (!looks_like_number(sv))
        return 0;
    if (SvIOK(sv) && !SvNOK(sv)) {
        /* An integer held unsigned is past every signed one, and is read as
         * the unsigned one it is. Where an integer is 64 bits that puts it
         * past the most this takes, so it is never read at all and only the
         * refusal is met. Where an integer is 32 bits it is a number from
         * 2**31 to 2**32 - 1, which is one this takes.
         # uncoverable condition right count:2 class:ignore_covered_err */
        if (SvIsUV(sv) && (uint64_t)SvUVX(sv) > (uint64_t)most)
            return 0;
        /*
         # uncoverable condition left class:ignore_covered_err */
        *out = SvIsUV(sv) ? (int64_t)SvUVX(sv) : (int64_t)SvIVX(sv);
        return *out >= -most && *out <= most;
    }
    nv = SvNV(sv);
    if (!(nv >= -9007199254740992.0 && nv <= 9007199254740992.0))
        return 0;
    *out = (int64_t)nv;
    return (NV)*out == nv;
}

/* A cost, a length, a side or a radius, by name: a whole number. One that
 * is under zero or too big for 32 bits becomes the largest 32 bit number,
 * which whoever takes it refuses like any other that is out of range. What
 * is not a whole number at all is refused here. */
static uint32_t number_named(pTHX_ const char *door, const char *name, SV *sv)
{
    int64_t value;

    if (!whole_number(aTHX_ sv, &value))
        croak("%s: %s is a whole number", door, name);
    return value < 0 || value > INT64_C(0xFFFFFFFF) ? 0xFFFFFFFFUL : (uint32_t)value;
}

/* A number that must lie between two others, and says so when it does not. */
static uint32_t number_between(pTHX_ const char *door, const char *name, SV *sv,
                               uint32_t least, uint32_t most)
{
    int64_t value;

    if (!whole_number(aTHX_ sv, &value) || value < (int64_t)least || value > (int64_t)most)
        croak("%s: %s is a whole number from %lu to %lu", door, name,
              (unsigned long)least, (unsigned long)most);
    return (uint32_t)value;
}

/* ---- when the engine refuses what a door let through ---------------------- */

/* Every door looks at what it is given before the engine does, and refuses
 * in words of its own. The engine looks again. Were it ever to refuse what a
 * door had let through, the two would have come apart: the caller is then
 * told in the engine's words, and nothing is left behind, since what was
 * being made is let go and what was secret is wiped. No test can make them
 * come apart, because each check a door makes is one the engine makes. */
static void engine_agreed(pTHX_ int code, SV *made, void *secret, size_t len)
{
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (code != SYMPRIM_OK) {
        SvREFCNT_dec(made); /* # uncoverable statement */
        symprim_wipe(secret, len); /* # uncoverable statement */
        croak("%s", symprim_error_message(code)); /* # uncoverable statement */
    }
}

/* ---- a hash object -------------------------------------------------------- */

/* The state of a hash object is kept where Perl code cannot reach it: in
 * memory of its own, hung on the object by magic that only this file can
 * make. So a dump of the object shows no key, a string blessed into the
 * class is not an object, a thread gets a state of its own, and the state
 * is wiped when the object goes. */
static int blake2b_gone(pTHX_ SV *sv, MAGIC *mg)
{
    PERL_UNUSED_ARG(sv);
    symprim_wipe(mg->mg_ptr, sizeof(symprim_blake2b_state));
    Safefree(mg->mg_ptr);
    mg->mg_ptr = NULL;
    return 0;
}

#ifdef USE_ITHREADS
static int blake2b_cloned(pTHX_ MAGIC *mg, CLONE_PARAMS *param)
{
    symprim_blake2b_state *copy;

    PERL_UNUSED_ARG(param);
    Newx(copy, 1, symprim_blake2b_state);
    Copy(mg->mg_ptr, copy, 1, symprim_blake2b_state);
    mg->mg_ptr = (char *)copy;
    return 0;
}
#endif

static MGVTBL blake2b_magic = {
    NULL, NULL, NULL, NULL, blake2b_gone, NULL,
#ifdef USE_ITHREADS
    blake2b_cloned,
#else
    NULL,
#endif
    NULL
};

/* Hangs a state on a new object. From here the object owns it. */
static void blake2b_attach(pTHX_ SV *object, symprim_blake2b_state *state)
{
    MAGIC *mg = sv_magicext(object, NULL, PERL_MAGIC_ext, &blake2b_magic, (const char *)state, 0);

#ifdef USE_ITHREADS
    mg->mg_flags |= MGf_DUP;
#else
    PERL_UNUSED_VAR(mg);
#endif
}

static symprim_blake2b_state *blake2b_state(pTHX_ SV *self)
{
    MAGIC *mg;

    if (SvROK(self) && SvTYPE(SvRV(self)) >= SVt_PVMG)
        for (mg = SvMAGIC(SvRV(self)); mg; mg = mg->mg_moremagic)
            /* A state is hung on in the same step as what marks the object,
             * and is taken off only as the object goes, so what is marked
             * as this file's always has one.
             # uncoverable condition right count:3 */
            if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &blake2b_magic && mg->mg_ptr)
                return (symprim_blake2b_state *)mg->mg_ptr;
    croak("not a Crypt::Symmetric::Primitives::BLAKE2b object");
    return NULL;
}

/* ---- names and values ----------------------------------------------------- */

/* A door that takes names and values says which names it knows, and which
 * of them are read as bytes. */
typedef struct {
    const char *name;
    int bytes;
} named;

/* The first half of such a door: its values sorted into slots in the order
 * of its table. A name given twice is taken as a hash would take it, the
 * last one standing, and a value of undef is a name not given: its slot is
 * NULL. A value read as bytes comes back from bytes_of, and any other
 * settled. */
static void named_arguments(pTHX_ const char *door, SV **args, I32 items,
                            const named *known, I32 count, SV **slots)
{
    I32 i, j;

    if (items & 1)
        croak("%s takes name and value pairs", door);
    for (j = 0; j < count; j++)
        slots[j] = NULL;
    for (i = 0; i < items; i += 2) {
        SV *name = bytes_of(aTHX_ args[i]);
        SV *value = settled(aTHX_ args[i + 1]);
        const char *spelt = SvPVX_const(name);
        STRLEN spelt_len = SvCUR(name);

        /* A name is all of what was given, a zero byte in it included. */
        for (j = 0; j < count && !(strlen(known[j].name) == spelt_len && memEQ(known[j].name, spelt, spelt_len)); j++)
            ;
        if (j == count)
            croak("%s does not know '%s'", door, spelt);
        if (!SvOK(value))
            slots[j] = NULL;
        else
            slots[j] = known[j].bytes ? bytes_of(aTHX_ value) : value;
    }
}

MODULE = Crypt::Symmetric::Primitives  PACKAGE = Crypt::Symmetric::Primitives

PROTOTYPES: DISABLE

INCLUDE: xs/services.xs

INCLUDE: xs/blake2b.xs

INCLUDE: xs/argon2id.xs

INCLUDE: xs/aead.xs

INCLUDE: xs/abi.xs
