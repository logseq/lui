/* Native web view stubs for lui_webview.
 *
 * One C ABI on every platform, implemented by the platform's own web
 * engine:
 *   macOS   WKWebView inside a flipped NSView container added to the
 *           host NSWindow's contentView (compiled as Objective-C
 *           under ARC).
 *   Linux   WebKitGTK embedded in X11 windows and WPE WebKit surfaces
 *           composited by Wayland hosts. Both are bound at runtime.
 *   Windows WebView2 bound through LoadLibrary + minimal COM vtables —
 *           no SDK headers needed; the controller is parented to the
 *           host HWND.
 *
 * Engines report asynchronously: navigation events, script results and
 * script messages are pushed onto a per-view queue drained by
 * [lui_wv_next_event] into OCaml. Event tags: 0 navigate, 1 commit,
 * 2 finish, 3 load error (url, msg), 4 async-eval result (token, json),
 * 5 script message.
 */

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#if defined(__APPLE__)
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#endif

#if defined(__has_include)
# if __has_include(<SDL3/SDL.h>)
#  define LUI_WV_SDL 1
# endif
#endif
#ifdef LUI_WV_SDL
# include <SDL3/SDL.h>
#endif

/* ------------------------------------------------------- event queue */

typedef struct lui_wv_ev {
  int tag;
  char *a;
  char *b;
  struct lui_wv_ev *next;
} lui_wv_ev;

/* Lifetime + event-queue sentinel. Engine callbacks (navigation
   delegates, JS completion blocks, signal handlers) may fire after
   the owning LuiWv has been destroyed; they capture this cell instead
   of the LuiWv pointer so they can drop events once `dead` is set.
   The cell is intentionally never freed — one small allocation per
   view lifetime — because there is no reliable way to count the
   engine's outstanding callbacks. */
typedef struct LuiWvCore {
  int dead;
  int loading, ready, failed;
  lui_wv_ev *head, *tail;
} LuiWvCore;

#if defined(__linux__)
/* XRectangle from Xlib's runtime ABI. */
typedef struct {
  short x, y;
  unsigned short width, height;
} lui_x11_rectangle;
#endif

typedef struct LuiWv {
  LuiWvCore *core;
#if defined(__APPLE__)
  void *web;   /* WKWebView* */
  void *clip;  /* NSView* container in the host's contentView */
  void *del;   /* LuiWvDelegate* */
  void *host;  /* NSWindow* */
#elif defined(__linux__)
  struct LuiWpe *wpe;
  void *win;               /* GtkWindow* holding the web view */
  void *web;               /* WebKitWebView* */
  unsigned long xid;
  unsigned long host_xid;
  void *dpy;
  int visible;
  bool can_clip;
  bool clipped;
  lui_x11_rectangle clip_bounds;
#elif defined(_WIN32)
  void *ctl, *wv;         /* COM interface pointers */
  void *hwnd;
  bool has_focus;
  int com_initialized;
  int zoom_shortcuts_enabled;
  int zoom_shortcuts_registered;
#endif
} LuiWv;

static char *lui_wv_dup(const char *s)
{
  size_t n;
  char *r;
  if (s == NULL) s = "";
  n = strlen(s) + 1;
  r = (char *)malloc(n);
  if (r != NULL) memcpy(r, s, n);
  return r;
}

static void lui_wv_push(LuiWvCore *c, int tag, const char *a,
                        const char *b)
{
  lui_wv_ev *e;
  if (c == NULL || c->dead) return;
  e = (lui_wv_ev *)calloc(1, sizeof(*e));
  if (e == NULL) return;
  e->tag = tag;
  e->a = lui_wv_dup(a);
  e->b = lui_wv_dup(b);
  if (c->tail != NULL) c->tail->next = e;
  else c->head = e;
  c->tail = e;
}

static void lui_wv_free_queue(LuiWvCore *c)
{
  lui_wv_ev *e = c->head;
  while (e != NULL) {
    lui_wv_ev *n = e->next;
    free(e->a); free(e->b); free(e);
    e = n;
  }
  c->head = c->tail = NULL;
}

static void lui_wv_die(const char *what)
{
  char buf[200];
  snprintf(buf, sizeof buf, "lui_webview: %s", what);
  caml_failwith(buf);
}

static LuiWv *lui_wv_wv(value v)
{
  LuiWv *w = (LuiWv *)(intnat)Nativeint_val(v);
  if (w == NULL) caml_invalid_argument("lui_webview: null view");
  return w;
}

/* ===================================================================== */
#if defined(__APPLE__)
/* ========================= macOS: WKWebView =========================== */

/* The container view is flipped so an (x, y, w, h) rect in top-left
   logical points becomes (x, contentH - y - h, w, h) in the unflipped
   contentView. Its bounds clip the full WKWebView during frame moves. */
@interface LuiWvClip : NSView
@end
@implementation LuiWvClip
- (BOOL)isFlipped { return YES; }
@end

@interface LuiWvDelegate : NSObject <WKNavigationDelegate,
                                     WKScriptMessageHandler>
/* The delegate outlives its LuiWv (the user content controller keeps
   it alive), so it holds the core sentinel, not the view. */
@property(assign) LuiWvCore *core;
@end

static NSString *lui_wv_json_of(id r)
{
  if (r == nil || [r isKindOfClass:[NSNull class]]) return @"null";
  if ([r isKindOfClass:[NSString class]]) return (NSString *)r;
  if ([r isKindOfClass:[NSNumber class]])
    return [NSString stringWithFormat:@"%@", r];
  NSData *d = [NSJSONSerialization dataWithJSONObject:r options:0
                                                error:nil];
  if (d != nil)
    return [[NSString alloc] initWithData:d
                                 encoding:NSUTF8StringEncoding];
  return [NSString stringWithFormat:@"%@", r];
}

@implementation LuiWvDelegate
- (void)push:(int)tag url:(NSURL *)u err:(NSError *)e
{
  const char *a = u != nil ? u.absoluteString.UTF8String : "";
  const char *b = e != nil ? e.localizedDescription.UTF8String : "";
  lui_wv_push(self.core, tag, a, b);
}

- (void)webView:(WKWebView *)web
    didStartProvisionalNavigation:(WKNavigation *)n
{
  [self push:0 url:web.URL err:nil];
}

- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)n
{
  [self push:1 url:web.URL err:nil];
}

- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)n
{
  [self push:2 url:web.URL err:nil];
}

- (void)webView:(WKWebView *)web
    didFailProvisionalNavigation:(WKNavigation *)n
                      withError:(NSError *)error
{
  [self push:3 url:web.URL err:error];
}

- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)n
                             withError:(NSError *)error
{
  [self push:3 url:web.URL err:error];
}

- (void)userContentController:(WKUserContentController *)ucc
      didReceiveScriptMessage:(WKScriptMessage *)msg
{
  lui_wv_push(self.core, 5, lui_wv_json_of(msg.body).UTF8String, "");
}
@end

#define WV_WEB(w)  ((__bridge WKWebView *)(w)->web)
#define WV_CLIP(w) ((__bridge NSView *)(w)->clip)
#define WV_HOST(w) ((__bridge NSWindow *)(w)->host)

static NSRect lui_wv_mac_rect(LuiWv *w, double x, double y,
                              double ww, double hh)
{
  CGFloat ch = WV_HOST(w).contentView.bounds.size.height;
  return NSMakeRect(x, ch - y - hh, ww, hh);
}

static void lui_wv_mac_create(LuiWv *w, value vhost, double x, double y,
                              double ww, double hh, BOOL element_fullscreen)
{
  void *raw = (void *)(intnat)Nativeint_val(vhost);
  NSWindow *host = (__bridge NSWindow *)raw;
  NSView *content;
  LuiWvClip *clip;
  LuiWvDelegate *del;
  WKWebViewConfiguration *cfg;
  WKWebView *web;
  if (raw == NULL || ![host isKindOfClass:[NSWindow class]])
    lui_wv_die("host is not an NSWindow");
  content = host.contentView;
  if (content == nil) lui_wv_die("host window has no contentView");
  w->host = (void *)CFBridgingRetain(host);
  clip = [[LuiWvClip alloc] initWithFrame:NSMakeRect(0, 0, ww, hh)];
  clip.autoresizesSubviews = NO;
  clip.wantsLayer = YES;
  clip.layer.masksToBounds = YES;
  del = [[LuiWvDelegate alloc] init];
  del.core = w->core;
  cfg = [[WKWebViewConfiguration alloc] init];
  if (@available(macOS 12.3, *))
    cfg.preferences.elementFullscreenEnabled = element_fullscreen;
  /* Local pages must fetch their own sibling assets: a file:// entry
     (or an Html source on a file:// base) cannot load ./app.js or
     ./icons otherwise — WKWebView refuses file subresource and module
     loads without this preference, which mygo sets for the same
     reason. */
  [cfg.preferences setValue:@YES forKey:@"allowFileAccessFromFileURLs"];
  [cfg.userContentController addScriptMessageHandler:del name:@"lui_wv"];
  web = [[WKWebView alloc] initWithFrame:clip.bounds configuration:cfg];
  web.navigationDelegate = del;
  [clip addSubview:web];
  [content addSubview:clip];
  w->web = (void *)CFBridgingRetain(web);
  w->clip = (void *)CFBridgingRetain(clip);
  w->del = (void *)CFBridgingRetain(del);
  WV_CLIP(w).frame = lui_wv_mac_rect(w, x, y, ww, hh);
}

static void lui_wv_mac_destroy(LuiWv *w)
{
  WKWebView *web = WV_WEB(w);
  NSView *clip = WV_CLIP(w);
  BOOL awaiting_exit = NO;
  if (@available(macOS 12.3, *)) {
    awaiting_exit = web.superview != nil && web.superview != clip;
    if (@available(macOS 13.0, *))
      awaiting_exit = web.fullscreenState != WKFullscreenStateNotInFullscreen;
    if (awaiting_exit) {
      clip.hidden = YES;
      [web closeAllMediaPresentationsWithCompletionHandler:^{
        [clip removeFromSuperview];
      }];
    }
  }
  if (!awaiting_exit) [clip removeFromSuperview];
  if (w->web != NULL) CFBridgingRelease(w->web);
  if (w->clip != NULL) CFBridgingRelease(w->clip);
  if (w->del != NULL) CFBridgingRelease(w->del);
  if (w->host != NULL) CFBridgingRelease(w->host);
  w->web = w->clip = w->del = w->host = NULL;
}

static void lui_wv_mac_load_url(LuiWv *w, const char *u)
{
  NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:u]];
  if (url == nil || url.scheme == nil)
    lui_wv_die("load_url: not an absolute URL");
  [WV_WEB(w) loadRequest:[NSURLRequest requestWithURL:url]];
}

static void lui_wv_mac_load_html(LuiWv *w, const char *h, const char *b)
{
  NSURL *base = nil;
  if (b != NULL && b[0] != '\0')
    base = [NSURL URLWithString:[NSString stringWithUTF8String:b]];
  [WV_WEB(w) loadHTMLString:[NSString stringWithUTF8String:h]
                    baseURL:base];
}

static void lui_wv_mac_load_file(LuiWv *w, const char *p)
{
  NSURL *f = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
  [WV_WEB(w) loadFileURL:f
      allowingReadAccessToURL:[f URLByDeletingLastPathComponent]];
}

static void lui_wv_mac_nav(LuiWv *w, int d)
{
  WKWebView *v = WV_WEB(w);
  switch (d) {
  case 0: [v goBack]; break;
  case 1: [v goForward]; break;
  case 2: [v reload]; break;
  case 3: [v stopLoading]; break;
  default: break;
  }
}

static int lui_wv_mac_can_nav(LuiWv *w)
{
  WKWebView *v = WV_WEB(w);
  return (v.canGoBack ? 1 : 0) | (v.canGoForward ? 2 : 0);
}

static value lui_wv_mac_url(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  NSURL *u = WV_WEB(w).URL;
  s = caml_alloc_initialized_string(
      0, u != nil ? u.absoluteString.UTF8String : "");
  CAMLreturn(s);
}

static int lui_wv_mac_is_loading(LuiWv *w) { return WV_WEB(w).isLoading; }

static void lui_wv_mac_eval(LuiWv *w, const char *js)
{
  [WV_WEB(w) evaluateJavaScript:[NSString stringWithUTF8String:js]
              completionHandler:nil];
}

static void lui_wv_mac_call_async(LuiWv *w, int tok, const char *js)
{
  NSString *body = [NSString stringWithUTF8String:js];
  NSString *toks = [NSString stringWithFormat:@"%d", tok];
  /* The completion may fire after the view was destroyed; capture the
     sentinel, not w. */
  LuiWvCore *core = w->core;
  if (@available(macOS 10.15, *)) {
    [WV_WEB(w) callAsyncJavaScript:body
                         arguments:@{}
                           inFrame:nil
                    inContentWorld:WKContentWorld.pageWorld
                 completionHandler:^(id r, NSError *e) {
      NSString *s = e != nil
        ? [NSString stringWithFormat:@"Error: %@",
                                     e.localizedDescription]
        : lui_wv_json_of(r);
      lui_wv_push(core, 4, toks.UTF8String, s.UTF8String);
    }];
  } else {
    /* No async-function API: evaluate a synchronous wrapper that
       JSON-encodes the result. */
    NSString *wrapped = [NSString stringWithFormat:
        @"(function(){try{return JSON.stringify((function(){%@})())}"
         "catch(e){return \"Error: \"+e}})()", body];
    [WV_WEB(w) evaluateJavaScript:wrapped
                completionHandler:^(id r, NSError *e) {
      NSString *s = e != nil
        ? [NSString stringWithFormat:@"Error: %@",
                                     e.localizedDescription]
        : lui_wv_json_of(r);
      lui_wv_push(core, 4, toks.UTF8String, s.UTF8String);
    }];
  }
}

static void lui_wv_mac_set_zoom(LuiWv *w, double z)
{
  WV_WEB(w).pageZoom = z;
}

static double lui_wv_mac_zoom(LuiWv *w) { return WV_WEB(w).pageZoom; }

static void lui_wv_mac_set_ua(LuiWv *w, const char *ua)
{
  WV_WEB(w).customUserAgent =
    ua != NULL && ua[0] != '\0'
      ? [NSString stringWithUTF8String:ua] : nil;
}

static value lui_wv_mac_ua(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  NSString *u = WV_WEB(w).customUserAgent;
  s = caml_copy_string(u != nil ? u.UTF8String : "");
  CAMLreturn(s);
}

static void lui_wv_mac_set_transparent(LuiWv *w, int on)
{
  WKWebView *v = WV_WEB(w);
  NSView *c = WV_CLIP(w);
  v.wantsLayer = YES;
  v.layer.opaque = !on;
  c.layer.opaque = !on;
  if ([v respondsToSelector:@selector(_setDrawsBackground:)])
    [v setValue:@(!on) forKey:@"_drawsBackground"];
}

static void lui_wv_mac_set_frames(LuiWv *w, NSRect frame, NSRect clip)
{
  NSRect outer = lui_wv_mac_rect(w, clip.origin.x, clip.origin.y,
                                clip.size.width, clip.size.height);
  NSRect inner = NSOffsetRect(frame, -clip.origin.x, -clip.origin.y);
  if (!NSEqualRects(WV_CLIP(w).frame, outer)) WV_CLIP(w).frame = outer;
  /* WebKit temporarily moves the web view into its own fullscreen window. */
  if (WV_WEB(w).superview == WV_CLIP(w) && !NSEqualRects(WV_WEB(w).frame, inner))
    WV_WEB(w).frame = inner;
}

static value lui_wv_mac_frame(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(t);
  NSRect f = WV_CLIP(w).frame;
  CGFloat ch = WV_HOST(w).contentView.bounds.size.height;
  t = caml_alloc_tuple(4);
  Store_field(t, 0, caml_copy_double(f.origin.x));
  Store_field(t, 1, caml_copy_double(ch - f.origin.y - f.size.height));
  Store_field(t, 2, caml_copy_double(f.size.width));
  Store_field(t, 3, caml_copy_double(f.size.height));
  CAMLreturn(t);
}

