(** Native web views placed within rects of the host window.

    A [t] is a real platform web view — WKWebView on macOS, WebKitGTK
    on Linux/X11, WPE WebKit on Linux/Wayland, WebView2 on Windows —
    placed at a rect the host recomputes with {!layout_webview}.
    Wayland hosts paint frames and route input to the web view via the
    composited interface. The other backends present OS-level overlays.

    The interface is identical on every platform. Where a platform
    backend cannot provide a feature it degrades, never crashes:
    constructors raise [Failure] naming the missing backend, getters
    return neutral defaults, and {!capture_page} returns [None].

    All calls must run on the host's UI thread (the thread that created
    the window). Events are queued by the platform engine and delivered
    by {!drain}, which the host calls each frame; {!pump} lets
    run-loop-driven engines (WebKitGTK, WebView2) make progress when the
    host owns the main loop.

    {b Placing the view.} [rect] uses logical points with a top-left
    origin — the same space as the host's layout output. The backends
    handle each platform's coordinate flip internally. *)

(** {1 Types} *)

type rect = {
  x : float;
  y : float;
  w : float;
  h : float;
}
(** Top-left origin, logical points. *)

val rect : float -> float -> float -> float -> rect

type host_window = private nativeint
(** A platform window handle: NSWindow* on macOS, an X11 window id or
    Wayland surface on Linux, an HWND on Windows. Obtain one with
    {!host_of_sdl_window}. *)

val host_of_sdl_window : nativeint -> host_window
(** [host_of_sdl_window p] takes the raw [SDL_Window*] of an SDL3 host
    window ([Lui_sdl3.unsafe_ptr_of_window]) and resolves the platform
    window handle via [SDL_GetWindowProperties]. Raises [Failure] when SDL
    cannot report a native handle. *)

val host_main_window : unit -> host_window
(** The app's main window, for single-window hosts that do not keep the
    SDL pointer. Raises [Failure] when no window exists or the platform
    cannot enumerate one. *)

val host_of_native : nativeint -> host_window
(** [host_of_native p] wraps a raw platform window handle ([NSWindow *]
    on macOS, [HWND] on Windows, an X11 window id on Linux) as a host
    token, for callers that already hold one. The handle is validated
    at {!create} time. *)

type source =
  | Url of string
  | Html of string * string  (** (html, base_url); base_url may be "" *)
  | File of string           (** absolute path; read access is the parent dir *)
  | Empty
(** What a web view loads at creation. *)

type opts = {
  source : source;
  user_agent : string;  (** [""] keeps the engine default. *)
  zoom : float;
  transparent : bool;   (** Under-construction page shows through. *)
}
(** Creation options; build with {!opts}. *)

val opts :
  ?user_agent:string -> ?zoom:float -> ?transparent:bool -> source -> opts

type t
(** A web view handle. Not thread-safe: all calls run on the UI thread. *)

(** {2 Events}

    Platform engines report asynchronously. Each [t] owns a queue that
    {!drain} empties every frame; [set_on_event] dispatches the same
    events to a handler. *)

type event =
  | Did_navigate of string  (** provisional navigation started (url) *)
  | Did_commit of string    (** navigation committed (url) *)
  | Did_finish of string    (** navigation finished (url) *)
  | Load_error of string * string  (** (url, engine error text) *)
  | Script_message of string (** [window.webkit.messageHandlers.lui_wv]
                                 payload, JSON-encoded *)

(** {1 Construction} *)

val create :
  ?composited:bool -> ?element_fullscreen:bool -> host_window -> rect -> opts -> t
(** [create host frame o] attaches a web view covering [frame] inside
    [host]. [opts.source] starts loading immediately. Raises [Failure]
    when the platform backend is unavailable. Pass [~composited:true] to
    opt into Wayland views whose frames and input the host must manage.
    Pass [~element_fullscreen:true] to allow elements to enter WebKit-managed
    fullscreen on macOS 12.3 and later. The default is [false]. The option
    has no effect on other backends or older macOS versions. *)

val is_composited : t -> bool
(** Whether the host paints the view and forwards its input. *)

val take_rgba_frame : t -> (int * int * bytes) option
(** The latest unread frame as width, height, and tightly packed
    premultiplied RGBA. Call after {!pump}. *)

val set_focus : t -> bool -> unit
(** Notify a composited view that the host transferred keyboard focus. *)

val move_focus : t -> [ `Page | `Host ] -> bool
(** Request an explicit keyboard transfer to the visible webview or back to
    its host. Returns whether the native overlay accepted the request.
    Composited views return [false]. For those, the host selects the keyboard
    target, calls {!set_focus} and routes input via {!dispatch_sdl_event}. *)

