/*
 * chandra_menu.h - the menu model shared by Chandra::Menu, Chandra::Tray and
 * Chandra::ContextMenu
 *
 * Items come from Perl as hashes, are normalised into one canonical form, get
 * ids from their owner, and are turned into the C tree the platform backends
 * build native menus from (struct webview_menu_item in webview.h). No JSON on
 * the way: the tree is built from the Perl data directly.
 *
 * The canonical item is a hash with:
 *
 *   type      normal | checkbox | radio | separator | submenu
 *   label     the text ("" when there is none)
 *   handler   a code reference, when there is one
 *   accel     the accelerator in canonical form ("ctrl+shift+s"), when there is one
 *   disabled  1 or 0
 *   checked   1 or 0
 *   role      a standard item ("copy", "quit", ...), when there is one
 *   submenu   an array of canonical items, for a submenu
 *   id        assigned by the owner (chandra_menu_assign_ids)
 *
 * and whatever else the item had (name, group, icon, shortcut, ...). A
 * separator is { type => 'separator', separator => 1 } alone. The aliases are
 * folded in: action (handler), accelerator (accel), enabled (disabled, its
 * opposite), checkable (type checkbox), separator (type separator) and items
 * (submenu). disabled and separator are the keys Chandra::Tray and
 * Chandra::ContextMenu items have always had.
 */

#ifndef CHANDRA_MENU_H
#define CHANDRA_MENU_H

/* chandra_accel.h and webview.h name the modifiers alike */
typedef char chandra_menu_mods_agree[
    (CHANDRA_MOD_CTRL == WEBVIEW_MENU_MOD_CTRL && CHANDRA_MOD_SHIFT == WEBVIEW_MENU_MOD_SHIFT &&
     CHANDRA_MOD_ALT == WEBVIEW_MENU_MOD_ALT && CHANDRA_MOD_META == WEBVIEW_MENU_MOD_META) ? 1 : -1];

/* ---- item types ------------------------------------------------------------ */

static const char *chandra_menu_types[] = {
    "normal", "checkbox", "radio", "separator", "submenu"   /* enum webview_menu_kind */
};

#define CHANDRA_MENU_TYPE_COUNT ((int)(sizeof(chandra_menu_types) / sizeof(chandra_menu_types[0])))

/* ---- roles: the standard items --------------------------------------------- */

/* One table for Perl and the backends: webview-menu-common.h */
typedef struct webview_menu_role chandra_menu_role;
#define chandra_menu_roles webview_menu_roles
#define CHANDRA_MENU_ROLE_COUNT WEBVIEW_MENU_ROLE_COUNT
#define chandra_menu_role_find webview_menu_role_find

/* The accelerator a role has by default on this platform */
static const char *
chandra_menu_role_accel(const chandra_menu_role *r)
{
#if defined(__APPLE__)
    return r->accel_mac;
#else
    return r->accel_other;
#endif
}

/* ---- helpers --------------------------------------------------------------- */

/* hv_deletes is newer than the perls Chandra supports */
#define CHANDRA_MENU_DELETE(hv, key) \
    (void)hv_delete((hv), (key), (I32)(sizeof(key) - 1), G_DISCARD)

/* A value the hash has and that is defined, else NULL */
static SV *
chandra_menu_get(pTHX_ HV *hv, const char *key)
{
    SV **svp = hv_fetch(hv, key, (I32)strlen(key), 0);
    return (svp && SvOK(*svp)) ? *svp : NULL;
}

static int
chandra_menu_is_array(SV *sv)
{
    return sv && SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVAV;
}

static int
chandra_menu_is_hash(SV *sv)
{
    return sv && SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVHV;
}

static int
chandra_menu_is_code(SV *sv)
{
    return sv && SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVCV;
}

/* "Where: what (item "label")" */
static void
chandra_menu_warn(pTHX_ const char *where, HV *item, const char *what)
{
    SV *label = chandra_menu_get(aTHX_ item, "label");
    if (label)
        warn("%s: %s (item \"%" SVf "\")", where, what, SVfARG(label));
    else
        warn("%s: %s", where, what);
}

/* The type of a canonical item, as an enum webview_menu_kind */
static int
chandra_menu_type_of(pTHX_ HV *item)
{
    SV *sv = chandra_menu_get(aTHX_ item, "type");
    int i;
    if (sv) {
        const char *t = SvPV_nolen(sv);
        for (i = 0; i < CHANDRA_MENU_TYPE_COUNT; i++)
            if (strcmp(t, chandra_menu_types[i]) == 0) return i;
    }
    return WEBVIEW_MENU_NORMAL;
}

/* ---- normalising ------------------------------------------------------------ */

static AV *chandra_menu_normalize_items(pTHX_ SV *items_sv, const char *where);

/* The type an item asks for: its type when that is one, else what it has */
static int
chandra_menu_pick_type(pTHX_ HV *src, const char *where)
{
    SV *sv = chandra_menu_get(aTHX_ src, "type");
    SV *sep, *chk;
    int i;

    if (sv) {
        const char *t = SvPV_nolen(sv);
        for (i = 0; i < CHANDRA_MENU_TYPE_COUNT; i++)
            if (strcmp(t, chandra_menu_types[i]) == 0) return i;
        chandra_menu_warn(aTHX_ where, src, "an unknown type is ignored");
    }
    sep = chandra_menu_get(aTHX_ src, "separator");
    if (sep && SvTRUE(sep)) return WEBVIEW_MENU_SEPARATOR;
    if (chandra_menu_get(aTHX_ src, "submenu") || chandra_menu_get(aTHX_ src, "items"))
        return WEBVIEW_MENU_SUBMENU;
    chk = chandra_menu_get(aTHX_ src, "checkable");
    if (chk && SvTRUE(chk)) return WEBVIEW_MENU_CHECKBOX;
    return WEBVIEW_MENU_NORMAL;
}