static void lui_wv_mac_set_visible(LuiWv *w, int v)
{
  WV_CLIP(w).hidden = !v;
}

static value lui_wv_mac_capture(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  __block NSData *png = nil;
  __block BOOL done = NO;
  WKSnapshotConfiguration *sc = [[WKSnapshotConfiguration alloc] init];
  [WV_WEB(w) takeSnapshotWithConfiguration:sc
                         completionHandler:^(NSImage *img, NSError *e) {
    if (e == nil && img != nil) {
      NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
          initWithData:[img TIFFRepresentation]];
      if (rep != nil)
        png = [rep representationUsingType:NSBitmapImageFileTypePNG
                                properties:@{}];
    }
    done = YES;
  }];
  /* Bounded run-loop pump until WebKit answers (must be called on the
     UI thread that owns this run loop). */
  {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while (!done && [deadline timeIntervalSinceNow] > 0) {
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                               beforeDate:
          [NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
  }
  if (png == nil) s = caml_copy_string("");
  else s = caml_alloc_initialized_string((mlsize_t)[png length],
                                         (const char *)[png bytes]);
  CAMLreturn(s);
}

static void lui_wv_mac_pump(void)
{
  NSRunLoop *rl = [NSRunLoop currentRunLoop];
  int i;
  /* Bounded: a few short run-loop turns drain pending events, delegate
     callbacks and dispatched main-queue work. */
  for (i = 0; i < 4; i++)
    [rl runMode:NSDefaultRunLoopMode
     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}

/* ===================================================================== */
#elif defined(__linux__)
/* ============ Linux: WebKitGTK/X11 and WPE WebKit/Wayland ============ */

/* Runtime bindings keep GTK, WebKit and Wayland headers out of the SDK
   build. GTK and WPE use the same WebKit operations but have different
   construction, script-handler and presentation interfaces. */

#include <dlfcn.h>
#include <limits.h>
#include <math.h>
#include <stdint.h>

/* Public WPEBackend-fdo exportable-client ABI. */
struct wpe_view_backend_exportable_fdo_client {
  void (*export_buffer_resource)(void *, void *);
  void (*export_dmabuf_resource)(void *, void *);
  void (*export_shm_buffer)(void *, void *);
  void (*reserved0)(void);
  void (*reserved1)(void);
};

struct LuiWpe {
  void *exportable, *backend;
  double x, y, width, height;
  int pixel_width, pixel_height;
  int dirty;
  unsigned buttons;
  unsigned long load_signal, failure_signal, message_signal;
  uint32_t *pixels;
#ifdef LUI_WV_SDL
  void *ime;
  char *preedit;
  unsigned preedit_cursor;
  bool focused, editable;
  SDL_Rect caret;
  SDL_WindowID window_id;
  uint64_t text_input_reset;
  bool suppressed_keys[SDL_SCANCODE_COUNT];
#endif
};

/* Public libwpe input event ABI. */
typedef struct {
  int type;
  uint32_t time;
  int x, y;
  uint32_t button, state, modifiers;
} lui_wpe_pointer_event;

typedef struct {
  int type;
  uint32_t time;
  int x, y;
  uint32_t axis;
  int32_t value;
  uint32_t modifiers;
  double dx, dy;
} lui_wpe_axis_event;

typedef struct {
  uint32_t time, key_code, hardware_key_code;
  bool pressed;
  uint32_t modifiers;
} lui_wpe_keyboard_event;

typedef struct {
  int tried, ok, wayland, wpe_api2;
  char err[160];
  void *glib, *gobject, *gtk, *gdk, *webkit, *jsc, *x11, *cairo;
  void *wpe, *fdo, *wlserver, *xext;
  int (*gtk_init_check)(int *, char ***);
  void *(*gtk_window_new)(int);
  void (*gtk_window_set_decorated)(void *, int);
  void (*gtk_window_set_skip_taskbar_hint)(void *, int);
  void (*gtk_window_set_skip_pager_hint)(void *, int);
  void (*gtk_window_resize)(void *, int, int);
  void (*gtk_container_add)(void *, void *);
  void (*gtk_widget_show_all)(void *);
  void (*gtk_widget_grab_focus)(void *);
  int (*gtk_widget_is_focus)(void *);
  void (*gtk_widget_show)(void *);
  void (*gtk_widget_hide)(void *);
  void (*gtk_widget_realize)(void *);
  void *(*gtk_widget_get_window)(void *);
  void (*gtk_widget_set_size_request)(void *, int, int);
  void (*gtk_widget_queue_draw)(void *);
  void (*gtk_widget_destroy)(void *);
  void *(*gdk_display_get_default)(void);
  void (*gdk_x11_display_error_trap_push)(void *);
  int (*gdk_x11_display_error_trap_pop)(void *);
  void *(*gdk_x11_get_default_xdisplay)(void);
  unsigned long (*gdk_x11_window_get_xid)(void *);
  void (*g_object_unref)(void *);
  unsigned long (*g_signal_connect_data)(void *, const char *, void *,
                                         void *, void *, int);
  void (*g_signal_handler_disconnect)(void *, unsigned long);
  int (*g_main_context_iteration)(void *, int);
  long (*g_get_monotonic_time)(void);
  void (*g_free)(void *);
  void *(*webkit_web_view_new)(void);
  void *(*wpe_web_view_new)(void *);
  void (*webkit_web_view_load_uri)(void *, const char *);
  void (*webkit_web_view_load_html)(void *, const char *, const char *);
  void (*webkit_web_view_reload)(void *);
  void (*webkit_web_view_stop_loading)(void *);
  void (*webkit_web_view_go_back)(void *);
  void (*webkit_web_view_go_forward)(void *);
  int (*webkit_web_view_can_go_back)(void *);
  int (*webkit_web_view_can_go_forward)(void *);
  const char *(*webkit_web_view_get_uri)(void *);
  int (*webkit_web_view_is_loading)(void *);
  void (*webkit_web_view_set_zoom_level)(void *, double);
  double (*webkit_web_view_get_zoom_level)(void *);
  void *(*webkit_web_view_get_settings)(void *);
  void (*webkit_settings_set_user_agent)(void *, const char *);
  const char *(*webkit_settings_get_user_agent)(void *);
  void (*webkit_web_view_set_background_color)(void *, const double *);
  void (*webkit_web_view_run_javascript)(void *, const char *, void *,
                                       void *, void *);
  void (*webkit_web_view_evaluate_javascript)(void *, const char *, long,
                                              const char *, const char *,
                                              void *, void *, void *);
  void *(*webkit_web_view_get_user_content_manager)(void *);
  int (*webkit_user_content_manager_register_script_message_handler)(
      void *, const char *);
  int (*wpe_register_script_message_handler)(void *, const char *,
                                             const char *);
  void (*webkit_web_view_get_snapshot)(void *, int, int, void *, void *,
                                     void *);
  void *(*webkit_web_view_get_snapshot_finish)(void *, void *, void *);
  void *(*webkit_javascript_result_get_js_value)(void *);
  char *(*jsc_value_to_json)(void *, int);
  char *(*jsc_value_to_string)(void *);
  int (*cairo_surface_write_to_png_stream)(void *, void *, void *);
  void (*cairo_surface_destroy)(void *);
  void *(*cairo_image_surface_create_for_data)(unsigned char *, int,
                                                 int, int, int);
  int (*XReparentWindow)(void *, unsigned long, unsigned long, int, int);
  int (*XMoveResizeWindow)(void *, unsigned long, int, int,
                           unsigned, unsigned);
  int (*XMapWindow)(void *, unsigned long);
  int (*XUnmapWindow)(void *, unsigned long);
  int (*XGetInputFocus)(void *, unsigned long *, int *);
  int (*XSetInputFocus)(void *, unsigned long, int, unsigned long);
  int (*XFlush)(void *);
  int (*XSync)(void *, int);
  int (*XShapeQueryExtension)(void *, int *, int *);
  void (*XShapeCombineRectangles)(void *, unsigned long, int, int, int,
                                  lui_x11_rectangle *, int, int, int);
  void (*XShapeCombineMask)(void *, unsigned long, int, int, int,
                            unsigned long, int);
  bool (*wpe_loader_init)(const char *);
  bool (*wpe_fdo_initialize_shm)(void);
  void *(*wpe_view_backend_exportable_fdo_create)(
      const struct wpe_view_backend_exportable_fdo_client *, void *,
      uint32_t, uint32_t);
  void (*wpe_view_backend_exportable_fdo_destroy)(void *);
  void *(*wpe_view_backend_exportable_fdo_get_view_backend)(void *);
  void (*wpe_view_backend_exportable_fdo_dispatch_frame_complete)(void *);
  void (*wpe_view_backend_exportable_fdo_dispatch_release_buffer)(void *, void *);
  void (*wpe_view_backend_exportable_fdo_dispatch_release_shm_exported_buffer)(
      void *, void *);
  void *(*wpe_fdo_shm_exported_buffer_get_shm_buffer)(void *);
  void *(*webkit_web_view_backend_new)(void *, void (*)(void *), void *);
  void (*wpe_view_backend_add_activity_state)(void *, unsigned);
  void (*wpe_view_backend_remove_activity_state)(void *, unsigned);
  void (*wpe_view_backend_dispatch_set_size)(void *, uint32_t, uint32_t);
  void (*wpe_view_backend_dispatch_pointer_event)(void *, lui_wpe_pointer_event *);
  void (*wpe_view_backend_dispatch_axis_event)(void *, lui_wpe_axis_event *);
  void (*wpe_view_backend_dispatch_keyboard_event)(void *, lui_wpe_keyboard_event *);
  uint32_t (*wpe_unicode_to_key_code)(uint32_t);
  void (*wl_shm_buffer_begin_access)(void *);
  void (*wl_shm_buffer_end_access)(void *);
  void *(*wl_shm_buffer_get_data)(void *);
  int (*wl_shm_buffer_get_width)(void *);
  int (*wl_shm_buffer_get_height)(void *);
  int (*wl_shm_buffer_get_stride)(void *);
  uint32_t (*wl_shm_buffer_get_format)(void *);
} lui_gtk_t;

static lui_gtk_t G;

#ifdef LUI_WV_SDL
/* Public GTypeQuery and the WebKitInputMethodContextClass vtable after its
   GObjectClass parent. Query the parent size so WPE remains optional and
   builds without GLib or WebKit development headers. */
typedef struct {
  uintptr_t type;
  const char *type_name;
  unsigned class_size, instance_size;
} lui_gtype_query;

typedef struct {
  void (*preedit_started)(void *);
  void (*preedit_changed)(void *);
  void (*preedit_finished)(void *);
  void (*committed)(void *, const char *);
  void (*delete_surrounding)(void *, int, unsigned);
  void (*set_enable_preedit)(void *, int);
  void (*get_preedit)(void *, char **, void **, unsigned *);
  int (*filter_key_event)(void *, void *);
  void (*notify_focus_in)(void *);
  void (*notify_focus_out)(void *);
  void (*notify_cursor_area)(void *, int, int, int, int);
  void (*notify_surrounding)(void *, const char *, unsigned, unsigned, unsigned);
  void (*reset)(void *);
} lui_wpe_ime_class;

static struct {
  uintptr_t type;
  unsigned parent_class_size;
  uintptr_t (*g_object_get_type)(void);
  void (*g_type_query)(uintptr_t, lui_gtype_query *);
  uintptr_t (*g_type_register_static_simple)(uintptr_t, const char *, unsigned,
      void (*)(void *, void *), unsigned, void (*)(void *, void *), unsigned);
  void *(*g_object_new)(uintptr_t, const char *, ...);
  void *(*g_object_get_data)(void *, const char *);
  void (*g_object_set_data)(void *, const char *, void *);
  void (*g_signal_emit_by_name)(void *, const char *, ...);
  char *(*g_strdup)(const char *);
  long (*g_utf8_strlen)(const char *, long);
  uintptr_t (*webkit_input_method_context_get_type)(void);
  int (*webkit_input_method_context_get_input_purpose)(void *);
  void (*webkit_web_view_set_input_method_context)(void *, void *);
} WpeIme;

static const char *lui_wpe_ime_data_key = "lui-wpe-ime-view";

static struct LuiWpe *lui_wpe_ime_view(void *context)
{
  return WpeIme.g_object_get_data(context, lui_wpe_ime_data_key);
}

static void lui_wpe_ime_clear(struct LuiWpe *w)
{
  free(w->preedit);
  w->preedit = NULL;
  w->preedit_cursor = 0;
}

static void lui_wpe_ime_stop_sdl(struct LuiWpe *w)
{
  SDL_Window *window = SDL_GetWindowFromID(w->window_id);
  if (!window || !SDL_TextInputActive(window)) return;
  /* SDL's Wayland driver has no ClearComposition hook. Disable text input
     to reset the compositor or IME, and let the host reapply its claim. */
  SDL_StopTextInput(window);
  w->text_input_reset = SDL_GetTicksNS();
}

static bool lui_wpe_ime_accepts_text(struct LuiWpe *w, SDL_WindowID id, uint64_t timestamp)
{
  if (!w->editable || timestamp < w->text_input_reset) return false;
  SDL_Window *window = SDL_GetWindowFromID(id);
  return window && SDL_TextInputActive(window);
}

static void lui_wpe_ime_reset(void *context)
{
  struct LuiWpe *w = lui_wpe_ime_view(context);
  if (!w || !w->preedit) return;
  lui_wpe_ime_clear(w);
  lui_wpe_ime_stop_sdl(w);
}

static void lui_wpe_ime_get_preedit(void *context, char **text,
                                   void **underlines, unsigned *cursor)
{
  struct LuiWpe *w = lui_wpe_ime_view(context);
  *text = WpeIme.g_strdup(w && w->preedit ? w->preedit : "");
  *underlines = NULL;
  *cursor = w ? w->preedit_cursor : 0;
}

static void lui_wpe_ime_focus_in(void *context)
{
  struct LuiWpe *w = lui_wpe_ime_view(context);
  if (w) w->editable = w->focused;
}

static void lui_wpe_ime_focus_out(void *context)
{
  struct LuiWpe *w = lui_wpe_ime_view(context);
  if (!w) return;
  lui_wpe_ime_reset(context);
  w->editable = false;
  /* WebKit can suppress an unchanged cursor area after refocus. */
}

static void lui_wpe_ime_cursor_area(void *context, int x, int y, int width,
                                    int height)
{
  struct LuiWpe *w = lui_wpe_ime_view(context);
  if (w) w->caret = (SDL_Rect){x, y, width, height};
}

static void lui_wpe_ime_class_init(void *klass, void *data)
{
  (void)data;
  lui_wpe_ime_class *ime = (void *)((char *)klass + WpeIme.parent_class_size);
  ime->get_preedit = lui_wpe_ime_get_preedit;
  ime->notify_focus_in = lui_wpe_ime_focus_in;
  ime->notify_focus_out = lui_wpe_ime_focus_out;
  ime->notify_cursor_area = lui_wpe_ime_cursor_area;
  ime->reset = lui_wpe_ime_reset;
}

static void lui_wpe_ime_init(void)
{
#define IME_SYMBOL(lib, field) \
  do { \
    *(void **)&WpeIme.field = dlsym(lib, #field); \
    if (!WpeIme.field) return; \
  } while (0)
  IME_SYMBOL(G.gobject, g_object_get_type);
  IME_SYMBOL(G.gobject, g_type_query);
  IME_SYMBOL(G.gobject, g_type_register_static_simple);
  IME_SYMBOL(G.gobject, g_object_new);
  IME_SYMBOL(G.gobject, g_object_get_data);
  IME_SYMBOL(G.gobject, g_object_set_data);
  IME_SYMBOL(G.gobject, g_signal_emit_by_name);
  IME_SYMBOL(G.glib, g_strdup);
  IME_SYMBOL(G.glib, g_utf8_strlen);
  IME_SYMBOL(G.webkit, webkit_input_method_context_get_type);
  IME_SYMBOL(G.webkit, webkit_input_method_context_get_input_purpose);
  IME_SYMBOL(G.webkit, webkit_web_view_set_input_method_context);
#undef IME_SYMBOL
  lui_gtype_query parent = {0}, context = {0};
  WpeIme.g_type_query(WpeIme.g_object_get_type(), &parent);
  WpeIme.g_type_query(WpeIme.webkit_input_method_context_get_type(), &context);
  if (!parent.class_size || !context.instance_size ||
      context.class_size < parent.class_size + sizeof(lui_wpe_ime_class))
    return;
  WpeIme.parent_class_size = parent.class_size;
  WpeIme.type = WpeIme.g_type_register_static_simple(context.type,
      "LuiWpeInputMethodContext", context.class_size, lui_wpe_ime_class_init,
      context.instance_size, NULL, 0);
}

static void lui_wpe_ime_finish(struct LuiWpe *w)
{
  if (!w->preedit) return;
  lui_wpe_ime_clear(w);
  WpeIme.g_signal_emit_by_name(w->ime, "preedit-finished");
}

static void lui_wpe_ime_commit(struct LuiWpe *w, const char *text)
{
  WpeIme.g_signal_emit_by_name(w->ime, "committed", text);
  lui_wpe_ime_finish(w);
}

static void lui_wpe_ime_cancel(struct LuiWpe *w)
{
  /* WPE 2.36 can leave marked text behind on preedit-finished alone.
     An empty commit replaces the marked range and ends composition. */
  if (w->preedit) lui_wpe_ime_commit(w, "");
}

static void lui_wpe_ime_interrupt(struct LuiWpe *w, bool confirm)
{
  if (!w->preedit) return;
  lui_wpe_ime_stop_sdl(w);
  lui_wpe_ime_commit(w, confirm ? w->preedit : "");
}

static void lui_wpe_ime_edit(struct LuiWpe *w, const char *text, int cursor)
{
  if (!text || !*text) {
    lui_wpe_ime_cancel(w);
    return;
  }
  char *copy = strdup(text);
  if (!copy) return;
  bool starting = w->preedit == NULL;
  free(w->preedit);
  w->preedit = copy;
  unsigned length = (unsigned)WpeIme.g_utf8_strlen(text, -1);
  w->preedit_cursor = cursor >= 0 && (unsigned)cursor < length
      ? (unsigned)cursor : length;
  if (starting) WpeIme.g_signal_emit_by_name(w->ime, "preedit-started");
  WpeIme.g_signal_emit_by_name(w->ime, "preedit-changed");
}

static void lui_wpe_ime_blur(struct LuiWpe *w)
{
  w->focused = false;
  lui_wpe_ime_interrupt(w, false);
  if (w->ime) lui_wpe_ime_focus_out(w->ime);
  memset(w->suppressed_keys, 0, sizeof w->suppressed_keys);
}
#endif

static int lui_wv_wayland(void)
{
#ifdef LUI_WV_SDL
  const char *driver = SDL_GetCurrentVideoDriver();
  return driver != NULL && strcmp(driver, "wayland") == 0;
#else
  return 0;
#endif
}

static int lui_bind(void *lib, void **fp, const char *sym)
{
  *fp = dlsym(lib, sym);
  if (*fp != NULL) return 0;
  snprintf(G.err, sizeof G.err, "missing symbol %s", sym);
  return -1;
}

#define BIND(lib, field) \
  do { if (lui_bind(lib, (void **)&G.field, #field) != 0) return -1; } \
  while (0)

static int lui_gtk_init(void)
{
  if (G.tried) return G.ok ? 0 : -1;
  G.tried = 1;
  G.wayland = lui_wv_wayland();
#define TRY_LIB(field, ...) \
  do { \
    const char *cands[] = { __VA_ARGS__ }; \
    size_t i; \
    for (i = 0; i < sizeof cands / sizeof cands[0]; i++) { \
      G.field = dlopen(cands[i], RTLD_NOW | RTLD_GLOBAL); \
      if (G.field != NULL) break; \
    } \
    if (G.field == NULL) { \
      snprintf(G.err, sizeof G.err, "cannot load %s", cands[0]); \
      return -1; \
    } \
  } while (0)

  TRY_LIB(glib,   "libglib-2.0.so.0", "libglib-2.0.so");
  TRY_LIB(gobject,"libgobject-2.0.so.0", "libgobject-2.0.so");
  TRY_LIB(cairo,  "libcairo.so.2", "libcairo.so");

  if (G.wayland) {
    TRY_LIB(webkit, "libWPEWebKit-2.0.so.1", "libWPEWebKit-1.1.so.0",
                    "libWPEWebKit-1.0.so.3");
    TRY_LIB(wpe, "libwpe-1.0.so.1");
    TRY_LIB(fdo, "libWPEBackend-fdo-1.0.so.1");
    TRY_LIB(wlserver, "libwayland-server.so.0");
    /* Resolve JSC from the selected WPE WebKit and its dependencies. */
    G.jsc = G.webkit;
    G.wpe_api2 = dlsym(G.webkit, "webkit_javascript_result_get_js_value") == NULL;
    if (lui_bind(G.webkit, (void **)&G.wpe_web_view_new, "webkit_web_view_new") != 0)
      return -1;
    BIND(G.webkit, webkit_web_view_backend_new);
    BIND(G.gobject, g_signal_handler_disconnect);
    BIND(G.wpe, wpe_loader_init);
    BIND(G.wpe, wpe_view_backend_add_activity_state);
    BIND(G.wpe, wpe_view_backend_remove_activity_state);
    BIND(G.wpe, wpe_view_backend_dispatch_set_size);
    BIND(G.wpe, wpe_view_backend_dispatch_pointer_event);
    BIND(G.wpe, wpe_view_backend_dispatch_axis_event);
    BIND(G.wpe, wpe_view_backend_dispatch_keyboard_event);
    BIND(G.wpe, wpe_unicode_to_key_code);
    BIND(G.fdo, wpe_fdo_initialize_shm);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_create);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_destroy);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_get_view_backend);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_dispatch_frame_complete);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_dispatch_release_buffer);
    BIND(G.fdo, wpe_view_backend_exportable_fdo_dispatch_release_shm_exported_buffer);
    BIND(G.fdo, wpe_fdo_shm_exported_buffer_get_shm_buffer);
    BIND(G.wlserver, wl_shm_buffer_begin_access);
    BIND(G.wlserver, wl_shm_buffer_end_access);
    BIND(G.wlserver, wl_shm_buffer_get_data);
    BIND(G.wlserver, wl_shm_buffer_get_width);
    BIND(G.wlserver, wl_shm_buffer_get_height);
    BIND(G.wlserver, wl_shm_buffer_get_stride);
    BIND(G.wlserver, wl_shm_buffer_get_format);
    BIND(G.cairo, cairo_image_surface_create_for_data);
    if (!G.wpe_loader_init("libWPEBackend-fdo-1.0.so.1")
        || !G.wpe_fdo_initialize_shm()) {
      snprintf(G.err, sizeof G.err, "cannot initialize the WPE shared-memory backend");
      return -1;
    }
#ifdef LUI_WV_SDL
    lui_wpe_ime_init();
#endif
  } else {
    TRY_LIB(x11,    "libX11.so.6", "libX11.so");
    TRY_LIB(gdk,    "libgdk-3.so.0", "libgdk-3.so");
    TRY_LIB(gtk,    "libgtk-3.so.0", "libgtk-3.so");
    TRY_LIB(webkit, "libwebkit2gtk-4.1.so.0", "libwebkit2gtk-4.1.so",
                    "libwebkit2gtk-4.0.so.37", "libwebkit2gtk-4.0.so");
    G.jsc = G.webkit;
    BIND(G.gtk, gtk_init_check);
    BIND(G.gtk, gtk_window_new);
    BIND(G.gtk, gtk_window_set_decorated);
    BIND(G.gtk, gtk_window_set_skip_taskbar_hint);
    BIND(G.gtk, gtk_window_set_skip_pager_hint);
    BIND(G.gtk, gtk_window_resize);
    BIND(G.gtk, gtk_container_add);
    BIND(G.gtk, gtk_widget_show_all);
    BIND(G.gtk, gtk_widget_grab_focus);
    BIND(G.gtk, gtk_widget_is_focus);
    BIND(G.gtk, gtk_widget_show);
    BIND(G.gtk, gtk_widget_hide);
    BIND(G.gtk, gtk_widget_realize);
    BIND(G.gtk, gtk_widget_get_window);
    BIND(G.gtk, gtk_widget_set_size_request);
    BIND(G.gtk, gtk_widget_queue_draw);
    BIND(G.gtk, gtk_widget_destroy);
    BIND(G.gdk, gdk_display_get_default);
    BIND(G.gdk, gdk_x11_display_error_trap_push);
    BIND(G.gdk, gdk_x11_display_error_trap_pop);
    BIND(G.gdk, gdk_x11_get_default_xdisplay);
    BIND(G.gdk, gdk_x11_window_get_xid);
    BIND(G.webkit, webkit_web_view_new);
    BIND(G.webkit, webkit_web_view_get_snapshot);
    BIND(G.webkit, webkit_web_view_get_snapshot_finish);
    BIND(G.x11, XReparentWindow);
    BIND(G.x11, XMoveResizeWindow);
    BIND(G.x11, XMapWindow);
    BIND(G.x11, XUnmapWindow);
    BIND(G.x11, XGetInputFocus);
    BIND(G.x11, XSetInputFocus);
    BIND(G.x11, XFlush);
    BIND(G.x11, XSync);
    G.xext = dlopen("libXext.so.6", RTLD_NOW | RTLD_LOCAL);
    if (G.xext) {
      G.XShapeQueryExtension = dlsym(G.xext, "XShapeQueryExtension");
      G.XShapeCombineRectangles = dlsym(G.xext, "XShapeCombineRectangles");
      G.XShapeCombineMask = dlsym(G.xext, "XShapeCombineMask");
    }
    if (!G.gtk_init_check(NULL, NULL)) {
      snprintf(G.err, sizeof G.err, "gtk_init_check failed (no display?)");
      return -1;
    }
  }

  BIND(G.glib, g_main_context_iteration);
  BIND(G.glib, g_get_monotonic_time);
  BIND(G.glib, g_free);
  BIND(G.gobject, g_object_unref);
  BIND(G.gobject, g_signal_connect_data);
  BIND(G.webkit, webkit_web_view_load_uri);
  BIND(G.webkit, webkit_web_view_load_html);
  BIND(G.webkit, webkit_web_view_reload);
  BIND(G.webkit, webkit_web_view_stop_loading);
  BIND(G.webkit, webkit_web_view_go_back);
  BIND(G.webkit, webkit_web_view_go_forward);
  BIND(G.webkit, webkit_web_view_can_go_back);
  BIND(G.webkit, webkit_web_view_can_go_forward);
  BIND(G.webkit, webkit_web_view_get_uri);
  BIND(G.webkit, webkit_web_view_is_loading);
  BIND(G.webkit, webkit_web_view_set_zoom_level);
  BIND(G.webkit, webkit_web_view_get_zoom_level);
  BIND(G.webkit, webkit_web_view_get_settings);
  BIND(G.webkit, webkit_settings_set_user_agent);
  BIND(G.webkit, webkit_settings_get_user_agent);
  BIND(G.webkit, webkit_web_view_set_background_color);
  /* evaluate_javascript is the non-deprecated API but only exists in
     WebKitGTK 2.40+. Keep the legacy entry as a fallback for older 4.0
     runtimes; modern runtimes must prefer evaluate because the legacy
     entry can reject host-injected scripts with Unexpected EOF. */
  G.webkit_web_view_evaluate_javascript =
      dlsym(G.webkit, "webkit_web_view_evaluate_javascript");
  G.webkit_web_view_run_javascript =
      dlsym(G.webkit, "webkit_web_view_run_javascript");
  if (G.webkit_web_view_evaluate_javascript == NULL
      && G.webkit_web_view_run_javascript == NULL) {
    snprintf(G.err, sizeof G.err, "missing JavaScript evaluation entry");
    return -1;
  }
  BIND(G.webkit, webkit_web_view_get_user_content_manager);
  if (G.wpe_api2) {
    if (lui_bind(G.webkit, (void **)&G.wpe_register_script_message_handler,
                 "webkit_user_content_manager_register_script_message_handler") != 0)
      return -1;
  } else {
    BIND(G.webkit, webkit_user_content_manager_register_script_message_handler);
    BIND(G.webkit, webkit_javascript_result_get_js_value);
  }
  BIND(G.jsc, jsc_value_to_json);
  BIND(G.jsc, jsc_value_to_string);
  BIND(G.cairo, cairo_surface_write_to_png_stream);
  BIND(G.cairo, cairo_surface_destroy);
  G.ok = 1;
  return 0;
#undef TRY_LIB
}

/* WebKitLoadEvent: STARTED 0, REDIRECTED 1, COMMITTED 2, FINISHED 3.
   Signal callbacks receive the core sentinel as user data: they may
   fire after the owning view was destroyed. */
static void lui_gtk_on_load_changed(void *web, int ev, void *data)
{
  LuiWvCore *c = (LuiWvCore *)data;
  const char *u = G.webkit_web_view_get_uri(web);
  switch (ev) {
  case 0: lui_wv_push(c, 0, u, ""); break;
  case 2: lui_wv_push(c, 1, u, ""); break;
  case 3: lui_wv_push(c, 2, u, ""); break;
  default: break;
  }
}

/* GError layout: { GQuark domain; gint code; gchar *message; } */
typedef struct { unsigned int domain; int code; char *message; } lui_gerror;

static int lui_gtk_on_load_failed(void *web, int ev, char *uri,
                                  void *err, void *data)
{
  LuiWvCore *c = (LuiWvCore *)data;
  const char *msg = err != NULL ? ((lui_gerror *)err)->message : "";
  lui_wv_push(c, 3, uri != NULL ? uri : "", msg);
  (void)web; (void)ev;
  return 0;
}

static void lui_gtk_on_script_message(void *ucc, void *result, void *data)
{
  LuiWvCore *c = (LuiWvCore *)data;
  void *v = G.wpe_api2 ? result : G.webkit_javascript_result_get_js_value(result);
  /* to_string (not to_json): the "tok\njson" call_async payload needs
     a literal newline to split on. */
  char *txt = G.jsc_value_to_string(v);
  if (txt != NULL) {
    char *nl = strchr(txt, '\n');
    size_t toklen = nl != NULL ? (size_t)(nl - txt) : 0;
    if (toklen > 0 && strspn(txt, "0123456789") == toklen) {
      *nl = '\0';
      lui_wv_push(c, 4, txt, nl + 1);
    } else {
      lui_wv_push(c, 5, txt, "");
    }
    G.g_free(txt);
  }
  (void)ucc;
}

typedef struct {
  int done;
  char *buf;
  size_t len, cap;
} lui_snap_t;

/* cairo_write_func_t: 0 (CAIRO_STATUS_SUCCESS) on success. */
static int lui_png_write(void *data, const unsigned char *buf,
                         unsigned int len)
{
  lui_snap_t *s = (lui_snap_t *)data;
  if (s->len + len > s->cap) {
    size_t nc = (s->len + len) * 2 + 64;
    char *nb = (char *)realloc(s->buf, nc);
    if (nb == NULL) return 7; /* CAIRO_STATUS_WRITE_ERROR */
    s->buf = nb;
    s->cap = nc;
  }
  memcpy(s->buf + s->len, buf, len);
  s->len += len;
  return 0;
}

static void lui_gtk_on_snapshot(void *src, void *res, void *data)
{
  lui_snap_t *s = (lui_snap_t *)data;
  void *err = NULL;
  void *surf = G.webkit_web_view_get_snapshot_finish(src, res, &err);
  if (surf != NULL) {
    G.cairo_surface_write_to_png_stream(surf, lui_png_write, s);
    G.cairo_surface_destroy(surf);
  }
  s->done = 1;
}

static void lui_gtk_pump(void)
{
  if (!G.ok) return;
  while (G.g_main_context_iteration(NULL, 0)) {}
}

/* Match the host's logical viewport. SDL owns the window and receives
   all Wayland events. WPE renders on its private shared-memory backend,
   so the two libraries never exchange wl_surface ownership. */
static uint32_t lui_wpe_dimension(double n)
{
  if (!isfinite(n) || n < 1.) return 1;
  return n > 8192. ? 8192 : (uint32_t)(n + 0.5);
}

static void lui_wpe_set_frame(struct LuiWpe *w, double x, double y,
                              double width, double height)
{
  uint32_t pw = lui_wpe_dimension(width), ph = lui_wpe_dimension(height);
  int resized = pw != lui_wpe_dimension(w->width)
             || ph != lui_wpe_dimension(w->height);
  w->x = x;
  w->y = y;
  w->width = width;
  w->height = height;
  if (resized) {
    w->dirty = 0;
    G.wpe_view_backend_dispatch_set_size(w->backend, pw, ph);
  }
}

static void lui_wpe_export_buffer(void *data, void *resource)
{
  struct LuiWpe *w = data;
  G.wpe_view_backend_exportable_fdo_dispatch_release_buffer(w->exportable, resource);
  G.wpe_view_backend_exportable_fdo_dispatch_frame_complete(w->exportable);
}

static void lui_wpe_export_shm(void *data, void *buffer)
{
  struct LuiWpe *w = data;
  void *shm = G.wpe_fdo_shm_exported_buffer_get_shm_buffer(buffer);
  int width = G.wl_shm_buffer_get_width(shm);
  int height = G.wl_shm_buffer_get_height(shm);
  int stride = G.wl_shm_buffer_get_stride(shm);
  uint32_t format = G.wl_shm_buffer_get_format(shm);
  /* wl_shm ARGB8888 = 0, XRGB8888 = 1. Ignore frames still in flight
     from before a resize. */
  if (width > 0 && height > 0
      && (uint32_t)width == lui_wpe_dimension(w->width)
      && (uint32_t)height == lui_wpe_dimension(w->height)
      && stride >= width * 4 && format <= 1) {
    size_t row_bytes = (size_t)width * 4;
    uint32_t *pixels = w->pixels;
    if (width != w->pixel_width || height != w->pixel_height)
      pixels = realloc(pixels, row_bytes * (size_t)height);
    if (pixels != NULL) {
      w->pixels = pixels;
      w->pixel_width = width;
      w->pixel_height = height;
      G.wl_shm_buffer_begin_access(shm);
      unsigned char *src = G.wl_shm_buffer_get_data(shm);
      for (int y = 0; y < height; y++)
        memcpy(pixels + (size_t)y * width, src + (size_t)y * stride, row_bytes);
      G.wl_shm_buffer_end_access(shm);
      if (format == 1)
        for (size_t i = 0; i < (size_t)width * height; i++)
          pixels[i] |= UINT32_C(0xff000000);
      w->dirty = 1;
    }
  }
  G.wpe_view_backend_exportable_fdo_dispatch_release_shm_exported_buffer(w->exportable, buffer);
  G.wpe_view_backend_exportable_fdo_dispatch_frame_complete(w->exportable);
}

static void lui_wpe_free(void *data)
{
  struct LuiWpe *w = data;
  G.wpe_view_backend_exportable_fdo_destroy(w->exportable);
  free(w->pixels);
  free(w);
}

static const char *lui_wpe_create(LuiWv *view, double x, double y,
                                  double width, double height)
{
  static const struct wpe_view_backend_exportable_fdo_client client = {
    .export_buffer_resource = lui_wpe_export_buffer,
    .export_shm_buffer = lui_wpe_export_shm,
  };
  struct LuiWpe *w = calloc(1, sizeof(*w));
  if (!w) return "cannot allocate WPE view";
  w->x = x;
  w->y = y;
  w->width = width;
  w->height = height;
  w->exportable = G.wpe_view_backend_exportable_fdo_create(
      &client, w, lui_wpe_dimension(width), lui_wpe_dimension(height));
  if (!w->exportable) {
    free(w);
    return "cannot create WPE view backend";
  }
  w->backend = G.wpe_view_backend_exportable_fdo_get_view_backend(w->exportable);
  void *backend = G.webkit_web_view_backend_new(w->backend, lui_wpe_free, w);
  view->web = G.wpe_web_view_new(backend);
  view->wpe = w;
#ifdef LUI_WV_SDL
  if (WpeIme.type) {
    w->ime = WpeIme.g_object_new(WpeIme.type, NULL);
    WpeIme.g_object_set_data(w->ime, lui_wpe_ime_data_key, w);
    WpeIme.webkit_web_view_set_input_method_context(view->web, w->ime);
  }
#endif
  return NULL;
}

static void lui_gtk_connect(LuiWv *w)
{
  unsigned long load = G.g_signal_connect_data(w->web, "load-changed",
                          (void *)lui_gtk_on_load_changed, w->core, NULL, 0);
  unsigned long failure = G.g_signal_connect_data(w->web, "load-failed",
                          (void *)lui_gtk_on_load_failed, w->core, NULL, 0);
  void *ucc = G.webkit_web_view_get_user_content_manager(w->web);
  unsigned long message = G.g_signal_connect_data(ucc, "script-message-received::lui_wv",
                          (void *)lui_gtk_on_script_message, w->core, NULL, 0);
  if (w->wpe) {
    w->wpe->load_signal = load;
    w->wpe->failure_signal = failure;
    w->wpe->message_signal = message;
  }
  if (G.wpe_api2)
    G.wpe_register_script_message_handler(ucc, "lui_wv", NULL);
  else
    G.webkit_user_content_manager_register_script_message_handler(ucc, "lui_wv");
}

static void lui_gtk_create(LuiWv *w, value vhost,
                           double x, double y, double ww, double hh)
{
  w->host_xid = (unsigned long)(intnat)Nativeint_val(vhost);
  w->dpy = G.gdk_x11_get_default_xdisplay();
  w->win = G.gtk_window_new(0); /* GTK_WINDOW_TOPLEVEL */
  G.gtk_window_set_decorated(w->win, 0);
  G.gtk_window_set_skip_taskbar_hint(w->win, 1);
  G.gtk_window_set_skip_pager_hint(w->win, 1);
  G.gtk_window_resize(w->win, (int)ww, (int)hh);
  w->web = G.webkit_web_view_new();
  G.gtk_container_add(w->win, w->web);
  G.gtk_widget_set_size_request(w->web, (int)ww, (int)hh);
  lui_gtk_connect(w);
  /* Realize, then reparent the GTK window's X11 window into the SDL
     host's XID — best-effort foreign embedding; falls back to a
     standalone GTK window if the X server refuses it. */
  G.gtk_widget_realize(w->win);
  {
    void *gw = G.gtk_widget_get_window(w->win);
    w->xid = G.gdk_x11_window_get_xid(gw);
    if (w->dpy != NULL && w->host_xid != 0 && w->xid != 0) {
      int event_base, error_base;
      w->can_clip = G.XShapeQueryExtension && G.XShapeCombineRectangles &&
        G.XShapeCombineMask && G.XShapeQueryExtension(w->dpy, &event_base, &error_base);
      G.XReparentWindow(w->dpy, w->xid, w->host_xid, (int)x, (int)y);
      G.XMoveResizeWindow(w->dpy, w->xid, (int)x, (int)y,
                          (unsigned)ww, (unsigned)hh);
    }
  }
  w->visible = 1;
  G.gtk_widget_show_all(w->win);
  if (w->dpy != NULL && w->xid != 0) {
    G.XMapWindow(w->dpy, w->xid);
    G.XFlush(w->dpy);
  }
  lui_gtk_pump();
}

static void lui_gtk_destroy(LuiWv *w)
{
  if (w->wpe != NULL) {
#ifdef LUI_WV_SDL
    if (w->wpe->ime) {
      lui_wpe_ime_blur(w->wpe);
      WpeIme.webkit_web_view_set_input_method_context(w->web, NULL);
      WpeIme.g_object_set_data(w->wpe->ime, lui_wpe_ime_data_key, NULL);
      G.g_object_unref(w->wpe->ime);
    }
#endif
    void *ucc = G.webkit_web_view_get_user_content_manager(w->web);
    G.g_signal_handler_disconnect(ucc, w->wpe->message_signal);
    G.g_signal_handler_disconnect(w->web, w->wpe->load_signal);
    G.g_signal_handler_disconnect(w->web, w->wpe->failure_signal);
    G.g_object_unref(w->web);
  } else if (w->win != NULL) {
    G.gtk_widget_destroy(w->win);
    /* Finish destroying the reparented X11 child before the caller can
       destroy its host window on a separate X connection. */
    if (w->dpy != NULL && w->host_xid != 0 && w->xid != 0)
      G.XSync(w->dpy, 0);
  }
  w->win = w->web = NULL;
}

static void lui_gtk_load_url(LuiWv *w, const char *u)
{
  G.webkit_web_view_load_uri(w->web, u);
}

static void lui_gtk_load_html(LuiWv *w, const char *h, const char *b)
{
  G.webkit_web_view_load_html(w->web, h,
                              b != NULL && b[0] ? b : NULL);
}

static void lui_gtk_load_file(LuiWv *w, const char *p)
{
  char url[4096];
  if (p[0] == '/') snprintf(url, sizeof url, "file://%s", p);
  else snprintf(url, sizeof url, "file:///%s", p);
  G.webkit_web_view_load_uri(w->web, url);
}

static void lui_gtk_nav(LuiWv *w, int d)
{
  switch (d) {
  case 0: G.webkit_web_view_go_back(w->web); break;
  case 1: G.webkit_web_view_go_forward(w->web); break;
  case 2: G.webkit_web_view_reload(w->web); break;
  case 3: G.webkit_web_view_stop_loading(w->web); break;
  default: break;
  }
}

static int lui_gtk_can_nav(LuiWv *w)
{
  return (G.webkit_web_view_can_go_back(w->web) ? 1 : 0) |
         (G.webkit_web_view_can_go_forward(w->web) ? 2 : 0);
}

static value lui_gtk_url(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  const char *u = G.webkit_web_view_get_uri(w->web);
  s = caml_copy_string(u != NULL ? u : "");
  CAMLreturn(s);
}

static int lui_gtk_is_loading(LuiWv *w)
{
  return G.webkit_web_view_is_loading(w->web);
}

static void lui_gtk_run_js(LuiWv *w, const char *js)
{
  if (G.webkit_web_view_evaluate_javascript != NULL)
    G.webkit_web_view_evaluate_javascript(w->web, js, -1, NULL, NULL,
                                          NULL, NULL, NULL);
  else
    G.webkit_web_view_run_javascript(w->web, js, NULL, NULL, NULL);
}

static void lui_gtk_eval(LuiWv *w, const char *js)
{
  lui_gtk_run_js(w, js);
}

static void lui_gtk_call_async(LuiWv *w, int tok, const char *js)
{
  /* WebKitGTK has no async-function entry: wrap the body in an async
     IIFE that posts the JSON result through the script-message channel
     as "tok\njson" — decoded like other tag-4 results. */
  const char *tmpl =
    "(async()=>{try{var v=await(async()=>{%s})();"
    "webkit.messageHandlers.lui_wv.postMessage('%d\\n'+JSON.stringify(v))}"
    "catch(e){webkit.messageHandlers.lui_wv.postMessage("
    "'%d\\nError: '+String(e))}})()";
  char *buf = (char *)malloc(strlen(tmpl) + strlen(js) + 64);
  if (buf == NULL) caml_raise_out_of_memory();
  sprintf(buf, tmpl, js, tok, tok);
  lui_gtk_run_js(w, buf);
  free(buf);
}

static void lui_gtk_set_zoom(LuiWv *w, double z)
{
  G.webkit_web_view_set_zoom_level(w->web, z);
}

static double lui_gtk_zoom(LuiWv *w)
{
  return G.webkit_web_view_get_zoom_level(w->web);
}

static void lui_gtk_set_ua(LuiWv *w, const char *ua)
{
  G.webkit_settings_set_user_agent(
      G.webkit_web_view_get_settings(w->web),
      ua != NULL && ua[0] ? ua : NULL);
}

static value lui_gtk_ua(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  const char *u = G.webkit_settings_get_user_agent(
      G.webkit_web_view_get_settings(w->web));
  s = caml_copy_string(u != NULL ? u : "");
  CAMLreturn(s);
}

static void lui_gtk_set_transparent(LuiWv *w, int on)
{
  /* GdkRGBA is four doubles. */
  double rgba[4] = { 0.0, 0.0, 0.0, on ? 0.0 : 1.0 };
  G.webkit_web_view_set_background_color(w->web, rgba);
}

static void lui_gtk_set_frames(LuiWv *w, value frame, value clip)
{
  if (w->wpe != NULL) {
    lui_wpe_set_frame(w->wpe, Double_field(frame, 0), Double_field(frame, 1),
                      Double_field(frame, 2), Double_field(frame, 3));
    return;
  }
  value placement = w->can_clip ? frame : clip;
  int x = (int)Double_field(placement, 0), y = (int)Double_field(placement, 1);
  int width = (int)Double_field(placement, 2), height = (int)Double_field(placement, 3);
  G.gtk_widget_set_size_request(w->web, width, height);
  G.gtk_window_resize(w->win, width, height);
  if (w->dpy != NULL && w->xid != 0) {
    G.XMoveResizeWindow(w->dpy, w->xid, x, y, (unsigned)width, (unsigned)height);
    if (w->can_clip) {
      /* Shape the X window directly: GTK still treats the reparented
         widget as a toplevel, and its widget shape does not reach this XID. */
      enum { ShapeBounding = 0, ShapeSet = 0, Unsorted = 0 };
      lui_x11_rectangle bounds = {
        .x = (int)Double_field(clip, 0) - x,
        .y = (int)Double_field(clip, 1) - y,
        .width = (int)Double_field(clip, 2),
        .height = (int)Double_field(clip, 3),
      };
      bool clipped = bounds.x || bounds.y || bounds.width != width || bounds.height != height;
      lui_x11_rectangle previous = w->clip_bounds;
      bool reveals_content = w->clipped &&
        (bounds.x < previous.x || bounds.y < previous.y ||
         bounds.x + bounds.width > previous.x + previous.width ||
         bounds.y + bounds.height > previous.y + previous.height);
      if (clipped)
        G.XShapeCombineRectangles(w->dpy, w->xid, ShapeBounding, 0, 0,
                                  &bounds, 1, ShapeSet, Unsorted);
      else if (w->clipped)
        G.XShapeCombineMask(w->dpy, w->xid, ShapeBounding, 0, 0, 0, ShapeSet);
      /* Static content such as paused video needs a draw when the shape expands. */
      if (reveals_content)
        G.gtk_widget_queue_draw(w->web);
      w->clipped = clipped;
      w->clip_bounds = bounds;
    }
    G.XFlush(w->dpy);
  }
}

static value lui_gtk_frame(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(t);
  /* No cheap query of the reparented X window's geometry; callers
     track the rects they set. Report zeros. */
  t = caml_alloc_tuple(4);
  Store_field(t, 0, caml_copy_double(w->wpe ? w->wpe->x : 0.));
  Store_field(t, 1, caml_copy_double(w->wpe ? w->wpe->y : 0.));
  Store_field(t, 2, caml_copy_double(w->wpe ? w->wpe->width : 0.));
  Store_field(t, 3, caml_copy_double(w->wpe ? w->wpe->height : 0.));
  CAMLreturn(t);
}

enum {
  LUI_WPE_VISIBLE = 1 << 0,
  LUI_WPE_FOCUSED = 1 << 1,
  LUI_WPE_IN_WINDOW = 1 << 2,
};

static void lui_gtk_set_visible(LuiWv *w, int v)
{
  if (w->wpe != NULL) {
    if (v == w->visible) return;
    w->visible = v;
    if (v)
      G.wpe_view_backend_add_activity_state(w->wpe->backend,
          LUI_WPE_VISIBLE | LUI_WPE_IN_WINDOW);
    else {
      w->wpe->buttons = 0;
#ifdef LUI_WV_SDL
      lui_wpe_ime_blur(w->wpe);
#endif
      G.wpe_view_backend_remove_activity_state(w->wpe->backend,
          LUI_WPE_VISIBLE | LUI_WPE_IN_WINDOW | LUI_WPE_FOCUSED);
    }
    return;
  }
  w->visible = v;
  if (v) G.gtk_widget_show(w->win);
  else G.gtk_widget_hide(w->win);
}

#ifdef LUI_WV_SDL
static unsigned lui_wpe_modifiers(SDL_Keymod mod)
{
  return ((mod & SDL_KMOD_CTRL) ? 1u : 0u)
       | ((mod & SDL_KMOD_SHIFT) ? 2u : 0u)
       | ((mod & SDL_KMOD_ALT) ? 4u : 0u)
       | ((mod & SDL_KMOD_GUI) ? 8u : 0u);
}

/* The printable SDL key values are Unicode. WPE needs an XKB keysym,
   including for control and special keys. */
static uint32_t lui_wpe_keysym(SDL_Keycode key)
{
  switch (key) {
  case SDLK_BACKSPACE: return 0xff08u;
  case SDLK_LEFT_TAB:
  case SDLK_TAB: return 0xff09u;
  case SDLK_RETURN: return 0xff0du;
  case SDLK_ESCAPE: return 0xff1bu;
  case SDLK_DELETE: return 0xffffu;
  case SDLK_HOME: return 0xff50u;
  case SDLK_LEFT: return 0xff51u;
  case SDLK_UP: return 0xff52u;
  case SDLK_RIGHT: return 0xff53u;
  case SDLK_DOWN: return 0xff54u;
  case SDLK_PAGEUP: return 0xff55u;
  case SDLK_PAGEDOWN: return 0xff56u;
  case SDLK_END: return 0xff57u;
  case SDLK_INSERT: return 0xff63u;
  case SDLK_KP_ENTER: return 0xff8du;
  case SDLK_KP_MULTIPLY: return 0xffaau;
  case SDLK_KP_PLUS: return 0xffabu;
  case SDLK_KP_MINUS: return 0xffadu;
  case SDLK_KP_PERIOD: return 0xffaeu;
  case SDLK_KP_DIVIDE: return 0xffafu;
  case SDLK_KP_EQUALS: return 0xffbdu;
  case SDLK_LSHIFT: return 0xffe1u;
  case SDLK_RSHIFT: return 0xffe2u;
  case SDLK_LCTRL: return 0xffe3u;
  case SDLK_RCTRL: return 0xffe4u;
  case SDLK_CAPSLOCK: return 0xffe5u;
  case SDLK_LALT: return 0xffe9u;
  case SDLK_RALT: return 0xffeau;
  case SDLK_LGUI: return 0xffebu;
  case SDLK_RGUI: return 0xffecu;
  default:
    if (key >= SDLK_F1 && key <= SDLK_F12) return 0xffbeu + key - SDLK_F1;
    /* SDL orders keypad 1 through 9 before keypad 0. */
    if (key >= SDLK_KP_1 && key <= SDLK_KP_0)
      return 0xffb0u + (1 + key - SDLK_KP_1) % 10;
    return key >= 32u && key <= 0x10ffffu ? G.wpe_unicode_to_key_code(key) : 0;
  }
}

static bool lui_wpe_text_key(SDL_Keycode key, SDL_Keymod mod)
{
  if ((mod & (SDL_KMOD_CTRL | SDL_KMOD_ALT | SDL_KMOD_GUI))
      && !(mod & SDL_KMOD_MODE))
    return false;
  if ((key >= 32u && key < 127u) || (key >= 160u && key <= 0x10ffffu))
    return true;
  if (key >= SDLK_KP_1 && key <= SDLK_KP_0)
    return (mod & SDL_KMOD_NUM) != 0;
  return key == SDLK_KP_PLUS || key == SDLK_KP_MINUS ||
         key == SDLK_KP_MULTIPLY || key == SDLK_KP_DIVIDE ||
         key == SDLK_KP_EQUALS ||
         (key == SDLK_KP_PERIOD && (mod & SDL_KMOD_NUM));
}
#endif

static value lui_gtk_capture(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  if (w->wpe != NULL) {
    struct LuiWpe *view = w->wpe;
    lui_snap_t snap = {0};
    if (view->pixels == NULL) CAMLreturn(caml_copy_string(""));
    /* Cairo ARGB32 also uses native-endian premultiplied ARGB. */
    void *surface = G.cairo_image_surface_create_for_data(
        (unsigned char *)view->pixels, 0, view->pixel_width,
        view->pixel_height, view->pixel_width * 4);
    int status = G.cairo_surface_write_to_png_stream(surface, lui_png_write, &snap);
    G.cairo_surface_destroy(surface);
    s = status == 0 ? caml_alloc_initialized_string(snap.len, snap.buf)
                    : caml_copy_string("");
    free(snap.buf);
    CAMLreturn(s);
  }
  /* Heap-allocated: the async snapshot reply may arrive after the
     bounded wait returns, so the state must outlive this call. */
  lui_snap_t *snap = (lui_snap_t *)calloc(1, sizeof *snap);
  char *buf;
  size_t len;
  long deadline;
  if (snap == NULL) CAMLreturn(caml_copy_string(""));
  /* WEBKIT_SNAPSHOT_REGION_VISIBLE_DOCUMENT = 0, OPTIONS_NONE = 0 */
  G.webkit_web_view_get_snapshot(w->web, 0, 0, NULL,
                                 lui_gtk_on_snapshot, snap);
  deadline = G.g_get_monotonic_time() + 5000000L;
  while (!snap->done && G.g_get_monotonic_time() < deadline) {
    G.g_main_context_iteration(NULL, 1);
  }
  if (!snap->done) {
    /* The reply may still arrive: leak the state so the callback
       writes into live memory. */
    s = caml_copy_string("");
  } else {
    buf = snap->buf;
    len = snap->len;
    free(snap);
    if (buf == NULL) s = caml_copy_string("");
    else {
      s = caml_alloc_initialized_string((mlsize_t)len, buf);
      free(buf);
    }
  }
  CAMLreturn(s);
}

/* ===================================================================== */
#elif defined(_WIN32)
/* ========= Windows: WebView2 via LoadLibrary + minimal COM =========== */

#include <windows.h>
#include <objbase.h>

typedef long lui_hresult;
typedef unsigned long lui_ulong;
typedef void *lui_com;

#define LUI_STDCALL __stdcall

/* COM: an interface pointer points at a vtbl pointer. */
typedef struct { void **vt; } lui_obj_t;

#define LUI_CALL0(o, i, r) \
  (((r(LUI_STDCALL *)(void *))((lui_obj_t *)(o))->vt[i])(o))
#define LUI_CALL1(o, i, r, t1, a) \
  (((r(LUI_STDCALL *)(void *, t1))((lui_obj_t *)(o))->vt[i])(o, a))
#define LUI_CALL2(o, i, r, t1, a, t2, b) \
  (((r(LUI_STDCALL *)(void *, t1, t2))((lui_obj_t *)(o))->vt[i]) \
   (o, a, b))
#define LUI_CALL3(o, i, r, t1, a, t2, b, t3, c) \
  (((r(LUI_STDCALL *)(void *, t1, t2, t3))((lui_obj_t *)(o))->vt[i]) \
   (o, a, b, c))

/* vtbl indices (ICoreWebView2* family, SDK-stable). */
#define LUI_ENV_CREATE_CONTROLLER 3
#define LUI_CTL_GET_VISIBLE 3
#define LUI_CTL_PUT_VISIBLE 4
#define LUI_CTL_GET_BOUNDS 5
#define LUI_CTL_PUT_BOUNDS 6
#define LUI_CTL_GET_ZOOM 7
#define LUI_CTL_PUT_ZOOM 8
#define LUI_CTL_MOVE_FOCUS 12
#define LUI_CTL_ADD_GOT_FOCUS 15
#define LUI_CTL_ADD_LOST_FOCUS 17
#define LUI_CTL_ADD_ACCELERATOR 19
#define LUI_CTL_CLOSE 24
#define LUI_CTL_GET_WEBVIEW2 25
#define LUI_WV_GET_SETTINGS 3
#define LUI_WV_GET_SOURCE 4
#define LUI_WV_NAVIGATE 5
#define LUI_WV_NAVIGATE_TO_STRING 6
#define LUI_WV_ADD_NAV_STARTING 7
#define LUI_WV_ADD_NAV_COMPLETED 15
#define LUI_WV_EXECUTE_SCRIPT 29
#define LUI_WV_CAPTURE_PREVIEW 30
#define LUI_WV_RELOAD 31
#define LUI_WV_ADD_WEB_MESSAGE 34
#define LUI_WV_CALL_DEVTOOLS_METHOD 36
#define LUI_WV_GET_CAN_GO_BACK 38
#define LUI_WV_GET_CAN_GO_FORWARD 39
#define LUI_WV_GO_BACK 40
#define LUI_WV_GO_FORWARD 41
#define LUI_WV_STOP 43
#define LUI_SET2_PUT_USER_AGENT 22 /* ICoreWebView2Settings2 */
#define LUI_ARGS_GET_URI 3         /* NavigationStartingEventArgs */
#define LUI_ARGS_GET_IS_SUCCESS 3  /* NavigationCompletedEventArgs */
#define LUI_ARGS_TRY_STRING 5      /* WebMessageReceivedEventArgs */
#define LUI_ACCEL_GET_KIND 3       /* AcceleratorKeyPressedEventArgs */
#define LUI_ACCEL_GET_VIRTUAL_KEY 4
#define LUI_ACCEL_GET_LPARAM 5
#define LUI_ACCEL_PUT_HANDLED 8
#define LUI_ACCEL_KEY_DOWN 0
#define LUI_STREAM_RELEASE 2       /* IStream::Release */

/* ICoreWebView2Settings2 iid, for QueryInterface. */
static const unsigned char lui_iid_settings2[16] = {
  0x68, 0x0f, 0x9a, 0xee, 0x6c, 0xf4, 0x32, 0x4e,
  0xac, 0x23, 0xef, 0x8c, 0xac, 0x22, 0x4d, 0x2a };

/* ---- the handlers we implement (IUnknown + Invoke) ---------------- */

typedef struct {
  void *vt[4];
  GUID iid;
} lui_h_class;

typedef struct {
  void *const *vt;
  const GUID *iid;
  LONG refs;
  LuiWv *w;         /* valid until core->dead is set */
  LuiWvCore *core;  /* always valid; event callbacks use this */
  int tok;
  int capture_state;  /* 0 pending, 1 success, -1 failure */
} lui_h_t;

static const GUID lui_iid_unknown =
  { 0, 0, 0, { 0xc0, 0, 0, 0, 0, 0, 0, 0x46 } };

static lui_ulong LUI_STDCALL lui_h_addref(void *self)
{
  lui_h_t *h = self;
  return InterlockedIncrement(&h->refs);
}

static lui_hresult LUI_STDCALL lui_h_qi(void *self, const GUID *iid,
                                       void **out)
{
  const lui_h_t *h = self;
  if (out == NULL) return E_POINTER;
  *out = NULL;
  if (!IsEqualGUID(iid, h->iid) && !IsEqualGUID(iid, &lui_iid_unknown))
    return E_NOINTERFACE;
  *out = self;
  lui_h_addref(self);
  return S_OK;
}

static lui_ulong LUI_STDCALL lui_h_release(void *self)
{
  lui_h_t *h = self;
  LONG refs = InterlockedDecrement(&h->refs);
  if (refs == 0) free(h);
  return refs;
}

static lui_h_t *lui_h_new(const lui_h_class *cls, LuiWv *w, int tok)
{
  lui_h_t *h = (lui_h_t *)malloc(sizeof *h);
  if (h == NULL) return NULL;
  h->vt = cls->vt;
  h->iid = &cls->iid;
  h->refs = 1;
  h->w = w;
  h->core = w->core;
  h->tok = tok;
  h->capture_state = 0;
  return h;
}

static const lui_h_class lui_h_env, lui_h_ctl, lui_h_nav_start,
  lui_h_nav_done, lui_h_msg, lui_h_script, lui_h_capture, lui_h_focus,
  lui_h_network_enabled, lui_h_cache_disabled;

static wchar_t *lui_u16(const char *utf8)
{
  int n;
  wchar_t *s;
  if (utf8 == NULL) utf8 = "";
  n = MultiByteToWideChar(65001 /*CP_UTF8*/, 0, utf8, -1, NULL, 0);
  if (n <= 0) return NULL;
  s = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
  if (s == NULL) return NULL;
  MultiByteToWideChar(65001, 0, utf8, -1, s, n);
  return s;
}

static char *lui_u8(const wchar_t *u16)
{
  int n;
  char *s;
  if (u16 == NULL) return lui_wv_dup("");
  n = WideCharToMultiByte(65001, 0, u16, -1, NULL, 0, NULL, NULL);
  if (n <= 0) return lui_wv_dup("");
  s = (char *)malloc((size_t)n);
  if (s == NULL) return lui_wv_dup("");
  WideCharToMultiByte(65001, 0, u16, -1, s, n, NULL, NULL);
  return s;
}

static void lui_win_pump_once(void);

static void lui_win_pump_until(volatile int *flag)
{
  int ticks = 10000;
  while (!*flag && ticks-- > 0) lui_win_pump_once();
}

static void lui_win_pump(void)
{
  MSG m;
  while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
    TranslateMessage(&m);
    DispatchMessageW(&m);
  }
}

