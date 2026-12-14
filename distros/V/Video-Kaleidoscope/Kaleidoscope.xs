#define PERL_NO_GET_CONTEXT
/* Where perl was built to keep a heap for each interpreter, XSUB.h turns a
 * number of ordinary names into calls that need an interpreter in hand.
 * The engine's memory is never perl's, so the plain ones are the right
 * ones. */
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <signal.h>
#include <time.h>

#include "kaleid/kaleid.h"
#include "kaleid/frames.h"
#include "kaleid/random.h"
#include "kaleid/fixed.h"
#include "kaleid/fold.h"
#include "kaleid/colour.h"
#include "kaleid/shape.h"
#include "kaleid/scene.h"
#include "kaleid/kaleidoscope.h"
#include "kaleid/space.h"
#include "kaleid/room.h"
#include "kaleid/solid.h"
#include "kaleid/light.h"
#include "kaleid/scene3.h"
#include "kaleid/threads.h"
#include "kaleid/zoom.h"
#include "imgpix_abi.h"

#include <errno.h>
#include <stdint.h>
#include <string.h>

/* ---- hooks for tests ------------------------------------------------------ */

/* An allocator a test can make fail on the Nth asking, that counts what is
 * still held, how many bytes were asked for, and the most held at once.
 * New memory is handed out full of a pattern the test names. */
static IV hook_fail_after = -1;
static IV hook_calls = 0;
static IV hook_live = 0;
static UV hook_bytes = 0;
static int hook_pattern = 0xA5;

static void *hooked_take(size_t size)
{
    void *p;

    hook_calls++;
    if (hook_fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (hook_fail_after > 0)
        hook_fail_after--;
    p = malloc(size);
    if (p) { /* # uncoverable branch false */
        memset(p, hook_pattern, size);
        hook_live++;
        hook_bytes += (UV)size;
    }
    return p;
}

static void hooked_give(void *held)
{
    hook_live--;
    free(held);
}

static const kaleid_allocator hooked_allocator = { hooked_take, hooked_give };

/* Every answer the engine has, in the order of its numbers. */
static const struct { int code; const char *name; } error_names[] = {
    { KALEID_OK, "KALEID_OK" },
    { KALEID_E_ARGUMENT, "KALEID_E_ARGUMENT" },
    { KALEID_E_MEMORY, "KALEID_E_MEMORY" },
    { KALEID_E_FOLD, "KALEID_E_FOLD" },
    { KALEID_E_FRAMES, "KALEID_E_FRAMES" }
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
 * number is turned into a C number at once, and a byte string is either the
 * caller's own scalar, already plain bytes, or a private copy that no Perl
 * code can reach.
 *
 * In the SECOND half pointers are taken, by bytes_at alone, which looks at
 * a scalar and runs nothing. From the first pointer to the engine's return
 * no Perl code runs. If the first half left a caller's scalar no longer
 * plain bytes, bytes_at says so and the call croaks.
 *
 * settled, text_of and bytes_of are the first half. bytes_at is the second. */

/* A private copy with the mark of -T taken off it. Before perl 5.18 a
 * marked scalar does not say in its flags what it holds, and bytes_at would
 * take it for one that had been changed. The copy is this call's own and is
 * read for nothing but its bytes or its number. The caller's own scalar
 * keeps its mark. */
static SV *unmarked(pTHX_ SV *copy)
{
    if (SvMAGICAL(copy))
        sv_unmagic(copy, PERL_MAGIC_taint);
    return copy;
}

/* A scalar whose value is fetched when it is read (a tied one, a capture
 * variable, a substr, an element of a tied array) is fetched once, here,
 * into a plain copy, and every later read is of the copy. From perl 5.18 a
 * scalar whose only magic is the mark of -T is read where it stands: its
 * flags are true, and copying it would double every frame of a program run
 * under -T. Before 5.18 it is copied as the rest are. */
static SV *settled(pTHX_ SV *sv)
{
    sv = sv_2mortal(SvREFCNT_inc_simple_NN(sv));
    if (!SvGMAGICAL(sv))
        return sv;
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 18)
    {
        MAGIC *mg = SvMAGIC(sv);

        if (mg && mg->mg_type == PERL_MAGIC_taint && !mg->mg_moremagic) {
            SvGETMAGIC(sv);
            return sv;
        }
    }
#endif
    return unmarked(aTHX_ sv_mortalcopy(sv));
}

/* The same, and an object that turns itself into a string does that once,
 * here, as well. A reference that does not is refused. */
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

/* An argument read as bytes: the caller's own scalar when it already is
 * plain bytes, and otherwise a private copy made so. Making it so croaks
 * for a character above 255. */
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

/* ---- numbers -------------------------------------------------------------- */

/* A whole number spelt as text: an optional sign and digits, then at most a
 * point with nothing but zeros behind it. Text is judged by what it says
 * and never by the floating point number nearest to it. */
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
 * refused, never rounded, and a word, undef or a reference is not taken
 * for 0. The answer is 64 bits wide whatever an integer is on this perl,
 * and is held to 2**53 either way, so the same value is a number, or is
 * not one, on every perl alike. */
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
        if (SvIsUV(sv) && (uint64_t)SvUVX(sv) > (uint64_t)most)
            return 0;
        *out = SvIsUV(sv) ? (int64_t)SvUVX(sv) : (int64_t)SvIVX(sv);
        return *out >= -most && *out <= most;
    }
    nv = SvNV(sv);
    if (!(nv >= -9007199254740992.0 && nv <= 9007199254740992.0))
        return 0;
    *out = (int64_t)nv;
    return (NV)*out == nv;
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

/* ---- names and values ----------------------------------------------------- */

/* A door that takes names and values says which names it knows, and which
 * of them are read as bytes. */
typedef struct {
    const char *name;
    int bytes;
} named;

/* The first half of such a door: its values sorted into slots in the order
 * of its table. A name given twice is taken as a hash would take it, the
 * last one standing, and a value of undef is a name not given. */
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
        STRLEN spelt_len;
        /* Reading the value may have run code that changed the name, or
         * freed it: where its bytes are is asked only now. */
        const char *spelt = (const char *)bytes_at(aTHX_ name, &spelt_len);

        for (j = 0; j < count && !(strlen(known[j].name) == spelt_len && memEQ(known[j].name, spelt, spelt_len)); j++)
            ;
        if (j == count)
            croak("%s: no argument is called %s", door, spelt);
        if (!SvOK(value))
            slots[j] = NULL;
        else
            slots[j] = known[j].bytes ? bytes_of(aTHX_ value) : value;
    }
}

/* ---- paths ---------------------------------------------------------------- */

/* A path for the system out of an argument that is already plain bytes: the
 * bytes themselves, which perl keeps ended with a zero byte, and NULL where
 * one of them is a zero byte. */
static const char *path_at(pTHX_ SV *sv)
{
    STRLEN len;
    const uint8_t *bytes = bytes_at(aTHX_ sv, &len);

    return strlen((const char *)bytes) == len ? (const char *)bytes : NULL;
}

/* ---- bytes handed to a function a person calls ----------------------------- */

/* As bytes_of, and what is wrong is said in the function's own words: a
 * reference, and a string that perl holds as characters of which one is
 * above 255. */
static SV *bytes_for(pTHX_ const char *door, const char *what, SV *sv)
{
    sv = settled(aTHX_ sv);
    if (SvROK(sv) && !SvAMAGIC(sv))
        croak("%s: %s is bytes, and a reference was given", door, what);
    sv = text_of(aTHX_ sv);
    if (!SvOK(sv))
        croak("%s: %s is bytes, and undef was given", door, what);
    if (SvPOK(sv) && !SvUTF8(sv))
        return sv;
    sv = unmarked(aTHX_ sv_mortalcopy(sv));
    /* A number is made a string in the copy, and marked as one: reading
     * its string alone does not mark it on a newer perl. */
    if (!SvPOK(sv))
        (void)SvPV_force_nolen(sv);
    if (!sv_utf8_downgrade(sv, TRUE))
        croak("%s: %s is bytes, and this has a character above 255 in it", door, what);
    return sv;
}

/* A seed: bytes of any kind and any number, none included. A number is
 * the digits it prints as. */
static SV *seed_for(pTHX_ const char *door, SV *sv)
{
    sv = settled(aTHX_ sv);
    if (SvROK(sv) && !SvAMAGIC(sv))
        croak("%s: a seed is bytes, and a reference was given", door);
    /* A seed of undef is a seed not given, which is said before this. */
    sv = text_of(aTHX_ sv);
    if (SvPOK(sv) && !SvUTF8(sv))
        return sv;
    sv = unmarked(aTHX_ sv_mortalcopy(sv));
    if (!SvPOK(sv))
        (void)SvPV_force_nolen(sv);
    if (!sv_utf8_downgrade(sv, TRUE))
        croak("%s: a seed is bytes, and this has a character above 255 in it. Encode it first", door);
    return sv;
}

/* A path: bytes with no zero byte among them, and at least one. */
static const char *path_for(pTHX_ const char *door, SV *sv)
{
    const char *path = path_at(aTHX_ sv);

    if (!path || !path[0])
        croak("%s: a path is at least one byte, and none of them a zero byte", door);
    return path;
}

/* ---- a kaleidoscope as a caller holds one ----------------------------------- */

/* An object whose scalar has one of these hung on it, found by the address
 * of its table, so that a scalar blessed by hand is told from one of ours
 * before anything of it is followed. When the scalar goes, the
 * kaleidoscope goes with it. */
