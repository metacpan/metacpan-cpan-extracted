/*
 * webview-win32-menu.c - Win32 menus from struct webview_menu_item trees
 *
 * One builder for every native menu: the tray's popup and the window's menu
 * bar. An item's id is its command id (what TrackPopupMenu returns, or
 * WM_COMMAND carries); an id of 0 is never reported. Labels are UTF-8 and go
 * to the wide API, so text beyond ASCII shows as it is.
 *
 * The menu bar's accelerators are an accelerator table that the event loop
 * translates (webview_loop), and for WebView2, whose keys go to another
 * process, the same keys matched in its AcceleratorKeyPressed event
 * (webview-edge.c). An editing role (copy, paste, ...) without a handler only
 * shows its accelerator: the browser does those keys itself.
 */

/* A UTF-8 string as UTF-16, malloc'd; NULL when it cannot be converted */
static wchar_t *webview_menu_win32_wide(const char *utf8) {
  int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
  wchar_t *w;
  if (n <= 0) return NULL;
  w = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
  if (w) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, w, n);
  return w;
}

/* The label with its accelerator after a tab ("Save\tCtrl+S"), malloc'd UTF-16 */
static wchar_t *webview_menu_win32_label(const struct webview_menu_item *it, int hints) {
  const char *label = it->label ? it->label : "";
  char *text;
  wchar_t *wide;
  size_t n;
  chandra_combo c;
  char shown[160];

  if (!hints || !it->accel_key || strlen(it->accel_key) >= sizeof(c.key)) {
    return webview_menu_win32_wide(label);
  }
  memset(&c, 0, sizeof(c));
  c.mods = it->accel_mods;
  strcpy(c.key, it->accel_key);
  c.key_len = strlen(c.key);
  chandra_accel_display(&c, 0, shown, sizeof(shown));
  n = strlen(label) + 1 + strlen(shown) + 1;
  text = (char *)malloc(n);
  if (!text) return webview_menu_win32_wide(label);
  snprintf(text, n, "%s\t%s", label, shown);
  wide = webview_menu_win32_wide(text);
  free(text);
  return wide;
}

/* A menu from items: a popup menu, or with bar a menu bar; with hints the
 * labels show the accelerators. The caller destroys it (DestroyMenu takes the
 * submenus with it). */
static HMENU webview_menu_win32_build_full(struct webview_menu_item *items, int count,
                                           int bar, int hints) {
  HMENU menu = bar ? CreateMenu() : CreatePopupMenu();
  int i;
  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    UINT flags = MF_STRING;
    wchar_t *label;
    int position = GetMenuItemCount(menu);

    if (it->is_separator) {
      AppendMenuW(menu, MF_SEPARATOR, 0, NULL);
      continue;
    }
    if (it->is_disabled) flags |= MF_GRAYED;
    if (it->is_checked) flags |= MF_CHECKED;

    if (webview_menu_is_submenu(it)) {
      HMENU sub = webview_menu_win32_build_full(it->submenu, it->submenu_count, 0, hints);
      label = webview_menu_win32_wide(it->label ? it->label : "");
      AppendMenuW(menu, flags | MF_POPUP, (UINT_PTR)sub, label ? label : L"");
    } else {
      label = webview_menu_win32_label(it, hints);
      AppendMenuW(menu, flags, (UINT_PTR)it->id, label ? label : L"");
    }
    /* a checked radio item shows a bullet, not a check mark */
    if (it->kind == WEBVIEW_MENU_RADIO && it->is_checked) {
      CheckMenuRadioItem(menu, (UINT)position, (UINT)position, (UINT)position, MF_BYPOSITION);
    }
    free(label);
  }
  return menu;
}

/* A menu without accelerator hints (the tray's popup) */
static HMENU webview_menu_win32_build(struct webview_menu_item *items, int count, int bar) {
  return webview_menu_win32_build_full(items, count, bar, 0);
}

/* ---- the menu bar's accelerators ---- */