static lui_hresult lui_win_register(LuiWv *w, lui_com source, int method,
                                    const lui_h_class *cls)
{
  lui_h_t *h = lui_h_new(cls, w, method);
  if (h == NULL) return E_OUTOFMEMORY;
  int64_t token;
  lui_hresult hr = LUI_CALL2(source, method, lui_hresult,
                             void *, h, int64_t *, &token);
  lui_h_release(h);
  return hr;
}

static lui_hresult LUI_STDCALL lui_on_ctl(void *self, lui_hresult hr,
                                        lui_com ctl)
{
  lui_h_t *h = (lui_h_t *)self;
  LuiWv *w = h->w;
  LuiWvCore *core = h->core;
  if (FAILED(hr) || ctl == NULL) { core->failed = 1; return S_OK; }
  LUI_CALL0(ctl, 1, lui_ulong);
  w->ctl = ctl;
  hr = LUI_CALL1(ctl, LUI_CTL_GET_WEBVIEW2, lui_hresult, void **, &w->wv);
  if (SUCCEEDED(hr) && w->wv != NULL)
    hr = lui_win_register(w, w->wv, LUI_WV_ADD_NAV_STARTING, &lui_h_nav_start);
  else hr = E_FAIL;
  if (SUCCEEDED(hr))
    hr = lui_win_register(w, w->wv, LUI_WV_ADD_NAV_COMPLETED, &lui_h_nav_done);
  if (SUCCEEDED(hr))
    hr = lui_win_register(w, w->wv, LUI_WV_ADD_WEB_MESSAGE, &lui_h_msg);
  if (SUCCEEDED(hr))
    hr = lui_win_register(w, ctl, LUI_CTL_ADD_GOT_FOCUS, &lui_h_focus);
  if (SUCCEEDED(hr))
    hr = lui_win_register(w, ctl, LUI_CTL_ADD_LOST_FOCUS, &lui_h_focus);
  core->failed = FAILED(hr);
  core->ready = SUCCEEDED(hr);
  return S_OK;
}

