/*
 * chandra_accel.h - key combinations: one grammar for Chandra::Shortcut and
 * for menu accelerators
 *
 * Plain C, no Perl: chandra.h includes it before webview.h, so the platform
 * backends can use it too.
 *
 * A combination is tokens joined by '+', case-insensitive:
 *
 *   ctrl control           Ctrl
 *   shift                  Shift
 *   alt option             Alt (Option)
 *   meta cmd command super Meta (Cmd on macOS)
 *   mod cmdorctrl commandorcontrol
 *                          Cmd on macOS, Ctrl elsewhere
 *
 * and one key. The key aliases are space, return (enter), esc (escape),
 * del (delete), up, down, left and right (arrowup ...), plus ("+"), minus ("-")
 * and equal ("="). A literal '+' cannot be written, since it separates the
 * tokens: use "plus".
 *
 * The canonical form is "ctrl+shift+alt+meta+key", with the modifiers always
 * in that order. Chandra::Shortcut's keydown handler builds the same form in
 * JavaScript, so a menu accelerator and a shortcut on the same keys compare
 * equal.
 *
 * Chandra::Shortcut normalises leniently: a space separates the combinations
 * of a chord, the last key token wins, and an unknown key passes through.
 * Menus take one combination and check it (chandra_accel_parse).
 */

#ifndef CHANDRA_ACCEL_H
#define CHANDRA_ACCEL_H

#include <stddef.h>
#include <string.h>

/* The functions here are static, and a file that includes this for some of
 * them (a backend, the Win32 compile check) must not be warned about the rest */
#if defined(__GNUC__) || defined(__clang__)
#  define CHANDRA_ACCEL_FN static __attribute__((unused))
#else
#  define CHANDRA_ACCEL_FN static
#endif

#define CHANDRA_MOD_CTRL  0x1u
#define CHANDRA_MOD_SHIFT 0x2u
#define CHANDRA_MOD_ALT   0x4u
#define CHANDRA_MOD_META  0x8u

/* What "mod" means on the platform this is built for */
#if defined(__APPLE__)
#  define CHANDRA_MOD_PRIMARY CHANDRA_MOD_META
#else
#  define CHANDRA_MOD_PRIMARY CHANDRA_MOD_CTRL
#endif

#define CHANDRA_COMBO_KEY_MAX 128   /* a longer key token is ignored */
#define CHANDRA_COMBO_INPUT_MAX 511 /* longer input is cut there */

typedef struct {
    unsigned mods;                     /* CHANDRA_MOD_* */
    char     key[CHANDRA_COMBO_KEY_MAX];
    size_t   key_len;
    int      key_tokens;               /* tokens that were not modifiers */
} chandra_combo;

/* ---- tokens ---------------------------------------------------------------- */

typedef struct { const char *name; unsigned mod; } chandra_combo_mod_name;

/* mod 0 stands for the platform's primary modifier */
static const chandra_combo_mod_name chandra_combo_mod_names[] = {
    { "ctrl", CHANDRA_MOD_CTRL },    { "control", CHANDRA_MOD_CTRL },
    { "shift", CHANDRA_MOD_SHIFT },
    { "alt", CHANDRA_MOD_ALT },      { "option", CHANDRA_MOD_ALT },
    { "meta", CHANDRA_MOD_META },    { "cmd", CHANDRA_MOD_META },
    { "command", CHANDRA_MOD_META }, { "super", CHANDRA_MOD_META },
    { "mod", 0 }, { "cmdorctrl", 0 }, { "commandorcontrol", 0 },
};

typedef struct { const char *from; const char *to; } chandra_combo_alias;

static const chandra_combo_alias chandra_combo_aliases[] = {
    { "space", " " },       { "return", "enter" }, { "esc", "escape" },
    { "del", "delete" },    { "up", "arrowup" },   { "down", "arrowdown" },
    { "left", "arrowleft" },{ "right", "arrowright" },
    { "plus", "+" },        { "minus", "-" },      { "equal", "=" },
};

#define CHANDRA_ACCEL_COUNT(a) (sizeof(a) / sizeof((a)[0]))