typedef struct {
    kaleid *k;
    HV *recipe;                 /* the keys that say how it was made, or NULL */
    AV *seeds;                  /* the seeds it was given, as bytes, or NULL */
} handle;

static int handle_freed(pTHX_ SV *sv, MAGIC *mg)
{
    handle *h = (handle *)mg->mg_ptr;

    PERL_UNUSED_ARG(sv);
    kaleid_free(h->k);
    SvREFCNT_dec((SV *)h->recipe);
    SvREFCNT_dec((SV *)h->seeds);
    Safefree(h);
    mg->mg_ptr = NULL;
    return 0;
}

static MGVTBL handle_table = { NULL, NULL, NULL, NULL, handle_freed, NULL, NULL, NULL };

static SV *handle_made(pTHX_ kaleid *k)
{
    SV *held = newSV(0), *object;
    handle *h;

    Newxz(h, 1, handle);
    h->k = k;
    sv_magicext(held, NULL, PERL_MAGIC_ext, &handle_table, (const char *)h, 0);
    object = sv_2mortal(newRV_noinc(held));
    sv_bless(object, gv_stashpv("Video::Kaleidoscope", GV_ADD));
    return object;
}

static handle *handle_whole(pTHX_ const char *door, SV *object)
{
    MAGIC *mg;

    SvGETMAGIC(object);
    if (SvROK(object))
        for (mg = SvMAGICAL(SvRV(object)) ? SvMAGIC(SvRV(object)) : NULL; mg; mg = mg->mg_moremagic)
            if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &handle_table && mg->mg_ptr)
                return (handle *)mg->mg_ptr;
    croak("%s is called on what kaleidoscope gives", door);
    return NULL;
}

static kaleid *handle_of(pTHX_ const char *door, SV *object)
{
    return handle_whole(aTHX_ door, object)->k;
}

/* The words for an answer of the engine's that is no mistake of the
 * caller's in a named argument. */
static void refused(pTHX_ const char *door, int code)
{
    if (code == KALEID_E_FOLD)
        croak("%s: these mirrors cannot be drawn at this size. Give another size", door);
    croak("%s: %s", door, kaleid_error_message(code));
}

/* The words for a video that could not be written or read back, which
 * the program prints and a method croaks with. */
static SV *refusal_of(pTHX_ const char *door, kaleid *k, int code, const char *where, int why)
{
    int answer = kaleid_frames_answer(k);

    if (code != KALEID_E_FRAMES)
        return sv_2mortal(Perl_newSVpvf(aTHX_ "%s: %s", door, kaleid_error_message(code)));
    if (answer == VIDFRM_ABI_E_WRITE)
        return sv_2mortal(Perl_newSVpvf(aTHX_ "%s: %s could not be written: %s", door, where, Strerror(why)));
    if (answer == VIDFRM_ABI_E_FILE)
        return sv_2mortal(Perl_newSVpvf(aTHX_ "%s: %s could not be read: %s", door, where, Strerror(why)));
    if (answer == VIDFRM_ABI_E_VIDEO)
        return sv_2mortal(Perl_newSVpvf(aTHX_ "%s: %s is not a video of a kind read here", door, where));
    return sv_2mortal(Perl_newSVpvf(aTHX_ "%s: Video::Frames refused: %s", door, (kaleid_frames()->error_message)(answer)));
}

/* ---- what a video says of itself ---------------------------------------------- *
 *
 * A kaleidoscope keeps, from when it is made, the keys that say how: its
 * recipe. write is given a hash of metadata, and may be asked for the
 * recipe and for chapters. The three are made one hash here, and
 * Video::Frames turns that hash into the items its table takes, by its
 * own rules and in its own words. */

/* Whether bytes are text: UTF-8 that is well formed by the table of the
 * Unicode Standard, with no zero byte in it. */
static int text_held(const uint8_t *at, STRLEN len)
{
    STRLEN i = 0;

    while (i < len) {
        uint8_t first = at[i], low = 0x80, high = 0xBF;
        STRLEN more, k;

        if (first == 0)
            return 0;
        if (first < 0x80) {
            i++;
            continue;
        }
        if (first >= 0xC2 && first <= 0xDF) {
            more = 1;
        } else if (first >= 0xE0 && first <= 0xEF) {
            more = 2;
            low  = first == 0xE0 ? 0xA0 : 0x80;
            high = first == 0xED ? 0x9F : 0xBF;
        } else if (first >= 0xF0 && first <= 0xF4) {
            more = 3;
            low  = first == 0xF0 ? 0x90 : 0x80;
            high = first == 0xF4 ? 0x8F : 0xBF;
        } else {
            return 0;
        }
        if (len - i <= more)
            return 0;
        if (at[i + 1] < low || at[i + 1] > high)
            return 0;
        for (k = 2; k <= more; k++)
            if (at[i + k] < 0x80 || at[i + k] > 0xBF)
                return 0;
        i += more + 1;
    }
    return 1;
}

/* One key of a recipe. The value becomes the recipe's own. */
static void recipe_said(pTHX_ HV *recipe, const char *name, uint32_t which, const char *part, SV *value)
{
    SV *key = sv_2mortal(newSVpvs("kaleidoscope."));

    sv_catpv(key, name);
    if (which)
        sv_catpvf(key, ".%lu", (unsigned long)which);
    if (part)
        sv_catpvf(key, ".%s", part);
    (void)hv_store_ent(recipe, key, value, 0);
}

/* A value as the text it prints as, in a scalar of the recipe's own. */
static SV *recipe_text(pTHX_ SV *given)
{
    SV *copy = newSVsv(text_of(aTHX_ given));

    (void)SvPV_force_nolen(copy);
    return copy;
}

/* A seed as a key holds it: text where it is text, and its bytes under
 * type 0 where it is not. */
static SV *recipe_seed(pTHX_ SV *seed)
{
    STRLEN len;
    const char *at = SvPV(seed, len);
    SV *bytes = newSVpvn(at, len);
    HV *typed;

    if (text_held((const uint8_t *)at, len)) {
        SvUTF8_on(bytes);
        return bytes;
    }
    typed = newHV();
    (void)hv_stores(typed, "type", newSVuv(0));
    (void)hv_stores(typed, "value", bytes);
    return newRV_noinc((SV *)typed);
}

/* The recipe of a kaleidoscope that has just been made, kept with it: a
 * key for each argument it was given, but for threads, which changes no
 * byte. slot is the arguments in the order kaleidoscope knows them, and
 * seed the seeds that were given, as bytes. */
static void recipe_kept(pTHX_ SV *object, SV **slot, SV **seed, uint32_t seeds, const kaleid_colours *colours, const kaleid_how *how)
{
    static const struct { int slot; const char *name; int truth; } told[] = {
        { 2, "size", 0 }, { 4, "seconds", 0 }, { 5, "quality", 0 }, { 7, "blend", 0 }, { 8, "width", 0 }, { 9, "height", 0 },
        { 10, "mirrors", 0 }, { 11, "solid", 1 }, { 12, "depth", 0 }, { 14, "tube", 1 }, { 15, "length", 0 }, { 16, "shapes", 0 },
        { 17, "solids", 0 }, { 18, "motion", 0 }, { 19, "eye", 0 }, { 20, "lens", 0 }, { 21, "zoom", 1 }, { 22, "ratio", 0 },
        { 23, "realms", 0 }
    };
    handle *h = handle_whole(aTHX_ "kaleidoscope", object);
    HV *recipe = newHV();
    AV *kept = newAV();
    SV *said = newSVpvs("");
    uint32_t i;
    size_t n;

    h->recipe = recipe;
    h->seeds  = kept;
    recipe_said(aTHX_ recipe, "version", 0, NULL, newSVpv(XS_VERSION, 0));
    for (i = 0; i < colours->count; i++)
        sv_catpvf(said, "%s%02x%02x%02x", i ? " " : "", colours->rgb[i][0], colours->rgb[i][1], colours->rgb[i][2]);
    recipe_said(aTHX_ recipe, "colours", 0, NULL, said);
    for (n = 0; n < sizeof told / sizeof told[0]; n++) {
        SV *value = slot[told[n].slot];

        /* Mirrors as numbers are the door of the tests, and are no
         * argument a person gives. */
        if (!value || (SvROK(value) && !SvAMAGIC(value)))
            continue;
        if (!told[n].truth)
            recipe_said(aTHX_ recipe, told[n].name, 0, NULL, recipe_text(aTHX_ value));
        else if (SvTRUE(value))
            recipe_said(aTHX_ recipe, told[n].name, 0, NULL, newSVpvs("1"));
    }
    if (slot[3] && SvROK(slot[3]) && !SvAMAGIC(slot[3])) {
        /* A rate of two numbers, with a stroke between. */
        SV *rate = newSVuv(how->rate_upper);

        sv_catpvf(rate, "/%lu", (unsigned long)how->rate_lower);
        recipe_said(aTHX_ recipe, "rate", 0, NULL, rate);
    } else if (slot[3])
        recipe_said(aTHX_ recipe, "rate", 0, NULL, recipe_text(aTHX_ slot[3]));
    for (i = 0; i < seeds; i++)
        av_push(kept, newSVsv(seed[i]));
    if (slot[1]) {
        recipe_said(aTHX_ recipe, "seed", 0, NULL, recipe_seed(aTHX_ seed[0]));
        return;
    }
    recipe_said(aTHX_ recipe, "seeds", 0, NULL, newSVuv(seeds));
    for (i = 0; i < seeds; i++) {
        SV *entry = settled(aTHX_ *av_fetch((AV *)SvRV(slot[6]), (SSize_t)i, 0));

        recipe_said(aTHX_ recipe, "seed", i + 1, NULL, recipe_seed(aTHX_ seed[i]));
        if (SvROK(entry) && !SvAMAGIC(entry) && SvTYPE(SvRV(entry)) == SVt_PVAV) {
            recipe_said(aTHX_ recipe, "seed", i + 1, "seconds", recipe_text(aTHX_ *av_fetch((AV *)SvRV(entry), 1, 0)));
        } else if (SvROK(entry) && !SvAMAGIC(entry) && SvTYPE(SvRV(entry)) == SVt_PVHV) {
            HV *own = (HV *)SvRV(entry);
            HE *each;

            /* What a seed says for itself. Whether it is solid, or seen
             * down a tube, is said either way: no is not the same as
             * nothing said, where the whole kaleidoscope says yes. */
            hv_iterinit(own);
            while ((each = hv_iternext(own)) != NULL) {
                const char *name = SvPV_nolen(hv_iterkeysv(each));
                SV *value = settled(aTHX_ hv_iterval(own, each));

                if (strEQ(name, "seed") || !SvOK(value))
                    continue;
                if (strEQ(name, "solid") || strEQ(name, "tube"))
                    recipe_said(aTHX_ recipe, "seed", i + 1, name, newSVpv(SvTRUE(value) ? "1" : "0", 1));
                else
                    recipe_said(aTHX_ recipe, "seed", i + 1, name, recipe_text(aTHX_ value));
            }
        }
    }
}