/* The accelerator an item asks for, in canonical form, stored in out; the
 * role's when it gives none, none when it gives "" or undef */
static void
chandra_menu_pick_accel(pTHX_ HV *src, HV *out, const chandra_menu_role *role,
                        const char *where)
{
    const char *text = NULL;
    STRLEN len = 0;
    chandra_combo c;
    char canon[256];
    int err;

    if (hv_exists(src, "accel", 5)) {
        SV *sv = chandra_menu_get(aTHX_ src, "accel");
        if (sv) text = SvPV(sv, len);
    } else if (hv_exists(src, "accelerator", 11)) {
        SV *sv = chandra_menu_get(aTHX_ src, "accelerator");
        if (sv) text = SvPV(sv, len);
    } else if (role) {
        text = chandra_menu_role_accel(role);
        len = strlen(text);
    }
    if (!text || !len) return;

    err = chandra_accel_parse(text, len, CHANDRA_MOD_PRIMARY, &c);
    if (err != CHANDRA_ACCEL_OK) {
        SV *msg = sv_2mortal(newSVpvf("the accelerator \"%s\" is ignored: %s",
                                      text, chandra_accel_error(err)));
        chandra_menu_warn(aTHX_ where, src, SvPV_nolen(msg));
        return;
    }
    /* the '+' key is written "plus", so the canonical form parses again */
    if (strcmp(c.key, "+") == 0) {
        strcpy(c.key, "plus");
        c.key_len = 4;
    }
    chandra_combo_format(&c, canon, sizeof(canon), 0);
    (void)hv_stores(out, "accel", newSVpv(canon, 0));
}

/* One item in canonical form: a new hash, or NULL (with a warning) when the
 * item is not a hash */
static HV *
chandra_menu_normalize_item(pTHX_ SV *src_sv, const char *where)
{
    static const char *aliases[] = {
        "action", "accelerator", "enabled", "checkable", "separator", "items"
    };
    HV *src, *out;
    HE *he;
    SV *sv;
    const chandra_menu_role *role = NULL;
    int type;
    size_t i;

    if (!chandra_menu_is_hash(src_sv)) {
        warn("%s: a menu item is a hash reference; this one is skipped", where);
        return NULL;
    }
    src = (HV *)SvRV(src_sv);
    type = chandra_menu_pick_type(aTHX_ src, where);
    out = newHV();
    (void)hv_stores(out, "type", newSVpv(chandra_menu_types[type], 0));
    if (type == WEBVIEW_MENU_SEPARATOR) {
        (void)hv_stores(out, "separator", newSViv(1));
        return out;
    }

    /* what the item has, the aliases folded in below */
    hv_iterinit(src);
    while ((he = hv_iternext(src)) != NULL)
        (void)hv_store_ent(out, hv_iterkeysv(he), newSVsv(HeVAL(he)), 0);
    for (i = 0; i < sizeof(aliases) / sizeof(aliases[0]); i++)
        (void)hv_delete(out, aliases[i], (I32)strlen(aliases[i]), G_DISCARD);
    (void)hv_stores(out, "type", newSVpv(chandra_menu_types[type], 0));

    sv = chandra_menu_get(aTHX_ src, "role");
    if (sv) {
        role = chandra_menu_role_find(SvPV_nolen(sv));
        if (!role) {
            chandra_menu_warn(aTHX_ where, src, "an unknown role is ignored");
            CHANDRA_MENU_DELETE(out, "role");
        }
    }

    if (!chandra_menu_get(aTHX_ src, "label"))
        (void)hv_stores(out, "label", newSVpv(role ? role->label : "", 0));

    sv = chandra_menu_get(aTHX_ src, "handler");
    if (!sv) sv = chandra_menu_get(aTHX_ src, "action");
    CHANDRA_MENU_DELETE(out, "handler");
    if (chandra_menu_is_code(sv))
        (void)hv_stores(out, "handler", newSVsv(sv));
    else if (sv)
        chandra_menu_warn(aTHX_ where, src, "a handler that is not a code reference is ignored");

    CHANDRA_MENU_DELETE(out, "accel");
    chandra_menu_pick_accel(aTHX_ src, out, role, where);

    if (hv_exists(src, "enabled", 7))
        sv = newSViv(SvTRUE(*hv_fetchs(src, "enabled", 0)) ? 0 : 1);
    else if (hv_exists(src, "disabled", 8))
        sv = newSViv(SvTRUE(*hv_fetchs(src, "disabled", 0)) ? 1 : 0);
    else
        sv = newSViv(0);
    (void)hv_stores(out, "disabled", sv);

    sv = chandra_menu_get(aTHX_ src, "checked");
    (void)hv_stores(out, "checked", newSViv((sv && SvTRUE(sv)) ? 1 : 0));

    sv = chandra_menu_get(aTHX_ src, "id");
    if (sv && (!looks_like_number(sv) || SvIV(sv) < 1)) {
        chandra_menu_warn(aTHX_ where, src, "an id that is not a positive number is ignored");
        CHANDRA_MENU_DELETE(out, "id");
    }

    CHANDRA_MENU_DELETE(out, "submenu");
    if (type == WEBVIEW_MENU_SUBMENU) {
        sv = chandra_menu_get(aTHX_ src, "submenu");
        if (!sv) sv = chandra_menu_get(aTHX_ src, "items");
        if (sv && !chandra_menu_is_array(sv)) {
            chandra_menu_warn(aTHX_ where, src, "a submenu that is not an array reference is empty");
            sv = NULL;
        }
        (void)hv_stores(out, "submenu",
            newRV_noinc((SV *)(sv ? chandra_menu_normalize_items(aTHX_ sv, where) : newAV())));
    }
    return out;
}

