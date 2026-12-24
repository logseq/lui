(* Pure-OCaml core of the SDL window host: CLI parsing, backend-neutral
   input events, protocol event mapping with the same admission rules
   [Lui_runtime.dispatch] applies, rect hit testing, a deterministic
   layout stub, per-frame interaction state, the dark theme palette
   and the headless-loop checksum. SDL/GL/text-engine free so every
   piece is unit-testable. *)

open Lui_scene
open Lui_protocol

type content_edges = {
  mutable left : float;
  mutable top : float;
  mutable right : float;
  mutable bottom : float;
}

let content_bounds ~store ~rect_of id =
  let bounds =
    {
      left = Float.max_float;
      top = Float.max_float;
      right = -.Float.max_float;
      bottom = -.Float.max_float;
    }
  in
  Lui_store.iter_preorder ~root:id
    ~descend:(fun child ->
      Lui_paint.node_shown store child
      && (child = id
         || Lui_paint.unboxed store child
         || not (Lui_paint.clips (Lui_store.kind store child) store child)))
    store
    (fun child ->
      if
        child <> id
        && Lui_paint.node_shown store child
        && not (Lui_paint.unboxed store child)
      then begin
        let r : Lui_scene.rect = rect_of child in
        bounds.left <- Float.min bounds.left r.x;
        bounds.top <- Float.min bounds.top r.y;
        bounds.right <- Float.max bounds.right (r.x +. r.w);
        bounds.bottom <- Float.max bounds.bottom (r.y +. r.h)
      end);
  (bounds.left, bounds.top, bounds.right, bounds.bottom)

type config = {
  width : int;
  height : int;
  headless_frames : int option;
  drop_files : string list;
      (** [--drop-file PATH] repeat flag: synthetic OS file drops the
          headless driver injects on frame 1 (at the deepest target
          accepting the ["file:"] payload) — exercises the SDL_DROPFILE
          channel without a real OS drag. *)
  windows : int;
      (** [--windows N]: number of top-level windows the driver opens,
          each an independent surface (1–8). Default 1. *)
}

let default_config =
  { width = 960; height = 640; headless_frames = None; drop_files = [];
    windows = 1 }

let parse_args argv =
  let rec loop cfg = function
    | "--width" :: v :: tl ->
      (match int_of_string_opt v with
       | Some n when n > 0 -> loop { cfg with width = n } tl
       | _ -> Error ("invalid --width " ^ v))
    | "--height" :: v :: tl ->
      (match int_of_string_opt v with
       | Some n when n > 0 -> loop { cfg with height = n } tl
       | _ -> Error ("invalid --height " ^ v))
    | "--headless" :: v :: tl ->
      (match int_of_string_opt v with
       | Some n when n > 0 -> loop { cfg with headless_frames = Some n } tl
       | _ -> Error ("invalid --headless " ^ v))
    | "--drop-file" :: v :: tl ->
      loop { cfg with drop_files = v :: cfg.drop_files } tl
    | "--windows" :: v :: tl ->
      (match int_of_string_opt v with
       | Some n when n > 0 && n <= 8 -> loop { cfg with windows = n } tl
       | _ -> Error "invalid --windows (expected 1-8)")
    | ("--width" | "--height" | "--headless" | "--drop-file"
      | "--windows") :: [] ->
      Error "missing value for flag"
    | arg :: _ -> Error ("unknown argument " ^ arg)
    | [] -> Ok cfg
  in
  loop default_config argv

let fold_wait_ms ~ui_deadline_ms ~clock_delay_ms ~host_wants_frame ~now_ms =
  let wait = ui_deadline_ms -. now_ms in
  let wait =
    match clock_delay_ms with
    | None -> wait
    | Some delay -> Float.min wait delay
  in
  if host_wants_frame then Float.min wait 0. else wait

