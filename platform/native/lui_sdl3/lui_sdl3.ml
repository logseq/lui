(* SDL3 host operations and owned event snapshots. Native resources retain
   the distinct types provided by the pinned SDL3 binding. *)
module S = Sdl3.Sdl
module T = Sdl3.T

type window = T.window
type renderer = T.renderer
type texture = T.texture
type gl_context = T.gl_context
type cursor = T.cursor

let require = function Ok value -> value | Error (`Msg message) -> failwith ("SDL3: " ^ message)

module Init = struct
  let video = S.init_video
  let events = S.init_events
  let ( + ) = ( lor )
end

module Window = struct
  let none = 0L
  let hidden = S.window_hidden
  let resizable = S.window_resizable
  let high_pixel_density = S.window_high_pixel_density
  let opengl = S.window_opengl
  let metal = S.window_metal
  let borderless = S.window_borderless
  let ( + ) = Int64.logor
end

module Gl = struct
  type attr = T.gl_attr
  let context_major_version = T.GL_CONTEXT_MAJOR_VERSION
  let context_minor_version = T.GL_CONTEXT_MINOR_VERSION
  let context_profile_mask = T.GL_CONTEXT_PROFILE_MASK
  let doublebuffer = T.GL_DOUBLEBUFFER
  let depth_size = T.GL_DEPTH_SIZE
  let stencil_size = T.GL_STENCIL_SIZE
  let context_flags = T.GL_CONTEXT_FLAGS
  let context_profile_core = S.gl_context_profile_core
  let context_forward_compatible_flag = S.gl_context_forward_compatible_flag
end

module Kmod = struct
  let ctrl = S.kmod_lctrl lor S.kmod_rctrl
  let shift = S.kmod_lshift lor S.kmod_rshift
  let alt = S.kmod_lalt lor S.kmod_ralt
  let gui = S.kmod_lgui lor S.kmod_rgui
  let lctrl = S.kmod_lctrl
  let rctrl = S.kmod_rctrl
  let lshift = S.kmod_lshift
  let rshift = S.kmod_rshift
  let lalt = S.kmod_lalt
  let ralt = S.kmod_ralt
  let lgui = S.kmod_lgui
  let rgui = S.kmod_rgui
end

module Scancode = struct
  let lshift = S.scancode_lshift
  let a = S.scancode_a
  let c = S.scancode_c
  let v = S.scancode_v
  let x = S.scancode_x
  let z = S.scancode_z
end

module System_cursor = struct
  type t = T.system_cursor
  let arrow = T.SYSTEM_CURSOR_DEFAULT
  let ibeam = T.SYSTEM_CURSOR_TEXT
  let hand = T.SYSTEM_CURSOR_POINTER
  let no = T.SYSTEM_CURSOR_NOT_ALLOWED
  let wait = T.SYSTEM_CURSOR_WAIT
  let waitarrow = T.SYSTEM_CURSOR_PROGRESS
  let sizewe = T.SYSTEM_CURSOR_EW_RESIZE
  let sizens = T.SYSTEM_CURSOR_NS_RESIZE
  let sizeall = T.SYSTEM_CURSOR_MOVE
  let sizenwse = T.SYSTEM_CURSOR_NWSE_RESIZE
  let sizenesw = T.SYSTEM_CURSOR_NESW_RESIZE
  let crosshair = T.SYSTEM_CURSOR_CROSSHAIR
end

module Rect = struct
  type t = T.rect
  let create ~x ~y ~w ~h = T.Rect.create ~x ~y ~w ~h ()
end

module Pixel = struct let format_argb8888 = S.pixelformat_argb8888 end
module Texture = struct let access_streaming = S.textureaccess_streaming end

let work_event = ref 0

let request_scroll_momentum () =
  (* Cocoa registers AppleMomentumScrollSupported during video init. *)
  ignore (S.Hint.set_with_priority S.hint_mac_scroll_momentum "1"
            T.(hint_priority_to_enum HINT_DEFAULT))

let init flags =
  match S.init flags with
  | Ok () when !work_event = 0 ->
    let event = S.Event.registers 1 in
    if event < S.event_user || event >= S.event_last then begin
      let error = S.Error.get () in
      S.quit ();
      Error (`Msg error)
    end else begin
      work_event := event;
      Ok ()
    end
  | result -> result

