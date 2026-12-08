#include "piclock/cli.h"

#include "piclock/piclock.h"
#include "piclock/archive.h"
#include "piclock/calibrate.h"
#include "piclock/container.h"
#include "piclock/image.h"
#include "piclock/keys.h"
#include "piclock/picker.h"
#include "piclock/portable.h"
#include "piclock/stream.h"
#include "piclock/terminal.h"
#include "piclock/wipe.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

/* A file by its path. On Windows a path is read as windows.h reads one. */
#if defined(_WIN32)
#include "piclock/windows.h"
#define file_by_path(path, mode) piclock_w_fopen(path, mode)
#else
#define file_by_path(path, mode) fopen(path, mode)
#endif

/* The command. cli.h says what it promises, and the contract of Phase 14 has
 * every rule by its name. */

static const char usage[] =
    "piclock - lock a directory, a file or bytes with pictures and a handful of clicks\n"
    "\n"
    "usage: piclock lock   PATH [--to FILE] --image IMG [clicks] [passphrase] [--bake]\n"
    "                           [--radius PX] [--memory MIB] [--passes N] [--remove]\n"
    "       piclock lock   -     --to FILE  --image IMG [clicks] [passphrase] [--bake] ...\n"
    "       piclock unlock FILE [--to PATH] [--image IMG] [clicks] [passphrase]\n"
    "       piclock verify FILE             [--image IMG] [clicks] [passphrase]\n"
    "                           [--portable]\n"
    "       piclock list   FILE             [--image IMG] [clicks] [passphrase]\n"
    "       piclock rekey  FILE             [--image IMG] [clicks] [passphrase]\n"
    "                           [--new-image IMG] [--new-clicks[=X,Y:X,Y:...]]\n"
    "                           [--bake | --no-bake]\n"
    "                           [--new-passphrase | --new-passphrase-fd N | --no-passphrase]\n"
    "                           [--radius PX] [--memory MIB] [--passes N]\n"
    "       piclock pictures FILE [--to DIR]\n"
    "       piclock info   FILE\n"
    "       piclock calibrate [--seconds N] [--passes N] [--most MIB]\n"
    "       piclock --help | --version\n"
    "\n"
    "PATH is a directory or one file. lock - locks what comes from standard input,\n"
    "and unlock --to - writes such bytes to standard output.\n"
    "\n"
    "One file is locked with its name, and unlock gives it back under that name:\n"
    "beside the locked file, or in the directory --to names. A --to that is not\n"
    "there names the file itself.\n"
    "\n"
    "pictures: --image once for each, up to eight, in the order they are to be\n"
    "asked for. A file knows how many it takes and how many clicks on each.\n"
    "  --bake                 puts the pictures inside the locked file, which then\n"
    "                         opens with clicks alone and takes no --image.\n"
    "                         ANYONE WHO HAS THE FILE CAN SEE THEM\n"
    "  piclock pictures FILE  writes the pictures a file has inside it to DIR\n"
    "\n"
    "clicks, from the first of these that there is:\n"
    "  --clicks X,Y:X,Y:...   pixels of the picture as it is stored, in order,\n"
    "                         once for each picture\n"
    "  --pick                 the picker: the picture, here in the terminal\n"
    "  standard input         when it is not a terminal: one X,Y a line, and a\n"
    "                         line with nothing on it between two pictures\n"
    "  the picker             when it is\n"
    "                         --marks shows where each click fell, --zoom 2, 4 or 8\n"
    "\n"
    "a passphrase, where one is wanted as well:\n"
    "  --passphrase           typed at the terminal, unseen\n"
    "  --passphrase-fd N      one line read from descriptor N\n"
    "\n"
    "lock PATH writes PATH.plock unless --to names another file, and unlock takes\n"
    "the .plock off again. Nothing that is there is ever written over.\n"
    "\n"
    "A PICTURE IS ITS BYTES. The same picture saved again, resized or stripped\n"
    "of its metadata is another picture, and will never open the file.\n"
    "\n"
    "verify --portable also says what in the file another system would not take\n"
    "as it is, a line for each: two names that are one where capital and small\n"
    "letters are not told apart, a name Windows cannot hold, a link, a time a\n"
    "clock of 32 bits has not. It ends with status 3 if there is any.\n"
    "\n"
    "calibrate tries this machine and changes nothing. It finds the memory at\n"
    "which one try at opening a file takes about --seconds, 1 unless given, and\n"
    "says the options that set it. It asks for no more than --most, nor for\n"
    "more than half of what the system says is free. A locked file asks the\n"
    "same of every machine that opens it: choose for the slowest that will.\n"
    "\n"
    "exit status:\n"
    "  0   done\n"
    "  1   what was offered does not open it: pictures, clicks, order or passphrase\n"
    "  2   the file is damaged, or is not a locked file\n"
    "  3   refused, and nothing was made\n"
    "  4   usage\n"
    "  5   the machine: a file, memory or random bytes could not be had\n";

static const char more[]    = "piclock --help says more";
static const char without[] = "Clicks can be given without one, as --clicks X,Y:X,Y:... or one X,Y a line on standard input";
static const char radii[]   = "the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image";
static const char verbs_are[] = "lock, unlock, verify, list, rekey, pictures, info or calibrate";

const char *piclock_cli_usage(void)
{
    return usage;
}

/* ---- what a command line holds --------------------------------------------- */

enum {
    O_TO, O_IMAGE, O_CLICKS, O_PICK, O_PASSPHRASE, O_PASSPHRASE_FD, O_MARKS, O_ZOOM,
    O_RADIUS, O_MEMORY, O_PASSES, O_REMOVE, O_BAKE,
    O_NEW_IMAGE, O_NEW_CLICKS, O_NEW_PASSPHRASE, O_NEW_PASSPHRASE_FD, O_NO_PASSPHRASE, O_NO_BAKE,
    O_SECONDS, O_MOST, O_PORTABLE,
    O_COUNT
};

/* An option stands alone, or has a value after it, or may have one joined to
 * it by an equals sign and takes nothing that follows it. */
enum { ALONE, VALUE, EITHER };

/* The most pictures a file takes, and the most clicks all of them take. */
#define PICTURES PICLOCK_PICTURES_MAX
#define RUN_MOST (PICLOCK_PICTURES_MAX * PICLOCK_CLICKS_MAX)

/* many is 1 for an option that is given once for each picture. */
static const struct {
    const char *name;
    int         takes, many;
} options[O_COUNT] = {
    { "to", VALUE, 0 }, { "image", VALUE, 1 }, { "clicks", VALUE, 1 }, { "pick", ALONE, 0 },
    { "passphrase", ALONE, 0 }, { "passphrase-fd", VALUE, 0 }, { "marks", ALONE, 0 }, { "zoom", VALUE, 0 },
    { "radius", VALUE, 0 }, { "memory", VALUE, 0 }, { "passes", VALUE, 0 }, { "remove", ALONE, 0 }, { "bake", ALONE, 0 },
    { "new-image", VALUE, 1 }, { "new-clicks", EITHER, 1 }, { "new-passphrase", ALONE, 0 },
    { "new-passphrase-fd", VALUE, 0 }, { "no-passphrase", ALONE, 0 }, { "no-bake", ALONE, 0 },
    { "seconds", VALUE, 0 }, { "most", VALUE, 0 }, { "portable", ALONE, 0 }
};

#define BIT(option) (1UL << (option))
#define OPENS (BIT(O_IMAGE) | BIT(O_CLICKS) | BIT(O_PICK) | BIT(O_PASSPHRASE) | BIT(O_PASSPHRASE_FD) | BIT(O_MARKS) | BIT(O_ZOOM))
#define COSTS (BIT(O_RADIUS) | BIT(O_MEMORY) | BIT(O_PASSES))

enum { V_LOCK, V_UNLOCK, V_VERIFY, V_LIST, V_REKEY, V_PICTURES, V_INFO, V_CALIBRATE, V_COUNT };

static const struct {
    const char   *name;
    unsigned long takes;
} verbs[V_COUNT] = {
    { "lock",     OPENS | COSTS | BIT(O_TO) | BIT(O_REMOVE) | BIT(O_BAKE) },
    { "unlock",   OPENS | BIT(O_TO) },
    { "verify",   OPENS | BIT(O_PORTABLE) },
    { "list",     OPENS },
    { "rekey",    OPENS | COSTS | BIT(O_NEW_IMAGE) | BIT(O_NEW_CLICKS) | BIT(O_NEW_PASSPHRASE)
                  | BIT(O_NEW_PASSPHRASE_FD) | BIT(O_NO_PASSPHRASE) | BIT(O_BAKE) | BIT(O_NO_BAKE) },
    { "pictures", BIT(O_TO) },
    { "info",     0 },
    { "calibrate", BIT(O_SECONDS) | BIT(O_PASSES) | BIT(O_MOST) }
};

#define PHRASE_ROOM (PICLOCK_PASSPHRASE_MAX + 2)
#define TEXT_ROOM   4096

/* A picture as the command holds one: its hash and its size, the file it
 * came from where it came from one, and its bytes where they are held, to
 * go inside a locked file or because they were read out of one. */
typedef struct {
    uint8_t     hash[PICLOCK_HASH_BYTES];
    uint32_t    width, height;
    const char *path;
    uint8_t    *bytes;
    size_t      len;
} picture;

/* The clicks of one list of pictures: on each of them, or as one run for
 * all of them that is still to be dealt out. */
typedef struct {
    piclock_click on[PICTURES][PICLOCK_CLICKS_MAX + 1];
    size_t        count[PICTURES];
    piclock_click run[RUN_MOST + 1];
    size_t        run_count, groups[PICTURES], group_count;
    int           as_run;
} clicked;

/* Everything one run holds. It is wiped whole before the run returns, so
 * every click and passphrase is in here and nowhere else. */
typedef struct {
    const piclock_cli *world;
    int                verb;
    const char        *name;
    const char        *value[O_COUNT];
    int                given[O_COUNT];
    const char        *each[O_COUNT][PICTURES];
    size_t             times[O_COUNT];
    picture            shown[PICTURES], anew[PICTURES];
    size_t             shown_count, anew_count;
    clicked            clicks, new_clicks;
    piclock_click      again[PICLOCK_CLICKS_MAX + 1];
    piclock_picture    set_pictures[PICTURES], new_pictures[PICTURES];
    char               phrase[PHRASE_ROOM], new_phrase[PHRASE_ROOM], typed_again[PHRASE_ROOM];
    size_t             phrase_len, new_phrase_len;
    int                has_phrase, has_new_phrase;
    char               text[TEXT_ROOM];
} command;

/* ---- saying ---------------------------------------------------------------- */

/* What the command says of itself goes to standard error, begins with its
 * name, and is the status it ends with. */
static int ends(const command *c, int status, piclock_text *said)
{
    fputs("piclock: ", c->world->err);
    fwrite(said->text, 1, said->len, c->world->err);
    fputc('\n', c->world->err);
    piclock_text_free(said);
    return status;
}

static int says(const command *c, int status, const char *first, const char *second, const char *third)
{
    piclock_text said;

    piclock_text_begin(&said);
    piclock_text_add(&said, first);
    if (second)
        piclock_text_add(&said, second);
    if (third)
        piclock_text_add(&said, third);
    return ends(c, status, &said);
}