static lui_hresult LUI_STDCALL lui_on_env(void *self, lui_hresult hr,
                                        lui_com env)
{
  lui_h_t *h = (lui_h_t *)self;
  LuiWv *w = h->w;
  LuiWvCore *core = h->core;
  lui_h_t *ctl_h;
  if (FAILED(hr) || env == NULL) { core->failed = 1; return S_OK; }
  ctl_h = lui_h_new(&lui_h_ctl, w, 0);
  if (ctl_h == NULL) { core->failed = 1; return S_OK; }
  hr = LUI_CALL2(env, LUI_ENV_CREATE_CONTROLLER, lui_hresult,
                 void *, w->hwnd, void *, ctl_h);
  lui_h_release(ctl_h);
  if (FAILED(hr)) core->failed = 1;
  return S_OK;
}

static lui_hresult LUI_STDCALL lui_on_nav_start(void *self, lui_com wv_,
                                              lui_com args)
{
  lui_h_t *h = (lui_h_t *)self;
  wchar_t *uri = NULL;
  char *u;
  (void)wv_;
  h->core->loading = 1;
  LUI_CALL1(args, LUI_ARGS_GET_URI, lui_hresult, wchar_t **, &uri);
  u = lui_u8(uri);
  lui_wv_push(h->core, 0, u, "");
  free(u);
  if (uri != NULL) CoTaskMemFree(uri);
  return 0;
}

