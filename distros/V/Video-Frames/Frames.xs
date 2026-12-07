#define PERL_NO_GET_CONTEXT
/* Where perl was built to keep a heap for each interpreter, XSUB.h turns a
 * number of ordinary names into calls that need an interpreter in hand.
 * The engine's memory and its files are never perl's, so the plain ones
 * are the right ones. */
#define NO_XSLOCKS
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "vidfrm/config.h"
#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"
#include "vidfrm/frame.h"
#include "vidfrm/stream.h"
#include "vidfrm/file.h"
#include "vidfrm/encode.h"
#include "vidfrm/transform.h"
#include "vidfrm/predict.h"
#include "vidfrm/cavlc.h"
#include "vidfrm/filter.h"
#include "vidfrm/read.h"
#include "vidfrm/decode.h"
#include "vidfrm/show.h"
#include "vidfrm/abi.h"

#include <errno.h>
#include <stdint.h>
#include <string.h>

/* ---- hooks for tests ------------------------------------------------------ */

/* An allocator a test can make fail on the Nth asking, that counts what is
 * still held and how many bytes were asked for. Not per interpreter: tests
 * only.
 *
 * New memory is handed out full of a pattern and never of noughts. Memory
 * fresh from the system is noughts more often than not, and code that read
 * what it had not written would be right by luck on the machine it was
 * tried on. A test names the pattern, so that two runs with two patterns
 * can be held to give the same bytes.
 *
 * When it fails it leaves the system's number for no memory behind it, as
 * the system's own does. */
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

/* The engine asks for more room in one place, the player's bytes when a
 * window grows. It is an asking like any other: counted, and failed when
 * its turn comes. */
static void *hooked_more(void *held, size_t size)
{
    hook_calls++;
    if (hook_fail_after == 0) {
        errno = ENOMEM;
        return NULL;
    }
    if (hook_fail_after > 0)
        hook_fail_after--;
    return realloc(held, size);
}

static const vidfrm_allocator hooked_allocator = { hooked_take, hooked_more, hooked_give };

/* A clock a test moves: a wait is no wait at all, and time passes by its
 * length. */
static uint64_t hook_time = 0, hook_waited = 0;
static UV hook_waits = 0;

static uint64_t hooked_now(void)
{
    return hook_time;
}

static void hooked_wait(uint64_t length)
{
    hook_time   += length;
    hook_waited += length;
    hook_waits++;
}

static const vidfrm_clock hooked_clock = { hooked_now, hooked_wait };

/* A disk that fails: the system calls of writing a file and of reading
 * one are counted together, and the one whose turn it is fails with a
 * number of the test's choosing. Those after it are the system's own
 * again, so that what is left behind can be seen. */
static IV seam_fail_at = -1, seam_calls = 0;
static int seam_number = EIO;

static int seam_fails(void)
{
    if (seam_calls++ == seam_fail_at) {
        errno = seam_number;
        return 1;
    }
    return 0;
}

#ifdef _WIN32
#  include <io.h>
#  include <fcntl.h>
#  include <sys/stat.h>
#  define SEAM_BINARY _O_BINARY
#else
#  include <fcntl.h>
#  include <sys/stat.h>
#  include <unistd.h>
#  define SEAM_BINARY 0
#endif

static int seam_begun(const char *path)
{
    return seam_fails() ? -1 : open(path, O_WRONLY | O_CREAT | O_EXCL | SEAM_BINARY, 0666);
}

static long seam_put(int file, const void *bytes, size_t count)
{
    return seam_fails() ? -1 : (long)write(file, bytes, count);
}

static int seam_sought(int file, uint32_t place)
{
    return seam_fails() ? -1 : (lseek(file, (off_t)place, SEEK_SET) < 0 ? -1 : 0);
}

static int seam_sure(int file)
{
    PERL_UNUSED_ARG(file);
    return seam_fails() ? -1 : 0;
}

static int seam_ended(int file)
{
    int failed = seam_fails(), closed = close(file);

    return failed ? -1 : closed;
}

static int seam_named(const char *from, const char *to)
{
    return seam_fails() ? -1 : rename(from, to);
}

static int seam_gone(const char *path)
{
    return unlink(path);
}

static const vidfrm_filing hooked_filing = {
    seam_begun, seam_put, seam_sought, seam_sure, seam_ended, seam_named, seam_gone
};

static int seam_opened(const char *path)
{
    return seam_fails() ? -1 : open(path, O_RDONLY | SEAM_BINARY);
}