/* The hash that Video::Frames is given: what the caller gave as meta, with
 * the recipe among its keys where that was asked for, and a chapter for
 * each seed or realm where those were. NULL where nothing was asked. */
static SV *said_of(pTHX_ handle *h, SV *meta, SV *recipe, SV *chapters)
{
    int with_recipe = recipe && SvTRUE(recipe), listed = chapters && SvROK(chapters) && !SvAMAGIC(chapters);
    int with_chapters = chapters && (listed || SvTRUE(chapters));
    HV *given = NULL, *said;
    SV *whole, **had;
    HE *each;

    if (!meta && !with_recipe && !with_chapters)
        return NULL;
    if (meta && !(SvROK(meta) && SvTYPE(SvRV(meta)) == SVt_PVHV))
        croak("write: meta is a hash");
    if (!with_recipe && !with_chapters)
        return meta;
    if (listed && SvTYPE(SvRV(chapters)) != SVt_PVAV)
        croak("write: chapters are a true value or a list of titles");
    said  = newHV();
    whole = sv_2mortal(newRV_noinc((SV *)said));
    if (meta) {
        given = (HV *)SvRV(meta);
        hv_iterinit(given);
        while ((each = hv_iternext(given)) != NULL)
            (void)hv_store_ent(said, hv_iterkeysv(each), newSVsv(hv_iterval(given, each)), 0);
    }
    had = hv_fetchs(said, "keys", 0);
    /* Keys that are no hash are left for Video::Frames to refuse. */
    if (with_recipe && !(had && SvOK(*had) && !(SvROK(*had) && SvTYPE(SvRV(*had)) == SVt_PVHV))) {
        HV *keys = newHV(), *own = had && SvOK(*had) ? (HV *)SvRV(*had) : NULL;
        SV *held = newRV_noinc((SV *)keys);

        if (own) {
            hv_iterinit(own);
            while ((each = hv_iternext(own)) != NULL) {
                STRLEN len;
                const char *name = SvPV(hv_iterkeysv(each), len);

                if (len >= 13 && memEQ(name, "kaleidoscope.", 13)) {
                    SvREFCNT_dec(held);
                    croak("write: a key named %s is the recipe's", name);
                }
                (void)hv_store_ent(keys, hv_iterkeysv(each), newSVsv(hv_iterval(own, each)), 0);
            }
        }
        hv_iterinit(h->recipe);
        while ((each = hv_iternext(h->recipe)) != NULL)
            (void)hv_store_ent(keys, hv_iterkeysv(each), newSVsv(hv_iterval(h->recipe, each)), 0);
        (void)hv_stores(said, "keys", held);
    }
    if (with_chapters) {
        uint32_t parts = kaleid_parts_of(h->k), seeds = (uint32_t)(av_len(h->seeds) + 1), i;
        AV *list = newAV();

        (void)hv_stores(said, "chapters", newRV_noinc((SV *)list));
        had = meta ? hv_fetchs(given, "chapters", 0) : NULL;
        if (had && SvOK(settled(aTHX_ *had)))
            croak("write: chapters are given in meta or made here, and both were asked for");
        if (listed && (uint32_t)(av_len((AV *)SvRV(chapters)) + 1) != parts)
            croak("write: %lu titles were given for %lu chapters", (unsigned long)(av_len((AV *)SvRV(chapters)) + 1), (unsigned long)parts);
        for (i = 0; i < parts; i++) {
            HV *chapter = newHV();
            uint32_t frames = 0, begins = 0;
            SV *title;

            av_push(list, newRV_noinc((SV *)chapter));
            kaleid_part_of(h->k, i, 0, NULL, NULL, &frames, &begins);
            if (listed) {
                SV **given_title = av_fetch((AV *)SvRV(chapters), (SSize_t)i, 0);

                title = newSVsv(given_title ? *given_title : &PL_sv_undef);
            } else {
                /* The seed where it is a title: text of 1 to 255 bytes.
                 * The realms made from one seed have no seed each. */
                SV *seed = seeds == parts ? *av_fetch(h->seeds, (SSize_t)i, 0) : NULL;
                STRLEN len = seed ? SvCUR(seed) : 0;

                if (seed && len >= 1 && len <= 255 && text_held((const uint8_t *)SvPVX_const(seed), len)) {
                    title = newSVpvn(SvPVX_const(seed), len);
                    SvUTF8_on(title);
                } else {
                    title = newSVpv(seed ? "Seed" : "Realm", 0);
                    sv_catpvf(title, " %lu", (unsigned long)(i + 1));
                }
            }
            (void)hv_stores(chapter, "title", title);
            (void)hv_stores(chapter, "frame", newSVuv(begins));
        }
    }
    return whole;
}

/* The items of a hash, from Video::Frames: where they are and how many.
 * They are good for as long as this call's temporaries are. It runs
 * Perl, so whoever calls it works out where its stack is again. door is
 * the name its refusals begin with. Where catching is said, a refusal is
 * left in $@ and the answer is NULL. */
static const vidfrm_abi_item *items_of(pTHX_ const char *door, SV *said, kaleid *k, size_t *count, int catching)
{
    const kaleid_how *how = kaleid_how_of(k);
    SV *list = NULL, **first;
    STRLEN len = 0;
    const char *at;
    int got, died;
    dSP;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 5);
    mPUSHp(door, strlen(door));
    PUSHs(said);
    mPUSHu(kaleid_frames_of(k));
    mPUSHu(how->rate_upper);
    mPUSHu(how->rate_lower);
    PUTBACK;
    got = call_pv("Video::Frames::_abi_items", catching ? G_SCALAR | G_EVAL : G_SCALAR);
    SPAGAIN;
    /* One thing comes back, which is undef where it died. */
    list = SvREFCNT_inc(POPs);
    PUTBACK;
    PERL_UNUSED_VAR(got);
    died = catching && SvTRUE(ERRSV);
    FREETMPS;
    LEAVE;
    sv_2mortal(list);
    if (died)
        return NULL;
    first = list && SvROK(list) && SvTYPE(SvRV(list)) == SVt_PVAV ? av_fetch((AV *)SvRV(list), 0, 0) : NULL;
    if (!first || !SvPOK(*first))
        croak("%s: Video::Frames gave no list of what the video says", door);
    at     = SvPV(*first, len);
    *count = len / sizeof(vidfrm_abi_item);
    return (const vidfrm_abi_item *)(const void *)at;
}

/* The table of Image::Pixels, which writes a still picture. It is asked
 * for when the first picture is written, and each time one is until it
 * is had, so that a kaleidoscope is made, drawn and written as a video
 * where Image::Pixels is not. */
static const imgpix_abi *pictures_table = NULL;

static const imgpix_abi *pictures(pTHX_ const char *door)
{
    SV *at;

    if (pictures_table)
        return pictures_table;
    /* What is asked for is the first version of its table, as far as the
     * last member of that version, and not whatever the header here has
     * grown to: a picture is written with nothing later, so an Image::Pixels
     * older than the header this was built with still serves. */
    at = eval_pv(Perl_form(aTHX_ "require Image::Pixels; Image::Pixels::_abi_ptr(%lu, %lu)", 1UL,
                           (unsigned long)(offsetof(imgpix_abi, free_bytes) + sizeof(((imgpix_abi *)0)->free_bytes))), FALSE);
    if (SvTRUE(ERRSV) || !SvOK(at) || !SvUV(at))
        croak("%s: a picture is written by Image::Pixels, which could not be had: %" SVf, door, SVfARG(ERRSV));
    pictures_table = INT2PTR(const imgpix_abi *, SvUV(at));
    return pictures_table;
}

/* Whether a path ends as the file of a picture does. */
static int picture_ending(const char *path)
{
    static const char *const endings[6] = { ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".webp" };
    size_t len = strlen(path), n, at;

    for (n = 0; n < 6; n++) {
        size_t ending = strlen(endings[n]);

        /* In letters of either size. */
        for (at = 0; at < ending && len > ending && toLOWER(path[len - ending + at]) == endings[n][at]; at++)
            ;
        if (at == ending)
            return 1;
    }
    return 0;
}

