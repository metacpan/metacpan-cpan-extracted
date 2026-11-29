/*
 * webview-tray-gtk.c - Linux system tray (GtkStatusIcon) backend
 *
 * Uses GtkStatusIcon (deprecated but widely supported) with GtkMenu.
 * Falls back gracefully if no system tray is available.
 */

struct webview_tray_gtk {
  GtkStatusIcon *icon;
  GtkWidget *menu;
};

/* Forward */
static void tray_gtk_activate(GtkStatusIcon *icon, gpointer user_data);
static void tray_gtk_popup(GtkStatusIcon *icon, guint button,
                           guint activate_time, gpointer user_data);

/* A chosen item of the tray's menu (webview-gtk-menu.c builds it) */
static void tray_gtk_item_chosen(void *ctx, int item_id) {
  struct webview_tray *t = (struct webview_tray *)ctx;
  if (t->menu_cb) {
    t->menu_cb(t->w, item_id);
  }
}

static GtkWidget *tray_gtk_build_menu(struct webview_tray *t) {
  GtkWidget *menu = gtk_menu_new();
  webview_menu_gtk_fill(menu, t->items, t->item_count, tray_gtk_item_chosen, t);
  return menu;
}

static void tray_gtk_activate(GtkStatusIcon *icon, gpointer user_data) {
  (void)icon;
  struct webview_tray *t = (struct webview_tray *)user_data;
  /* A left click on the icon itself: -1, whether the menu has items or not */
  if (t->menu_cb) {
    t->menu_cb(t->w, -1);
  }
}

static void tray_gtk_popup(GtkStatusIcon *icon, guint button,
                           guint activate_time, gpointer user_data) {
  struct webview_tray *t = (struct webview_tray *)user_data;
  struct webview_tray_gtk *priv = (struct webview_tray_gtk *)t->_priv;
  if (priv->menu) {
    gtk_menu_popup(GTK_MENU(priv->menu), NULL, NULL,
                   gtk_status_icon_position_menu, icon, button, activate_time);
  }
}

WEBVIEW_API int webview_tray_create(struct webview_tray *t) {
  struct webview_tray_gtk *priv = (struct webview_tray_gtk *)
      calloc(1, sizeof(*priv));
  if (!priv) return -1;
  t->_priv = priv;

  /* Create status icon */
  if (t->icon_path && strlen(t->icon_path) > 0) {
    priv->icon = gtk_status_icon_new_from_file(t->icon_path);
  } else {
    priv->icon = gtk_status_icon_new_from_stock(GTK_STOCK_INFO);
  }

  if (t->tooltip) {
    gtk_status_icon_set_tooltip_text(priv->icon, t->tooltip);
  }

  gtk_status_icon_set_visible(priv->icon, TRUE);

  /* Build context menu */
  priv->menu = tray_gtk_build_menu(t);

  /* Connect signals */
  g_signal_connect(G_OBJECT(priv->icon), "activate",
                   G_CALLBACK(tray_gtk_activate), t);
  g_signal_connect(G_OBJECT(priv->icon), "popup-menu",
                   G_CALLBACK(tray_gtk_popup), t);

  return 0;
}

WEBVIEW_API void webview_tray_update(struct webview_tray *t) {
  if (!t || !t->_priv) return;
  struct webview_tray_gtk *priv = (struct webview_tray_gtk *)t->_priv;

  /* Update icon */
  if (t->icon_path && strlen(t->icon_path) > 0) {
    gtk_status_icon_set_from_file(priv->icon, t->icon_path);
  }

  /* Update tooltip */
  if (t->tooltip) {
    gtk_status_icon_set_tooltip_text(priv->icon, t->tooltip);
  }

  /* Rebuild menu */
  if (priv->menu) {
    gtk_widget_destroy(priv->menu);
  }
  priv->menu = tray_gtk_build_menu(t);
}

WEBVIEW_API void webview_tray_destroy(struct webview_tray *t) {
  if (!t || !t->_priv) return;
  struct webview_tray_gtk *priv = (struct webview_tray_gtk *)t->_priv;

  if (priv->menu) {
    gtk_widget_destroy(priv->menu);
  }
  if (priv->icon) {
    gtk_status_icon_set_visible(priv->icon, FALSE);
    g_object_unref(priv->icon);
  }
  free(priv);
  t->_priv = NULL;
}