/* The modifier a token names, or 0 when it is a key */
CHANDRA_ACCEL_FN unsigned
chandra_combo_modifier(const char *tok, size_t len, unsigned primary)
{
    size_t i;
    for (i = 0; i < CHANDRA_ACCEL_COUNT(chandra_combo_mod_names); i++) {
        const chandra_combo_mod_name *m = &chandra_combo_mod_names[i];
        if (strlen(m->name) == len && memcmp(m->name, tok, len) == 0)
            return m->mod ? m->mod : primary;
    }
    return 0;
}

/* One combination, already lower case and without spaces. Every token that is
 * not a modifier is the key, the last one winning; an empty token (from "++")
 * empties it, and one of CHANDRA_COMBO_KEY_MAX bytes or more is ignored. */
CHANDRA_ACCEL_FN void
chandra_combo_parse_one(const char *s, size_t len, unsigned primary, chandra_combo *c)
{
    const char *p = s, *end = s + len;
    size_t i;

    memset(c, 0, sizeof(*c));
    while (p < end) {
        const char *tok = p;
        size_t n;
        unsigned mod;
        while (p < end && *p != '+') p++;
        n = (size_t)(p - tok);
        mod = chandra_combo_modifier(tok, n, primary);
        if (mod) {
            c->mods |= mod;
        } else {
            c->key_tokens++;
            if (n < CHANDRA_COMBO_KEY_MAX) {
                memcpy(c->key, tok, n);
                c->key[n] = '\0';
                c->key_len = n;
            }
        }
        if (p < end) p++;   /* the '+' */
    }
    for (i = 0; i < CHANDRA_ACCEL_COUNT(chandra_combo_aliases); i++) {
        if (strcmp(c->key, chandra_combo_aliases[i].from) == 0) {
            c->key_len = strlen(chandra_combo_aliases[i].to);
            memcpy(c->key, chandra_combo_aliases[i].to, c->key_len + 1);
            break;
        }
    }
}

/* Appends n bytes at out[at] when they fit with room for the NUL, which
 * every writer here keeps. Returns the new length. */
CHANDRA_ACCEL_FN size_t
chandra_combo_append(char *out, size_t size, size_t at, const char *s, size_t n)
{
    if (at + n < size) {
        memcpy(out + at, s, n);
        at += n;
    }
    return at;
}

/* The canonical form of one combination, appended at out[at] */
CHANDRA_ACCEL_FN size_t
chandra_combo_format(const chandra_combo *c, char *out, size_t size, size_t at)
{
    if (c->mods & CHANDRA_MOD_CTRL)  at = chandra_combo_append(out, size, at, "ctrl+", 5);
    if (c->mods & CHANDRA_MOD_SHIFT) at = chandra_combo_append(out, size, at, "shift+", 6);
    if (c->mods & CHANDRA_MOD_ALT)   at = chandra_combo_append(out, size, at, "alt+", 4);
    if (c->mods & CHANDRA_MOD_META)  at = chandra_combo_append(out, size, at, "meta+", 5);
    at = chandra_combo_append(out, size, at, c->key, c->key_len);
    out[at] = '\0';
    return at;
}

/* Chandra::Shortcut's normalisation: lower case, the combinations of a chord
 * separated by single spaces, each in canonical form. Input past
 * CHANDRA_COMBO_INPUT_MAX bytes is cut; output that does not fit in size is cut
 * at a token. out is always NUL-terminated. Returns its length. */
CHANDRA_ACCEL_FN size_t
chandra_combo_normalize(const char *in, size_t len, unsigned primary, char *out, size_t size)
{
    char lower[CHANDRA_COMBO_INPUT_MAX + 1];
    const char *p, *end;
    size_t i, at = 0;
    int chords = 0;

    if (len > CHANDRA_COMBO_INPUT_MAX) len = CHANDRA_COMBO_INPUT_MAX;
    for (i = 0; i < len; i++)
        lower[i] = (in[i] >= 'A' && in[i] <= 'Z') ? (char)(in[i] + 32) : in[i];
    lower[len] = '\0';
    out[0] = '\0';

    p = lower;
    end = lower + len;
    do {
        const char *chord_end = p;
        chandra_combo c;
        while (chord_end < end && *chord_end != ' ') chord_end++;
        if (chords++) at = chandra_combo_append(out, size, at, " ", 1);
        chandra_combo_parse_one(p, (size_t)(chord_end - p), primary, &c);
        at = chandra_combo_format(&c, out, size, at);
        p = chord_end + 1;   /* past the space, or one past the end */
    } while (p <= end);
    return at;
}