/* A sentence about a name the person gave: the name is shown with the bytes
 * a terminal would act on written out. */
static int says_of(const command *c, int status, const char *before, const char *name, const char *after)
{
    piclock_text said;

    piclock_text_begin(&said);
    piclock_text_add(&said, before);
    piclock_text_add_path(&said, name, strlen(name), 0);
    piclock_text_add(&said, after);
    return ends(c, status, &said);
}

static void written(const command *c, piclock_text *line)
{
    fwrite(line->text, 1, line->len, c->world->out);
    piclock_text_free(line);
}

/* The status for what the engine refused. */
static int status_of(int code)
{
    switch (code) {
    case PICLOCK_OK:
        return PICLOCK_EXIT_DONE;
    case PICLOCK_E_UNLOCK:
    case PICLOCK_E_CLICK_NUMBER:
    case PICLOCK_E_PASSPHRASE:
    case PICLOCK_E_PICTURES:
        return PICLOCK_EXIT_WRONG;
    case PICLOCK_E_DAMAGED:
    case PICLOCK_E_STREAM:
    case PICLOCK_E_ARCHIVE:
    case PICLOCK_E_FORMAT:
    case PICLOCK_E_VERSION:
    case PICLOCK_E_INSIDE:
        return PICLOCK_EXIT_DAMAGED;
    case PICLOCK_E_EXISTS:
    case PICLOCK_E_TREE:
    case PICLOCK_E_CHANGED:
    case PICLOCK_E_COLLISION:
    case PICLOCK_E_COST:
    case PICLOCK_E_RESTORED:
    case PICLOCK_E_BACKUP:
    case PICLOCK_E_CLICK_COUNT:
    case PICLOCK_E_CLICK_OUTSIDE:
    case PICLOCK_E_CLICK_PLACES:
    case PICLOCK_E_IMAGE:
    case PICLOCK_E_HOLDS:
    case PICLOCK_E_CLICKS_INSIDE:
    case PICLOCK_E_NAME:
    case PICLOCK_E_LINK:
        return PICLOCK_EXIT_REFUSED;
    case PICLOCK_E_FILE:
    case PICLOCK_E_MEMORY:
    case PICLOCK_E_RANDOM:
    case PICLOCK_E_VERIFY:
        return PICLOCK_EXIT_MACHINE;
    default:
        return PICLOCK_EXIT_USAGE;
    }
}

/* What the engine refused, said as the module says it, and the status. */
static int refused(const command *c, int code, int why, const piclock_report *report, piclock_notes *notes,
                   const char *source, const char *file, const char *to, unsigned long memory_kib)
{
    piclock_text said;

    piclock_text_begin(&said);
    piclock_refusal_says(&said, code, why, strerror(why), report, notes, source, file, to, memory_kib);
    piclock_notes_free(notes);
    return ends(c, status_of(code), &said);
}

/* ---- reading the command line ---------------------------------------------- */

/* A number as it is written here: 0, or a digit that is not 0 and up to
 * seven more. It is the engine's spelling of a click's number, and no other
 * number on a command line is written another way. */
static int whole(const char *text, uint32_t least, uint32_t most, uint32_t *out)
{
    size_t len = strlen(text), i;
    uint32_t value = 0;

    if (len < 1 || len > 8 || (len > 1 && text[0] == '0'))
        return 0;
    for (i = 0; i < len; i++) {
        if (text[i] < '0' || text[i] > '9')
            return 0;
        value = value * 10 + (uint32_t)(text[i] - '0');
    }
    if (value < least || value > most)
        return 0;
    *out = value;
    return 1;
}

static int parsed(command *c, int argc, const char *const *argv)
{
    const char *arg, *equals, *value;
    size_t name_len;
    int at, option, names = 0, only_names = 0;

    for (at = 1; at < argc; at++) {
        arg = argv[at];
        /* A dash by itself is a name: what is locked comes from standard
         * input, or what is unlocked goes to standard output. */
        if (only_names || arg[0] != '-' || arg[1] != '-') {
            if (!only_names && arg[0] == '-' && arg[1] != '\0')
                return says_of(c, PICLOCK_EXIT_USAGE, "unknown option: ", arg, ". piclock --help says more");
            names++;
            c->name = arg;
            continue;
        }
        if (arg[2] == '\0') {
            only_names = 1;
            continue;
        }
        equals   = strchr(arg + 2, '=');
        name_len = equals ? (size_t)(equals - (arg + 2)) : strlen(arg + 2);
        for (option = 0; option < O_COUNT; option++)
            if (strlen(options[option].name) == name_len && memcmp(options[option].name, arg + 2, name_len) == 0)
                break;
        if (option == O_COUNT || !(verbs[c->verb].takes & BIT(option)))
            return says_of(c, PICLOCK_EXIT_USAGE, "unknown option: ", arg, ". piclock --help says more");
        c->given[option] = 1;
        value = NULL;
        if (options[option].takes == ALONE) {
            if (equals)
                return says(c, PICLOCK_EXIT_USAGE, "--", options[option].name, " takes nothing after it");
        } else if (equals) {
            value = equals + 1;
        } else if (options[option].takes == VALUE) {
            if (at + 1 >= argc)
                return says(c, PICLOCK_EXIT_USAGE, "--", options[option].name, " needs something after it");
            value = argv[++at];
        }
        c->value[option] = value;
        if (options[option].many) {
            if (c->times[option] == PICTURES)
                return says(c, PICLOCK_EXIT_USAGE, "a file takes at most 8 pictures, and --", options[option].name, " was given more often");
            c->each[option][c->times[option]++] = value;
        }
    }
    /* calibrate is about the machine, and is given no name. */
    if (c->verb == V_CALIBRATE)
        return names ? says(c, PICLOCK_EXIT_USAGE, verbs[c->verb].name, " takes no name. ", more) : PICLOCK_EXIT_DONE;
    if (names != 1 || c->name[0] == '\0')
        return says(c, PICLOCK_EXIT_USAGE, verbs[c->verb].name,
                    names > 1 ? " takes one name, and was given more. " : " takes a name. ", more);
    if (c->verb == V_LOCK && !c->given[O_IMAGE])
        return says(c, PICLOCK_EXIT_USAGE, verbs[c->verb].name, " needs --image", NULL);
    if (c->given[O_CLICKS] && c->given[O_PICK])
        return says(c, PICLOCK_EXIT_USAGE, "--clicks gives the clicks and --pick asks for them: it is one or the other", NULL, NULL);
    if (c->given[O_BAKE] && c->given[O_NO_BAKE])
        return says(c, PICLOCK_EXIT_USAGE, "--bake puts the pictures inside and --no-bake takes them out: it is one or the other", NULL, NULL);
    if (c->given[O_ZOOM] && strcmp(c->value[O_ZOOM], "2") != 0 && strcmp(c->value[O_ZOOM], "4") != 0
        && strcmp(c->value[O_ZOOM], "8") != 0)
        return says(c, PICLOCK_EXIT_USAGE, "--zoom is 2, 4 or 8", NULL, NULL);
    return PICLOCK_EXIT_DONE;
}

/* The cost of a new header and the radius, as they were given. A cost that
 * was not given is a locked file's own. */
static int costed(const command *c, piclock_cost *cost, uint32_t *radius, int *radius_given)
{
    uint32_t number = 0;

    piclock_container_cost(cost);
    if (c->given[O_MEMORY]) {
        if (!whole(c->value[O_MEMORY], 8, 4096, &number))
            return says(c, PICLOCK_EXIT_USAGE, "--memory is a whole number from 8 to 4096, in MiB", NULL, NULL);
        cost->memory_kib = number * 1024;
    }
    if (c->given[O_PASSES]) {
        if (!whole(c->value[O_PASSES], 1, 64, &number))
            return says(c, PICLOCK_EXIT_USAGE, "--passes is a whole number from 1 to 64", NULL, NULL);
        cost->passes = number;
    }
    *radius_given = c->given[O_RADIUS];
    if (c->given[O_RADIUS] && !whole(c->value[O_RADIUS], 0, PICLOCK_RADIUS_TOP, radius))
        return says(c, PICLOCK_EXIT_USAGE, "--radius is a whole number from 0 to 29524", NULL, NULL);
    return PICLOCK_EXIT_DONE;
}

/* ---- the pictures ---------------------------------------------------------- */

/* A picture from its file: its hash and its size. Where hold is 1 its bytes
 * are kept as well, to go inside a locked file: the file is then read once,
 * and what is hashed is what is held. */
static int pictured(const command *c, const char *path, int hold, picture *out)
{
    piclock_image_reader reader;
    piclock_image_info info;
    piclock_text said;
    int code, why;

    memset(&info, 0, sizeof info);
    out->path = path;
    if (hold) {
        code = piclock_inside_file(path, &out->bytes, &out->len);
        why  = errno;
        if (code == PICLOCK_E_INSIDE)
            return says_of(c, PICLOCK_EXIT_REFUSED, "", path, " cannot go inside: a picture that does is 1 byte to 32 MiB");
        if (code == PICLOCK_E_CHANGED)
            return says_of(c, PICLOCK_EXIT_REFUSED, "", path, " changed while it was being read");
        if (code == PICLOCK_OK) {
            piclock_image_begin(&reader);
            piclock_image_feed(&reader, out->bytes, out->len);
            code = piclock_image_end(&reader, out->hash, &info);
        }
    } else {
        code = piclock_image_file(path, out->hash, &info);
        why  = errno;
    }
    if (code == PICLOCK_E_FILE) {
        piclock_text_begin(&said);
        piclock_text_add(&said, "cannot read ");
        piclock_text_add_path(&said, path, strlen(path), 0);
        piclock_text_add(&said, ": ");
        piclock_text_add(&said, strerror(why));
        return ends(c, PICLOCK_EXIT_REFUSED, &said);
    }
    if (code == PICLOCK_E_MEMORY)
        return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(code), NULL, NULL);
    if (code != PICLOCK_OK || !info.width || !info.height)
        return says_of(c, PICLOCK_EXIT_REFUSED, "the size of ", path,
                       " could not be read: it is not a PNG, a JPEG, a GIF, a BMP or a WebP");
    out->width  = info.width;
    out->height = info.height;
    return PICLOCK_EXIT_DONE;
}

/* A file that says nothing of itself: one that cannot be read, or that is
 * not a locked file, or not a whole one. */
static int not_a_file(const command *c, int code, int why)
{
    piclock_text said;

    piclock_text_begin(&said);
    if (code == PICLOCK_E_FILE) {
        piclock_text_add(&said, "cannot read ");
        piclock_text_add_path(&said, c->name, strlen(c->name), 0);
        piclock_text_add(&said, ": ");
        piclock_text_add(&said, strerror(why));
    } else {
        piclock_text_add_path(&said, c->name, strlen(c->name), 0);
        piclock_text_add(&said, ": ");
        piclock_text_add(&said, piclock_error_message(code));
    }
    return ends(c, status_of(code), &said);
}

/* The pictures a locked file has inside it, read out of it: to be shown by
 * a picker, to be written out, or to be kept by a rekey. Anyone who has the
 * file may have them. */