/* What one seed chose, put into a hash: its mirrors, and what is said of
 * each kind of them, how they are turned and how many shapes lie between.
 * Of a solid seed: that it is one, its room and how many solids are in it. */
static void part_said(pTHX_ HV *made, kaleid *mine, uint32_t which, const kaleid_scene *scene, const kaleid_arrangement *a)
{
    const kaleid_scene3 *space = NULL;
    const kaleid_room *room = NULL;
    const char *kind;
    uint32_t length = 0, motion = 0, still = 0, lens = 0;

    /* How many times it goes through its motions in the loop, and for a
     * seed with an eye whether that stays and how long its lens is. */
    (void)kaleid_part_moves(mine, which, &motion, &still, &lens);
    (void)hv_stores(made, "motion", newSVuv(motion));
    if (lens) {
        (void)hv_stores(made, "eye", newSVpvn(still ? "still" : "round", 5));
        (void)hv_stores(made, "lens", newSVuv(lens));
    }
    /* A seed seen down a tube says so, how long the tube is, and then
     * what its flat mirrors are and how many shapes it has. A realm of a
     * zoom says its mirrors and its shapes. */
    if (kaleid_part_tube(mine, which, &scene, NULL, &length) || kaleid_part_realm(mine, which, &scene)) {
        if (length) {
            (void)hv_stores(made, "tube", newSVuv(1));
            (void)hv_stores(made, "length", newSVuv(length));
        }
        kind = kaleid_kind_name(scene->choice.kind);
        (void)hv_stores(made, "mirrors", newSVpvn(kind, strlen(kind)));
        (void)hv_stores(made, "shapes", newSVuv(scene->shapes));
        if (scene->choice.kind == KALEID_ROSETTE) {
            AV *angle = newAV();

            av_push(angle, newSVuv(180));
            av_push(angle, newSVuv(scene->choice.copies));
            (void)hv_stores(made, "angle", newRV_noinc((SV *)angle));
            (void)hv_stores(made, "copies", newSVuv(2 * scene->choice.copies));
        }
        return;
    }
    if (kaleid_part_solid(mine, which, &space, &room)) {
        kind = kaleid_room_name(room->kind);
        (void)hv_stores(made, "mirrors", newSVpvn(kind, strlen(kind)));
        (void)hv_stores(made, "solid", newSVuv(1));
        (void)hv_stores(made, "solids", newSVuv(space->solids));
        if (room->copies) {
            /* Two mirrors at 180 / n degrees, and 2n copies of the cell,
             * or 4n on a floor. */
            AV *angle = newAV();

            av_push(angle, newSVuv(180));
            av_push(angle, newSVuv(room->copies));
            (void)hv_stores(made, "angle", newRV_noinc((SV *)angle));
            (void)hv_stores(made, "copies", newSVuv(room->turns));
        }
        return;
    }
    kind = kaleid_kind_name(scene->choice.kind);

    (void)hv_stores(made, "mirrors", newSVpvn(kind, strlen(kind)));
    if (scene->choice.kind == KALEID_ROSETTE) {
        /* Two mirrors at 180 / n degrees, and 2n copies of the cell. */
        AV *angle = newAV();

        av_push(angle, newSVuv(180));
        av_push(angle, newSVuv(scene->choice.copies));
        (void)hv_stores(made, "angle", newRV_noinc((SV *)angle));
        (void)hv_stores(made, "copies", newSVuv(2 * scene->choice.copies));
    } else {
        /* The cell's size in pixels, along its first wall and across it,
         * before it is turned. */
        AV *cell = newAV();

        av_push(cell, newSVuv(a->wide / KALEID_UNITS));
        av_push(cell, newSVuv(a->high / KALEID_UNITS));
        (void)hv_stores(made, "cell", newRV_noinc((SV *)cell));
        (void)hv_stores(made, "corner", newSVuv(a->placed));
    }
    (void)hv_stores(made, "turn", newSVuv(a->turn));
    (void)hv_stores(made, "shapes", newSVuv(scene->shapes));
}

/* Everything a kaleidoscope says of itself, as a hash. Of a chain it says
 * what its first seed chose, as of a kaleidoscope of one seed, and then
 * each seed's own in turn. */
static HV *about_made(pTHX_ kaleid *mine)
{
    const kaleid_how *how = kaleid_how_of(mine);
    const kaleid_scene *scene = NULL;
    const kaleid_arrangement *a = NULL;
    HV *made = newHV();
    AV *rate = newAV();
    uint32_t parts = kaleid_parts_of(mine), i, frames, begins;

    kaleid_part_of(mine, 0, 0, &scene, &a, NULL, NULL);
    av_push(rate, newSVuv(how->rate_upper));
    av_push(rate, newSVuv(how->rate_lower));
    (void)hv_stores(made, "look", newSVuv(kaleid_part_solid(mine, 0, NULL, NULL) ? kaleid_solid_look() : KALEID_LOOK));
    part_said(aTHX_ made, mine, 0, scene, a);
    (void)hv_stores(made, "colours", newSVuv(kaleid_colours_of(mine)->count));
    /* How many mirrors deep a solid seed is seen, where there is one. */
    for (i = 0; i < parts; i++)
        if (kaleid_part_solid(mine, i, NULL, NULL) || kaleid_part_tube(mine, i, NULL, NULL, NULL)) {
            (void)hv_stores(made, "depth", newSVuv(how->depth));
            break;
        }
    (void)hv_stores(made, "size", newSVuv(how->side));
    (void)hv_stores(made, "width", newSVuv(how->wide));
    (void)hv_stores(made, "height", newSVuv(how->tall));
    (void)hv_stores(made, "rate", newRV_noinc((SV *)rate));
    (void)hv_stores(made, "seconds", newSVuv(kaleid_seconds_of(mine)));
    (void)hv_stores(made, "quality", newSVuv(how->quality));
    (void)hv_stores(made, "threads", newSVuv(how->threads));
    if (how->zoom) {
        (void)hv_stores(made, "zoom", newSVuv(1));
        (void)hv_stores(made, "ratio", newSVuv(how->zoom));
        (void)hv_stores(made, "realms", newSVuv(parts));
    }
    (void)hv_stores(made, "frames", newSVuv(kaleid_frames_of(mine)));
    if (parts > 1) {
        AV *list = newAV();

        for (i = 0; i < parts; i++) {
            HV *one = newHV();

            kaleid_part_of(mine, i, 0, &scene, &a, &frames, &begins);
            part_said(aTHX_ one, mine, i, scene, a);
            (void)hv_stores(one, "frames", newSVuv(frames));
            (void)hv_stores(one, "begins", newSVuv(begins));
            av_push(list, newRV_noinc((SV *)one));
        }
        /* A zoom has realms, which it has said, and nothing is blended. */
        if (!how->zoom) {
            (void)hv_stores(made, "seeds", newSVuv(parts));
            (void)hv_stores(made, "blend", newSVuv(kaleid_blend_seconds_of(mine)));
        }
        (void)hv_stores(made, "parts", newRV_noinc((SV *)list));
    }
    return made;
}

/* Mirrors by name. For a flat kaleidoscope: rosette, rosette and an n
 * from 2 to 12, rectangle, 45-45-90, 60-60-60 or 30-60-90. For a solid
 * one: the name of a room. named is the kind and one more. */
static void mirrors_named(pTHX_ const char *door, SV *sv, int solid, uint32_t *named, uint32_t *copies)
{
    const char *name = "";
    int kind;

    *named  = 0;
    *copies = 0;
    /* A reference is no name at all, and so no name of the list. */
    sv = settled(aTHX_ sv);
    if (!SvROK(sv) || SvAMAGIC(sv))
        name = SvPV_nolen(bytes_of(aTHX_ sv));
    if (solid) {
        const char *rest;
        int n = 0;

        for (kind = 0; kind < KALEID_ROOMS; kind++)
            if (strEQ(name, kaleid_room_name(kind))) {
                *named = (uint32_t)kind + 1;
                return;
            }
        /* A rosette and its n, one digit or two from 2 to 12, with floor
         * after it or without. */
        if (strnEQ(name, "rosette ", 8) && isDIGIT(name[8]) && name[8] != '0') {
            for (rest = name + 8; isDIGIT(*rest) && n < 100; rest++)
                n = 10 * n + (*rest - '0');
            if (n >= 2 && n <= 12 && (!*rest || strEQ(rest, " floor"))) {
                *named  = (uint32_t)(*rest ? KALEID_ROOM_ROSETTE_FLOOR : KALEID_ROOM_ROSETTE) + 1;
                *copies = (uint32_t)n;
                return;
            }
        }
        croak("%s: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it", door);
    }
    for (kind = 0; kind < KALEID_KINDS; kind++)
        if (strEQ(name, kaleid_kind_name(kind))) {
            *named = (uint32_t)kind + 1;
            return;
        }
    /* A rosette and its n: one digit or two, from 2 to 12. */
    if (strnEQ(name, "rosette ", 8) && isDIGIT(name[8]) && name[8] != '0' && (!name[9] || (isDIGIT(name[9]) && !name[10]))) {
        int n = name[9] ? 10 * (name[8] - '0') + (name[9] - '0') : name[8] - '0';

        if (n >= 2 && n <= 12) {
            *named  = KALEID_ROSETTE + 1;
            *copies = (uint32_t)n;
            return;
        }
    }
    croak("%s: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90", door);
}

/* What a caller may say in a seed's place: its name, the least and the
 * most it may be, and which kinds of seed it is of. */
typedef struct {
    const char *name;
    uint32_t least, most;
    int flat, tube, solid;
    const char *of;
} setting;