/* A list of items in canonical form; what is not a hash is skipped */
static AV *
chandra_menu_normalize_items(pTHX_ SV *items_sv, const char *where)
{
    AV *out = newAV();
    AV *src;
    SSize_t i, n;

    if (!chandra_menu_is_array(items_sv)) {
        warn("%s: menu items are an array reference", where);
        return out;
    }
    src = (AV *)SvRV(items_sv);
    n = av_len(src) + 1;
    for (i = 0; i < n; i++) {
        SV **svp = av_fetch(src, i, 0);
        HV *item = chandra_menu_normalize_item(aTHX_ svp ? *svp : &PL_sv_undef, where);
        if (item) av_push(out, newRV_noinc((SV *)item));
    }
    return out;
}

/* ---- changing an item ------------------------------------------------------ */

/* What an item becomes with changes (key, value pairs) over it, ready for
 * chandra_menu_normalize_item: a new hash. A change given by an alias replaces
 * the key it stands for (action the handler, accelerator accel, items the
 * submenu, enabled disabled); one that implies a type (checkable, separator,
 * submenu, items) has the type worked out again unless a type is given too; a
 * handler or action of undef takes the item's away, and one that is not code
 * is refused and the item keeps its own. */
static HV *
chandra_menu_merge_update(pTHX_ HV *item, SV **pairs, int npairs, const char *where)
{
    static const char *replaces[][2] = {
        { "action", "handler" }, { "accelerator", "accel" },
        { "items", "submenu" },  { "enabled", "disabled" },
    };
    HV *src = newHV();
    HE *he;
    int i, retype = 0, typed = 0;
    size_t r;

    hv_iterinit(item);
    while ((he = hv_iternext(item)) != NULL)
        (void)hv_store_ent(src, hv_iterkeysv(he), newSVsv(HeVAL(he)), 0);

    for (i = 0; i + 1 < npairs; i += 2) {
        const char *k = SvPV_nolen(pairs[i]);
        SV *v = pairs[i + 1];
        if ((strEQ(k, "handler") || strEQ(k, "action")) && !chandra_menu_is_code(v)) {
            if (SvOK(v)) {
                chandra_menu_warn(aTHX_ where, item, "a handler that is not a code reference is ignored");
            } else {
                CHANDRA_MENU_DELETE(src, "handler");
                CHANDRA_MENU_DELETE(src, "action");
            }
            continue;
        }
        for (r = 0; r < sizeof(replaces) / sizeof(replaces[0]); r++)
            if (strEQ(k, replaces[r][0]))
                (void)hv_delete(src, replaces[r][1], (I32)strlen(replaces[r][1]), G_DISCARD);
        if (strEQ(k, "type")) typed = 1;
        if (strEQ(k, "checkable") || strEQ(k, "separator") ||
            strEQ(k, "submenu") || strEQ(k, "items")) retype = 1;
        (void)hv_store(src, k, (I32)strlen(k), newSVsv(v), 0);
    }
    if (retype && !typed) CHANDRA_MENU_DELETE(src, "type");
    return src;
}

/* ---- ids ------------------------------------------------------------------- */

/* The item at i of a canonical list, or NULL for anything else */
static HV *
chandra_menu_item_at(pTHX_ AV *items, SSize_t i)
{
    SV **svp = av_fetch(items, i, 0);
    return (svp && chandra_menu_is_hash(*svp)) ? (HV *)SvRV(*svp) : NULL;
}

static AV *
chandra_menu_submenu_of(pTHX_ HV *item)
{
    SV *sv = chandra_menu_get(aTHX_ item, "submenu");
    return chandra_menu_is_array(sv) ? (AV *)SvRV(sv) : NULL;
}

static IV
chandra_menu_max_id(pTHX_ AV *items)
{
    IV max = 0;
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *id;
        AV *sub;
        if (!item) continue;
        id = chandra_menu_get(aTHX_ item, "id");
        if (id && SvIV(id) > max) max = SvIV(id);
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) {
            IV m = chandra_menu_max_id(aTHX_ sub);
            if (m > max) max = m;
        }
    }
    return max;
}

static void
chandra_menu_assign_in(pTHX_ AV *items, SV *next, HV *handlers, HV *seen, const char *where)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *id_sv, *handler;
        IV id;
        char key[32];
        int klen;
        AV *sub;

        if (!item || chandra_menu_type_of(aTHX_ item) == WEBVIEW_MENU_SEPARATOR) continue;

        id_sv = chandra_menu_get(aTHX_ item, "id");
        id = id_sv ? SvIV(id_sv) : 0;
        klen = my_snprintf(key, sizeof(key), "%" IVdf, id);
        if (id > 0 && hv_exists(seen, key, klen)) {
            chandra_menu_warn(aTHX_ where, item, "an id used twice is replaced");
            id = 0;
        }
        if (id < 1) {
            id = SvIV(next);
            sv_setiv(next, id + 1);
            (void)hv_stores(item, "id", newSViv(id));
            klen = my_snprintf(key, sizeof(key), "%" IVdf, id);
        }
        (void)hv_store(seen, key, klen, newSViv(1), 0);

        handler = chandra_menu_get(aTHX_ item, "handler");
        if (chandra_menu_is_code(handler))
            (void)hv_store(handlers, key, klen, newSVsv(handler), 0);

        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) chandra_menu_assign_in(aTHX_ sub, next, handlers, seen, where);
    }
}

