/*
 * webview-gtk-menu.c - GTK menus from struct webview_menu_item trees
 *
 * One builder for every native menu: the tray's popup and the window's menu
 * bar. A chosen item calls cb(ctx, id). Checkbox and radio items are
 * GtkCheckMenuItems (a radio one drawn as a radio button) showing the state
 * the tree gives; GTK flips the mark itself on a click, and the owner's sync
 * rebuilds the menu with the state its model settled on.
 *
 * The menu bar sits in the window's box above the web view. Its accelerators
 * are in a GtkAccelGroup on the window, which GTK consults before the focused
 * widget, so an editing role (copy, paste, ...) only shows its accelerator:
 * WebKit does those keys itself, in text fields and out of them.
 */

struct webview_menu_gtk_target {
  webview_menu_cb cb;
  void *ctx;
  int id;
};

static void webview_menu_gtk_activated(GtkMenuItem *mi, gpointer data) {
  struct webview_menu_gtk_target *t = (struct webview_menu_gtk_target *)data;
  (void)mi;
  if (t->cb) t->cb(t->ctx, t->id);
}

/* The item's accelerator: with a group a live one (GTK shows it too), without
 * only shown. Returns nothing; an accelerator GDK has no key for is left out. */
static void webview_menu_gtk_accel(GtkWidget *mi, const struct webview_menu_item *it,
                                   GtkAccelGroup *group) {
  chandra_accel_key_facts f;
  guint key;
  GdkModifierType mods = (GdkModifierType)0;
  GtkWidget *label;

  chandra_accel_key_lookup(it->accel_key, &f);
  key = gdk_keyval_from_name(f.gdk);
  if (key == GDK_KEY_VoidSymbol || key == 0) return;
  if (it->accel_mods & WEBVIEW_MENU_MOD_CTRL)  mods |= GDK_CONTROL_MASK;
  if (it->accel_mods & WEBVIEW_MENU_MOD_SHIFT) mods |= GDK_SHIFT_MASK;
  if (it->accel_mods & WEBVIEW_MENU_MOD_ALT)   mods |= GDK_MOD1_MASK;
  if (it->accel_mods & WEBVIEW_MENU_MOD_META)  mods |= GDK_SUPER_MASK;

  if (group) {
    gtk_widget_add_accelerator(mi, "activate", group, key, mods, GTK_ACCEL_VISIBLE);
    return;
  }
  label = gtk_bin_get_child(GTK_BIN(mi));
  if (label && GTK_IS_ACCEL_LABEL(label)) {
    gtk_accel_label_set_accel(GTK_ACCEL_LABEL(label), key, mods);
  }
}

/* Appends the items to shell, a GtkMenu or a GtkMenuBar. With an accelerator
 * group (the menu bar) the items' accelerators are live; the editing roles
 * that have no handler only show theirs. The tray passes none. */
static void webview_menu_gtk_fill_accel(GtkWidget *shell, struct webview_menu_item *items,
                                        int count, webview_menu_cb cb, void *ctx,
                                        GtkAccelGroup *group) {
  int i;
  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    const char *label = it->label ? it->label : "";
    GtkWidget *mi;

    if (it->is_separator) {
      gtk_menu_shell_append(GTK_MENU_SHELL(shell), gtk_separator_menu_item_new());
      continue;
    }
    if (it->kind == WEBVIEW_MENU_CHECKBOX || it->kind == WEBVIEW_MENU_RADIO || it->is_checked) {
      mi = gtk_check_menu_item_new_with_label(label);
      gtk_check_menu_item_set_draw_as_radio(GTK_CHECK_MENU_ITEM(mi),
                                            it->kind == WEBVIEW_MENU_RADIO);
      /* before "activate" is connected: setting the state is not a click */
      gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(mi), it->is_checked);
    } else {
      mi = gtk_menu_item_new_with_label(label);
    }
    if (it->is_disabled) gtk_widget_set_sensitive(mi, FALSE);

    if (webview_menu_is_submenu(it)) {
      GtkWidget *sub = gtk_menu_new();
      webview_menu_gtk_fill_accel(sub, it->submenu, it->submenu_count, cb, ctx, group);
      gtk_menu_item_set_submenu(GTK_MENU_ITEM(mi), sub);
    } else {
      struct webview_menu_gtk_target *t = g_new(struct webview_menu_gtk_target, 1);
      t->cb = cb;
      t->ctx = ctx;
      t->id = it->id;
      g_signal_connect_data(G_OBJECT(mi), "activate",
                            G_CALLBACK(webview_menu_gtk_activated), t,
                            (GClosureNotify)g_free, 0);
      if (group && it->accel_key) {
        int shown_only = webview_menu_role_is_edit(it->role) && !it->has_handler;
        webview_menu_gtk_accel(mi, it, shown_only ? NULL : group);
      }
    }
    gtk_menu_shell_append(GTK_MENU_SHELL(shell), mi);
  }
  gtk_widget_show_all(shell);
}