/* ---- menu accelerators ----------------------------------------------------- */

enum {
    CHANDRA_ACCEL_OK = 0,
    CHANDRA_ACCEL_EMPTY,       /* nothing, or only spaces */
    CHANDRA_ACCEL_CHORD,       /* a space: a sequence of combinations */
    CHANDRA_ACCEL_NO_KEY,      /* modifiers only */
    CHANDRA_ACCEL_TWO_KEYS,    /* two key tokens */
    CHANDRA_ACCEL_UNKNOWN_KEY, /* not a key a menu can show */
    CHANDRA_ACCEL_PLUS         /* "++" or a trailing '+': a '+' key written as itself */
};

CHANDRA_ACCEL_FN const char *
chandra_accel_error(int code)
{
    static const char *msg[] = {
        "",
        "it is empty",
        "a menu takes one key combination, not a sequence",
        "it has modifiers and no key",
        "it has more than one key",
        "the key is not one a menu can use",
        "the '+' key is written \"plus\"",
    };
    return msg[code];
}

/* The keys named by a word, beyond single characters and f1 to f24 */
static const char *chandra_accel_named_keys[] = {
    " ", "enter", "escape", "tab", "backspace", "delete", "insert",
    "home", "end", "pageup", "pagedown",
    "arrowup", "arrowdown", "arrowleft", "arrowright",
};

/* f1 to f24: returns the number, or 0 */
CHANDRA_ACCEL_FN int
chandra_accel_function_key(const char *key)
{
    int n = 0;
    const char *p;
    if (key[0] != 'f' || key[1] < '1' || key[1] > '9') return 0;
    for (p = key + 1; *p; p++) {
        if (*p < '0' || *p > '9') return 0;
        n = n * 10 + (*p - '0');
        if (n > 24) return 0;
    }
    return n;
}

CHANDRA_ACCEL_FN int
chandra_accel_valid_key(const char *key, size_t len)
{
    size_t i;
    for (i = 0; i < CHANDRA_ACCEL_COUNT(chandra_accel_named_keys); i++)
        if (strcmp(key, chandra_accel_named_keys[i]) == 0) return 1;
    if (chandra_accel_function_key(key)) return 1;
    /* any other single printable ASCII character */
    return len == 1 && key[0] > ' ' && key[0] < 0x7f;
}

/* "F1" to "F24" */
CHANDRA_ACCEL_FN void
chandra_accel_function_name(int n, char *out)
{
    out[0] = 'F';
    if (n >= 10) {
        out[1] = (char)('0' + n / 10);
        out[2] = (char)('0' + n % 10);
        out[3] = '\0';
    } else {
        out[1] = (char)('0' + n);
        out[2] = '\0';
    }
}

/* A menu accelerator: one combination with exactly one key a menu can use.
 * Returns CHANDRA_ACCEL_OK or the reason it is not one. */
CHANDRA_ACCEL_FN int
chandra_accel_parse(const char *in, size_t len, unsigned primary, chandra_combo *c)
{
    char lower[CHANDRA_COMBO_INPUT_MAX + 1];
    size_t i;

    memset(c, 0, sizeof(*c));
    if (len == 0) return CHANDRA_ACCEL_EMPTY;
    if (len > CHANDRA_COMBO_INPUT_MAX) return CHANDRA_ACCEL_UNKNOWN_KEY;
    for (i = 0; i < len; i++) {
        if (in[i] == ' ') return CHANDRA_ACCEL_CHORD;
        lower[i] = (in[i] >= 'A' && in[i] <= 'Z') ? (char)(in[i] + 32) : in[i];
    }
    /* "ctrl++" and "ctrl+": a '+' key written as itself */
    for (i = 0; i < len; i++)
        if (lower[i] == '+' && (i + 1 == len || lower[i + 1] == '+')) return CHANDRA_ACCEL_PLUS;
    chandra_combo_parse_one(lower, len, primary, c);
    if (c->key_tokens == 0) return CHANDRA_ACCEL_NO_KEY;
    if (c->key_tokens > 1) return CHANDRA_ACCEL_TWO_KEYS;
    if (!chandra_accel_valid_key(c->key, c->key_len)) return CHANDRA_ACCEL_UNKNOWN_KEY;
    return CHANDRA_ACCEL_OK;
}