static int pictures_inside(const command *c, picture *into, size_t *count)
{
    piclock_image_reader reader;
    piclock_image_info info;
    uint8_t *bytes[PICTURES];
    size_t len[PICTURES], i;
    int code, why;

    code = piclock_pictures(c->name, NULL, 0, NULL, bytes, len, count);
    why  = errno;
    if (code != PICLOCK_OK)
        return not_a_file(c, code, why);
    for (i = 0; i < *count; i++) {
        memset(&info, 0, sizeof info);
        into[i].path  = NULL;
        into[i].bytes = bytes[i];
        into[i].len   = len[i];
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, bytes[i], len[i]);
        (void)piclock_image_end(&reader, into[i].hash, &info);
        into[i].width  = info.width;
        into[i].height = info.height;
    }
    return PICLOCK_EXIT_DONE;
}

static void pictures_free(picture *all)
{
    size_t i;

    for (i = 0; i < PICTURES; i++)
        if (all[i].bytes) {
            piclock_free(all[i].bytes);
            all[i].bytes = NULL;
        }
}

/* ---- the clicks ------------------------------------------------------------ */

static const char form[] = "clicks are x,y pairs with a colon between them, as 412,96:1310,540:88,901:960,333";

/* One more group of clicks at the end of a run: the clicks of one picture.
 * A run holds as many clicks as there is room for and counts all that came. */
static int run_more(command *c, clicked *into, const char *text, size_t len)
{
    size_t room = into->run_count < RUN_MOST + 1 ? RUN_MOST + 1 - into->run_count : 0, count = 0;
    piclock_click none;

    if (piclock_clicks_parse(text, len, room ? into->run + into->run_count : &none, room, &count) != PICLOCK_OK)
        return says(c, PICLOCK_EXIT_USAGE, form, NULL, NULL);
    into->groups[into->group_count++] = count;
    into->run_count += count;
    return PICLOCK_EXIT_DONE;
}

/* --clicks: pairs with a colon between them, once for each picture. A space
 * is not a colon here: the engine's own spelling has spaces, and one way to
 * write a thing is enough for a command line. */
static int clicks_named(command *c, const char *const *given, size_t times, clicked *into)
{
    size_t len, i, at;
    int status = PICLOCK_EXIT_DONE;

    for (at = 0; at < times && status == PICLOCK_EXIT_DONE; at++) {
        len = strlen(given[at]);
        if (len < 1 || len >= TEXT_ROOM)
            return says(c, PICLOCK_EXIT_USAGE, form, NULL, NULL);
        for (i = 0; i < len; i++) {
            if (given[at][i] == ' ')
                return says(c, PICLOCK_EXIT_USAGE, form, NULL, NULL);
            c->text[i] = given[at][i] == ':' ? ' ' : given[at][i];
        }
        status = run_more(c, into, c->text, len);
    }
    return status;
}

/* Standard input: a pair a line, and a line with nothing on it between the
 * clicks of two pictures. Each line is held to the form by itself, so that
 * the one that is wrong can be named by its number, which says nothing of
 * what was on it. */
static int clicks_read(command *c, clicked *into)
{
    piclock_click one[2];
    piclock_text said;
    size_t have, at = 0, end, line_len, lines = 0, pairs = 0, in_group = 0;
    const char *wrong = NULL;

    have = fread(c->text, 1, TEXT_ROOM, c->world->in);
    if (have == TEXT_ROOM)
        return says(c, PICLOCK_EXIT_USAGE, "more came from standard input than clicks could be", NULL, NULL);
    while (at < have && !wrong) {
        for (end = at; end < have && c->text[end] != '\n'; end++)
            ;
        line_len = end - at;
        if (line_len && c->text[at + line_len - 1] == '\r')
            line_len--;
        lines++;
        if (!line_len) {
            /* The end of one picture's clicks. */
            if (!in_group)
                wrong = " from standard input ends a picture that has no clicks";
            else
                into->groups[into->group_count++] = in_group;
            in_group = 0;
        } else if (into->group_count == PICTURES) {
            wrong = " from standard input begins a ninth picture, and a file takes eight";
        } else if (memchr(c->text + at, ' ', line_len)
                   || piclock_clicks_parse(c->text + at, line_len, one, 2, &pairs) != PICLOCK_OK || pairs != 1) {
            wrong = " from standard input is not a click: a click is x,y";
        } else {
            if (into->run_count <= RUN_MOST)
                into->run[into->run_count] = one[0];
            into->run_count++;
            in_group++;
        }
        at = end + 1;
    }
    piclock_wipe(one, sizeof one);
    if (wrong) {
        piclock_text_begin(&said);
        piclock_text_add(&said, "line ");
        piclock_text_add_number(&said, lines);
        piclock_text_add(&said, wrong);
        return ends(c, PICLOCK_EXIT_USAGE, &said);
    }
    if (in_group)
        into->groups[into->group_count++] = in_group;
    if (!into->run_count)
        return says(c, PICLOCK_EXIT_USAGE, "no clicks came from standard input. ", more, NULL);
    return PICLOCK_EXIT_DONE;
}

/* The clicks that came, dealt to the pictures they are for. They came for
 * each picture, or as one run for all of them where a file says how many
 * each takes. known is what the file says, or NULL where the clicks are
 * new. Where the file has its pictures inside a run is left as it is, for
 * the engine to deal. A run that is not as long as all the pictures take
 * together is given to the first of them, so that what the engine refuses
 * is the number of clicks. */
static int dealt(command *c, clicked *into, size_t pictures, const uint32_t *known, int inside)
{
    piclock_text said;
    size_t i, j, at = 0, all = 0, take;

    if (into->group_count == pictures) {
        /* No more of a group is held than a picture could take and one
         * over, and how many there were is what is counted. */
        for (i = 0; i < pictures; i++) {
            for (j = 0; j < into->groups[i] && j < PICLOCK_CLICKS_MAX + 1 && at + j < RUN_MOST + 1; j++)
                into->on[i][j] = into->run[at + j];
            into->count[i] = into->groups[i];
            at += into->groups[i];
        }
        return PICLOCK_EXIT_DONE;
    }
    if (into->group_count == 1 && known) {
        if (inside) {
            into->as_run = 1;
            return PICLOCK_EXIT_DONE;
        }
        for (i = 0; i < pictures; i++)
            all += known[i];
        for (i = 0; i < pictures; i++) {
            if (all == into->run_count) {
                memcpy(into->on[i], into->run + at, sizeof(piclock_click) * known[i]);
                into->count[i] = known[i];
                at += known[i];
            } else {
                take = !i && into->run_count < PICLOCK_CLICKS_MAX + 1 ? into->run_count : !i ? PICLOCK_CLICKS_MAX + 1 : 0;
                memcpy(into->on[i], into->run, sizeof(piclock_click) * take);
                into->count[i] = i ? 0 : into->run_count;
            }
        }
        return PICLOCK_EXIT_DONE;
    }
    /* Where a file says how many pictures it takes, clicks for another
     * number of them are an offer that does not open it. Where the clicks
     * are new it is the command line that does not agree with itself. */
    piclock_text_begin(&said);
    if (known) {
        piclock_text_add_path(&said, c->name, strlen(c->name), 0);
        piclock_text_add(&said, " takes ");
        piclock_text_add_number(&said, pictures);
        piclock_text_add(&said, pictures == 1 ? " picture, and clicks came for " : " pictures, and clicks came for ");
        piclock_text_add_number(&said, into->group_count);
    } else {
        piclock_text_add(&said, "clicks came for ");
        piclock_text_add_number(&said, into->group_count);
        piclock_text_add(&said, into->group_count == 1 ? " picture, and " : " pictures, and ");
        piclock_text_add_number(&said, pictures);
        piclock_text_add(&said, pictures == 1 ? " was named" : " were named");
    }
    piclock_text_add(&said, ": they are given once for each picture, in order");
    return ends(c, known ? PICLOCK_EXIT_WRONG : PICLOCK_EXIT_USAGE, &said);
}

/* One picture shown, and clicks asked for on it. which and of say which
 * picture of how many it is, where there are several. */
static int clicks_picked(command *c, const picture *on, int enrol, uint32_t radius, size_t known,
                         size_t which, size_t of, int again, const char *note,
                         piclock_click *clicks, size_t *count)
{
    piclock_cli_asked asked;
    piclock_text why;
    uint32_t zoom = 0;
    int status;

    if (!c->world->pick)
        return says(c, PICLOCK_EXIT_USAGE, "there is no picker here. ", without, NULL);
    if (c->given[O_ZOOM])
        (void)whole(c->value[O_ZOOM], 2, 8, &zoom);
    memset(&asked, 0, sizeof asked);
    asked.image  = on->path;
    asked.bytes  = on->path ? NULL : on->bytes;
    asked.len    = on->path ? 0 : on->len;
    asked.enrol  = enrol;
    asked.radius = radius;
    asked.count  = known;
    asked.marks  = c->given[O_MARKS];
    asked.zoom   = zoom;
    asked.which  = of > 1 ? which : 0;
    asked.of     = of > 1 ? of : 0;
    asked.again  = again;
    asked.least  = of > 1 ? 1 : 0;
    asked.note   = note;
    piclock_text_begin(&why);
    status = c->world->pick(c->world->pick_ctx, &asked, clicks, PICLOCK_CLICKS_MAX + 1, count, &why);
    if (status == PICLOCK_EXIT_DONE) {
        piclock_text_free(&why);
        return PICLOCK_EXIT_DONE;
    }
    if (status == PICLOCK_EXIT_REFUSED) {
        piclock_text_free(&why);
        return says(c, PICLOCK_EXIT_REFUSED, "the picker was closed before the clicks were made", NULL, NULL);
    }
    if (why.len)
        piclock_text_add(&why, ". ");
    else
        piclock_text_add(&why, "the picker could not ask for clicks. ");
    piclock_text_add(&why, without);
    return ends(c, PICLOCK_EXIT_USAGE, &why);
}

/* Clicks that are new, asked for at a picker. On one picture they are asked
 * for twice there and then. On several, every picture is shown in turn and
 * then every picture again: the order is part of what is to be remembered,
 * so it is rehearsed with the places. The second time each click must fall
 * within its picture's radius of the first, and where one does not the
 * whole is begun again. */
static int clicks_new(command *c, const picture *on, size_t pictures, const uint32_t *radius, clicked *into)
{
    const char *note = NULL;
    size_t i, j, got = 0;
    int64_t dx, dy;
    int status = PICLOCK_EXIT_DONE, same = 0;

    if (pictures == 1)
        return clicks_picked(c, on, 1, radius[0], 0, 0, 0, 0, NULL, into->on[0], &into->count[0]);
    while (status == PICLOCK_EXIT_DONE && !same) {
        for (i = 0; i < pictures && status == PICLOCK_EXIT_DONE; i++)
            status = clicks_picked(c, on + i, 0, radius[i], 0, i + 1, pictures, 0, i ? NULL : note,
                                   into->on[i], &into->count[i]);
        same = 1;
        for (i = 0; i < pictures && status == PICLOCK_EXIT_DONE && same; i++) {
            status = clicks_picked(c, on + i, 0, radius[i], into->count[i], i + 1, pictures, 1, NULL, c->again, &got);
            for (j = 0; status == PICLOCK_EXIT_DONE && j < into->count[i] && j < PICLOCK_CLICKS_MAX; j++) {
                dx = c->again[j].x - into->on[i][j].x;
                dy = c->again[j].y - into->on[i][j].y;
                if (got != into->count[i] || dx < -(int64_t)radius[i] || dx > (int64_t)radius[i]
                    || dy < -(int64_t)radius[i] || dy > (int64_t)radius[i])
                    same = 0;
            }
        }
        piclock_wipe(c->again, sizeof c->again);
        note = "those were not the same clicks, so begin again";
    }
    return status;
}