let pending = Hashtbl.create 8
let pending_lock = Mutex.create ()
let next_work = Atomic.make 0
let work_error = ref None

let take_work id =
  Mutex.protect pending_lock (fun () ->
      let work = Hashtbl.find_opt pending id in
      Hashtbl.remove pending id;
      work)

let run_work userdata =
  let id = Nativeint.to_int (Ctypes.raw_address_of_ptr userdata) in
  Option.iter
    (fun work ->
      try
        Fun.protect work ~finally:(fun () ->
            require (S.Event.push (S.Event.create ~typ:!work_event ())))
      with exn ->
        let bt = Printexc.get_raw_backtrace () in
        if Option.is_none !work_error then work_error := Some (exn, bt))
    (take_work id)

let quit () =
  S.quit ();
  Mutex.protect pending_lock (fun () -> Hashtbl.clear pending);
  work_event := 0;
  work_error := None

let run_on_main_thread work =
  if S.is_main_thread () then work ()
  else begin
    let id = 1 + Atomic.fetch_and_add next_work 1 in
    Mutex.protect pending_lock (fun () -> Hashtbl.add pending id work);
    let data = Ctypes.ptr_of_raw_address (Nativeint.of_int id) in
    match S.run_on_main_thread run_work data false with
    | Ok () -> ()
    | Error _ as failure ->
      ignore (take_work id);
      require failure
  end

let check_work_error () =
  match !work_error with
  | None -> ()
  | Some (exn, bt) ->
    work_error := None;
    Printexc.raise_with_backtrace exn bt
let get_error = S.Error.get
let delay = S.delay
let get_performance_counter = S.get_performance_counter
let get_performance_frequency = S.get_performance_frequency
let get_ticks = S.get_ticks
let get_ticks_ns = S.get_ticks_ns
let get_mod_state = S.get_mod_state
let set_mod_state = S.set_mod_state
let get_scancode_name = S.Scancode.get_name
let create_window title ~w ~h flags = S.Window.create title w h flags
let create_popup_window parent ~tooltip ~x ~y ~w ~h =
  let kind = if tooltip then S.window_tooltip else S.window_popup_menu in
  let flags = Window.(kind + hidden + high_pixel_density + S.window_not_focusable
    + S.window_transparent) in
  S.Window.create_popup (Some parent) x y w h flags
let destroy_window = S.Window.destroy
let show_window window = require (S.Window.show window)
let raise_window window = require (S.Window.raise_ window)
let get_window_id = S.Window.get_id
let has_mouse_focus window =
  match S.Mouse.get_focus () with
  | Ok focused -> get_window_id focused = get_window_id window
  | Error _ -> false
type native_handle =
  | Cocoa_window of nativeint
  | X11_window of int
  | Wayland_surface of nativeint

let native_handle window =
  let props = S.Window.get_properties window in
  let pointer key =
    Ctypes.raw_address_of_ptr (S.get_pointer_property props key Ctypes.null)
  in
  let cocoa = pointer S.prop_window_cocoa_window_pointer in
  if cocoa <> Nativeint.zero then Some (Cocoa_window cocoa)
  else
    let wayland = pointer S.prop_window_wayland_surface_pointer in
    if wayland <> Nativeint.zero then Some (Wayland_surface wayland)
    else
      let xid = S.get_number_property props S.prop_window_x11_window_number 0 in
      if xid <> 0 then Some (X11_window xid) else None
let get_window_size window = require (S.Window.get_size window)
let get_window_size_in_pixels window = require (S.Window.get_size_in_pixels window)
let get_window_position window =
  (* Wayland never reports a desktop origin for an ordinary toplevel.
     SDL may return the origin of its monitor instead. *)
  if S.Video.get_current_driver () = "wayland" then
    Error (`Msg "Wayland does not provide a desktop window origin")
  else S.Window.get_position window
let unsafe_ptr_of_window (window : window) = Ctypes.(raw_address_of_ptr (to_voidp window))
let set_window_minimum_size window ~w ~h = require (S.Window.set_minimum_size window w h)
let get_window_display_id window =
  match S.Window.get_display_for window with
  | 0 -> Error (`Msg (S.Error.get ()))
  | id -> Ok id
let display_refresh_rate id =
  match S.Display.get_current_mode id with
  | Error _ as error -> error
  | Ok mode -> Ok (T.DisplayMode.get mode T.DisplayMode.refresh_rate)