/* Gives every item but the separators an id, from the owner's _next_id, and
 * files each handler in the owner's _handlers under its id. Items keep an id
 * they have: run again over the same items it changes nothing, and new ids are
 * above every id already in use. */
static void
chandra_menu_assign_ids(pTHX_ HV *owner, AV *items, const char *where)
{
    SV **next_svp = hv_fetchs(owner, "_next_id", 1);
    SV *handlers_sv = chandra_menu_get(aTHX_ owner, "_handlers");
    HV *handlers, *seen;
    IV max = chandra_menu_max_id(aTHX_ items);

    if (!SvOK(*next_svp) || SvIV(*next_svp) < 1) sv_setiv(*next_svp, 1);
    if (SvIV(*next_svp) <= max) sv_setiv(*next_svp, max + 1);
    if (chandra_menu_is_hash(handlers_sv)) {
        handlers = (HV *)SvRV(handlers_sv);
    } else {
        handlers = newHV();
        (void)hv_stores(owner, "_handlers", newRV_noinc((SV *)handlers));
    }
    seen = (HV *)sv_2mortal((SV *)newHV());
    chandra_menu_assign_in(aTHX_ items, *next_svp, handlers, seen, where);
}

/* ---- where an item is -------------------------------------------------------------- */

/* The list an item is in, searching from items, with its index there; NULL
 * when it is not there */
static AV *
chandra_menu_locate(pTHX_ AV *items, HV *want, SSize_t *index)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        AV *sub;
        if (!item) continue;
        if (item == want) {
            *index = i;
            return items;
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) {
            AV *found = chandra_menu_locate(aTHX_ sub, want, index);
            if (found) return found;
        }
    }
    return NULL;
}

static AV *
chandra_menu_parent_of(pTHX_ AV *items, HV *want)
{
    SSize_t index;
    return chandra_menu_locate(aTHX_ items, want, &index);
}

/* ---- replacing and removing an item --------------------------------------------- */

static void chandra_menu_forget_handlers(pTHX_ HV *handlers, AV *items);

/* item takes the canonical form of src (an item with changes over it, from
 * chandra_menu_merge_update), keeping its place, its identity and its id; the
 * handlers it had are forgotten, and its new handler and submenu items' are
 * filed with the owner */
static void
chandra_menu_replace_item(pTHX_ HV *owner, HV *item, HV *src, const char *where)
{
    SV *src_rv = sv_2mortal(newRV_noinc((SV *)src));
    HV *out = chandra_menu_normalize_item(aTHX_ src_rv, where);
    SV *handlers = chandra_menu_get(aTHX_ owner, "_handlers");
    HE *he;
    /* the handlers the item had, and its submenu's: the new ones are filed below */
    if (chandra_menu_is_hash(handlers)) {
        AV *one = (AV *)sv_2mortal((SV *)newAV());
        av_push(one, newRV_inc((SV *)item));
        chandra_menu_forget_handlers(aTHX_ (HV *)SvRV(handlers), one);
    }
    hv_clear(item);
    hv_iterinit(out);
    while ((he = hv_iternext(out)) != NULL)
        (void)hv_store_ent(item, hv_iterkeysv(he), SvREFCNT_inc(HeVAL(he)), 0);
    SvREFCNT_dec((SV *)out);
    chandra_menu_assign_ids(aTHX_ owner, (AV *)SvRV(*hv_fetchs(owner, "_items", 0)), where);
}

/* Forgets the handlers of the items (the owner's _handlers), submenus too */
static void
chandra_menu_forget_handlers(pTHX_ HV *handlers, AV *items)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *id;
        AV *sub;
        if (!item) continue;
        id = chandra_menu_get(aTHX_ item, "id");
        if (id) {
            STRLEN len;
            const char *k = SvPV(id, len);
            (void)hv_delete(handlers, k, (I32)len, G_DISCARD);
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) chandra_menu_forget_handlers(aTHX_ handlers, sub);
    }
}

/* Takes an item (found in the owner's menu) out of it, wherever it is, with its
 * handler and those of its submenu. A hole in its list becomes an undef. */
static void
chandra_menu_remove_item(pTHX_ HV *owner, HV *item)
{
    AV *root = (AV *)SvRV(*hv_fetchs(owner, "_items", 0));
    SSize_t index, k, n;
    AV *list = chandra_menu_locate(aTHX_ root, item, &index);
    SV *handlers = chandra_menu_get(aTHX_ owner, "_handlers");
    AV *kept = (AV *)sv_2mortal((SV *)newAV());

    if (chandra_menu_is_hash(handlers)) {
        AV *one = (AV *)sv_2mortal((SV *)newAV());
        av_push(one, newRV_inc((SV *)item));
        chandra_menu_forget_handlers(aTHX_ (HV *)SvRV(handlers), one);
    }
    n = av_len(list) + 1;
    for (k = 0; k < n; k++) {
        SV **svp;
        if (k == index) continue;
        svp = av_fetch(list, k, 0);
        av_push(kept, svp ? SvREFCNT_inc(*svp) : newSV(0));
    }
    av_clear(list);
    for (k = 0; k < n - 1; k++)
        av_push(list, SvREFCNT_inc(*av_fetch(kept, k, 0)));
}

/* ---- the C tree -------------------------------------------------------------- */