/* Appends the items to shell without accelerators (the tray's menu) */
static void webview_menu_gtk_fill(GtkWidget *shell, struct webview_menu_item *items,
                                  int count, webview_menu_cb cb, void *ctx) {
  webview_menu_gtk_fill_accel(shell, items, count, cb, ctx, NULL);
}

/* ---- a window's menu bar ---- */

/* A chosen item of a menu bar, by click or accelerator; ctx is the host */
static void webview_menubar_gtk_chosen(void *ctx, int id) {
  webview_menubar_host_activate((struct webview_menubar_host *)ctx, id);
}

/* Takes the menu bar and its accelerators off the window */
static void webview_menubar_gtk_drop(struct webview_menubar_host *h) {
  if (h->menubar_widget) {
    gtk_widget_destroy(h->menubar_widget);
    h->menubar_widget = NULL;
  }
  if (h->accel_group) {
    gtk_window_remove_accel_group(GTK_WINDOW(h->window), h->accel_group);
    g_object_unref(h->accel_group);
    h->accel_group = NULL;
  }
}

/* The page keeps its size when a menu bar of dh more (or less) pixels comes
 * (or goes): the window grows by it, unless it is maximized, tiled or full
 * screen, where the screen decides */
static void webview_menubar_gtk_keep_size(struct webview_menubar_host *h, int dh) {
  GtkWindow *win = GTK_WINDOW(h->window);
  GdkWindow *gw = gtk_widget_get_window(h->window);
  int width, height;
  if (dh == 0) return;
  if (gw && (gdk_window_get_state(gw) & (GDK_WINDOW_STATE_MAXIMIZED |
                                         GDK_WINDOW_STATE_FULLSCREEN |
                                         GDK_WINDOW_STATE_TILED))) {
    return;
  }
  if (h->resizable) {
    gtk_window_get_size(win, &width, &height);
    gtk_window_resize(win, width, height + dh);
  } else {
    gtk_widget_set_size_request(h->window, h->width,
                                h->height + webview_gtk_menubar_height(h));
  }
}

WEBVIEW_API int webview_menubar_host_set(struct webview_menubar_host *h,
                                         struct webview_menu_item *items, int count,
                                         webview_menu_cb cb, void *ctx) {
  int before;
  GtkWidget *bar;
  if (!h->vbox) return -1;   /* no window, or it is gone */

  before = webview_gtk_menubar_height(h);
  webview_menubar_gtk_drop(h);
  h->menubar.items = items;
  h->menubar.count = count;
  h->menubar.cb = cb;
  h->menubar.ctx = ctx;

  h->accel_group = gtk_accel_group_new();
  gtk_window_add_accel_group(GTK_WINDOW(h->window), h->accel_group);
  bar = gtk_menu_bar_new();
  webview_menu_gtk_fill_accel(bar, items, count, webview_menubar_gtk_chosen, h,
                              h->accel_group);
  gtk_box_pack_start(GTK_BOX(h->vbox), bar, FALSE, FALSE, 0);
  gtk_box_reorder_child(GTK_BOX(h->vbox), bar, 0);
  gtk_widget_show_all(bar);
  h->menubar_widget = bar;
  webview_menubar_gtk_keep_size(h, webview_gtk_menubar_height(h) - before);
  return 0;
}

