#define PERL_NO_GET_CONTEXT

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#define NEED_my_snprintf
#include "ppport.h"

/* The walk of Data::Dig, for ordinary steps: a method found on an object, a key
   of a plain hash, an index of a plain array. From the first step that is
   anything else, the rest is handed over to Data::Dig::_dig_generic, in Perl,
   which has every rule and every error message. So when in doubt, hand over.

   In the functions below, ax is where the XSUB's arguments start on Perl's
   stack: ST(0) is the start, ST(1) the first step. ST looks the stack up again
   each time, as a method that is called may move it. */

/* Room for any IV as a string */
#define IV_STRING_SIZE 32

/* What a walk holds while methods run, once it has called one */
typedef struct {
    SV  *start;           /* The next method's invocant, as $start in Perl */
    SV  *callers_error;   /* $@ before the walk, or NULL if it was empty */
    bool has_scope;       /* ENTER and SAVETMPS done */
    bool has_methods;     /* start and callers_error set */
} walk_t;

/* /\A-?[0-9]+\z/, as in Data::Dig */
static bool
is_index(const char *name, STRLEN len)
{
    const char *p   = name;
    const char *end = name + len;

    if (p < end && *p == '-')
        p++;

    if (p == end)
        return FALSE;

    for (; p < end; p++) {
        if (*p < '0' || *p > '9')
            return FALSE;
    }

    return TRUE;
}

/* Sets *index to a step's array index, as Perl would take it. False if the step
   is not an index, or is one to hand over. */
static bool
get_index(pTHX_ SV *step, I32 *index)
{
    if (SvPOK(step)) {
        STRLEN      len;
        const char *name = SvPV_const(step, len);
        const char *end  = name + len;
        bool        is_negative;
        I32         digits = 0;

        if (!is_index(name, len))
            return FALSE;

        if (!SvIOK(step)) {
            /* A dualvar; or could be more than an I32 holds. Before 5.18, a copy
               of a tied dualvar has only the private flags for its number. */
            if (SvNIOKp(step) || len > 9)
                return FALSE;

            is_negative = *name == '-';
            if (is_negative)
                name++;

            for (; name < end; name++)
                digits = digits * 10 + (*name - '0');

            *index = is_negative ? -digits : digits;
            return TRUE;
        }
    }
    else if (!SvIOK(step) || SvNOK(step)) {
        /* A number with an NV may be 1e15 as a string, not an index */
        return FALSE;
    }

    /* Perl indexes by the number, when a string has one too */
    if (SvIsUV(step) || SvIVX(step) > I32_MAX || SvIVX(step) < I32_MIN)
        return FALSE;

    *index = (I32)SvIVX(step);
    return TRUE;
}

/* The method a step calls on an object, or NULL to hand the step over: a name
   with a class to look in, a method for AUTOLOAD, one that is only declared, or
   one that isn't there */
static CV *
find_method(pTHX_ SV *referent, SV *step)
{
    HV         *stash = SvSTASH(referent);
    const char *name;
    STRLEN      len;
    GV         *gv;
    CV         *cv;

    if (!SvPOK(step) || SvUTF8(step) || !HvNAME(stash))
        return NULL;

    name = SvPV_const(step, len);

    if (len == 0 || len > I32_MAX || memchr(name, ':', len) || memchr(name, '\'', len) || memchr(name, '\0', len))
        return NULL;

    gv = gv_fetchmeth(stash, name, len, 0);
    if (!gv || !isGV(gv))
        return NULL;

    cv = GvCV(gv);
    if (!cv || (!CvROOT(cv) && !CvXSUB(cv)))
        return NULL;

    return cv;
}

/* Sets *value to what a step finds in a plain hash or array, &PL_sv_undef if
   nothing. False to hand the step over. */