let gl_set_attribute attr value = S.gl_set_attribute (T.gl_attr_to_enum attr) value
let gl_get_attribute attr = S.gl_get_attribute (T.gl_attr_to_enum attr)
let gl_create_context = S.gl_create_context
let gl_make_current = S.gl_make_current
let gl_delete_context context = require (S.gl_destroy_context context)
let gl_set_swap_interval = S.gl_set_swap_interval
let gl_swap_window window = require (S.Window.gl_swap window)
type capitalization = None_ | Sentences | Words | Letters

let start_text_input ?(multiline=false) ?(secure=false)
    ?autocorrect ?capitalization window =
  let props = S.Properties.create () in
  if props = 0 then failwith ("SDL3: " ^ S.Error.get ());
  Fun.protect ~finally:(fun () -> S.Properties.destroy props) (fun () ->
      let set = S.set_boolean_property props in
      let set_number = S.set_number_property props in
      require (set S.prop_textinput_multiline_boolean multiline);
      if secure then require (set_number S.prop_textinput_type_number
        S.textinput_type_text_password_hidden);
      Option.iter (fun enabled ->
          require (set S.prop_textinput_autocorrect_boolean enabled))
        (if secure then Some false else autocorrect);
      Option.iter (fun hint ->
          let value = match hint with
            | None_ -> S.capitalize_none | Sentences -> S.capitalize_sentences
            | Words -> S.capitalize_words | Letters -> S.capitalize_letters in
          require (set_number S.prop_textinput_capitalization_number value))
        (if secure then Some None_ else capitalization);
      require (S.start_text_input_with_properties window props))
let stop_text_input window = require (S.stop_text_input window)
let is_text_input_active = S.text_input_active
let set_text_input_area window rect ~cursor =
  require (S.set_text_input_area window rect cursor)
let create_system_cursor cursor = S.SystemCursor.create (T.system_cursor_to_enum cursor)
let set_cursor cursor = require (S.Cursor.set cursor)
let destroy_cursor = S.Cursor.destroy
let create_renderer ?(software=false) ?(vsync=false) window =
  match S.Renderer.create window (if software then "software" else "") with
  | Error _ as error -> error
  | Ok renderer ->
    if not vsync then Ok renderer
    else match S.Renderer.set_v_sync renderer 1 with
      | Ok () -> Ok renderer
      | Error _ as error -> S.Renderer.destroy renderer; error
let destroy_renderer = S.Renderer.destroy
let renderer_name = S.Renderer.get_name
let get_renderer_output_size = S.Renderer.get_output_size
let create_texture renderer format access ~w ~h = S.Texture.create renderer format access w h
let destroy_texture = S.Texture.destroy
let update_texture texture rect pixels pitch =
  S.Texture.update texture rect Ctypes.(to_voidp (bigarray_start array1 pixels)) pitch
let render_copy renderer texture = S.render_texture renderer texture None None
let render_debug_text renderer ~x ~y text = S.render_debug_text renderer x y text
let render_present renderer = require (S.Renderer.present renderer)

(* The pinned binding uses C unsigned long for both IDs in tfinger.
   SDL uses Uint64 even on Windows (LLP64); otherwise x and windowID
   would be read eight bytes too early. *)
module Finger = struct
  open Ctypes
  type tag
  let layout : tag structure typ = structure "SDL_TouchFingerEvent"
  let _common = field layout "common" T.CommonEvent.t
  let device = field layout "touchID" T.int64_as_uint64
  let id = field layout "fingerID" T.int64_as_uint64
  let x = field layout "x" float
  let y = field layout "y" float
  let _dx = field layout "dx" float
  let _dy = field layout "dy" float
  let _pressure = field layout "pressure" float
  let window_id = field layout "windowID" T.int_as_uint
  let () = seal layout
  let read raw = !@(from_voidp layout (to_voidp raw))
  let is_finger typ = typ >= S.event_finger_down && typ <= S.event_finger_canceled
end