/* Clicks from the first place there are any: the command line, a picker
 * that was asked for by name, standard input when no person is at it and it
 * is not what is being locked, and a picker when one is. known is how many
 * clicks each picture takes and with what radius, where a file says. */
static int clicks_from(command *c, const picture *on, size_t pictures, const uint32_t *radius,
                       const uint32_t *known, int inside, int stdin_taken, clicked *into)
{
    size_t i;
    int status = PICLOCK_EXIT_DONE;

    if (c->given[O_CLICKS]) {
        if (c->world->in_is_terminal)
            fputs("piclock: --clicks leaves the clicks in the shell's history, and anyone on this machine can see them in the list of what is running\n",
                  c->world->err);
        status = clicks_named(c, c->each[O_CLICKS], c->times[O_CLICKS], into);
        return status == PICLOCK_EXIT_DONE ? dealt(c, into, pictures, known, inside) : status;
    }
    if (!c->given[O_PICK] && !c->world->in_is_terminal && !stdin_taken) {
        status = clicks_read(c, into);
        return status == PICLOCK_EXIT_DONE ? dealt(c, into, pictures, known, inside) : status;
    }
    if (!known)
        return clicks_new(c, on, pictures, radius, into);
    for (i = 0; i < pictures && status == PICLOCK_EXIT_DONE; i++)
        status = clicks_picked(c, on + i, 0, radius[i], known[i], i + 1, pictures, 0, NULL, into->on[i], &into->count[i]);
    return status;
}

/* ---- a passphrase ---------------------------------------------------------- */

static int phrase_from(command *c, int typed, int from_fd, int twice, const char *prompt,
                       char *buf, size_t *len, int *has)
{
    uint32_t fd = 0;
    size_t again_len = 0;
    int answer;

    *has = 0;
    *len = 0;
    if (!c->given[typed] && !c->given[from_fd])
        return PICLOCK_EXIT_DONE;
    if (c->given[typed] && c->given[from_fd])
        return says(c, PICLOCK_EXIT_USAGE, "--", options[typed].name, " and a descriptor are two ways to give one passphrase");
    if (c->given[from_fd]) {
        if (!whole(c->value[from_fd], 0, 99999999, &fd))
            return says(c, PICLOCK_EXIT_USAGE, "--", options[from_fd].name, " is the number of a descriptor that is open");
        answer = piclock_terminal_line((int)fd, buf, PHRASE_ROOM, len);
        if (answer == PICLOCK_TYPED_NO_TERMINAL || answer == PICLOCK_TYPED_ENDED)
            return says(c, PICLOCK_EXIT_USAGE, "--", options[from_fd].name, ": there was nothing to read on that descriptor");
    } else {
        if (!c->world->typed)
            return says(c, PICLOCK_EXIT_USAGE, "a passphrase cannot be typed unseen here. --passphrase-fd N reads one from a descriptor", NULL, NULL);
        answer = c->world->typed(c->world->typed_ctx, prompt, buf, PHRASE_ROOM, len);
        if (answer == PICLOCK_TYPED_OK && twice) {
            answer = c->world->typed(c->world->typed_ctx, "The same again: ", c->typed_again, PHRASE_ROOM, &again_len);
            if (answer == PICLOCK_TYPED_OK && (again_len != *len || !piclock_equal(c->typed_again, buf, again_len)))
                return says(c, PICLOCK_EXIT_REFUSED, "the two were not the same", NULL, NULL);
        }
        if (answer == PICLOCK_TYPED_NO_TERMINAL)
            return says(c, PICLOCK_EXIT_USAGE, "there is no terminal to type a passphrase at. --passphrase-fd N reads one from a descriptor", NULL, NULL);
        if (answer == PICLOCK_TYPED_ENDED || answer == PICLOCK_TYPED_STOPPED)
            return says(c, PICLOCK_EXIT_REFUSED, "no passphrase was typed", NULL, NULL);
    }
    if (answer == PICLOCK_TYPED_TOO_LONG || *len < 1 || *len > PICLOCK_PASSPHRASE_MAX)
        return says(c, PICLOCK_EXIT_USAGE, "a passphrase is 1 to 1024 bytes", NULL, NULL);
    *has = 1;
    return PICLOCK_EXIT_DONE;
}

/* ---- names ----------------------------------------------------------------- */

/* A name with something after it, in memory of its own. */
static char *joined_name(const char *name, size_t len, const char *after)
{
    size_t more_len = strlen(after);
    char *made = (char *)malloc(len + more_len + 1);

    if (made) {
        memcpy(made, name, len);
        memcpy(made + len, after, more_len + 1);
    }
    return made;
}

/* Where the last part of a path starts, once the slashes at its end are
 * left off, and how long the path then is. */
static size_t last_part(const char *path, size_t *len)
{
    size_t at;

    *len = strlen(path);
    while (*len && path[*len - 1] == '/')
        (*len)--;
    for (at = *len; at && path[at - 1] != '/'; at--)
        ;
    return at;
}

/* ---- the seven ------------------------------------------------------------- */

/* A list of pictures and their clicks, as the engine takes one. radius is
 * read where a file is made. Where the pictures are the file's own and the
 * clicks came as one run, the run is handed over to be dealt out. */
static void set_of(const picture *shown, size_t pictures, const clicked *with, const uint32_t *radius,
                   int inside, const char *phrase, size_t phrase_len, int has_phrase,
                   piclock_picture *made, piclock_set *out)
{
    size_t i;

    memset(out, 0, sizeof *out);
    for (i = 0; i < pictures; i++) {
        memset(made + i, 0, sizeof made[i]);
        made[i].image_hash = shown[i].hash;
        made[i].clicks     = with->on[i];
        made[i].count      = with->count[i];
        made[i].radius     = radius ? radius[i] : 0;
        made[i].width      = shown[i].width ? shown[i].width : 1;
        made[i].height     = shown[i].height ? shown[i].height : 1;
        made[i].inside     = inside && shown[i].bytes ? (uint32_t)shown[i].len : 0;
    }
    out->pictures       = made;
    out->count          = pictures;
    out->passphrase     = has_phrase ? (const uint8_t *)phrase : NULL;
    out->passphrase_len = has_phrase ? phrase_len : 0;
    out->holds          = PICLOCK_HOLDS_ANY;
    out->inside         = inside;
    if (with->as_run) {
        made[0].clicks = with->run;
        made[0].count  = with->run_count;
        out->count     = 1;
        out->run       = 1;
    }
}

/* What a person is told of the pictures a file was just given. Kept outside
 * they are theirs to keep, each as it is and all in their order. Put inside
 * they are no secret, and that is said every time. */
static void kept(const command *c, const picture *shown, size_t pictures, int inside, int has_phrase, const char *file)
{
    piclock_text said;
    size_t i;

    piclock_text_begin(&said);
    if (inside) {
        piclock_text_add(&said, pictures == 1 ? "the picture is inside " : "the pictures are inside ");
        piclock_text_add_path(&said, file, strlen(file), 0);
        piclock_text_add(&said, pictures == 1 ? ": anyone who has that file can see it, and "
                                              : ": anyone who has that file can see them, and ");
        piclock_text_add(&said, has_phrase ? "the clicks and the passphrase are all that keep it shut"
                                           : "the clicks are all that keep it shut");
    } else if (pictures == 1) {
        piclock_text_add(&said, "keep ");
        piclock_text_add_path(&said, shown[0].path, strlen(shown[0].path), 0);
        piclock_text_add(&said, " exactly as it is. The same picture saved again, resized or stripped of its metadata will never open ");
        piclock_text_add_path(&said, file, strlen(file), 0);
    } else {
        piclock_text_add(&said, "keep the ");
        piclock_text_add_number(&said, pictures);
        piclock_text_add(&said, " pictures exactly as they are, and their order: ");
        for (i = 0; i < pictures; i++) {
            if (i)
                piclock_text_add(&said, ", then ");
            piclock_text_add_path(&said, shown[i].path, strlen(shown[i].path), 0);
        }
        piclock_text_add(&said, ". A picture saved again, resized or stripped of its metadata will never open ");
        piclock_text_add_path(&said, file, strlen(file), 0);
    }
    (void)ends(c, PICLOCK_EXIT_DONE, &said);
}

/* How much was locked, unlocked or read, in words for what it is. */
static void amount(piclock_text *line, const piclock_report *report)
{
    if (report->holds == PICLOCK_HOLDS_DIRECTORY) {
        piclock_text_add_number(line, report->records);
        piclock_text_add(line, " entries, ");
    } else if (report->holds == PICLOCK_HOLDS_FILE) {
        piclock_text_add(line, "one file, ");
    }
    piclock_text_add_number(line, report->bytes);
    piclock_text_add(line, " bytes");
}

/* All of standard input, to be locked: no more of it than may be locked
 * from memory, and one byte over is read so that more can be told from
 * that much. NULL where there is no memory. */
static uint8_t *all_of(FILE *in, size_t *len)
{
    size_t room = 65536, got;
    uint8_t *held = (uint8_t *)malloc(room), *grown;

    *len = 0;
    while (held && *len <= PICLOCK_BYTES_MAX) {
        if (*len == room) {
            grown = (uint8_t *)malloc(room * 2);
            if (grown)
                memcpy(grown, held, *len);
            piclock_wipe(held, room);
            free(held);
            held  = grown;
            room *= 2;
            continue;
        }
        got = fread(held + *len, 1, room - *len, in);
        if (!got)
            break;
        *len += got;
    }
    return held;
}