/* radio items of one group share a number: named groups across the menu,
 * unnamed ones within their own submenu */
typedef struct {
    HV *groups;
    int next_group;
} chandra_menu_build_ctx;

static struct webview_menu_item *
chandra_menu_build_level(pTHX_ chandra_menu_build_ctx *ctx, AV *items, int *count)
{
    SSize_t i, n = av_len(items) + 1;
    struct webview_menu_item *out;
    int k = 0;
    char level_group[64];
    int level_len = my_snprintf(level_group, sizeof(level_group), "\001%p", (void *)items);

    Newxz(out, n > 0 ? n : 1, struct webview_menu_item);
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        struct webview_menu_item *it;
        SV *sv;
        AV *sub;
        if (!item) continue;
        it = &out[k++];
        it->kind = chandra_menu_type_of(aTHX_ item);
        it->is_separator = it->kind == WEBVIEW_MENU_SEPARATOR;
        if (it->is_separator) continue;

        sv = chandra_menu_get(aTHX_ item, "id");
        it->id = sv ? (int)SvIV(sv) : 0;
        sv = chandra_menu_get(aTHX_ item, "label");
        it->label = savepv(sv ? SvPVutf8_nolen(sv) : "");
        sv = chandra_menu_get(aTHX_ item, "disabled");
        it->is_disabled = (sv && SvTRUE(sv)) ? 1 : 0;
        sv = chandra_menu_get(aTHX_ item, "checked");
        it->is_checked = (sv && SvTRUE(sv)) ? 1 : 0;
        sv = chandra_menu_get(aTHX_ item, "role");
        if (sv) it->role = savepv(SvPV_nolen(sv));
        it->has_handler = chandra_menu_is_code(chandra_menu_get(aTHX_ item, "handler"));

        sv = chandra_menu_get(aTHX_ item, "accel");
        if (sv) {
            chandra_combo c;
            STRLEN len;
            const char *text = SvPV(sv, len);
            if (chandra_accel_parse(text, len, CHANDRA_MOD_PRIMARY, &c) == CHANDRA_ACCEL_OK) {
                it->accel_mods = c.mods;
                it->accel_key = savepv(c.key);
            }
        }

        if (it->kind == WEBVIEW_MENU_RADIO) {
            STRLEN glen;
            const char *g;
            SV **gsvp;
            sv = chandra_menu_get(aTHX_ item, "group");
            if (sv) {
                g = SvPV(sv, glen);
            } else {
                g = level_group;
                glen = (STRLEN)level_len;
            }
            gsvp = hv_fetch(ctx->groups, g, (I32)glen, 0);
            if (gsvp) {
                it->radio_group = (int)SvIV(*gsvp);
            } else {
                it->radio_group = ++ctx->next_group;
                (void)hv_store(ctx->groups, g, (I32)glen, newSViv(it->radio_group), 0);
            }
        }

        sub = chandra_menu_submenu_of(aTHX_ item);
        if (it->kind == WEBVIEW_MENU_SUBMENU && sub)
            it->submenu = chandra_menu_build_level(aTHX_ ctx, sub, &it->submenu_count);
    }
    *count = k;
    return out;
}

/* The C tree of a canonical list. Free it with chandra_menu_free_c. */
static struct webview_menu_item *
chandra_menu_build_c(pTHX_ AV *items, int *count)
{
    chandra_menu_build_ctx ctx;
    ctx.groups = (HV *)sv_2mortal((SV *)newHV());
    ctx.next_group = 0;
    return chandra_menu_build_level(aTHX_ &ctx, items, count);
}

static void
chandra_menu_free_c(struct webview_menu_item *items, int count)
{
    int i;
    for (i = 0; i < count; i++) {
        struct webview_menu_item *it = &items[i];
        Safefree(it->label);
        Safefree(it->role);
        Safefree(it->accel_key);
        if (it->submenu) chandra_menu_free_c(it->submenu, it->submenu_count);
    }
    Safefree(items);
}

/* The C tree back as Perl data, to see what a backend is given */
static AV *
chandra_menu_c_dump(pTHX_ const struct webview_menu_item *items, int count)
{
    AV *out = newAV();
    int i;
    for (i = 0; i < count; i++) {
        const struct webview_menu_item *it = &items[i];
        HV *hv = newHV();
        (void)hv_stores(hv, "kind", newSVpv(chandra_menu_types[it->kind], 0));
        (void)hv_stores(hv, "separator", newSViv(it->is_separator));
        if (!it->is_separator) {
            SV *label = newSVpv(it->label, 0);
            SvUTF8_on(label);
            (void)hv_stores(hv, "id", newSViv(it->id));
            (void)hv_stores(hv, "label", label);
            (void)hv_stores(hv, "disabled", newSViv(it->is_disabled));
            (void)hv_stores(hv, "checked", newSViv(it->is_checked));
            (void)hv_stores(hv, "role", it->role ? newSVpv(it->role, 0) : newSV(0));
            (void)hv_stores(hv, "accel_mods", newSVuv(it->accel_mods));
            (void)hv_stores(hv, "accel_key", it->accel_key ? newSVpv(it->accel_key, 0) : newSV(0));
            (void)hv_stores(hv, "radio_group", newSViv(it->radio_group));
            (void)hv_stores(hv, "has_handler", newSViv(it->has_handler));
            if (it->submenu)
                (void)hv_stores(hv, "submenu",
                    newRV_noinc((SV *)chandra_menu_c_dump(aTHX_ it->submenu, it->submenu_count)));
        }
        av_push(out, newRV_noinc((SV *)hv));
    }
    return out;
}