static lui_hresult LUI_STDCALL lui_on_nav_done(void *self, lui_com wv_,
                                             lui_com args)
{
  lui_h_t *h = (lui_h_t *)self;
  int ok = 0;
  (void)wv_;
  h->core->loading = 0;
  LUI_CALL1(args, LUI_ARGS_GET_IS_SUCCESS, lui_hresult, int *, &ok);
  lui_wv_push(h->core, ok ? 2 : 3, "", ok ? "" : "navigation failed");
  return 0;
}

static lui_hresult LUI_STDCALL lui_on_msg(void *self, lui_com wv_,
                                        lui_com args)
{
  lui_h_t *h = (lui_h_t *)self;
  wchar_t *txt = NULL;
  char *u;
  (void)wv_;
  LUI_CALL1(args, LUI_ARGS_TRY_STRING, lui_hresult, wchar_t **, &txt);
  u = lui_u8(txt);
  /* call_async replies arrive as "tok\njson" through this channel;
     anything else is a script message. */
  {
    char *nl = strchr(u, '\n');
    if (nl != NULL && nl > u &&
        strspn(u, "0123456789") == (size_t)(nl - u)) {
      *nl = '\0';
      lui_wv_push(h->core, 4, u, nl + 1);
    } else {
      lui_wv_push(h->core, 5, u, "");
    }
  }
  free(u);
  if (txt != NULL) CoTaskMemFree(txt);
  return 0;
}