static int64_t seam_length(int file)
{
    struct stat said;

    if (seam_fails() || fstat(file, &said) < 0)
        return -1;
    if (!S_ISREG(said.st_mode)) {
        errno = EINVAL;
        return -1;
    }
    return (int64_t)said.st_size;
}

static long seam_got(int file, uint64_t place, void *to, size_t count)
{
    if (seam_fails() || lseek(file, (off_t)place, SEEK_SET) < 0)
        return -1;
    return (long)read(file, to, count);
}

static int seam_read_ended(int file)
{
    return close(file);
}

static const vidfrm_reading hooked_reading = { seam_opened, seam_length, seam_got, seam_read_ended };

/* Every answer the engine has, in the order of its numbers. */
static const struct { int code; const char *name; } error_names[] = {
    { VIDFRM_OK, "VIDFRM_OK" },
    { VIDFRM_E_ARGUMENT, "VIDFRM_E_ARGUMENT" },
    { VIDFRM_E_MEMORY, "VIDFRM_E_MEMORY" },
    { VIDFRM_E_VIDEO, "VIDFRM_E_VIDEO" },
    { VIDFRM_E_FILE, "VIDFRM_E_FILE" },
    { VIDFRM_E_WRITE, "VIDFRM_E_WRITE" },
    { VIDFRM_E_TERMINAL, "VIDFRM_E_TERMINAL" }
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

/* ---- how a video is made --------------------------------------------------- */

/* The names a door that makes a video knows, in the order of their slots.
 * The last two are for the tests' doors alone. */
static const named how_names[] = {
    { "width", 0 }, { "height", 0 }, { "frames", 0 }, { "rate", 0 }, { "quality", 0 }, { "coding", 0 },
    { "plain", 0 }, { "unfiltered", 0 }
};
#define HOW_NAMES  6
#define HOW_DOORS  8

/* A rate is a whole number of frames a second, or a list of two whose
 * first over its second is the rate. Each is fetched once. */
static void rate_given(pTHX_ const char *door, SV *sv, vidfrm_how *how)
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

/* The first half of such a door, once its names have been sorted into
 * slots: every number read and held to what it may be, in words. frames
 * is the count when the caller gave none, and 0 where one is needed.
 * Answers the flags of the tests' doors. */
static unsigned how_given(pTHX_ const char *door, SV **slot, uint32_t frames, vidfrm_how *how)
{
    static const char *const sides[2] = { "width", "height" };
    uint32_t side[2];
    int64_t value;
    unsigned flags = 0;
    int i;

    memset(how, 0, sizeof *how);
    for (i = 0; i < 2; i++) {
        if (!slot[i])
            croak("%s needs %s", door, sides[i]);
        if (!whole_number(aTHX_ slot[i], &value) || value < VIDFRM_SIDE_LEAST || value > VIDFRM_SIDE_MOST || (value & 1))
            croak("%s: %s is an even whole number from %d to %d", door, sides[i], VIDFRM_SIDE_LEAST, VIDFRM_SIDE_MOST);
        side[i] = (uint32_t)value;
    }
    how->width  = side[0];
    how->height = side[1];
    if (slot[2])
        how->frames = number_between(aTHX_ door, "frames", slot[2], 1, 0xFFFFFFFFUL);
    else if (frames)
        how->frames = frames;
    else
        croak("%s needs frames", door);
    if (slot[3])
        rate_given(aTHX_ door, slot[3], how);
    if (slot[4])
        how->quality = number_between(aTHX_ door, "quality", slot[4], 1, 100);
    if (slot[5] && number_between(aTHX_ door, "coding", slot[5], 0, 0xFFFFFFFFUL) != VIDFRM_CODING)
        croak("%s: coding is %d", door, VIDFRM_CODING);
    if (slot[6] && SvTRUE(slot[6]))
        flags |= VIDFRM_ENCODE_PLAIN;
    if (slot[7] && SvTRUE(slot[7]))
        flags |= VIDFRM_ENCODE_UNFILTERED;
    if (vidfrm_how_settled(how) != VIDFRM_OK)
        croak("%s: a video of %lu frames at that rate is longer than a file can say", door, (unsigned long)how->frames);
    return flags;
}

/* The first half of a door that is handed a list of frames: each fetched
 * once and made plain bytes, into a list of this call's own. */
static AV *frames_given(pTHX_ const char *door, SV *sv)
{
    AV *list, *mine;
    SSize_t i, count;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV)
        croak("%s: frames are a list", door);
    list  = (AV *)SvRV(sv);
    count = av_len(list) + 1;
    mine  = (AV *)sv_2mortal((SV *)newAV());
    for (i = 0; i < count; i++) {
        SV **held = av_fetch(list, i, 0);

        if (!held)
            croak("%s: frame %ld is not there", door, (long)i);
        av_push(mine, SvREFCNT_inc_simple_NN(bytes_of(aTHX_ *held)));
    }
    return mine;
}