#define SETTINGS 6
static const setting settings[SETTINGS] = {
    { "length", KALEID_TUBE_LEAST, KALEID_TUBE_MOST, 0, 1, 0, "a seed seen down a tube" },
    { "shapes", KALEID_SHAPES_SAID_LEAST, KALEID_SHAPES_HELD, 1, 1, 0, "a flat seed or one seen down a tube" },
    { "solids", 1, KALEID_BODIES_HELD, 0, 0, 1, "a solid seed" },
    { "motion", 0, KALEID_MOTION_MOST, 1, 1, 1, "any seed" },
    { "eye", 0, 0, 0, 1, 1, "a solid seed or one seen down a tube" },
    { "lens", KALEID_LENS_LEAST, KALEID_LENS_MOST, 0, 1, 1, "a solid seed or one seen down a tube" }
};

/* Whether a setting is of the kind of seed a link is. */
static int setting_fits(const kaleid_link *link, unsigned which)
{
    return link->solid ? settings[which].solid : link->tube ? settings[which].tube : settings[which].flat;
}

/* A setting read into a link. */
static void setting_said(pTHX_ kaleid_link *link, unsigned which, SV *value)
{
    uint32_t *into[SETTINGS];

    into[0] = &link->length;
    into[1] = &link->shapes;
    into[2] = &link->solids;
    into[3] = &link->motion;
    into[4] = &link->eye;
    into[5] = &link->lens;
    if (which == 4) {
        /* An eye stays where it begins, or goes round. */
        SV *word = settled(aTHX_ value);
        const char *text = SvROK(word) ? "" : SvPV_nolen(word);

        if (!strEQ(text, "still") && !strEQ(text, "round"))
            croak("kaleidoscope: eye is still or round");
        link->eye = strEQ(text, "still") ? KALEID_EYE_STILL : KALEID_EYE_ROUND;
        return;
    }
    /* Motion is kept as one more, so that none at all is not unsaid. */
    *into[which] = number_between(aTHX_ "kaleidoscope", settings[which].name, value, settings[which].least, settings[which].most) + (which == 3);
}

/* A rate: a whole number of frames a second, or a list of two. */
static void rate_given(pTHX_ const char *door, SV *sv, kaleid_how *how)
{
    static const char *const words = "%s: rate is a whole number from 1 to 2147483647, or a list of two of them";
    int64_t value[2] = { 0, 1 };
    int i;

    if (SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV) {
        AV *list = (AV *)SvRV(sv);

        if (av_len(list) != 1)
            croak(words, door);
        for (i = 0; i < 2; i++) {
            SV **held = av_fetch(list, i, 0);

            if (!held || !whole_number(aTHX_ *held, &value[i]))
                croak(words, door);
        }
    } else if (!whole_number(aTHX_ sv, &value[0])) {
        croak(words, door);
    }
    for (i = 0; i < 2; i++)
        if (value[i] < 1 || value[i] > 2147483647)
            croak(words, door);
    how->rate_upper = (uint32_t)value[0];
    how->rate_lower = (uint32_t)value[1];
}

/* A side, a width or a height: even, from 16 to 4096. */
static uint32_t length_given(pTHX_ const char *door, const char *name, SV *sv)
{
    int64_t value;

    if (!whole_number(aTHX_ sv, &value) || value < 16 || value > 4096 || (value & 1))
        croak("%s: %s is an even whole number from 16 to 4096", door, name);
    return (uint32_t)value;
}

static uint32_t side_given(pTHX_ const char *door, SV *sv)
{
    return length_given(aTHX_ door, "size", sv);
}

/* The size a kaleidoscope is given, or nought where none is. It is asked
 * here and not where a kaleidoscope is made: a count of coverage works
 * out how often a branch was not taken from how often the function round
 * it was left, and a function that is left by croaking, as that one is
 * for every mistake, is counted wrongly there. */
static uint32_t side_said(pTHX_ SV *size)
{
    return size ? side_given(aTHX_ "kaleidoscope", size) : 0;
}

/* How wide and how high a frame is whose shorter side is so long, which
 * is the kaleidoscope's own where it is 0. A size whose longer side would
 * pass what a frame may be is refused in words. */
static void frame_sized(pTHX_ const char *door, kaleid *mine, uint32_t side, uint32_t *wide, uint32_t *high)
{
    const kaleid_how *how = kaleid_how_of(mine);

    if (kaleid_size_of(mine, side, wide, high) != KALEID_OK)
        croak("%s: at a size of %lu the longer side of this kaleidoscope, which is %lu by %lu, would be over 4096", door,
              (unsigned long)side, (unsigned long)how->wide, (unsigned long)how->tall);
}

/* The colours: a list of 2 to 16, each fetched once and read as text. */
static void colours_given(pTHX_ const char *door, SV *sv, kaleid_colours *colours)
{
    AV *list;
    SSize_t i, count;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV)
        croak("%s: colours are a list", door);
    list  = (AV *)SvRV(sv);
    count = av_len(list) + 1;
    if (count < KALEID_COLOURS_LEAST || count > KALEID_COLOURS_MOST)
        croak("%s: give from 2 to 16 colours", door);
    memset(colours, 0, sizeof *colours);
    colours->count = (uint32_t)count;
    for (i = 0; i < count; i++) {
        SV **held = av_fetch(list, i, 0);
        SV *text = held ? bytes_for(aTHX_ door, "a colour", *held) : NULL;
        STRLEN len = text ? SvCUR(text) : 0;

        if (!text || !kaleid_colour_read(colours->rgb[i], SvPVX_const(text), len))
            croak("%s: \"%s\" is not a colour. Write one as #rgb or #rrggbb", door, text ? SvPVX_const(text) : "");
    }
}

/* The callback `each`, called from inside the engine. It runs Perl, which
 * may die: the death is caught and kept, the work is stopped, and the
 * death is given on once the engine has let go of what it held. */
typedef struct {
    SV *code;
    SV *died;
    int stopped;
} each_with;

static int each_called(void *with, uint32_t done, uint32_t of)
{
    dTHX;
    each_with *e = (each_with *)with;
    int stop;
    dSP;

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 2);
    mPUSHu(done);
    mPUSHu(of);
    PUTBACK;
    call_sv(e->code, G_SCALAR | G_EVAL);
    SPAGAIN;
    stop = !SvTRUE(TOPs);
    (void)POPs;
    if (SvTRUE(ERRSV)) {
        e->died = newSVsv(ERRSV);
        stop = 1;
    }
    PUTBACK;
    FREETMPS;
    LEAVE;
    if (stop)
        e->stopped = 1;
    return stop;
}

/* The loop played in the terminal through Video::Frames' player, drawn at
 * the size the player asks for, which is never over 1080. Answers 1 where
 * there is no terminal, with not a byte written. key is what ended the
 * playing, or 0. A kaleidoscope with a solid seed in it cannot be drawn
 * as fast as it is shown, and is played rough: no more than 128 a side,
 * and each ray followed through no more than 3 mirrors. */
static int played(kaleid *k, uint32_t loops, int32_t out, int32_t in, int *key, volatile sig_atomic_t *interrupted)
{
    const vidfrm_abi *V = kaleid_frames();
    const kaleid_how *how = kaleid_how_of(k);
    vidfrm_abi_show show;
    vidfrm_abi_player *screen = NULL;
    uint32_t wide = 0, high = 0, side, frames = kaleid_frames_of(k), due, part, rough = 0;
    uint64_t all = (uint64_t)loops * frames;
    uint8_t *frame;
    int code, answer, tries;

    *key = 0;
    memset(&show, 0, sizeof show);
    show.size       = (uint32_t)sizeof show;
    show.rate_upper = how->rate_upper;
    show.rate_lower = how->rate_lower;
    show.out        = out;
    show.in         = in;
    answer = (V->player_begin)(&show, &screen);
    if (answer == VIDFRM_ABI_E_TERMINAL)
        return 1;
    if (answer != VIDFRM_ABI_OK)
        return -1;
    (V->player_size)(screen, &wide, &high);
    side = (wide < high ? wide : high) & ~(uint32_t)1;
    /* The frame keeps its own shape: its longer side is what the terminal
     * shows, and its shorter the same part of that. */
    side = (uint32_t)((uint64_t)side * how->side / (how->wide > how->tall ? how->wide : how->tall)) & ~(uint32_t)1;
    if (side < 16)
        side = 16;
    for (part = 0; part < kaleid_parts_of(k); part++)
        if (kaleid_part_solid(k, part, NULL, NULL))
            rough = KALEID_ROUGH_DEPTH;
    if (rough && side > KALEID_ROUGH_SIDE)
        side = KALEID_ROUGH_SIDE;
    /* Room for the largest frame tried, which is the first. */
    (void)kaleid_size_of(k, side, &wide, &high);
    frame = kaleid_take((size_t)wide * high * 4);
    if (!frame) {
        (V->player_end)(screen);
        return -1;
    }
    /* A size the fold refuses is tried again two pixels smaller. */
    code = kaleid_frame_rough(k, 0, side, rough, frame);
    for (tries = 0; code == KALEID_E_FOLD && tries < 8 && side > 18; tries++) {
        side -= 2;
        code = kaleid_frame_rough(k, 0, side, rough, frame);
    }
    (void)kaleid_size_of(k, side, &wide, &high);
    /* Once a frame of a side is drawn, every frame of that side is. The
     * frame drawn each time is the one the player says is due, so that the
     * loop takes the time it is meant to: where drawing or the terminal is
     * slow, the frames there was no time for are left out. */
    while (code == KALEID_OK && !*key) {
        due = (V->player_next)(screen);
        if (due >= all)
            break;
        if (interrupted && *interrupted) {
            *key = 3;
            break;
        }
        (void)kaleid_frame_rough(k, due % frames, side, rough, frame);
        if ((V->player_frame)(screen, frame, wide, high, key) != VIDFRM_ABI_OK)
            code = KALEID_E_FRAMES;
    }
    (V->player_end)(screen);
    kaleid_give(frame);
    return code == KALEID_OK ? 0 : -1;
}