static int lock_it(command *c)
{
    piclock_lock_options how;
    piclock_report report;
    piclock_notes notes;
    piclock_what what;
    piclock_set set;
    piclock_cost cost;
    piclock_text line;
    const uint8_t *inside[PICTURES];
    uint32_t radius[PICTURES] = { 0 }, given_radius = 0;
    size_t len, last, i, pictures = c->times[O_IMAGE], taken_len = 0;
    uint8_t *taken = NULL;
    char *made = NULL;
    const char *to = c->value[O_TO];
    int status, radius_given = 0, code, why, bake = c->given[O_BAKE], from_input = strcmp(c->name, "-") == 0;

    memset(&what, 0, sizeof what);
    status = costed(c, &cost, &given_radius, &radius_given);
    if (status == PICLOCK_EXIT_DONE && from_input && !c->given[O_TO])
        return says(c, PICLOCK_EXIT_USAGE, "lock - takes what it locks from standard input, and needs --to FILE", NULL, NULL);
    if (status == PICLOCK_EXIT_DONE && radius_given && pictures > 1)
        return says(c, PICLOCK_EXIT_USAGE, "--radius is for one picture: each picture of several has its own, from its size", NULL, NULL);
    if (status == PICLOCK_EXIT_DONE && !c->given[O_TO]) {
        last = last_part(c->name, &len);
        if (!len || (len - last == 1 && c->name[last] == '.')
            || (len - last == 2 && c->name[last] == '.' && c->name[last + 1] == '.'))
            return says_of(c, PICLOCK_EXIT_USAGE, "", c->name, " has no name to put .plock after: say which file with --to");
        made = joined_name(c->name, len, ".plock");
        if (!made)
            return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
        to = made;
    }
    if (status == PICLOCK_EXIT_DONE) {
        what.holds = from_input ? PICLOCK_HOLDS_BYTES : piclock_kind_of(c->name);
        what.path  = from_input ? NULL : c->name;
        if (c->given[O_REMOVE] && what.holds != PICLOCK_HOLDS_DIRECTORY)
            status = says(c, PICLOCK_EXIT_USAGE, "--remove is for a directory", NULL, NULL);
    }
    for (i = 0; i < pictures && status == PICLOCK_EXIT_DONE; i++) {
        status = pictured(c, c->each[O_IMAGE][i], bake, c->shown + i);
        radius[i] = radius_given ? given_radius : piclock_clicks_default_radius(c->shown[i].width, c->shown[i].height);
        inside[i] = c->shown[i].bytes;
    }
    if (status == PICLOCK_EXIT_DONE)
        status = clicks_from(c, c->shown, pictures, radius, NULL, 0, from_input, &c->clicks);
    if (status == PICLOCK_EXIT_DONE)
        status = phrase_from(c, O_PASSPHRASE, O_PASSPHRASE_FD, 1, "Passphrase: ", c->phrase, &c->phrase_len, &c->has_phrase);
    if (status == PICLOCK_EXIT_DONE && from_input) {
        taken = all_of(c->world->in, &taken_len);
        if (!taken)
            status = says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
        else if (taken_len > PICLOCK_BYTES_MAX)
            status = says(c, PICLOCK_EXIT_REFUSED, "more than 64 MiB came from standard input, and that is the most that is locked from it", NULL, NULL);
        what.bytes = taken;
        what.len   = taken_len;
    }
    if (status == PICLOCK_EXIT_DONE) {
        /* With its pictures inside and no passphrase, the clicks are all
         * that keep a file shut, and it asks for more memory unless it was
         * told how much. */
        if (bake && !c->has_phrase && !c->given[O_MEMORY])
            cost.memory_kib = PICLOCK_INSIDE_MEMORY_KIB;
        set_of(c->shown, pictures, &c->clicks, radius, bake, c->phrase, c->phrase_len, c->has_phrase, c->set_pictures, &set);
        piclock_notes_begin(&notes);
        how.note     = piclock_notes_note;
        how.note_ctx = &notes;
        how.remove   = c->given[O_REMOVE];
        code = piclock_lock_set(&what, to, &set, bake ? inside : NULL, &cost, NULL, &how, NULL, NULL, &report);
        why  = errno;
        if (code == PICLOCK_E_ARGUMENT && what.holds == PICLOCK_HOLDS_FILE
            && !piclock_name_fits((const uint8_t *)piclock_name_of(c->name, &len), len)) {
            piclock_notes_free(&notes);
            status = says_of(c, PICLOCK_EXIT_REFUSED, "", c->name, " has a name that cannot be kept: a name is 1 to 255 bytes");
        } else if (code == PICLOCK_E_ARGUMENT) {
            piclock_notes_free(&notes);
            status = says(c, PICLOCK_EXIT_USAGE, radii, NULL, NULL);
        } else if (code == PICLOCK_E_INSIDE) {
            piclock_notes_free(&notes);
            status = says(c, PICLOCK_EXIT_REFUSED, "the pictures that go inside are at most 64 MiB together", NULL, NULL);
        } else if (code == PICLOCK_E_CLICK_COUNT && pictures > 1) {
            piclock_notes_free(&notes);
            status = says(c, PICLOCK_EXIT_REFUSED, "several pictures take at least 4 clicks in all, and each picture 1 to 16", NULL, NULL);
        } else if (code != PICLOCK_OK) {
            status = refused(c, code, why, &report, &notes, from_input ? NULL : c->name, NULL, to, cost.memory_kib);
        } else {
            piclock_text_begin(&line);
            piclock_text_add_path(&line, to, strlen(to), 1);
            piclock_text_add(&line, ": locked. ");
            amount(&line, &report);
            piclock_text_add(&line, ", ");
            piclock_text_add_number(&line, report.length);
            piclock_text_add(&line, " bytes long\n");
            for (i = 0; i < notes.count; i++) {
                piclock_text_add(&line, "  ");
                piclock_text_add(&line, piclock_note_kind(notes.list[i].kind));
                piclock_text_add(&line, ": ");
                piclock_text_add_path(&line, notes.list[i].path, notes.list[i].len, 1);
                piclock_text_add(&line, "\n");
            }
            if (c->given[O_REMOVE]) {
                piclock_text_add(&line, "  ");
                piclock_text_add_number(&line, report.removed);
                piclock_text_add(&line, " removed, ");
                piclock_text_add_number(&line, report.kept);
                piclock_text_add(&line, " kept\n");
            }
            written(c, &line);
            piclock_notes_free(&notes);
            kept(c, c->shown, pictures, bake, c->has_phrase, to);
        }
    }
    if (taken) {
        piclock_wipe(taken, taken_len);
        free(taken);
    }
    free(made);
    return status;
}

/* What every command that opens a file does first. The file is asked what
 * it says of itself before the person is asked for anything: a file that is
 * not a locked file should be told of at once, and a picker has to know how
 * many pictures there are, how many clicks to wait for on each and how
 * closely to look, which is as closely as when the clicks were first made.
 * Where the file has its pictures inside they are read out of it for a
 * picker to show, and it takes no --image. */
static int opened(command *c, piclock_front_info *info)
{
    piclock_text said;
    uint64_t length = 0;
    size_t i;
    int code, why, status = PICLOCK_EXIT_DONE, picking;

    code = piclock_info_set(c->name, NULL, 0, NULL, info, &length);
    why  = errno;
    if (code != PICLOCK_OK)
        return not_a_file(c, code, why);
    c->shown_count = info->pictures;
    if (info->inside && c->given[O_IMAGE])
        return says_of(c, PICLOCK_EXIT_WRONG, "", c->name, " has its pictures inside it, and takes no --image");
    if (!info->inside && !c->given[O_IMAGE])
        return says(c, PICLOCK_EXIT_USAGE, verbs[c->verb].name, " needs --image", NULL);
    if (!info->inside && c->times[O_IMAGE] != info->pictures) {
        piclock_text_begin(&said);
        piclock_text_add_path(&said, c->name, strlen(c->name), 0);
        piclock_text_add(&said, " takes ");
        piclock_text_add_number(&said, info->pictures);
        piclock_text_add(&said, info->pictures == 1 ? " picture, and " : " pictures, and ");
        piclock_text_add_number(&said, c->times[O_IMAGE]);
        piclock_text_add(&said, c->times[O_IMAGE] == 1 ? " was given: --image once for each, in order"
                                                       : " were given: --image once for each, in order");
        return ends(c, PICLOCK_EXIT_WRONG, &said);
    }
    for (i = 0; !info->inside && i < info->pictures && status == PICLOCK_EXIT_DONE; i++)
        status = pictured(c, c->each[O_IMAGE][i], 0, c->shown + i);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    if (info->passphrase && !c->given[O_PASSPHRASE] && !c->given[O_PASSPHRASE_FD])
        return says_of(c, PICLOCK_EXIT_WRONG, "", c->name, " expects a passphrase as well: --passphrase, or --passphrase-fd N");
    if (!info->passphrase && (c->given[O_PASSPHRASE] || c->given[O_PASSPHRASE_FD]))
        return says_of(c, PICLOCK_EXIT_WRONG, "", c->name, " expects no passphrase");
    picking = !c->given[O_CLICKS] && (c->given[O_PICK] || c->world->in_is_terminal);
    if (info->inside && picking)
        status = pictures_inside(c, c->shown, &c->shown_count);
    if (status == PICLOCK_EXIT_DONE)
        status = clicks_from(c, c->shown, info->pictures, info->radius, info->clicks, info->inside, 0, &c->clicks);
    if (status == PICLOCK_EXIT_DONE)
        status = phrase_from(c, O_PASSPHRASE, O_PASSPHRASE_FD, 0, "Passphrase: ", c->phrase, &c->phrase_len, &c->has_phrase);
    return status;
}

static void counted(const command *c, const char *name, const char *before, const piclock_report *report)
{
    piclock_text line;

    piclock_text_begin(&line);
    piclock_text_add_path(&line, name, strlen(name), 1);
    piclock_text_add(&line, before);
    amount(&line, report);
    piclock_text_add(&line, "\n");
    written(c, &line);
}

static int unlock_it(command *c)
{
    piclock_front_info info;
    piclock_report report;
    piclock_notes notes;
    piclock_text said;
    piclock_set set;
    size_t len = strlen(c->name), bytes_len = 0;
    uint8_t *bytes = NULL;
    char *made = NULL, *under = NULL;
    const char *to = c->value[O_TO];
    int status = PICLOCK_EXIT_DONE, code, why, to_output = c->given[O_TO] && strcmp(to, "-") == 0, beside;

    /* One file that keeps its name is made under it, beside the locked
     * file, and the locked file says to anyone that it is such a file. */
    beside = !c->given[O_TO] && piclock_info_set(c->name, NULL, 0, NULL, &info, NULL) == PICLOCK_OK
          && info.holds == PICLOCK_HOLDS_FILE && info.named;
    if (!c->given[O_TO] && !beside) {
        if (len < 6 || strcmp(c->name + len - 6, ".plock") != 0)
            return says_of(c, PICLOCK_EXIT_USAGE, "", c->name, " does not end in .plock: say which directory with --to");
        if (len == 6 || c->name[len - 7] == '/')
            return says_of(c, PICLOCK_EXIT_USAGE, "", c->name, " has no name before its .plock: say which directory with --to");
        made = joined_name(c->name, len - 6, "");
        if (!made)
            return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
        to = made;
    }
    status = opened(c, &info);
    if (status == PICLOCK_EXIT_DONE && to_output && info.holds != PICLOCK_HOLDS_BYTES)
        status = says_of(c, PICLOCK_EXIT_REFUSED, "", c->name,
                         info.holds == PICLOCK_HOLDS_FILE ? " holds one file, and only bytes go to standard output: say where it goes with --to"
                                                          : " holds a directory, and only bytes go to standard output: say where it goes with --to");
    if (status == PICLOCK_EXIT_DONE) {
        set_of(c->shown, info.pictures, &c->clicks, NULL, info.inside, c->phrase, c->phrase_len, c->has_phrase, c->set_pictures, &set);
        piclock_notes_begin(&notes);
        if (to_output) {
            set.holds = PICLOCK_HOLDS_BYTES;
            code = piclock_unlock_set(c->name, NULL, 0, NULL, &set, NULL, piclock_notes_note, &notes, &bytes, &bytes_len, &report);
        } else if (beside) {
            code = piclock_unlock_beside(c->name, &set, NULL, piclock_notes_note, &notes, &report);
        } else {
            code = piclock_unlock_set(c->name, NULL, 0, to, &set, NULL, piclock_notes_note, &notes, NULL, NULL, &report);
        }
        why = errno;
        /* A file made under its own name is spoken of by the path that
         * makes. */
        if (report.into) {
            under = beside ? piclock_path_beside(c->name, report.name, report.name_len)
                           : piclock_path_under(to, report.name, report.name_len);
            if (!under) {
                piclock_notes_free(&notes);
                free(made);
                return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
            }
            to = under;
        }
        if (code != PICLOCK_OK) {
            status = refused(c, code, why, &report, &notes, NULL, c->name, to, 0);
        } else if (to_output) {
            piclock_notes_free(&notes);
            fwrite(bytes, 1, bytes_len, c->world->out);
            piclock_wipe(bytes, bytes_len);
            piclock_free(bytes);
        } else {
            counted(c, to, ": ", &report);
            if (report.times) {
                piclock_text_begin(&said);
                piclock_times_say(&said, &report, &notes);
                (void)ends(c, PICLOCK_EXIT_DONE, &said);
            }
            piclock_notes_free(&notes);
        }
    }
    if (under)
        piclock_free(under);
    free(made);
    return status;
}