/* ---- finding an item ---------------------------------------------------------- */

/* by "id" (a number) or "name", anywhere in the tree */
static HV *
chandra_menu_find_by(pTHX_ AV *items, const char *field, const char *want, STRLEN want_len)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *sv;
        AV *sub;
        if (!item) continue;
        sv = chandra_menu_get(aTHX_ item, field);
        if (sv) {
            STRLEN len;
            const char *v = SvPV(sv, len);
            if (len == want_len && memcmp(v, want, len) == 0) return item;
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) {
            HV *found = chandra_menu_find_by(aTHX_ sub, field, want, want_len);
            if (found) return found;
        }
    }
    return NULL;
}

/* by a path of labels, "File/Save", one level each */
static HV *
chandra_menu_find_path(pTHX_ AV *items, const char *path, STRLEN len)
{
    const char *slash = memchr(path, '/', len);
    STRLEN seg = slash ? (STRLEN)(slash - path) : len;
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *label;
        STRLEN llen;
        const char *l;
        if (!item) continue;
        label = chandra_menu_get(aTHX_ item, "label");
        if (!label) continue;
        l = SvPV(label, llen);
        if (llen != seg || memcmp(l, path, seg) != 0) continue;
        if (!slash) return item;
        {
            AV *sub = chandra_menu_submenu_of(aTHX_ item);
            if (sub) return chandra_menu_find_path(aTHX_ sub, slash + 1, len - seg - 1);
        }
    }
    return NULL;
}

/* An item by its id (all digits), its name, or its labels: "Save" anywhere,
 * "File/Save" by path. A number that is no item's id is tried as a name and a
 * label too. NULL when there is none. */
static HV *
chandra_menu_find(pTHX_ AV *items, SV *key_sv)
{
    STRLEN len, i;
    const char *key = SvPV(key_sv, len);
    int digits = 1;
    HV *found;

    if (!len) return NULL;   /* an empty key names nothing */
    for (i = 0; i < len; i++)
        if (key[i] < '0' || key[i] > '9') { digits = 0; break; }
    if (digits) {
        found = chandra_menu_find_by(aTHX_ items, "id", key, len);
        if (found) return found;   /* else it may be a name or a label, "2024" */
    }

    found = chandra_menu_find_by(aTHX_ items, "name", key, len);
    if (found) return found;
    if (memchr(key, '/', len)) return chandra_menu_find_path(aTHX_ items, key, len);
    return chandra_menu_find_by(aTHX_ items, "label", key, len);
}

/* ---- JSON ----------------------------------------------------------------------- */

/* A copy that JSON can hold: a handler becomes has_handler => 1 */
static AV *
chandra_menu_plain(pTHX_ AV *items)
{
    AV *out = newAV();
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        HV *copy;
        HE *he;
        if (!item) continue;
        copy = newHV();
        hv_iterinit(item);
        while ((he = hv_iternext(item)) != NULL) {
            SV *key = hv_iterkeysv(he);
            SV *val = HeVAL(he);
            if (strEQ(SvPV_nolen(key), "handler")) {
                (void)hv_stores(copy, "has_handler", newSViv(1));
            } else if (strEQ(SvPV_nolen(key), "accel")) {
                /* and how this platform's menus show it */
                chandra_combo c;
                char shown[128];
                STRLEN len;
                const char *text = SvPV(val, len);
                (void)hv_store_ent(copy, key, newSVsv(val), 0);
                if (chandra_accel_parse(text, len, CHANDRA_MOD_PRIMARY, &c) == CHANDRA_ACCEL_OK) {
                    SV *d;
#if defined(__APPLE__)
                    chandra_accel_display(&c, 1, shown, sizeof(shown));
#else
                    chandra_accel_display(&c, 0, shown, sizeof(shown));
#endif
                    d = newSVpv(shown, 0);
                    SvUTF8_on(d);
                    (void)hv_stores(copy, "accel_display", d);
                }
            } else if (strEQ(SvPV_nolen(key), "submenu") && chandra_menu_is_array(val)) {
                (void)hv_stores(copy, "submenu",
                    newRV_noinc((SV *)chandra_menu_plain(aTHX_ (AV *)SvRV(val))));
            } else {
                (void)hv_store_ent(copy, key, newSVsv(val), 0);
            }
        }
        av_push(out, newRV_noinc((SV *)copy));
    }
    return out;
}

/* Data as JSON, keys sorted, a new SV. For a page (for_js) it is ASCII: every
 * character beyond it escaped, which JavaScript takes in any string context;
 * else UTF-8 bytes. Objects and code among the data do not stop it. */
static SV *
chandra_menu_encode(pTHX_ SV *data, int for_js)
{
    static const char *common[] = { "canonical", "allow_blessed", "allow_unknown" };
    SV *result;
    size_t i;
    dSP;

    load_module(PERL_LOADMOD_NOIMPORT, newSVpvs("Cpanel::JSON::XS"), NULL);
    ENTER; SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVpvs("Cpanel::JSON::XS")));
    PUTBACK;
    call_method("new", G_SCALAR);   /* G_SCALAR: exactly one value back */
    SPAGAIN;
    {
        SV *json = POPs;
        for (i = 0; i < sizeof(common) / sizeof(common[0]) + 1; i++) {
            const char *opt = i < sizeof(common) / sizeof(common[0])
                ? common[i] : (for_js ? "ascii" : "utf8");
            PUSHMARK(SP);
            XPUSHs(json);
            XPUSHs(&PL_sv_yes);
            PUTBACK;
            call_method(opt, G_DISCARD);
            SPAGAIN;
        }
        PUSHMARK(SP);
        XPUSHs(json);
        XPUSHs(data);
        PUTBACK;
        call_method("encode", G_SCALAR);
        SPAGAIN;
        result = newSVsv(POPs);
        PUTBACK;
    }
    FREETMPS; LEAVE;
    return result;
}