/* ---- the program ------------------------------------------------------------ */

static volatile sig_atomic_t cli_interrupted = 0;

static void cli_on_interrupt(int number)
{
    PERL_UNUSED_ARG(number);
    cli_interrupted = 1;
}

static const char cli_usage[] =
    "usage: kaleidoscope [--seed TEXT] [--out FILE] [--size N or WxH] [--width N] [--height N]\n"
    "                    [--rate N] [--seconds N] [--quality N] [--no-play] [--check] [--about]\n"
    "                    [--solid] [--mirrors NAME] [--depth N] [--threads N]\n"
    "                    [--still FILE] [--tile FILE] [--frame N] [--tube] [--length N]\n"
    "                    [--shapes N] [--solids N] [--motion N] [--eye still or round] [--lens N]\n"
    "                    [--zoom] [--ratio 2, 4 or 8] [--realms N]\n"
    "                    [--tag NAME=VALUE] [--cover FILE] [--recipe] [--chapters]\n"
    "                    COLOUR COLOUR ...\n"
    "       kaleidoscope --seed TEXT --seed TEXT ... [--seconds N,N,...] [--blend N] ...\n"
    "       kaleidoscope --help\n"
    "       kaleidoscope --version\n"
    "\n"
    "From 2 to 16 colours, each as rgb or rrggbb in hex digits. Its manual is\n"
    "read with: perldoc kaleidoscope\n";

/* What the program was asked for. */
typedef struct {
    SV *out, *size, *width, *height, *rate_upper, *rate_lower, *seconds, *quality, *blend, *mirrors, *depth, *threads, *still, *tile, *frame, *length, *shapes, *solids, *motion, *eye, *lens, *ratio, *realms;
    AV *seeds;
    int no_play, check, about, help, version, solid, tube, zoom;
    AV *colours;
    /* What the video is to say of itself: tags as a name and then a
     * value, the path of a cover, and whether its recipe and its
     * chapters are written. */
    AV *tags;
    SV *cover;
    int recipe, chapters;
} cli_asked;

/* The bytes of a file, or NULL with the system's reason in errno. */
static SV *cli_file(pTHX_ const char *path)
{
    PerlIO *in = PerlIO_open(path, "rb");
    SV *bytes;
    char block[8192];
    SSize_t got;
    int reason, failed;

    if (!in)
        return NULL;
    bytes = sv_2mortal(newSVpvs(""));
    while ((got = PerlIO_read(in, block, sizeof block)) > 0)
        sv_catpvn(bytes, block, (STRLEN)got);
    /* What cannot be read may still be opened, as a directory is. */
    failed = PerlIO_error(in) ? 1 : 0;
    reason = errno;
    PerlIO_close(in);
    errno = reason;
    return failed ? NULL : bytes;
}

/* An argument is wrong: the words, the usage, and 2. */
static int cli_wrong(pTHX_ const char *words, const char *what)
{
    PerlIO_printf(PerlIO_stderr(), "kaleidoscope: ");
    PerlIO_printf(PerlIO_stderr(), words, what);
    PerlIO_printf(PerlIO_stderr(), "\n%s", cli_usage);
    return 2;
}

/* The words of a croak without the file and the line perl put after
 * them, which are those of the line that called the program. Words with
 * no such ending are printed as they are. */
static void cli_said(pTHX_ SV *words)
{
    SV *ending = sv_2mortal(Perl_newSVpvf(aTHX_ " at %s line ", CopFILE(PL_curcop)));
    STRLEN len, ending_len;
    const char *text = SvPV(words, len), *sought = SvPV(ending, ending_len);
    const char *found = rninstr(text, text + len, sought, sought + ending_len);

    if (found)
        len = (STRLEN)(found - text);
    else
        while (len && text[len - 1] == '\n')
            len--;
    PerlIO_write(PerlIO_stderr(), text, len);
    PerlIO_printf(PerlIO_stderr(), "\n");
}

/* A whole number in decimal digits, and nothing else. */
static int cli_number(const char *text)
{
    const char *at = text;

    if (!*at || strlen(text) > 10)
        return 0;
    for (; *at; at++)
        if (*at < '0' || *at > '9')
            return 0;
    return 1;
}

/* A frame was written or compared: a line of progress where standard
 * error is a terminal, and the work stopped where Control-C was pressed. */
typedef struct {
    const char *doing;
    int shown;
} cli_progress;

static int cli_each(void *with, uint32_t done, uint32_t of)
{
    dTHX;
    cli_progress *progress = (cli_progress *)with;

    if (progress->shown && (done == of || done % 10 == 0)) {
        PerlIO_printf(PerlIO_stderr(), "\r%s frame %lu of %lu", progress->doing, (unsigned long)done, (unsigned long)of);
        (void)PerlIO_flush(PerlIO_stderr());
    }
    return cli_interrupted ? 1 : 0;
}

static void cli_progress_ended(pTHX_ const cli_progress *progress)
{
    if (progress->shown) {
        PerlIO_printf(PerlIO_stderr(), "\r%60s\r", "");
        (void)PerlIO_flush(PerlIO_stderr());
    }
}

/* A line of what each seed chose, and for a chain a line of the whole. */
static void cli_chosen(pTHX_ kaleid *k, AV *seeds)
{
    const kaleid_how *how = kaleid_how_of(k);
    const kaleid_scene *scene = NULL;
    const kaleid_scene3 *space = NULL;
    const kaleid_room *room = NULL;
    const kaleid_arrangement *a = NULL;
    PerlIO *out = PerlIO_stdout();
    uint32_t parts = kaleid_parts_of(k), colours = kaleid_colours_of(k)->count, i, frames = 0, things;
    const char *what;

    for (i = 0; i < parts; i++) {
        kaleid_part_of(k, i, 0, &scene, &a, &frames, NULL);
        /* One seed that zooms in has a realm for each part, all of that
         * seed. */
        PerlIO_printf(out, "seed %" SVf ": ", SVfARG(*av_fetch(seeds, av_len(seeds) ? (SSize_t)i : 0, 0)));
        if (kaleid_part_realm(k, i, &scene)) {
            /* A realm of a zoom: its number, and its flat mirrors. */
            PerlIO_printf(out, "realm %lu, ", (unsigned long)(i + 1));
            if (scene->choice.kind == KALEID_ROSETTE)
                PerlIO_printf(out, "two mirrors at 180/%lu degrees", (unsigned long)scene->choice.copies);
            else
                PerlIO_printf(out, "a %s tiling", kaleid_kind_name(scene->choice.kind));
            things = scene->shapes;
            what   = "shapes";
        } else if (kaleid_part_tube(k, i, &scene, NULL, &things)) {
            /* A seed seen down a tube: how long, and its flat mirrors. */
            PerlIO_printf(out, "down a tube %lu.%02lu cells long, ", (unsigned long)(things / 100), (unsigned long)(things % 100));
            if (scene->choice.kind == KALEID_ROSETTE)
                PerlIO_printf(out, "two mirrors at 180/%lu degrees", (unsigned long)scene->choice.copies);
            else
                PerlIO_printf(out, "its walls a %s chamber", kaleid_kind_name(scene->choice.kind));
            things = scene->shapes;
            what   = "shapes";
        } else if (kaleid_part_solid(k, i, &space, &room)) {
            /* A solid seed: its room, and how many solids are in it. */
            if (room->copies)
                PerlIO_printf(out, "two upright mirrors at 180/%lu degrees%s, %lu copies", (unsigned long)room->copies,
                              room->mirrors > 2 ? " on a mirror floor" : "", (unsigned long)room->turns);
            else
                PerlIO_printf(out, "a room of mirrors, the %s", kaleid_room_name(room->kind));
            things = space->solids;
            what   = "solids";
        } else {
            if (scene->choice.kind == KALEID_ROSETTE)
                PerlIO_printf(out, "two mirrors at 180/%lu degrees, %lu copies", (unsigned long)scene->choice.copies, (unsigned long)(2 * scene->choice.copies));
            else
                PerlIO_printf(out, "a %s chamber, its cell %lu by %lu pixels", kaleid_kind_name(scene->choice.kind),
                              (unsigned long)(a->wide / KALEID_UNITS), (unsigned long)(a->high / KALEID_UNITS));
            things = scene->shapes;
            what   = "shapes";
        }
        if (parts == 1)
            PerlIO_printf(out, ", %lu %s, %lu colours, %lu frames of %lu by %lu\n", (unsigned long)things, what, (unsigned long)colours,
                          (unsigned long)kaleid_frames_of(k), (unsigned long)how->wide, (unsigned long)how->tall);
        else
            PerlIO_printf(out, ", %lu %s, %lu frames\n", (unsigned long)things, what, (unsigned long)frames);
    }
    if (parts > 1) {
        uint32_t blend = kaleid_blend_seconds_of(k);

        PerlIO_printf(out, "%lu %s, %lu colours, %lu frames of %lu by %lu, ", (unsigned long)parts, how->zoom ? "realms" : "seeds", (unsigned long)colours,
                      (unsigned long)kaleid_frames_of(k), (unsigned long)how->wide, (unsigned long)how->tall);
        if (how->zoom)
            PerlIO_printf(out, "each realm %lu times the one inside it\n", (unsigned long)how->zoom);
        else if (blend)
            PerlIO_printf(out, "each seed blended into the next over %lu second%s\n", (unsigned long)blend, &"s"[blend == 1]);
        else
            PerlIO_printf(out, "each seed cut to the next\n");
    }
}