static int carried_entry(void *ctx, const piclock_tree_entry *e)
{
    return piclock_portable_entry((piclock_portable *)ctx, e);
}

/* With --portable every entry is also looked at for what another system
 * would not take as it is. What is found is kept until the whole file has
 * proved sound, and is then said, a line for each, after the line that says
 * so. */
static int verify_it(command *c)
{
    static const piclock_tree_events looked = { carried_entry, NULL, NULL };
    piclock_front_info info;
    piclock_report report;
    piclock_notes notes;
    piclock_carried found;
    piclock_portable *carried = NULL;
    piclock_text line;
    piclock_set set;
    size_t i;
    int status, code, why;

    status = opened(c, &info);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    set_of(c->shown, info.pictures, &c->clicks, NULL, info.inside, c->phrase, c->phrase_len, c->has_phrase, c->set_pictures, &set);
    piclock_notes_begin(&notes);
    piclock_carried_begin(&found);
    if (c->given[O_PORTABLE] && piclock_portable_begin(&carried, piclock_carried_note, &found) != PICLOCK_OK)
        return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
    code = piclock_verify_set(c->name, NULL, 0, &set, NULL, carried ? &looked : NULL, carried, &report);
    why  = errno;
    if (code == PICLOCK_OK && carried)
        code = piclock_portable_end(carried, NULL);
    /* One file is in no tree: it has a time, and the name it kept. */
    if (code == PICLOCK_OK && carried && report.holds == PICLOCK_HOLDS_FILE)
        code = piclock_portable_file(report.name, report.name_len, report.seconds, piclock_carried_note, &found);
    if (carried)
        piclock_portable_free(carried);
    if (code != PICLOCK_OK) {
        piclock_carried_free(&found);
        return refused(c, code, why, &report, &notes, NULL, c->name, NULL, 0);
    }
    counted(c, c->name, ": sound. ", &report);
    if (found.count || found.lost) {
        piclock_text_begin(&line);
        for (i = 0; i < found.count; i++) {
            piclock_text_add(&line, "  ");
            piclock_carry_says(&line, found.list + i);
            piclock_text_add(&line, "\n");
        }
        written(c, &line);
        piclock_text_begin(&line);
        piclock_text_add_path(&line, c->name, strlen(c->name), 0);
        piclock_text_add(&line, " holds ");
        piclock_text_add_number(&line, found.count + found.lost);
        piclock_text_add(&line, found.count + found.lost == 1 ? " thing that another system would not take as it is"
                                                              : " things that another system would not take as they are");
        piclock_carried_free(&found);
        return ends(c, PICLOCK_EXIT_REFUSED, &line);
    }
    return PICLOCK_EXIT_DONE;
}

/* One entry of a list, kept until the whole file has proved sound: an entry
 * is told as its chunk does, and a list of a file that turns out to be cut
 * short would not be a list of it. */
typedef struct {
    int      type;
    uint32_t mode;
    int64_t  seconds;
    uint64_t size;
    uint8_t *path, *target;
    size_t   path_len, target_len;
} listed;

typedef struct {
    listed *all;
    size_t  count, room;
} listing;

static uint8_t *copied(const uint8_t *bytes, size_t len)
{
    uint8_t *made = (uint8_t *)malloc(len ? len : 1);

    if (made && len)
        memcpy(made, bytes, len);
    return made;
}

static int listing_entry(void *ctx, const piclock_tree_entry *e)
{
    listing *l = (listing *)ctx;
    listed *grown, *one;

    if (l->count == l->room) {
        grown = (listed *)realloc(l->all, (l->room * 2 + 64) * sizeof *grown);
        if (!grown)
            return PICLOCK_E_MEMORY;
        l->all  = grown;
        l->room = l->room * 2 + 64;
    }
    one = l->all + l->count;
    one->type       = e->type;
    one->mode       = e->mode;
    one->seconds    = e->seconds;
    one->size       = e->size;
    one->path_len   = e->path_len;
    one->target_len = e->type == PICLOCK_TREE_LINK ? e->target_len : 0;
    one->path       = copied(e->path, e->path_len);
    one->target     = copied(e->target, one->target_len);
    l->count++;
    return one->path && one->target ? PICLOCK_OK : PICLOCK_E_MEMORY;
}

static void listing_free(listing *l)
{
    size_t i;

    for (i = 0; i < l->count; i++) {
        free(l->all[i].path);
        free(l->all[i].target);
    }
    free(l->all);
    l->all   = NULL;
    l->count = l->room = 0;
}

static void padded(piclock_text *line, uint64_t value, size_t width)
{
    uint64_t rest = value;
    size_t digits = 1;

    for (rest /= 10; rest; rest /= 10)
        digits++;
    for (; digits < width; digits++)
        piclock_text_add(line, "0");
    piclock_text_add_number(line, value);
}

/* When something was last modified, as a day and a time at Greenwich. The
 * day is worked out here, for any number of seconds a file can hold: the C
 * library's own way stops where its idea of time does. */
static void moment(piclock_text *line, int64_t seconds)
{
    int64_t days = seconds / 86400, rest = seconds % 86400, era, year;
    uint64_t day_of_era, year_of_era, day_of_year, month_part, month;

    if (rest < 0) {
        rest += 86400;
        days--;
    }
    days += 719468;
    era = (days >= 0 ? days : days - 146096) / 146097;
    day_of_era  = (uint64_t)(days - era * 146097);
    year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36524 - day_of_era / 146096) / 365;
    day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    month_part  = (5 * day_of_year + 2) / 153;
    month       = month_part < 10 ? month_part + 3 : month_part - 9;
    year        = (int64_t)year_of_era + era * 400 + (month <= 2 ? 1 : 0);
    if (year < 0) {
        piclock_text_add(line, "-");
        year = -year;
    }
    padded(line, (uint64_t)year, 4);
    piclock_text_add(line, "-");
    padded(line, month, 2);
    piclock_text_add(line, "-");
    padded(line, day_of_year - (153 * month_part + 2) / 5 + 1, 2);
    piclock_text_add(line, "T");
    padded(line, (uint64_t)rest / 3600, 2);
    piclock_text_add(line, ":");
    padded(line, (uint64_t)rest % 3600 / 60, 2);
    piclock_text_add(line, ":");
    padded(line, (uint64_t)rest % 60, 2);
    piclock_text_add(line, "Z");
}

/* One line of a list: what it is, its mode, its size, when it was last
 * changed, and its name. Bytes have a size and nothing else. */
static void listed_line(const command *c, char kind, int has_mode, uint32_t mode_bits, uint64_t size, int64_t seconds,
                        const uint8_t *path, size_t path_len, const uint8_t *target, size_t target_len)
{
    piclock_text line;
    char mode[4];

    piclock_text_begin(&line);
    piclock_text_add_bytes(&line, &kind, 1);
    piclock_text_add(&line, " ");
    if (has_mode) {
        mode[0] = (char)('0' + ((mode_bits >> 9) & 7));
        mode[1] = (char)('0' + ((mode_bits >> 6) & 7));
        mode[2] = (char)('0' + ((mode_bits >> 3) & 7));
        mode[3] = (char)('0' + (mode_bits & 7));
        piclock_text_add_bytes(&line, mode, sizeof mode);
    } else {
        piclock_text_add(&line, "----");
    }
    piclock_text_add(&line, " ");
    piclock_text_add_number(&line, size);
    piclock_text_add(&line, " ");
    if (has_mode)
        moment(&line, seconds);
    else
        piclock_text_add(&line, "-");
    piclock_text_add(&line, " ");
    if (path_len)
        piclock_text_add_path(&line, path, path_len, 1);
    else
        piclock_text_add(&line, ".");
    if (target) {
        piclock_text_add(&line, " -> ");
        piclock_text_add_path(&line, target, target_len, 1);
    }
    piclock_text_add(&line, "\n");
    written(c, &line);
}

static int list_it(command *c)
{
    static const piclock_tree_events told = { listing_entry, NULL, NULL };
    piclock_front_info info;
    piclock_report report;
    piclock_notes notes;
    piclock_set set;
    listing all = { NULL, 0, 0 };
    size_t i;
    int status, code, why;

    status = opened(c, &info);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    set_of(c->shown, info.pictures, &c->clicks, NULL, info.inside, c->phrase, c->phrase_len, c->has_phrase, c->set_pictures, &set);
    piclock_notes_begin(&notes);
    code = piclock_verify_set(c->name, NULL, 0, &set, NULL, &told, &all, &report);
    why  = errno;
    if (code != PICLOCK_OK) {
        listing_free(&all);
        return refused(c, code, why, &report, &notes, NULL, c->name, NULL, 0);
    }
    /* One file, and bytes, are one line: a file by the name it kept, or by
     * none. */
    if (report.holds == PICLOCK_HOLDS_FILE)
        listed_line(c, 'f', 1, report.mode, report.bytes, report.seconds, report.name, report.name_len, NULL, 0);
    else if (report.holds == PICLOCK_HOLDS_BYTES)
        listed_line(c, 'b', 0, 0, report.bytes, 0, NULL, 0, NULL, 0);
    for (i = 0; i < all.count; i++) {
        const listed *one = all.all + i;

        listed_line(c, one->type == PICLOCK_TREE_DIRECTORY ? 'd' : one->type == PICLOCK_TREE_FILE ? 'f' : 'l', 1,
                    one->mode, one->size, one->seconds, one->path, one->path_len,
                    one->type == PICLOCK_TREE_LINK ? one->target : NULL, one->target_len);
    }
    listing_free(&all);
    return PICLOCK_EXIT_DONE;
}

/* The clicks of the old set on each of its pictures, where they came as a
 * run that was left for the engine to deal: a rekey that keeps the pictures
 * and the clicks has to say how many are on each of them. A run that is not
 * as long as the file takes is left as it is, and the engine refuses it. */