static bool
step_into_data(pTHX_ SV *data, SV *step, bool is_dig_m, SV **value)
{
    SV **found;

    /* Magic is a tie, or a variable such as %ENV. A read-only hash dies for a
       key it doesn't allow. */
    if (SvOBJECT(data) || SvMAGICAL(data) || SvREADONLY(data))
        return FALSE;

    if (SvTYPE(data) == SVt_PVAV) {
        I32 index;

        if (!get_index(aTHX_ step, &index))
            return FALSE;

        found = av_fetch((AV *)data, index, 0);
    }
    else if (SvTYPE(data) == SVt_PVHV && !is_dig_m) {
        if (SvPOK(step) && !SvUTF8(step)) {
            STRLEN      len;
            const char *name = SvPV_const(step, len);

            if (len > I32_MAX)
                return FALSE;

            found = hv_fetch((HV *)data, name, (I32)len, 0);
        }
        else if (SvIOK(step) && !SvPOK(step) && !SvNOK(step) && !SvIsUV(step)) {
            /* Not SvPV, which would make the caller's number a string too */
            char name[IV_STRING_SIZE];
            int  len = my_snprintf(name, sizeof(name), "%" IVdf, SvIVX(step));

            found = hv_fetch((HV *)data, name, len, 0);
        }
        else {
            return FALSE;
        }
    }
    else {
        return FALSE;
    }

    if (!found) {
        *value = &PL_sv_undef;
        return TRUE;
    }

    /* Reading it could run code, such as a tie's FETCH */
    if (SvGMAGICAL(*found))
        return FALSE;

    *value = *found;
    return TRUE;
}

static void
open_scope(pTHX_ walk_t *walk)
{
    if (!walk->has_scope) {
        ENTER;
        SAVETMPS;
        walk->has_scope = TRUE;
    }
}

/* Before each method. The method may free or change anything the caller has, so
   from the first one on, the walk holds the start and the steps left itself, as
   the Perl walk does. The scope frees them, even if the method dies. */
static void
hold_for_method(pTHX_ walk_t *walk, I32 ax, I32 items, I32 step_number, SV *start)
{
    I32 n;

    if (walk->has_methods) {
        if (start != walk->start) {
            sv_setsv(walk->start, start);

            /* What the start was in, if nothing else holds it */
            FREETMPS;
        }

        return;
    }

    /* The method sees an empty $@. Not local $@: before 5.14, a die while $@ is
       localized can lose the error. */
    {
        SV *error = ERRSV;

        if (!SvPOK(error) || SvCUR(error)) {
            /* Outside the scope, as it is put back after the scope ends */
            walk->callers_error = sv_mortalcopy(error);
            sv_setpvn(ERRSV, "", 0);
        }
    }

    open_scope(aTHX_ walk);

    walk->start = newSVsv(start);
    SAVEFREESV(walk->start);
    walk->has_methods = TRUE;

    for (n = step_number + 1; n < items; n++) {
        SV *step = ST(n);

        /* A temporary is the call's own, such as each word of qw() on newer
           Perls */
        if (SvTEMP(step) && SvREFCNT(step) == 1)
            continue;

        /* A constant can't change */
        if (SvREADONLY(step)) {
            SvREFCNT_inc_simple_void_NN(step);
        }
        else {
            step  = newSVsv(step);
            ST(n) = step;
        }

        SAVEFREESV(step);
    }
}

/* Ends the walk, with count results in ST(0) and up, each with a reference for
   the caller */
static void
end_walk(pTHX_ walk_t *walk, I32 ax, I32 count)
{
    I32 n;

    if (!walk->has_scope)
        return;

    /* Objects the walk made, and nothing else holds, are destroyed here */
    PL_stack_sp = PL_stack_base + ax + count - 1;
    FREETMPS;
    LEAVE;

    for (n = 0; n < count; n++)
        sv_2mortal(ST(n));

    if (walk->has_methods) {
        /* After the DESTROYs, which can set $@ before 5.14 */
        if (walk->callers_error) {
            sv_setsv(ERRSV, walk->callers_error);
        }
        else {
            SV *error = ERRSV;

            if (!SvPOK(error) || SvCUR(error))
                sv_setpvn(error, "", 0);
        }
    }
}