static lui_hresult LUI_STDCALL lui_on_script_done(void *self,
                                                lui_hresult hr,
                                                const wchar_t *json)
{
  lui_h_t *h = (lui_h_t *)self;
  if (h->tok > 0) {
    char tok[24];
    char *u = lui_u8(json);
    snprintf(tok, sizeof tok, "%d", h->tok);
    if (hr != 0) lui_wv_push(h->core, 4, tok, "Error: script failed");
    else lui_wv_push(h->core, 4, tok, u);
    free(u);
  }
  return 0;
}

static lui_hresult LUI_STDCALL lui_on_capture_done(void *self,
                                                 lui_hresult hr)
{
  lui_h_t *h = (lui_h_t *)self;
  h->capture_state = SUCCEEDED(hr) ? 1 : -1;
  return 0;
}

static void lui_win_report_cache_result(lui_h_t *h, int ok)
{
  char tok[24];
  snprintf(tok, sizeof tok, "%d", h->tok);
  /* Page messages can produce tag 4. Only this native callback uses tag 6. */
  lui_wv_push(h->core, 6, tok, ok ? "true" : "false");
}

static lui_hresult lui_win_network_command(lui_h_t *h,
                                            const wchar_t *method,
                                            const wchar_t *params)
{
  return LUI_CALL3(h->w->wv, LUI_WV_CALL_DEVTOOLS_METHOD, lui_hresult,
                   const wchar_t *, method, const wchar_t *, params,
                   void *, h);
}

static lui_hresult LUI_STDCALL lui_on_cache_disabled(void *self,
                                                   lui_hresult hr,
                                                   const wchar_t *json)
{
  (void)json;
  lui_win_report_cache_result(self, SUCCEEDED(hr));
  return S_OK;
}

static lui_hresult LUI_STDCALL lui_on_network_enabled(void *self,
                                                    lui_hresult hr,
                                                    const wchar_t *json)
{
  lui_h_t *h = self;
  (void)json;
  if (h->core->dead) return S_OK;
  if (SUCCEEDED(hr)) {
    lui_h_t *next = lui_h_new(&lui_h_cache_disabled, h->w, h->tok);
    if (next == NULL) hr = E_OUTOFMEMORY;
    else {
      hr = lui_win_network_command(next, L"Network.setCacheDisabled",
                                  L"{\"cacheDisabled\":true}");
      lui_h_release(next);
    }
  }
  if (FAILED(hr)) lui_win_report_cache_result(h, 0);
  return S_OK;
}

static const char *lui_win_zoom_character(WCHAR c)
{
  switch (c) {
    case L'+': case L'=': return "in";
    case L'-': return "out";
    case L'0': return "reset";
    default: return NULL;
  }
}

static const char *lui_win_zoom_shortcut(UINT key, UINT scancode)
{
  switch (key) {
    case VK_ADD: return "in";
    case VK_SUBTRACT: return "out";
    case VK_NUMPAD0: return "reset";
    case VK_INSERT: return NULL; /* Preserve Ctrl+Insert Copy, including keypad Insert. */
  }
  GUITHREADINFO info = { .cbSize = sizeof info };
  DWORD thread = GetGUIThreadInfo(0, &info) && info.hwndFocus != NULL
    ? GetWindowThreadProcessId(info.hwndFocus, NULL) : 0;
  HKL layout = GetKeyboardLayout(thread);
  BYTE keys[256] = {0};
  WCHAR text[4];
  if (GetKeyState(VK_SHIFT) < 0) keys[VK_SHIFT] = 0x80;
  keys[VK_CAPITAL] = GetKeyState(VK_CAPITAL) & 1;
  /* Translate the printable key without Ctrl and without altering the
     keyboard's dead-key state (ToUnicodeEx flag bit 2, Windows 10+). */
  if (ToUnicodeEx(key, scancode, keys, text, 4, 4, layout) == 1)
    return lui_win_zoom_character(text[0]);
  return NULL;
}

/* A pointer press can focus the controller without a MoveFocus call.
   Track ownership per controller because several views share one HWND. */
static lui_hresult LUI_STDCALL lui_on_focus(void *self, lui_com ctl, lui_com args)
{
  (void)ctl;
  (void)args;
  lui_h_t *h = self;
  if (!h->core->dead) h->w->has_focus = h->tok == LUI_CTL_ADD_GOT_FOCUS;
  return S_OK;
}

static lui_hresult LUI_STDCALL lui_on_accelerator(void *self, lui_com ctl,
                                                 lui_com args)
{
  (void)ctl;
  lui_h_t *h = self;
  if (h->core->dead || !h->w->zoom_shortcuts_enabled) return S_OK;
  int kind, lparam;
  UINT key;
  if (FAILED(LUI_CALL1(args, LUI_ACCEL_GET_KIND, lui_hresult, int *, &kind))
      || kind != LUI_ACCEL_KEY_DOWN
      || GetKeyState(VK_CONTROL) >= 0 || GetKeyState(VK_MENU) < 0
      || GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0
      || FAILED(LUI_CALL1(args, LUI_ACCEL_GET_VIRTUAL_KEY, lui_hresult, UINT *, &key))
      || FAILED(LUI_CALL1(args, LUI_ACCEL_GET_LPARAM, lui_hresult, int *, &lparam)))
    return S_OK;
  const char *shortcut = lui_win_zoom_shortcut(key, ((UINT)lparam >> 16) & 0xff);
  if (shortcut != NULL
      && SUCCEEDED(LUI_CALL1(args, LUI_ACCEL_PUT_HANDLED, lui_hresult, BOOL, TRUE))
      && !((UINT)lparam & (1u << 30))) {
    /* The browser blocks in this callback. Deliver the command on drain. */
    lui_wv_push(h->core, 7, shortcut, "");
  }
  return S_OK;
}

/* WebView2 callback interface IDs, as declared by WebView2.h. */
#define LUI_HANDLER(name, invoke, d1, d2, d3, a, b, c, d, e, f, g, h) \
  static const lui_h_class name = { \
    { (void *)lui_h_qi, (void *)lui_h_addref, (void *)lui_h_release, \
      (void *)invoke }, { d1, d2, d3, { a, b, c, d, e, f, g, h } } \
  }
LUI_HANDLER(lui_h_env, lui_on_env, 0x4e8a3389, 0xc9d8, 0x4bd2,
            0xb6, 0xb5, 0x12, 0x4f, 0xee, 0x6c, 0xc1, 0x4d);
LUI_HANDLER(lui_h_ctl, lui_on_ctl, 0x6c4819f3, 0xc9b7, 0x4260,
            0x81, 0x27, 0xc9, 0xf5, 0xbd, 0xe7, 0xf6, 0x8c);
LUI_HANDLER(lui_h_nav_start, lui_on_nav_start, 0x9adbe429, 0xf36d, 0x432b,
            0x9d, 0xdc, 0xf8, 0x88, 0x1f, 0xbd, 0x76, 0xe3);
LUI_HANDLER(lui_h_nav_done, lui_on_nav_done, 0xd33a35bf, 0x1c49, 0x4f98,
            0x93, 0xab, 0x00, 0x6e, 0x05, 0x33, 0xfe, 0x1c);
LUI_HANDLER(lui_h_msg, lui_on_msg, 0x57213f19, 0x00e6, 0x49fa,
            0x8e, 0x07, 0x89, 0x8e, 0xa0, 0x1e, 0xcb, 0xd2);
LUI_HANDLER(lui_h_script, lui_on_script_done, 0x49511172, 0xcc67, 0x4bca,
            0x99, 0x23, 0x13, 0x71, 0x12, 0xf4, 0xc4, 0xcc);
LUI_HANDLER(lui_h_capture, lui_on_capture_done, 0x697e05e9, 0x3d8f, 0x45fa,
            0x96, 0xf4, 0x8f, 0xfe, 0x1e, 0xde, 0xda, 0xf5);
LUI_HANDLER(lui_h_network_enabled, lui_on_network_enabled, 0x5c4889f0, 0x5ef6,
            0x4c5a, 0x95, 0x2c, 0xd8, 0xf1, 0xb9, 0x2d, 0x05, 0x74);
LUI_HANDLER(lui_h_cache_disabled, lui_on_cache_disabled, 0x5c4889f0, 0x5ef6,
            0x4c5a, 0x95, 0x2c, 0xd8, 0xf1, 0xb9, 0x2d, 0x05, 0x74);
LUI_HANDLER(lui_h_focus, lui_on_focus, 0x05ea24bd, 0x6452, 0x4926,
            0x90, 0x14, 0x4b, 0x82, 0xb4, 0x98, 0x13, 0x5d);
LUI_HANDLER(lui_h_accelerator, lui_on_accelerator, 0xb29c7e28, 0xfa79,
            0x41a8, 0x8e, 0x44, 0x65, 0x81, 0x1c, 0x76, 0xdc, 0xb2);
#undef LUI_HANDLER

typedef long (LUI_STDCALL *lui_wv2_create_fn)(void *, void *, void *,
                                             void *);

static void *lui_wv2_loader(void)
{
  static void *proc;
  static int tried;
  void *lib;
  if (tried) return proc;
  tried = 1;
  lib = LoadLibraryW(L"WebView2Loader.dll");
  if (lib != NULL)
    proc = (void *)GetProcAddress(lib,
                          "CreateCoreWebView2EnvironmentWithOptions");
  return proc;
}

static void lui_win_destroy(LuiWv *w);

static void lui_win_create(LuiWv *w, value vhost,
                           double x, double y, double ww, double hh)
{
  lui_wv2_create_fn create_env;
  lui_h_t *eh;
  create_env = (lui_wv2_create_fn)lui_wv2_loader();
  if (create_env == NULL)
    lui_wv_die("WebView2Loader.dll not found (WebView2 runtime)");
  w->hwnd = (void *)(intnat)Nativeint_val(vhost);
  eh = lui_h_new(&lui_h_env, w, 0);
  if (eh == NULL) caml_raise_out_of_memory();
  lui_hresult hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
  if (SUCCEEDED(hr)) {
    w->com_initialized = 1;
    hr = create_env(NULL, NULL, NULL, eh);
  }
  lui_h_release(eh);
  if (FAILED(hr)) w->core->failed = 1;
  while (!w->core->ready && !w->core->failed)
    lui_win_pump_once();
  if (w->core->failed) {
    w->core->dead = 1;
    lui_win_destroy(w);
    lui_wv_free_queue(w->core);
    free(w);
    lui_wv_die("WebView2 controller creation failed");
  }
  {
    RECT r;
    r.left = (long)x; r.top = (long)y;
    r.right = (long)(x + ww); r.bottom = (long)(y + hh);
    LUI_CALL1(w->ctl, LUI_CTL_PUT_BOUNDS, lui_hresult, RECT, r);
    LUI_CALL1(w->ctl, LUI_CTL_PUT_VISIBLE, lui_hresult, int, 1);
  }
}

static void lui_win_destroy(LuiWv *w)
{
  if (w->ctl != NULL) {
    LUI_CALL0(w->ctl, LUI_CTL_CLOSE, lui_hresult);
    LUI_CALL0(w->ctl, 2, lui_ulong);
  }
  if (w->wv != NULL) LUI_CALL0(w->wv, 2, lui_ulong);
  if (w->com_initialized) CoUninitialize();
}

static void lui_win_load_url(LuiWv *w, const char *u)
{
  wchar_t *s = lui_u16(u);
  if (s == NULL) return;
  w->core->loading = 1;
  LUI_CALL1(w->wv, LUI_WV_NAVIGATE, lui_hresult, wchar_t *, s);
  free(s);
}

static void lui_win_load_html(LuiWv *w, const char *h, const char *b)
{
  wchar_t *s = lui_u16(h);
  (void)b;
  if (s == NULL) return;
  w->core->loading = 1;
  LUI_CALL1(w->wv, LUI_WV_NAVIGATE_TO_STRING, lui_hresult, wchar_t *, s);
  free(s);
}

static void lui_win_load_file(LuiWv *w, const char *p)
{
  char url[4096];
  snprintf(url, sizeof url, "file:///%s", p);
  lui_win_load_url(w, url);
}

static void lui_win_nav(LuiWv *w, int d)
{
  switch (d) {
  case 0: LUI_CALL0(w->wv, LUI_WV_GO_BACK, lui_hresult); break;
  case 1: LUI_CALL0(w->wv, LUI_WV_GO_FORWARD, lui_hresult); break;
  case 2: LUI_CALL0(w->wv, LUI_WV_RELOAD, lui_hresult); break;
  case 3: LUI_CALL0(w->wv, LUI_WV_STOP, lui_hresult); break;
  default: break;
  }
}

static int lui_win_can_nav(LuiWv *w)
{
  int back = 0, fwd = 0;
  LUI_CALL1(w->wv, LUI_WV_GET_CAN_GO_BACK, lui_hresult, int *, &back);
  LUI_CALL1(w->wv, LUI_WV_GET_CAN_GO_FORWARD, lui_hresult, int *, &fwd);
  return (back ? 1 : 0) | (fwd ? 2 : 0);
}

static value lui_win_url(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  wchar_t *src = NULL;
  char *u;
  LUI_CALL1(w->wv, LUI_WV_GET_SOURCE, lui_hresult, wchar_t **, &src);
  u = lui_u8(src);
  s = caml_copy_string(u);
  free(u);
  if (src != NULL) CoTaskMemFree(src);
  CAMLreturn(s);
}

static int lui_win_is_loading(LuiWv *w) { return w->core->loading; }

static void lui_win_eval(LuiWv *w, const char *js)
{
  lui_h_t *h;
  wchar_t *s = lui_u16(js);
  if (s == NULL) return;
  h = lui_h_new(&lui_h_script, w, 0);
  if (h == NULL) { free(s); return; }
  LUI_CALL2(w->wv, LUI_WV_EXECUTE_SCRIPT, lui_hresult,
            wchar_t *, s, void *, h);
  lui_h_release(h);
  free(s);
}