/* The second half: where frame number i is, held to the size of a frame. */
static const uint8_t *frame_at(pTHX_ const char *door, SV *sv, const vidfrm_how *how)
{
    STRLEN len;
    const uint8_t *at = bytes_at(aTHX_ sv, &len);

    if ((uint64_t)len != (uint64_t)how->width * how->height * 4)
        croak("%s: a frame of %lu by %lu is %lu bytes and %lu were given", door, (unsigned long)how->width,
              (unsigned long)how->height, (unsigned long)how->width * how->height * 4, (unsigned long)len);
    return at;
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

/* A path: bytes with no zero byte among them, and at least one. */
static const char *path_for(pTHX_ const char *door, SV *sv)
{
    const char *path = path_at(aTHX_ sv);

    if (!path || !path[0])
        croak("%s: a path is at least one byte, and none of them a zero byte", door);
    return path;
}

/* ---- planes ---------------------------------------------------------------- */

/* Planes as a caller holds them: a hash of the size and the three planes.
 * The engine's own are freed by the caller of this. */
static SV *planes_made(pTHX_ const vidfrm_planes *p)
{
    HV *made = newHV();
    SV *answer = sv_2mortal(newRV_noinc((SV *)made));
    STRLEN luma = (STRLEN)p->width * p->height;

    (void)hv_stores(made, "width", newSVuv(p->width));
    (void)hv_stores(made, "height", newSVuv(p->height));
    (void)hv_stores(made, "y", newSVpvn((const char *)p->y, luma));
    (void)hv_stores(made, "cb", newSVpvn((const char *)p->cb, luma / 4));
    (void)hv_stores(made, "cr", newSVpvn((const char *)p->cr, luma / 4));
    return answer;
}

/* How long a frame of a size is, as a string of perl's own. Planes may be
 * larger than any video, and where perl counts a string in 32 bits a frame
 * of such planes can be longer than a string may be: it is refused, and
 * never made short. */
static STRLEN frame_length(pTHX_ const char *door, uint32_t width, uint32_t height)
{
    uint64_t length = (uint64_t)width * height * 4;

    /* Where perl counts a string in 64 bits no frame is too long for one.
     # uncoverable branch true */
    if (length > (uint64_t)((STRLEN)-1) / 2)
        croak("%s: a frame of %lu by %lu is longer than a string can be here", door, (unsigned long)width, (unsigned long)height); /* # uncoverable statement */
    return (STRLEN)length;
}

/* A frame as a string of perl's own, from planes. */
static SV *frame_made(pTHX_ const char *door, const vidfrm_planes *p)
{
    STRLEN len = frame_length(aTHX_ door, p->width, p->height);
    SV *made = sv_2mortal(newSV(len + 1));

    SvPOK_only(made);
    vidfrm_rgba_from_planes((uint8_t *)SvPVX(made), p);
    SvCUR_set(made, len);
    *SvEND(made) = 0;
    return made;
}

/* The first half of a function that is handed planes: the hash's five
 * things each fetched once. The second half is planes_at. */
static void planes_given(pTHX_ const char *door, SV *sv, uint32_t *width, uint32_t *height, SV **part)
{
    static const char *const names[5] = { "width", "height", "y", "cb", "cr" };
    SV *got[5];
    HV *hash;
    int i;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVHV)
        croak("%s: planes are a hash of width, height, y, cb and cr", door);
    hash = (HV *)SvRV(sv);
    for (i = 0; i < 5; i++) {
        SV **found = hv_fetch(hash, names[i], (I32)strlen(names[i]), 0);

        got[i] = found ? settled(aTHX_ *found) : NULL;
        if (!got[i] || !SvOK(got[i]))
            croak("%s: planes are a hash of width, height, y, cb and cr", door);
    }
    *width  = number_between(aTHX_ door, "width", got[0], 2, 0xFFFFUL);
    *height = number_between(aTHX_ door, "height", got[1], 2, 0xFFFFUL);
    if ((*width & 1) || (*height & 1))
        croak("%s: the width and the height of planes are even", door);
    for (i = 0; i < 3; i++)
        part[i] = bytes_for(aTHX_ door, names[2 + i], got[2 + i]);
}