/* Moves the count results on top of the current stack, which PUSHSTACKi made,
   to ST(0) and up on the one before it, and goes back to that one */
static void
take_results(pTHX_ I32 ax, I32 count)
{
    dSP;
    SV **results;
    I32  first = (I32)(SP - PL_stack_base) - count + 1;
    I32  n;

    /* As when a Perl sub returns: a copy, unless it is a temporary already. The
       copy can run code, such as a tie's FETCH, which may move the stack. */
    for (n = 0; n < count; n++) {
        SV *result = PL_stack_base[first + n];

        if (!SvTEMP(result) || SvREFCNT(result) != 1 || SvMAGICAL(result)) {
            result = sv_mortalcopy(result);
            PL_stack_base[first + n] = result;
        }
    }

    /* No code runs from here until end_walk, so nothing can leak */
    results = PL_stack_base + first;
    SPAGAIN;
    POPSTACK;
    SPAGAIN;

    SP = PL_stack_base + ax - 1;
    EXTEND(SP, count);

    for (n = 0; n < count; n++)
        ST(n) = SvREFCNT_inc_simple_NN(results[n]);
}

/* Each call into Perl is on a stack of its own, so a last or next in the method,
   for a loop outside the walk, finds no loop and dies, rather than leaving this
   C code half done, which makes Perl panic. */

/* A step before the last: sets walk->start to the method's result */
static void
call_method_for_start(pTHX_ walk_t *walk, CV *method)
{
    dSP;
    I32 count;
    SV *result;

    PUSHSTACKi(PERLSI_MAGIC);
    PUSHMARK(SP);
    XPUSHs(walk->start);
    PUTBACK;

    count = call_sv((SV *)method, G_SCALAR);

    SPAGAIN;
    result = count ? POPs : &PL_sv_undef;
    PUTBACK;
    POPSTACK;

    sv_setsv(walk->start, result);
    FREETMPS;
}

/* The last step: returns the number of results */
static I32
call_last_method(pTHX_ walk_t *walk, I32 ax, CV *method, I32 gimme)
{
    dSP;
    I32 count;

    PUSHSTACKi(PERLSI_MAGIC);
    PUSHMARK(SP);
    XPUSHs(walk->start);
    PUTBACK;

    count = call_sv((SV *)method, gimme);
    if (gimme == G_VOID)
        count = 0;

    take_results(aTHX_ ax, count);

    return count;
}

/* Hands the steps from step_number on to Data::Dig: returns the number of
   results */
static I32
hand_over(pTHX_ walk_t *walk, I32 ax, I32 items, bool is_dig_m, I32 step_number, SV *start, I32 gimme)
{
    dSP;
    CV  *generic = get_cv("Data::Dig::_dig_generic", 0);
    SV **args    = PL_stack_base + ax;
    I32  count;
    I32  n;

    if (!generic || (!CvROOT(generic) && !CvXSUB(generic)))
        croak("Data::Dig::XS needs Data::Dig for this call: load Data::Dig, and call its %s", is_dig_m ? "dig_m" : "dig");

    open_scope(aTHX_ walk);

    /* A method may free what the caller passed, and Carp copies the arguments
       of every call it can see, freed or not, which can crash Perl. dig and
       dig_m in Perl hold them by unshifting onto @_. */
    SvREFCNT_inc_simple_void_NN(start);
    SAVEFREESV(start);
    for (n = step_number; n < items; n++) {
        SvREFCNT_inc_simple_void_NN(args[n]);
        SAVEFREESV(args[n]);
    }

    PUSHSTACKi(PERLSI_MAGIC);
    PUSHMARK(SP);
    EXTEND(SP, items + 3);
    PUSHs(sv_2mortal(newSVpv(is_dig_m ? "dig_m" : "dig", 0)));
    PUSHs(sv_2mortal(newSViv(step_number)));
    PUSHs(start);
    for (n = step_number; n < items; n++)
        PUSHs(args[n]);
    PUTBACK;

    count = call_sv((SV *)generic, gimme);
    if (gimme == G_VOID)
        count = 0;

    take_results(aTHX_ ax, count);

    return count;
}