/* The items as JSON (UTF-8, keys sorted), a new SV */
static SV *
chandra_menu_to_json(pTHX_ AV *items)
{
    return chandra_menu_encode(aTHX_ sv_2mortal(newRV_noinc((SV *)chandra_menu_plain(aTHX_ items))), 0);
}

/* The items as JSON for a page: ASCII, keys sorted, a new SV */
static SV *
chandra_menu_to_js(pTHX_ AV *items)
{
    return chandra_menu_encode(aTHX_ sv_2mortal(newRV_noinc((SV *)chandra_menu_plain(aTHX_ items))), 1);
}

/* ---- dispatch ---------------------------------------------------------------- */

/* How a handler is called */
#define CHANDRA_MENU_ARGS_ITEM    0   /* handler($item, $owner): Chandra::Menu, Chandra::Tray */
#define CHANDRA_MENU_ARGS_CHECKED 1   /* handler($checked) for a checkbox or radio, else
                                         handler(): Chandra::ContextMenu */

/* Unchecks the radio items of a named group, anywhere below items, but keep */
static void
chandra_menu_uncheck_group(pTHX_ AV *items, const char *group, HV *keep)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        AV *sub;
        if (!item) continue;
        if (item != keep && chandra_menu_type_of(aTHX_ item) == WEBVIEW_MENU_RADIO) {
            SV *g = chandra_menu_get(aTHX_ item, "group");
            if (g && strEQ(SvPV_nolen(g), group))
                (void)hv_stores(item, "checked", newSViv(0));
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) chandra_menu_uncheck_group(aTHX_ sub, group, keep);
    }
}

/* A click on a checkbox toggles it (or sets it to checked, when given); on a
 * radio item it checks it and unchecks the others of its group: a named group
 * anywhere in the menu, an unnamed one in the same list, as the C tree groups
 * them. Returns 1 when the state changed. */
static int
chandra_menu_update_state(pTHX_ AV *root, HV *item, SV *checked)
{
    int type = chandra_menu_type_of(aTHX_ item);
    if (type == WEBVIEW_MENU_CHECKBOX) {
        SV *old = chandra_menu_get(aTHX_ item, "checked");
        int now = checked ? (SvTRUE(checked) ? 1 : 0) : !(old && SvTRUE(old));
        (void)hv_stores(item, "checked", newSViv(now));
        return 1;
    }
    if (type == WEBVIEW_MENU_RADIO) {
        SV *group = chandra_menu_get(aTHX_ item, "group");
        (void)hv_stores(item, "checked", newSViv(1));
        if (group) {
            chandra_menu_uncheck_group(aTHX_ root, SvPV_nolen(group), item);
        } else {
            /* the item was found under root, so it has a list */
            AV *list = chandra_menu_parent_of(aTHX_ root, item);
            SSize_t i, n = av_len(list) + 1;
            for (i = 0; i < n; i++) {
                HV *other = chandra_menu_item_at(aTHX_ list, i);
                if (other && other != item
                    && chandra_menu_type_of(aTHX_ other) == WEBVIEW_MENU_RADIO
                    && !chandra_menu_get(aTHX_ other, "group"))
                    (void)hv_stores(other, "checked", newSViv(0));
            }
        }
        return 1;
    }
    return 0;
}

/* Reports a handler that died: to the Chandra::Error handlers, and as a
 * warning. The error is copied first (the Chandra::Error handlers run under
 * G_EVAL, which empties $@) and $@ is cleared after: it has been dealt with. */
static void
chandra_menu_report(pTHX_ const char *where, const char *what)
{
    SV *error = sv_2mortal(newSVsv(ERRSV));
    SV *context = sv_2mortal(newSVpvf("%s %s", where, what));
    HV *err = chandra_error_capture(aTHX_ error, SvPV_nolen(context), 0);
    SvREFCNT_dec((SV *)err);
    warn("%s: the handler of %s died: %" SVf, where, what, SVfARG(error));
    sv_setpvs(ERRSV, "");
}

/* Calls a handler under G_EVAL with the arguments already on a new mark */
static void
chandra_menu_call(pTHX_ SV *handler, SV **args, int nargs, const char *where, const char *what)
{
    dSP;
    SV *cb;
    int i;
    ENTER; SAVETMPS;
    /* a copy: the handler may replace itself while it runs */
    cb = sv_2mortal(newSVsv(handler));
    PUSHMARK(SP);
    EXTEND(SP, nargs);
    for (i = 0; i < nargs; i++) PUSHs(args[i]);
    PUTBACK;
    call_sv(cb, G_DISCARD | G_EVAL);
    /* SvTRUE tests its argument for NULL first, and ERRSV never is */
    if (SvTRUE(ERRSV)) /* # uncoverable condition right count:1 */
        chandra_menu_report(aTHX_ where, what);
    FREETMPS; LEAVE;
}

/* What a click on item id of an owner (a hash with _items, _handlers and,
 * optionally, _on_activate) does: a disabled or unknown item nothing; a
 * checkbox or radio item changes state first; then the item's handler runs,
 * or the owner's _on_activate when the item has none. A handler that dies is
 * reported and the click is over. *changed says whether the state changed, for
 * the owner to show it. Returns 1 when a handler ran. */