/* A value of `about`, as text: a number, a word, or a list with spaces. */
static void cli_value(pTHX_ SV *value)
{
    PerlIO *out = PerlIO_stdout();

    if (SvROK(value)) {
        AV *list = (AV *)SvRV(value);
        SSize_t i;

        for (i = 0; i <= av_len(list); i++)
            PerlIO_printf(out, "%s%" SVf, i ? " " : "", SVfARG(*av_fetch(list, i, 0)));
    } else {
        PerlIO_printf(out, "%" SVf, SVfARG(value));
    }
}

/* Everything a hash of `about` holds, a name and a value a line, each
 * line begun with what the hash is of. */
static void cli_about(pTHX_ HV *about, const char *before)
{
    AV *names = (AV *)sv_2mortal((SV *)newAV());
    HE *entry;
    SSize_t at;

    hv_iterinit(about);
    while ((entry = hv_iternext(about)) != NULL)
        av_push(names, newSVsv(hv_iterkeysv(entry)));
    sortsv(AvARRAY(names), (size_t)(av_len(names) + 1), Perl_sv_cmp);
    for (at = 0; at <= av_len(names); at++) {
        SV *name = *av_fetch(names, at, 0);
        SV *value = HeVAL(hv_fetch_ent(about, name, 0, 0));

        /* The seeds of a chain are said one after another, after the rest. */
        if (strEQ(SvPV_nolen(name), "parts"))
            continue;
        PerlIO_printf(PerlIO_stdout(), "%s%" SVf " ", before, SVfARG(name));
        cli_value(aTHX_ value);
        PerlIO_printf(PerlIO_stdout(), "\n");
    }
}

/* Everything a seed chose in space, as a hash. */
static SV *scene3_made(pTHX_ const kaleid_scene3 *scene)
{
    static const char *const makings[KALEID_MAKINGS] = { "ball", "slab", "turned" };
    static const char *const kinds[KALEID_SHAPES] = { "disc", "ring", "bar", "polygon", "petal", "crescent", "cross", "star", "flower",
                                                      "rhombus", "drop", "arc", "pie" };
    HV *made = newHV(), *eye = newHV();
    AV *solids = newAV(), *size = newAV();
    SV *answer = sv_2mortal(newRV_noinc((SV *)made));
    const char *room = kaleid_room_name(scene->room);
    uint32_t i, k;

    for (k = 0; k < 3; k++)
        av_push(size, newSViv(scene->size[k]));
    for (i = 0; i < scene->solids; i++) {
        const kaleid_body *b = &scene->body[i];
        const kaleid_course *c = &scene->course[i];
        HV *one = newHV();
        AV *share = newAV(), *reach = newAV(), *times = newAV(), *begin = newAV();

        for (k = 0; k < KALEID_CORNERS_MOST; k++)
            av_push(share, newSVuv(c->share[k]));
        for (k = 0; k < 3; k++) {
            av_push(reach, newSViv(c->reach[k]));
            av_push(times, newSViv(c->times[k]));
            av_push(begin, newSVuv(c->begin[k]));
        }
        (void)hv_stores(one, "making", newSVpvn(makings[b->making], strlen(makings[b->making])));
        (void)hv_stores(one, "kind", newSVpvn(kinds[b->flat.kind], strlen(kinds[b->flat.kind])));
        (void)hv_stores(one, "sides", newSVuv(b->flat.sides));
        (void)hv_stores(one, "flat_size", newSViv(b->flat.size));
        (void)hv_stores(one, "flat_other", newSViv(b->flat.other));
        (void)hv_stores(one, "hollow", newSViv(b->flat.hollow));
        (void)hv_stores(one, "size", newSViv(b->size));
        (void)hv_stores(one, "thick", newSViv(b->thick));
        (void)hv_stores(one, "round", newSViv(b->round));
        (void)hv_stores(one, "colour", newSVuv(b->colour));
        (void)hv_stores(one, "share", newRV_noinc((SV *)share));
        (void)hv_stores(one, "reach", newRV_noinc((SV *)reach));
        (void)hv_stores(one, "times", newRV_noinc((SV *)times));
        (void)hv_stores(one, "begin", newRV_noinc((SV *)begin));
        (void)hv_stores(one, "turns", newSViv(c->turns));
        (void)hv_stores(one, "rolls", newSViv(c->rolls));
        (void)hv_stores(one, "begin_turn", newSVuv(c->begin_turn));
        (void)hv_stores(one, "begin_roll", newSVuv(c->begin_roll));
        (void)hv_stores(one, "lean", newSVuv(c->lean));
        (void)hv_stores(one, "sway", newSVuv(c->sway));
        (void)hv_stores(one, "begin_sway", newSVuv(c->begin_sway));
        av_push(solids, newRV_noinc((SV *)one));
    }
    {
        AV *reach = newAV(), *begin = newAV();

        for (k = 0; k < 3; k++) {
            av_push(reach, newSViv(scene->eye_reach[k]));
            av_push(begin, newSVuv(scene->eye_begin[k]));
        }
        (void)hv_stores(eye, "reach", newRV_noinc((SV *)reach));
        (void)hv_stores(eye, "begin", newRV_noinc((SV *)begin));
    }
    (void)hv_stores(eye, "look_turns", newSViv(scene->look_turns));
    (void)hv_stores(eye, "look_begin", newSVuv(scene->look_begin));
    (void)hv_stores(eye, "look_sway", newSVuv(scene->look_sway));
    (void)hv_stores(eye, "look_sway_begin", newSVuv(scene->look_sway_begin));
    (void)hv_stores(eye, "look_tilt", newSVuv(scene->look_tilt));
    (void)hv_stores(eye, "look_tilt_begin", newSVuv(scene->look_tilt_begin));
    (void)hv_stores(eye, "orbit", newSViv(scene->orbit));
    (void)hv_stores(eye, "orbit_turns", newSViv(scene->orbit_turns));
    (void)hv_stores(eye, "orbit_begin", newSVuv(scene->orbit_begin));
    (void)hv_stores(eye, "orbit_tilt", newSVuv(scene->orbit_tilt));
    (void)hv_stores(eye, "orbit_tilt_begin", newSVuv(scene->orbit_tilt_begin));
    (void)hv_stores(eye, "lens", newSViv(scene->lens));
    (void)hv_stores(made, "look", newSVuv(kaleid_solid_look()));
    (void)hv_stores(made, "colours", newSVuv(scene->colours));
    (void)hv_stores(made, "room", newSVpvn(room, strlen(room)));
    (void)hv_stores(made, "size", newRV_noinc((SV *)size));
    (void)hv_stores(made, "solids", newRV_noinc((SV *)solids));
    (void)hv_stores(made, "eye", newRV_noinc((SV *)eye));
    (void)hv_stores(made, "light_turn", newSVuv(scene->light_turn));
    (void)hv_stores(made, "light_lean", newSVuv(scene->light_lean));
    return answer;
}

/* ---- the doors of space ------------------------------------------------------ */

/* So many whole numbers from a list, for a door of the tests. */
static void numbers_of(pTHX_ const char *door, SV *sv, int32_t *out, SSize_t count)
{
    AV *list = SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV ? (AV *)SvRV(sv) : NULL;
    SSize_t i;

    if (!list || av_len(list) + 1 != count)
        croak("%s: a list of %ld numbers", door, (long)count);
    for (i = 0; i < count; i++)
        out[i] = (int32_t)SvIV(*av_fetch(list, i, 0));
}

/* A solid for a door of the tests, from a list. Five numbers are a ball:
 * its middle, its radius and its colour. Fourteen are any solid: its
 * middle, its making, its flat shape's kind, size, other and sides, half
 * its thickness or how far from the axis it is turned, how wide a band of
 * its flat shape is drawn, the three parts of a turn it stands at, and
 * its colour. */
static void solid_given(pTHX_ const char *door, SV *sv, kaleid_solid *solid)
{
    AV *list = SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV ? (AV *)SvRV(sv) : NULL;
    kaleid_body body;
    int32_t n[14];

    memset(&body, 0, sizeof body);
    memset(n, 0, sizeof n);
    if (list && av_len(list) == 4) {
        numbers_of(aTHX_ door, sv, n, 5);
        body.making = KALEID_BALL;
        body.size   = n[3];
        body.colour = (unsigned)n[4];
        kaleid_solid_ready(solid, &body, n, 0, 0, 0);
        return;
    }
    numbers_of(aTHX_ door, sv, n, 14);
    if (n[3] < 0 || n[3] >= KALEID_MAKINGS || n[4] < 0 || n[4] >= KALEID_SHAPES)
        croak("%s: a solid has a making and a flat shape", door);
    body.making       = n[3];
    body.flat.kind    = n[4];
    body.flat.size    = n[5];
    body.flat.other   = n[6];
    body.flat.sides   = (uint32_t)n[7];
    body.flat.how_far = 256;
    body.flat.solid   = 256;
    body.flat.hollow  = n[9];
    body.size         = n[5];
    body.thick        = n[8];
    body.round        = n[8];
    body.colour       = (unsigned)n[13];
    kaleid_solid_ready(solid, &body, n, (uint32_t)n[10], (uint32_t)n[11], (uint32_t)n[12]);
}