/* Whether an item's accelerator is a live one: not a submenu's, not an
 * editing role the browser does itself, one a virtual key can say, without
 * the Windows key (the shell's), and with an id a command can carry */
static int webview_menu_win32_accel(const struct webview_menu_item *it, ACCEL *out) {
  chandra_accel_key_facts f;
  if (it->is_separator || webview_menu_is_submenu(it) || !it->accel_key) return 0;
  if (webview_menu_role_is_edit(it->role) && !it->has_handler) return 0;
  if (it->accel_mods & WEBVIEW_MENU_MOD_META) return 0;
  if (it->id <= 0 || it->id > 0xFFFF) return 0;
  chandra_accel_key_lookup(it->accel_key, &f);
  if (!f.vk) return 0;
  if (out) {
    out->fVirt = FVIRTKEY;
    if (it->accel_mods & WEBVIEW_MENU_MOD_CTRL)  out->fVirt |= FCONTROL;
    if (it->accel_mods & WEBVIEW_MENU_MOD_SHIFT) out->fVirt |= FSHIFT;
    if (it->accel_mods & WEBVIEW_MENU_MOD_ALT)   out->fVirt |= FALT;
    out->key = (WORD)f.vk;
    out->cmd = (WORD)it->id;
  }
  return 1;
}

/* Counts the live accelerators, and with out writes them there */
static int webview_menu_win32_accels(struct webview_menu_item *items, int count, ACCEL *out) {
  int i, n = 0;
  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    if (webview_menu_win32_accel(it, out ? &out[n] : NULL)) n++;
    if (it->submenu) n += webview_menu_win32_accels(it->submenu, it->submenu_count, out ? &out[n] : NULL);
  }
  return n;
}

/* The hosts whose accelerators the event loop translates */
static struct webview_menubar_host *webview_menubar_win32_hosts = NULL;

static void webview_menubar_win32_unlist(struct webview_menubar_host *h) {
  struct webview_menubar_host **link;
  for (link = &webview_menubar_win32_hosts; *link; link = &(*link)->next) {
    if (*link == h) {
      *link = h->next;
      break;
    }
  }
  h->next = NULL;
}

static void webview_menubar_win32_drop_keys(struct webview_menubar_host *h) {
  webview_menubar_win32_unlist(h);
  if (h->menubar_accel) DestroyAcceleratorTable(h->menubar_accel);
  free(h->menubar_keys);
  h->menubar_accel = NULL;
  h->menubar_keys = NULL;
  h->menubar_key_count = 0;
}

static void webview_menubar_win32_keys(struct webview_menubar_host *h,
                                       struct webview_menu_item *items, int count) {
  int n = webview_menu_win32_accels(items, count, NULL);
  webview_menubar_win32_drop_keys(h);
  if (n == 0) return;
  h->menubar_keys = (ACCEL *)calloc((size_t)n, sizeof(ACCEL));
  if (!h->menubar_keys) return;
  webview_menu_win32_accels(items, count, h->menubar_keys);
  h->menubar_key_count = n;
  h->menubar_accel = CreateAcceleratorTableW(h->menubar_keys, n);
  h->next = webview_menubar_win32_hosts;
  webview_menubar_win32_hosts = h;
}

/* webview_loop: a key pressed in a window with a menu bar (or in a child of
 * one, like the MSHTML browser's) goes through that bar's accelerators, and
 * TranslateAccelerator sends the window WM_COMMAND. Returns 1 when it did. */
static int webview_menubar_win32_translate(MSG *msg) {
  struct webview_menubar_host *h;
  HWND root;
  if (!msg->hwnd || !webview_menubar_win32_hosts) return 0;
  root = GetAncestor(msg->hwnd, GA_ROOT);
  for (h = webview_menubar_win32_hosts; h; h = h->next) {
    if (h->hwnd == root && h->menubar_accel) {
      return TranslateAcceleratorW(h->hwnd, h->menubar_accel, msg) ? 1 : 0;
    }
  }
  return 0;
}

