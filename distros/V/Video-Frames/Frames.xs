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
#include "vidfrm/boxes.h"
#include "vidfrm/tables.h"
#include "vidfrm/meta.h"
#include "vidfrm/amend.h"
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
    { "frame_data", 0 }, { "data_id", 1 }, { "meta", 0 },
    { "plain", 0 }, { "unfiltered", 0 }
};
#define HOW_CODED  6
#define HOW_META   8
#define HOW_NAMES  9
#define HOW_DOORS  11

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
    if (slot[6])
        how->frame_data = number_between(aTHX_ door, "frame_data", slot[6], 0, VIDFRM_FRAME_DATA_MOST);
    if (slot[9] && SvTRUE(slot[9]))
        flags |= VIDFRM_ENCODE_PLAIN;
    if (slot[10] && SvTRUE(slot[10]))
        flags |= VIDFRM_ENCODE_UNFILTERED;
    /* The id last: every number has been read, and nothing runs from
     * here to the copying of its bytes. */
    if (slot[7]) {
        STRLEN len;
        const uint8_t *id = bytes_at(aTHX_ slot[7], &len);

        if (len != 16)
            croak("%s: data_id is 16 bytes", door);
        memcpy(how->data_id, id, 16);
    }
    if (vidfrm_how_settled(how) != VIDFRM_OK)
        croak("%s: a video of %lu frames at that rate is longer than a file can say", door, (unsigned long)how->frames);
    return flags;
}

/* The first half of a door that is handed a list of frames: each fetched
 * once and made plain bytes, into a list of this call's own. */