static void run_dealt(clicked *with, const piclock_front_info *info)
{
    size_t i, at = 0, all = 0;

    for (i = 0; i < info->pictures; i++)
        all += info->clicks[i];
    if (!with->as_run || all != with->run_count)
        return;
    for (i = 0; i < info->pictures; i++) {
        memcpy(with->on[i], with->run + at, sizeof(piclock_click) * info->clicks[i]);
        with->count[i] = info->clicks[i];
        at += info->clicks[i];
    }
    with->as_run = 0;
}

static int rekey_it(command *c)
{
    piclock_front_info info;
    piclock_report report;
    piclock_notes notes;
    piclock_secret was_one, now_one;
    piclock_set was, now;
    piclock_cost cost;
    piclock_text line;
    const picture *on = c->shown;
    const clicked *now_clicks = &c->clicks;
    const uint8_t *inside[PICTURES];
    const char *phrase;
    uint32_t radius[PICTURES] = { 0 }, given_radius = 0;
    size_t pictures, new_given = c->times[O_NEW_IMAGE], i, bare = 0;
    int status, radius_given = 0, code, why, bake, has_phrase, in_place;

    if (c->given[O_NO_PASSPHRASE] && (c->given[O_NEW_PASSPHRASE] || c->given[O_NEW_PASSPHRASE_FD]))
        return says(c, PICLOCK_EXIT_USAGE, "--no-passphrase takes the passphrase off, and cannot go with a new one", NULL, NULL);
    for (i = 0; i < c->times[O_NEW_CLICKS]; i++)
        bare += c->each[O_NEW_CLICKS][i] == NULL;
    if (bare && c->times[O_NEW_CLICKS] > 1)
        return says(c, PICLOCK_EXIT_USAGE, "--new-clicks is given with the clicks, once for each picture, or once with none to be asked for them", NULL, NULL);
    status = costed(c, &cost, &given_radius, &radius_given);
    if (status == PICLOCK_EXIT_DONE)
        status = opened(c, &info);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    /* The pictures the file will have: new ones where they are named, and
     * otherwise the ones it has. Not said, they stay where they are: inside
     * a file that has them, and outside one that does not. */
    pictures = new_given ? new_given : info.pictures;
    bake     = c->given[O_BAKE] ? 1 : c->given[O_NO_BAKE] ? 0 : !new_given && info.inside;
    if (radius_given && pictures > 1)
        return says(c, PICLOCK_EXIT_USAGE, "--radius is for one picture: each picture of several has its own, from its size", NULL, NULL);
    if (new_given) {
        for (i = 0; i < new_given && status == PICLOCK_EXIT_DONE; i++)
            status = pictured(c, c->each[O_NEW_IMAGE][i], bake, c->anew + i);
        on = c->anew;
    } else if (info.inside) {
        /* Its own, read out of it: to be shown again, and to be kept. */
        if (!c->shown[0].bytes)
            status = pictures_inside(c, c->shown, &c->shown_count);
    } else if (bake) {
        /* The ones it was opened with, read once more to go inside. */
        for (i = 0; i < pictures && status == PICLOCK_EXIT_DONE; i++)
            status = pictured(c, c->each[O_IMAGE][i], 1, c->anew + i);
        on = c->anew;
    }
    if (status != PICLOCK_EXIT_DONE)
        return status;
    for (i = 0; i < pictures; i++) {
        radius[i] = radius_given ? given_radius : piclock_clicks_default_radius(on[i].width, on[i].height);
        inside[i] = on[i].bytes;
    }
    /* The clicks it will take: new ones where they are named or asked for,
     * and otherwise the ones it was opened with, picture for picture. */
    run_dealt(&c->clicks, &info);
    if (c->given[O_NEW_CLICKS]) {
        if (bare)
            status = clicks_new(c, on, pictures, radius, &c->new_clicks);
        else {
            status = clicks_named(c, c->each[O_NEW_CLICKS], c->times[O_NEW_CLICKS], &c->new_clicks);
            if (status == PICLOCK_EXIT_DONE)
                status = dealt(c, &c->new_clicks, pictures, NULL, 0);
        }
        now_clicks = &c->new_clicks;
    } else if (pictures != info.pictures) {
        status = says(c, PICLOCK_EXIT_USAGE, "the new pictures are not as many as the old, so they need clicks of their own: --new-clicks", NULL, NULL);
    }
    if (status == PICLOCK_EXIT_DONE)
        status = phrase_from(c, O_NEW_PASSPHRASE, O_NEW_PASSPHRASE_FD, 1, "New passphrase: ",
                             c->new_phrase, &c->new_phrase_len, &c->has_new_phrase);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    /* What is not named anew stays as it was, and that holds for the
     * passphrase as well: only --no-passphrase takes one off. */
    has_phrase = c->has_new_phrase || (c->has_phrase && !c->given[O_NO_PASSPHRASE]);
    phrase     = c->has_new_phrase ? c->new_phrase : c->phrase;
    if (bake && !has_phrase && !c->given[O_MEMORY])
        cost.memory_kib = PICLOCK_INSIDE_MEMORY_KIB;
    piclock_notes_begin(&notes);
    /* A directory locked with one picture that stays outside is given a new
     * header where it stands. Everything else is a new file beside the old,
     * which takes its name. */
    in_place = info.holds == PICLOCK_HOLDS_DIRECTORY && info.pictures == 1 && !info.inside && pictures == 1 && !bake;
    if (in_place) {
        was_one.image_hash     = c->shown[0].hash;
        was_one.clicks         = c->clicks.on[0];
        was_one.count          = c->clicks.count[0];
        was_one.passphrase     = c->has_phrase ? (const uint8_t *)c->phrase : NULL;
        was_one.passphrase_len = c->has_phrase ? c->phrase_len : 0;
        now_one.image_hash     = on[0].hash;
        now_one.clicks         = now_clicks->on[0];
        now_one.count          = now_clicks->count[0];
        now_one.passphrase     = has_phrase ? (const uint8_t *)phrase : NULL;
        now_one.passphrase_len = has_phrase ? (c->has_new_phrase ? c->new_phrase_len : c->phrase_len) : 0;
        code = piclock_rekey(c->name, &was_one, c->shown[0].width > c->shown[0].height ? c->shown[0].width : c->shown[0].height,
                             NULL, &now_one, radius[0], on[0].width, on[0].height, &cost, &report);
    } else {
        set_of(c->shown, info.pictures, &c->clicks, NULL, info.inside, c->phrase, c->phrase_len, c->has_phrase, c->set_pictures, &was);
        set_of(on, pictures, now_clicks, radius, bake, phrase, c->has_new_phrase ? c->new_phrase_len : c->phrase_len, has_phrase,
               c->new_pictures, &now);
        /* A new set is never a run. Where the old clicks are kept and came
         * as a run that could not be dealt, the old set is refused for its
         * number of clicks before the new one is looked at, and the new one
         * is then a set whose pictures have none. */
        now.run   = 0;
        now.count = pictures;
        for (i = 0; i < pictures; i++) {
            c->new_pictures[i].clicks = now_clicks->on[i];
            c->new_pictures[i].count  = now_clicks->count[i];
        }
        code = piclock_rekey_set(c->name, &was, NULL, &now, bake ? inside : NULL, &cost, &report);
    }
    why = errno;
    if (code == PICLOCK_E_ARGUMENT)
        return says(c, PICLOCK_EXIT_USAGE, radii, NULL, NULL);
    if (code == PICLOCK_E_INSIDE)
        return says(c, PICLOCK_EXIT_REFUSED, "the pictures that go inside are at most 64 MiB together", NULL, NULL);
    if (code == PICLOCK_E_CLICK_COUNT && pictures > 1)
        return says(c, PICLOCK_EXIT_REFUSED, "several pictures take at least 4 clicks in all, and each picture 1 to 16", NULL, NULL);
    if (code != PICLOCK_OK)
        return refused(c, code, why, &report, &notes, NULL, c->name, c->name, cost.memory_kib);
    piclock_text_begin(&line);
    piclock_text_add_path(&line, c->name, strlen(c->name), 1);
    piclock_text_add(&line, ": rekeyed\n");
    written(c, &line);
    if (bake && (new_given || !info.inside))
        kept(c, on, pictures, 1, has_phrase, c->name);
    else if (new_given && !bake)
        kept(c, on, pictures, 0, has_phrase, c->name);
    return PICLOCK_EXIT_DONE;
}

/* The pictures a file has inside it, written out for whoever has the file.
 * None of them is written over anything, and where one name is taken none
 * of them is written. */
static int pictures_it(command *c)
{
    piclock_image_reader reader;
    piclock_image_info info;
    piclock_text line;
    uint8_t hash[PICLOCK_HASH_BYTES];
    char *names[PICTURES];
    const char *dir = c->given[O_TO] ? c->value[O_TO] : ".", *format;
    size_t count = 0, i, len, dir_len = strlen(dir);
    FILE *file;
    int status, why;

    memset(names, 0, sizeof names);
    status = pictures_inside(c, c->shown, &count);
    if (status != PICLOCK_EXIT_DONE)
        return status;
    if (!count) {
        piclock_text_begin(&line);
        piclock_text_add_path(&line, c->name, strlen(c->name), 1);
        piclock_text_add(&line, " keeps its pictures outside: there are none in it\n");
        written(c, &line);
        return PICLOCK_EXIT_DONE;
    }
    while (dir_len > 1 && dir[dir_len - 1] == '/')
        dir_len--;
    for (i = 0; i < count && status == PICLOCK_EXIT_DONE; i++) {
        memset(&info, 0, sizeof info);
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, c->shown[i].bytes, c->shown[i].len);
        (void)piclock_image_end(&reader, hash, &info);
        format = info.format == PICLOCK_IMAGE_JPEG ? "jpg" : piclock_image_format_name(info.format);
        len = dir_len + sizeof "/picture-0." + strlen(format);
        names[i] = (char *)malloc(len + 1);
        if (!names[i]) {
            status = says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(PICLOCK_E_MEMORY), NULL, NULL);
        } else {
            memcpy(names[i], dir, dir_len);
            memcpy(names[i] + dir_len, "/picture-0.", sizeof "/picture-0.");
            names[i][dir_len + 9] = (char)('1' + i);
            strcat(names[i], format);
            file = file_by_path(names[i], "rb");
            if (file) {
                fclose(file);
                status = says_of(c, PICLOCK_EXIT_REFUSED, "", names[i], " is there already");
            }
        }
    }
    for (i = 0; i < count && status == PICLOCK_EXIT_DONE; i++) {
        file = file_by_path(names[i], "wb");
        if (!file || fwrite(c->shown[i].bytes, 1, c->shown[i].len, file) != c->shown[i].len || fclose(file) != 0) {
            why = errno;
            piclock_text_begin(&line);
            piclock_text_add(&line, "cannot write ");
            piclock_text_add_path(&line, names[i], strlen(names[i]), 0);
            piclock_text_add(&line, ": ");
            piclock_text_add(&line, strerror(why));
            status = ends(c, PICLOCK_EXIT_MACHINE, &line);
        } else {
            piclock_text_begin(&line);
            piclock_text_add_path(&line, names[i], strlen(names[i]), 1);
            piclock_text_add(&line, ": ");
            piclock_text_add_number(&line, c->shown[i].len);
            piclock_text_add(&line, " bytes\n");
            written(c, &line);
        }
    }
    piclock_wipe(hash, sizeof hash);
    for (i = 0; i < PICTURES; i++)
        free(names[i]);
    return status;
}

