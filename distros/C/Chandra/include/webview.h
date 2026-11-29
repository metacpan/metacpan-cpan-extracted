/*
 * MIT License
 *
 * Copyright (c) 2017 Serge Zaitsev
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */
#ifndef WEBVIEW_H
#define WEBVIEW_H

#ifdef __cplusplus
extern "C" {
#endif

#ifdef WEBVIEW_STATIC
#define WEBVIEW_API static
#else
#define WEBVIEW_API extern
#endif

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* ---- Menus and the system tray: the types, shared with the backends ---- */
#include "webview-menu.h"

#if defined(WEBVIEW_GTK)
#include <JavaScriptCore/JavaScript.h>
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>

/* A window with a menu bar: the main window's (in webview_priv) or a child
 * window's (chandra_window.h). webview-gtk-menu.c works on these. */
struct webview_menubar_host {
  GtkWidget *window;            /* NULL once the window is gone */
  GtkWidget *vbox;              /* the window's child: the menu bar, then the page */
  GtkWidget *webview;           /* the WebKitWebView the roles act on */
  int resizable;
  int width, height;            /* the page's size, for a window of a fixed size */
  struct webview_menubar menubar;
  GtkWidget *menubar_widget;    /* the GtkMenuBar, NULL for none */
  GtkAccelGroup *accel_group;   /* its accelerators, on the window */
  struct webview *main;         /* whose loop Quit ends; NULL: the webview initialised last */
};

struct webview_priv {
  GtkWidget *window;
  GtkWidget *scroller;
  GtkWidget *webview;
  GtkWidget *inspector_window;
  int ready;
  int js_busy;
  int should_exit;
  WebKitUserContentManager *content_manager;   /* ours, to disconnect in webview_forget */
  struct webview_menubar_host host;            /* the window's menu bar */
};
#elif defined(WEBVIEW_WINAPI)
#define CINTERFACE
#include <windows.h>

#include <commctrl.h>
#include <exdisp.h>
#include <mshtmhst.h>
#include <mshtml.h>
#include <shobjidl.h>

#include <stdio.h>

typedef struct webview2_struct webview2;

/* A window with a menu bar: the main window's (in webview_priv) or a child
 * window's (chandra_window.h). webview-win32-menu.c works on these. */
struct webview_menubar_host {
  HWND hwnd;
  struct webview *view;         /* the main window's webview (WebView2 or MSHTML), NULL for a child */
  IOleObject *browser;          /* a child window's MSHTML browser */
  struct webview *main;         /* whose loop Quit ends; NULL: the webview initialised last */
  struct webview_menubar menubar;
  HMENU menubar_handle;         /* the window's menu, NULL for none */
  HACCEL menubar_accel;         /* its accelerators, for TranslateAccelerator */
  ACCEL *menubar_keys;          /* the same, for WebView2's AcceleratorKeyPressed */
  int menubar_key_count;
  int zoom_percent;             /* MSHTML's optical zoom, 0 for 100 */
  BOOL is_fullscreen;           /* a child window's full screen */
  DWORD saved_style, saved_ex_style;
  RECT saved_rect;
  struct webview_menubar_host *next;   /* the hosts with accelerators, for webview_loop */
};

struct webview_priv {
  HWND hwnd;
  IOleObject *browser;
  BOOL is_fullscreen;
  DWORD saved_style;
  DWORD saved_ex_style;
  RECT saved_rect;
  webview2 *webview2;
  struct webview_menubar_host host;   /* the window's menu bar */
};
#elif defined(WEBVIEW_COCOA)
#include <objc/objc-runtime.h>
#include <CoreGraphics/CoreGraphics.h>
#include <limits.h>

/* A window with a menu bar: the main window's (in webview_priv) or a child
 * window's (chandra_window.h). On macOS the key window's bar is NSApp's main
 * menu. webview-cocoa-menu.c works on these. */
struct webview_menubar_host {
  id window;
  id webview;                   /* the WKWebView the zoom roles act on */
  int is_main;                  /* the main window's: the bar of the app */
  struct webview_menubar menubar;
  id menubar_menu;              /* the NSMenu, retained; nil for none */
  id menubar_delegate;          /* the target of its items, retained */
};

struct webview_priv {
  id pool;
  id window;
  id webview;
  id windowDelegate;
  int should_exit;
  struct webview_menubar_host host;   /* the window's menu bar */
};
#else
#error "Define one of: WEBVIEW_GTK, WEBVIEW_COCOA or WEBVIEW_WINAPI"
#endif

typedef struct webview webview;

typedef void (*webview_external_invoke_cb_t)(struct webview *w,
                                             const char *arg);

struct webview {
  const char *url;
  const char *title;
  int width;
  int height;
  int resizable;
  int debug;
  webview_external_invoke_cb_t external_invoke_cb;
  struct webview_priv priv;
  void *userdata;
  int dispatch_open;   /* the event loop has turned: webview_dispatch posts at once */
};

enum webview_dialog_type {
  WEBVIEW_DIALOG_TYPE_OPEN = 0,
  WEBVIEW_DIALOG_TYPE_SAVE = 1,
  WEBVIEW_DIALOG_TYPE_ALERT = 2
};

enum webview_dialog_flag {
  WEBVIEW_DIALOG_FLAG_FILE = (0 << 0),
  WEBVIEW_DIALOG_FLAG_DIRECTORY = (1 << 0),

  WEBVIEW_DIALOG_FLAG_INFO = (1 << 1),
  WEBVIEW_DIALOG_FLAG_WARNING = (2 << 1),
  WEBVIEW_DIALOG_FLAG_ERROR = (3 << 1),
  WEBVIEW_DIALOG_FLAG_ALERT_MASK = (3 << 1),
};

typedef void (*webview_dispatch_fn)(struct webview *w, void *arg);

typedef struct webview_dispatch_arg webview_dispatch_arg;

/* A call waiting for the event loop (webview_dispatch). It is kept in a
 * registry, and the event loop is handed its id, never the pointer: a call
 * whose webview went away (webview_dispatch_cancel) is simply not found. */
struct webview_dispatch_arg {
  webview_dispatch_fn fn;        /* fn(w, arg) (webview_dispatch), or NULL */
  struct webview *w;
  void *arg;
  void (*free_arg)(void *arg);   /* frees arg of a call that never runs, or NULL */
  void (*call)(void *arg);       /* call(arg) (webview_call_later), or NULL */
  const void *owner;             /* what cancels it: w, or webview_call_later's owner */
  uintptr_t id;
  int posted;                    /* handed to the event loop */
  struct webview_dispatch_arg *next;
};

WEBVIEW_API int webview_run(const char *title, const char *url, int width,
                        int height, int resizable);

WEBVIEW_API int webview_init(struct webview *w);
WEBVIEW_API int webview_loop(struct webview *w, int blocking);
WEBVIEW_API int webview_eval(struct webview *w, const char *js);
WEBVIEW_API int webview_inject_css(struct webview *w, const char *css);
WEBVIEW_API void webview_set_title(struct webview *w, const char *title);
WEBVIEW_API void webview_set_size(struct webview *w, int width, int height);
WEBVIEW_API void webview_set_fullscreen(struct webview *w, int fullscreen);
WEBVIEW_API void webview_set_color(struct webview *w, uint8_t r, uint8_t g,
                                   uint8_t b, uint8_t a);
WEBVIEW_API void webview_dialog(struct webview *w,
                                enum webview_dialog_type dlgtype, int flags,
                                const char *title, const char *arg,
                                char *result, size_t resultsz);
/* Calls fn(w, arg) on the event loop's thread at a turn of the loop: a call
 * made before webview_init, or before the loop first turns, waits for that. */
WEBVIEW_API void webview_dispatch(struct webview *w, webview_dispatch_fn fn,
                                  void *arg);
/* The same; free_arg(arg) is called instead of fn if the call is cancelled */
WEBVIEW_API void webview_dispatch_with_free(struct webview *w, webview_dispatch_fn fn,
                                            void *arg, void (*free_arg)(void *arg));
/* Drops the calls waiting for w, freeing their args: call it before the
 * struct webview's memory goes, so that no waiting call reaches it */
WEBVIEW_API void webview_dispatch_cancel(struct webview *w);
/* How many calls wait: for w (or any owner below), or for all with NULL */
WEBVIEW_API int webview_dispatch_pending(const void *owner);
/* fn(arg) at the event loop's next turn, not tied to a webview: owner is any
 * pointer webview_call_cancel(owner) drops it by (a menu bar's state, say) */
WEBVIEW_API void webview_call_later(const void *owner, void (*fn)(void *arg), void *arg,
                                    void (*free_arg)(void *arg));
WEBVIEW_API void webview_call_cancel(const void *owner);
/* The struct webview is about to be freed: its waiting calls are dropped, the
 * native side stops calling into it, and its window (if it is still there)
 * is destroyed. Harmless on a webview that was never initialised. */
WEBVIEW_API void webview_forget(struct webview *w);
WEBVIEW_API void webview_terminate(struct webview *w);
WEBVIEW_API void webview_exit(struct webview *w);
WEBVIEW_API void webview_debug(const char *format, ...);
WEBVIEW_API void webview_print_log(const char *s);

/* ---- Menus and the system tray ---- */

WEBVIEW_API int webview_tray_create(struct webview_tray *t);
WEBVIEW_API void webview_tray_update(struct webview_tray *t);
WEBVIEW_API void webview_tray_destroy(struct webview_tray *t);


#ifdef WEBVIEW_IMPLEMENTATION
#undef WEBVIEW_IMPLEMENTATION

#define DEFAULT_URL                                                            \
  "data:text/"                                                                 \
  "html,%3C%21DOCTYPE%20html%3E%0A%3Chtml%20lang=%22en%22%3E%0A%3Chead%3E%"    \
  "3Cmeta%20charset=%22utf-8%22%3E%3Cmeta%20http-equiv=%22X-UA-Compatible%22%" \
  "20content=%22IE=edge%22%3E%3C%2Fhead%3E%0A%3Cbody%3E%3Cdiv%20id=%22app%22%" \
  "3E%3C%2Fdiv%3E%3Cscript%20type=%22text%2Fjavascript%22%3E%3C%2Fscript%3E%"  \
  "3C%2Fbody%3E%0A%3C%2Fhtml%3E"

#define CSS_INJECT_FUNCTION                                                    \
  "(function(e){var "                                                          \
  "t=document.createElement('style'),d=document.head||document."               \
  "getElementsByTagName('head')[0];t.setAttribute('type','text/"               \
  "css'),t.styleSheet?t.styleSheet.cssText=e:t.appendChild(document."          \
  "createTextNode(e)),d.appendChild(t)})"

static const char *webview_check_url(const char *url) {
  if (url == NULL || strlen(url) == 0) {
    return DEFAULT_URL;
  }
  return url;
}

WEBVIEW_API int webview_run(const char *title, const char *url, int width,
                        int height, int resizable) {
  struct webview webview;
  memset(&webview, 0, sizeof(webview));
  webview.title = title;
  webview.url = url;
  webview.width = width;
  webview.height = height;
  webview.resizable = resizable;
  int r = webview_init(&webview);
  if (r != 0) {
    return r;
  }
  while (webview_loop(&webview, 1) == 0) {
  }
  webview_exit(&webview);
  return 0;
}

WEBVIEW_API void webview_debug(const char *format, ...) {
  char buf[4096];
  va_list ap;
  va_start(ap, format);
  vsnprintf(buf, sizeof(buf), format, ap);
  webview_print_log(buf);
  va_end(ap);
}

static int webview_js_encode(const char *s, char *esc, size_t n) {
  int r = 1; /* At least one byte for trailing zero */
  for (; *s; s++) {
    const unsigned char c = *s;
    if (c >= 0x20 && c < 0x80 && strchr("<>\\'\"", c) == NULL) {
      if (n > 0) {
        *esc++ = c;
        n--;
      }
      r++;
    } else {
      if (n > 0) {
        snprintf(esc, n, "\\x%02x", (int)c);
        esc += 4;
        n -= 4;
      }
      r += 4;
    }
  }
  return r;
}

WEBVIEW_API int webview_inject_css(struct webview *w, const char *css) {
  int n = webview_js_encode(css, NULL, 0);
  char *esc = (char *)calloc(1, sizeof(CSS_INJECT_FUNCTION) + n + 4);
  if (esc == NULL) {
    return -1;
  }
  char *js = (char *)calloc(1, n);
  webview_js_encode(css, js, n);
  snprintf(esc, sizeof(CSS_INJECT_FUNCTION) + n + 4, "%s(\"%s\")",
           CSS_INJECT_FUNCTION, js);
  int r = webview_eval(w, esc);
  free(js);
  free(esc);
  return r;
}

/* ---- Calls waiting for the event loop ----
 * Every backend hands the event loop an id (an idle source's data on GTK, a
 * WM_APP message's lParam on Windows, a GCD context on macOS). When it comes
 * back the id is looked up here; a call that was cancelled because its webview
 * went away is not found, so nothing reads the freed struct webview. Each
 * backend provides webview_dispatch_ready() (the webview is initialised) and
 * webview_dispatch_post() (hand an id to the loop, whichever window's loop
 * turns), and calls webview_dispatch_open() when its loop turns. */

#if defined(WEBVIEW_GTK)
static GMutex webview_dispatch_mutex;
#define WEBVIEW_DISPATCH_LOCK()   g_mutex_lock(&webview_dispatch_mutex)
#define WEBVIEW_DISPATCH_UNLOCK() g_mutex_unlock(&webview_dispatch_mutex)
#elif defined(WEBVIEW_WINAPI)
static SRWLOCK webview_dispatch_mutex = SRWLOCK_INIT;
#define WEBVIEW_DISPATCH_LOCK()   AcquireSRWLockExclusive(&webview_dispatch_mutex)
#define WEBVIEW_DISPATCH_UNLOCK() ReleaseSRWLockExclusive(&webview_dispatch_mutex)
#else
#include <pthread.h>
static pthread_mutex_t webview_dispatch_mutex = PTHREAD_MUTEX_INITIALIZER;
#define WEBVIEW_DISPATCH_LOCK()   pthread_mutex_lock(&webview_dispatch_mutex)
#define WEBVIEW_DISPATCH_UNLOCK() pthread_mutex_unlock(&webview_dispatch_mutex)
#endif

static struct webview_dispatch_arg *webview_dispatch_head = NULL;
static uintptr_t webview_dispatch_last_id = 0;

static int webview_dispatch_ready(struct webview *w);
static void webview_dispatch_post(uintptr_t id);

/* Registers a call; it goes to the event loop at once unless wait */
static void webview_dispatch_add(const void *owner, struct webview *w, webview_dispatch_fn fn,
                                 void (*call)(void *), void *arg,
                                 void (*free_arg)(void *), int wait) {
  struct webview_dispatch_arg *ctx =
      (struct webview_dispatch_arg *)calloc(1, sizeof(struct webview_dispatch_arg));
  struct webview_dispatch_arg **tail;
  uintptr_t id;
  if (ctx == NULL) {
    if (free_arg) free_arg(arg);
    return;
  }
  ctx->fn = fn;
  ctx->call = call;
  ctx->w = w;
  ctx->owner = owner;
  ctx->arg = arg;
  ctx->free_arg = free_arg;
  ctx->posted = !wait;
  WEBVIEW_DISPATCH_LOCK();
  id = ctx->id = ++webview_dispatch_last_id;
  /* in order: a call made first runs first */
  for (tail = &webview_dispatch_head; *tail; tail = &(*tail)->next) {
  }
  *tail = ctx;
  WEBVIEW_DISPATCH_UNLOCK();
  if (!wait) webview_dispatch_post(id);
}

WEBVIEW_API void webview_dispatch_with_free(struct webview *w, webview_dispatch_fn fn,
                                            void *arg, void (*free_arg)(void *arg)) {
  webview_dispatch_add(w, w, fn, NULL, arg, free_arg, !w->dispatch_open);
}

WEBVIEW_API void webview_dispatch(struct webview *w, webview_dispatch_fn fn,
                                  void *arg) {
  webview_dispatch_with_free(w, fn, arg, NULL);
}

WEBVIEW_API void webview_call_later(const void *owner, void (*fn)(void *arg), void *arg,
                                    void (*free_arg)(void *arg)) {
  webview_dispatch_add(owner, NULL, NULL, fn, arg, free_arg, 0);
}

/* The event loop gives an id back: the call runs, unless it was cancelled */
static void webview_dispatch_run(uintptr_t id) {
  struct webview_dispatch_arg **link, *ctx = NULL;
  WEBVIEW_DISPATCH_LOCK();
  for (link = &webview_dispatch_head; *link; link = &(*link)->next) {
    if ((*link)->id == id) {
      ctx = *link;
      *link = ctx->next;
      break;
    }
  }
  WEBVIEW_DISPATCH_UNLOCK();
  if (ctx == NULL) return;
  if (ctx->call) ctx->call(ctx->arg);
  else ctx->fn(ctx->w, ctx->arg);
  free(ctx);
}

/* Hands the calls made for w so far to the event loop, in order */
static void webview_dispatch_flush(struct webview *w) {
  for (;;) {
    struct webview_dispatch_arg *ctx;
    uintptr_t id = 0;
    WEBVIEW_DISPATCH_LOCK();
    for (ctx = webview_dispatch_head; ctx; ctx = ctx->next) {
      if (ctx->w == w && !ctx->posted) {
        ctx->posted = 1;
        id = ctx->id;
        break;
      }
    }
    WEBVIEW_DISPATCH_UNLOCK();
    if (id == 0) return;
    webview_dispatch_post(id);
  }
}

/* The event loop's first turn (each backend's webview_loop): the calls made
 * before it, before webview_init too, go to the loop now, so they run as the
 * loop turns and not inside the waits of webview_init or webview_eval (GTK's
 * webview_eval turns the main context until the page is ready) */
static void webview_dispatch_open(struct webview *w) {
  if (w->dispatch_open || !webview_dispatch_ready(w)) return;
  w->dispatch_open = 1;
  webview_dispatch_flush(w);
}

WEBVIEW_API void webview_call_cancel(const void *owner) {
  struct webview_dispatch_arg **link, *dropped = NULL;
  WEBVIEW_DISPATCH_LOCK();
  link = &webview_dispatch_head;
  while (*link) {
    struct webview_dispatch_arg *ctx = *link;
    if (ctx->owner == owner) {
      *link = ctx->next;
      ctx->next = dropped;
      dropped = ctx;
    } else {
      link = &ctx->next;
    }
  }
  WEBVIEW_DISPATCH_UNLOCK();
  /* outside the lock: freeing an arg may dispatch again */
  while (dropped) {
    struct webview_dispatch_arg *ctx = dropped;
    dropped = ctx->next;
    if (ctx->free_arg) ctx->free_arg(ctx->arg);
    free(ctx);
  }
}

WEBVIEW_API void webview_dispatch_cancel(struct webview *w) {
  webview_call_cancel(w);
}

WEBVIEW_API int webview_dispatch_pending(const void *owner) {
  struct webview_dispatch_arg *ctx;
  int n = 0;
  WEBVIEW_DISPATCH_LOCK();
  for (ctx = webview_dispatch_head; ctx; ctx = ctx->next)
    if (owner == NULL || ctx->owner == owner) n++;
  WEBVIEW_DISPATCH_UNLOCK();
  return n;
}

/* ---- Webviews that exist ----
 * A callback the native side makes later (a WebView2 completion handler, a
 * child window's Quit) asks here whether its webview is still there before
 * touching it; webview_forget takes a webview out. Pointers are compared,
 * never followed. */

#define WEBVIEW_LIVE_MAX 64
static struct webview *webview_live[WEBVIEW_LIVE_MAX];
/* The webview initialised last: the one Quit ends from another window */
static struct webview *webview_last_init = NULL;

static void webview_live_add(struct webview *w) {
  int i;
  webview_last_init = w;
  for (i = 0; i < WEBVIEW_LIVE_MAX; i++) if (webview_live[i] == w) return;
  for (i = 0; i < WEBVIEW_LIVE_MAX; i++) {
    if (!webview_live[i]) {
      webview_live[i] = w;
      return;
    }
  }
}

static int webview_is_live(const struct webview *w) {
  int i;
  if (!w) return 0;
  for (i = 0; i < WEBVIEW_LIVE_MAX; i++) if (webview_live[i] == w) return 1;
  return 0;
}

/* Each backend's part of webview_forget */
static void webview_forget_native(struct webview *w);

WEBVIEW_API void webview_forget(struct webview *w) {
  int i;
  webview_dispatch_cancel(w);
  for (i = 0; i < WEBVIEW_LIVE_MAX; i++) if (webview_live[i] == w) webview_live[i] = NULL;
  if (webview_last_init == w) webview_last_init = NULL;
  webview_forget_native(w);
}

/* The default macOS menu bar, as data: built by webview-cocoa-menu.c, and
 * readable everywhere (Chandra::_xs_test_default_menu) */
#include "webview-default-menu.h"

/* The standard items (roles) and choosing an item, for every backend */
#include "webview-menu-common.h"

#if defined(WEBVIEW_GTK)

#include "webview-gtk.c"

#elif defined(WEBVIEW_WINAPI)

#include "webview-win32.c"

#elif defined(WEBVIEW_COCOA)

#include "webview-cocoa.c"

#endif

/* ---- Native menus from struct webview_menu_item trees ----
 * (on macOS in webview-cocoa-menu.c, which webview-cocoa.c includes) */
#if defined(WEBVIEW_GTK)
#include "webview-gtk-menu.c"
#elif defined(WEBVIEW_WINAPI)
#include "webview-win32-menu.c"
#endif

/* ---- System Tray platform implementations ---- */
#if defined(WEBVIEW_GTK)
#include "webview-tray-gtk.c"
#elif defined(WEBVIEW_WINAPI)
#include "webview-tray-win32.c"
#elif defined(WEBVIEW_COCOA)
#include "webview-tray-cocoa.c"
#endif

#endif /* WEBVIEW_IMPLEMENTATION */

#ifdef __cplusplus
}
#endif

#endif /* WEBVIEW_H */