/* ---- the keys on each platform --------------------------------------------- */

typedef struct { const char *key; unsigned long cocoa; const char *gdk; int vk; const char *mac; const char *other; } chandra_accel_key_info;

/* cocoa: the key equivalent character (NSF*FunctionKey for the special keys);
 * gdk: the name for gdk_keyval_from_name; vk: the Win32 virtual-key code, 0 where
 * the key needs Shift on a US layout; mac and other: how a menu shows it */
static const chandra_accel_key_info chandra_accel_keys[] = {
    { " ",          0x20,   "space",        0x20, "Space", "Space" },
    { "enter",      0x0d,   "Return",       0x0d, "\xe2\x86\xa9", "Enter" },
    { "escape",     0x1b,   "Escape",       0x1b, "\xe2\x8e\x8b", "Esc" },
    { "tab",        0x09,   "Tab",          0x09, "\xe2\x87\xa5", "Tab" },
    { "backspace",  0x08,   "BackSpace",    0x08, "\xe2\x8c\xab", "Backspace" },
    { "delete",     0xf728, "Delete",       0x2e, "\xe2\x8c\xa6", "Delete" },
    { "insert",     0xf727, "Insert",       0x2d, "Insert", "Insert" },
    { "home",       0xf729, "Home",         0x24, "\xe2\x86\x96", "Home" },
    { "end",        0xf72b, "End",          0x23, "\xe2\x86\x98", "End" },
    { "pageup",     0xf72c, "Page_Up",      0x21, "\xe2\x87\x9e", "PgUp" },
    { "pagedown",   0xf72d, "Page_Down",    0x22, "\xe2\x87\x9f", "PgDn" },
    { "arrowup",    0xf700, "Up",           0x26, "\xe2\x86\x91", "Up" },
    { "arrowdown",  0xf701, "Down",         0x28, "\xe2\x86\x93", "Down" },
    { "arrowleft",  0xf702, "Left",         0x25, "\xe2\x86\x90", "Left" },
    { "arrowright", 0xf703, "Right",        0x27, "\xe2\x86\x92", "Right" },
    { "+",          '+',    "plus",         0xbb, "+", "Plus" },
    { "-",          '-',    "minus",        0xbd, "-", "-" },
    { "=",          '=',    "equal",        0xbb, "=", "=" },
    { ",",          ',',    "comma",        0xbc, ",", "," },
    { ".",          '.',    "period",       0xbe, ".", "." },
    { "/",          '/',    "slash",        0xbf, "/", "/" },
    { ";",          ';',    "semicolon",    0xba, ";", ";" },
    { "'",          '\'',   "apostrophe",   0xde, "'", "'" },
    { "[",          '[',    "bracketleft",  0xdb, "[", "[" },
    { "]",          ']',    "bracketright", 0xdd, "]", "]" },
    { "\\",         '\\',   "backslash",    0xdc, "\\", "\\" },
    { "`",          '`',    "grave",        0xc0, "`", "`" },
    { "!",          '!',    "exclam",       0,    "!", "!" },
    { "@",          '@',    "at",           0,    "@", "@" },
    { "#",          '#',    "numbersign",   0,    "#", "#" },
    { "$",          '$',    "dollar",       0,    "$", "$" },
    { "%",          '%',    "percent",      0,    "%", "%" },
    { "^",          '^',    "asciicircum",  0,    "^", "^" },
    { "&",          '&',    "ampersand",    0,    "&", "&" },
    { "*",          '*',    "asterisk",     0,    "*", "*" },
    { "(",          '(',    "parenleft",    0,    "(", "(" },
    { ")",          ')',    "parenright",   0,    ")", ")" },
    { "_",          '_',    "underscore",   0,    "_", "_" },
    { "{",          '{',    "braceleft",    0,    "{", "{" },
    { "}",          '}',    "braceright",   0,    "}", "}" },
    { "|",          '|',    "bar",          0,    "|", "|" },
    { ":",          ':',    "colon",        0,    ":", ":" },
    { "\"",         '"',    "quotedbl",     0,    "\"", "\"" },
    { "<",          '<',    "less",         0,    "<", "<" },
    { ">",          '>',    "greater",      0,    ">", ">" },
    { "?",          '?',    "question",     0,    "?", "?" },
    { "~",          '~',    "asciitilde",   0,    "~", "~" },
};