module Event = struct
  type window_change =
    | Resized | Pixel_size_changed | Display_scale_changed | Display_changed
    | Close_requested | Moved | Hidden | Minimized | Shown | Restored
    | Exposed | Focus_gained | Focus_lost | Other_window of int
  type key = {scancode : int; keycode : int; modified_keycode : int; keymod : int; repeat : bool}
  type motion = {x : float; y : float; xrel : float; yrel : float}
  type button = {x : float; y : float; button : int; clicks : int}
  type kind =
    | Quit
    | Window of window_change * int * int
    | Display_changed
    | Render_reset
    | Key_down of key | Key_up of key
    | Text_input of string
    | Text_editing of string * int * int
    | Mouse_motion of motion
    | Mouse_button_down of button | Mouse_button_up of button
    | Mouse_wheel of float * float
    | Drop_file of string | Drop_text of string
    | Drop_begin | Drop_complete
    | User of int
    | Other of int
  type event = {timestamp_ns : int64; window_id : int; kind : kind}
  type t = {raw : T.event; mutable event : event}
  let make ?(timestamp_ns=0L) ?(window_id=0) kind = {timestamp_ns; window_id; kind}
  let create () = {raw=S.Event.create (); event=make (Other 0)}
  let of_event event =
    let raw = S.Event.create ~typ:0 () in
    let set_button pressed (b : button) =
      let dst = S.Event.(get raw button) in
      let open T.MouseButtonEvent in
      set dst typ (if pressed then S.event_mouse_button_down else S.event_mouse_button_up);
      set dst timestamp event.timestamp_ns;
      set dst window_id event.window_id;
      set dst down pressed;
      set dst button b.button;
      set dst clicks b.clicks;
      set dst x b.x;
      set dst y b.y in
    (match event.kind with
     | Mouse_button_down b -> set_button true b
     | Mouse_button_up b -> set_button false b
     | Mouse_motion m ->
       let dst = S.Event.(get raw motion) in
       let open T.MouseMotionEvent in
       set dst typ S.event_mouse_motion;
       set dst timestamp event.timestamp_ns;
       set dst window_id event.window_id;
       set dst x m.x;
       set dst y m.y;
       set dst xrel m.xrel;
       set dst yrel m.yrel
     | _ -> ());
    {raw; event}
  let value event = event.event
  let unsafe_ptr event = Ctypes.(raw_address_of_ptr (to_voidp event.raw))
  let map_pointer f event =
    let e = value event in
    let button (b : button) =
      let x, y = f b.x b.y in { b with x; y } in
    match e.kind with
    | Mouse_motion m ->
      let x, y = f m.x m.y in
      of_event { e with kind = Mouse_motion { m with x; y } }
    | Mouse_button_down b ->
      of_event { e with kind = Mouse_button_down (button b) }
    | Mouse_button_up b ->
      of_event { e with kind = Mouse_button_up (button b) }
    | _ -> event

  let window_change : int -> window_change = function
    | n when n = S.event_window_resized -> Resized
    | n when n = S.event_window_pixel_size_changed -> Pixel_size_changed
    | n when n = S.event_window_display_scale_changed -> Display_scale_changed
    | n when n = S.event_window_display_changed -> Display_changed
    | n when n = S.event_window_close_requested -> Close_requested
    | n when n = S.event_window_moved -> Moved
    | n when n = S.event_window_hidden -> Hidden
    | n when n = S.event_window_minimized -> Minimized
    | n when n = S.event_window_shown -> Shown
    | n when n = S.event_window_restored -> Restored
    | n when n = S.event_window_exposed -> Exposed
    | n when n = S.event_window_focus_gained -> Focus_gained
    | n when n = S.event_window_focus_lost -> Focus_lost
    | n -> Other_window n

  let snapshot raw =
    let typ = S.Event.(get raw typ) in
    let common_event = S.Event.(get raw common) in
    let timestamp_ns = T.CommonEvent.(get common_event timestamp) in
    let window_id, kind =
      if typ = S.event_quit then 0, Quit
      else if typ >= S.event_window_first && typ <= S.event_window_last then
        let window_event = S.Event.(get raw window) in
        T.WindowEvent.(get window_event window_id),
        Window (window_change typ, T.WindowEvent.(get window_event data1), T.WindowEvent.(get window_event data2))
      else if typ >= S.event_display_first && typ <= S.event_display_last then 0, Display_changed
      else if typ = S.event_render_targets_reset || typ = S.event_render_device_reset then 0, Render_reset
      else if typ = S.event_key_down || typ = S.event_key_up then
        let key_event = S.Event.(get raw key) in
        let scancode = T.KeyboardEvent.(get key_event scancode) in
        let keymod = T.KeyboardEvent.(get key_event mod_) in
        let payload = {scancode;
                       keycode=T.KeyboardEvent.(get key_event key);
                       modified_keycode=Sdl3.Categories.Keyboard.Scancode.get_key_from scancode keymod false;
                       keymod; repeat=T.KeyboardEvent.(get key_event repeat)} in
        T.KeyboardEvent.(get key_event window_id), (if typ = S.event_key_down then Key_down payload else Key_up payload)
      else if typ = S.event_text_input then
        let text_event = S.Event.(get raw text) in
        T.TextInputEvent.(get text_event window_id), Text_input T.TextInputEvent.(get text_event text)
      else if typ = S.event_text_editing then
        let edit_event = S.Event.(get raw edit) in
        T.TextEditingEvent.(get edit_event window_id),
        Text_editing (T.TextEditingEvent.(get edit_event text), T.TextEditingEvent.(get edit_event start), T.TextEditingEvent.(get edit_event length))
      else if Finger.is_finger typ then Ctypes.getf (Finger.read raw) Finger.window_id, Other typ
      else if typ = S.event_mouse_motion then
        let motion_event = S.Event.(get raw motion) in
        T.MouseMotionEvent.(get motion_event window_id), Mouse_motion {
          x=T.MouseMotionEvent.(get motion_event x); y=T.MouseMotionEvent.(get motion_event y);
          xrel=T.MouseMotionEvent.(get motion_event xrel); yrel=T.MouseMotionEvent.(get motion_event yrel)}
      else if typ = S.event_mouse_button_down || typ = S.event_mouse_button_up then
        let button_event = S.Event.(get raw button) in
        let payload = {x=T.MouseButtonEvent.(get button_event x); y=T.MouseButtonEvent.(get button_event y);
                       button=T.MouseButtonEvent.(get button_event button); clicks=T.MouseButtonEvent.(get button_event clicks)} in
        T.MouseButtonEvent.(get button_event window_id), (if typ = S.event_mouse_button_down then Mouse_button_down payload else Mouse_button_up payload)
      else if typ = S.event_mouse_wheel then
        let wheel_event = S.Event.(get raw wheel) in
        T.MouseWheelEvent.(get wheel_event window_id), Mouse_wheel (T.MouseWheelEvent.(get wheel_event x), T.MouseWheelEvent.(get wheel_event y))
      else if typ >= S.event_drop_file && typ <= S.event_drop_position then
        let drop_event = S.Event.(get raw drop) in
        let kind =
          if typ = S.event_drop_file then Drop_file T.DropEvent.(get drop_event data)
          else if typ = S.event_drop_text then Drop_text T.DropEvent.(get drop_event data)
          else if typ = S.event_drop_begin then Drop_begin
          else if typ = S.event_drop_complete then Drop_complete
          else Other typ in
        T.DropEvent.(get drop_event window_id), kind
      else if typ >= S.event_user && typ < S.event_last then
        let user_event = S.Event.(get raw user) in
        T.UserEvent.(get user_event window_id), User T.UserEvent.(get user_event code)
      else 0, Other typ in
    {timestamp_ns; window_id; kind}