static AV *frames_given(pTHX_ const char *door, SV *sv)
{
    AV *list, *mine;
    SV *one;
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
        /* Made bytes once: the macro that counts a reference reads its
         * argument twice. */
        one = bytes_of(aTHX_ *held);
        av_push(mine, SvREFCNT_inc_simple_NN(one));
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

/* ---- items ------------------------------------------------------------------ */

/* A number that may be wider than this perl's whole numbers. */
static SV *number_made(pTHX_ uint64_t value)
{
    return value <= (uint64_t)UV_MAX ? newSVuv((UV)value) : newSVnv((NV)value);
}

static const char *const item_fields[8] = { "kind", "type", "from", "number", "second", "name", "space", "bytes" };

/* A list of items as the engine holds them, from a list of hashes with
 * the members of the structure for names. The first half reads every
 * value, numbers at once and strings into scalars of this call's own. The
 * second half points at them. What is not given is nought or NULL. */
static vidfrm_item *items_given(pTHX_ const char *door, SV *sv, size_t *count)
{
    AV *list, *mine;
    vidfrm_item *items;
    SSize_t i, n;

    sv = settled(aTHX_ sv);
    if (!SvROK(sv) || SvTYPE(SvRV(sv)) != SVt_PVAV)
        croak("%s: items are a list", door);
    list = (AV *)SvRV(sv);
    n    = av_len(list) + 1;
    mine = (AV *)sv_2mortal((SV *)newAV());
    Newxz(items, n + 1, vidfrm_item);
    SAVEFREEPV(items);
    for (i = 0; i < n; i++) {
        SV **held = av_fetch(list, i, 0);
        SV *one = held ? settled(aTHX_ *held) : NULL;
        HV *hash;
        int field;

        if (!one || !SvROK(one) || SvTYPE(SvRV(one)) != SVt_PVHV)
            croak("%s: item %ld is not a hash", door, (long)i);
        hash = (HV *)SvRV(one);
        for (field = 0; field < 8; field++) {
            SV **found = hv_fetch(hash, item_fields[field], (I32)strlen(item_fields[field]), 0);
            SV *value = found ? settled(aTHX_ *found) : NULL;
            int64_t number = 0;

            if (field >= 5) {
                SV *bytes = value && SvOK(value) ? bytes_of(aTHX_ value) : NULL;

                av_push(mine, bytes ? SvREFCNT_inc_simple_NN(bytes) : newSV(0));
                continue;
            }
            if (value && SvOK(value) && (!whole_number(aTHX_ value, &number) || number < 0))
                croak("%s: %s of item %ld is a whole number", door, item_fields[field], (long)i);
            if (field == 0)
                items[i].kind = (uint32_t)number;
            else if (field == 1)
                items[i].type = (uint32_t)number;
            else if (field == 2)
                items[i].from = (uint32_t)number;
            else if (field == 3)
                items[i].number = (uint64_t)number;
            else
                items[i].second = (uint64_t)number;
        }
    }
    for (i = 0; i < n; i++) {
        SV *name = *av_fetch(mine, 3 * i, 0), *space = *av_fetch(mine, 3 * i + 1, 0), *bytes = *av_fetch(mine, 3 * i + 2, 0);
        STRLEN len;

        if (SvOK(name))
            items[i].name = (const char *)bytes_at(aTHX_ name, &len);
        if (SvOK(space))
            items[i].space = (const char *)bytes_at(aTHX_ space, &len);
        if (SvOK(bytes)) {
            items[i].bytes = bytes_at(aTHX_ bytes, &len);
            items[i].len   = len;
        }
    }
    *count = (size_t)n;
    return items;
}

/* An item as a hash of the same names. */
static SV *item_made(pTHX_ const vidfrm_item *item)
{
    HV *made = newHV();

    (void)hv_stores(made, "kind", newSVuv(item->kind));
    (void)hv_stores(made, "type", newSVuv(item->type));
    (void)hv_stores(made, "from", newSVuv(item->from));
    (void)hv_stores(made, "number", number_made(aTHX_ item->number));
    (void)hv_stores(made, "second", number_made(aTHX_ item->second));
    if (item->name)
        (void)hv_stores(made, "name", item->kind == VIDFRM_ITEM_CODE ? newSVpvn(item->name, 4) : newSVpv(item->name, 0));
    if (item->space)
        (void)hv_stores(made, "space", newSVpv(item->space, 0));
    if (item->bytes)
        (void)hv_stores(made, "bytes", newSVpvn((const char *)item->bytes, item->len));
    return newRV_noinc((SV *)made);
}

/* ---- metadata: a hash to items ------------------------------------------------ *
 *
 * The same two halves as every door. In the first, every value of the hash
 * is read: a number at once, and text or bytes into a scalar of this call's
 * own, kept beside the item it is for. In the second, the items are
 * pointed at those scalars, and from there to the engine no Perl code
 * runs. */

/* The seconds between the start of 1904 and the epoch. */
#define TO_1904 (INT64_C(24107) * 86400)

typedef struct {
    const char *door;
    int amending;               /* undef removes, and a chapter may have a time alone */
    uint32_t rate_upper;        /* of the video being written, to place a chapter by its time */
    uint32_t rate_lower;
    vidfrm_item *items;
    SV **names, **spaces, **values;
    size_t count;
} gathering;

static void gathering_begun(pTHX_ gathering *g, const char *door, int amending)
{
    memset(g, 0, sizeof *g);
    g->door     = door;
    g->amending = amending;
    Newxz(g->items, VIDFRM_ITEMS_MOST + 1, vidfrm_item);
    SAVEFREEPV(g->items);
    Newxz(g->names, VIDFRM_ITEMS_MOST + 1, SV *);
    SAVEFREEPV(g->names);
    Newxz(g->spaces, VIDFRM_ITEMS_MOST + 1, SV *);
    SAVEFREEPV(g->spaces);
    Newxz(g->values, VIDFRM_ITEMS_MOST + 1, SV *);
    SAVEFREEPV(g->values);
}

/* The next item, of a kind and a type. A name that is one of the engine's
 * own words is pointed at now. One that is a caller's is a scalar, and is
 * pointed at in the second half. */
static vidfrm_item *gathered(pTHX_ gathering *g, uint32_t kind, uint32_t type, const char *word, SV *name, SV *value)
{
    vidfrm_item *item;

    if (g->count == VIDFRM_ITEMS_MOST)
        croak("%s: metadata is at most %lu things", g->door, (unsigned long)VIDFRM_ITEMS_MOST);
    item = &g->items[g->count];
    item->kind = kind;
    item->type = type;
    item->name = word;
    g->names[g->count]  = name;
    g->values[g->count] = value;
    g->count++;
    return item;
}

/* Text of a caller's as UTF-8 in a scalar of this call's own that is plain
 * bytes. NULL for undef. `most` is how many bytes it may be. */
static SV *text_for(pTHX_ const char *door, const char *what, SV *sv, STRLEN most)
{
    STRLEN len;
    const char *at;

    sv = settled(aTHX_ sv);
    if (!SvOK(sv))
        return NULL;
    if (SvROK(sv) && !SvAMAGIC(sv))
        croak("%s: %s is text, and a reference was given", door, what);
    sv = unmarked(aTHX_ sv_mortalcopy(text_of(aTHX_ sv)));
    at = SvPVutf8_force(sv, len);
    SvUTF8_off(sv);
    if (len > most)
        croak("%s: %s is text of at most %lu bytes", door, what, (unsigned long)most);
    if (memchr(at, 0, len))
        croak("%s: %s is text, and text holds no zero byte", door, what);
    if (!vidfrm_text_held((const uint8_t *)at, len))
        croak("%s: %s is text, and this holds what is no character of Unicode", door, what);
    return sv;
}

/* A name of a caller's own: of a space, of an own name, of a key. */
static SV *name_for(pTHX_ const char *door, const char *what, SV *sv)
{
    STRLEN len;
    const char *at;

    sv = unmarked(aTHX_ sv_mortalcopy(settled(aTHX_ sv)));
    at = SvPVutf8_force(sv, len);
    SvUTF8_off(sv);
    if (len < 1 || len > VIDFRM_NAME_MOST || memchr(at, 0, len))
        croak("%s: %s is 1 to %lu bytes, and none of them a zero byte", door, what, (unsigned long)VIDFRM_NAME_MOST);
    return sv;
}

/* A hash of a caller's, or NULL. */
static HV *hash_of(pTHX_ SV *sv)
{
    sv = settled(aTHX_ sv);
    return SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVHV ? (HV *)SvRV(sv) : NULL;
}

static AV *list_of(pTHX_ SV *sv)
{
    sv = settled(aTHX_ sv);
    return SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV ? (AV *)SvRV(sv) : NULL;
}

/* A member of a hash, or NULL where it is not there or is undef. */
static SV *member(pTHX_ HV *hash, const char *name)
{
    SV **found = hv_fetch(hash, name, (I32)strlen(name), 0);
    SV *value = found ? settled(aTHX_ *found) : NULL;

    return value && SvOK(value) ? value : NULL;
}

/* A value that is text, or a hash of a type and bytes: of a key, and of an
 * unknown code. Answers 0 for undef. */
static int typed_value(pTHX_ gathering *g, const char *what, SV *sv, uint32_t *type, SV **value)
{
    HV *hash;
    SV *given;

    sv = settled(aTHX_ sv);
    if (!SvOK(sv))
        return 0;
    hash = hash_of(aTHX_ sv);
    if (!hash) {
        *type  = VIDFRM_TYPE_TEXT;
        *value = text_for(aTHX_ g->door, what, sv, VIDFRM_TEXT_MOST);
        return 1;
    }
    given = member(aTHX_ hash, "type");
    *type = given ? number_between(aTHX_ g->door, "a type", given, 0, 0xFFFFFFUL) : 0;
    given = member(aTHX_ hash, "value");
    if (!given)
        return 0;
    /* Text that is said to be text is held as text is. */
    *value = *type == VIDFRM_TYPE_TEXT ? text_for(aTHX_ g->door, what, given, VIDFRM_TEXT_MOST) : bytes_for(aTHX_ g->door, what, given);
    return 1;
}

static void covers_given(pTHX_ gathering *g, SV *value)
{
    AV *list = list_of(aTHX_ value);
    SSize_t n, count = list ? av_len(list) + 1 : 1;

    if (count < 1 || count > (SSize_t)VIDFRM_COVERS_MOST)
        croak("%s: cover is a JPEG or a PNG picture, or a list of up to %lu", g->door, (unsigned long)VIDFRM_COVERS_MOST);
    for (n = 0; n < count; n++) {
        SV **held = list ? av_fetch(list, n, 0) : &value;
        SV *one = held ? settled(aTHX_ *held) : NULL;
        STRLEN len;
        const uint8_t *at;

        if (!one || !SvOK(one) || (SvROK(one) && !SvAMAGIC(one)))
            croak("%s: cover is a JPEG or a PNG picture, or a list of up to %lu", g->door, (unsigned long)VIDFRM_COVERS_MOST);
        one = bytes_for(aTHX_ g->door, "cover", one);
        at  = bytes_at(aTHX_ one, &len);
        if (!vidfrm_picture_kind(at, len))
            croak("%s: cover is a JPEG or a PNG picture, or a list of up to %lu", g->door, (unsigned long)VIDFRM_COVERS_MOST);
        gathered(aTHX_ g, VIDFRM_ITEM_TAG, VIDFRM_TYPE_BYTES, "cover", NULL, one);
    }
}

static void own_given(pTHX_ gathering *g, SV *value)
{
    static const char *const words = "%s: own is a hash of spaces, each a hash of names and their text";
    HV *spaces = hash_of(aTHX_ value), *names;
    HE *space, *name;

    if (!spaces)
        croak(words, g->door);
    hv_iterinit(spaces);
    while ((space = hv_iternext(spaces)) != NULL) {
        SV *space_name = name_for(aTHX_ g->door, "a space of own", hv_iterkeysv(space));

        names = hash_of(aTHX_ hv_iterval(spaces, space));
        if (!names)
            croak(words, g->door);
        hv_iterinit(names);
        while ((name = hv_iternext(names)) != NULL) {
            SV *own_name = name_for(aTHX_ g->door, "a name of own", hv_iterkeysv(name));
            SV *text = text_for(aTHX_ g->door, "a value of own", hv_iterval(names, name), VIDFRM_TEXT_MOST);

            if (!text && !g->amending)
                continue;
            gathered(aTHX_ g, VIDFRM_ITEM_OWN, text ? VIDFRM_TYPE_TEXT : VIDFRM_TYPE_NONE, NULL, own_name, text);
            g->spaces[g->count - 1] = space_name;
        }
    }
}

static void keys_given(pTHX_ gathering *g, SV *value)
{
    HV *keys = hash_of(aTHX_ value);
    HE *key;

    if (!keys)
        croak("%s: keys is a hash of names, each with text or a hash of type and value", g->door);
    hv_iterinit(keys);
    while ((key = hv_iternext(keys)) != NULL) {
        SV *name = name_for(aTHX_ g->door, "a name of keys", hv_iterkeysv(key)), *held = NULL;
        uint32_t type = VIDFRM_TYPE_NONE;

        if (!typed_value(aTHX_ g, "a value of keys", hv_iterval(keys, key), &type, &held)) {
            if (!g->amending)
                continue;
            type = VIDFRM_TYPE_NONE;
        }
        gathered(aTHX_ g, VIDFRM_ITEM_KEY, type, NULL, name, held);
    }
}

static void unknown_given(pTHX_ gathering *g, SV *value)
{
    static const char *const words = "%s: unknown is a list of hashes of code, type and value, and a code is four bytes";
    AV *list = list_of(aTHX_ value);
    SSize_t n, count;

    if (!list)
        croak(words, g->door);
    count = av_len(list) + 1;
    for (n = 0; n < count; n++) {
        SV **held = av_fetch(list, n, 0);
        HV *one = held ? hash_of(aTHX_ *held) : NULL;
        SV *code = one ? member(aTHX_ one, "code") : NULL, *bytes = NULL;
        uint32_t type = VIDFRM_TYPE_NONE;
        STRLEN len;
        const uint8_t *at;

        if (!code)
            croak(words, g->door);
        code = bytes_for(aTHX_ g->door, "a code of unknown", code);
        at   = bytes_at(aTHX_ code, &len);
        if (len != 4 || memEQ(at, "----", 4))
            croak(words, g->door);
        if (!typed_value(aTHX_ g, "a value of unknown", sv_2mortal(newRV_inc((SV *)one)), &type, &bytes)) {
            if (!g->amending)
                croak(words, g->door);
            type = VIDFRM_TYPE_NONE;
        }
        gathered(aTHX_ g, VIDFRM_ITEM_CODE, type, NULL, code, bytes);
    }
}

static void chapters_given(pTHX_ gathering *g, SV *value)
{
    static const char *const words = "%s: chapters is a list of hashes of frame and title";
    AV *list = list_of(aTHX_ value), *at;
    SSize_t n, count;

    if (!list)
        croak(words, g->door);
    count = av_len(list) + 1;
    if (count > (SSize_t)VIDFRM_CHAPTERS_MOST)
        croak("%s: chapters are at most %lu", g->door, (unsigned long)VIDFRM_CHAPTERS_MOST);
    for (n = 0; n < count; n++) {
        SV **held = av_fetch(list, n, 0);
        HV *one = held ? hash_of(aTHX_ *held) : NULL;
        SV *frame = one ? member(aTHX_ one, "frame") : NULL, *time = one ? member(aTHX_ one, "at") : NULL, *title;
        vidfrm_item *item;
        int64_t number = 0, second = 0;

        if (!one || (!frame && !time))
            croak(words, g->door);
        title = member(aTHX_ one, "title");
        title = title ? text_for(aTHX_ g->door, "a chapter's title", title, VIDFRM_NAME_MOST) : sv_2mortal(newSVpvn("", 0));
        if (frame) {
            if (!whole_number(aTHX_ frame, &number) || number < 0 || number > INT64_C(0xFFFFFFFF))
                croak("%s: a chapter's frame is a whole number from 0", g->door);
        } else {
            SV **upper, **lower;

            at = list_of(aTHX_ time);
            upper = at && av_len(at) == 1 ? av_fetch(at, 0, 0) : NULL;
            lower = upper ? av_fetch(at, 1, 0) : NULL;
            if (!upper || !lower || !whole_number(aTHX_ *upper, &number) || !whole_number(aTHX_ *lower, &second) || number < 0
                || second < 1 || second > INT64_C(0xFFFFFFFF))
                croak("%s: a chapter's time is a list of two whole numbers, the second from 1 to 4294967295", g->door);
            /* To a writer a time is the time of one of its frames. */
            if (!g->amending) {
                uint64_t ticks = vidfrm_place_ticks((uint64_t)number, (uint64_t)second, g->rate_upper);

                if (vidfrm_place_before(ticks, g->rate_upper, (uint64_t)number, (uint64_t)second)
                    || vidfrm_place_before((uint64_t)number, (uint64_t)second, ticks, g->rate_upper) || ticks % g->rate_lower)
                    croak("%s: a chapter's time is the time of one of the video's frames", g->door);
                number = (int64_t)(ticks / g->rate_lower);
                second = 0;
            }
        }
        item = gathered(aTHX_ g, VIDFRM_ITEM_CHAPTER, VIDFRM_TYPE_TEXT, NULL, NULL, title);
        item->number = (uint64_t)number;
        item->second = (uint64_t)second;
    }
}

/* One name of the hash and its value. */
static void meta_pair(pTHX_ gathering *g, SV *name_sv, SV *value)
{
    SV *plain = bytes_of(aTHX_ name_sv);
    STRLEN name_len;
    const char *spelt = (const char *)bytes_at(aTHX_ plain, &name_len);
    /* A name with a zero byte in it is no name of metadata. */
    const char *name = strlen(spelt) == name_len ? spelt : "";
    const vidfrm_tag *tag = vidfrm_tag_named(name);
    int head = vidfrm_head_named(name);
    vidfrm_item *item;
    int64_t number;

    value = settled(aTHX_ value);
    if (tag || head >= 0 || strEQ(name, "xmp") || strEQ(name, "chapters")) {
        uint32_t kind = tag ? VIDFRM_ITEM_TAG : head >= 0 ? VIDFRM_ITEM_HEAD : strEQ(name, "xmp") ? VIDFRM_ITEM_XMP : VIDFRM_ITEM_CHAPTER;
        const char *word = tag ? tag->name : head >= 0 ? vidfrm_head_at((size_t)head) : NULL;

        /* undef: to a writer the name was not given, and to the amender it
         * is to be removed. */
        if (!SvOK(value)) {
            if (g->amending)
                gathered(aTHX_ g, kind, VIDFRM_TYPE_NONE, word, NULL, NULL);
            return;
        }
    }
    if (tag && tag->form == VIDFRM_FORM_TEXT) {
        gathered(aTHX_ g, VIDFRM_ITEM_TAG, VIDFRM_TYPE_TEXT, tag->name, NULL, text_for(aTHX_ g->door, tag->name, value, VIDFRM_TEXT_MOST));
    } else if (tag && tag->form == VIDFRM_FORM_NUMBER) {
        unsigned long most = tag->width == 4 ? 0xFFFFFFFFUL : tag->width == 2 ? 0xFFFFUL : strEQ(tag->name, "compilation") ? 1UL : 0xFFUL;

        item = gathered(aTHX_ g, VIDFRM_ITEM_TAG, VIDFRM_TYPE_NUMBER, tag->name, NULL, NULL);
        item->number = number_between(aTHX_ g->door, tag->name, value, 0, most);
    } else if (tag && tag->form == VIDFRM_FORM_PAIR) {
        AV *pair = list_of(aTHX_ value);
        SV **first = pair && av_len(pair) == 1 ? av_fetch(pair, 0, 0) : NULL, **last = first ? av_fetch(pair, 1, 0) : NULL;
        int64_t n = 0, of = 0;

        if (!first || !last || !whole_number(aTHX_ *first, &n) || !whole_number(aTHX_ *last, &of) || n < 0 || n > 0xFFFF || of < 0 || of > 0xFFFF)
            croak("%s: %s is a list of two whole numbers from 0 to 65535", g->door, tag->name);
        item = gathered(aTHX_ g, VIDFRM_ITEM_TAG, VIDFRM_TYPE_PAIR, tag->name, NULL, NULL);
        item->number = (uint64_t)n;
        item->second = (uint64_t)of;
    } else if (tag) {
        covers_given(aTHX_ g, value);
    } else if (head == 0 || head == 1) {
        if (!whole_number(aTHX_ value, &number) || number <= -TO_1904)
            croak("%s: %s is a whole number of seconds, no earlier than 1904", g->door, vidfrm_head_at((size_t)head));
        item = gathered(aTHX_ g, VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NUMBER, vidfrm_head_at((size_t)head), NULL, NULL);
        item->number = (uint64_t)(number + TO_1904);
    } else if (head == 2) {
        SV *text = text_for(aTHX_ g->door, "language", value, VIDFRM_TEXT_MOST);
        STRLEN len;
        const uint8_t *at = bytes_at(aTHX_ text, &len);

        if (len != 3 || at[0] < 'a' || at[0] > 'z' || at[1] < 'a' || at[1] > 'z' || at[2] < 'a' || at[2] > 'z')
            croak("%s: language is three letters from a to z", g->door);
        gathered(aTHX_ g, VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "language", NULL, text);
    } else if (head == 3) {
        gathered(aTHX_ g, VIDFRM_ITEM_HEAD, VIDFRM_TYPE_TEXT, "track_name", NULL, text_for(aTHX_ g->door, "track_name", value, VIDFRM_NAME_MOST));
    } else if (head == 4) {
        if (!whole_number(aTHX_ value, &number) || (number != 0 && number != 90 && number != 180 && number != 270))
            croak("%s: rotation is 0, 90, 180 or 270", g->door);
        item = gathered(aTHX_ g, VIDFRM_ITEM_HEAD, VIDFRM_TYPE_NUMBER, "rotation", NULL, NULL);
        item->number = (uint64_t)number;
    } else if (strEQ(name, "xmp")) {
        SV *bytes = bytes_for(aTHX_ g->door, "xmp", value);

        if (!SvCUR(bytes))
            croak("%s: xmp is at least one byte", g->door);
        gathered(aTHX_ g, VIDFRM_ITEM_XMP, VIDFRM_TYPE_BYTES, NULL, NULL, bytes);
    } else if (strEQ(name, "chapters")) {
        chapters_given(aTHX_ g, value);
    } else if (strEQ(name, "own")) {
        own_given(aTHX_ g, value);
    } else if (strEQ(name, "keys")) {
        keys_given(aTHX_ g, value);
    } else if (strEQ(name, "unknown")) {
        unknown_given(aTHX_ g, value);
    } else {
        croak("%s: no metadata is called %s", g->door, spelt);
    }
}

/* A whole hash, as a writer is given one. */
static void meta_hash(pTHX_ gathering *g, SV *sv)
{
    HV *hash = hash_of(aTHX_ sv);
    HE *each;

    if (!hash)
        croak("%s: meta is a hash", g->door);
    hv_iterinit(hash);
    while ((each = hv_iternext(hash)) != NULL)
        meta_pair(aTHX_ g, hv_iterkeysv(each), hv_iterval(hash, each));
}

/* The second half: each item pointed at what was kept for it, and the
 * list held as the engine holds one. frames is the count of the video
 * being written, and is not looked at for the amender. */
static const vidfrm_item *meta_items(pTHX_ gathering *g, uint32_t frames, size_t *count)
{
    size_t n, which = 0;
    STRLEN len;

    for (n = 0; n < g->count; n++) {
        vidfrm_item *item = &g->items[n];

        if (g->names[n])
            item->name = (const char *)bytes_at(aTHX_ g->names[n], &len);
        if (g->spaces[n])
            item->space = (const char *)bytes_at(aTHX_ g->spaces[n], &len);
        if (g->values[n]) {
            item->bytes = bytes_at(aTHX_ g->values[n], &len);
            item->len   = len;
        }
    }
    if (vidfrm_items_held(g->items, g->count, frames, g->amending ? VIDFRM_ITEMS_AMENDING : 0, &which) != VIDFRM_OK) {
        if (g->items[which].kind == VIDFRM_ITEM_CHAPTER && g->amending)
            croak("%s: chapters begin where the video does, and no two begin together", g->door);
        if (g->items[which].kind == VIDFRM_ITEM_CHAPTER)
            croak("%s: chapters begin at frame 0 and rise, each below the %lu frames", g->door, (unsigned long)frames);
        croak("%s: the values of the metadata are at most %lu bytes together", g->door, (unsigned long)VIDFRM_BEFORE_MOST);
    }
    *count = g->count;
    return g->items;
}

/* ---- metadata: items to a hash ------------------------------------------------- */

/* Text read from a file: characters where it is UTF-8, and its bytes where
 * the engine found it was not. */
static SV *text_made(pTHX_ const vidfrm_item *item)
{
    SV *made = newSVpvn((const char *)item->bytes, item->len);

    if (item->type == VIDFRM_TYPE_TEXT)
        SvUTF8_on(made);
    return made;
}

/* A value that is not text, into a hash: its type, its bytes, and where the
 * type is a number, the number. */
static void typed_into(pTHX_ HV *made, const vidfrm_item *item)
{
    const uint8_t *at = item->bytes;
    size_t len = item->len, n;

    (void)hv_stores(made, "type", newSVuv(item->type));
    (void)hv_stores(made, "value", newSVpvn((const char *)at, len));
    if ((item->type == VIDFRM_TYPE_NUMBER || item->type == VIDFRM_TYPE_UNSIGNED) && len >= 1 && (len <= 4 || len == 8)) {
        uint64_t bits = 0;

        for (n = 0; n < len; n++)
            bits = (bits << 8) | at[n];
        if (item->type == VIDFRM_TYPE_UNSIGNED) {
            (void)hv_stores(made, "number", number_made(aTHX_ bits));
        } else {
            /* A number with a sign, in as many bytes as it was given. */
            int64_t value = len == 8 ? (int64_t)bits : (int64_t)bits - ((bits >> (8 * len - 1)) ? (INT64_C(1) << (8 * len)) : 0);

            (void)hv_stores(made, "number", value >= (int64_t)IV_MIN && value <= (int64_t)IV_MAX ? newSViv((IV)value) : newSVnv((NV)value));
        }
    } else if (item->type == 23 && len == 4) {
        uint32_t bits = ((uint32_t)at[0] << 24) | ((uint32_t)at[1] << 16) | ((uint32_t)at[2] << 8) | at[3];
        float value;

        memcpy(&value, &bits, sizeof value);
        (void)hv_stores(made, "number", newSVnv((NV)value));
    } else if (item->type == 24 && len == 8) {
        uint64_t bits = 0;
        double value;

        for (n = 0; n < 8; n++)
            bits = (bits << 8) | at[n];
        memcpy(&value, &bits, sizeof value);
        (void)hv_stores(made, "number", newSVnv((NV)value));
    }
}

static SV *typed_made(pTHX_ const vidfrm_item *item)
{
    HV *made = newHV();

    typed_into(aTHX_ made, item);
    return newRV_noinc((SV *)made);
}

/* A hash within a hash, made where it is not there. */
static HV *inner(pTHX_ HV *hash, const char *name, STRLEN len)
{
    SV **found = hv_fetch(hash, name, (I32)len, 1);

    if (!SvROK(*found))
        sv_setsv(*found, sv_2mortal(newRV_noinc((SV *)newHV())));
    return (HV *)SvRV(*found);
}

static AV *inner_list(pTHX_ HV *hash, const char *name)
{
    SV **found = hv_fetch(hash, name, (I32)strlen(name), 1);

    if (!SvROK(*found))
        sv_setsv(*found, sv_2mortal(newRV_noinc((SV *)newAV())));
    return (AV *)SvRV(*found);
}

/* Everything a file says, as the hash a writer takes. A name that a file
 * says more than once is given as it says it first. */
static SV *meta_made(pTHX_ const vidfrm_meta *meta)
{
    static const char *const from[3] = { "ilst", "udta", "3gpp" };
    HV *made = newHV();
    SV *answer = sv_2mortal(newRV_noinc((SV *)made));
    size_t n, count = vidfrm_meta_count(meta);
    uint32_t scale, step;
    vidfrm_item item;

    vidfrm_meta_video(meta, &scale, &step);
    for (n = 0; n < count; n++) {
        const vidfrm_tag *tag;
        STRLEN name_len;

        vidfrm_meta_item(meta, n, &item);
        name_len = item.name && item.kind != VIDFRM_ITEM_CODE ? strlen(item.name) : 0;
        switch (item.kind) {
        case VIDFRM_ITEM_TAG:
            tag = vidfrm_tag_named(item.name);
            if (tag->form == VIDFRM_FORM_COVER) {
                /* One cover is itself, and more are a list. */
                SV **found = hv_fetchs(made, "cover", 1);

                if (!SvOK(*found)) {
                    sv_setpvn(*found, (const char *)item.bytes, item.len);
                } else {
                    if (!SvROK(*found)) {
                        AV *list = newAV();

                        av_push(list, newSVsv(*found));
                        sv_setsv(*found, sv_2mortal(newRV_noinc((SV *)list)));
                    }
                    av_push((AV *)SvRV(*found), newSVpvn((const char *)item.bytes, item.len));
                }
            } else if (!hv_exists(made, item.name, (I32)name_len)) {
                if (tag->form == VIDFRM_FORM_NUMBER) {
                    (void)hv_store(made, item.name, (I32)name_len, number_made(aTHX_ item.number), 0);
                } else if (tag->form == VIDFRM_FORM_PAIR) {
                    AV *pair = newAV();

                    av_push(pair, newSVuv((UV)item.number));
                    av_push(pair, newSVuv((UV)item.second));
                    (void)hv_store(made, item.name, (I32)name_len, newRV_noinc((SV *)pair), 0);
                } else {
                    (void)hv_store(made, item.name, (I32)name_len, text_made(aTHX_ &item), 0);
                }
            }
            break;
        case VIDFRM_ITEM_CODE: {
            HV *one = newHV();

            typed_into(aTHX_ one, &item);
            (void)hv_stores(one, "code", newSVpvn(item.name, 4));
            (void)hv_stores(one, "in", newSVpv(from[item.from < 3 ? item.from : 0], 0));
            av_push(inner_list(aTHX_ made, "unknown"), newRV_noinc((SV *)one));
            break;
        }
        case VIDFRM_ITEM_OWN:
        case VIDFRM_ITEM_KEY: {
            HV *in = item.kind == VIDFRM_ITEM_OWN ? inner(aTHX_ inner(aTHX_ made, "own", 3), item.space, strlen(item.space)) : inner(aTHX_ made, "keys", 4);
            SV *value = item.type == VIDFRM_TYPE_TEXT ? text_made(aTHX_ &item) : typed_made(aTHX_ &item);
            SV *name = sv_2mortal(newSVpvn(item.name, name_len));

            /* A name is text too, where it is UTF-8. */
            if (vidfrm_text_held((const uint8_t *)item.name, name_len))
                SvUTF8_on(name);
            if (hv_exists_ent(in, name, 0))
                SvREFCNT_dec(value);
            else
                (void)hv_store_ent(in, name, value, 0);
            break;
        }
        case VIDFRM_ITEM_HEAD:
            if (item.type == VIDFRM_TYPE_NUMBER && vidfrm_head_named(item.name) < 2) {
                /* A time is given from the epoch, which may be under nought. */
                NV seconds = (NV)item.number - (NV)TO_1904;

                (void)hv_store(made, item.name, (I32)name_len, seconds >= (NV)IV_MIN && seconds <= (NV)IV_MAX ? newSViv((IV)((int64_t)item.number - TO_1904)) : newSVnv(seconds), 0);
            } else if (item.type == VIDFRM_TYPE_NUMBER) {
                (void)hv_store(made, item.name, (I32)name_len, newSVuv((UV)item.number), 0);
            } else {
                (void)hv_store(made, item.name, (I32)name_len, text_made(aTHX_ &item), 0);
            }
            break;
        case VIDFRM_ITEM_XMP:
            (void)hv_stores(made, "xmp", newSVpvn((const char *)item.bytes, item.len));
            break;
        default: {
            HV *one = newHV();
            AV *at = newAV();

            av_push(at, number_made(aTHX_ item.number));
            av_push(at, number_made(aTHX_ item.second));
            (void)hv_stores(one, "at", newRV_noinc((SV *)at));
            (void)hv_stores(one, "title", text_made(aTHX_ &item));
            /* The frame it begins on, where the video's frames all last the
             * same and its time is the time of one. */
            if (scale && step) {
                uint64_t ticks = vidfrm_place_ticks(item.number, item.second, scale);

                if (!vidfrm_place_before(ticks, scale, item.number, item.second) && !vidfrm_place_before(item.number, item.second, ticks, scale)
                    && ticks % step == 0)
                    (void)hv_stores(one, "frame", number_made(aTHX_ ticks / step));
            }
            av_push(inner_list(aTHX_ made, "chapters"), newRV_noinc((SV *)one));
        }
        }
    }
    return answer;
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

INCLUDE: xs/meta_doors.xs

INCLUDE: xs/surface.xs

INCLUDE: xs/meta.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Writer

INCLUDE: xs/writer.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Reader

INCLUDE: xs/reader.xs

MODULE = Video::Frames  PACKAGE = Video::Frames::Player

INCLUDE: xs/player.xs