static void planes_at(pTHX_ const char *door, SV **part, uint32_t width, uint32_t height, vidfrm_planes *p)
{
    STRLEN len[3];

    p->width  = width;
    p->height = height;
    p->y  = (uint8_t *)bytes_at(aTHX_ part[0], &len[0]);
    p->cb = (uint8_t *)bytes_at(aTHX_ part[1], &len[1]);
    p->cr = (uint8_t *)bytes_at(aTHX_ part[2], &len[2]);
    if ((uint64_t)len[0] != (uint64_t)width * height || len[1] != len[0] / 4 || len[2] != len[0] / 4)
        croak("%s: planes of %lu by %lu are %lu bytes of y and %lu each of cb and cr", door,
              (unsigned long)width, (unsigned long)height, (unsigned long)width * height,
              (unsigned long)width * height / 4);
}

/* ---- handles ---------------------------------------------------------------- */

/* A writer, a reader and a player are each an object whose scalar has one
 * of these hung on it. What is hung is found by the address of its table,
 * so a scalar that was blessed by hand, or a handle of another kind, is
 * told from one of ours before anything of it is followed. When the
 * scalar goes, what it still holds is let go of with it. */
typedef struct {
    int kind;
    void *engine;               /* NULL once it has been ended */
    char *path;
    uint32_t frames;            /* a writer's count, a reader's count */
    vidfrm_info info;
    int key;                    /* a player's last */
} handle;

#define HANDLE_WRITER 1
#define HANDLE_READER 2
#define HANDLE_PLAYER 3

static void handle_let_go(handle *h);

static int handle_freed(pTHX_ SV *sv, MAGIC *mg)
{
    handle *h = (handle *)mg->mg_ptr;

    PERL_UNUSED_ARG(sv);
    {
        handle_let_go(h);
        Safefree(h->path);
        Safefree(h);
        mg->mg_ptr = NULL;
    }
    return 0;
}

static MGVTBL handle_table = { NULL, NULL, NULL, NULL, handle_freed, NULL, NULL, NULL };

static SV *handle_made(pTHX_ const char *package, int kind, void *engine, const char *path)
{
    SV *held = newSV(0), *object;
    handle *h;

    Newxz(h, 1, handle);
    h->kind   = kind;
    h->engine = engine;
    if (path)
        h->path = savepv(path);
    sv_magicext(held, NULL, PERL_MAGIC_ext, &handle_table, (const char *)h, 0);
    object = sv_2mortal(newRV_noinc(held));
    sv_bless(object, gv_stashpv(package, GV_ADD));
    return object;
}

/* The handle of an object, checked to be one of ours and of the kind the
 * method is for. */
static handle *handle_of(pTHX_ const char *door, SV *object, int kind)
{
    MAGIC *mg;

    SvGETMAGIC(object);
    if (SvROK(object))
        for (mg = SvMAGICAL(SvRV(object)) ? SvMAGIC(SvRV(object)) : NULL; mg; mg = mg->mg_moremagic)
            if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &handle_table && mg->mg_ptr
                && ((handle *)mg->mg_ptr)->kind == kind)
                return (handle *)mg->mg_ptr;
    croak("%s is called on %s", door,
          kind == HANDLE_WRITER ? "what writer gives" : kind == HANDLE_READER ? "what reader gives" : "what player gives");
    return NULL;
}

static void handle_let_go(handle *h)
{
    void *engine = h->engine;

    h->engine = NULL;
    if (!engine)
        return;
    if (h->kind == HANDLE_WRITER)
        vidfrm_writer_abandon((vidfrm_writer *)engine);
    else if (h->kind == HANDLE_READER)
        vidfrm_video_close((vidfrm_video *)engine);
    else
        vidfrm_player_end((vidfrm_player *)engine);
}

MODULE = Video::Frames  PACKAGE = Video::Frames

PROTOTYPES: DISABLE

INCLUDE: xs/abi.xs

INCLUDE: xs/allocator.xs

INCLUDE: xs/colour.xs

INCLUDE: xs/errors.xs

INCLUDE: xs/stream.xs

INCLUDE: xs/read.xs

INCLUDE: xs/doors.xs

INCLUDE: xs/surface.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Writer

INCLUDE: xs/writer.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Reader

INCLUDE: xs/reader.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Player

INCLUDE: xs/player.xs