WEBVIEW_API void webview_menubar_host_remove(struct webview_menubar_host *h) {
  int before = webview_gtk_menubar_height(h);
  memset(&h->menubar, 0, sizeof(h->menubar));
  if (!h->vbox) return;
  webview_menubar_gtk_drop(h);
  webview_menubar_gtk_keep_size(h, -before);
}

/* ---- roles ---- */

/* What GTK does itself: everything but the macOS application menu's items and
 * the developer tools, which Perl opens */
static const char *webview_menu_gtk_native_roles[] = {
  "quit", "undo", "redo", "cut", "copy", "paste", "pasteandmatchstyle", "delete",
  "selectall", "reload", "forcereload", "resetzoom", "zoomin", "zoomout",
  "togglefullscreen", "minimize", "zoom", "close", "front"
};

WEBVIEW_API int webview_menu_role_native(const char *role) {
  size_t i;
  for (i = 0; i < sizeof(webview_menu_gtk_native_roles) / sizeof(webview_menu_gtk_native_roles[0]); i++)
    if (strcmp(webview_menu_gtk_native_roles[i], role) == 0) return 1;
  return 0;
}

/* The editing command WebKit has for a role, NULL for none */
static const char *webview_menu_gtk_editing_command(const char *role) {
  static const char *map[][2] = {
    { "undo", "Undo" }, { "redo", "Redo" }, { "cut", "Cut" }, { "copy", "Copy" },
    { "paste", "Paste" }, { "pasteandmatchstyle", "PasteAsPlainText" },
    { "delete", "Delete" }, { "selectall", "SelectAll" }
  };
  size_t i;
  for (i = 0; i < sizeof(map) / sizeof(map[0]); i++)
    if (strcmp(map[i][0], role) == 0) return map[i][1];
  return NULL;
}

#define WEBVIEW_MENU_GTK_ZOOM_STEP 1.1
#define WEBVIEW_MENU_GTK_ZOOM_MIN  0.25
#define WEBVIEW_MENU_GTK_ZOOM_MAX  5.0

WEBVIEW_API void webview_menu_role_perform(struct webview_menubar_host *h, const char *role) {
  WebKitWebView *view;
  GtkWindow *win;
  const char *command;
  if (!h->vbox) return;    /* the window is gone */
  view = WEBKIT_WEB_VIEW(h->webview);
  win = GTK_WINDOW(h->window);

  command = webview_menu_gtk_editing_command(role);
  if (command) {
    webkit_web_view_execute_editing_command(view, command);
  } else if (strcmp(role, "reload") == 0) {
    webkit_web_view_reload(view);
  } else if (strcmp(role, "forcereload") == 0) {
    webkit_web_view_reload_bypass_cache(view);
  } else if (strcmp(role, "resetzoom") == 0) {
    webkit_web_view_set_zoom_level(view, 1.0);
  } else if (strcmp(role, "zoomin") == 0 || strcmp(role, "zoomout") == 0) {
    double level = webkit_web_view_get_zoom_level(view);
    level = role[4] == 'i' ? level * WEBVIEW_MENU_GTK_ZOOM_STEP
                           : level / WEBVIEW_MENU_GTK_ZOOM_STEP;
    if (level < WEBVIEW_MENU_GTK_ZOOM_MIN) level = WEBVIEW_MENU_GTK_ZOOM_MIN;
    if (level > WEBVIEW_MENU_GTK_ZOOM_MAX) level = WEBVIEW_MENU_GTK_ZOOM_MAX;
    webkit_web_view_set_zoom_level(view, level);
  } else if (strcmp(role, "togglefullscreen") == 0) {
    GdkWindow *gw = gtk_widget_get_window(h->window);
    if (gw && (gdk_window_get_state(gw) & GDK_WINDOW_STATE_FULLSCREEN)) gtk_window_unfullscreen(win);
    else gtk_window_fullscreen(win);
  } else if (strcmp(role, "minimize") == 0) {
    gtk_window_iconify(win);
  } else if (strcmp(role, "zoom") == 0) {
    if (gtk_window_is_maximized(win)) gtk_window_unmaximize(win);
    else gtk_window_maximize(win);
  } else if (strcmp(role, "close") == 0) {
    gtk_window_close(win);
  } else if (strcmp(role, "front") == 0) {
    gtk_window_present(win);
  } else if (strcmp(role, "quit") == 0) {
    struct webview *main = webview_menu_quit_target(h->main);
    if (main) webview_terminate(main);
  }
}