end

module Touch = struct
  type action =
    | Mouse of Event.event
    | Drag of { phase : [ `Begin | `Update | `End ]; x : float; y : float }
    | Tap of { x : float; y : float }
    | Scroll of { x : float; y : float; dx : float; dy : float }
    | Pinch of { phase : [ `Begin | `Update | `End ]; x : float; y : float; scale : float }

  type point = { x : float; y : float }
  type contact = { id : int64; point : point }
  type drag = {
    origin : point;
    last : contact;
    time : int64;
    velocity : point option;
    tapping : bool;
  }
  type state =
    | Idle
    | Pan of drag
    | Captured of contact
    | Pair of contact * contact option
    | Coast of point * point * int64

  (* SDL queues mouse motion and press before the finger event that
     identifies the source. Only the first finger drives mouse emulation. *)
  type mouse = Waiting of Event.event option | Pressed of action list | Direct | Indirect
  type t = { mutable state : state; mutable device : int64; mutable mouse : mouse }
  let create () = { state = Idle; device = 0L; mouse = Waiting None }
  let active t = match t.state with Coast _ -> true | _ -> false
  let elapsed now start = Int64.to_float (Int64.sub now start) /. 1e9
  let distance a b = Float.hypot (a.x -. b.x) (a.y -. b.y)
  let speed v = Float.hypot v.x v.y
  let mul k v = { x = k *. v.x; y = k *. v.y }
  let scroll p d = Scroll { x = p.x; y = p.y; dx = d.x; dy = d.y }
  let pointer phase c = Drag { phase; x = c.point.x; y = c.point.y }
  let pinch phase a b scale =
    Pinch { phase; x = (a.point.x +. b.point.x) /. 2.;
                   y = (a.point.y +. b.point.y) /. 2.; scale }

  let cancel t =
    let old = t.state in
    (* An indirect press already reached the host; forward its release too. *)
    if t.mouse <> Indirect then t.mouse <- Waiting None;
    t.state <- Idle;
    match old with
    | Captured c -> [pointer `End c]
    | Pair (a,Some b) -> [pinch `End a b 1.]
    | _ -> []

  (* Integrate exponential decay over real time, not the number of frames. *)
  let tick t ~now_ns =
    match t.state with
    | Coast (origin, velocity, time) when now_ns > time ->
      let rate = -.1000. *. log 0.998 in
      let duration = log (speed velocity /. 20.) /. rate in
      let dt = elapsed now_ns time in
      let factor = exp (-.rate *. min duration dt) in
      t.state <- (if dt >= duration then Idle else Coast (origin, mul factor velocity, now_ns));
      [scroll origin (mul ((1. -. factor) /. rate) velocity)]
    | _ -> []

  let drag t d next now up =
    let tapping = d.tapping && distance d.origin next.point < 8. in
    let delta = { x = next.point.x -. d.last.point.x; y = next.point.y -. d.last.point.y } in
    let dt = elapsed now d.time in
    let velocity =
      if up || dt <= 0. then d.velocity
      else
        let sample = mul (1. /. max 0.004 dt) delta in
        match d.velocity with
        | Some v when dt < 0.04 ->
          let weight = 1. -. exp (-.dt /. 0.03) in
          Some { x = v.x +. weight *. (sample.x -. v.x);
                 y = v.y +. weight *. (sample.y -. v.y) }
        | _ -> Some sample in
    t.state <- (if not up then Pan { d with last = next; time = now; velocity; tapping }
      else match velocity with
      | Some v when not tapping && dt < 0.04 && speed v >= 50. ->
        Coast (d.origin, mul (min 1. (8000. /. speed v)) v, now)
      | _ -> Idle);
    if tapping then (if up then [Tap { x = d.origin.x; y = d.origin.y }] else [])
    else
      let movement = if d.tapping then
          { x = next.point.x -. d.origin.x; y = next.point.y -. d.origin.y }
        else delta in
      if speed movement = 0. then [] else [scroll d.origin movement]

  let contact ~drag_at t device next now typ =
    let down = typ = S.event_finger_down and up = typ = S.event_finger_up in
    let canceled = typ = S.event_finger_canceled in
    match t.state with
    | Idle | Coast _ when down ->
      t.device <- device;
      if drag_at ~x:next.point.x ~y:next.point.y then begin
        t.state <- Captured next;
        [pointer `Begin next]
      end else begin
        t.state <- Pan { origin = next.point; last = next; time = now;
                         velocity = None; tapping = true };
        []
      end
    | Idle | Coast _ -> []
    | _ when t.device <> device -> []
    | Captured c when next.id <> c.id ->
      if not down then [] else begin
        t.state <- Pair (c, Some next);
        [pointer `End c; pinch `Begin c next 1.]
      end
    | Captured _ when canceled -> cancel t
    | Captured _ ->
      t.state <- (if up then Idle else Captured next);
      [pointer (if up then `End else `Update) next]
    | Pan d when next.id <> d.last.id ->
      if not down then [] else begin
        t.state <- Pair (d.last, Some next);
        [pinch `Begin d.last next 1.]
      end
    | Pan _ when canceled -> cancel t
    | Pan d -> drag t d next now up
    | Pair (a,None) ->
      (* The surviving finger may resume a pinch but never starts a tap or fling. *)
      if next.id = a.id then begin
        t.state <- (if up || canceled then Idle else Pair (next,None));
        []
      end else if down then begin
        t.state <- Pair (a,Some next);
        [pinch `Begin a next 1.]
      end else []
    | Pair (a,Some b) when next.id = a.id || next.id = b.id ->
      if up || canceled then begin
        let remaining = if next.id = a.id then b else a in
        t.state <- Pair (remaining,None);
        [pinch `End a b 1.]
      end else
      let a', b' = if next.id = a.id then next, b else a, next in
      let before = distance a.point b.point and after = distance a'.point b'.point in
      t.state <- Pair (a', Some b');
      if before < 1. || after < 1. then [] else [pinch `Update a' b' (after /. before)]
    | Pair _ -> []

  let handle ?(drag_at = fun ~x:_ ~y:_ -> false) t ~width ~height event =
    let e = Event.value event in
    let raw = event.Event.raw in
    let synthetic = 0xffffffff in
    match e.kind with
    | Other typ when Finger.is_finger typ && S.Event.(get raw typ_) = typ ->
      let finger = Finger.read raw in
      let get field = Ctypes.getf finger field in
      let device = get Finger.device in
      if device = -1L || device = -2L then Some []
      else begin
        let kind = S.Touch.get_device_type device in
        let indirect = kind = S.touch_device_indirect_absolute ||
                       kind = S.touch_device_indirect_relative in
        let replay = match t.mouse with
          | Pressed events when typ = S.event_finger_down ->
            t.mouse <- (if indirect then Indirect else Direct);
            if indirect then events else []
          | _ -> [] in
        if indirect then begin
          if active t then t.state <- Idle;
          if replay = [] then None else Some replay
        end else
        let point = { x = get Finger.x *. width; y = get Finger.y *. height } in
        Some (contact ~drag_at t device { id = get Finger.id; point } e.timestamp_ns typ)
      end
    | Mouse_motion _ when S.Event.(get raw typ) = S.event_mouse_motion
      && T.MouseMotionEvent.(get S.Event.(get raw motion) which) = synthetic ->
      (match t.mouse with
       | Indirect -> None
       | Waiting _ -> t.mouse <- Waiting (Some e); Some []
       | Pressed _ | Direct -> Some [])
    | (Mouse_button_down _ | Mouse_button_up _)
      when S.Event.(get raw typ) <> 0 &&
           T.MouseButtonEvent.(get S.Event.(get raw button) which) = synthetic ->
      (match e.kind with
       | Mouse_button_down _ ->
         let events = match t.mouse with
           | Waiting (Some motion) -> [Mouse motion; Mouse e]
           | _ -> [Mouse e] in
         t.mouse <- Pressed events;
         Some []
       | _ ->
         let forward = t.mouse = Indirect in
         t.mouse <- Waiting None;
         if forward then None else Some [])
    | Mouse_button_down _ | Mouse_wheel _ | Key_down _ ->
      if active t then t.state <- Idle;
      None
    | _ -> None
end

let receive_event receive event =
  let raw = Option.map (fun event -> event.Event.raw) event in
  let received = receive raw in
  check_work_error ();
  if received then begin
    Option.iter (fun event -> event.Event.event <- Event.snapshot event.Event.raw) event;
    true
  end else false
let poll_event event = receive_event S.Event.poll event
let wait_event event =
  receive_event (fun raw -> require (S.Event.wait raw); true) event
let wait_event_timeout event timeout =
  receive_event (fun raw -> S.Event.wait_timeout raw timeout) event
let pump_events () =
  S.Event.pumps ();
  check_work_error ()
let push_key_event window ~down ~scancode ~keycode ~keymod ~repeat =
  let event = S.Event.create () in
  let key_event = S.Event.(get event key) in
  T.KeyboardEvent.set key_event T.KeyboardEvent.typ (if down then S.event_key_down else S.event_key_up);
  T.KeyboardEvent.set key_event T.KeyboardEvent.window_id (get_window_id window);
  T.KeyboardEvent.set key_event T.KeyboardEvent.scancode scancode;
  T.KeyboardEvent.set key_event T.KeyboardEvent.key keycode;
  T.KeyboardEvent.set key_event T.KeyboardEvent.mod_ keymod;
  T.KeyboardEvent.set key_event T.KeyboardEvent.down down;
  T.KeyboardEvent.set key_event T.KeyboardEvent.repeat repeat;
  require (S.Event.push event)
let push_quit_event () = require (S.Event.push (S.Event.create ~typ:S.event_quit ()))

let push_expose_event window =
  let event = S.Event.create () in
  let window_event = S.Event.(get event window) in
  T.WindowEvent.set window_event T.WindowEvent.typ S.event_window_exposed;
  T.WindowEvent.set window_event T.WindowEvent.window_id (get_window_id window);
  require (S.Event.push event)