static void lui_win_call_async(LuiWv *w, int tok, const char *js)
{
  /* ExecuteScript does not await promises; deliver through the
     web-message channel as "tok\njson" — decoded like other tag-4
     results. */
  const char *tmpl =
    "(async()=>{try{var v=await(async()=>{\n%s\n})();"
    "chrome.webview.postMessage('%d\\n'+(JSON.stringify(v) ?? 'null'))}"
    "catch(e){chrome.webview.postMessage("
    "'%d\\n'+JSON.stringify('Error: '+e))}})()";
  char *body = (char *)malloc(strlen(tmpl) + strlen(js) + 64);
  wchar_t *s;
  lui_h_t *h;
  if (body == NULL) caml_raise_out_of_memory();
  sprintf(body, tmpl, js, tok, tok);
  s = lui_u16(body);
  free(body);
  if (s == NULL) return;
  h = lui_h_new(&lui_h_script, w, 0);
  if (h == NULL) { free(s); return; }
  LUI_CALL2(w->wv, LUI_WV_EXECUTE_SCRIPT, lui_hresult,
            wchar_t *, s, void *, h);
  lui_h_release(h);
  free(s);
}

static void lui_win_set_zoom(LuiWv *w, double z)
{
  LUI_CALL1(w->ctl, LUI_CTL_PUT_ZOOM, lui_hresult, double, z);
}

static double lui_win_zoom(LuiWv *w)
{
  double z = 1.0;
  LUI_CALL1(w->ctl, LUI_CTL_GET_ZOOM, lui_hresult, double *, &z);
  return z;
}

static void lui_win_set_ua(LuiWv *w, const char *ua)
{
  void *settings = NULL;
  void *s2 = NULL;
  wchar_t *s;
  LUI_CALL1(w->wv, LUI_WV_GET_SETTINGS, lui_hresult,
            void **, &settings);
  if (settings == NULL) return;
  LUI_CALL2(settings, 0 /*QueryInterface*/, lui_hresult,
            const void *, lui_iid_settings2, void **, &s2);
  if (s2 == NULL) return;
  s = lui_u16(ua);
  if (s == NULL) return;
  LUI_CALL1(s2, LUI_SET2_PUT_USER_AGENT, lui_hresult, wchar_t *, s);
  free(s);
}

static value lui_win_ua(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  (void)w;
  s = caml_copy_string("");
  CAMLreturn(s);
}

static void lui_win_set_transparent(LuiWv *w, int on)
{
  /* ICoreWebView2Controller2 put_DefaultBackgroundColor (index 27)
     needs another QI — left for a later change. */
  (void)w; (void)on;
}

static void lui_win_set_frame(LuiWv *w, double x, double y,
                              double ww, double hh)
{
  RECT r;
  r.left = (long)x; r.top = (long)y;
  r.right = (long)(x + ww); r.bottom = (long)(y + hh);
  LUI_CALL1(w->ctl, LUI_CTL_PUT_BOUNDS, lui_hresult, RECT, r);
}

static value lui_win_frame(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(t);
  RECT r;
  memset(&r, 0, sizeof r);
  LUI_CALL1(w->ctl, LUI_CTL_GET_BOUNDS, lui_hresult, RECT *, &r);
  t = caml_alloc_tuple(4);
  Store_field(t, 0, caml_copy_double((double)r.left));
  Store_field(t, 1, caml_copy_double((double)r.top));
  Store_field(t, 2, caml_copy_double((double)(r.right - r.left)));
  Store_field(t, 3, caml_copy_double((double)(r.bottom - r.top)));
  CAMLreturn(t);
}

static void lui_win_set_visible(LuiWv *w, int v)
{
  LUI_CALL1(w->ctl, LUI_CTL_PUT_VISIBLE, lui_hresult, int, v);
}

static value lui_win_capture(LuiWv *w)
{
  CAMLparam0();
  CAMLlocal1(s);
  IStream *stm = NULL;
  HGLOBAL hg = NULL;
  void *buf;
  unsigned long n;
  lui_h_t *h;
  int captured = 0;
  s = caml_copy_string("");
  if (CreateStreamOnHGlobal(NULL, TRUE, &stm) != S_OK || stm == NULL)
    CAMLreturn(s);
  h = lui_h_new(&lui_h_capture, w, 0);
  if (h != NULL) {
    /* CapturePreview(format 0 = PNG, IStream*, handler) */
    lui_hresult hr = LUI_CALL3(w->wv, LUI_WV_CAPTURE_PREVIEW, lui_hresult,
                               int, 0, IStream *, stm, void *, h);
    if (SUCCEEDED(hr)) {
      lui_win_pump_until(&h->capture_state);
      captured = h->capture_state == 1;
    }
    lui_h_release(h);
  }
  if (captured &&
      GetHGlobalFromStream(stm, &hg) == 0 && hg != NULL &&
      (buf = GlobalLock(hg)) != NULL && (n = GlobalSize(hg)) > 0) {
    s = caml_alloc_initialized_string((mlsize_t)n, (const char *)buf);
    GlobalUnlock(hg);
  }
  LUI_CALL0(stm, LUI_STREAM_RELEASE, lui_ulong);
  CAMLreturn(s);
}

static void lui_win_pump_once(void)
{
  MSG m;
  if (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
    TranslateMessage(&m);
    DispatchMessageW(&m);
  } else {
    Sleep(1);
  }
}

#endif /* _WIN32 */

/* ===================================================================== */
/* =============== shared OCaml entry points =========================== */

CAMLprim value lui_wv_backend_name(value unit)
{
  CAMLparam1(unit);
  CAMLlocal1(s);
#if defined(__APPLE__)
  s = caml_copy_string("wkwebview");
#elif defined(__linux__)
  s = caml_copy_string(lui_wv_wayland() ? "wpe-webkit" : "webkit2gtk");
#elif defined(_WIN32)
  s = caml_copy_string("webview2");
#else
  s = caml_copy_string("none");
#endif
  CAMLreturn(s);
}