static void fact(piclock_text *line, const char *name, uint64_t number, const char *word)
{
    size_t len = strlen(name);

    piclock_text_add(line, name);
    for (; len < 11; len++)
        piclock_text_add(line, " ");
    if (word)
        piclock_text_add(line, word);
    else
        piclock_text_add_number(line, number);
    piclock_text_add(line, "\n");
}

static int info_it(command *c)
{
    piclock_front_info info;
    piclock_text line;
    uint64_t length = 0, body, before;
    size_t i;
    int code, why;

    code = piclock_info_set(c->name, NULL, 0, NULL, &info, &length);
    why  = errno;
    if (code != PICLOCK_OK)
        return not_a_file(c, code, why);
    before = PICLOCK_HEADER_BYTES + info.more;
    for (i = 0; info.inside && i < info.pictures; i++)
        before += info.inside_len[i];
    body = length > before ? length - before : 0;
    piclock_text_begin(&line);
    fact(&line, "version", PICLOCK_HEADER_VERSION, NULL);
    fact(&line, "holds", 0, info.holds == PICLOCK_HOLDS_FILE ? "one file" : info.holds == PICLOCK_HOLDS_BYTES ? "bytes" : "a directory");
    if (info.holds == PICLOCK_HOLDS_FILE)
        fact(&line, "name", 0, info.named ? "kept" : "not kept");
    fact(&line, "memory", info.cost.memory_kib, NULL);
    fact(&line, "passes", info.cost.passes, NULL);
    fact(&line, "lanes", info.cost.lanes, NULL);
    fact(&line, "pictures", info.pictures, NULL);
    fact(&line, "inside", 0, info.inside ? "yes" : "no");
    if (info.pictures == 1 && !info.inside) {
        fact(&line, "radius", info.radius[0], NULL);
        fact(&line, "clicks", info.clicks[0], NULL);
    }
    for (i = 0; (info.pictures > 1 || info.inside) && i < info.pictures; i++) {
        piclock_text_add(&line, "picture ");
        piclock_text_add_number(&line, i + 1);
        piclock_text_add(&line, "  ");
        piclock_text_add_number(&line, info.clicks[i]);
        piclock_text_add(&line, info.clicks[i] == 1 ? " click, radius " : " clicks, radius ");
        piclock_text_add_number(&line, info.radius[i]);
        if (info.inside) {
            piclock_text_add(&line, ", ");
            piclock_text_add_number(&line, info.inside_len[i]);
            piclock_text_add(&line, " bytes");
        }
        piclock_text_add(&line, "\n");
    }
    fact(&line, "passphrase", 0, info.passphrase ? "yes" : "no");
    fact(&line, "affordable", 0, info.affordable ? "yes" : "no");
    fact(&line, "length", length, NULL);
    fact(&line, "chunks", body < PICLOCK_AEAD_TAG ? 0 : body / PICLOCK_CHUNK_SEALED + 1, NULL);
    written(c, &line);
    return PICLOCK_EXIT_DONE;
}

/* ---- calibrate --------------------------------------------------------------- */

/* A time in seconds, to the hundredth. */
static void seconds_said(piclock_text *line, uint64_t nanoseconds)
{
    uint64_t hundredths = (nanoseconds + 5000000) / 10000000;

    piclock_text_add_number(line, hundredths / 100);
    piclock_text_add(line, ".");
    if (hundredths % 100 < 10)
        piclock_text_add(line, "0");
    piclock_text_add_number(line, hundredths % 100);
}

static void cost_said(piclock_text *line, const piclock_cost *cost)
{
    piclock_text_add_number(line, cost->memory_kib / 1024);
    piclock_text_add(line, " MiB and ");
    piclock_text_add_number(line, cost->passes);
    piclock_text_add(line, cost->passes == 1 ? " pass" : " passes");
}

/* What a try at opening a file takes on this machine: the memory at which
 * it takes about the seconds asked, the options that set it, and what the
 * default takes. It tries the machine and changes nothing. No more memory is
 * asked for than a locked file may ask, than half of what the system says
 * is free, or than --most. */
static int calibrate_it(command *c)
{
    const piclock_limits *limits = piclock_container_limits();
    const char *capped = "a locked file asks for no more";
    piclock_calibrated found;
    piclock_cost usual;
    piclock_text line;
    uint64_t free_kib, usual_took = 0;
    uint32_t seconds = 1, passes, most, by_person = 0, number = 0;
    int code;

    piclock_container_cost(&usual);
    passes = usual.passes;
    if (c->given[O_SECONDS] && !whole(c->value[O_SECONDS], 1, 60, &seconds))
        return says(c, PICLOCK_EXIT_USAGE, "--seconds is a whole number from 1 to 60", NULL, NULL);
    if (c->given[O_PASSES] && !whole(c->value[O_PASSES], 1, 64, &passes))
        return says(c, PICLOCK_EXIT_USAGE, "--passes is a whole number from 1 to 64", NULL, NULL);
    if (c->given[O_MOST]) {
        if (!whole(c->value[O_MOST], 8, 4096, &number))
            return says(c, PICLOCK_EXIT_USAGE, "--most is a whole number from 8 to 4096, in MiB", NULL, NULL);
        by_person = number * 1024;
    }
    if (!piclock_calibrate_supported())
        return says(c, PICLOCK_EXIT_MACHINE, "there is no clock here that is fine enough to time a try", NULL, NULL);
    most     = limits->memory_max;
    free_kib = piclock_memory_free_kib();
    if (free_kib && free_kib / 2 < most) {
        most   = (uint32_t)(free_kib / 2) / 1024 * 1024;
        capped = "that is half of what the system says is free";
    } else if (!free_kib && most > PICLOCK_CALIBRATE_BLIND_KIB) {
        most   = PICLOCK_CALIBRATE_BLIND_KIB;
        capped = "how much is free could not be learned here, and no more than a GiB is tried then";
    }
    if (by_person && by_person <= most) {
        most   = by_person;
        capped = "--most says so";
    }
    if (most < limits->memory_min)
        most = limits->memory_min;
    code = piclock_calibrate_here(seconds * 1000, passes, usual.lanes, most, limits, &found);
    if (code != PICLOCK_OK)
        return says(c, PICLOCK_EXIT_MACHINE, piclock_error_message(code), NULL, NULL);

    piclock_text_begin(&line);
    cost_said(&line, &found.cost);
    piclock_text_add(&line, ": one try at opening a file takes ");
    seconds_said(&line, found.nanoseconds);
    piclock_text_add(&line, " seconds here");
    switch (found.why) {
    case PICLOCK_CALIBRATED_REACHED:
        piclock_text_add(&line, ".\n");
        break;
    case PICLOCK_CALIBRATED_LEAST:
        piclock_text_add(&line, ", which is more than was asked, and a locked file asks for no less.\n");
        break;
    case PICLOCK_CALIBRATED_MEMORY:
        piclock_text_add(&line, ", which is less than was asked. The machine gave no more memory.\n");
        break;
    default:
        piclock_text_add(&line, ", which is less than was asked. No more memory was tried: ");
        piclock_text_add(&line, capped);
        piclock_text_add(&line, ".\n");
    }
    piclock_text_add(&line, "  --memory ");
    piclock_text_add_number(&line, found.cost.memory_kib / 1024);
    piclock_text_add(&line, " --passes ");
    piclock_text_add_number(&line, found.cost.passes);
    piclock_text_add(&line, "\n");
    /* What a file gets where nothing says otherwise is tried as well, where
     * it is no more than may be asked for here. */
    piclock_text_add(&line, "The default is ");
    cost_said(&line, &usual);
    if (usual.memory_kib <= most && piclock_cost_takes(&usual, &usual_took) == PICLOCK_OK) {
        piclock_text_add(&line, ", which takes ");
        seconds_said(&line, usual_took);
        piclock_text_add(&line, " seconds here.\n");
    } else {
        piclock_text_add(&line, ", which is more than was tried here.\n");
    }
    piclock_text_add(&line, "A file locked at a cost asks it of every machine that opens it. Choose for the slowest that will.\n");
    written(c, &line);
    return PICLOCK_EXIT_DONE;
}

/* ---- the world, and a run -------------------------------------------------- */

static int typed_at_terminal(void *ctx, const char *prompt, char *buf, size_t cap, size_t *len)
{
    (void)ctx;
    return piclock_terminal_secret(prompt, buf, cap, len);
}

void piclock_cli_world(piclock_cli *world)
{
    world->in             = stdin;
    world->out            = stdout;
    world->err            = stderr;
    world->in_is_terminal = piclock_terminal_is(stdin);
    world->pick           = piclock_picker_here() ? piclock_picker_pick : NULL;
    world->pick_ctx       = NULL;
    world->typed          = typed_at_terminal;
    world->typed_ctx      = NULL;
    world->version        = "";
}

int piclock_cli_run(const piclock_cli *world, int argc, const char *const *argv)
{
    static int (*const does[V_COUNT])(command *) = { lock_it, unlock_it, verify_it, list_it, rekey_it, pictures_it, info_it,
                                                     calibrate_it };
    piclock_text said;
    command *c;
    int status, verb = V_COUNT;

    /* What one run holds is too much to stand where a caller's own things
     * stand, and it is wiped whole before it is given back. */
    c = (command *)malloc(sizeof *c);
    if (!c) {
        fputs("piclock: out of memory\n", world->err);
        fflush(world->err);
        return PICLOCK_EXIT_MACHINE;
    }
    memset(c, 0, sizeof *c);
    c->world = world;
    for (verb = 0; argc >= 1 && verb < V_COUNT && strcmp(argv[0], verbs[verb].name) != 0; verb++)
        ;
    if (argc < 1) {
        status = says(c, PICLOCK_EXIT_USAGE, "say what to do: ", verbs_are, ". piclock --help says more");
    } else if (strcmp(argv[0], "--help") == 0 || strcmp(argv[0], "-h") == 0 || strcmp(argv[0], "help") == 0) {
        fputs(usage, world->out);
        status = PICLOCK_EXIT_DONE;
    } else if (strcmp(argv[0], "--version") == 0) {
        fputs("piclock ", world->out);
        fputs(world->version, world->out);
        fputc('\n', world->out);
        status = PICLOCK_EXIT_DONE;
    } else if (verb == V_COUNT) {
        piclock_text_begin(&said);
        piclock_text_add(&said, "there is no '");
        piclock_text_add_path(&said, argv[0], strlen(argv[0]), 0);
        piclock_text_add(&said, "': it is ");
        piclock_text_add(&said, verbs_are);
        piclock_text_add(&said, ". piclock --help says more");
        status = ends(c, PICLOCK_EXIT_USAGE, &said);
    } else {
        c->verb = verb;
        status  = parsed(c, argc, argv);
        if (status == PICLOCK_EXIT_DONE)
            status = does[verb](c);
    }
    pictures_free(c->shown);
    pictures_free(c->anew);
    piclock_wipe(c, sizeof *c);
    free(c);
    fflush(world->out);
    fflush(world->err);
    return status;
}