/* ---- reading a menu back, for tests ---- */

struct webview_menu_gtk_info {
  const char *label;
  int separator;
  int sensitive;
  int check;     /* a GtkCheckMenuItem */
  int radio;     /* drawn as a radio button */
  int active;    /* its mark is on */
  int submenu;
  const char *accel;  /* the accelerator the item shows, as GTK writes it; NULL for none */
  int accel_live;     /* it is in an accelerator group: the key does it */
};

/* Called for each item in order; for an item with a submenu it returns the
 * context for that submenu's items */
typedef void *(*webview_menu_gtk_visit_fn)(void *ctx, const struct webview_menu_gtk_info *info);

static gboolean webview_menu_gtk_same_closure(GtkAccelKey *key, GClosure *closure, gpointer data) {
  (void)key;
  return closure == (GClosure *)data;
}

static void webview_menu_gtk_visit(GtkWidget *shell, webview_menu_gtk_visit_fn fn, void *ctx) {
  GList *children = gtk_container_get_children(GTK_CONTAINER(shell));
  GList *l;
  for (l = children; l; l = l->next) {
    GtkWidget *mi = GTK_WIDGET(l->data);
    GtkWidget *sub = NULL;
    struct webview_menu_gtk_info info;
    gchar *accel = NULL;
    void *child;
    memset(&info, 0, sizeof(info));
    info.separator = GTK_IS_SEPARATOR_MENU_ITEM(mi);
    if (!info.separator) {
      GtkWidget *label = gtk_bin_get_child(GTK_BIN(mi));
      GList *closures = gtk_widget_list_accel_closures(mi);
      info.label = gtk_menu_item_get_label(GTK_MENU_ITEM(mi));
      info.sensitive = gtk_widget_get_sensitive(mi);
      info.check = GTK_IS_CHECK_MENU_ITEM(mi);
      if (info.check) {
        info.radio = gtk_check_menu_item_get_draw_as_radio(GTK_CHECK_MENU_ITEM(mi));
        info.active = gtk_check_menu_item_get_active(GTK_CHECK_MENU_ITEM(mi));
      }
      sub = gtk_menu_item_get_submenu(GTK_MENU_ITEM(mi));
      info.submenu = sub != NULL;
      if (closures) {
        /* a live accelerator: the key its group has for it */
        GClosure *closure = (GClosure *)closures->data;
        GtkAccelGroup *group = gtk_accel_group_from_accel_closure(closure);
        GtkAccelKey *k = group ? gtk_accel_group_find(group, webview_menu_gtk_same_closure, closure) : NULL;
        if (k && k->accel_key) accel = gtk_accelerator_get_label(k->accel_key, k->accel_mods);
      } else if (label && GTK_IS_ACCEL_LABEL(label)) {
        /* one that is only shown */
        guint key = 0;
        GdkModifierType mods = (GdkModifierType)0;
        gtk_accel_label_get_accel(GTK_ACCEL_LABEL(label), &key, &mods);
        if (key) accel = gtk_accelerator_get_label(key, mods);
      }
      info.accel = accel;
      info.accel_live = closures != NULL;
      g_list_free(closures);
    }
    child = fn(ctx, &info);
    g_free(accel);
    if (sub) webview_menu_gtk_visit(sub, fn, child);
  }
  g_list_free(children);
}