type zoom_shortcut = [ `In | `Out | `Reset ]

val set_on_zoom_shortcut : t -> (zoom_shortcut -> unit) option -> bool
(** On WebView2, [set_on_zoom_shortcut t (Some f)] reserves Ctrl+Plus/Equals,
    Ctrl+Minus and Ctrl+0 for the host while the webview owns keyboard focus.
    Printable keys follow the active layout. Keypad zero resets zoom with
    Num Lock on. Ctrl+Insert goes to the page, including keypad Insert.
    [f] runs on {!drain} for the initial key press. [None] restores normal
    WebView2 handling. Returns [false] if unsupported or registration fails.
    Other backends continue to use their usual input routing. *)

val text_input_area : t -> ((int * int * int * int) * bool) option
(** [Some ((x, y, width, height), secure)] if a focused Wayland view requests text
    input. The caret rectangle uses logical SDL window coordinates.
    Use it with [SDL_SetTextInputArea] while this view owns text input.
    [secure] requests SDL's password input mode. Recheck whether SDL text
    input is active after pumping the view. The adapter may stop it when
    WebKit cancels a live composition.
    Returns [None] on overlay backends and outside an editable element. *)

val dispatch_sdl_event : t -> nativeint -> bool
(** Send the SDL pointer, scroll, key, or text event at this address to a
    composited view. The host must first choose the focused view or hit
    test in logical window coordinates. Use a live, polled [SDL_Event]. *)

val backend_name : unit -> string
(** ["wkwebview"], ["webkit2gtk"], ["wpe-webkit"], ["webview2"], or
    ["none"]. Initialize SDL video before querying its Linux backend. *)

val destroy : t -> unit
(** Detaches and releases the view. Idempotent; the handle must not be
    used afterwards (a handle dropped without [destroy] is finalized,
    but engines release faster when asked).

    On X11, explicitly destroy every attached webview before destroying
    its native host window. *)

(** {1 Navigation} *)

val load_url : t -> string -> unit
val load_html : t -> ?base_url:string -> string -> unit
val load_file : t -> string -> unit
val reload : t -> unit
val stop : t -> unit
val go_back : t -> unit
val go_forward : t -> unit
val can_go_back : t -> bool
val can_go_forward : t -> bool
val url : t -> string
(** Currently committed URL, or the last one requested. [""] when none. *)

val is_loading : t -> bool

val bypass_http_cache : t -> (bool -> unit) -> unit
(** Ask WebView2 to bypass its HTTP cache for subsequent requests from this
    view's top-level page. Out-of-process frames are outside its scope.
    Once the host's Win32 message loop (or {!pump}) dispatches the native
    completion, {!drain} invokes the callback with [true] on success or
    [false] on failure. Other backends call back with [false] immediately.
    The setting lasts until the view is destroyed. *)

(** {1 Scripts} *)

val eval : t -> string -> unit
(** [eval t js] runs [js] and discards the result. *)

val call_async : t -> string -> (string -> unit) -> unit
(** [call_async t body cb] runs [body] as an async function body
    ([return] gives the result) and later delivers the JSON-encoded
    result string to [cb]. [cb] runs inside {!drain}. *)

(** {1 View state} *)

val set_zoom : t -> float -> unit
val zoom : t -> float
val set_user_agent : t -> string -> unit
val user_agent : t -> string
val set_visible : t -> bool -> unit

val layout_webview : t -> rect -> unit
(** The placement contract: the host calls this every frame with the
    rect layout assigned to the view. Cheap when unchanged. *)

val layout_webview_clipped : t -> frame:rect -> clip:rect -> unit
(** Place a view using its full [frame] and a nonempty visible intersection
    [clip], both in top-left logical points. WKWebView and WebKitGTK/X11
    with window shaping clip the full viewport without resizing it.
    WebView2 and X11 without window shaping size the view to [clip].
    Composited views use [frame] and the host clips their output.
    Use {!set_visible} for an empty intersection. *)

val set_frame : t -> rect -> unit
(** Alias of {!layout_webview}. *)

val frame : t -> rect
(** The native overlay's visible frame, or the full frame for composited
    views, in top-left logical points. X11 overlay readback returns zeros. *)

val capture_page : t -> bytes option
(** [capture_page t] snapshots the visible page as PNG bytes. Pumps the
    platform event loop internally until the engine answers (bounded);
    [None] when the platform cannot capture or the snapshot failed. *)

(** {1 Event pump} *)

val set_on_event : t -> (event -> unit) -> unit
val drain : t -> event list
(** [drain t] delivers every queued event to the [set_on_event] handler
    and to {!call_async} waiters, and returns them. Call once per frame. *)

val pump : unit -> unit
(** [pump ()] runs pending work of the platform event loop without
    blocking (CFRunLoop turn on macOS, GTK main-context iteration on
    Linux, a Win32 message pump step on Windows). Hosts driving their
    own frame loop call this so navigation and script callbacks make
    progress; a no-op where the engine has its own loop. *)