module Input = struct
  type key =
    | Return
    | Escape
    | Backspace
    | Delete
    | Tab
    | Space
    | Arrow_left
    | Arrow_right
    | Arrow_up
    | Arrow_down
    | Home
    | End
    | Page_up
    | Page_down
    | Other of int

  type mouse_button =
    | Left
    | Middle
    | Right
    | Other of int

  let button_to_int = function
    | Left -> 0
    | Middle -> 1
    | Right -> 2
    | Other n -> n

  type mods = {
    ctrl : bool;
    shift : bool;
    alt : bool;
    meta : bool;
  }

  let mods_none = { ctrl = false; shift = false; alt = false; meta = false }

  (* Same bitmask the web backend emits: 1 ctrl, 2 shift, 4 meta. The
     secondary-button bit 8 is set by the detail builder on right
     clicks, matching press_detail's modifiers field. *)
  let mods_to_int m =
    (if m.ctrl then 1 else 0)
    lor (if m.shift then 2 else 0)
    lor (if m.meta then 4 else 0)

  type t =
    | Move of float * float
    | Button_down of float * float * mouse_button * int * mods
    | Button_up of float * float * mouse_button * mods
    | Text_input of string
    | Text_editing of string * int * int
    | Caret of rect
    | Key_down of key * mods * bool
    | Paste of string
        (** clipboard text the driver hands to [Ui.handle] after a
            [Paste_request] action — keeps clipboard I/O out of this
            pure module *)
    | Resize of int * int
    | Wheel of float * float
        (** dx dy — SDL convention: +y scrolls content up *)
    | Wheel_mods of float * float * mods
        (** wheel deltas with the modifier state at dispatch — Shift
            turns the vertical delta horizontal *)
    | Drop_file of string
        (** OS file drop (SDL_DROPFILE). Lands at the last pointer
            position — SDL drop events carry no coordinates. The
            payload offered to matching drop targets is
            ["file:" ^ path], so [data-drop-accept="file:"] selects
            it. *)
    | Drop_text of string
        (** OS text drop (SDL_DROPTEXT); payload ["text:" ^ s]. *)
    | Quit_input

  (* SDL_Scancode integer constants, kept in this module (not the
     driver) so the table is unit-testable without SDL linked. *)
  let key_of_sdl_scancode = function
    | 40 | 88 -> Return (* return, keypad-enter *)
    | 41 -> Escape
    | 42 -> Backspace
    | 76 -> Delete
    | 43 -> Tab
    | 44 -> Space
    | 74 -> Home
    | 75 -> Page_up
    | 77 -> End
    | 78 -> Page_down
    | 80 -> Arrow_left
    | 79 -> Arrow_right
    | 81 -> Arrow_down
    | 82 -> Arrow_up
    | n -> Other n

  (* Inverse of the letter/digit half of the table above — used by
     host-side typeahead and the accelerator table, which match on
     characters rather than named keys. *)
  let char_of_scancode ?(shift = false) = function
    | n when n >= 4 && n <= 29 ->
      let c = Char.chr (Char.code 'a' + n - 4) in
      Some (if shift then Char.uppercase_ascii c else c)
    | n when n >= 30 && n <= 38 ->
      Some (Char.chr (Char.code '1' + n - 30))
    | 39 -> Some '0'
    | _ -> None

  (* SDL_BUTTON_* integer constants: 1 left, 2 middle, 3 right. *)
  let button_of_sdl = function
    | 1 -> Left
    | 2 -> Middle
    | 3 -> Right
    | n -> Other n

  (* Win32 virtual-key codes → the SDL-scancode numbering the rest of
     this module speaks. [Other] must mean the same thing on every
     platform: the accelerator table matches [Other] against SDL
     scancode values (A=4, C=6, V=25, X=27, Z=29) and typeahead goes
     through [char_of_scancode], so feeding raw VK codes (A=0x41)
     would make every letter shortcut unreachable on Windows. The
     table follows the positional (scancode-style) reading of VKs —
     same keys SDL's own Win32 backend maps the same way. *)
  let sdl_scancode_of_win32_vk = function
    | vk when vk >= 0x41 && vk <= 0x5A -> vk - 0x41 + 4   (* A-Z *)
    | 0x30 -> 39                                        (* 0 *)
    | vk when vk >= 0x31 && vk <= 0x39 -> vk - 0x31 + 30 (* 1-9 *)
    | 0x60 -> 98                                       (* numpad 0 *)
    | vk when vk >= 0x61 && vk <= 0x69 -> vk - 0x61 + 89 (* numpad 1-9 *)
    | 0x6A -> 85    (* VK_MULTIPLY → KP_MULTIPLY *)
    | 0x6B -> 87    (* VK_ADD → KP_PLUS *)
    | 0x6D -> 86    (* VK_SUBTRACT → KP_MINUS *)
    | 0x6E -> 99    (* VK_DECIMAL → KP_PERIOD *)
    | 0x6F -> 84    (* VK_DIVIDE → KP_DIVIDE *)
    | vk when vk >= 0x70 && vk <= 0x7B -> vk - 0x70 + 58  (* F1-F12 *)
    | vk when vk >= 0x7C && vk <= 0x87 -> vk - 0x7C + 104 (* F13-F24 *)
    | 0x10 -> 225   (* VK_SHIFT → LSHIFT *)
    | 0x11 -> 224   (* VK_CONTROL → LCTRL *)
    | 0x12 -> 226   (* VK_MENU → LALT *)
    | 0x14 -> 57    (* VK_CAPITAL → CAPSLOCK *)
    | 0x5B -> 227   (* VK_LWIN → LGUI *)
    | 0x5C -> 231   (* VK_RWIN → RGUI *)
    | 0x5D -> 101   (* VK_APPS → APPLICATION *)
    | 0x2C -> 70    (* VK_SNAPSHOT → PRINTSCREEN *)
    | 0x2D -> 73    (* VK_INSERT → INSERT *)
    | 0x13 -> 72    (* VK_PAUSE → PAUSE *)
    | 0x90 -> 83    (* VK_NUMLOCK → NUMLOCKCLEAR *)
    | 0x91 -> 71    (* VK_SCROLL → SCROLLLOCK *)
    | 0xA0 -> 225 | 0xA1 -> 229       (* L/R SHIFT *)
    | 0xA2 -> 224 | 0xA3 -> 228       (* L/R CONTROL *)
    | 0xA4 -> 226 | 0xA5 -> 230       (* L/R MENU (alt) *)
    | 0xBA -> 51    (* VK_OEM_1 → SEMICOLON *)
    | 0xBB -> 46    (* VK_OEM_PLUS → EQUALS *)
    | 0xBC -> 54    (* VK_OEM_COMMA → COMMA *)
    | 0xBD -> 45    (* VK_OEM_MINUS → MINUS *)
    | 0xBE -> 55    (* VK_OEM_PERIOD → PERIOD *)
    | 0xBF -> 56    (* VK_OEM_2 → SLASH *)
    | 0xC0 -> 53    (* VK_OEM_3 → GRAVE *)
    | 0xDB -> 47    (* VK_OEM_4 → LEFTBRACKET *)
    | 0xDC -> 49    (* VK_OEM_5 → BACKSLASH *)
    | 0xDD -> 48    (* VK_OEM_6 → RIGHTBRACKET *)
    | 0xDE -> 52    (* VK_OEM_7 → APOSTROPHE *)
    | n -> n

  (* Win32 virtual-key codes → keys in the same space
     [key_of_sdl_scancode] produces: named keys map to their variant,
     the rest become [Other] of the SDL scancode above. *)
  let key_of_win32_vk = function
    | 0x0D -> Return (* VK_RETURN — keypad-enter is the same VK *)
    | 0x1B -> Escape
    | 0x08 -> Backspace
    | 0x2E -> Delete
    | 0x09 -> Tab
    | 0x20 -> Space
    | 0x24 -> Home
    | 0x21 -> Page_up
    | 0x22 -> Page_down
    | 0x23 -> End
    | 0x25 -> Arrow_left
    | 0x27 -> Arrow_right
    | 0x26 -> Arrow_up
    | 0x28 -> Arrow_down
    | vk -> Other (sdl_scancode_of_win32_vk vk)
end

type action =
  | Dispatch of Lui_protocol.event
  | Resize_host of int * int
  | Focus_changed of int
  | Ime_rect of rect
  | Clipboard_write of string
  | Paste_request
  | Quit

module Rects = struct
  type t = (int, rect) Hashtbl.t

  let create () = Hashtbl.create 128
  let zero = rect 0. 0. 0. 0.
  let get t id = match Hashtbl.find_opt t id with Some r -> r | None -> zero
end

let kind_name = Lui_query.kind_name
let kind_of = Lui_query.kind_of

(* Enabled unless the prop explicitly says otherwise — mirrors the
   paint pipeline's disabled fold (BoolValue false or "false"). *)
let node_enabled = Lui_query.node_enabled
let pointer_enabled = Lui_query.pointer_enabled
let bool_prop = Lui_query.bool_prop
let string_prop = Lui_query.string_prop

(* The only properties dispatch admission consults. *)
let event_supported = Lui_query.event_supported

(* hit_path's per-node flag memo lives in Lui_query — a pure function
   of (store, revision) shared by pointer and drop paths. *)
let hit_path = Lui_query.hit_path
let hit = Lui_query.hit
module Layout = struct
  type measure = Lui_store.t -> int -> scale:float -> float * float

  let default_measure _store _id ~scale:_ = (0., 0.)

  (* Props arrive as IntValue for frame props (see apply_universal);
     accept FloatValue and "Npx"-style strings too. *)
  let parse_len s =
    let n = String.length s in
    let stop =
      let rec find i =
        if i >= n then n
        else
          match s.[i] with
          | '0' .. '9' | '.' | '-' | '+' -> find (i + 1)
          | _ -> i
      in
      find 0
    in
    if stop = 0 then None
    else
      try Some (float_of_string (String.sub s 0 stop))
      with _ -> None

  let len_prop store id name ~scale =
    match Lui_store.prop store id name with
    | Some (FloatValue f) -> Some (f *. scale)
    | Some (IntValue i) -> Some (float i *. scale)
    | Some (StringValue s) ->
      Option.map (fun v -> v *. scale) (parse_len s)
    | _ -> None

  type axis = Vertical | Horizontal

  let direction store id =
    match Lui_store.kind store id with
    | "row" -> Horizontal
    | _ -> Vertical

  let pad_axis store id ~scale axis =
    let uniform =
      Option.value ~default:0. (len_prop store id "padding" ~scale)
    in
    let name =
      match axis with
      | Vertical -> "padding-vertical"
      | Horizontal -> "padding-horizontal"
    in
    let axis_padding = Option.value ~default:uniform (len_prop store id name ~scale) in
    let before, after = match axis with
      | Vertical -> "padding-top", "padding-bottom"
      | Horizontal -> "padding-left", "padding-right"
    in
    (Option.value ~default:axis_padding (len_prop store id before ~scale),
     Option.value ~default:axis_padding (len_prop store id after ~scale))

  let gap_px store id ~scale =
    Option.value ~default:0. (len_prop store id "gap" ~scale)

  let grow_weight store id =
    match Lui_store.float_prop store id "grow" with
    | Some w when w > 0. -> w
    | _ ->
      (* A bare spacer always absorbs free space. *)
      if Lui_store.kind store id = "spacer" then 1. else 0.

  (* Logical-pixel default leaf heights; width defaults to "fill". *)
  let leaf_height = function
    | "button" | "toggle-button" | "text-field" | "secure-field"
    | "input" | "search-field" -> 32.
    | "textarea" -> 64.
    | "divider" -> 1.
    | "progress" -> 6.
    | "checkbox" | "switch" | "radio" -> 22.
    | "slider" | "number-stepper" -> 24.
    | "image" | "file-image" -> 64.
    | "spacer" -> 8.
    | "icon" -> 20.
    | _ -> 24.

  let leaf_extent store id ~scale =
    (0., leaf_height (Lui_store.kind store id) *. scale)

  let rec natural_main store measure scale dir id =
    let prop_name =
      match dir with Vertical -> "height" | Horizontal -> "width"
    in
    match len_prop store id prop_name ~scale with
    | Some v -> v
    | None ->
      (match Lui_store.child_ids store id with
       | [] ->
         (* Leaf: ask the text engine first, fall back to the table. *)
         let mw, mh = measure store id ~scale in
         let dw, dh = leaf_extent store id ~scale in
         (match dir with
          | Vertical -> if mh > 0. then mh else dh
          | Horizontal -> if mw > 0. then mw else max dw 24.)
       | children ->
         let before, after = pad_axis store id ~scale dir in
         let pm = before +. after in
         let gap = gap_px store id ~scale in
         let n = List.length children in
         let sum =
           List.fold_left
             (fun acc c -> acc +. natural_main store measure scale dir c)
             0. children
         in
         pm +. sum +. gap *. float (max 0 (n - 1)))

  let cross_extent store id ~scale dir avail =
    let name =
      match dir with Vertical -> "width" | Horizontal -> "height"
    in
    match len_prop store id name ~scale with
    | Some v -> min v avail
    | None -> avail

  let rec layout_node store measure scale rects id (r : rect) =
    (* Pixel-snapping contract: stored geometry is edge-snapped once at
       production so the hit-test mirror, scroll extents, clip and
       caret share the rasterizer's device-pixel edges. Children lay
       out inside the snapped box. *)
    let r = rect_snap r in
    Hashtbl.replace rects id r;
    match Lui_store.child_ids store id with
    | [] -> ()
    | children ->
      let dir = direction store id in
      let gap = gap_px store id ~scale in
      let pm, pm_end = pad_axis store id ~scale dir in
      let pc, pc_end =
        pad_axis store id ~scale
          (match dir with Vertical -> Horizontal | Horizontal -> Vertical)
      in
      let cx, cy, cw, ch =
        match dir with
        | Vertical ->
          ( r.x +. pc, r.y +. pm,
            max 0. (r.w -. pc -. pc_end), max 0. (r.h -. pm -. pm_end) )
        | Horizontal ->
          ( r.x +. pm, r.y +. pc,
            max 0. (r.w -. pm -. pm_end), max 0. (r.h -. pc -. pc_end) )
      in
      let n = List.length children in
      let entries =
        List.map
          (fun c ->
             let w = grow_weight store c in
             ( c, w,
               if w > 0. then 0.
               else natural_main store measure scale dir c ))
          children
      in
      let fixed =
        List.fold_left (fun a (_, _, s) -> a +. s) 0. entries
      in
      let grow_total =
        List.fold_left (fun a (_, w, _) -> a +. w) 0. entries
      in
      let main = match dir with Vertical -> ch | Horizontal -> cw in
      let leftover =
        max 0. (main -. fixed -. (gap *. float (max 0 (n - 1))))
      in
      let start = match dir with Vertical -> cy | Horizontal -> cx in
      ignore
        (List.fold_left
           (fun pos (c, w, s) ->
              let m =
                if w > 0. && grow_total > 0. then
                  leftover *. w /. grow_total
                else s
              in
              let child_r =
                match dir with
                | Vertical ->
                  rect cx pos (cross_extent store c ~scale dir cw) m
                | Horizontal ->
                  rect pos cy m (cross_extent store c ~scale dir ch)
              in
              layout_node store measure scale rects c child_r;
              pos +. m +. gap)
           start entries)

  let refresh store rects ~width ~height ~scale ~measure =
    Hashtbl.reset rects;
    let w = float width *. scale and h = float height *. scale in
    List.iter
      (fun id -> layout_node store measure scale rects id (rect 0. 0. w h))
      (Lui_store.root_ids store)
end

module Ui = struct
  (* Interaction runtime composed out of the platform-neutral
     machines in the lui_input library. Each subsystem — pointer
     tracking, focus/autofocus, the editable text session, the
     static-text selection, list highlight/typeahead, scroll offsets
     and visible-range reports, drag & drop, overlays and menus —
     is a pure state machine: an input goes in, a next state plus
     intents comes out. This record is the composer: it owns the
     machine states and the driver-wired hooks, sequences the
     machines for each input and performs the intents they return
     (dispatches, focus moves, scroll ops, store mirrors, repaints). *)

  type caret_ops = {
    c_before : int -> int;
    c_after : int -> int;
    c_up : int -> int;
    c_down : int -> int;
    c_rect : int -> float * float * float;
  }

  type textarea_snapshot = {
    text : string;
    selection : Lui_event_payloads.selection;
  }

  type textarea_edit_source = [ `Typing | `Paste | `Composition ]

  type textarea_proposal = {
    previous_text : string;
    edit : Lui_event_payloads.edit option;
    selection : Lui_event_payloads.selection;
    source : textarea_edit_source;
  }

  type textarea_controller = {
    snapshot : unit -> textarea_snapshot;
    propose : textarea_proposal -> unit;
    focus_changed : bool -> unit;
    key_down : Input.key -> Input.mods -> repeat:bool -> bool;
  }

  type textarea_registration = {
    leaf : Lui_store.node;
    controller : textarea_controller;
  }

  (* Layout-engine forwards for virtual-list math: item counts,
     content-space item rects (mounted or not), key → index lookup
     and the last fed viewport — the pieces scroll-target,
     visible-range and reveal logic need on logical items. The
     record is defined in {!Lui_scroll} — the machine that consumes
     it — and re-exported here for the drivers that install it. *)
  type vlist_hook = Lui_scroll.vlist = {
    vh_count : int -> int option;
    vh_item : int -> index:int -> rect option;
    vh_index_of_key : int -> string -> int option;
    vh_view : int -> (float * float) option;
  }

  type toast_timer = { duration : int; deadline : float option; fired : bool }

  type t = {
    mutable scale : float;
    mutable dirty : bool;
    mutable sync_rev : int;    (* last synced Lui_store.revision *)
    mutable sync_menu : int;   (* open_menu as of last sync *)
    mutable rects_epoch : int;
    mutable sync_scroll_epoch : int;
    mutable sync_rects_epoch : int;
    mutable measure : Lui_store.t -> int -> string -> float * float;
    mutable hit_text :
      (Lui_store.t -> int -> string -> lx:float -> ly:float ->
       lw:float -> lh:float -> int) option;
    mutable caret_ops :
      (Lui_store.t -> int -> string -> lw:float -> lh:float ->
       caret_ops) option;
    mutable content_rect : int -> rect;
    mutable presented_rect : int -> rect option;
    mutable presented_frame : int -> Lui_paint.frame option;
    mutable fit_child_hidden : int -> bool;
    mutable frame_at_scroll :
      scrollport:int -> x:float -> y:float -> int -> Lui_paint.frame option;
    mutable reveal_below_sticky : scrollport:int -> x:float -> y:float -> int -> float;
    (* Layout engine forwards for virtual-list math, consumed by the
       scroll machine through {!senv}. *)
    mutable vlist_hook : Lui_scroll.vlist option;
    (* composed machine states — see platform/native/lui_input *)
    mutable pointer : Lui_pointer.state;
    mutable focus : Lui_focus.state;
    mutable blur_actions : action list;
    mutable session : Lui_text_input.state;
    textareas : (int, textarea_registration) Hashtbl.t;
    mutable selection : Lui_selection.state;
    mutable gesture : Lui_gesture.state;
    mutable scroll : Lui_scroll.state;
    mutable scroll_clock_ms : float;
    (* Burst-scoped wheel hit memo: high-frequency wheel input re-walks the
       tree per event only to find the same scroll target under a stationary
       pointer. The target is locked like a native scroll gesture and
       re-resolved after the burst pauses. *)
    mutable wheel_hit : (float * float * int * float * int list) option;
    scrollbar_deadlines : (int, float) Hashtbl.t;
    toast_timers : (int, toast_timer) Hashtbl.t;
    mutable toast_rev : int;
    mutable drag : Lui_drag.state;
    mutable overlay : Lui_overlay.state;
    mutable tooltip_open : int;
    mutable tooltip_candidate : int;
    mutable tooltip_show_deadline : float;
    mutable tooltip_hide_deadline : float;
    mutable tooltip_warm_until : float;
    mutable tooltip_origin_focus : bool;
    mutable tooltip_layout_dirty : bool;
    tooltip_direct_index : (int, int) Hashtbl.t;
    tooltip_explicit_index : (int, int) Hashtbl.t;
    mutable tooltip_scan_rev : int;
    mutable menu_scope : int;
    mutable menu_lineage : (int * int * int) list;
    mutable menu_typeahead_deadline : float;
    mutable menu_reveal : int; (* Initial highlight waiting for layout geometry. *)
    mutable menu_picker : int;
    mutable pending_picker : (int * Input.key) option;
    mutable keyboard_input : bool;
    mutable cocoa_text_keys : bool;
    mutable overlay_edit : Lui_text_input.state option;
    (* Space activation may dispose the menu before its text commit arrives. *)
    mutable suppress_space_commit : bool;
    (* Shift+Enter navigation may consume the platform newline commit that
       follows the key event. *)
    mutable suppress_return_commit : bool;
    (* A fresh keydown ends the previous hold. Keep the originating keys
       across focus changes so their repeats cannot activate a new target. *)
    mutable held_text_activation_keys : Input.key list;
    (* Paint-hint channels for the retained fragment pass: scroll
       containers whose offset moved this frame (their whole subtree
       re-derives — ops embed shifted rects), containers whose
       scrollable range changed (thumb metrics only), and the
       interaction snapshot the last hints diff ran against. *)
    scrolled : (int, unit) Hashtbl.t;
    scroll_metrics : (int, unit) Hashtbl.t;
    mutable paint_snap : snap;
  }

  and snap = {
    ps_hovered : int;
    ps_pressed : int;
    ps_focused : int;
    ps_drop_target : int;
    ps_drag_src : int;
    ps_hl : int;
    ps_menu : int;
    ps_caret : int;
    ps_anchor : int;
    ps_sel_text : (int * int * int * int) option;
    ps_marked : string;
    ps_shadow : string;
    ps_focus_vis : bool;
  }

  let create () =
    { scale = 1.; dirty = true; sync_rev = -1; sync_menu = -1;
      rects_epoch = 0; sync_scroll_epoch = -1; sync_rects_epoch = -1;
      measure =
        (fun _store _id s -> (8. *. float (String.length s), 16.));
      hit_text = None; caret_ops = None;
      content_rect = (fun _ -> rect 0. 0. 0. 0.);
      presented_rect = (fun _ -> None);
      presented_frame = (fun _ -> None);
      fit_child_hidden = (fun _ -> false);
      frame_at_scroll = (fun ~scrollport:_ ~x:_ ~y:_ _ -> None);
      reveal_below_sticky = (fun ~scrollport:_ ~x:_ ~y _ -> y);
      vlist_hook = None;
      pointer = Lui_pointer.initial;
      focus = Lui_focus.initial;
      blur_actions = [];
      session = Lui_text_input.initial;
      textareas = Hashtbl.create 4;
      selection = Lui_selection.initial;
      gesture = Lui_gesture.initial;
      scroll = Lui_scroll.initial;
      scroll_clock_ms = 0.;
      wheel_hit = None;
      scrollbar_deadlines = Hashtbl.create 8;
      toast_timers = Hashtbl.create 4;
      toast_rev = -1;
      drag = Lui_drag.initial;
      overlay = Lui_overlay.initial;
      tooltip_open = 0; tooltip_candidate = 0;
      tooltip_show_deadline = 0.; tooltip_hide_deadline = 0.;
      tooltip_warm_until = 0.; tooltip_origin_focus = false;
      tooltip_layout_dirty = false;
      tooltip_direct_index = Hashtbl.create 8;
      tooltip_explicit_index = Hashtbl.create 8; tooltip_scan_rev = -1;
      menu_scope = 0; menu_lineage = []; menu_typeahead_deadline = 0.; menu_reveal = 0; menu_picker = 0; pending_picker = None;
      suppress_space_commit = false; suppress_return_commit = false;
      held_text_activation_keys = []; keyboard_input = true;
      cocoa_text_keys = false; overlay_edit = None;
      scrolled = Hashtbl.create 8;
      scroll_metrics = Hashtbl.create 8;
      paint_snap =
        { ps_hovered = 0; ps_pressed = 0; ps_focused = 0;
          ps_drop_target = 0; ps_drag_src = 0; ps_hl = 0; ps_menu = 0;
          ps_caret = 0; ps_anchor = 0; ps_sel_text = None;
          ps_marked = ""; ps_shadow = ""; ps_focus_vis = false } }

  let set_scale t s = t.scale <- s
  let set_cocoa_text_keys t enabled = t.cocoa_text_keys <- enabled
  let set_measure t f = t.measure <- f
  let set_hit_text t f = t.hit_text <- Some f
  let set_caret_ops t f = t.caret_ops <- Some f
  let notify_layout t = t.rects_epoch <- t.rects_epoch + 1
  let set_content_rect t f = t.content_rect <- f
  let set_presented_rect t ~frame
      ?(frame_at_scroll = fun ~scrollport:_ ~x:_ ~y:_ _ -> None)
      ?(reveal_below_sticky = fun ~scrollport:_ ~x:_ ~y _ -> y)
      ?(fit_child_hidden = fun _ -> false) f =
    t.presented_rect <- f;
    t.presented_frame <- frame;
    t.frame_at_scroll <- frame_at_scroll;
    t.reveal_below_sticky <- reveal_below_sticky;
    t.fit_child_hidden <- fit_child_hidden

  (* Host-side synchronization for platform-owned editor surfaces: an
     application that owns an authoritative selection can project it into
     the focused editable without manufacturing synthetic key input. This
     does not dispatch SelectionChanged back to the application; the
     application is the source of the projection. *)
  let set_text_selection t store ~anchor ~caret =
    let id = Lui_focus.focused t.focus in
    if Lui_text_input.editable store id then begin
      let next = Lui_text_input.force_selection t.session ~anchor ~caret in
      if
        Lui_text_input.caret next <> Lui_text_input.caret t.session
        || Lui_text_input.anchor next <> Lui_text_input.anchor t.session
      then begin
        t.session <- next;
        t.dirty <- true
      end
    end

  let set_vlist_hook t h = t.vlist_hook <- h

  (* ---- state accessors -------------------------------------------- *)

  let hovered t = Lui_pointer.hovered t.pointer
  let pressed t = Lui_pointer.pressed t.pointer
  let focused t = Lui_focus.focused t.focus
  let keyboard_input t = t.keyboard_input
  let caret t = Lui_text_input.caret t.session
  let shadow t = Lui_text_input.text t.session
  let ime t = Lui_text_input.ime t.session
  let marked t = Lui_text_input.marked t.session

  (* (session id, host-local edit revision, adopted model
     revision) of the active text session — observability for the
     edit protocol. *)
  let text_revisions t =
    (Lui_text_input.session_id t.session,
     Lui_text_input.local_revision t.session,
     Lui_text_input.model_revision t.session)
  let sel_anchor t = Lui_text_input.anchor t.session

  let textarea t store node =
    match Hashtbl.find_opt t.textareas node with
    | Some { leaf; controller }
      when Option.exists (fun current -> current == leaf) (Lui_store.find_opt store node) ->
      Some controller
    | _ -> None

  let sync_textarea t store ~node =
    match textarea t store node with
    | Some controller ->
      let { text; selection = { anchor; head } } = controller.snapshot () in
      if node = focused t then begin
        if text <> shadow t || anchor <> sel_anchor t || head <> caret t then
          t.dirty <- true;
        t.session <- Lui_text_input.adopt_controlled t.session ~text ~anchor ~head
      end;
      if text <> Lui_query.text_of store node then begin
        Lui_store.apply_op store (SetProp (node, TextValue, StringValue text));
        t.dirty <- true
      end
    | _ -> ()

  let unregister_textarea t store ~node registration =
    match Hashtbl.find_opt t.textareas node with
    | Some current when current == registration ->
      Hashtbl.remove t.textareas node;
      if node = focused t then begin
        t.session <-
          if Option.exists (fun leaf -> leaf == registration.leaf) (Lui_store.find_opt store node)
          then Lui_text_input.release_control t.session
          else Lui_text_input.attach t.session ~node ~text:(Lui_query.text_of store node);
        t.dirty <- true;
        registration.controller.focus_changed false
      end
    | _ -> ()

  let register_textarea t store ~node controller =
    let leaf =
      match Lui_store.find_opt store node with
      | Some leaf when Lui_store.node_kind leaf = "textarea" -> leaf
      | _ -> invalid_arg "register_textarea: expected a mounted textarea"
    in
    Option.iter
      (fun registration ->
        if registration.leaf == leaf then
          invalid_arg "register_textarea: node already has a controller";
        unregister_textarea t store ~node registration)
      (Hashtbl.find_opt t.textareas node);
    let registration = { leaf; controller } in
    Hashtbl.add t.textareas node registration;
    if node = focused t then controller.focus_changed true;
    sync_textarea t store ~node;
    fun () -> unregister_textarea t store ~node registration

  let sel_text t = Lui_selection.text t.selection
  let focus_visible t = Lui_focus.kbd_visible t.focus
  let hl_item t = Lui_gesture.hl t.gesture
  let typeahead t = Lui_gesture.typeahead t.gesture
  let last_drop t = Lui_drag.last_drop t.drag
  let drag_active t = Lui_drag.active t.drag
  let overlay_top t = Lui_overlay.top t.overlay
  let open_menu t = Lui_overlay.open_menu t.overlay
  let pointer t = Lui_pointer.position t.pointer

  (* Anchored tooltips are host-owned overlays: the declarative node stays
     in the tree, but only the interaction runtime decides when it is
     visible. The web backend uses the same contract — an anchored tooltip
     without an open interaction must not paint at all. *)
  let anchored_tooltip store id =
    kind_name store id = "tooltip"
    && Lui_store.string_prop store id "anchor" <> None

  let tooltip_owner store id =
    match Lui_store.string_prop store id "anchor-target" with
    | Some identifier -> Lui_store.find_identifier store identifier
    | None -> Lui_store.parent store id

  let direct_child_before store parent a b =
    let rec scan = function
      | [] -> false
      | id :: _ when id = a -> true
      | id :: _ when id = b -> false
      | _ :: rest -> scan rest
    in
    scan (Lui_store.child_ids store parent)

  let refresh_tooltip_index t store =
    let rev = Lui_store.layout_rev store in
    if t.tooltip_scan_rev <> rev then begin
      Hashtbl.reset t.tooltip_direct_index;
      Hashtbl.reset t.tooltip_explicit_index;
      Lui_store.iter_tooltips store (fun id ->
        if anchored_tooltip store id then
          match Lui_store.string_prop store id "anchor-target" with
          | Some identifier -> (
            match Lui_store.find_identifier store identifier with
            | Some owner ->
              if not (Hashtbl.mem t.tooltip_explicit_index owner) then
                Hashtbl.replace t.tooltip_explicit_index owner id
            | None -> ())
          | None -> (
            match Lui_store.parent store id with
            | Some owner -> (
              match Hashtbl.find_opt t.tooltip_direct_index owner with
              | None -> Hashtbl.replace t.tooltip_direct_index owner id
              | Some existing ->
                if direct_child_before store owner id existing then
                  Hashtbl.replace t.tooltip_direct_index owner id)
            | None -> ()));
      t.tooltip_scan_rev <- rev
    end

  let tooltip_owner_hit t id =
    match Hashtbl.find_opt t.tooltip_direct_index id with
    | Some _ as tip -> tip
    | None -> Hashtbl.find_opt t.tooltip_explicit_index id

  let tooltip_in_path t store path =
    refresh_tooltip_index t store;
    let found = ref None in
    List.iter
      (fun id ->
        if !found = None then
          match tooltip_owner_hit t id with
          | Some _ as tip -> found := tip
          | None -> ())
      path;
    !found

  let rec tooltip_at_or_above t store id =
    if id = 0 then None
    else begin
      refresh_tooltip_index t store;
      match tooltip_owner_hit t id with
      | Some _ as tip -> tip
      | None -> tooltip_at_or_above t store
          (Option.value ~default:0 (Lui_store.parent store id))
    end

  let tooltip_valid store id =
    anchored_tooltip store id && tooltip_owner store id <> None

  let set_tooltip_open t id =
    if t.tooltip_open <> id then begin
      t.tooltip_open <- id;
      t.tooltip_layout_dirty <- true;
      t.dirty <- true
    end

  let open_tooltip_now t id ~origin_focus =
    set_tooltip_open t id;
    t.tooltip_candidate <- 0;
    t.tooltip_show_deadline <- 0.;
    t.tooltip_hide_deadline <- 0.;
    t.tooltip_origin_focus <- origin_focus

  let close_tooltip_now t ~warm =
    if t.tooltip_open <> 0 then begin
      set_tooltip_open t 0;
      if warm then t.tooltip_warm_until <- t.scroll_clock_ms +. 400.
    end;
    t.tooltip_candidate <- 0;
    t.tooltip_show_deadline <- 0.;
    t.tooltip_hide_deadline <- 0.;
    t.tooltip_origin_focus <- false

  let note_tooltip_path t store path =
    let now = t.scroll_clock_ms in
    match tooltip_in_path t store path with
    | Some tip ->
      if tip = t.tooltip_open then begin
        t.tooltip_hide_deadline <- 0.;
        t.tooltip_origin_focus <- false
      end else if tip <> t.tooltip_candidate then begin
        if t.tooltip_open <> 0 then close_tooltip_now t ~warm:true;
        t.tooltip_candidate <- tip;
        let delay =
          if now < t.tooltip_warm_until then 0
          else Option.value ~default:600
            (Lui_store.int_prop store tip "tooltip-delay")
        in
        t.tooltip_show_deadline <- now +. float delay;
        if delay = 0 then open_tooltip_now t tip ~origin_focus:false
      end
    | None ->
      t.tooltip_candidate <- 0;
      t.tooltip_show_deadline <- 0.;
      if t.tooltip_open <> 0 && not t.tooltip_origin_focus then begin
        t.tooltip_hide_deadline <- now +. 50.;
        if t.tooltip_warm_until < now +. 450. then
          t.tooltip_warm_until <- now +. 450.
      end

  let note_tooltip_focus t store id ~kbd =
    let tip =
      if kbd && id <> 0 then tooltip_at_or_above t store id else None
    in
    match tip with
    | Some tip -> open_tooltip_now t tip ~origin_focus:true
    | None ->
      if t.tooltip_open <> 0 && t.tooltip_origin_focus then begin
        let owner = tooltip_owner store t.tooltip_open in
        let pointer_inside =
          match owner with
          | Some owner ->
            let hovered = Lui_pointer.hovered t.pointer in
            hovered <> 0
            && (hovered = owner || Lui_query.is_desc store hovered owner)
          | None -> false
        in
        if not pointer_inside then close_tooltip_now t ~warm:false
      end

  let validate_tooltip_store t store =
    if t.tooltip_candidate <> 0 && not (tooltip_valid store t.tooltip_candidate) then begin
      t.tooltip_candidate <- 0;
      t.tooltip_show_deadline <- 0.
    end;
    if t.tooltip_open <> 0 && not (tooltip_valid store t.tooltip_open) then
      close_tooltip_now t ~warm:false

  let hidden t store id =
    Lui_overlay.hidden store t.overlay id
    || (anchored_tooltip store id && id <> t.tooltip_open)

  let scrollable = Lui_scroll.scrollable

  (* Scroll axes: y is the established vertical path; x adds
     horizontal range for wheel-x / shift+wheel and horizontal
     reveal. *)
  type axis = X | Y

  let conv_axis = function X -> Lui_scroll.X | Y -> Lui_scroll.Y
  (* Retained callbacks read the current state when supplied an id. *)
  let scroll_offset t id = Lui_scroll.offset t.scroll Lui_scroll.Y id
  let scroll_epoch t = Lui_scroll.epoch t.scroll
  let scroll_cap t id = Lui_scroll.cap t.scroll Lui_scroll.Y id
  let scroll_offset_x t id = Lui_scroll.offset t.scroll Lui_scroll.X id
  let scroll_cap_x t id = Lui_scroll.cap t.scroll Lui_scroll.X id

  let anchor_shift t store id =
    let rec collect current x y =
      if Lui_store.string_prop_equal store current "position" "fixed" then (-.x,-.y)
      else match Lui_store.parent store current with
        | None -> (-.x,-.y)
        | Some ancestor -> collect ancestor
            (x +. scroll_offset_x t ancestor) (y +. scroll_offset t ancestor) in
    collect id 0. 0.


  let tick_scrollbars t ~now_ms =
    if not (Float.is_finite now_ms) || now_ms < t.scroll_clock_ms then
      invalid_arg "Scrollbar clock must be monotonic";
    t.scroll_clock_ms <- now_ms;
    if t.menu_typeahead_deadline > 0. && now_ms >= t.menu_typeahead_deadline then begin
      t.menu_typeahead_deadline <- 0.;
      if t.menu_scope <> 0 then t.gesture <- Lui_gesture.reset_typeahead t.gesture
    end;
    if t.tooltip_candidate <> 0 && t.tooltip_show_deadline > 0.
       && now_ms >= t.tooltip_show_deadline then
      open_tooltip_now t t.tooltip_candidate ~origin_focus:false;
    if t.tooltip_open <> 0 && t.tooltip_hide_deadline > 0.
       && now_ms >= t.tooltip_hide_deadline then
      close_tooltip_now t ~warm:true;
    if Hashtbl.length t.scrollbar_deadlines > 0 then
    Hashtbl.filter_map_inplace (fun id deadline ->
      if deadline > now_ms then Some deadline
      else begin
        Hashtbl.replace t.scroll_metrics id ();
        t.dirty <- true;
        None
      end) t.scrollbar_deadlines

  let scrollbar_visible t id = Hashtbl.mem t.scrollbar_deadlines id

  let rec toast_ancestor store id =
    if id = 0 then None
    else if kind_name store id = "toast" then Some id
    else Option.bind (Lui_store.parent store id) (toast_ancestor store)

  let tick_toasts ?(pointer_in_window = true) t store ~now_ms =
    let active id =
      kind_name store id = "toast" && Lui_focus.chain_visible store id
      && not (Lui_store.inert_in_chain store id) in
    let duration id =
      Option.value ~default:5000 (Lui_store.int_prop store id "duration") in
    Hashtbl.filter_map_inplace (fun id timer ->
      if active id && duration id = timer.duration then Some timer else None)
      t.toast_timers;
    if not (Lui_store.has_toasts store) then []
    else begin
    let hovered_toast =
      if pointer_in_window then toast_ancestor store (hovered t) else None
    and focused_toast = toast_ancestor store (Lui_focus.focused t.focus) in
    let actions = ref [] in
    Lui_store.iter_toasts store (fun id ->
      let duration = duration id in
      if duration > 0 && active id then begin
        let timer = Option.value (Hashtbl.find_opt t.toast_timers id)
            ~default:{ duration; deadline = None; fired = false } in
        let timer =
          if timer.fired then timer
          else if hovered_toast = Some id || focused_toast = Some id then
            {timer with deadline = None}
          else match timer.deadline with
            | None -> {timer with deadline = Some (now_ms +. float duration)}
            | Some deadline when now_ms >= deadline ->
                actions := Dispatch (Dismiss id) :: !actions;
                {timer with deadline = None; fired = true}
            | Some _ -> timer
        in
        Hashtbl.replace t.toast_timers id timer
      end);
    List.rev !actions
    end

  let next_input_deadline t =
    let initial =
      if t.menu_typeahead_deadline > 0. then t.menu_typeahead_deadline
      else Float.infinity in
    let initial =
      if t.tooltip_candidate <> 0 && t.tooltip_show_deadline > 0. then
        Float.min initial t.tooltip_show_deadline
      else initial in
    let initial =
      if t.tooltip_open <> 0 && t.tooltip_hide_deadline > 0. then
        Float.min initial t.tooltip_hide_deadline
      else initial in
    let initial = Hashtbl.fold (fun _ deadline next -> Float.min deadline next)
        t.scrollbar_deadlines initial in
    Hashtbl.fold (fun _ timer next ->
      match timer.deadline with None -> next | Some deadline -> Float.min deadline next)
      t.toast_timers initial

  (* Install the next scroll state, recording which containers'
     offsets moved (a moved offset shifts every descendant rect, so
     the subtree re-derives) and which caps changed (thumb metrics
     only) for the paint-hint channel. *)
  let set_scroll t (s' : Lui_scroll.state) =
    let module M = Lui_scroll.IdMap in
    let prev : Lui_scroll.state = t.scroll in
    let show id = Hashtbl.replace t.scrollbar_deadlines id (t.scroll_clock_ms +. 800.) in
    M.iter
      (fun id o ->
        if Lui_scroll.offset s' Y id <> o then
          (show id; Hashtbl.replace t.scrolled id ()))
      prev.off;
    M.iter
      (fun id o ->
        if Lui_scroll.offset prev Y id <> o then
          (show id; Hashtbl.replace t.scrolled id ()))
      s'.off;
    M.iter
      (fun id o ->
        if Lui_scroll.offset s' X id <> o then
          (show id; Hashtbl.replace t.scrolled id ()))
      prev.off_x;
    M.iter
      (fun id o ->
        if Lui_scroll.offset prev X id <> o then
          (show id; Hashtbl.replace t.scrolled id ()))
      s'.off_x;
    M.iter
      (fun id c ->
        if Lui_scroll.cap s' Y id <> c then
          Hashtbl.replace t.scroll_metrics id ())
      prev.cap;
    M.iter
      (fun id c ->
        if Lui_scroll.cap prev Y id <> c then
          Hashtbl.replace t.scroll_metrics id ())
      s'.cap;
    M.iter
      (fun id c ->
        if Lui_scroll.cap s' X id <> c then
          Hashtbl.replace t.scroll_metrics id ())
      prev.cap_x;
    M.iter
      (fun id c ->
        if Lui_scroll.cap prev X id <> c then
          Hashtbl.replace t.scroll_metrics id ())
      s'.cap_x;
    t.scroll <- s'

  let set_scroll_cap_axis t axis id cap =
    (* Snapped-geometry contract: the scrollable range lives on the
       same device-pixel edges as the rects it derives from — a
       fractional remainder rounds out instead of becoming phantom
       scroll range. *)
    let cap = Float.max 0. (Lui_scene.snap cap) in
    let s', m = Lui_scroll.set_cap t.scroll axis id cap in
    set_scroll t s';
    (* a clamped offset repaints — the intent can only be Repaint *)
    if m <> [] then t.dirty <- true

  let set_scroll_cap t = set_scroll_cap_axis t Lui_scroll.Y
  let set_scroll_cap_x t = set_scroll_cap_axis t Lui_scroll.X

  (* ---- driver hooks packaged for the machines ----------------------- *)

  (* The caret model's record is the same shape under a different
     owner — it converts field by field. *)
  let hooks t : Lui_query.text_hooks =
    { Lui_query.measure = t.measure;
      hit_text = t.hit_text;
      caret_ops =
        (match t.caret_ops with
         | Some f ->
           Some
             (fun store id s ~lw ~lh ->
                let o = f store id s ~lw ~lh in
                { Lui_query.c_before = o.c_before;
                  c_after = o.c_after; c_up = o.c_up;
                  c_down = o.c_down; c_rect = o.c_rect })
         | None -> None);
      scale = t.scale }

  let senv t : Lui_scroll.env =
    { Lui_scroll.content_rect = t.content_rect;
      rects_epoch = t.rects_epoch;
      vlist = t.vlist_hook }

  let scroll_show_state ?within t store id =
    Lui_scroll.scroll_show ?within ~presented_rect:t.presented_rect
      ~presented_frame:t.presented_frame ~frame_at_scroll:t.frame_at_scroll
      ~reveal_below_sticky:t.reveal_below_sticky
      (senv t) store t.scroll id

  (* The public [Input] vocabulary predates the machines' own event
     types — identical shapes, so the boundary converts. *)
  let conv_key : Input.key -> Lui_input.key = function
    | Input.Return -> Lui_input.Return
    | Input.Escape -> Lui_input.Escape
    | Input.Backspace -> Lui_input.Backspace
    | Input.Delete -> Lui_input.Delete
    | Input.Tab -> Lui_input.Tab
    | Input.Space -> Lui_input.Space
    | Input.Arrow_left -> Lui_input.Arrow_left
    | Input.Arrow_right -> Lui_input.Arrow_right
    | Input.Arrow_up -> Lui_input.Arrow_up
    | Input.Arrow_down -> Lui_input.Arrow_down
    | Input.Home -> Lui_input.Home
    | Input.End -> Lui_input.End
    | Input.Page_up -> Lui_input.Page_up
    | Input.Page_down -> Lui_input.Page_down
    | Input.Other n -> Lui_input.Other n

  let conv_mods (m : Input.mods) : Lui_input.mods =
    { Lui_input.ctrl = m.Input.ctrl; shift = m.Input.shift;
      alt = m.Input.alt; meta = m.Input.meta }


  let detail_of store id x y mods button =
    Lui_query.detail_of store id x y (conv_mods mods) button

  (* Every focus move flows through here: the focus machine records
     it, the text session re-attaches to the node's prop (its live
     composition cancels silently — marked text was never
     dispatched, so local rollback is the whole of it), and the
     static selection and editable undo reset — those are owned by
     the focused node. Callers emit [Focus_changed] when it moved. *)
  let take_blur_actions t store =
    match t.blur_actions with
    | [] -> []
    | actions ->
      t.blur_actions <- [];
      List.filter (function
        | Dispatch (Submit id) -> bool_prop store id "submit-on-blur"
            && Lui_query.node_enabled store id && Lui_focus.chain_visible store id
            && event_supported store id (Submit id)
        | _ -> false) (List.rev actions)

  let focus_move ?(kbd = false) t store id =
    let moved = id <> Lui_focus.focused t.focus in
    let kbd_was = Lui_focus.kbd_visible t.focus in
    let previous = Lui_focus.focused t.focus in
    if moved && bool_prop store previous "submit-on-blur"
       && not (Lui_text_input.composing t.session)
       && Lui_query.node_enabled store previous && Lui_focus.chain_visible store previous
       && event_supported store previous (Submit previous) then
      t.blur_actions <- Dispatch (Submit previous) :: t.blur_actions;
    let kbd = kbd || (not moved && id <> 0 && Lui_focus.kbd_visible t.focus) in
    if moved || kbd <> Lui_focus.kbd_visible t.focus then begin
      t.focus <- Lui_focus.set t.focus ~id ~kbd;
      (* Changing focus visibility preserves the active edit session. *)
      if moved then begin
        t.session <-
          Lui_text_input.attach t.session ~node:id
            ~text:(if id = 0 then "" else Lui_query.text_of store id);
        t.selection <- Lui_selection.clear t.selection;
        Option.iter (fun controller -> controller.focus_changed false)
          (textarea t store previous);
        Option.iter (fun controller -> controller.focus_changed true)
          (textarea t store id);
        sync_textarea t store ~node:id;
        if
          t.menu_scope <> 0
          && (kind_name store id = "menu-item"
              || kind_name store id = "menu-trigger")
          && Lui_query.is_desc store id t.menu_scope
        then
          t.gesture <-
            { t.gesture with list_scope = t.menu_scope; hl = id }
        else if kind_name store id = "list-item" then begin
          let rec nearest_list_scope node =
            match Lui_store.parent store node with
            | None -> 0
            | Some parent ->
              if Lui_scroll.scrollable store parent then parent
              else nearest_list_scope parent
          in
          let scope = nearest_list_scope id in
          if scope <> 0 then
            t.gesture <- { t.gesture with list_scope = scope; hl = id }
        end
      end;
      t.dirty <- true
    end;
    if moved || (kbd && not kbd_was) then
      note_tooltip_focus t store id ~kbd

  let set_focused ?(kbd = false) t store id =
    if id = 0 || Lui_focus.chain_visible ~hidden:t.fit_child_hidden store id then
      focus_move ~kbd t store id

  let modal_scope t store =
    Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay

  let accepts_accessibility_input t store id =
    Lui_store.mem store id && Lui_query.chain_enabled store id
    && Lui_focus.chain_visible ~hidden:t.fit_child_hidden store id
    && not (Lui_store.inert_in_chain store id)
    && match modal_scope t store with
       | None -> true
       | Some scope -> Lui_query.in_scope store ~scope id

  let open_accessible_menu t store id =
    if kind_name store id <> "menu-trigger" then false
    else
      match Lui_overlay.open_owned_menu store t.overlay id with
      | None -> false
      | Some overlay ->
        t.overlay <- overlay;
        t.dirty <- true;
        true

  (* Perform one machine intent: side effects land on the composer
     state here and the driver-facing [action] list comes back. *)
  let rec perform t store = function
    | `Dispatch e -> [ Dispatch e ]
    | `Controlled_edit _ -> []
    | `Repaint -> t.dirty <- true; []
    | `Focus (id, kbd) ->
      let moved = id <> Lui_focus.focused t.focus in
      focus_move ~kbd t store id;
      if moved then [ Focus_changed id ] else []
    | `Clear_selection ->
      t.selection <- Lui_selection.clear t.selection;
      t.dirty <- true;
      []
    | `Mirror_text (id, s) ->
      (if Lui_query.retains_text store id then
         Lui_store.apply_op store
           (SetProp (id, TextValue, StringValue s)));
      []
    | `Ime_rect r -> [ Ime_rect r ]
    | `Scroll_show id ->
      let s', m = scroll_show_state t store id in
      set_scroll t s';
      perform_all t store m
    | `Scroll_by (axis, id, d) ->
      let s', m =
        Lui_scroll.scroll_by ~axis (senv t) store t.scroll id d
      in
      set_scroll t s';
      perform_all t store m
    | `Center_selection ->
      let node = focused t in
      (match t.caret_ops with
       | Some caret_ops when node <> 0 ->
         sync_textarea t store ~node;
         let r = t.content_rect node in
         if Lui_scene.rect_empty r then []
         else
           let ops = caret_ops store node (shadow t) ~lw:r.w ~lh:r.h in
           let _, y, h = ops.c_rect (caret t) in
           (match Lui_scroll.scroll_ancestor ~require_range:true store t.scroll node with
            | None -> []
            | Some scrollport ->
              let ar = t.content_rect scrollport in
              if Lui_scene.rect_empty ar || ar.Lui_scene.h <= 0. then []
              else
                let caret_middle = r.Lui_scene.y +. y +. (h /. 2.) in
                let target = caret_middle -. ar.Lui_scene.y -. (ar.Lui_scene.h /. 2.) in
                let s', m =
                  Lui_scroll.scroll_to (senv t) store t.scroll scrollport target
                in
                set_scroll t s';
                perform_all t store m)
       | _ -> [])
  and perform_all t store m_acts =
    List.concat_map (perform t store) m_acts

  let dismiss_menu_on_outside_press t store path =
    let overlay, actions = Lui_overlay.close_on_outside_press store t.overlay path in
    t.overlay <- overlay;
    ignore (perform_all t store actions)

  let apply_text ?(source = `Typing) t store session actions =
    let node = Lui_text_input.node session in
    let previous_text = shadow t in
    let changed_selection =
      Lui_text_input.anchor session <> sel_anchor t
      || Lui_text_input.caret session <> caret t
      || List.exists (function
        | `Dispatch (SelectionChanged _) -> true
        | _ -> false) actions in
    t.session <- session;
    match textarea t store node with
    | None -> perform_all t store actions
    | Some controller ->
      let edit = List.find_map (function
        | `Controlled_edit (from_, to_, insert) ->
          Some ({ from_; to_; insert } : Lui_event_payloads.edit)
        | _ -> None) actions in
      if Option.is_some edit || changed_selection then begin
        let selection = { Lui_event_payloads.anchor = sel_anchor t; head = caret t } in
        Fun.protect
          ~finally:(fun () -> sync_textarea t store ~node)
          (fun () -> controller.propose { previous_text; edit; selection; source })
      end;
      perform_all t store
        (List.filter (function
         | `Dispatch (TextEdit _ | TextChanged _ | SelectionChanged _)
         | `Mirror_text _ -> false
         | _ -> true) actions)

  let set_selection t store id ~anchor ~caret =
    if id = 0 || Lui_store.kind store id = "" then []
    else begin
      let moved = focused t <> id in
      if moved then focus_move t store id;
      if Lui_text_input.node t.session <> id then []
      else begin
        let clamp = Lui_query.clamp_boundary (shadow t) in
        let session = Lui_text_input.set_caret t.session ~off:(clamp anchor) ~extend:false in
        let session = Lui_text_input.set_caret session ~off:(clamp caret) ~extend:true in
        let actions =
          if session == t.session then [] else apply_text t store session [ `Repaint ] in
        if moved then Focus_changed id :: actions else actions
      end
    end

  let ime_surrounding t store =
    let id = focused t in
    if not (Lui_text_input.accepts_edits store id && node_enabled store id)
       || kind_name store id = "secure-field" then None
    else
      let text = shadow t and caret = caret t and anchor = sel_anchor t in
      Some { Lui_ime.text; caret;
             selection = { start = min caret anchor; stop = max caret anchor } }

  let ime_replace t store range text =
    sync_textarea t store ~node:(focused t);
    match ime_surrounding t store with
    | None -> []
    | Some _ ->
      let session, actions = Lui_text_input.replace_committed store t.session range text in
      apply_text ~source:`Composition t store session actions

  (* The text a copy/cut puts on the clipboard: the static
     selection's joined string, else the focused editable's
     selection slice. *)
  let active_sel_text t store =
    match Lui_selection.selected_text store t.selection with
    | Some s -> Some s
    | None ->
      if Lui_text_input.editable store (Lui_focus.focused t.focus)
      then begin
        let lo = Lui_text_input.sel_lo t.session
        and hi = Lui_text_input.sel_hi t.session in
        if hi > lo then
          Some
            (String.sub (Lui_text_input.text t.session) lo (hi - lo))
        else None
      end else None

  (* The sync half, run on store revisions and before each input:
     dead-focus cleanup, model-side text adoption, the modal
     focus-scope transition, autofocus inside the top overlay's
     scope, the Appear lifecycle and scroll bookkeeping. Intents go
     through [perform]; dispatches land in action order. *)
  let sync_menu_focus t store ~kbd =
    let menu = t.menu_scope and focused = Lui_focus.focused t.focus in
    if Lui_overlay.ordinary_row_menu store menu
       && (focused = 0 || focused = menu || Lui_query.is_desc store focused menu)
       && not (Lui_text_input.editable store focused) then begin
      let target = if t.gesture.hl = 0 then menu else t.gesture.hl in
      let moved = target <> focused in
      focus_move ~kbd t store target;
      if moved then [Focus_changed target] else []
    end else []

  let sync t store =
    if Lui_store.revision store <> t.sync_rev then begin
      let detached =
        Hashtbl.fold
          (fun node registration detached ->
            if Option.is_some (textarea t store node) then detached
            else (node, registration) :: detached)
          t.textareas []
      in
      List.iter (fun (node, registration) -> unregister_textarea t store ~node registration)
        detached;
      Hashtbl.iter (fun node _ ->
        if node <> focused t then sync_textarea t store ~node)
        t.textareas
    end;
    sync_textarea t store ~node:(focused t);
    if Lui_store.revision store = t.sync_rev
       && Lui_overlay.open_menu t.overlay = t.sync_menu
       && Lui_scroll.epoch t.scroll = t.sync_scroll_epoch
       && t.rects_epoch = t.sync_rects_epoch then take_blur_actions t store
    else
    let acts = ref [] in
    let run m_acts =
      List.iter
        (fun m ->
           acts := List.rev_append (perform t store m) !acts)
        m_acts
    in
    let rec visible_focus id target =
      match Lui_store.parent store id with
      | None -> target
      | Some parent ->
        visible_focus parent (if t.fit_child_hidden id then parent else target)
    in
    let next_focus = visible_focus (focused t) (focused t) in
    if next_focus <> focused t then begin
      let scope = Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay in
      let replacement = Lui_focus.focusables
        ~hidden:(fun id -> Lui_overlay.hidden store t.overlay id || t.fit_child_hidden id)
        store ~scope
        |> List.find_opt (fun id -> Lui_query.in_scope store ~scope:next_focus id)
        |> Option.value ~default:0 in
      run [`Focus (replacement, Lui_focus.kbd_visible t.focus)]
    end;
    let rev = Lui_store.revision store in
    if rev <> t.sync_rev
       || Lui_overlay.open_menu t.overlay <> t.sync_menu
    then begin
      t.sync_rev <- rev;
      t.sync_menu <- Lui_overlay.open_menu t.overlay;
      run (Lui_focus.sync_dead store t.focus);
      (let n = Lui_focus.focused t.focus in
       if n <> 0 && not (Hashtbl.mem t.textareas n)
          && Lui_query.retains_text store n then begin
         let s', m =
           Lui_text_input.sync_model store t.session
             ~model_text:(Lui_query.text_of store n)
         in
         t.session <- s';
         run m
       end);
      (let old_saved = Lui_overlay.saved_focus t.overlay in
       let focused = Lui_focus.focused t.focus in
       let ov', m =
         Lui_overlay.sync ~fit_hidden:t.fit_child_hidden store t.overlay ~focused
           ~kbd:(Lui_focus.kbd_visible t.focus) ~keyboard:t.keyboard_input in
       let saved = Lui_overlay.saved_focus ov' in
       if old_saved = 0 && saved <> 0 then
         t.overlay_edit <-
           (if Lui_text_input.editable store focused then Some t.session else None);
       t.overlay <- ov';
       run m;
       match saved, t.overlay_edit with
       | 0, Some edit ->
           if List.exists (function `Focus (id, _) -> id = Lui_text_input.node edit | _ -> false) m
              && Lui_focus.focused t.focus = Lui_text_input.node edit then
             if not (Hashtbl.mem t.textareas (Lui_focus.focused t.focus)) then
               t.session <- Lui_text_input.restore_edit t.session edit;
           t.overlay_edit <- None
       | _ -> ());
      (let id = Lui_overlay.top t.overlay in
       let scope =
         if id <> 0 && Lui_paint.menu_kind store id (Lui_store.kind store id)
            && Lui_gesture.menu_has_items store id then id else 0
       in
       if scope <> t.menu_scope then begin
         let previous_scope = t.menu_scope and previous_picker = t.menu_picker in
         t.menu_scope <- scope;
         t.menu_typeahead_deadline <- 0.;
         t.menu_picker <- Option.value ~default:0 (Lui_query.picker_for_menu store scope);
         t.gesture <-
           if scope = 0 then Lui_gesture.initial
           else if not t.keyboard_input && Lui_overlay.ordinary_row_menu store scope
           then Lui_gesture.menu_state Lui_gesture.initial scope
           else Lui_gesture.menu_open store ~menu:scope;
         let anchor_target menu =
           match Lui_store.string_prop store menu "anchor-target" with
           | Some identifier -> Lui_store.find_identifier store identifier
           | None -> None
         in
         let inside_menu target menu =
           target <> 0 && (target = menu || Lui_query.is_desc store target menu)
         in
         let rec owner_menu id =
           match Lui_store.parent store id with
           | None -> None
           | Some parent
             when Lui_paint.menu_kind store parent (Lui_store.kind store parent) ->
               Some parent
           | Some parent -> owner_menu parent
         in
         if scope <> 0 then begin
           let lineage =
             if previous_scope <> 0 && Lui_query.is_desc store scope previous_scope
             then Some (previous_scope, scope)
             else
               match anchor_target scope with
               | Some target -> (
                   match owner_menu target with
                   | Some parent
                     when previous_scope = 0 || parent = previous_scope
                          || inside_menu target previous_scope ->
                       Some (parent, target)
                   | _ -> None)
               | None -> None
           in
           match lineage with
           | Some (parent, target) ->
               t.menu_lineage <-
                 (scope, parent, target)
                 :: List.filter (fun (child, _, _) -> child <> scope) t.menu_lineage
           | None -> ()
         end;
         if scope = 0 then t.menu_lineage <- [];
         let closing_target =
           match
             List.find_opt
               (fun (child, parent, _) ->
                 child = previous_scope && parent = scope)
               t.menu_lineage
           with
           | Some (_, _, target) -> Some target
           | None -> None
         in
         let nested_close =
           scope <> 0 && previous_scope <> 0
           && (Lui_query.is_desc store previous_scope scope
               || Option.is_some closing_target)
         in
         if nested_close then begin
           let focused = Lui_focus.focused t.focus in
           let path =
             match closing_target with
             | Some target -> [focused; target]
             | None -> [focused]
           in
           t.gesture <- Lui_gesture.menu_hover store t.gesture ~menu:scope path;
           t.menu_lineage <-
             List.filter
               (fun (child, _, _) -> child <> previous_scope)
               t.menu_lineage
         end;
         (match t.pending_picker with
          | Some (picker, Input.Arrow_up) when picker = t.menu_picker
              && not (List.exists (fun id -> bool_prop store id "selected")
                (Lui_gesture.menu_items store scope)) ->
              let gesture, actions = Lui_gesture.menu_key store t.gesture
                ~menu:scope ~rect_of:t.content_rect ~scale:t.scale
                ~key:Lui_input.End ~mods:(conv_mods Input.mods_none) in
              t.gesture <- gesture;run actions
          | _ -> ());
         if scope <> 0 then t.pending_picker <- None;
         let picker = if t.menu_picker <> 0 then t.menu_picker else previous_picker in
         if picker <> 0 && Lui_store.mem store picker
            && (t.menu_picker <> 0 || Lui_focus.focused t.focus = 0) then begin
           focus_move ~kbd:true t store picker;
           acts := Focus_changed picker :: !acts
         end;
         t.menu_reveal <- Lui_gesture.hl t.gesture;
         t.dirty <- true
       end);
      (let f', cand =
         Lui_focus.scan_autofocus ~hidden:t.fit_child_hidden store t.focus
           ~scope:(Lui_overlay.top t.overlay)
       in
       t.focus <- f';
       match cand with
       | Some id when id <> Lui_focus.focused t.focus ->
         focus_move t store id;
         acts := Focus_changed id :: !acts
       | _ -> ());
      (let f', m = Lui_focus.scan_appear store t.focus in
       t.focus <- f';
       run m);
      let s', m = Lui_scroll.sync (senv t) store t.scroll in
      set_scroll t s';
      run m
    end;
    (* New menu rows may not have geometry during the opening store sync.
       Reveal once layout supplies it; later pointer/keyboard choices win. *)
    if t.menu_reveal <> 0 then begin
      let id = t.menu_reveal in
      if id <> Lui_gesture.hl t.gesture || not (Lui_store.mem store id) then
        t.menu_reveal <- 0
      else if not (rect_empty (t.content_rect id))
              && not (rect_empty (t.content_rect t.menu_scope)) then begin
        t.menu_reveal <- 0;
        run [`Scroll_show id]
      end
    end;
    (* visible-range reports follow scroll offsets, which live in
       the machine rather than the store — they run on every sync,
       memoized on their inputs *)
    (let s', m = Lui_scroll.report_tracked (senv t) store t.scroll in
     set_scroll t s';
     run m);
    t.sync_scroll_epoch <- Lui_scroll.epoch t.scroll;
    t.sync_rects_epoch <- t.rects_epoch;
    take_blur_actions t store @ List.rev !acts

  let store_changed t store =
    t.pointer <- Lui_pointer.validate_capture store t.pointer;
    validate_tooltip_store t store;
    let acts = sync t store in
    validate_tooltip_store t store;
    let rev = Lui_store.revision store in
    if rev <> t.toast_rev || Hashtbl.length t.toast_timers > 0 then begin
      t.toast_rev <- rev;
      acts @ tick_toasts t store ~now_ms:t.scroll_clock_ms
    end else acts

  let resizing_split t = Lui_pointer.resizing t.pointer

  let split_handle t store rects id ~x ~y =
    Lui_store.kind store id = "split" && Lui_query.node_enabled store id
    && (Option.is_some (Lui_store.float_prop store id "value")
        || Option.is_some (Lui_store.float_prop store id "first-pane-width"))
    && match Lui_store.child_ids store id with
       | first :: second :: _ ->
         let a=Rects.get rects first and b=Rects.get rects second in
         let px=x*.t.scale and py=y*.t.scale in
         let gap=(b.x-.a.x-.a.w)/.t.scale in
         let width=Lui_split_geometry.handle_width ~gap
           (Option.map float_of_int (Lui_store.int_prop store id "resize-handle-width")) in
         let offset=Option.value (Lui_store.float_prop store id "resize-handle-offset") ~default:0. in
         let start=Lui_split_geometry.handle_start ~first:((a.x+.a.w)/.t.scale) ~gap ~width ~offset in
         width > 0. && a.w >= t.scale && b.w >= t.scale
         && px >= start*.t.scale && px <= (start+.width)*.t.scale
         && py >= max a.y b.y && py <= min (a.y+.a.h) (b.y+.b.h)
       | _ -> false

  let split_target t store rects path ~x ~y =
    if List.exists (Lui_query.presented_overlay store) path then None
    else List.find_opt (fun id -> split_handle t store rects id ~x ~y) path

  let menu_input_active t store =
    let id = t.menu_scope and focused = Lui_focus.focused t.focus in
    id <> 0
    && not
         (focused <> 0
         && Lui_text_input.editable store focused
         && Lui_query.is_desc store focused id)

  let active_menu t store =
    if menu_input_active t store then Some t.menu_scope else None

  let active_menu_for_keys t store =
    match active_menu t store with
    | None -> None
    | Some menu ->
      let focused = Lui_focus.focused t.focus in
      if
        focused <> 0
        && Lui_query.is_desc store focused menu
        && not
             (kind_name store focused = "menu-item"
              || kind_name store focused = "menu-trigger")
      then None
      else Some menu

  let visible_rect t store id =
    let rec offsets id x y =
      match Lui_store.parent store id with
      | None -> (x, y)
      | Some parent ->
          offsets parent
            (x +. scroll_offset_x t parent)
            (y +. scroll_offset t parent)
    in
    let x, y = offsets id 0. 0. in
    let r = t.content_rect id in
    { r with Lui_scene.x = r.x -. x; y = r.y -. y }

  let handle ?spatial ?(on_component_input = fun () -> ()) t store rects input =
    let hit_path = Lui_query.hit_path ~hidden:t.fit_child_hidden in
    (* The scroll target under a stationary pointer stays fixed across a
       wheel burst, like a native scroll gesture. Re-resolve after 300 ms
       of quiet, on pointer movement, or when a store edit reflows the
       content — the revision check keeps the memo honest without
       re-walking the tree per event. *)
    let wheel_hit t ?spatial store rects =
      let sx, sy = Lui_pointer.position t.pointer in
      let x, y = sx *. t.scale, sy *. t.scale in
      let revision = Lui_store.revision store in
      match t.wheel_hit with
      | Some (px, py, prev_revision, deadline, path)
        when px = x && py = y && prev_revision = revision
             && t.scroll_clock_ms < deadline ->
          (* The lock covers the whole burst: each wheel event extends it,
             so continuous scrolling never re-targets mid-gesture. *)
          t.wheel_hit <- Some (px, py, prev_revision, t.scroll_clock_ms +. 300., path);
          path
      | _ ->
        let path = hit_path ?spatial store rects ~x ~y in
        t.wheel_hit <- Some (x, y, revision, t.scroll_clock_ms +. 300., path);
        path
    in
    (match input with
     | Input.Key_down (key, _, false) ->
         t.held_text_activation_keys <-
           List.filter ((<>) key) t.held_text_activation_keys
     | _ -> ());
    (match input with
     | Input.Move _ | Input.Button_down _ | Input.Wheel _ | Input.Wheel_mods _ ->
         t.keyboard_input <- false
     | Input.Key_down _ -> t.keyboard_input <- true
     | _ -> ());
    (match input with
     | Input.Key_down (_, mods, _)
       when not (mods.Input.ctrl || mods.Input.meta || mods.Input.alt) ->
         focus_move ~kbd:true t store (Lui_focus.focused t.focus)
     | _ -> ());
    let suppress_space =
      match input with
      | Input.Text_input s ->
        let pending = t.suppress_space_commit in
        t.suppress_space_commit <- false;
        pending && s = " "
      | Input.Key_down _ | Input.Button_down _ ->
        t.suppress_space_commit <- false;
        false
      | _ -> false
    in
    let suppress_return =
      match input with
      | Input.Text_input s ->
        let pending = t.suppress_return_commit in
        t.suppress_return_commit <- false;
        pending && (s = "\r" || s = "\n")
      | Input.Key_down _ | Input.Button_down _ ->
        t.suppress_return_commit <- false;
        false
      | _ -> false
    in
    let acts = ref [] in
    let emit_all l = acts := List.rev_append l !acts in
    let run m_acts = emit_all (perform_all t store m_acts) in
    let run_text ?source session actions =
      emit_all (apply_text ?source t store session actions)
    in
    let offer_textarea_key key mods ~repeat =
      let node = focused t in
      if Lui_text_input.composing t.session || not (node_enabled store node) then false
      else
        match textarea t store node with
        | None -> false
        | Some controller ->
          Fun.protect ~finally:(fun () -> sync_textarea t store ~node)
            (fun () -> controller.key_down key mods ~repeat)
    in
    let resize_split x =
      let pointer,update=Lui_pointer.resize store t.pointer ~x in
      t.pointer <- pointer;
      match update with
      | None -> ()
      | Some (id,value) ->
        let first, second = match Lui_store.child_ids store id with
          | first :: second :: _ -> first, second
          | _ -> assert false in
        let available = ((Rects.get rects first).w +. (Rects.get rects second).w) /. t.scale in
        let minimum child =
          float_of_int (Option.value (Lui_store.int_prop store child "min-width") ~default:0) in
        let maximum child = Option.map float_of_int (Lui_store.int_prop store child "max-width") in
        let value = Lui_split_geometry.constrain_fraction ~available
          ~first_min:(minimum first) ~second_min:(minimum second)
          ?first_max:(maximum first) ?second_max:(maximum second) value in
        let property, name, value =
          match Lui_store.float_prop store id "first-pane-width" with
          | Some _ -> FirstPaneWidth, "first-pane-width", value *. available
          | None -> ProgressValue, "value", value in
        if Lui_store.float_prop store id name <> Some value then begin
          Lui_store.apply_op store (SetProp (id,property,FloatValue value));
          t.dirty <- true;
          emit_all [Dispatch (ValueChanged (id,value))]
        end
    in
    emit_all (sync t store);
    (match input with
     | Input.Move (x, y) ->
       t.pointer <- Lui_pointer.note_pos t.pointer ~x ~y;
       let dx, dy = x *. t.scale, y *. t.scale in
       t.pointer <- Lui_pointer.validate_capture store t.pointer;
       if Option.is_some t.pointer.capture then begin
         Option.iter (fun e -> emit_all [Dispatch e])
           (Lui_pointer.captured_event store t.pointer (fun id d -> PointerMove (id, d)))
       end else if resizing_split t then resize_split x
       else if Lui_drag.active t.drag then begin
         (* live drop-target tracking while a drag is in flight *)
         let path = hit_path ?spatial store rects ~x:dx ~y:dy in
         let d, m = Lui_drag.track store t.drag ~path in
         t.drag <- d;
         run m
       end else begin
         match Lui_drag.promote store t.drag ~x ~y with
         | Some (d, m) ->
           (* threshold crossed: the grab becomes a drag session *)
           t.drag <- d;
           t.selection <- Lui_selection.clear_drag t.selection;
           run m
         | None ->
           if Lui_selection.drag_id t.selection <> 0 then begin
             (* drag-select: the focus endpoint follows the pointer
                across the anchor's selectable siblings, or inside
                the focused editable *)
             (match Lui_selection.text t.selection with
              | Some _ ->
                let s', m =
                  Lui_selection.drag_move (hooks t) store rects
                    t.selection ~x:dx ~y:dy
                in
                t.selection <- s';
                run m
              | None
                when Lui_selection.drag_id t.selection
                     = Lui_focus.focused t.focus ->
                let s', m =
                  Lui_text_input.point_move (hooks t) store rects
                    t.session ~x:dx ~y:dy
                in
                run_text s' m
              | None -> t.dirty <- true)
           end else begin
             let path = hit_path ?spatial store rects ~x:dx ~y:dy in
             let p, m = Lui_pointer.move store t.pointer ~path ~x ~y in
             t.pointer <- p;
             (match active_menu t store with
              | Some menu ->
                let gesture = Lui_gesture.menu_hover store t.gesture ~menu path in
                if gesture != t.gesture then begin
                  t.gesture <- gesture;
                  emit_all (sync_menu_focus t store ~kbd:false);
                  t.dirty <- true
                end
              | None -> ());
             run m;
             note_tooltip_path t store path
           end
       end
     | Input.Button_down (x, y, btn, clicks, mods) ->
       close_tooltip_now t ~warm:false;
       t.pointer <- Lui_pointer.note_pos t.pointer ~x ~y;
       (match btn with
        | Input.Left ->
          let dx, dy = x *. t.scale, y *. t.scale in
          let path = hit_path ?spatial store rects ~x:dx ~y:dy in
          t.drag <- Lui_drag.note_down t.drag ~x ~y;
          t.gesture <- Lui_gesture.reset_typeahead t.gesture;
          dismiss_menu_on_outside_press t store path;
          (* overlay press semantics: a modal surface swallows
             outside presses entirely; a light-dismissible one
             emits its Dismiss *)
          (match Lui_overlay.press ~fit_hidden:t.fit_child_hidden store t.overlay path with
           | ov', `Swallow dismiss ->
             t.overlay <- ov';
             emit_all (perform_all t store dismiss)
           | ov', `Proceed dismiss ->
             t.overlay <- ov';
             emit_all (perform_all t store dismiss);
             let modal = Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay in
             let path = List.filter (Lui_overlay.in_modal_scope store modal) path in
             match split_target t store rects path ~x ~y with
             | Some id ->
               let first,second=match Lui_store.child_ids store id with
                 | first :: second :: _ -> Rects.get rects first,Rects.get rects second
                 | _ -> assert false in
               let span=(first.w+.second.w)/.t.scale in
               let fraction = match Lui_store.float_prop store id "first-pane-width" with
                 | Some width -> if span > 0. then width /. span else 0.
                 | None -> Option.get (Lui_store.float_prop store id "value") in
               t.pointer <- Lui_pointer.start_resize t.pointer ~node:id ~x ~fraction ~span;
               t.drag <- Lui_drag.clear_arm t.drag;
               t.selection <- Lui_selection.clear_drag t.selection;
               t.dirty <- true
             | None ->
             let focus =
               match Lui_query.focus_target store path with
               | Some id -> id
               | None -> 0
             in
             let moved = focus <> Lui_focus.focused t.focus in
             let selection = t.selection in
             let previous_highlight = hl_item t in
             focus_move t store focus;
             (if moved then emit_all [ Focus_changed focus ]);
             (* Selection: click sets the caret, shift-click
                extends, double/triple click selects word/paragraph
                — on editable fields and user-select=text nodes
                alike. *)
             (if focus <> 0 && List.mem focus path
                 && Lui_query.event_supported store focus (Lui_query.ev_text focus) then begin
                let s', m =
                  Lui_text_input.press (hooks t) store rects t.session
                    ~x:dx ~y:dy ~clicks ~shift:mods.Input.shift
                in
                run_text s' m;
                t.selection <-
                  Lui_selection.arm_drag
                    (Lui_selection.clear t.selection) focus
              end
              else if (focus = 0 || Lui_query.pressable_text store focus) &&
                List.exists
                  (fun i -> Lui_query.selectable_text store i) path
              then begin
                let s', m =
                  Lui_selection.press (hooks t) store rects selection
                    ~path ~clicks ~shift:mods.Input.shift ~x:dx ~y:dy
                in
                t.selection <- s';
                run m
              end else
                t.selection <-
                  Lui_selection.clear_drag
                    (Lui_selection.press_none t.selection
                       ~shift:mods.Input.shift));
             t.drag <- Lui_drag.arm store t.drag ~path;
             let p, m =
               Lui_pointer.down store t.pointer ~path ~x ~y
                 ~button:Lui_input.Left ~clicks ~mods:(conv_mods mods)
             in
             t.pointer <- p;
             (* list context: the innermost scrollable ancestor with
                items under the pointer owns typeahead/arrows; a
                pressed list-item becomes the highlight *)
             t.gesture <-
               Lui_gesture.note_list_context store t.gesture ~path;
             if Lui_selection.text selection <> Lui_selection.text t.selection
                || previous_highlight <> hl_item t
             then t.dirty <- true;
             run m)
        | Input.Right ->
          let dx, dy = x *. t.scale, y *. t.scale in
          let path = hit_path ?spatial store rects ~x:dx ~y:dy in
          let modal = Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay in
          (match path with
           | id :: _ when Lui_overlay.in_modal_scope store modal id ->
             let path = List.filter (Lui_overlay.in_modal_scope store modal) path in
             let p, m =
               Lui_pointer.down store t.pointer ~path ~x ~y
                 ~button:Lui_input.Right ~clicks ~mods:(conv_mods mods)
             in
             t.pointer <- p;
             run m
           | _ -> ())
        | _ -> ())
     | Input.Button_up (x, y, btn, mods) ->
       t.pointer <- Lui_pointer.note_pos t.pointer ~x ~y;
       (match btn with
        | Input.Left when resizing_split t ->
          resize_split x;
          t.pointer <- Lui_pointer.clear_press t.pointer;
          t.drag <- Lui_drag.clear_arm t.drag;
          t.selection <- Lui_selection.clear_drag t.selection;
          t.dirty <- true
        | Input.Left when Lui_drag.active t.drag ->
          (* the drop completes on the accepting target under the
             pointer; the click it rode on is consumed *)
          let d, m = Lui_drag.drop t.drag in
          t.drag <- d;
          t.pointer <- Lui_pointer.clear_press t.pointer;
          t.selection <- Lui_selection.clear_drag t.selection;
          run m
        | Input.Left ->
          let selected_by_press =
            Lui_selection.drag_id t.selection <> 0
            && match Lui_selection.text t.selection with
               | Some (anchor, start, head, stop) -> anchor <> head || start <> stop
               | None -> false
          in
          t.selection <- Lui_selection.clear_drag t.selection;
          t.drag <- Lui_drag.clear_arm t.drag;
          let p, up_acts =
            Lui_pointer.up store t.pointer ~x ~y
              ~button:Lui_input.Left ~mods:(conv_mods mods)
          in
          t.pointer <- p;
          emit_all (perform_all t store up_acts);
          let dx, dy = x *. t.scale, y *. t.scale in
          let modal = Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay in
          let in_scope = Lui_overlay.in_modal_scope store modal in
          let path =
            match hit_path ?spatial store rects ~x:dx ~y:dy with
            | id :: _ as path when in_scope id -> List.filter in_scope path
            | _ -> []
          in
          let release =
            match Lui_query.press_target store path with
            | Some id -> id
            | None -> 0
          in
          (let n = Lui_pointer.pressed t.pointer in
           if n <> 0 && release = n
              && not (selected_by_press && Lui_query.pressable_text store n)
           then begin
             (* Click detail bubbles through the actual hit's ancestors,
                preserving its class for delegated container handlers. *)
             (match path with
              | [] -> ()
              | target :: _ ->
                let detail = detail_of store target x y mods 0 in
                let rec bubble id =
                  if in_scope id && node_enabled store id then begin
                    if pointer_enabled store id
                       && event_supported store id (PressDetail (id, detail)) then
                      emit_all [Dispatch (PressDetail (id, detail))];
                    Option.iter bubble (Lui_store.parent store id)
                  end
                in
                bubble target);
             (* a click landing anywhere on a menu trigger toggles
                its owned panel; activating a node inside the open
                panel closes it after the press *)
             (let ov', m =
                Lui_overlay.click_menu store t.overlay ~path
                  ~pressed:n
              in
              t.overlay <- ov';
              run m);
             emit_all
               (perform_all t store
                  (Lui_query.primary_press ~mods:(conv_mods mods) store n));
             (* a toggle-only container owns the click even when a
                kind-pressable child was the deepest target — the
                container bubbles up *)
             (match
                List.find_opt
                  (fun i ->
                     i <> n
                     && kind_name store i = "drawer"
                     && bool_prop store i "toggle-enabled"
                     && event_supported store i
                          (ToggleChanged (i, true)))
                  path
              with
              | Some d ->
                acts :=
                  Dispatch
                    (ToggleChanged
                       (d, not (bool_prop store d "selected")))
                  :: !acts
              | None -> ())
           end);
          t.pointer <- Lui_pointer.clear_press t.pointer
        | _ -> ())
     | Input.Text_input _ when suppress_space || suppress_return ->
       on_component_input ()
     | Input.Text_input s when Option.is_some (active_menu_for_keys t store)
         && kind_name store (focused t) <> "combobox" ->
       on_component_input ();
       t.menu_typeahead_deadline <- t.scroll_clock_ms +. 500.;
       let g,m = Lui_gesture.menu_text store t.gesture
         ~menu:(Option.get (active_menu_for_keys t store)) s in
       t.gesture <- g;
       run m;
       emit_all (sync_menu_focus t store ~kbd:true)
     | Input.Text_input s ->
       if Hashtbl.mem t.textareas (focused t) then on_component_input ();
       let source = if (ime t).Lui_ime.active then `Composition else `Typing in
       let s', m =
         Lui_text_input.feed_ime store t.session (`Commit s)
       in
       run_text ~source s' m
     | Input.Text_editing _ when Option.is_some (active_menu_for_keys t store)
         && kind_name store (focused t) <> "combobox" ->
       on_component_input ()
     | Input.Text_editing (text, start, len) ->
       let s', m =
         Lui_text_input.feed_ime store t.session
           (`Editing (text, start, len))
       in
       t.session <- s';
       run m
     | Input.Caret r ->
       (* The caret is painted geometry too: it snaps to the same
          device-pixel edges as the rects it anchors on. *)
       let s', m =
         Lui_text_input.feed_ime store t.session (`Caret (rect_snap r))
       in
       t.session <- s';
       run m
     | Input.Paste s ->
       (* clipboard text the driver pulled after Paste_request *)
       if s <> "" && Lui_text_input.accepts_edits store (focused t)
       then begin
         let s', m = Lui_text_input.insert store t.session s in
         run_text ~source:`Paste s' m
       end
     | Input.Key_down (key, _, true)
       when List.mem key t.held_text_activation_keys ->
       on_component_input ();
       t.suppress_space_commit <- key = Input.Space;
       t.suppress_return_commit <- key = Input.Return
     | Input.Key_down ((Input.Arrow_left | Input.Arrow_right) as key, mods, _)
       when not (mods.Input.ctrl || mods.Input.meta || mods.Input.alt)
         && t.menu_picker = 0 && Option.is_some (active_menu_for_keys t store) ->
       let overlay =
         if key = Input.Arrow_right then
           Lui_overlay.open_owned_menu store t.overlay t.gesture.hl
         else if t.menu_scope = Lui_overlay.open_menu t.overlay then
           Lui_overlay.close_submenu store t.overlay
         else None
       in
       Option.iter (fun overlay ->
         on_component_input ();
         t.overlay <- overlay;
         t.dirty <- true) overlay
     | Input.Key_down (key, mods, _repeat)
       when not (mods.Input.ctrl || mods.Input.meta || mods.Input.alt)
         && Option.is_some (active_menu_for_keys t store)
         && (if kind_name store (focused t) = "combobox" then
               List.mem key [Input.Arrow_up; Input.Arrow_down; Input.Return]
             else match key with
             | Input.Arrow_down | Input.Arrow_up | Input.Home | Input.End
             | Input.Page_down | Input.Page_up | Input.Return | Input.Space -> true
             | Input.Other scan -> Option.is_some (Input.char_of_scancode scan)
             | _ -> false) ->
       on_component_input ();
       t.suppress_space_commit <- key = Input.Space;
       let menu = Option.get (active_menu_for_keys t store) in
       let menu_row id =
         (kind_name store id = "menu-item"
          || kind_name store id = "menu-trigger")
         && Lui_query.is_desc store id menu
       in
       if
         (key = Input.Return || key = Input.Space)
         && menu_row (focused t)
         && not (menu_row t.gesture.hl)
         && t.gesture.hl <> focused t
       then t.gesture <- { t.gesture with list_scope = menu; hl = focused t };
       let submenu =
         match key with
         | Input.Return | Input.Space ->
             Lui_overlay.open_owned_menu store t.overlay t.gesture.hl
         | _ -> None
       in
       (match submenu with
        | Some overlay ->
            t.overlay <- overlay;
            t.dirty <- true
        | None ->
            let g,m = Lui_gesture.menu_key store t.gesture
              ~menu
              ~rect_of:(visible_rect t store) ~scale:t.scale
              ~key:(conv_key key) ~mods:(conv_mods mods) in
            t.gesture <- g;
            run m;
            emit_all (sync_menu_focus t store ~kbd:true))
     | Input.Key_down (key, mods, repeat)
       when offer_textarea_key key mods ~repeat ->
       t.suppress_space_commit <- key = Input.Space;
       t.suppress_return_commit <- key = Input.Return;
       on_component_input ()
     | Input.Key_down
         ((Input.Arrow_left | Input.Arrow_right | Input.Arrow_up | Input.Arrow_down
          | Input.Home | Input.End | Input.Page_up | Input.Page_down
          | Input.Return | Input.Space | Input.Escape) as key, mods, _repeat)
       when (List.mem (kind_name store (focused t)) ["row"; "box"]
             || kind_name store (focused t) = "button"
                && not (List.mem key [Input.Return; Input.Space; Input.Escape]))
         && bool_prop store (focused t) "navigate-enabled"
         && not (mods.Input.ctrl || mods.Input.meta || mods.Input.alt)
         && not (Lui_text_input.composing t.session) ->
       let target = focused t in
       let name = match key with
         | Input.Arrow_left -> "ArrowLeft" | Input.Arrow_right -> "ArrowRight"
         | Input.Arrow_up -> "ArrowUp" | Input.Arrow_down -> "ArrowDown"
         | Input.Home -> "Home" | Input.End -> "End"
         | Input.Page_up -> "PageUp" | Input.Page_down -> "PageDown"
         | Input.Return -> "Enter" | Input.Space -> " " | Input.Escape -> "Escape"
         | _ -> assert false in
       let event = NavigationKey (target,name,mods.Input.shift) in
       let in_scope = match Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay with
         | None -> true
         | Some scope -> Lui_query.in_scope store ~scope target in
       if in_scope && Lui_focus.chain_visible store target
          && (kind_name store target = "button" || Lui_query.chain_enabled store target)
          && event_supported store target event then begin
         on_component_input ();
         acts:=Dispatch event::!acts
       end
     | Input.Key_down (key, mods, repeat) ->
       (* While marked text is on screen the keys belong to the
          IME — SDL filters most of them already; this gate is the
          belt. *)
       if not (Lui_text_input.composing t.session) then begin
         (* The accelerator table: "primary" is Cmd in Cocoa mode and
            Ctrl-or-meta in the legacy cross-platform mode. Entries the
            wire has a channel for route through dispatch; clipboard/undo
            stay host-side (no wire event exists). *)
         let prim =
           if t.cocoa_text_keys then mods.Input.meta && not mods.Input.ctrl
           else mods.Input.ctrl || mods.Input.meta
         in
         (match key with
          | (Input.Return | Input.Space)
              when repeat && Lui_query.pressable_text store (focused t) ->
            on_component_input ();
            t.suppress_space_commit <- key = Input.Space
          | Input.Escape ->
            if Option.is_some t.pointer.capture then begin
              on_component_input ();
              Option.iter (fun e -> emit_all [Dispatch e])
                (Lui_pointer.captured_event store (Lui_pointer.validate_capture store t.pointer)
                   (fun id d -> PointerCancel (id, d)));
              t.pointer <- Lui_pointer.clear_press t.pointer;
              t.drag <- Lui_drag.clear_arm t.drag;
              t.selection <- Lui_selection.clear_drag t.selection
            end else if t.tooltip_open <> 0 then close_tooltip_now t ~warm:false
            else if Lui_drag.active t.drag then begin
              (* cancel the drag: no drop, click consumed *)
              let d, m = Lui_drag.cancel t.drag in
              t.drag <- d;
              run m
            end else begin
              (* Escape peels one layer at a time: the open menu,
                 then a dismissible overlay; a non-dismissible top
                 overlay eats the key. *)
              let ov', res = Lui_overlay.escape ~fit_hidden:t.fit_child_hidden store t.overlay in
              let res = match res, toast_ancestor store (focused t) with
                | `Pass, Some id -> `Dismissed id
                | _ -> res in
              t.overlay <- ov';
              (match res with
               | `Closed_menu -> on_component_input ();t.dirty <- true
               | `Dismissed oid ->
                 on_component_input ();
                 acts := Dispatch (Dismiss oid) :: !acts
               | `Blocked -> on_component_input ()
               | `Pass ->
                 if Lui_focus.focused t.focus <> 0 then begin
                   focus_move t store 0;
                   acts := Focus_changed 0 :: !acts
                 end)
            end
          | Input.Other 4 when prim ->
            (* A: select all — the editable range, or every
               selectable sibling in the static selection's
               container *)
            if Lui_text_input.editable store (focused t) then begin
              let s', m = Lui_text_input.select_all store t.session in
              run_text s' m
            end else begin
              let s', m =
                Lui_selection.select_all store t.selection
              in
              t.selection <- s';
              run m
            end
          | Input.Other 6 when prim ->
            (match active_sel_text t store with
             | Some s -> acts := Clipboard_write s :: !acts
             | None -> ())
          | Input.Other 27 when prim ->
            (* Cut: copy always when editable; delete only when edits
               are admitted (read-only keeps the selection intact). *)
            if Lui_text_input.editable store (focused t) then
              (match active_sel_text t store with
               | Some s ->
                 acts := Clipboard_write s :: !acts;
                 if Lui_text_input.accepts_edits store (focused t) then begin
                   let s', m = Lui_text_input.insert store t.session "" in
                   run_text s' m
                 end
               | None -> ())
          | Input.Other 25 when prim ->
            if Lui_text_input.accepts_edits store (focused t)
            then acts := Paste_request :: !acts
          | Input.Other 29 when prim ->
            if Lui_text_input.accepts_edits store (focused t) then begin
              let s', m =
                Lui_text_input.undo store t.session ~shift:mods.Input.shift
              in
              run_text s' m
            end
          | Input.Tab ->
            let dir = if mods.Input.shift then -1 else 1 in
            let next =
              Lui_focus.step store
                ~hidden:(fun id -> Lui_overlay.hidden store t.overlay id
                                   || t.fit_child_hidden id)
                ~scope:(Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay)
                ~cur:(Lui_focus.focused t.focus) ~dir
            in
            if next <> 0 then on_component_input ();
            if next <> 0 && next <> Lui_focus.focused t.focus
            then begin
              focus_move ~kbd:true t store next;
              acts := Focus_changed next :: !acts;
              let s', m =
                scroll_show_state t store next
              in
              set_scroll t s';
              run m
            end
          | (Input.Arrow_up | Input.Arrow_down)
              when not (mods.Input.shift || mods.Input.ctrl || mods.Input.meta || mods.Input.alt)
                && List.mem (kind_name store (focused t)) ["select";"combobox"]
                && Lui_query.node_enabled store (focused t) ->
            on_component_input ();
            t.pending_picker <- Some (focused t,key);
            run (Lui_query.primary_press store (focused t))
          | (Input.Return | Input.Space)
              when not (prim || mods.Input.alt)
                && kind_name store (focused t) = "menu-trigger"
                && Lui_query.chain_enabled store (focused t)
                && not (Lui_store.inert_in_chain store (focused t)) ->
              Option.iter (fun overlay ->
                on_component_input ();
                t.suppress_space_commit <- key = Input.Space;
                t.overlay <- overlay;
                t.dirty <- true)
                (Lui_overlay.open_owned_menu store t.overlay (focused t))
          | _ ->
            let focused_list = kind_name store (focused t) = "list-item"
              && t.gesture.list_scope <> 0
              && Lui_query.is_desc store (focused t) t.gesture.list_scope in
            let focused_list_activation =
              focused_list && (key = Input.Return || key = Input.Space)
            in
            if Lui_text_input.editable store (focused t) then begin
              let s', m =
                Lui_text_input.key (hooks t) store rects t.session
                  ~k:(conv_key key) ~mods:(conv_mods mods) ~prim
                  ~cocoa:t.cocoa_text_keys
              in
              if List.exists
                   (function
                     | `Dispatch (NavigationKey (_, "Enter", true)) -> true
                     | _ -> false)
                   m
                 || (key = Input.Return
                     && not (mods.Input.ctrl || mods.Input.meta)
                     && kind_name store (focused t) = "textarea"
                     && not
                          (Lui_store.bool_prop store (focused t) "submit-on-enter"
                           && not mods.Input.shift))
              then t.suppress_return_commit <- true;
              run_text s' m
            end
            else if Lui_focus.focused t.focus <> 0
                    && ((not focused_list) || focused_list_activation) then begin
              let node = Lui_focus.focused t.focus in
              let g', m =
                Lui_gesture.control_key store t.gesture
                  ~node
                  ~key:(conv_key key) ~mods:(conv_mods mods)
              in
              t.gesture <- g';
              if m <> [] then begin
                on_component_input ();
                t.suppress_space_commit <- key = Input.Space;
                if (key = Input.Return || key = Input.Space)
                   && Lui_query.pressable_text store node then
                  t.held_text_activation_keys <- key :: t.held_text_activation_keys
              end;
              run m
            end else begin
              let scope =
                Option.value ~default:0
                  (Lui_overlay.modal_scope ~fit_hidden:t.fit_child_hidden store t.overlay)
              in
              let g', m =
                Lui_gesture.list_key store t.gesture ~scope
                  ~content_rect:t.content_rect ~key:(conv_key key)
                  ~mods:(conv_mods mods)
              in
              t.gesture <- g';
              if focused_list && g'.hl <> 0 && g'.hl <> focused t then begin
                focus_move ~kbd:true t store g'.hl;
                emit_all [Focus_changed g'.hl]
              end;
              run m
            end)
       end
     | Input.Resize (w, h) -> acts := Resize_host (w, h) :: !acts
     | Input.Wheel (dx, dy) ->
       let path = wheel_hit t ?spatial store rects in
       let s', m =
         Lui_scroll.wheel (senv t) store t.scroll ~path
           ~scale:t.scale ~dx ~dy ~mods:Lui_input.mods_none
       in
       set_scroll t s';
       run m
     | Input.Wheel_mods (dx, dy, mods) ->
       let path = wheel_hit t ?spatial store rects in
       let s', m =
         Lui_scroll.wheel (senv t) store t.scroll ~path
           ~scale:t.scale ~dx ~dy ~mods:(conv_mods mods)
       in
       set_scroll t s';
       run m
     | Input.Drop_file p ->
       (* OS drops land at the pointer's last position on the
          deepest matching target; payloads are namespaced
          ("file:"/"text:") so data-drop-accept prefixes can tell
          them from internal drags *)
       let sx, sy = Lui_pointer.position t.pointer in
       let path =
         hit_path ?spatial store rects ~x:(sx *. t.scale)
           ~y:(sy *. t.scale)
       in
       let d, m =
         Lui_drag.os_drop store t.drag ~path ~payload:("file:" ^ p)
       in
       t.drag <- d;
       run m
     | Input.Drop_text s ->
       let sx, sy = Lui_pointer.position t.pointer in
       let path =
         hit_path ?spatial store rects ~x:(sx *. t.scale)
           ~y:(sy *. t.scale)
       in
       let d, m =
         Lui_drag.os_drop store t.drag ~path ~payload:("text:" ^ s)
       in
       t.drag <- d;
       run m
     | Input.Quit_input -> acts := Quit :: !acts);
    take_blur_actions t store @ List.rev !acts

  let state_of t store id =
    let menu_highlight =
      t.gesture.Lui_gesture.hl <> 0
      && Lui_gesture.menu_row store id
      && active_menu t store = Some t.gesture.Lui_gesture.list_scope
      && Lui_query.is_desc store id t.gesture.Lui_gesture.list_scope
    in
    { Lui_paint.hovered =
        ((if menu_highlight then Lui_gesture.hl t.gesture = id
          else let hovered = Lui_pointer.hovered t.pointer in
            hovered <> 0 && (hovered = id || Lui_query.is_desc store hovered id))
         || Lui_drag.target t.drag = id);
      pressed =
        (Lui_pointer.pressed t.pointer = id
         || Lui_drag.source t.drag = id);
      focused = Lui_focus.focused t.focus = id;
      focus_within = (let focused=Lui_focus.focused t.focus in
        focused <> 0 && (focused=id || Lui_query.is_desc store focused id));
      focus_visible = Lui_focus.focused t.focus = id
        && (Lui_focus.kbd_visible t.focus || Lui_text_input.editable store id);
      selected =
        (bool_prop store id "selected" || Lui_gesture.hl t.gesture = id);
      disabled = not (node_enabled store id) }

  (* Ids whose paint inputs moved outside the store journal: the
     interaction-state slots [state_of] reads, the editing session
     behind the focused node's text ops, menu visibility, and every
     scroll container that moved — a moved offset shifts all
     descendant rects (ops embed them), so the whole subtree
     re-derives. Drains the scroll tables and rolls the snapshot. *)
  (* Returns (hard, soft): hard ids re-plan (interaction state, caret,
     metric thumbs); soft ids merely shifted — scrolled subtrees move
     under unchanged props, so the fragment pass may translate their
     cached ops instead. *)
  let paint_hints t store =
    let h = Hashtbl.create 16 in
    let soft = Hashtbl.create 16 in
    let mark id = if id <> 0 then Hashtbl.replace h id () in
    let mark_soft id = if id <> 0 then Hashtbl.replace soft id () in
    let s = t.paint_snap in
    let drag_src = Lui_drag.source t.drag
    and drop_target = Lui_drag.target t.drag in
    if s.ps_hovered <> hovered t then begin
      let module Nodes = Lui_pointer.Nodes in
      let rec ancestors id nodes =
        if id = 0 then nodes
        else ancestors (Option.value ~default:0 (Lui_store.parent store id)) (Nodes.add id nodes) in
      let before = ancestors s.ps_hovered Nodes.empty
      and after = ancestors (hovered t) Nodes.empty in
      Nodes.iter mark (Nodes.diff before after);
      Nodes.iter mark (Nodes.diff after before)
    end;
    if s.ps_pressed <> pressed t then (mark s.ps_pressed; mark (pressed t));
    if s.ps_focused <> focused t then begin
      let rec mark_group id =
        if id <> 0 then begin
          if Lui_store.prop store id "focus-within-background" <> None
             || Lui_store.prop store id "focus-within-border" <> None then mark id;
          Option.iter mark_group (Lui_store.parent store id)
        end in
      mark s.ps_focused;mark (focused t);
      mark_group s.ps_focused;mark_group (focused t)
    end;
    if s.ps_drop_target <> drop_target then
      (mark s.ps_drop_target; mark drop_target);
    if s.ps_drag_src <> drag_src then (mark s.ps_drag_src; mark drag_src);
    if s.ps_hl <> hl_item t then (mark s.ps_hl; mark (hl_item t));
    if s.ps_menu <> open_menu t then begin
      (* Trigger glyphs can change opacity when their panel opens or closes. *)
      let rec mark_triggers id =
        if kind_name store id = "menu-trigger" then mark id;
        Option.iter mark_triggers (Lui_store.parent store id)
      in
      let mark_menu id = if id <> 0 then (mark id; mark_triggers id) in
      mark_menu s.ps_menu;
      mark_menu (open_menu t)
    end;
    (* Caret/selection/marked/shadow ride the focused node's text
       ops; the ring channel reads focus_visible. *)
    if
      s.ps_caret <> caret t || s.ps_anchor <> sel_anchor t
      || s.ps_marked <> marked t || s.ps_shadow <> shadow t
      || s.ps_focus_vis <> focus_visible t
    then mark (focused t);
    if s.ps_sel_text <> sel_text t then begin
      (match s.ps_sel_text with
       | Some (a, _, b, _) -> mark a; mark b
       | None -> ());
      (match sel_text t with
       | Some (a, _, b, _) -> mark a; mark b
       | None -> ())
    end;
    (* Moved offset: the container's thumb is a hard repaint; every
       descendant just translates. *)
    Hashtbl.iter
      (fun id () ->
        mark id;
        Lui_store.iter_preorder ~root:id store mark_soft)
      t.scrolled;
    Hashtbl.reset t.scrolled;
    (* Range-only change: the thumb metrics, nothing below. *)
    Hashtbl.iter (fun id () -> mark id) t.scroll_metrics;
    Hashtbl.reset t.scroll_metrics;
    t.paint_snap <-
      { ps_hovered = hovered t; ps_pressed = pressed t;
        ps_focused = focused t; ps_drop_target = drop_target;
        ps_drag_src = drag_src; ps_hl = hl_item t;
        ps_menu = open_menu t; ps_caret = caret t;
        ps_anchor = sel_anchor t; ps_sel_text = sel_text t;
        ps_marked = marked t; ps_shadow = shadow t;
        ps_focus_vis = focus_visible t };
    (h, soft)

  let scroll_to ?(axis = Y) t store id off =
    let s', m =
      Lui_scroll.scroll_to ~axis:(conv_axis axis) (senv t) store
        t.scroll id off
    in
    set_scroll t s';
    perform_all t store m

  let scroll_by ?(axis = Y) t store id d =
    let s', m =
      Lui_scroll.scroll_by ~axis:(conv_axis axis) (senv t) store
        t.scroll id d
    in
    set_scroll t s';
    perform_all t store m

  let drop_accepts = Lui_query.drop_accepts

  let scroll_show t store id =
    let s', m = scroll_show_state t store id in
    set_scroll t s';
    perform_all t store m

  let reveal_textarea_caret t store =
    let node = focused t in
    match textarea t store node, t.caret_ops with
    | Some _, Some caret_ops ->
      sync_textarea t store ~node;
      let r = t.content_rect node in
      if Lui_scene.rect_empty r then []
      else
        let ops = caret_ops store node (shadow t) ~lw:r.w ~lh:r.h in
        let x, y, h = ops.c_rect (caret t) in
        let within = Lui_scene.rect x y 2. (Float.max 2. h) in
        let scroll, actions = scroll_show_state ~within t store node in
        set_scroll t scroll;
        perform_all t store actions
    | _ -> []

  (* Repaint pacing: the open menu changing under a fixed layout
     needs a layout invalidation before the next frame. *)
  let want_frame t host =
    if Lui_overlay.menu_moved t.overlay then begin
      Lui_host.invalidate_layout host;
      Lui_host.invalidate_paint host;
      t.overlay <- Lui_overlay.menu_laid_out t.overlay
    end;
    if t.tooltip_layout_dirty then begin
      Lui_host.invalidate_layout host;
      Lui_host.invalidate_paint host;
      t.tooltip_layout_dirty <- false
    end;
    (* A press and release can arrive before the next frame. Compare
       the final state with what was painted to coalesce that click. *)
    t.dirty || t.paint_snap.ps_pressed <> pressed t || Lui_host.wants_repaint host

  let frame_done t =
    t.dirty <- false;
    let pressed = pressed t in
    if t.paint_snap.ps_pressed <> pressed then
      t.paint_snap <- { t.paint_snap with ps_pressed = pressed }
end

module Theme = struct
  let color = color

  (* Dark token table — mirrors the canonical dark tokens in
     platform/native/lui_theme; the lui_theme test cross-checks it. *)
  let palette =
    [ ("background", color 24 24 27 255);
      ("foreground", color 244 244 245 255);
      ("text", color 244 244 245 255);
      ("text-muted", color 161 161 170 255);
      ("card", color 39 39 42 255);
      ("card-foreground", color 244 244 245 255);
      ("popover", color 39 39 42 255);
      ("popover-foreground", color 244 244 245 255);
      ("surface", color 39 39 42 255);
      ("surface-hover", color 50 50 54 255);
      ("surface-pressed", color 60 60 65 255);
      ("primary", color 59 130 246 255);
      ("primary-foreground", color 255 255 255 255);
      ("secondary", color 39 39 42 255);
      ("secondary-foreground", color 244 244 245 255);
      ("background-foreground", color 244 244 245 255);
      ("surface-raised", color 50 50 54 255);
      ("surface-foreground", color 244 244 245 255);
      ("surface-raised-foreground", color 244 244 245 255);
      ("warning-foreground", color 24 24 27 255);
      ("success-foreground", color 24 24 27 255);
      ("info", color 59 130 246 255);
      ("info-foreground", color 255 255 255 255);
      ("glass", color 39 39 42 204);
      ("bar", color 39 39 42 255);
      ("transparent", color 0 0 0 0);
      ("muted", color 39 39 42 255);
      ("muted-foreground", color 161 161 170 255);
      ("accent", color 59 130 246 255);
      ("accent-hover", color 96 165 250 255);
      ("accent-pressed", color 37 99 235 255);
      ("accent-text", color 255 255 255 255);
      ("accent-foreground", color 255 255 255 255);
      (* the surface-gray the old "accent" name meant; apps wanting the
         shadcn hover surface use this. *)
      ("accent-surface", color 50 50 54 255);
      ("destructive", color 239 68 68 255);
      ("destructive-foreground", color 255 255 255 255);
      ("danger", color 239 68 68 255);
      ("warning", color 245 158 11 255);
      ("success", color 34 197 94 255);
      ("border", color 63 63 70 255);
      ("control-border", color 108 108 114 255);
      ("switch-track", color 91 91 97 255);
      ("input", color 63 63 70 255);
      ("ring", color 96 165 250 153);
      ("focus", color 96 165 250 153);
      ("selection", color 59 130 246 102);
      ("scrollbar-thumb", color 255 255 255 89);
      ("inverse", color 244 244 245 255);
      ("inverse-foreground", color 24 24 27 255);
      ("scrim", color 0 0 0 128) ]

  let color_of_hex s =
    let n = String.length s in
    if n < 2 || s.[0] <> '#' then None
    else
      let hex i = int_of_string ("0x" ^ String.sub s i 2) in
      let dup i =
        let c = String.sub s i 1 in
        int_of_string ("0x" ^ c ^ c)
      in
      try
        (match n - 1 with
         | 3 -> Some (color (dup 1) (dup 2) (dup 3) 255)
         | 4 -> Some (color (dup 1) (dup 2) (dup 3) (dup 4))
         | 6 -> Some (color (hex 1) (hex 3) (hex 5) 255)
         | 8 -> Some (color (hex 1) (hex 3) (hex 5) (hex 7))
         | _ -> None)
      with _ -> None

  (* CSS rgb()/rgba() functional notation — comma-separated
     (rgba(67, 63, 56, 0.25)) and modern space/slash forms. *)
  let color_of_fn name =
    let n = String.length name in
    let body pre =
      String.length pre < n
      && String.sub name 0 (String.length pre) = pre
      && name.[n - 1] = ')'
    in
    let inner pre =
      String.sub name (String.length pre) (n - String.length pre - 1)
    in
    let split ch s =
      String.split_on_char ch s
      |> List.map String.trim
      |> List.filter (fun t -> t <> "")
    in
    let chan t =
      let pct = String.length t > 0 && t.[String.length t - 1] = '%' in
      match
        float_of_string_opt
          (if pct then String.sub t 0 (String.length t - 1) else t)
      with
      | Some v -> Some (int_of_float (Float.round (if pct then v /. 100. *. 255. else v)))
      | None -> None
    in
    let alpha t =
      let pct = String.length t > 0 && t.[String.length t - 1] = '%' in
      match
        float_of_string_opt
          (if pct then String.sub t 0 (String.length t - 1) else t)
      with
      | Some v when Float.is_finite v ->
        Some
          (int_of_float
             (Float.round
                (if pct then v /. 100. *. 255.
                 else if v <= 1. then v *. 255.
                 else v)))
      | _ -> None
    in
    let emit comps a =
      match List.map chan comps with
      | [ Some r; Some g; Some b ] ->
        Some (color r g b (Option.value a ~default:255))
      | _ -> None
    in
    (* Modern HSL accepts independent number/percentage saturation and
       lightness channels; comma-separated HSL requires percentages. *)
    let hsl_channel modern t =
      let n = String.length t in
      let percentage = n > 0 && t.[n - 1] = '%' in
      if not (percentage || modern) then None
      else
        match float_of_string_opt
          (if percentage then String.sub t 0 (n - 1) else t) with
        | Some value when Float.is_finite value -> Some value
        | _ -> None
    in
    let hsl_emit modern comps a =
      let hue t =
        let t =
          if String.ends_with ~suffix:"deg" t then
            String.sub t 0 (String.length t - 3)
          else t
        in
        match float_of_string_opt t with
        | Some value when Float.is_finite value -> Some value
        | _ -> None
      in
      match comps with
      | [ h; s; l ] -> (
        match hue h, hsl_channel modern s, hsl_channel modern l with
        | Some h, Some s, Some l ->
          let h =
            let h = Float.rem h 360. in
            if h < 0. then h +. 360. else h
          in
          let s = Float.max 0. (Float.min 1. (s /. 100.)) in
          let l = Float.max 0. (Float.min 1. (l /. 100.)) in
          let c = (1. -. Float.abs (2. *. l -. 1.)) *. s in
          let hp = h /. 60. in
          let x = c *. (1. -. Float.abs (Float.rem hp 2. -. 1.)) in
          let r1, g1, b1 =
            if hp < 1. then (c, x, 0.)
            else if hp < 2. then (x, c, 0.)
            else if hp < 3. then (0., c, x)
            else if hp < 4. then (0., x, c)
            else if hp < 5. then (x, 0., c)
            else (c, 0., x)
          in
          let m = l -. (c /. 2.) in
          let ch v = int_of_float (Float.round ((v +. m) *. 255.)) in
          Some
            (color (ch r1) (ch g1) (ch b1) (Option.value a ~default:255))
        | _ -> None)
      | _ -> None
    in
    let pre, is_hsl =
      if body "hsla(" then (Some "hsla(", true)
      else if body "hsl(" then (Some "hsl(", true)
      else if body "rgba(" then (Some "rgba(", false)
      else if body "rgb(" then (Some "rgb(", false)
      else (None, false)
    in
    match pre with
    | None -> None
    | Some p -> (
      let emit_color modern comps opacity =
        if is_hsl then hsl_emit modern comps opacity else emit comps opacity in
      let with_alpha modern comps raw =
        match alpha raw with
        | Some opacity -> emit_color modern comps (Some opacity)
        | None -> None in
      let inner = inner p in
      match split ',' inner with
      | [ a; b; c ] -> emit_color false [ a; b; c ] None
      | [ a; b; c; d ] -> with_alpha false [ a; b; c ] d
      | _ -> (
        match split '/' inner with
        | [ core ] -> emit_color true (split ' ' core) None
        | [ core; a ] -> with_alpha true (split ' ' core) a
        | _ -> None))

  let color_of name =
    match List.assoc_opt name palette with
    | Some c -> Some c
    | None -> (
      if name = "transparent" then Some (color 0 0 0 0)
      else
        match color_of_hex name with
        | Some _ as c -> c
        | None -> color_of_fn name)
end

module Checksum = struct
  (* FNV-1a 64-bit over a canonical op description, so identical
     scenes on any platform produce the same digest. *)
  type t = { mutable hash : int64 }

  let create () = { hash = 0xcbf29ce484222325L }

  let add_int t v =
    let x = Int64.of_int (v land 0x3fffffff) in
    t.hash <- Int64.mul (Int64.logxor t.hash x) 0x100000001b3L

  let add_float t v = add_int t (int_of_float (v *. 64.))

  let add_color t (c : color) =
    add_int t c.r; add_int t c.g; add_int t c.b; add_int t c.a

  let add_rect t (r : rect) =
    add_float t r.x; add_float t r.y; add_float t r.w; add_float t r.h

  let add_paint t = function
    | Solid -> add_int t 0
    | Linear -> add_int t 1
    | Oklab -> add_int t 2
    | Stripes -> add_int t 3

  let add_radii t (a, b, c, d) =
    add_float t a; add_float t b; add_float t c; add_float t d

  let add_bool t b = add_int t (if b then 1 else 0)

  let add_op t = function
    | Fill o ->
      add_int t 10;
      add_rect t o.frect;
      add_radii t o.fradii;
      add_bool t o.fcontinuous;
      add_color t o.fcolor;
      add_paint t o.fpaint;
      add_color t o.fcolor2;
      add_radii t o.fgradient;
      add_radii t o.fborder;
      add_color t o.fborder_color;
      add_bool t o.fdashed;
      add_int t o.fwide;
      add_float t o.fopacity
    | Shadow o ->
      add_int t 11;
      add_rect t o.srect;
      add_radii t o.sradii;
      add_bool t o.scontinuous;
      add_color t o.scolor;
      add_float t o.sblur;
      add_bool t o.sinset;
      add_rect t o.scast;
      add_radii t o.scast_radii;
      add_bool t o.scast_continuous;
      add_int t o.swide;
      add_float t o.sopacity
    | Glyphs o ->
      add_int t 20;
      add_int t o.gstart; add_int t o.gend;
      add_paint t o.gpaint;
      add_color t o.gcolor; add_color t o.gcolor2;
      add_radii t o.ggradient;
      add_int t o.gwide2; add_float t o.gopacity
    | Image o ->
      add_int t 30;
      add_rect t o.irect2;
      add_radii t o.iradii;
      add_bool t o.icontinuous;
      add_int t o.iimage.iid; add_int t o.iimage.iversion;
      add_rect t o.isrc;
      add_bool t o.igrayscale;
      add_float t o.iopacity
    | Push_clip o ->
      add_int t 1;
      add_rect t o.crect;
      add_radii t o.cradii;
      add_bool t o.ccontinuous
    | Pop_clip -> add_int t 2
    | Effect o ->
      add_int t 40;
      add_rect t o.edrect;
      add_radii t o.edradii;
      add_bool t o.edcontinuous;
      add_int t o.edindex;
      add_float t o.edopacity
    | Hole o ->
      add_int t 50;
      add_rect t o.hrect;
      add_radii t o.hradii;
      add_bool t o.hcontinuous;
      add_float t o.hopacity
    | Vector o ->
      add_int t 60;
      add_rect t o.vbounds;
      add_color t o.vcolor;
      add_float t o.vopacity;
      Array.iter
        (fun span ->
          add_rect t span.vsrect;
          add_float t span.vsalpha)
        o.vspans

  let add_scene t (s : Lui_scene.t) =
    add_int t s.width;
    add_int t s.height;
    List.iter (add_op t) s.ops;
    List.iter
      (fun g ->
        add_float t g.gbox.gx; add_float t g.gbox.gy;
        add_float t g.gbox.gw; add_float t g.gbox.gh;
        add_color t g.gcolor;
        add_int t (if g.gcolored then 1 else 0))
      s.glyphs

  let value t = t.hash
end

module Frame = struct
  (* Per-surface frame scheduler — the "mark dirty → frame callback →
     present" half of the pipeline contract

       event → action queue → stabilize → patch flush → mark dirty →
       frame callback → layout/scene → present

     Mutations never draw: they [request_frame]. The driver's frame
     callback [poll]s and only a [Present] decision lays out, rebuilds
     the scene and presents. [poll] also carries the pacing contract:
     a shown surface runs at the monitor's refresh rate (a vsync
     swap paces itself, so it presents whenever dirty), a hidden or
     minimized surface is throttled to the background cadence — it
     still presents occasionally so previews and screenshots stay
     live, just ~60x cheaper — and a clean surface is [Idle], telling
     the driver it may sleep until an event wakes the loop. *)
  type visibility =
    | Shown
    | Hidden
    | Minimized

  type decision =
    | Present  (** run layout/scene/present now *)
    | Wait_ms of float  (** present pending; ms until the deadline *)
    | Idle  (** nothing pending — the loop may sleep for events *)

  type t = {
    mutable dirty : bool;
    mutable visibility : visibility;
    mutable refresh_hz : float;
    mutable bg_period_ms : float;
    mutable last_present_ms : float;
    mutable tick_deadline_ms : float option;
  }

  let create () =
    { dirty = true;  (* the first frame always paints *)
      visibility = Shown;
      refresh_hz = 60.;
      bg_period_ms = 250.;
      last_present_ms = Float.neg_infinity;
      tick_deadline_ms = None }

  let request_frame t = t.dirty <- true
  let dirty t = t.dirty
  let visibility t = t.visibility
  let refresh_hz t = t.refresh_hz

  let set_visibility t v =
    if v <> t.visibility then begin
      t.visibility <- v;
      (* Back on screen: present fresh content regardless of when the
         surface last painted. *)
      if v = Shown then t.dirty <- true
    end

  let set_refresh_hz t hz =
    if hz > 0. && hz <= 1000. then t.refresh_hz <- hz

  let set_bg_period_ms t ms =
    if ms > 0. then t.bg_period_ms <- ms

  (* The cadence a visibility allows: refresh-rate pacing while shown,
     the background period while throttled. *)
  let period_ms t =
    match t.visibility with
    | Shown -> 1000. /. t.refresh_hz
    | Hidden | Minimized -> t.bg_period_ms

  let poll t ~now_ms ~vsync =
    if not t.dirty then Idle
    else if vsync then Present
    else begin
      let next = t.last_present_ms +. period_ms t in
      if now_ms >= next then Present
      else Wait_ms (next -. now_ms)
    end

  let poll_display_link t ~now_ms ~ready =
    if not t.dirty then Idle
    else if ready () then Present
    else
      let deadline = match t.tick_deadline_ms with
        | Some deadline -> deadline
        | None ->
          let deadline = now_ms +. 3. *. period_ms t in
          t.tick_deadline_ms <- Some deadline;
          deadline in
      if now_ms >= deadline then Present else Wait_ms (deadline -. now_ms)

  let presented t ~now_ms =
    t.dirty <- false;
    t.tick_deadline_ms <- None;
    t.last_present_ms <- now_ms
end

module Presentation_meter = struct
  type t = {
    mutable since_ms : float;
    mutable baseline : int;
    mutable last_ms : float;
    mutable last_count : int;
  }

  let create ~now_ms ~displayed_frames =
    if not (Float.is_finite now_ms) || displayed_frames < 0 then
      invalid_arg "invalid presentation baseline";
    { since_ms = now_ms; baseline = displayed_frames;
      last_ms = now_ms; last_count = displayed_frames }

  let sample t ~now_ms ~displayed_frames =
    if not (Float.is_finite now_ms) || now_ms < t.last_ms
       || displayed_frames < t.last_count then
      invalid_arg "presentation counters must be monotonic";
    t.last_ms <- now_ms;
    t.last_count <- displayed_frames;
    let elapsed = now_ms -. t.since_ms in
    if elapsed < 1000. then None
    else begin
      let fps = float (displayed_frames - t.baseline) *. 1000. /. elapsed in
      t.since_ms <- now_ms;
      t.baseline <- displayed_frames;
      Some fps
    end
end

module Renderer_ladder = struct
  (* The renderer-ladder walk shared by the platform drivers. A ladder
     is an ordered list of backend rungs (Vulkan/Gl/Cpu/Noop on Linux,
     D3d11/Gl/Cpu/Noop on Windows): [walk] tries each rung's init left
     to right — [try_rung] returning [None] steps down — and records
     the untried tail so a mid-render failure can [demote] the active
     rung and resume the walk below it. The platform supplies the
     per-rung init (SDL/GL/Vulkan/D3D11 specifics), a [release] for
     the dropped rung's resources and an optional [before_walk] hook
     (the SDL driver re-creates its window there when the next rung
     needs different flags); the sequencing, loss logging and the
     exception-catching [renderer_live] wrapper live here once so the
     fallback path can be exercised off-device. *)

  type 'a attempt = {
    renderer : Lui_host.renderer;
    state : 'a;
        (** rung payload the driver reads back — e.g. the live-GL flag
            or the D3D11 device held for shutdown *)
  }

  type ('rung, 'a) t = {
    warn : string -> unit;
    release : 'a attempt -> unit;
    before_walk : 'rung list -> unit;
    exhausted_msg : string;
    noop : 'a attempt;
    try_rung : 'rung -> rest:'rung list -> 'a attempt option;
    mutable remaining : 'rung list;
    mutable active : 'a attempt;
  }

  let rec walk t = function
    | [] ->
      t.remaining <- [];
      t.warn t.exhausted_msg;
      t.noop
    | rung :: rest ->
      (* The tail lands in [remaining] before the try so a later
         demote resumes strictly below the active rung — a backend
         that already lost its device is never retried. *)
      t.remaining <- rest;
      (match t.try_rung rung ~rest with
       | Some a -> a
       | None -> walk t rest)

  let create ~warn ~release ?(before_walk = fun _ -> ())
      ?(exhausted_msg =
        "all renderer rungs failed; using no-op loop renderer")
      ~noop ~try_rung rungs =
    let t =
      { warn; release; before_walk; exhausted_msg; noop; try_rung;
        remaining = []; active = noop }
    in
    t.active <- walk t rungs;
    t

  let active t = t.active
  let remaining t = t.remaining

  let demote t ~reason =
    t.warn
      (Printf.sprintf "renderer %s lost (%s); stepping down the ladder"
         t.active.renderer.Lui_host.name reason);
    t.release t.active;
    t.before_walk t.remaining;
    t.active <- walk t t.remaining

  (* The host owns a stable record whose render delegates to the live
     rung, so a demote needs no host rebuild. *)
  let renderer_live t =
    { Lui_host.name = "lui (resilient)";
      render =
        (fun s ->
           try t.active.renderer.Lui_host.render s
           with exn ->
             demote t ~reason:(Printexc.to_string exn);
             t.active.renderer.Lui_host.render s) }
end

module Multi = struct
  (* Multi-window manager: a registry of independent surfaces. Each
     surface owns a full pipeline — host (store, layout, scene,
     renderer), interaction state ([Ui.t]) and hit-test mirror —
     so windows never share app state and every window can render a
     different view onto the same app kind. The driver payload ['d]
     keeps this layer backend-free: the SDL driver stores its OS
     window handle/context there, tests store [unit].

     Window-model decision (documented here since it shapes the whole
     design): N independent surfaces was picked over one shared store
     rendered into several windows or a wire-level window node.
     Reasons:
       - The wire protocol has no window/subtree kind; adding one
         would change shared modules and every consumer, not just
         this host.
       - [Lui_host] fuses store + layout + scene per surface; a
         shared store across windows would need scene fan-out in
         host, while independent hosts need zero core changes.
       - Independent surfaces give per-window checksums, apps and
         a11y trees for free, and closing a window tears down just
         its own pipeline.
     Cost: N windows can't show live views of one model (each has
     its own app instance). For the desktop backend that is the
     intended semantic anyway. *)

  type 'd surface = {
    mutable id : int;        (** Registry key; the SDL driver uses
                                 [SDL_GetWindowID], tests use any int.
                                 Mutable because a backend demote
                                 recreates the OS window, which mints
                                 a fresh id — see [rekey]. *)
    host : Lui_host.t;
    ui : Ui.t;
    rects : Rects.t;
    driver : 'd;
    mutable logical_w : int; (** Window size in logical units, as
                                 reported by resize events. *)
    mutable logical_h : int;
    mutable drawable_w : int; (** Backing pixels last applied. *)
    mutable drawable_h : int;
    scale_cell : float ref;  (** Backing scale drawable/logical; shared
                                 with the hooks/text engine of this
                                 surface's host. *)
    mutable display : int;   (** Display index last seen (-1 unknown);
                                 managed by the driver for monitor
                                 crossing detection. *)
  }

  type 'd t = {
    wins : (int, 'd surface) Hashtbl.t;
    mutable order : int list;  (** Registration order: deterministic
                                   iteration for tests/headless. *)
    mutable focused_id : int;  (** 0 = no window focused *)
  }

  let create () = { wins = Hashtbl.create 8; order = []; focused_id = 0 }

  let make_surface ~id ~host ~driver ~ui ~rects ~scale_cell ~w ~h =
    { id; host; ui; rects; driver;
      logical_w = w; logical_h = h;
      drawable_w = int_of_float (float w *. !scale_cell);
      drawable_h = int_of_float (float h *. !scale_cell);
      scale_cell; display = -1 }

  let register t s =
    Hashtbl.replace t.wins s.id s;
    if not (List.mem s.id t.order) then t.order <- t.order @ [ s.id ]

  let unregister t id =
    match Hashtbl.find_opt t.wins id with
    | Some s ->
      Hashtbl.remove t.wins id;
      t.order <- List.filter (fun i -> i <> id) t.order;
      if t.focused_id = id then t.focused_id <- 0;
      Some s
    | None -> None

  (* The OS window was recreated under a new id (e.g. a renderer demote
     replaces the SDL window): re-key the surface without disturbing
     registration order or the focused-window slot. *)
  let rekey t old_id new_id =
    match Hashtbl.find_opt t.wins old_id with
    | None -> false
    | Some s ->
      Hashtbl.remove t.wins old_id;
      s.id <- new_id;
      Hashtbl.replace t.wins new_id s;
      t.order <-
        List.map (fun i -> if i = old_id then new_id else i) t.order;
      if t.focused_id = old_id then t.focused_id <- new_id;
      true

  let find t id = Hashtbl.find_opt t.wins id
  let count t = List.length t.order
  let iter t f =
    List.iter
      (fun id -> match Hashtbl.find_opt t.wins id with
         | Some s -> f s
         | None -> ())
      t.order
  let focused t = t.focused_id
  let set_focused t id =
    t.focused_id <- id

  let clear_focus t = t.focused_id <- 0

  let find_focused t =
    match Hashtbl.find_opt t.wins t.focused_id with
    | Some s -> Some s
    | None -> (match t.order with
        | id :: _ -> Hashtbl.find_opt t.wins id
        | [] -> None)

  let first t =
    match t.order with
    | id :: _ -> Hashtbl.find_opt t.wins id
    | [] -> None

  let last t =
    match List.rev t.order with
    | id :: _ -> Hashtbl.find_opt t.wins id
    | [] -> None

  let any t p =
    let hit = ref false in
    iter t (fun s -> if p s then hit := true);
    !hit

  let dispatch s input = Ui.handle s.ui (Lui_host.store s.host) s.rects input

  let drawable_scale dw w =
    Float.max 0.01 (float dw /. float (max 1 w))

  let apply_logical_size s ~w ~h =
    s.logical_w <- w;
    s.logical_h <- h

  let apply_drawable s ~dw ~dh =
    let ns = drawable_scale dw s.logical_w in
    if dw = s.drawable_w && dh = s.drawable_h
       && abs_float (ns -. !(s.scale_cell)) < 0.0001
    then false
    else begin
      s.drawable_w <- dw;
      s.drawable_h <- dh;
      s.scale_cell := ns;
      Ui.set_scale s.ui ns;
      Lui_host.resize s.host ~width:dw ~height:dh ~scale:ns;
      true
    end

  let scale s = !(s.scale_cell)
end

(** Shared native host assembly: the wiring every window driver used
    to hand-roll — the real layout engine synced per repaint, paint
    hooks (theme colors, scroll metrics, IME marked-text overlay,
    shadows), trigger-menu visibility, the pointer-anchored context
    menu, the scroll-offset-shifted hit-test mirror, the scroll caps
    that let wheel input find a target, and the IME caret anchor.
    Platform drivers keep only OS event translation, window
    management and frame presentation; everything else lives here so
    macOS, Linux and Windows paint and hit-test identically. *)
module Assembly = struct
  module Node_ids = Set.Make (Int)

  (* The platform text engine reduced to the three callbacks the
     shared wiring needs: glyph measure for layout/caret math,
     glyph-run emission for the paint hook, and layout-accurate point
     hit resolution for caret/selection. Each driver's
     [Lui_window_text] satisfies this directly. *)
  type text = {
    measure : int -> string -> float * float;
    text_ops : int -> rect -> color -> string -> op list;
    hit_text :
      int -> string -> lx:float -> ly:float -> lw:float -> lh:float ->
      int;
    caret_ops :
      int -> string -> lw:float -> lh:float -> Ui.caret_ops;
  }

  (* [populate] and [caret_rect] are stored closures rather than
     module functions because they capture the pre-host cells
     (host_cell / shift memo / scale) the hooks also capture. *)
  type t = {
    host : Lui_host.t;
    ui : Ui.t;
    rects : Rects.t;         (* hit-test mirror, device px *)
    scale_cell : float ref;  (* shared with the hooks/text engine *)
    engine_rect : int -> rect;
        (** Unshifted engine rect — content-space input for
            [scroll_show]/visible-range. *)
    populate : unit -> action list;
        (** rebuild the hit mirror + scroll caps, fold measured anchor
            drift back into scroll offsets — the VisibleRange
            dispatches those corrections produce come back for the
            driver to apply *)
    take_fitting_visibility_changes : unit -> int list;
    caret_rect : unit -> rect;
        (** Focused field's caret rect, device px — candidate-window
            anchor while composing. *)
    ime_range_rect : Lui_ime.range -> rect option;
    ime_marked_caret_rect : string -> int -> rect option;
    spatial_hit : unit -> Lui_spatial.t option;
        (** Fresh subtree-bound index for {!Ui.handle} — [None] until
            the first {!populate} has produced rects. *)
  }

  let host t = t.host
  let ui t = t.ui
  let rects t = t.rects
  let scale_cell t = t.scale_cell
  let engine_rect t = t.engine_rect
  let populate t = t.populate ()
  let take_fitting_visibility_changes t = t.take_fitting_visibility_changes ()
  let caret_rect t = t.caret_rect ()
  let store t = Lui_host.store t.host
  let ime_surrounding t = Ui.ime_surrounding t.ui (store t)
  let ime_range_rect t range = t.ime_range_rect range
  let ime_marked_caret_rect t text at = t.ime_marked_caret_rect text at
  let ime_replace t range text = Ui.ime_replace t.ui (store t) range text
  let handle t input =
    Ui.handle ?spatial:(t.spatial_hit ()) t.ui (store t) t.rects input
  let store_changed t = Ui.store_changed t.ui (store t)

  (* One frame's paint path: the engine re-syncs inside
     [Lui_host.repaint], then the hit mirror and scroll caps are
     rebuilt from the fresh rects — always in this order, on every
     platform. Returns the frame bytes plus the actions populate's
     anchor-drift corrections produced. *)
  let repaint t =
    (* Interaction-state diffs reach the fragment pass through the
       host's hint table — the store journal cannot see them. *)
    let hard, soft = Ui.paint_hints t.ui (store t) in
    Hashtbl.iter
      (fun id () -> Lui_host.note_paint t.host id)
      hard;
    Hashtbl.iter
      (fun id () -> Lui_host.note_moved t.host id)
      soft;
    let px = Lui_host.repaint t.host in
    let acts = t.populate () in
    (px, acts)

  let backend t profile = Lui_host.backend t.host profile

  let first_autofocus t =
    List.find_opt
      (fun id -> bool_prop (store t) id "autofocus")
      (Lui_store.preorder (store t))

  let create ?layout ~scale_cell ~(text : text) ~renderer ~width ~height
      () =
    (* Destructure once. [emit_text] is renamed deliberately: inside a
       [Lui_paint.{ }] record literal the module's own [text_ops]
       function is in scope and would shadow the field binding. *)
    let ({ measure; text_ops = emit_text; hit_text; caret_ops } : text) =
      text
    in
    let host_cell = ref None in
    let rects = Rects.create () in
    let ui = Ui.create () in
    Ui.set_scale ui !scale_cell;
    let store_of () = Lui_host.store (Option.get !host_cell) in
    (* Rect lookups for paint and hit tests, all in device px.
       [engine_rect] is the layout engine's placement; a node shifts
       up by the scroll offsets of its scrollable ancestors; a scroll
       container's extent is the unshifted span of its
       descendants. *)
    let engine_rect id =
      match !host_cell with
      | Some h ->
        Option.value ~default:Rects.zero (Lui_host.layout_rect h id)
      | None -> Rects.zero
    in
    let shifted_rect id =
      Option.value ~default:Rects.zero
        (Option.bind !host_cell (fun h -> Lui_host.presented_rect h id)) in
    let content_box id = content_bounds ~store:(store_of ()) ~rect_of:engine_rect id in
    (* Virtual-list viewport feed: the node's content-space visible
       range — its own scroll offset plus how far the frame clip has
       scrolled into its (shifted) box. Outer scroller clips are not
       tracked, so a clipped-away list just mounts a few extra
       rows. *)
    let vport_of id =
      if Lui_store.kind (store_of ()) id <> "virtual-list" then None
      else begin
        let shifted = shifted_rect id in
        let scn =
          match !host_cell with
          | Some h -> Lui_host.scene h
          | None -> failwith "vport before host"
        in
        let frame =
          Lui_scene.rect 0. 0. (float scn.Lui_scene.width)
            (float scn.Lui_scene.height)
        in
        let clip = Lui_scene.rect_intersect shifted frame in
        Some
          ( Ui.scroll_offset ui id
            +. Float.max 0. (clip.Lui_scene.y -. shifted.Lui_scene.y),
            Float.max 0. clip.Lui_scene.h )
      end
    in
    let vport_of id =
      match !host_cell with
      | Some _ -> vport_of id
      | None -> None
    in
    let hooks =
      Lui_paint.
        { Lui_paint.default_hooks with color_of = Theme.color_of;
          hidden = (fun _ -> false);
          state_of =
            (fun id ->
               match !host_cell with
               | Some h -> Ui.state_of ui (Lui_host.store h) id
               | None -> Lui_paint.state_neutral);
          mounted_children =
            (fun id ->
               match !host_cell with
               | Some h -> Lui_host.layout_mounted_children h id
               | None -> None);
          scroll_of =
            (fun id ->
               let horizontal = Lui_paint.horizontal_scrollbar (store_of ()) id in
               let cap = (if horizontal then Ui.scroll_cap_x else Ui.scroll_cap) ui id in
               if cap <= 0.001 || not (Ui.scrollbar_visible ui id) then None
               else if horizontal then
                 let width = (engine_rect id).Lui_scene.w in
                 Some Lui_paint.{ sm_offset = Ui.scroll_offset_x ui id /. cap;
                                  sm_extent = width /. (width +. cap) }
               else
                 let cr = engine_rect id in
                 let content =
                   match
                     !host_cell
                     |> Option.map (fun h ->
                            Lui_host.layout_virtual_extent h id)
                     |> Option.join
                   with
                   | Some ext -> Float.max ext 0.001
                   | None ->
                     let _, _, _, bot = content_box id in
                     Float.max (bot -. cr.y) 0.001
                 in
                 Some
                   Lui_paint.
                     { sm_offset = Ui.scroll_offset ui id /. cap;
                       sm_extent =
                         Float.min 1. (cr.h /. content) });
          text_ops =
            (fun id r fg s ->
               let ops = emit_text id r fg s in
               let marked = Ui.marked ui in
               if marked = "" || id <> Ui.focused ui then ops
               else begin
                 (* Composition overlay: marked text drawn underlined
                    at the caret of the focused field. It is
                    paint-only — never dispatched — and cleared the
                    moment the composition commits or cancels. When
                    the node's text prop is empty [s] is the
                    placeholder: drop its glyphs so the marked string
                    paints alone. *)
                 let caret =
                   min (Ui.caret ui) (String.length (Ui.shadow ui))
                 in
                 let ops =
                   let has_text =
                     match !host_cell with
                     | Some h -> (
                       match
                         Lui_store.prop (Lui_host.store h) id "text"
                       with
                       | Some (Lui_protocol.StringValue v) -> v <> ""
                       | _ -> false)
                     | None -> false
                   in
                   if has_text then ops else []
                 in
                 (* The caret's real position inside the laid-out
                    shadow — the same rect the IME candidate anchor
                    uses, so marked text and its underline land where
                    the commit will insert. *)
                 let cx, _, _ =
                   (caret_ops id (Ui.shadow ui) ~lw:r.Lui_scene.w
                      ~lh:r.Lui_scene.h)
                     .Ui.c_rect caret
                 in
                 let mw, mh = measure id marked in
                 let underline =
                   Lui_scene.Fill
                     { frect =
                         Lui_scene.rect
                           (r.Lui_scene.x +. cx)
                           (r.Lui_scene.y
                            +. (r.Lui_scene.h +. mh) /. 2. -. 2.)
                           mw 2.;
                       fradii = (0., 0., 0., 0.); fcontinuous = false;
                       fcolor = fg; fpaint = Lui_scene.Solid;
                       fcolor2 = fg;
                       fgradient = (0., 0., 0., 0.);
                       fborder = (0., 0., 0., 0.);
                       fborder_color = Lui_scene.color 0 0 0 0;
                       fdashed = false; fwide = 0; fopacity = 1. }
                 in
                 let mr = { r with Lui_scene.x = r.Lui_scene.x +. cx } in
                 ops @ [ underline ] @ emit_text id mr fg marked
               end);
          image_of = (fun _ -> None);
          image_in = (fun _ _ -> None);
          shadow_of = Lui_paint.parse_shadows Theme.color_of }
    in
    let host =
      Lui_host.create ~hooks ?layout
        (* Measure the selected label/title/text plus implicit control slots.
           Flex adds authored padding and borders around that content once. *)
        ~measure:(fun id s _w _h ->
          let w, h = measure id s in
          let tp = Lui_paint.text_measure_placement_of (store_of ()) id in
          let sc = !scale_cell in
          Some
            (w +. ((tp.tp_pad_left +. tp.tp_pad_right) *. sc),
             h +. ((tp.tp_pad_top +. tp.tp_pad_bottom) *. sc)))
        ~renderer ~width ~height ~scale:!scale_cell ()
    in
    host_cell := Some host;
    let store = Lui_host.store host in
    Lui_host.set_scroll_offsets host ~epoch:(fun () -> Ui.scroll_epoch ui)
      ~x:(Ui.scroll_offset_x ui) ~y:(Ui.scroll_offset ui);
    Ui.set_presented_rect ui ~frame:(Lui_host.presented_frame host)
      ~fit_child_hidden:(Lui_host.fit_child_hidden host)
      ~frame_at_scroll:(Lui_host.presented_frame_at_scroll host)
      ~reveal_below_sticky:(Lui_host.reveal_below_sticky host)
      (Lui_host.presented_rect host);
    Lui_host.set_anchor_shift host (Ui.anchor_shift ui store);
    (* Trigger-owned menu panels stay hidden until opened; the
       predicate reads the interaction state's mutable open-menu slot
       each sync. *)
    Lui_host.set_hidden host (Some (fun id -> Ui.hidden ui store id));
    (* Unanchored context menus open at the pointer. The anchor feeds
       [refine_popups] only while a context-menu is open — reporting
       the live pointer position unconditionally would defeat the
       layout memo on every pointer-driven repaint, so the accessor
       returns [None] the rest of the time. *)
    let ctx_anchor () =
      match Ui.open_menu ui with
      | 0 -> None
      | id when Lui_store.kind store id = "context-menu" ->
        Some (Ui.pointer ui)
      | _ -> None
    in
    Lui_host.set_ctx_anchor host (Some ctx_anchor);
    (* Virtual lists: feed each node's content-space visible range
       during layout sync so only the mounted window is
       materialized; a scroll move repaints and the re-sync re-reads
       this feed — the scroll-driven remount. *)
    Lui_host.set_vport host vport_of;
    (* The spatial index over the hit mirror — see [Lui_spatial]. It
       is rebuilt lazily whenever the rects or store shape it was
       derived from moved on; [sp_key] records the geometry inputs
       [populate] built the mirror under so [spatial_index] can tell
       a stale snapshot from a fresh one. The key must cover
       everything that moves resolved rects: store contents,
       host-side layout invalidations (font loads, menu visibility),
       scroll offsets, the live context anchor, scale and viewport
       size. *)
    let geom_key () =
      let scn = Lui_host.scene host in
      ( Lui_store.revision store, Lui_host.invalidation_count host,
        Ui.scroll_epoch ui, ctx_anchor (), !scale_cell,
        scn.Lui_scene.width, scn.Lui_scene.height )
    in
    let sp_key = ref None in
    let sp_idx = ref None in
    let spatial_index () =
      let rev = Lui_store.revision store in
      match !sp_idx with
      | Some (k, r, idx) when k = !sp_key && r = rev -> idx
      | _ ->
        let idx =
          Lui_spatial.build Lui_paint.spatial_env store
            ~rect_of:(Rects.get rects)
        in
        sp_idx := Some (!sp_key, rev, idx);
        idx
    in
    let spatial_for_hit () =
      match !sp_key with
      | Some _ -> Some (spatial_index ())
      | None -> None
    in
    (* Populate the hit-test mirror from the layout engine: each
       node's shifted rect clipped to its scrollable ancestors'
       viewports (so scrolled-off content can't be hit), then each
       scroll container's range on both axes from its unshifted
       content extent. Runs after every repaint while the engine is
       fresh. *)
    (* Scroll-container ids memoized on the store revision: a scroll
       frame changes no props, so the cap refresh below does not
       re-walk the whole tree on every frame (a 100k-row list has ~3
       scrollables). *)
    let scrollables = ref (-1, []) in
    let fit_child_hidden = Lui_host.fit_child_hidden host in
    let hidden_candidates = ref Node_ids.empty in
    let reported_hidden_candidates = ref Node_ids.empty in
    let take_fitting_visibility_changes () =
      let previous = !reported_hidden_candidates in
      let current = !hidden_candidates in
      reported_hidden_candidates := current;
      Node_ids.elements (Node_ids.union (Node_ids.diff previous current)
        (Node_ids.diff current previous))
    in
    let reported_frames = Hashtbl.create 8 in
    let populate () =
      Hashtbl.reset rects;
      let hidden = ref Node_ids.empty in
      let frame_actions = ref [] in
      let live_frame_nodes = ref Node_ids.empty in
      (* Use the same scroll and position resolution as paint. *)
      let scn = Lui_host.scene host in
      let viewport =
        Lui_scene.rect 0. 0. (float scn.Lui_scene.width)
          (float scn.Lui_scene.height)
      in
      let rec visit id ~parent_r =
        if fit_child_hidden id then hidden := Node_ids.add id !hidden;
        let resolved =
          Lui_paint.resolve_rect ~scale:!scale_cell ~viewport store id
            (Lui_store.kind store id)
            (Lui_host.paint_layout host id) parent_r
        in
        (* Clipping is NOT baked in: the shared hit walk recomputes the
           exact stacking/clip context (clip kinds, promoted popups
           escaping ancestor clips), so each node keeps its full
           resolved box. *)
        Hashtbl.replace rects id resolved;
        if bool_prop store id "frame-enabled" then begin
          live_frame_nodes := Node_ids.add id !live_frame_nodes;
          let logical v = v /. !scale_cell in
          let x = logical (resolved.Lui_scene.x -. parent_r.Lui_scene.x)
          and y = logical (resolved.Lui_scene.y -. parent_r.Lui_scene.y)
          and width = logical resolved.Lui_scene.w
          and height = logical resolved.Lui_scene.h in
          let candidate = FrameChanged (id, x, y, width, height) in
          if event_supported store id candidate then begin
            let frame = (x, y, width, height) in
            match Hashtbl.find_opt reported_frames id with
            | Some previous when previous = frame -> ()
            | _ ->
                Hashtbl.replace reported_frames id frame;
                frame_actions := Dispatch candidate :: !frame_actions
          end
        end;
        let child_parent =
          if Lui_paint.unboxed store id then parent_r else resolved
        in
        (* A virtual list only hit-tests its mounted window —
           unmounted rows have no rect and cannot be hit anyway. *)
        let cids =
          match Lui_host.layout_mounted_children host id with
          | Some ids -> ids
          | None -> Lui_store.child_ids store id
        in
        List.iter (visit ~parent_r:child_parent) cids
      in
      let srev = Lui_store.revision store in
      let sids =
        match !scrollables with
        | r, ids when r = srev -> ids
        | _ ->
          let ids =
            List.filter
              (fun id -> Ui.scrollable store id)
              (Lui_store.preorder store)
          in
          scrollables := (srev, ids);
          ids
      in
      List.iter
        (fun id ->
           let cr = engine_rect id in
           match Lui_host.layout_virtual_extent host id with
           | Some ext ->
             (* Virtual extent, not the mounted rows' box: the cap
                spans the full logical content. *)
             Ui.set_scroll_cap ui id
               (Float.max 0. (ext -. cr.Lui_scene.h));
             Ui.set_scroll_cap_x ui id 0.
           | None ->
             let _, _, rgt, b = content_box id in
             Ui.set_scroll_cap ui id
               (Float.max 0. (b -. cr.Lui_scene.y -. cr.Lui_scene.h));
             Ui.set_scroll_cap_x ui id
               (Float.max 0. (rgt -. cr.Lui_scene.x -. cr.Lui_scene.w)))
        sids;
      (* Range changes can clamp offsets during resize. Build the hit
         mirror only after those clamps, using the same current offsets
         as its geometry stamp and the following paint. *)
      List.iter
        (visit ~parent_r:viewport)
        (Lui_store.root_ids store);
      hidden_candidates := !hidden;
      (* Rects were just rebuilt — visible-range memos key on the
         epoch. *)
      Ui.notify_layout ui;
      (* Stamp the geometry inputs this mirror was built under — the
         spatial index and the paint cull key off it. *)
      sp_key := Some (geom_key ());
      (* Anchor correction: rows that measured off-estimate above the
         viewport shifted everything below — fold the drift back into
         the scroll offset so the top row does not visibly jump. *)
      let drift_actions =
        List.concat_map
          (fun id ->
             let d = Lui_host.layout_take_drift host id in
             if Float.abs d > 0.001 then
               Ui.scroll_to ui store id (Ui.scroll_offset ui id +. d)
             else [])
          (Lui_host.layout_vlists host)
      in
      let stale =
        Hashtbl.fold
          (fun id _ stale -> if Node_ids.mem id !live_frame_nodes then stale else id :: stale)
          reported_frames []
      in
      List.iter (Hashtbl.remove reported_frames) stale;
      List.rev !frame_actions @ drift_actions
    in
    (* Caret rect of the focused field, device px: the node's layout
       rect shifted to the caret's real position inside the laid-out
       text — wrap, line pitch, alignment and insets included. This is
       the candidate-window anchor while composing. *)
    let caret_layout text =
      let id = Ui.focused ui in
      let r = Rects.get rects id in
      if Lui_scene.rect_empty r then None
      else Some (r, caret_ops id text ~lw:r.w ~lh:r.h)
    in
    let caret_at ((r : rect), ops) i =
      let x, y, h = ops.Ui.c_rect i in
      Lui_scene.rect (r.x +. x) (r.y +. y) 2. (Float.max 2. h)
    in
    let caret_rect () =
      let text = Ui.shadow ui in
      match caret_layout text with
      | None -> Rects.zero
      | Some layout -> caret_at layout (min (Ui.caret ui) (String.length text))
    in
    let ime_marked_caret_rect marked at =
      match Ui.ime_surrounding ui store with
      | Some { text; caret; _ }
        when Lui_ime.valid_range marked { start = at; stop = at } ->
        Option.map (fun (((r : rect), _) as layout) ->
          let anchor = caret_at layout caret in
          if marked = "" then anchor
          else
            let r = { r with x = anchor.x } in
            let ops = caret_ops (Ui.focused ui) marked ~lw:r.w ~lh:r.h in
            caret_at (r, ops) at)
          (caret_layout text)
      | _ -> None
    in
    let ime_range_rect (range : Lui_ime.range) =
      match Ui.ime_surrounding ui store with
      | Some { text; _ } when Lui_ime.valid_range text range ->
        Option.map (fun ((_, ops) as layout) ->
            let rec bounds i (r : rect) =
              if i = range.stop then r
              else
                let next = max (i + 1) (ops.Ui.c_after i) |> min range.stop in
                let c = caret_at layout next in
                let x = Float.min r.x c.x and y = Float.min r.y c.y in
                let w = Float.max (r.x +. r.w) (c.x +. c.w) -. x
                and h = Float.max (r.y +. r.h) (c.y +. c.h) -. y in
                bounds next (Lui_scene.rect x y w h)
            in
            bounds range.start (caret_at layout range.start))
          (caret_layout text)
      | _ -> None
    in
    (* Ui driver hooks: real glyph measurement for caret/selection
       math, unshifted engine rects for scroll_show/visible-range. *)
    Ui.set_measure ui (fun _store id s -> measure id s);
    Ui.set_hit_text ui
      (fun _store id s ~lx ~ly ~lw ~lh ->
         hit_text id s ~lx ~ly ~lw ~lh);
    (* Keyboard caret moves run on the same layouts: grapheme clusters
       horizontally, visual (soft-wrapped) lines vertically. *)
    Ui.set_caret_ops ui (fun _store id s ~lw ~lh -> caret_ops id s ~lw ~lh);
    (* Virtual lists: expose the extent model to the scroll machine
       (scroll-target, visible-range), and synthesize rects for
       unmounted rows so reveal/scroll-align work on logical
       items. *)
    Ui.set_vlist_hook ui
      (Some
         Ui.
           { vh_count =
               (fun id ->
                  if Lui_store.kind store id = "virtual-list"
                  then Some (Lui_store.child_count store id)
                  else None);
             vh_item =
               (fun id ~index ->
                  Lui_host.layout_virtual_item host id ~index);
             vh_index_of_key =
               (fun id key ->
                  Lui_host.layout_virtual_index_of_key host id key);
             vh_view =
               (fun id -> Lui_host.layout_virtual_view host id) });
    Ui.set_content_rect ui
      (fun id ->
         let r = engine_rect id in
         if not (Lui_scene.rect_empty r) then r
         else
           (* Unmounted virtual-list row: the model still knows where
              it sits, so scroll-to-item reaches it. *)
           match Lui_store.parent store id with
           | Some p -> (
             match Lui_host.layout_virtual_index_of_id host p id with
             | Some i ->
               Option.value ~default:r
                 (Lui_host.layout_virtual_item host p ~index:i)
             | None -> r)
           | None -> r);
    { host; ui; rects; scale_cell; engine_rect; populate; take_fitting_visibility_changes;
      caret_rect; ime_range_rect;
      ime_marked_caret_rect;
      spatial_hit = spatial_for_hit }
end