CAMLprim value lui_wv_host_of_sdl(value vsdl)
{
  CAMLparam1(vsdl);
#ifdef LUI_WV_SDL
  {
    CAMLlocal1(v);
    SDL_Window *win = (SDL_Window *)(intnat)Nativeint_val(vsdl);
    if (!win) lui_wv_die("SDL3 window is NULL");
    SDL_PropertiesID properties = SDL_GetWindowProperties(win);
    if (!properties) lui_wv_die(SDL_GetError());
# if defined(__APPLE__)
    void *native = SDL_GetPointerProperty(properties, SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
    if (!native) lui_wv_die("SDL3 window is not Cocoa");
    v = caml_copy_nativeint((intnat)native);
# elif defined(__linux__)
    if (lui_wv_wayland()) {
      void *surface = SDL_GetPointerProperty(
          properties, SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, NULL);
      if (!surface) lui_wv_die("SDL3 window is not a realized Wayland surface");
      v = caml_copy_nativeint((intnat)surface);
    } else {
      Sint64 native = SDL_GetNumberProperty(properties,
                                            SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
      if (!native) lui_wv_die("SDL3 window is not X11 or Wayland");
      v = caml_copy_nativeint((intnat)native);
    }
# elif defined(_WIN32)
    void *native = SDL_GetPointerProperty(properties, SDL_PROP_WINDOW_WIN32_HWND_POINTER, NULL);
    if (!native) lui_wv_die("SDL3 window is not Win32");
    v = caml_copy_nativeint((intnat)native);
# else
    v = caml_copy_nativeint(0);
# endif
    CAMLreturn(v);
  }
#else
  (void)vsdl;
  lui_wv_die("built without SDL3 headers");
  CAMLreturn(Val_unit);
#endif
}

CAMLprim value lui_wv_host_main(value unit)
{
  CAMLparam1(unit);
#if defined(__APPLE__)
  {
    CAMLlocal1(v);
    NSWindow *win = [NSApp mainWindow];
    if (win == nil && [[NSApp windows] count] > 0)
      win = [[NSApp windows] objectAtIndex:0];
    if (win == nil) lui_wv_die("no NSWindow");
    v = caml_copy_nativeint((intnat)win);
    CAMLreturn(v);
  }
#else
  (void)unit;
  lui_wv_die("host_main_window unsupported on this platform");
  CAMLreturn(Val_unit);
#endif
}

CAMLprim value lui_wv_create(value vhost, value vx, value vy, value vw,
                             value vh, value vfullscreen)
{
  CAMLparam5(vhost, vx, vy, vw, vh);
  CAMLxparam1(vfullscreen);
  CAMLlocal1(v);
#if defined(__linux__)
  if (lui_gtk_init() != 0) lui_wv_die(G.err);
  if (G.wayland != lui_wv_wayland()) lui_wv_die("SDL video backend changed");
#endif
  LuiWv *w = (LuiWv *)calloc(1, sizeof *w);
  if (w == NULL) caml_raise_out_of_memory();
  w->core = (LuiWvCore *)calloc(1, sizeof *w->core);
  if (w->core == NULL) {
    free(w);
    caml_raise_out_of_memory();
  }
  double x = Double_val(vx), y = Double_val(vy);
  double ww = Double_val(vw), hh = Double_val(vh);
#if defined(__APPLE__)
  lui_wv_mac_create(w, vhost, x, y, ww, hh, Bool_val(vfullscreen));
#elif defined(__linux__)
  if (G.wayland) {
    const char *error = lui_wpe_create(w, x, y, ww, hh);
    if (error != NULL) {
      free(w->core);
      free(w);
      lui_wv_die(error);
    }
    lui_gtk_connect(w);
    lui_gtk_set_visible(w, 1);
  } else {
    lui_gtk_create(w, vhost, x, y, ww, hh);
  }
#elif defined(_WIN32)
  lui_win_create(w, vhost, x, y, ww, hh);
#else
  (void)vhost;
  lui_wv_die("no webview backend on this platform");
#endif
  v = caml_copy_nativeint((intnat)w);
  CAMLreturn(v);
}

CAMLprim value lui_wv_create_bc(value *argv, int argc)
{
  (void)argc;
  return lui_wv_create(argv[0], argv[1], argv[2], argv[3], argv[4], argv[5]);
}

CAMLprim value lui_wv_is_composited(value v)
{
  CAMLparam1(v);
#if defined(__linux__)
  CAMLreturn(Val_bool(lui_wv_wv(v)->wpe != NULL));
#else
  CAMLreturn(Val_false);
#endif
}

CAMLprim value lui_wv_take_rgba_frame(value v)
{
  CAMLparam1(v);
#if defined(__linux__)
  CAMLlocal3(result, tuple, bytes);
  LuiWv *view = lui_wv_wv(v);
  struct LuiWpe *w = view->wpe;
  if (w == NULL || !view->visible || !w->dirty) CAMLreturn(Val_int(0));
  if ((uint32_t)w->pixel_width != lui_wpe_dimension(w->width) ||
      (uint32_t)w->pixel_height != lui_wpe_dimension(w->height))
    CAMLreturn(Val_int(0));
  size_t count = (size_t)w->pixel_width * w->pixel_height;
  bytes = caml_alloc_string(count * 4);
  unsigned char *dest = (unsigned char *)Bytes_val(bytes);
  for (size_t i = 0; i < count; i++) {
    uint32_t argb = w->pixels[i];
    dest[4 * i] = argb >> 16;
    dest[4 * i + 1] = argb >> 8;
    dest[4 * i + 2] = argb;
    dest[4 * i + 3] = argb >> 24;
  }
  tuple = caml_alloc_tuple(3);
  Store_field(tuple, 0, Val_int(w->pixel_width));
  Store_field(tuple, 1, Val_int(w->pixel_height));
  Store_field(tuple, 2, bytes);
  result = caml_alloc(1, 0);
  Store_field(result, 0, tuple);
  w->dirty = 0;
  CAMLreturn(result);
#else
  CAMLreturn(Val_int(0));
#endif
}

CAMLprim value lui_wv_set_focus(value v, value focused)
{
  CAMLparam2(v, focused);
#if defined(__linux__)
  LuiWv *view = lui_wv_wv(v);
  if (view->wpe != NULL && view->visible) {
    struct LuiWpe *w = view->wpe;
#ifdef LUI_WV_SDL
    w->focused = Bool_val(focused);
#endif
    if (Bool_val(focused))
      G.wpe_view_backend_add_activity_state(w->backend, LUI_WPE_FOCUSED);
    else {
      w->buttons = 0;
#ifdef LUI_WV_SDL
      lui_wpe_ime_blur(w);
#endif
      G.wpe_view_backend_remove_activity_state(w->backend, LUI_WPE_FOCUSED);
    }
  }
#endif
  CAMLreturn(Val_unit);
}

/* Only explicit transfers should replace the first responder. Ordinary
   window activation and pointer input preserve the page's own selection. */
CAMLprim value lui_wv_move_focus(value v, value page)
{
  CAMLparam2(v, page);
  LuiWv *w = lui_wv_wv(v);
  bool to_page = Bool_val(page);
  bool accepted = false;
#if defined(__APPLE__)
  WKWebView *web = WV_WEB(w);
  NSWindow *window = web.window;
  if (to_page) {
    if (window && !web.isHiddenOrHasHiddenAncestor)
      accepted = [window makeFirstResponder:web];
  } else if ([window.firstResponder isKindOfClass:NSView.class] &&
             [(NSView *)window.firstResponder isDescendantOf:web]) {
    accepted = [window makeFirstResponder:window.contentView];
  }
#elif defined(__linux__)
  if (!w->wpe && w->dpy && w->xid && w->host_xid && w->visible) {
    /* The GTK toplevel is reparented under SDL. Select the widget inside
       GTK as well as the X input window. Unmapping can race this request. */
    unsigned long focus, target = to_page ? w->xid : w->host_xid;
    int revert;
    G.XGetInputFocus(w->dpy, &focus, &revert);
    if (focus == w->xid || (to_page && focus == w->host_xid)) {
      void *display = G.gdk_display_get_default();
      G.gdk_x11_display_error_trap_push(display);
      if (to_page) G.gtk_widget_grab_focus(w->web);
      if (!to_page || G.gtk_widget_is_focus(w->web)) {
        G.XSetInputFocus(w->dpy, target, 2 /* RevertToParent */, 0 /* CurrentTime */);
        G.XGetInputFocus(w->dpy, &focus, &revert);
        accepted = focus == target;
      }
      if (G.gdk_x11_display_error_trap_pop(display)) accepted = false;
    }
  }
#elif defined(_WIN32)
  HWND host = (HWND)w->hwnd;
  if (to_page) {
    int visible = 0;
    if (SUCCEEDED(LUI_CALL1(w->ctl, LUI_CTL_GET_VISIBLE, lui_hresult, int *, &visible)) &&
        visible && IsWindowVisible(host) && GetActiveWindow() == host) {
      accepted = LUI_CALL1(w->ctl, LUI_CTL_MOVE_FOCUS, lui_hresult,
                           int, 0 /* COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC */) == S_OK;
    }
  } else if (w->has_focus && GetActiveWindow() == host) {
    SetFocus(host);
    accepted = GetFocus() == host;
  }
#else
  (void)w;
  (void)to_page;
#endif
  CAMLreturn(Val_bool(accepted));
}

CAMLprim value lui_wv_enable_zoom_shortcuts(value v, value enabled)
{
  CAMLparam2(v, enabled);
#if defined(_WIN32)
  LuiWv *w = lui_wv_wv(v);
  if (Bool_val(enabled) && !w->zoom_shortcuts_registered) {
    lui_h_t *h = lui_h_new(&lui_h_accelerator, w, 0);
    if (h == NULL) caml_raise_out_of_memory();
    int64_t token;
    lui_hresult hr = LUI_CALL2(w->ctl, LUI_CTL_ADD_ACCELERATOR, lui_hresult,
                              void *, h, int64_t *, &token);
    lui_h_release(h);
    if (FAILED(hr)) CAMLreturn(Val_false);
    /* Closing the controller releases its event handlers. */
    w->zoom_shortcuts_registered = 1;
  }
  w->zoom_shortcuts_enabled = Bool_val(enabled);
  CAMLreturn(Val_true);
#else
  CAMLreturn(Val_false);
#endif
}

CAMLprim value lui_wv_text_input_area(value v)
{
  CAMLparam1(v);
  CAMLlocal3(area, result, input);
#if defined(__linux__) && defined(LUI_WV_SDL)
  LuiWv *view = lui_wv_wv(v);
  struct LuiWpe *w = view->wpe;
  if (view->visible && w && w->editable) {
    area = caml_alloc_tuple(4);
    Store_field(area, 0, Val_int((int)w->x + w->caret.x));
    Store_field(area, 1, Val_int((int)w->y + w->caret.y));
    Store_field(area, 2, Val_int(w->caret.w > 0 ? w->caret.w : 1));
    Store_field(area, 3, Val_int(w->caret.h > 0 ? w->caret.h : 1));
    /* WEBKIT_INPUT_PURPOSE_PASSWORD */
    bool secure = WpeIme.webkit_input_method_context_get_input_purpose(w->ime) == 6;
    input = caml_alloc_tuple(2);
    Store_field(input, 0, area);
    Store_field(input, 1, Val_bool(secure));
    result = caml_alloc(1, 0);
    Store_field(result, 0, input);
    CAMLreturn(result);
  }
#endif
  CAMLreturn(Val_none);
}

CAMLprim value lui_wv_dispatch_sdl_event(value v, value raw)
{
  CAMLparam2(v, raw);
#if defined(__linux__) && defined(LUI_WV_SDL)
  LuiWv *view = lui_wv_wv(v);
  struct LuiWpe *w = view->wpe;
  const SDL_Event *e = (const SDL_Event *)(intnat)Nativeint_val(raw);
  if (w == NULL || !view->visible || e == NULL) CAMLreturn(Val_false);
  uint32_t time = (uint32_t)(e->common.timestamp / 1000000u);
  switch (e->type) {
  case SDL_EVENT_MOUSE_MOTION: {
    lui_wpe_pointer_event motion = {
      1, time, (int)(e->motion.x - w->x), (int)(e->motion.y - w->y),
      0, 0, w->buttons | lui_wpe_modifiers(SDL_GetModState()),
    };
    G.wpe_view_backend_dispatch_pointer_event(w->backend, &motion);
    break;
  }
  case SDL_EVENT_MOUSE_BUTTON_DOWN:
  case SDL_EVENT_MOUSE_BUTTON_UP: {
    unsigned button = e->button.button;
    unsigned down = e->type == SDL_EVENT_MOUSE_BUTTON_DOWN;
    if (button < 1 || button > 5) CAMLreturn(Val_false);
    /* Like WebKitGTK, confirm any marked text in the current field before
       delivering a click that may move the selection or focus. */
    if (down && button == SDL_BUTTON_LEFT) lui_wpe_ime_interrupt(w, true);
    /* Legacy WPE WebKit swaps middle and right button numbers. */
    unsigned wpe_button = button == SDL_BUTTON_RIGHT ? 2 :
                          button == SDL_BUTTON_MIDDLE ? 3 : button;
    unsigned mask = 1u << (19 + wpe_button);
    w->buttons = down ? w->buttons | mask : w->buttons & ~mask;
    lui_wpe_pointer_event click = {
      2, time, (int)(e->button.x - w->x), (int)(e->button.y - w->y),
      wpe_button, down, w->buttons | lui_wpe_modifiers(SDL_GetModState()),
    };
    G.wpe_view_backend_dispatch_pointer_event(w->backend, &click);
    break;
  }
  case SDL_EVENT_MOUSE_WHEEL: {
    double direction = e->wheel.direction == SDL_MOUSEWHEEL_FLIPPED ? -1. : 1.;
    /* WPE's smooth 2D delta is in pixels with left/up positive. SDL
       exposes fractional ticks with right/up positive. */
    lui_wpe_axis_event scroll = {
      2 | (1 << 16), time, (int)(e->wheel.mouse_x - w->x),
      (int)(e->wheel.mouse_y - w->y), 0, 0,
      w->buttons | lui_wpe_modifiers(SDL_GetModState()),
      -e->wheel.x * direction * 40., e->wheel.y * direction * 40.,
    };
    G.wpe_view_backend_dispatch_axis_event(w->backend, &scroll);
    break;
  }
  case SDL_EVENT_KEY_DOWN:
  case SDL_EVENT_KEY_UP: {
    const bool down = e->type == SDL_EVENT_KEY_DOWN;
    const SDL_Scancode scancode = e->key.scancode;
    const bool tracked = scancode > SDL_SCANCODE_UNKNOWN &&
                         scancode < SDL_SCANCODE_COUNT;
    SDL_Keycode keycode = SDL_GetKeyFromScancode(e->key.scancode, e->key.mod, false);
    if (keycode == SDLK_UNKNOWN) keycode = e->key.key;
    if (tracked && w->suppressed_keys[scancode]) {
      if (!down) w->suppressed_keys[scancode] = false;
      break;
    }
    SDL_Window *window = w->editable
        ? SDL_GetWindowFromID(e->key.windowID) : NULL;
    /* SDL sends printable text separately and can still report the raw
       Return that confirms an IME candidate. Do not submit the web form
       while marked text is active. Pair suppressed presses and releases. */
    const bool confirming_preedit = w->preedit &&
        (keycode == SDLK_RETURN || keycode == SDLK_KP_ENTER);
    if (down && window && SDL_TextInputActive(window) &&
        (confirming_preedit || lui_wpe_text_key(keycode, e->key.mod))) {
      if (tracked) w->suppressed_keys[scancode] = true;
      break;
    }
    if (down && keycode == SDLK_TAB) lui_wpe_ime_interrupt(w, false);
    uint32_t keysym = lui_wpe_keysym(keycode);
    if (keysym == 0) CAMLreturn(Val_false);
    /* SDL Wayland reports the evdev value in raw. XKB starts at 8. */
    lui_wpe_keyboard_event key = {
      time, keysym, e->key.raw + 8u, down,
      lui_wpe_modifiers(e->key.mod),
    };
    G.wpe_view_backend_dispatch_keyboard_event(w->backend, &key);
    break;
  }
  case SDL_EVENT_TEXT_EDITING:
    if (!lui_wpe_ime_accepts_text(w, e->edit.windowID, e->edit.timestamp))
      CAMLreturn(Val_false);
    w->window_id = e->edit.windowID;
    lui_wpe_ime_edit(w, e->edit.text, e->edit.start);
    break;
  case SDL_EVENT_TEXT_INPUT:
    if (!lui_wpe_ime_accepts_text(w, e->text.windowID, e->text.timestamp))
      CAMLreturn(Val_false);
    w->window_id = e->text.windowID;
    if (e->text.text && *e->text.text) lui_wpe_ime_commit(w, e->text.text);
    else lui_wpe_ime_finish(w);
    break;
  default:
    CAMLreturn(Val_false);
  }
  CAMLreturn(Val_true);
#else
  CAMLreturn(Val_false);
#endif
}

CAMLprim value lui_wv_destroy(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
  /* Mark dead first: any engine callback fired during or after
     teardown drops its events. The core sentinel itself is
     intentionally left allocated (see LuiWvCore) because outstanding
     callbacks cannot be counted. */
  w->core->dead = 1;
#if defined(__APPLE__)
  lui_wv_mac_destroy(w);
#elif defined(__linux__)
  if (G.ok) lui_gtk_destroy(w);
#elif defined(_WIN32)
  lui_win_destroy(w);
#endif
  lui_wv_free_queue(w->core);
#if defined(__linux__)
  /* There are no asynchronous callbacks carrying core after the WPE
     signal handlers have been disconnected. */
  if (G.wayland) free(w->core);
#endif
  free(w);
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_load_url(value v, value u)
{
  CAMLparam2(v, u);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_load_url(w, String_val(u));
#elif defined(__linux__)
  if (G.ok) lui_gtk_load_url(w, String_val(u));
#elif defined(_WIN32)
  lui_win_load_url(w, String_val(u));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_load_html(value v, value h, value b)
{
  CAMLparam3(v, h, b);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_load_html(w, String_val(h), String_val(b));
#elif defined(__linux__)
  if (G.ok) lui_gtk_load_html(w, String_val(h), String_val(b));
#elif defined(_WIN32)
  lui_win_load_html(w, String_val(h), String_val(b));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_load_file(value v, value p)
{
  CAMLparam2(v, p);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_load_file(w, String_val(p));
#elif defined(__linux__)
  if (G.ok) lui_gtk_load_file(w, String_val(p));
#elif defined(_WIN32)
  lui_win_load_file(w, String_val(p));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_nav(value v, value d)
{
  CAMLparam2(v, d);
  LuiWv *w = lui_wv_wv(v);
  int dir = Int_val(d);
#if defined(__APPLE__)
  lui_wv_mac_nav(w, dir);
#elif defined(__linux__)
  if (G.ok) lui_gtk_nav(w, dir);
#elif defined(_WIN32)
  lui_win_nav(w, dir);
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_can_nav(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
  int r = 0;
#if defined(__APPLE__)
  r = lui_wv_mac_can_nav(w);
#elif defined(__linux__)
  if (G.ok) r = lui_gtk_can_nav(w);
#elif defined(_WIN32)
  r = lui_win_can_nav(w);
#endif
  CAMLreturn(Val_int(r));
}

CAMLprim value lui_wv_url(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  CAMLreturn(lui_wv_mac_url(w));
#elif defined(__linux__)
  if (G.ok) CAMLreturn(lui_gtk_url(w));
#elif defined(_WIN32)
  CAMLreturn(lui_win_url(w));
#endif
  CAMLreturn(caml_copy_string(""));
}

CAMLprim value lui_wv_is_loading(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
  int r = 0;
#if defined(__APPLE__)
  r = lui_wv_mac_is_loading(w);
#elif defined(__linux__)
  if (G.ok) r = lui_gtk_is_loading(w);
#elif defined(_WIN32)
  r = lui_win_is_loading(w);
#endif
  CAMLreturn(Val_bool(r));
}

CAMLprim value lui_wv_eval(value v, value js)
{
  CAMLparam2(v, js);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_eval(w, String_val(js));
#elif defined(__linux__)
  if (G.ok) lui_gtk_eval(w, String_val(js));
#elif defined(_WIN32)
  lui_win_eval(w, String_val(js));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_call_async(value v, value tok, value js)
{
  CAMLparam3(v, tok, js);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_call_async(w, Int_val(tok), String_val(js));
#elif defined(__linux__)
  if (G.ok) lui_gtk_call_async(w, Int_val(tok), String_val(js));
#elif defined(_WIN32)
  lui_win_call_async(w, Int_val(tok), String_val(js));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_bypass_http_cache(value v, value tok)
{
  CAMLparam2(v, tok);
#if defined(_WIN32)
  LuiWv *w = lui_wv_wv(v);
  lui_h_t *h = lui_h_new(&lui_h_network_enabled, w, Int_val(tok));
  if (h == NULL) caml_raise_out_of_memory();
  lui_hresult hr = lui_win_network_command(h, L"Network.enable", L"{}");
  if (FAILED(hr)) lui_win_report_cache_result(h, 0);
  lui_h_release(h);
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_set_zoom(value v, value z)
{
  CAMLparam2(v, z);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_set_zoom(w, Double_val(z));
#elif defined(__linux__)
  if (G.ok) lui_gtk_set_zoom(w, Double_val(z));
#elif defined(_WIN32)
  lui_win_set_zoom(w, Double_val(z));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_zoom(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
  double r = 1.0;
#if defined(__APPLE__)
  r = lui_wv_mac_zoom(w);
#elif defined(__linux__)
  if (G.ok) r = lui_gtk_zoom(w);
#elif defined(_WIN32)
  r = lui_win_zoom(w);
#endif
  CAMLreturn(caml_copy_double(r));
}

CAMLprim value lui_wv_set_user_agent(value v, value u)
{
  CAMLparam2(v, u);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_set_ua(w, String_val(u));
#elif defined(__linux__)
  if (G.ok) lui_gtk_set_ua(w, String_val(u));
#elif defined(_WIN32)
  lui_win_set_ua(w, String_val(u));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_user_agent(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  CAMLreturn(lui_wv_mac_ua(w));
#elif defined(__linux__)
  if (G.ok) CAMLreturn(lui_gtk_ua(w));
#elif defined(_WIN32)
  CAMLreturn(lui_win_ua(w));
#endif
  CAMLreturn(caml_copy_string(""));
}

CAMLprim value lui_wv_set_transparent(value v, value on)
{
  CAMLparam2(v, on);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_set_transparent(w, Bool_val(on));
#elif defined(__linux__)
  if (G.ok) lui_gtk_set_transparent(w, Bool_val(on));
#elif defined(_WIN32)
  lui_win_set_transparent(w, Bool_val(on));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_set_frames(value v, value frame, value clip)
{
  CAMLparam3(v, frame, clip);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_set_frames(w,
    NSMakeRect(Double_field(frame, 0), Double_field(frame, 1),
               Double_field(frame, 2), Double_field(frame, 3)),
    NSMakeRect(Double_field(clip, 0), Double_field(clip, 1),
               Double_field(clip, 2), Double_field(clip, 3)));
#elif defined(__linux__)
  if (G.ok) lui_gtk_set_frames(w, frame, clip);
#elif defined(_WIN32)
  lui_win_set_frame(w, Double_field(clip, 0), Double_field(clip, 1),
                    Double_field(clip, 2), Double_field(clip, 3));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_frame(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  CAMLreturn(lui_wv_mac_frame(w));
#elif defined(__linux__)
  if (G.ok) CAMLreturn(lui_gtk_frame(w));
#elif defined(_WIN32)
  CAMLreturn(lui_win_frame(w));
#endif
  {
    CAMLlocal1(t);
    t = caml_alloc_tuple(4);
    Store_field(t, 0, caml_copy_double(0));
    Store_field(t, 1, caml_copy_double(0));
    Store_field(t, 2, caml_copy_double(0));
    Store_field(t, 3, caml_copy_double(0));
    CAMLreturn(t);
  }
}

CAMLprim value lui_wv_set_visible(value v, value b)
{
  CAMLparam2(v, b);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  lui_wv_mac_set_visible(w, Bool_val(b));
#elif defined(__linux__)
  if (G.ok) lui_gtk_set_visible(w, Bool_val(b));
#elif defined(_WIN32)
  lui_win_set_visible(w, Bool_val(b));
#endif
  CAMLreturn(Val_unit);
}

CAMLprim value lui_wv_capture(value v)
{
  CAMLparam1(v);
  LuiWv *w = lui_wv_wv(v);
#if defined(__APPLE__)
  CAMLreturn(lui_wv_mac_capture(w));
#elif defined(__linux__)
  if (G.ok) CAMLreturn(lui_gtk_capture(w));
#elif defined(_WIN32)
  CAMLreturn(lui_win_capture(w));
#endif
  CAMLreturn(caml_copy_string(""));
}

CAMLprim value lui_wv_next_event(value v)
{
  CAMLparam1(v);
  CAMLlocal3(t, s, o);
  LuiWv *w = lui_wv_wv(v);
  lui_wv_ev *e = w->core->head;
  if (e == NULL) CAMLreturn(Val_int(0));
  w->core->head = e->next;
  if (w->core->head == NULL) w->core->tail = NULL;
  t = caml_alloc_tuple(3);
  s = caml_copy_string(e->a != NULL ? e->a : "");
  Store_field(t, 0, Val_int(e->tag));
  Store_field(t, 1, s);
  s = caml_copy_string(e->b != NULL ? e->b : "");
  Store_field(t, 2, s);
  o = caml_alloc(1, 0);
  Store_field(o, 0, t);
  free(e->a);
  free(e->b);
  free(e);
  CAMLreturn(o);
}

CAMLprim value lui_wv_pump(value unit)
{
  CAMLparam1(unit);
#if defined(__APPLE__)
  lui_wv_mac_pump();
#elif defined(__linux__)
  lui_gtk_pump();
#elif defined(_WIN32)
  lui_win_pump();
#endif
  CAMLreturn(Val_unit);
}