/* Walks, and returns the number of results, which are in ST(0) and up */
static I32
take_walk(pTHX_ I32 ax, I32 items, bool is_dig_m)
{
    const I32 gimme       = GIMME_V;
    SV       *start       = items ? ST(0) : &PL_sv_undef;
    I32       step_number = 1;
    I32       count;
    I32       n;
    walk_t    walk;

    walk.start         = NULL;
    walk.callers_error = NULL;
    walk.has_scope     = FALSE;
    walk.has_methods   = FALSE;

    if (items < 2)
        goto unusual;

    /* Every step is checked before any is taken */
    for (n = 1; n < items; n++) {
        SV *step = ST(n);

        if (SvGMAGICAL(step) || !SvOK(step) || SvROK(step))
            goto unusual;
    }

    if (SvGMAGICAL(start))
        goto unusual;

    for (; step_number < items; step_number++) {
        SV  *step    = ST(step_number);
        bool is_last = step_number == items - 1;
        SV  *referent;
        bool is_method_call;

        /* Before 5.22 or so, SvOK is false for a glob, such as *STDOUT */
        if (!SvOK(start) && !isGV(start))
            goto stopped;

        if (!SvROK(start))
            goto unusual;

        referent = SvRV(start);

        if (is_dig_m) {
            if (SvPOK(step)) {
                STRLEN      len;
                const char *name = SvPV_const(step, len);

                is_method_call = !is_index(name, len);
            }
            else {
                /* A number that isn't an index is handed over as one */
                is_method_call = FALSE;
            }
        }
        else {
            is_method_call = cBOOL(SvOBJECT(referent));
        }

        if (is_method_call) {
            CV *method;

            if (!SvOBJECT(referent))
                goto unusual;

            /* Before the method is looked up, as it can destroy an object the
               walk is done with, and a DESTROY can do anything */
            hold_for_method(aTHX_ &walk, ax, items, step_number, start);
            start = walk.start;

            method = find_method(aTHX_ referent, step);
            if (!method)
                goto unusual;

            if (is_last) {
                count = call_last_method(aTHX_ &walk, ax, method, gimme);
                goto done;
            }

            call_method_for_start(aTHX_ &walk, method);
        }
        else {
            /* No code runs in a step into data, so the value needs no reference
               of its own until a method is called */
            if (!step_into_data(aTHX_ referent, step, is_dig_m, &start))
                goto unusual;
        }
    }

    /* The last step was into data */
    if (gimme == G_VOID) {
        count = 0;
    }
    else {
        ST(0) = walk.has_scope ? newSVsv(start) : sv_mortalcopy(start);
        count = 1;
    }
    goto done;

  stopped:
    if (gimme == G_SCALAR) {
        ST(0) = walk.has_scope ? newSV(0) : &PL_sv_undef;
        count = 1;
    }
    else {
        count = 0;
    }
    goto done;

  unusual:
    count = hand_over(aTHX_ &walk, ax, items, is_dig_m, step_number, start, gimme);

  done:
    end_walk(aTHX_ &walk, ax, count);

    return count;
}

MODULE = Data::Dig::XS  PACKAGE = Data::Dig::XS

PROTOTYPES: DISABLE

void
dig(...)
  ALIAS:
    dig_m = 1
  PREINIT:
    I32 count;
  PPCODE:
    /* PPCODE takes the arguments off the stack: put them back, so that nothing
       that runs can overwrite them */
    SP += items;
    PUTBACK;
    count = take_walk(aTHX_ ax, items, cBOOL(ix));
    XSRETURN(count);
