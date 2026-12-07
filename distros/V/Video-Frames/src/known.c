#include "vidfrm/show.h"

#include <string.h>

static const char *const names[7] = {
    "none", "characters", "blocks256", "blocks", "sixel", "iterm", "kitty"
};

const char *vidfrm_kind_name(int kind)
{
    return kind >= 0 && kind <= 6 ? names[kind] : "unknown";
}

int vidfrm_kind_named(const char *name)
{
    int kind;

    for (kind = 0; name && kind <= 6; kind++)
        if (strcmp(name, names[kind]) == 0)
            return kind;
    return -2;
}

static int set(const char *said)
{
    return said && said[0];
}

static int is(const char *said, const char *word)
{
    return said && strcmp(said, word) == 0;
}

static int holds(const char *said, const char *word)
{
    return said && strstr(said, word) != NULL;
}

int vidfrm_kind_known(const vidfrm_said *said)
{
    int kind;

    /* Where standard output is not a terminal there is none, whatever
     * else is said. */
    if (!said || !said->is_terminal)
        return VIDFRM_KIND_NONE;
    /* A kind named outright. A word that is no kind names nothing. */
    kind = vidfrm_kind_named(said->forced);
    if (kind >= 0)
        return kind;
    /* tmux and screen pass no pictures. */
    if (!(set(said->tmux) || holds(said->term, "screen") || holds(said->term, "tmux"))) {
        if (is(said->term_program, "iTerm.app") || is(said->term_program, "WezTerm")
            || is(said->lc_terminal, "iTerm2") || set(said->iterm_session_id))
            return VIDFRM_KIND_ITERM;
        if (set(said->kitty_window_id) || holds(said->term, "kitty") || holds(said->term, "ghostty")
            || is(said->term_program, "kitty") || is(said->term_program, "ghostty"))
            return VIDFRM_KIND_KITTY;
        if (said->sixel > 0)
            return VIDFRM_KIND_SIXEL;
        /* The one question, and only of a terminal that could answer. */
        if (said->sixel < 0 && set(said->term) && !is(said->term, "dumb"))
            return VIDFRM_KIND_ASK;
    }
    if (is(said->colorterm, "truecolor") || is(said->colorterm, "24bit") || holds(said->term, "direct"))
        return VIDFRM_KIND_BLOCKS;
    if (set(said->no_color) || is(said->term, "dumb"))
        return VIDFRM_KIND_CHARACTERS;
    return VIDFRM_KIND_BLOCKS256;
}