/* A box and the solids in it, for a door of the tests. */
static unsigned room_given(pTHX_ const char *door, SV *box, SV *solids, kaleid_room *room, kaleid_solid *solid)
{
    AV *list = SvROK(solids) && SvTYPE(SvRV(solids)) == SVt_PVAV ? (AV *)SvRV(solids) : NULL;
    int32_t size[3];
    SSize_t i;

    /* Three sizes are a box. A first number under nought is a room by its
     * kind: the kind and one more, taken from nought, then that room's
     * length and its height. A hundred under nought, less twice its n and
     * one more for a floor, is a rosette. */
    numbers_of(aTHX_ door, box, size, 3);
    if (size[0] <= -100) {
        if (kaleid_room_rosette(room, (uint32_t)(-(size[0] + 100) / 2), -(size[0] + 100) % 2, size[1], size[2]) != KALEID_OK)
            croak("%s: a rosette has an n from 2 to 12, a length and a height over nought", door);
    } else if (size[0] < 0 && size[0] >= -KALEID_ROOMS) {
        if (kaleid_room_made(room, -size[0] - 1, size[1], size[2]) != KALEID_OK)
            croak("%s: a room has a length over nought, and a height where it is a prism", door);
    } else if (kaleid_room_box(room, size[0], size[1], size[2]) != KALEID_OK)
        croak("%s: a box has three sizes over nought", door);
    if (!list || av_len(list) >= KALEID_SOLIDS_MOST)
        croak("%s: a list of no more than %d solids", door, KALEID_SOLIDS_MOST);
    for (i = 0; i <= av_len(list); i++)
        solid_given(aTHX_ door, *av_fetch(list, i, 0), &solid[i]);
    return (unsigned)(av_len(list) + 1);
}

/* ---- what the doors of the tests share ------------------------------------- */

/* An arrangement from numbers: a rosette of a with a turn, a rectangle of
 * a by b, or a triangle of length a, turned and placed, and made ready for
 * a frame of a side where one is given. */
static int arrangement_made(kaleid_arrangement *made, int kind, uint32_t a, uint32_t b, uint32_t turn, unsigned corner, uint32_t side)
{
    int code;

    switch (kind) {
    case KALEID_ROSETTE:     code = kaleid_rosette(made, a, turn); break;
    case KALEID_RECTANGLE:   code = kaleid_rectangle(made, a, b, turn, corner); break;
    case KALEID_TRIANGLE_45: code = kaleid_triangle_45(made, a, turn, corner); break;
    case KALEID_TRIANGLE_60: code = kaleid_triangle_60(made, a, turn, corner); break;
    case KALEID_TRIANGLE_30: code = kaleid_triangle_30(made, a, turn, corner); break;
    default:                 return KALEID_E_ARGUMENT;
    }
    if (code == KALEID_OK && side)
        code = kaleid_arrangement_sized(made, side);
    return code;
}

/* Everything a seed chose, as a hash. */
static SV *scene_made(pTHX_ const kaleid_scene *scene)
{
    HV *made = newHV(), *choice = newHV(), *ground = newHV();
    AV *shapes = newAV();
    SV *answer = sv_2mortal(newRV_noinc((SV *)made));
    const char *kind = kaleid_kind_name(scene->choice.kind);
    uint32_t i;

    (void)hv_stores(choice, "kind", newSVpvn(kind, strlen(kind)));
    (void)hv_stores(choice, "copies", newSVuv(scene->choice.copies));
    (void)hv_stores(choice, "turn", newSVuv(scene->choice.turn));
    (void)hv_stores(choice, "part_upper", newSVuv(scene->choice.part_upper));
    (void)hv_stores(choice, "part_lower", newSVuv(scene->choice.part_lower));
    (void)hv_stores(choice, "shape_upper", newSVuv(scene->choice.shape_upper));
    (void)hv_stores(choice, "shape_lower", newSVuv(scene->choice.shape_lower));
    (void)hv_stores(choice, "tall", newSVuv(scene->choice.tall));
    (void)hv_stores(choice, "corner", newSVuv(scene->choice.corner));
    {
        AV *order = newAV(), *waves = newAV();

        for (i = 0; i < scene->ground.count; i++)
            av_push(order, newSVuv(scene->ground.order[i]));
        for (i = 0; i < 2; i++) {
            AV *wave = newAV();

            av_push(wave, newSVuv(scene->ground.wave[i].direction));
            av_push(wave, newSVuv(scene->ground.wave[i].begin));
            av_push(wave, newSVuv(scene->ground.wave[i].waves));
            av_push(wave, newSViv(scene->ground.wave[i].turns));
            av_push(waves, newRV_noinc((SV *)wave));
        }
        (void)hv_stores(ground, "order", newRV_noinc((SV *)order));
        (void)hv_stores(ground, "waves", newRV_noinc((SV *)waves));
        (void)hv_stores(ground, "depth", newSVuv(scene->ground.depth));
        (void)hv_stores(ground, "begin", newSVuv(scene->ground.begin));
        (void)hv_stores(ground, "drift", newSViv(scene->ground.drift));
    }
    for (i = 0; i < scene->shapes; i++) {
        static const char *const kinds[KALEID_SHAPES] = { "disc", "ring", "bar", "polygon", "petal", "crescent", "cross", "star", "flower",
                                                          "rhombus", "drop", "arc", "pie" };
        const kaleid_shape *s = &scene->shape[i];
        const kaleid_path *p = &scene->path[i];
        HV *one = newHV();

        (void)hv_stores(one, "kind", newSVpvn(kinds[s->kind], strlen(kinds[s->kind])));
        (void)hv_stores(one, "size", newSViv(s->size));
        (void)hv_stores(one, "other", newSViv(s->other));
        (void)hv_stores(one, "sides", newSVuv(s->sides));
        (void)hv_stores(one, "first", newSVuv(s->first));
        (void)hv_stores(one, "second", newSVuv(s->second));
        (void)hv_stores(one, "solid", newSVuv(s->solid));
        (void)hv_stores(one, "third", newSVuv(s->third));
        (void)hv_stores(one, "rim", newSViv(s->rim));
        (void)hv_stores(one, "bands", newSVuv(s->bands));
        (void)hv_stores(one, "contour", newSVuv(s->contour));
        (void)hv_stores(one, "inset", newSViv(s->inset));
        (void)hv_stores(one, "hollow", newSViv(s->hollow));
        (void)hv_stores(one, "across", newSVuv(s->across));
        (void)hv_stores(one, "far", newSVuv(s->how_far));
        (void)hv_stores(one, "to", newSVuv(s->to));
        (void)hv_stores(one, "middle_x", newSViv(p->middle_x));
        (void)hv_stores(one, "middle_y", newSViv(p->middle_y));
        (void)hv_stores(one, "reach_x", newSViv(p->reach_x));
        (void)hv_stores(one, "reach_y", newSViv(p->reach_y));
        (void)hv_stores(one, "times_x", newSViv(p->times_x));
        (void)hv_stores(one, "times_y", newSViv(p->times_y));
        (void)hv_stores(one, "begin_x", newSVuv(p->begin_x));
        (void)hv_stores(one, "begin_y", newSVuv(p->begin_y));
        (void)hv_stores(one, "begin_turn", newSVuv(p->begin_turn));
        (void)hv_stores(one, "spin", newSViv(p->spin));
        (void)hv_stores(one, "swells", newSVuv(p->swells));
        (void)hv_stores(one, "depth", newSViv(p->depth));
        av_push(shapes, newRV_noinc((SV *)one));
    }
    {
        HV *slide = newHV();

        (void)hv_stores(slide, "reach_x", newSViv(scene->slide.reach_x));
        (void)hv_stores(slide, "reach_y", newSViv(scene->slide.reach_y));
        (void)hv_stores(slide, "begin_x", newSVuv(scene->slide.begin_x));
        (void)hv_stores(slide, "begin_y", newSVuv(scene->slide.begin_y));
        (void)hv_stores(slide, "begin_turn", newSVuv(scene->slide.begin_turn));
        (void)hv_stores(slide, "rock", newSVuv(scene->slide.rock));
        (void)hv_stores(made, "slide", newRV_noinc((SV *)slide));
    }
    (void)hv_stores(made, "look", newSVuv(KALEID_LOOK));
    (void)hv_stores(made, "colours", newSVuv(scene->colours));
    (void)hv_stores(made, "mirrors", newRV_noinc((SV *)choice));
    (void)hv_stores(made, "ground", newRV_noinc((SV *)ground));
    (void)hv_stores(made, "shapes", newRV_noinc((SV *)shapes));
    return answer;
}

MODULE = Video::Kaleidoscope  PACKAGE = Video::Kaleidoscope

PROTOTYPES: DISABLE

BOOT:
{
    /* The table of Video::Frames, asked for once. Where it cannot be had
     * this module does not load, and says why. */
    SV *at = eval_pv(Perl_form(aTHX_
        "require Video::Frames; Video::Frames::_abi_ptr(%lu, %lu)",
        (unsigned long)VIDFRM_ABI_VERSION,
        (unsigned long)sizeof(vidfrm_abi)), FALSE);
    if (SvTRUE(ERRSV))
        croak("Video::Kaleidoscope needs Video::Frames, and could not have it: %" SVf, SVfARG(ERRSV));
    if (!SvOK(at) || !SvUV(at))
        croak("Video::Kaleidoscope needs Video::Frames, and could not have it: it gave no table");
    kaleid_set_frames(INT2PTR(const vidfrm_abi *, SvUV(at)));
}

INCLUDE: xs/doors.xs

INCLUDE: xs/kaleidoscope.xs

INCLUDE: xs/cli.xs