static int
chandra_menu_dispatch(pTHX_ SV *owner_sv, IV id, int style, SV *checked,
                      int *changed, const char *where)
{
    HV *owner, *item;
    AV *items;
    SV *items_sv, *handlers_sv, *disabled, *handler = NULL;
    SV *args[2];
    int nargs = 0;
    char key[32], what[48];
    int klen;

    *changed = 0;
    if (!chandra_menu_is_hash(owner_sv)) return 0;
    owner = (HV *)SvRV(owner_sv);
    items_sv = chandra_menu_get(aTHX_ owner, "_items");
    if (!chandra_menu_is_array(items_sv)) return 0;
    items = (AV *)SvRV(items_sv);

    klen = my_snprintf(key, sizeof(key), "%" IVdf, id);
    item = chandra_menu_find_by(aTHX_ items, "id", key, (STRLEN)klen);
    if (!item) return 0;
    disabled = chandra_menu_get(aTHX_ item, "disabled");
    if (disabled && SvTRUE(disabled)) return 0;

    *changed = chandra_menu_update_state(aTHX_ items, item, checked);

    handlers_sv = chandra_menu_get(aTHX_ owner, "_handlers");
    if (chandra_menu_is_hash(handlers_sv)) {
        SV **h = hv_fetch((HV *)SvRV(handlers_sv), key, klen, 0);
        if (h && chandra_menu_is_code(*h)) handler = *h;
    }
    if (!handler) {
        SV *fallback = chandra_menu_get(aTHX_ owner, "_on_activate");
        if (chandra_menu_is_code(fallback)) handler = fallback;
    }
    if (!handler) return 0;

    if (style == CHANDRA_MENU_ARGS_ITEM) {
        args[nargs++] = sv_2mortal(newRV_inc((SV *)item));
        args[nargs++] = sv_2mortal(newRV_inc((SV *)owner));
    } else {
        int type = chandra_menu_type_of(aTHX_ item);
        if (type == WEBVIEW_MENU_CHECKBOX || type == WEBVIEW_MENU_RADIO)
            args[nargs++] = sv_2mortal(newSVsv(*hv_fetchs(item, "checked", 0)));
    }
    my_snprintf(what, sizeof(what), "item %" IVdf, id);
    chandra_menu_call(aTHX_ handler, args, nargs, where, what);
    return 1;
}

/* ---- a code reference that dispatches ------------------------------------------ */

/* Marks the magic that ties a dispatching code reference to its owner */
static MGVTBL chandra_menu_closure_vtbl;

/* A code reference running fn, which finds its owner with
 * chandra_menu_closure_owner. The owner is held weakly: once it is gone the
 * code does nothing. */
static SV *
chandra_menu_closure(pTHX_ SV *owner_sv, XSUBADDR_t fn)
{
    CV *cv = newXS(NULL, fn, __FILE__);
    SV *weak = newRV_inc(SvRV(owner_sv));
    sv_rvweaken(weak);
    /* the magic takes a reference to weak, and frees it with the code */
    sv_magicext((SV *)cv, weak, PERL_MAGIC_ext, &chandra_menu_closure_vtbl, NULL, 0);
    SvREFCNT_dec(weak);
    return newRV_noinc((SV *)cv);
}

/* The owner of a code reference made by chandra_menu_closure, NULL once gone */
static SV *
chandra_menu_closure_owner(pTHX_ CV *cv)
{
    MAGIC *mg = mg_find((SV *)cv, PERL_MAGIC_ext);
    return SvROK(mg->mg_obj) ? mg->mg_obj : NULL;
}

/* The dispatching code of a Chandra::Menu: called with an item id */
static XS(xs_chandra_menu_dispatch_closure)
{
    dXSARGS;
    SV *owner = chandra_menu_closure_owner(aTHX_ cv);
    IV id = (items > 0) ? SvIV(ST(0)) : 0;
    int changed;
    if (owner)
        (void)chandra_menu_dispatch(aTHX_ owner, id, CHANDRA_MENU_ARGS_ITEM, NULL,
                                    &changed, "Chandra::Menu");
    XSRETURN_EMPTY;
}

#ifdef WEBVIEW_GTK
/* ---- a GTK menu read back: the tray's, the menu bar (the test doors) ---------- */

static void *
chandra_menu_gtk_collect(void *ctx, const struct webview_menu_gtk_info *info)
{
    dTHX;
    AV *list = (AV *)ctx;
    HV *hv = newHV();
    av_push(list, newRV_noinc((SV *)hv));
    (void)hv_stores(hv, "separator", newSViv(info->separator));
    if (info->separator) return NULL;
    {
        SV *label = newSVpv(info->label, 0);
        SvUTF8_on(label);
        (void)hv_stores(hv, "label", label);
    }
    (void)hv_stores(hv, "sensitive", newSViv(info->sensitive));
    (void)hv_stores(hv, "check", newSViv(info->check));
    (void)hv_stores(hv, "radio", newSViv(info->radio));
    (void)hv_stores(hv, "active", newSViv(info->active));
    if (info->accel) {
        SV *accel = newSVpv(info->accel, 0);
        SvUTF8_on(accel);
        (void)hv_stores(hv, "accel", accel);
    }
    (void)hv_stores(hv, "accel_live", newSViv(info->accel_live));
    if (info->submenu) {
        AV *sub = newAV();
        (void)hv_stores(hv, "submenu", newRV_noinc((SV *)sub));
        return sub;
    }
    return NULL;
}
#endif /* WEBVIEW_GTK */

#endif /* CHANDRA_MENU_H */
