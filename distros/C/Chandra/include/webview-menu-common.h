/*
 * webview-menu-common.h - what the native menu backends share: the standard
 * items (roles) and what choosing an item does
 *
 * Plain C. webview.h includes it with the implementation, before the backend,
 * and chandra_menu.h takes its roles from the same table, so the label and
 * accelerator Perl gives a role and what the backend does with it cannot drift
 * apart. The stand-in Objective-C runtime of xt/cocoa_menu/ includes it too.
 */

#ifndef WEBVIEW_MENU_COMMON_H
#define WEBVIEW_MENU_COMMON_H

/* Static, and not every backend uses all of them */
#if defined(__GNUC__) || defined(__clang__)
#  define WEBVIEW_MENU_FN static __attribute__((unused))
#else
#  define WEBVIEW_MENU_FN static
#endif

/* ---- roles: the standard items ---------------------------------------------- */

struct webview_menu_role {
  const char *name;
  const char *label;
  const char *accel_mac;    /* the accelerator it has by default on macOS */
  const char *accel_other;  /* and elsewhere; "" for none */
  const char *selector;     /* the Cocoa action, NULL where Chandra acts itself */
  int edit;                 /* an editing command: the web view takes its keys itself */
};

static const struct webview_menu_role webview_menu_roles[] = {
  { "about",              "About",                  "",                "",            "orderFrontStandardAboutPanel:", 0 },
  { "hide",               "Hide",                   "mod+h",           "",            "hide:", 0 },
  { "hideothers",         "Hide Others",            "alt+mod+h",       "",            "hideOtherApplications:", 0 },
  { "unhide",             "Show All",               "",                "",            "unhideAllApplications:", 0 },
  { "quit",               "Quit",                   "mod+q",           "mod+q",       "terminate:", 0 },
  { "undo",               "Undo",                   "mod+z",           "mod+z",       "undo:", 1 },
  { "redo",               "Redo",                   "shift+mod+z",     "shift+mod+z", "redo:", 1 },
  { "cut",                "Cut",                    "mod+x",           "mod+x",       "cut:", 1 },
  { "copy",               "Copy",                   "mod+c",           "mod+c",       "copy:", 1 },
  { "paste",              "Paste",                  "mod+v",           "mod+v",       "paste:", 1 },
  { "pasteandmatchstyle", "Paste and Match Style",  "alt+shift+mod+v", "shift+mod+v", "pasteAsPlainText:", 0 },
  { "delete",             "Delete",                 "",                "",            "delete:", 1 },
  { "selectall",          "Select All",             "mod+a",           "mod+a",       "selectAll:", 1 },
  { "reload",             "Reload",                 "mod+r",           "mod+r",       "reload:", 0 },
  { "forcereload",        "Force Reload",           "shift+mod+r",     "shift+mod+r", "reloadFromOrigin:", 0 },
  { "toggledevtools",     "Toggle Developer Tools", "alt+mod+i",       "shift+mod+i", NULL, 0 },
  { "resetzoom",          "Actual Size",            "mod+0",           "mod+0",       NULL, 0 },
  { "zoomin",             "Zoom In",                "mod+plus",        "mod+plus",    NULL, 0 },
  { "zoomout",            "Zoom Out",               "mod+minus",       "mod+minus",   NULL, 0 },
  { "togglefullscreen",   "Toggle Full Screen",     "ctrl+mod+f",      "f11",         "toggleFullScreen:", 0 },
  { "minimize",           "Minimize",               "mod+m",           "",            "performMiniaturize:", 0 },
  { "zoom",               "Zoom",                   "",                "",            "performZoom:", 0 },
  { "close",              "Close Window",           "mod+w",           "mod+w",       "performClose:", 0 },
  { "front",              "Bring All to Front",     "",                "",            "arrangeInFront:", 0 },
};

#define WEBVIEW_MENU_ROLE_COUNT \
  ((int)(sizeof(webview_menu_roles) / sizeof(webview_menu_roles[0])))

WEBVIEW_MENU_FN const struct webview_menu_role *webview_menu_role_find(const char *name) {
  int i;
  for (i = 0; i < WEBVIEW_MENU_ROLE_COUNT; i++)
    if (strcmp(webview_menu_roles[i].name, name) == 0) return &webview_menu_roles[i];
  return NULL;
}

/* An editing role (copy, paste, ...) that the web view does on its own key
 * press. GTK and Windows show its accelerator without taking the key, so the
 * page's text fields keep theirs. */
WEBVIEW_MENU_FN int webview_menu_role_is_edit(const char *name) {
  const struct webview_menu_role *r = name ? webview_menu_role_find(name) : NULL;
  return r ? r->edit : 0;
}

/* ---- choosing an item ----------------------------------------------------------- */

WEBVIEW_MENU_FN int webview_menu_is_submenu(const struct webview_menu_item *it) {
  return it->kind == WEBVIEW_MENU_SUBMENU || it->submenu_count > 0;
}

/* The item with this id anywhere in the tree, NULL for none */
WEBVIEW_MENU_FN struct webview_menu_item *webview_menu_find_id(struct webview_menu_item *items,
                                                      int count, int id) {
  int i;
  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    if (it->is_separator) continue;
    if (it->id == id && !webview_menu_is_submenu(it)) return it;
    if (it->submenu) {
      struct webview_menu_item *found = webview_menu_find_id(it->submenu, it->submenu_count, id);
      if (found) return found;
    }
  }
  return NULL;
}

/* What choosing an item does: a role this backend does itself, when the item
 * has no handler of its own, is done in the window h (with perform; without,
 * it is only reported, for a window that is not there); anything else goes to
 * cb. A disabled item, a submenu or an unknown id does nothing. */
WEBVIEW_MENU_FN int webview_menu_activate(struct webview_menubar_host *h,
                                          struct webview_menu_item *items,
                                          int count, int id, webview_menu_cb cb, void *ctx,
                                          int perform) {
  struct webview_menu_item *it;
  if (id <= 0) return WEBVIEW_MENU_ACTIVATE_NONE;
  it = webview_menu_find_id(items, count, id);
  if (!it || it->is_disabled) return WEBVIEW_MENU_ACTIVATE_NONE;
  if (it->role && !it->has_handler && webview_menu_role_native(it->role)) {
    if (perform) webview_menu_role_perform(h, it->role);
    return WEBVIEW_MENU_ACTIVATE_NATIVE;
  }
  if (cb) cb(ctx, id);
  return WEBVIEW_MENU_ACTIVATE_CB;
}

WEBVIEW_API int webview_menubar_host_activate(struct webview_menubar_host *h, int id) {
  return webview_menu_activate(h, h->menubar.items, h->menubar.count, id,
                               h->menubar.cb, h->menubar.ctx, 1);
}

/* ---- the main window's ---- */

WEBVIEW_API int webview_menubar_set(struct webview *w, struct webview_menu_item *items,
                                    int count, webview_menu_cb cb, void *ctx) {
  return webview_menubar_host_set(&w->priv.host, items, count, cb, ctx);
}

WEBVIEW_API void webview_menubar_remove(struct webview *w) {
  webview_menubar_host_remove(&w->priv.host);
}

WEBVIEW_API int webview_menubar_activate(struct webview *w, int id) {
  return webview_menubar_host_activate(&w->priv.host, id);
}

/* The webview whose loop Quit ends from a window: its own, or for a child
 * window the main window's */
WEBVIEW_MENU_FN struct webview *webview_menu_quit_target(struct webview *main) {
  if (main && webview_is_live(main)) return main;
  return webview_last_init;
}

#endif /* WEBVIEW_MENU_COMMON_H */