/* The platform facts of a valid key: letters, digits, f1-f24 and the table */
typedef struct {
    unsigned long cocoa;   /* key equivalent character */
    char gdk[16];          /* gdk_keyval_from_name() name */
    int  vk;               /* Win32 virtual-key code, 0 for none */
    char mac[16];          /* the key as a macOS menu shows it */
    char other[16];        /* as GTK and Windows menus show it */
} chandra_accel_key_facts;

CHANDRA_ACCEL_FN void
chandra_accel_key_lookup(const char *key, chandra_accel_key_facts *f)
{
    size_t i;
    int fn = chandra_accel_function_key(key);

    memset(f, 0, sizeof(*f));
    if (fn) {
        f->cocoa = 0xf704 + (unsigned long)(fn - 1);    /* NSF1FunctionKey */
        f->vk = 0x70 + fn - 1;                           /* VK_F1 */
        chandra_accel_function_name(fn, f->gdk);
        strcpy(f->mac, f->gdk);
        strcpy(f->other, f->gdk);
        return;
    }
    if (!key[1] && ((key[0] >= 'a' && key[0] <= 'z') || (key[0] >= '0' && key[0] <= '9'))) {
        int upper = (key[0] >= 'a') ? key[0] - 32 : key[0];
        f->cocoa = (unsigned long)key[0];
        f->vk = upper;                                   /* 'A'-'Z', '0'-'9' */
        f->gdk[0] = key[0];
        f->mac[0] = (char)upper;
        f->other[0] = (char)upper;
        return;
    }
    for (i = 0; i < CHANDRA_ACCEL_COUNT(chandra_accel_keys); i++) {
        const chandra_accel_key_info *k = &chandra_accel_keys[i];
        if (strcmp(key, k->key) == 0) {
            f->cocoa = k->cocoa;
            f->vk = k->vk;
            strcpy(f->gdk, k->gdk);
            strcpy(f->mac, k->mac);
            strcpy(f->other, k->other);
            return;
        }
    }
}

/* How a menu shows a combination: "\xe2\x8c\x83\xe2\x8c\xa5\xe2\x87\xa7\xe2\x8c\x98S"
 * (Control, Option, Shift, Command, key) on macOS, "Ctrl+Shift+Alt+Super+S"
 * elsewhere. Returns the length written. */
CHANDRA_ACCEL_FN size_t
chandra_accel_display(const chandra_combo *c, int mac, char *out, size_t size)
{
    chandra_accel_key_facts f;
    size_t at = 0;
    const char *key;

    chandra_accel_key_lookup(c->key, &f);
    key = mac ? f.mac : f.other;
    out[0] = '\0';
    if (mac) {
        if (c->mods & CHANDRA_MOD_CTRL)  at = chandra_combo_append(out, size, at, "\xe2\x8c\x83", 3);
        if (c->mods & CHANDRA_MOD_ALT)   at = chandra_combo_append(out, size, at, "\xe2\x8c\xa5", 3);
        if (c->mods & CHANDRA_MOD_SHIFT) at = chandra_combo_append(out, size, at, "\xe2\x87\xa7", 3);
        if (c->mods & CHANDRA_MOD_META)  at = chandra_combo_append(out, size, at, "\xe2\x8c\x98", 3);
    } else {
        if (c->mods & CHANDRA_MOD_CTRL)  at = chandra_combo_append(out, size, at, "Ctrl+", 5);
        if (c->mods & CHANDRA_MOD_SHIFT) at = chandra_combo_append(out, size, at, "Shift+", 6);
        if (c->mods & CHANDRA_MOD_ALT)   at = chandra_combo_append(out, size, at, "Alt+", 4);
        if (c->mods & CHANDRA_MOD_META)  at = chandra_combo_append(out, size, at, "Super+", 6);
    }
    at = chandra_combo_append(out, size, at, key, strlen(key));
    out[at] = '\0';
    return at;
}

#endif /* CHANDRA_ACCEL_H */