/* The item id of the accelerator for a key with the modifiers held now; 0 for
 * none (WebView2's AcceleratorKeyPressed) */
static int webview_menubar_win32_match(struct webview *w, UINT vk) {
  struct webview_menubar_host *h = &w->priv.host;
  BYTE want = FVIRTKEY;
  int i;
  if (!h->menubar_handle) return 0;
  if (GetKeyState(VK_CONTROL) & 0x8000) want |= FCONTROL;
  if (GetKeyState(VK_SHIFT) & 0x8000)   want |= FSHIFT;
  if (GetKeyState(VK_MENU) & 0x8000)    want |= FALT;
  for (i = 0; i < h->menubar_key_count; i++) {
    if (h->menubar_keys[i].key == vk && h->menubar_keys[i].fVirt == want) {
      return h->menubar_keys[i].cmd;
    }
  }
  return 0;
}

/* ---- a window's menu bar ---- */

/* Whether the window is full screen: the main window's state, or a child's */
static BOOL webview_menubar_win32_fullscreen(struct webview_menubar_host *h) {
  return h->view ? h->view->priv.is_fullscreen : h->is_fullscreen;
}

/* The page keeps its size when the menu bar comes or goes: the window takes
 * the bar's height, unless it is maximized, minimized or full screen */
static void webview_menubar_win32_keep_client(struct webview_menubar_host *h, const RECT *client) {
  HWND hwnd = h->hwnd;
  RECT rc = *client;
  if (webview_menubar_win32_fullscreen(h) || IsZoomed(hwnd) || IsIconic(hwnd)) return;
  AdjustWindowRectEx(&rc, (DWORD)GetWindowLong(hwnd, GWL_STYLE), GetMenu(hwnd) != NULL,
                     (DWORD)GetWindowLong(hwnd, GWL_EXSTYLE));
  SetWindowPos(hwnd, NULL, 0, 0, rc.right - rc.left, rc.bottom - rc.top,
               SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
}

WEBVIEW_API int webview_menubar_host_set(struct webview_menubar_host *h,
                                         struct webview_menu_item *items, int count,
                                         webview_menu_cb cb, void *ctx) {
  HMENU bar, old;
  RECT client;
  if (!h->hwnd || !IsWindow(h->hwnd)) return -1;

  GetClientRect(h->hwnd, &client);
  bar = webview_menu_win32_build_full(items, count, 1, 1);
  old = h->menubar_handle;
  h->menubar.items = items;
  h->menubar.count = count;
  h->menubar.cb = cb;
  h->menubar.ctx = ctx;
  webview_menubar_win32_keys(h, items, count);
  SetMenu(h->hwnd, bar);
  h->menubar_handle = bar;
  if (old) DestroyMenu(old);
  DrawMenuBar(h->hwnd);
  webview_menubar_win32_keep_client(h, &client);
  return 0;
}

WEBVIEW_API void webview_menubar_host_remove(struct webview_menubar_host *h) {
  HMENU old = h->menubar_handle;
  memset(&h->menubar, 0, sizeof(h->menubar));
  webview_menubar_win32_drop_keys(h);
  h->menubar_handle = NULL;
  if (!old) return;
  if (h->hwnd && IsWindow(h->hwnd)) {
    RECT client;
    GetClientRect(h->hwnd, &client);
    SetMenu(h->hwnd, NULL);
    DrawMenuBar(h->hwnd);
    webview_menubar_win32_keep_client(h, &client);
  }
  DestroyMenu(old);
}

/* A window with a menu bar is being destroyed (WM_DESTROY): DestroyWindow
 * takes its menu with it, and its accelerators go too */
static void webview_menubar_win32_window_gone(struct webview_menubar_host *h) {
  h->menubar_handle = NULL;
  webview_menubar_win32_drop_keys(h);
}

/* ---- roles ---- */

/* What Windows does itself: everything but the macOS application menu's items
 * and the developer tools, which Perl opens */
static const char *webview_menu_win32_native_roles[] = {
  "quit", "undo", "redo", "cut", "copy", "paste", "pasteandmatchstyle", "delete",
  "selectall", "reload", "forcereload", "resetzoom", "zoomin", "zoomout",
  "togglefullscreen", "minimize", "zoom", "close", "front"
};

WEBVIEW_API int webview_menu_role_native(const char *role) {
  size_t i;
  for (i = 0; i < sizeof(webview_menu_win32_native_roles) / sizeof(webview_menu_win32_native_roles[0]); i++)
    if (strcmp(webview_menu_win32_native_roles[i], role) == 0) return 1;
  return 0;
}

/* An editing role: the Chromium command for WebView2, the OLE command for
 * MSHTML */
struct webview_menu_win32_edit {
  const char *role;
  const wchar_t *command;
  OLECMDID ole;
};

static const struct webview_menu_win32_edit webview_menu_win32_edits[] = {
  { "undo",               L"undo",               OLECMDID_UNDO },
  { "redo",               L"redo",               OLECMDID_REDO },
  { "cut",                L"cut",                OLECMDID_CUT },
  { "copy",               L"copy",               OLECMDID_COPY },
  { "paste",              L"paste",              OLECMDID_PASTE },
  { "pasteandmatchstyle", L"pasteAndMatchStyle", OLECMDID_PASTE },
  { "delete",             L"delete",             OLECMDID_DELETE },
  { "selectall",          L"selectAll",          OLECMDID_SELECTALL },
};

/* The MSHTML browser of a window: the main window's fallback, or a child's */
static IOleObject *webview_menu_win32_browser(struct webview_menubar_host *h) {
  return h->view ? h->view->priv.browser : h->browser;
}

/* An OLE command to the MSHTML browser, with an optional integer argument */
static void webview_menu_win32_ole(struct webview_menubar_host *h, OLECMDID cmd,
                                   OLECMDEXECOPT opt, VARIANT *in) {
  IOleObject *browser = webview_menu_win32_browser(h);
  IWebBrowser2 *wb = NULL;
  if (!browser) return;
  browser->lpVtbl->QueryInterface(browser, &IID_IWebBrowser2, (void **)&wb);
  if (!wb) return;
  wb->lpVtbl->ExecWB(wb, cmd, opt, in, NULL);
  wb->lpVtbl->Release(wb);
}

static void webview_menu_win32_edit(struct webview_menubar_host *h,
                                    const struct webview_menu_win32_edit *e) {
  if (h->view && h->view->priv.webview2) {
    /* the command travels with a key event, as the browser's own key
     * bindings send it: the page sees what a key press would give it */
    wchar_t params[96];
    wcscpy(params, L"{\"type\":\"rawKeyDown\",\"commands\":[\"");
    wcscat(params, e->command);
    wcscat(params, L"\"]}");
    webview2_cdp(h->view, L"Input.dispatchKeyEvent", params);
    webview2_cdp(h->view, L"Input.dispatchKeyEvent", L"{\"type\":\"keyUp\"}");
  } else {
    webview_menu_win32_ole(h, e->ole, OLECMDEXECOPT_DODEFAULT, NULL);
  }
}

/* MSHTML's optical zoom, in percent */
static void webview_menu_win32_ole_zoom(struct webview_menubar_host *h, int percent) {
  VARIANT in;
  if (percent < 25) percent = 25;
  if (percent > 500) percent = 500;
  h->zoom_percent = percent;
  VariantInit(&in);
  in.vt = VT_I4;
  in.lVal = percent;
  webview_menu_win32_ole(h, OLECMDID_OPTICAL_ZOOM, OLECMDEXECOPT_DONTPROMPTUSER, &in);
}

/* Full screen for a child window (the main window has webview_set_fullscreen) */
static void webview_menu_win32_child_fullscreen(struct webview_menubar_host *h) {
  HWND hwnd = h->hwnd;
  if (!h->is_fullscreen) {
    MONITORINFO mi;
    mi.cbSize = sizeof(mi);
    h->saved_style = (DWORD)GetWindowLong(hwnd, GWL_STYLE);
    h->saved_ex_style = (DWORD)GetWindowLong(hwnd, GWL_EXSTYLE);
    GetWindowRect(hwnd, &h->saved_rect);
    GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi);
    SetWindowLong(hwnd, GWL_STYLE, (LONG)(h->saved_style & ~(WS_CAPTION | WS_THICKFRAME)));
    SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                 mi.rcMonitor.right - mi.rcMonitor.left, mi.rcMonitor.bottom - mi.rcMonitor.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    h->is_fullscreen = TRUE;
  } else {
    SetWindowLong(hwnd, GWL_STYLE, (LONG)h->saved_style);
    SetWindowLong(hwnd, GWL_EXSTYLE, (LONG)h->saved_ex_style);
    SetWindowPos(hwnd, NULL, h->saved_rect.left, h->saved_rect.top,
                 h->saved_rect.right - h->saved_rect.left, h->saved_rect.bottom - h->saved_rect.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    h->is_fullscreen = FALSE;
  }
}

WEBVIEW_API void webview_menu_role_perform(struct webview_menubar_host *h, const char *role) {
  HWND hwnd = h->hwnd;
  size_t i;
  if (!hwnd || !IsWindow(hwnd)) return;

  for (i = 0; i < sizeof(webview_menu_win32_edits) / sizeof(webview_menu_win32_edits[0]); i++) {
    if (strcmp(webview_menu_win32_edits[i].role, role) == 0) {
      webview_menu_win32_edit(h, &webview_menu_win32_edits[i]);
      return;
    }
  }
  if (strcmp(role, "reload") == 0 || strcmp(role, "forcereload") == 0) {
    int bypass = role[0] == 'f';
    if (h->view && h->view->priv.webview2) {
      webview2_reload(h->view, bypass);
    } else {
      IOleObject *browser = webview_menu_win32_browser(h);
      IWebBrowser2 *wb = NULL;
      if (!browser) return;
      browser->lpVtbl->QueryInterface(browser, &IID_IWebBrowser2, (void **)&wb);
      if (!wb) return;
      if (bypass) {
        VARIANT level;
        VariantInit(&level);
        level.vt = VT_I4;
        level.lVal = REFRESH_COMPLETELY;
        wb->lpVtbl->Refresh2(wb, &level);
      } else {
        wb->lpVtbl->Refresh(wb);
      }
      wb->lpVtbl->Release(wb);
    }
  } else if (strcmp(role, "resetzoom") == 0) {
    if (h->view && h->view->priv.webview2) webview2_zoom(h->view, 0);
    else webview_menu_win32_ole_zoom(h, 100);
  } else if (strcmp(role, "zoomin") == 0 || strcmp(role, "zoomout") == 0) {
    int in = role[4] == 'i';
    if (h->view && h->view->priv.webview2) {
      webview2_zoom(h->view, in ? 1.1 : 1 / 1.1);
    } else {
      int now = h->zoom_percent ? h->zoom_percent : 100;
      webview_menu_win32_ole_zoom(h, in ? now * 11 / 10 : now * 10 / 11);
    }
  } else if (strcmp(role, "togglefullscreen") == 0) {
    if (h->view) webview_set_fullscreen(h->view, !h->view->priv.is_fullscreen);
    else webview_menu_win32_child_fullscreen(h);
  } else if (strcmp(role, "minimize") == 0) {
    ShowWindow(hwnd, SW_MINIMIZE);
  } else if (strcmp(role, "zoom") == 0) {
    ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
  } else if (strcmp(role, "close") == 0) {
    PostMessage(hwnd, WM_CLOSE, 0, 0);
  } else if (strcmp(role, "front") == 0) {
    SetForegroundWindow(hwnd);
  } else if (strcmp(role, "quit") == 0) {
    struct webview *main = webview_menu_quit_target(h->main);
    if (main) webview_terminate(main);
  }
}
