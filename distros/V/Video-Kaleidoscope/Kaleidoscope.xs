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
} handle;

static int handle_freed(pTHX_ SV *sv, MAGIC *mg)
{
    handle *h = (handle *)mg->mg_ptr;

    PERL_UNUSED_ARG(sv);
    kaleid_free(h->k);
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

static kaleid *handle_of(pTHX_ const char *door, SV *object)
{
    MAGIC *mg;

    SvGETMAGIC(object);
    if (SvROK(object))
        for (mg = SvMAGICAL(SvRV(object)) ? SvMAGIC(SvRV(object)) : NULL; mg; mg = mg->mg_moremagic)
            if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &handle_table && mg->mg_ptr)
                return ((handle *)mg->mg_ptr)->k;
    croak("%s is called on what kaleidoscope gives", door);
    return NULL;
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

/* What one seed chose, put into a hash: its mirrors, and what is said of
 * each kind of them, how they are turned and how many shapes lie between. */
static void part_said(pTHX_ HV *made, const kaleid_scene *scene, const kaleid_arrangement *a)
{
    const char *kind = kaleid_kind_name(scene->choice.kind);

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
    (void)hv_stores(made, "look", newSVuv(KALEID_LOOK));
    part_said(aTHX_ made, scene, a);
    (void)hv_stores(made, "colours", newSVuv(scene->colours));
    (void)hv_stores(made, "size", newSVuv(how->side));
    (void)hv_stores(made, "width", newSVuv(how->wide));
    (void)hv_stores(made, "height", newSVuv(how->tall));
    (void)hv_stores(made, "rate", newRV_noinc((SV *)rate));
    (void)hv_stores(made, "seconds", newSVuv(kaleid_seconds_of(mine)));
    (void)hv_stores(made, "quality", newSVuv(how->quality));
    (void)hv_stores(made, "frames", newSVuv(kaleid_frames_of(mine)));
    if (parts > 1) {
        AV *list = newAV();

        for (i = 0; i < parts; i++) {
            HV *one = newHV();

            kaleid_part_of(mine, i, 0, &scene, &a, &frames, &begins);
            part_said(aTHX_ one, scene, a);
            (void)hv_stores(one, "frames", newSVuv(frames));
            (void)hv_stores(one, "begins", newSVuv(begins));
            av_push(list, newRV_noinc((SV *)one));
        }
        (void)hv_stores(made, "seeds", newSVuv(parts));
        (void)hv_stores(made, "blend", newSVuv(kaleid_blend_seconds_of(mine)));
        (void)hv_stores(made, "parts", newRV_noinc((SV *)list));
    }
    return made;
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
 * playing, or 0. */
static int played(kaleid *k, uint32_t loops, int32_t out, int32_t in, int *key, volatile sig_atomic_t *interrupted)
{
    const vidfrm_abi *V = kaleid_frames();
    const kaleid_how *how = kaleid_how_of(k);
    vidfrm_abi_show show;
    vidfrm_abi_player *screen = NULL;
    uint32_t wide = 0, high = 0, side, frames = kaleid_frames_of(k), due;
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
    /* Room for the largest frame tried, which is the first. */
    (void)kaleid_size_of(k, side, &wide, &high);
    frame = kaleid_take((size_t)wide * high * 4);
    if (!frame) {
        (V->player_end)(screen);
        return -1;
    }
    /* A size the fold refuses is tried again two pixels smaller. */
    code = kaleid_frame(k, 0, side, frame);
    for (tries = 0; code == KALEID_E_FOLD && tries < 8 && side > 18; tries++) {
        side -= 2;
        code = kaleid_frame(k, 0, side, frame);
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
        (void)kaleid_frame(k, due % frames, side, frame);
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
    "                    COLOUR COLOUR ...\n"
    "       kaleidoscope --seed TEXT --seed TEXT ... [--seconds N,N,...] [--blend N] ...\n"
    "       kaleidoscope --help\n"
    "       kaleidoscope --version\n"
    "\n"
    "From 2 to 16 colours, each as rgb or rrggbb in hex digits. Its manual is\n"
    "read with: perldoc kaleidoscope\n";

/* What the program was asked for. */
typedef struct {
    SV *out, *size, *width, *height, *rate_upper, *rate_lower, *seconds, *quality, *blend;
    AV *seeds;
    int no_play, check, about, help, version;
    AV *colours;
} cli_asked;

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
    const kaleid_arrangement *a = NULL;
    PerlIO *out = PerlIO_stdout();
    uint32_t parts = kaleid_parts_of(k), i, frames = 0;

    for (i = 0; i < parts; i++) {
        kaleid_part_of(k, i, 0, &scene, &a, &frames, NULL);
        PerlIO_printf(out, "seed %" SVf ": ", SVfARG(*av_fetch(seeds, (SSize_t)i, 0)));
        if (scene->choice.kind == KALEID_ROSETTE)
            PerlIO_printf(out, "two mirrors at 180/%lu degrees, %lu copies", (unsigned long)scene->choice.copies, (unsigned long)(2 * scene->choice.copies));
        else
            PerlIO_printf(out, "a %s chamber, its cell %lu by %lu pixels", kaleid_kind_name(scene->choice.kind),
                          (unsigned long)(a->wide / KALEID_UNITS), (unsigned long)(a->high / KALEID_UNITS));
        if (parts == 1)
            PerlIO_printf(out, ", %lu shapes, %lu colours, %lu frames of %lu by %lu\n", (unsigned long)scene->shapes, (unsigned long)scene->colours,
                          (unsigned long)kaleid_frames_of(k), (unsigned long)how->wide, (unsigned long)how->tall);
        else
            PerlIO_printf(out, ", %lu shapes, %lu frames\n", (unsigned long)scene->shapes, (unsigned long)frames);
    }
    if (parts > 1) {
        uint32_t blend = kaleid_blend_seconds_of(k);

        PerlIO_printf(out, "%lu seeds, %lu colours, %lu frames of %lu by %lu, ", (unsigned long)parts, (unsigned long)scene->colours,
                      (unsigned long)kaleid_frames_of(k), (unsigned long)how->wide, (unsigned long)how->tall);
        if (blend)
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
        (void)hv_stores(one, "far", newSVuv(s->far));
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
