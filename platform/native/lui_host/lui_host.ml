(* Native backend assembly: a Lui_protocol.backend whose apply_batch
   mirrors patches into the store and schedules a repaint, plus the
   paint→render pipeline shared by the window loop and headless tests.

   The window/event loop lives in the app driver (SDL3); this module is
   the pure part: apply → layout → paint → pixels, so headless tests can
   drive it without a display. *)

open Lui_scene

let stability = `Experimental

(* A renderer evaluates a scene into pixels (CPU today, GL later). *)
type renderer = {
  render : t -> Bytes.t; (* premultiplied BGRA, width*height*4 *)
  name : string;
}

type text_measure = int -> string -> float -> float -> (float * float) option

(* The slice of a layout engine the host drives — Lui_layout satisfies
   this signature. Declared here so the host stays decoupled from the
   concrete engine. *)
module type LAYOUT_ENGINE = sig
  type t

  val create : unit -> t

  val sync :
    ?scale:float -> ?measure:text_measure ->
    ?text_flow:(int -> float -> Lui_paint.text_flow_layout option) ->
    ?image_measure:(int -> (float * float) option) -> ?hidden:(int -> bool) ->
    ?ctx_anchor:(float * float) ->
    ?vport:(int -> (float * float) option) ->
    ?anchor_shift:(int -> float * float) ->
    width:float -> height:float -> t -> Lui_store.t -> unit

  val invalidate : t -> unit

  val layout_hook : t -> int -> Lui_paint.placement

  val rect : t -> int -> Lui_scene.rect option
  val fit_child_hidden : t -> int -> bool

  (* Virtual-list surface: engines without virtualization return
     [[]]/[None] everywhere, which reproduces the unwindowed path. *)
  val vlists : t -> int list
  val mounted_range : t -> int -> (int * int) option
  val mounted_children : t -> int -> int list option
  val virtual_extent : t -> int -> float option
  val virtual_item_rect : t -> int -> index:int -> Lui_scene.rect option
  val virtual_index_of_key : t -> Lui_store.t -> int -> string -> int option
  val virtual_index_of_id : t -> Lui_store.t -> int -> int -> int option
  val virtual_view : t -> int -> (float * float) option
  val virtual_take_drift : t -> int -> float

  (** Store ids whose absolute rect changed under the last {!sync};
      drained by the paint pass to re-emit only moved subtrees. *)
  val take_rect_changes : t -> (int, unit) Hashtbl.t
end

(* An instantiated engine: what (module LAYOUT_ENGINE) becomes once the
   host has built the engine state at create. *)
type layout_state = {
  lsync :
    scale:float -> measure:text_measure -> hidden:(int -> bool) ->
    ctx_anchor:(float * float) option ->
    vport:(int -> (float * float) option) ->
    anchor_shift:(int -> float * float) ->
    width:float -> height:float -> Lui_store.t -> unit;
  linvalidate : unit -> unit;
  lhook : int -> Lui_paint.placement;
  lrect : int -> rect option;
  lfit_hidden : int -> bool;
  llists : unit -> int list;
  lrange : int -> (int * int) option;
  lchildren : int -> int list option;
  lextent : int -> float option;
  litem : int -> index:int -> rect option;
  lkey : int -> string -> int option;
  lid : int -> int -> int option;
  lview : int -> (float * float) option;
  ldrift : int -> float;
  lchanges : unit -> (int, unit) Hashtbl.t;
}

(* An in-flight property transition. Timed easings interpolate from
   [from_value] over [duration]; springs advance physics instead —
   [x]/[v]/[advanced] carry the live channel state so a retargeted
   animation continues from the current value *and velocity* instead of
   restarting (ADR 0008: interruption is the common case). *)
type transition = {
  property : Lui_protocol.property;
  from_value : float;
  target : float;
  started : float;
  duration : float;
  easing : string;
  spring : Lui_motion.spring option;
  mutable x : float;
  mutable v : float;
  mutable advanced : float;
}

(* Timed color interpolation driven by the element's "transition" prop
   (CSS syntax: "background-color 150ms ease-out, ..."). Endpoints resolve
   once at start through the paint resolver; the completion write restores
   the original target string so var() references stay live for theme
   switches. *)
type color_transition = {
  cproperty : Lui_protocol.property;
  ctarget_string : string;
  cfrom : color;
  cto : color;
  cstarted : float;
  cduration : float;
  ceasing : string;
  mutable ccurrent : color;
}

type scroll_placement = {
  current : int -> rect option;
  at_scroll : scrollport:int -> x:float -> y:float -> int -> rect option;
}

(* FLIP layout animation (ADR 0008: positions interpolate, never
   spring). An element opts in by naming [transform] in its
   [transition] prop ("background-color 150ms, transform 150ms ease-out").
   When a repaint finds its layout rect translated — same size, new
   origin — the element and its subtree paint at the old origin and the
   offset decays to zero over the declared duration. Hit-testing reads
   the same shifted placements, so interaction follows the pixels. *)
type flip_anim = {
  fx0 : float; fy0 : float;  (* offset at animation start: old - new *)
  fstarted : float; fduration : float; feasing : string;
  mutable fdx : float; mutable fdy : float;  (* current offset *)
}

type t = {
  store : Lui_store.t;
  scene : Lui_scene.t;
  hooks : Lui_paint.hooks;
  layout : layout_state option;
  measure : text_measure;
  renderer : renderer;
  mutable width : int;
  mutable height : int;
  mutable scale : float;
  mutable dirty : bool; (* repaint requested since last present *)
  mutable animation_time : float option;
  mutable reduced_motion : bool;
  transitions : (int * Lui_protocol.property, transition) Hashtbl.t;
  color_transitions : (int * Lui_protocol.property, color_transition) Hashtbl.t;
  flip_anims : (int, flip_anim) Hashtbl.t;
  (* Elements whose transition prop names [layout] — the FLIP
     opt-in set, maintained by the batch pre-scan. *)
  flip_eligible : (int, unit) Hashtbl.t;
  (* Layout rect each eligible element painted at last repaint — the
     "first" of the next FLIP measurement. *)
  flip_snapshot : (int, rect) Hashtbl.t;
  (* Per-repaint memo of nearest-animated-ancestor offsets. *)
  flip_memo : (int, (float * float) option) Hashtbl.t;
  retained : Lui_retained.retained;
  (* Ids whose host-side paint inputs (interaction state, async
     resources) changed since the last repaint — the fragment pass's
     third dirty channel, next to the store journal and moved rects. *)
  paint_hints : (int, unit) Hashtbl.t;
  (* Soft hints: ids whose rects translated under unchanged
     props/state — the fragment pass may shift cached ops instead of
     re-planning. *)
  moved_hints : (int, unit) Hashtbl.t;
  mutable hidden : int -> bool; (* host-owned transient visibility *)
  (* Pointer point an unanchored context-menu opens at — a thunk so the
     accessor reads the live position each repaint. *)
  mutable ctx_anchor : unit -> (float * float) option;
  (* Bumped by every host-side poke that can change layout output
     without a store revision — [invalidate_layout], [resize],
     [set_hidden], [set_ctx_anchor]. Epoch keys mixing it in stay
     honest across external measure/visibility changes. *)
  mutable inv_count : int;
  mutable layout_epoch : int;
  mutable scroll_placement : scroll_placement option;
  mutable sticky_shift : int -> float * float;
  mutable sticky_enabled : Lui_store.t -> int -> bool;
  mutable sticky_ids : int list;
  mutable sticky_revision : int;
  sticky_previous : (int, rect option) Hashtbl.t;
  (* Virtual-list viewport feed: node id → content-space visible range
     (start, extent) evaluated during every layout sync. *)
  mutable vport : int -> (float * float) option;
  mutable anchor_shift : int -> float * float;
  mutable present_popup :
    ((int -> string -> rect -> (unit -> Lui_scene.t) -> bool) * (unit -> unit)) option;
}

let no_measure _id _text _offered_w _offered_h = None

let create ~hooks ?layout ?(measure = no_measure) ~renderer ~width ~height ~scale () =
  let store = Lui_store.create () in
  let image_measure id = Option.map (fun image ->
    float_of_int image.iw,float_of_int image.ih) (hooks.Lui_paint.image_of id) in
  let layout =
    match layout with
    | None -> None
    | Some (module L : LAYOUT_ENGINE) ->
      let engine = L.create () in
      Some
        { lsync =
            (fun ~scale ~measure ~hidden ~ctx_anchor ~vport ~anchor_shift ~width ~height store ->
              L.sync ~scale ~measure ~text_flow:hooks.text_flow ~image_measure ~hidden ?ctx_anchor ~vport ~anchor_shift ~width ~height
                engine store);
          linvalidate = (fun () -> L.invalidate engine);
          lhook = L.layout_hook engine;
          lrect = L.rect engine;
          lfit_hidden = L.fit_child_hidden engine;
          llists = (fun () -> L.vlists engine);
          lrange = (fun id -> L.mounted_range engine id);
          lchildren = (fun id -> L.mounted_children engine id);
          lextent = (fun id -> L.virtual_extent engine id);
          litem = (fun id ~index -> L.virtual_item_rect engine id ~index);
          lkey = (fun id key -> L.virtual_index_of_key engine store id key);
          lid = (fun id cid -> L.virtual_index_of_id engine store id cid);
          lview = (fun id -> L.virtual_view engine id);
          ldrift = (fun id -> L.virtual_take_drift engine id);
          lchanges = (fun () -> L.take_rect_changes engine) }
  in
  let mask_atlas = Atlas.create ~bpp:1 ~w:512 ~h:512 in
  let color_atlas = Atlas.create ~bpp:4 ~w:128 ~h:128 in
  { store;
    scene = Lui_scene.create ~mask_atlas ~color_atlas;
    hooks; layout; measure; renderer; width; height; scale;
    dirty = false; animation_time = None; reduced_motion = false;
    transitions = Hashtbl.create 4; color_transitions = Hashtbl.create 4;
    flip_anims = Hashtbl.create 4; flip_eligible = Hashtbl.create 4;
    flip_snapshot = Hashtbl.create 4; flip_memo = Hashtbl.create 4;
    retained = Lui_retained.create ();
    paint_hints = Hashtbl.create 16;
    moved_hints = Hashtbl.create 16;
    hidden = (fun _ -> false);
    ctx_anchor = (fun () -> None); inv_count = 0; layout_epoch = 0;
    scroll_placement = None; sticky_shift = (fun _ -> (0., 0.));
    sticky_enabled = (fun _ _ -> true); sticky_ids = []; sticky_revision = -1;
    sticky_previous = Hashtbl.create 4;
    vport = (fun _ -> None); anchor_shift = (fun _ -> (0.,0.));
    present_popup = None }

module Scroll_placement = struct
  (* Native layout rects are in unscrolled content coordinates. Sticky
     offsets are a second layout step and must never feed scroll extents
     or change the space a node takes in flex layout. *)
  let sticky store id = Lui_store.string_prop_equal store id "position" "sticky"

  let is_scrollport store id =
    Lui_paint.scrollable (Lui_store.kind store id) store id
    || Lui_store.string_prop_equal store id "overflow" "hidden"

  let inset store id name =
    match Lui_store.float_prop store id name with
    | Some _ as value -> value
    | None -> Lui_store.float_prop store id "inset"

  let axis ~scale ~start ~finish ~size ~position ~port_start ~port_end
      ~containing_start ~containing_end =
    let offset =
      match start with
      | Some start when position < port_start +. start *. scale ->
          port_start +. start *. scale -. position
      | _ ->
          match finish with
          | Some finish ->
              let limit = port_end -. finish *. scale -. size in
              let limit =
                max limit (port_start +. Option.value ~default:0. start *. scale) in
              min 0. (limit -. position)
          | None -> 0. in
    if offset > 0. then
      min offset (max 0. (containing_end -. size -. position))
    else
      max offset (min 0. (containing_start -. position))

  type placement = {
    pa_dx : float;
    pa_dy : float;
    pa_sticky_dx : float;
    pa_sticky_dy : float;
  }

  let create ~store ~enabled ~base ~engine_positioned ~viewport ~scale ~layout_epoch ~scroll_epoch ~scroll_x
      ~scroll_y =
    let cache = Hashtbl.create 256 in
    let stamps = ref (-1, -1, -1) in
    let root = { pa_dx = 0.; pa_dy = 0.; pa_sticky_dx = 0.; pa_sticky_dy = 0. } in
    let translate (box : rect) dx dy =
      if dx = 0. && dy = 0. then box
      else { box with x = box.x +. dx; y = box.y +. dy } in
    let rec nearest_boxed_parent store id =
      match Lui_store.parent store id with
      | None -> None
      | Some parent ->
        if Lui_store.string_prop_equal store parent "position" "fixed" then
          if Lui_paint.unboxed store parent then None else Some parent
        else if Lui_paint.unboxed store parent then nearest_boxed_parent store parent
        else Some parent
    in
    let rec nearest_scrollport_parent store id =
      match Lui_store.parent store id with
      | None -> None
      | Some parent ->
        if Lui_store.string_prop_equal store parent "position" "fixed" then
          if Lui_paint.unboxed store parent then None
          else if is_scrollport store parent then Some parent
          else None
        else if Lui_paint.unboxed store parent then nearest_scrollport_parent store parent
        else if is_scrollport store parent then Some parent
        else nearest_scrollport_parent store parent
    in
    let rec placement cache scroll_x scroll_y store id =
      match Hashtbl.find cache id with
      | result -> result
      | exception Not_found ->
          let inherited =
            match Lui_store.parent store id with
            | _ when Lui_store.string_prop_equal store id "position" "fixed" -> root
            | None -> root
            | Some parent ->
                let above = placement cache scroll_x scroll_y store parent in
                let dx = above.pa_dx -. scroll_x parent
                and dy = above.pa_dy -. scroll_y parent in
                if dx = above.pa_dx && dy = above.pa_dy then above
                else { above with pa_dx = dx; pa_dy = dy } in
          let result =
            match base id with
            | Some box when sticky store id && enabled store id ->
                let box = translate box inherited.pa_dx inherited.pa_dy in
                let scale = scale () and viewport = viewport () in
                let rec bounds = function
                  | None -> viewport
                  | Some ancestor ->
                      let p = placement cache scroll_x scroll_y store ancestor in
                      (match base ancestor with
                       | Some r ->
                           let raw = translate r p.pa_dx p.pa_dy in
                           if engine_positioned ancestor then raw else
                           Lui_paint.resolve_rect ~scale ~viewport store ancestor
                             (Lui_store.kind store ancestor)
                             (Lui_paint.placement_of_rect raw)
                             (bounds (nearest_boxed_parent store ancestor))
                       | None -> viewport) in
                let containing = bounds (nearest_boxed_parent store id)
                and port = bounds (nearest_scrollport_parent store id) in
                let dx = axis ~scale ~start:(inset store id "inset-left")
                    ~finish:(inset store id "inset-right") ~size:box.w
                    ~position:box.x ~port_start:port.x ~port_end:(port.x +. port.w)
                    ~containing_start:containing.x ~containing_end:(containing.x +. containing.w) in
                let dy = axis ~scale ~start:(inset store id "inset-top")
                    ~finish:(inset store id "inset-bottom") ~size:box.h
                    ~position:box.y ~port_start:port.y ~port_end:(port.y +. port.h)
                    ~containing_start:containing.y ~containing_end:(containing.y +. containing.h) in
                { pa_dx = inherited.pa_dx +. dx;
                  pa_dy = inherited.pa_dy +. dy;
                  pa_sticky_dx = inherited.pa_sticky_dx +. dx;
                  pa_sticky_dy = inherited.pa_sticky_dy +. dy }
            | _ -> inherited in
          Hashtbl.replace cache id result;
          result in
    let lookup id =
      let store = store () in
      let revision = Lui_store.layout_rev store
      and layout = layout_epoch () and scroll = scroll_epoch () in
      let last_revision, last_layout, last_scroll = !stamps in
      if revision <> last_revision || layout <> last_layout || scroll <> last_scroll then begin
        Hashtbl.reset cache;
        stamps := revision, layout, scroll
      end;
      placement cache scroll_x scroll_y store id in
    let rect_of lookup id =
      match base id with
      | None -> None
      | Some box as original ->
          let p = lookup id in
          let placed = translate box p.pa_dx p.pa_dy in
          if placed == box then original else Some placed in
    let at_scroll ~scrollport ~x ~y =
      let override value offset id = if id = scrollport then value else offset id in
      let lookup =
        placement (Hashtbl.create 16) (override x scroll_x) (override y scroll_y)
          (store ()) in
      rect_of lookup in
    { current = rect_of lookup; at_scroll },
    (fun id -> let p = lookup id in p.pa_sticky_dx, p.pa_sticky_dy)
end

let store h = h.store
let scene h = h.scene
let viewport h = rect 0. 0. (float h.width) (float h.height)

let layout_rect h id =
  match h.layout with
  | Some l -> l.lrect id
  | None -> None

let fit_child_hidden h id =
  match h.layout with
  | Some l -> l.lfit_hidden id
  | None -> false

let hidden h id = h.hidden id || fit_child_hidden h id

let set_scroll_offsets ?(sticky = fun _ _ -> true) h ~epoch ~x ~y =
  let placement, sticky_shift = Scroll_placement.create
    ~engine_positioned:(fun id -> Option.fold ~none:false
      ~some:(fun l -> (l.lhook id).p_override <> None) h.layout)
    ~store:(fun () -> h.store) ~enabled:sticky ~base:(layout_rect h) ~viewport:(fun () -> viewport h)
    ~scale:(fun () -> h.scale) ~layout_epoch:(fun () -> h.layout_epoch)
    ~scroll_epoch:epoch ~scroll_x:x ~scroll_y:y in
  h.scroll_placement <- Some placement;
  h.sticky_shift <- sticky_shift;
  h.sticky_enabled <- sticky;
  h.sticky_revision <- -1;
  Lui_retained.invalidate h.retained;
  Hashtbl.clear h.sticky_previous;
  h.dirty <- true

let presented_rect h id =
  match h.scroll_placement with
  | Some p -> p.current id
  | None -> layout_rect h id

let layout_with_rects l rect_of id =
  match rect_of id with
  | Some r ->
      let placement = l.lhook id in
      let unchanged =
        placement.Lui_paint.p_rect == r
        && (match placement.Lui_paint.p_override with
            | Some override -> override == r
            | None -> true)
      in
      if unchanged then placement
      else
        { Lui_paint.p_rect = r;
          p_override = Option.map (fun _ -> r) placement.Lui_paint.p_override }
  | None -> l.lhook id

(* An explicit paint hook takes precedence over the engine layout. *)
(* Parse the [layout] segment of an element's transition prop —
   the FLIP opt-in. The segment is deliberately NOT [transform]:
   shared view code declares transform transitions for web CSS effects
   (hover zooms, popover scaling), and on web a transform transition
   can never animate a layout move, so treating it as a layout-move
   opt-in would flood FLIP with elements that only meant their web
   transform effect. [layout] is not a real CSS property, so browsers
   harmlessly ignore the segment while the native host reads it as
   the explicit layout-move animation opt-in.
   Mirrors the color-channel parse in apply_batch: first positive time
   wins, "linear" picks the linear easing and every other keyworded
   curve maps to "standard". *)
let layout_channel_of store id =
  match Lui_store.string_prop store id "transition" with
  | None -> None
  | Some spec ->
    let parse_time_ms tok =
      let len = String.length tok in
      if len > 2 && String.sub tok (len - 2) 2 = "ms" then
        Float.of_string_opt (String.sub tok 0 (len - 2))
      else if len > 1 && String.sub tok (len - 1) 1 = "s" then
        Option.map (fun s -> s *. 1000.) (Float.of_string_opt (String.sub tok 0 (len - 1)))
      else None in
    List.find_map (fun seg ->
      let tokens = List.filter (fun t -> t <> "")
        (String.split_on_char ' ' (String.trim seg)) in
      match tokens with
      | "layout" :: rest ->
        (match List.filter_map parse_time_ms rest with
         | duration :: _ when duration > 0. ->
           let easing =
             if List.exists (fun t -> t = "linear") rest then "linear"
             else "standard" in
           Some (duration /. 1000., easing)
         | _ -> None)
      | _ -> None) (String.split_on_char ',' spec)

let flip_shift_placement (dx, dy) p =
  let shift (r : rect) = rect (r.x +. dx) (r.y +. dy) r.w r.h in
  { Lui_paint.p_rect = shift p.Lui_paint.p_rect;
    p_override = Option.map shift p.Lui_paint.p_override }

(* Nearest animated-ancestor-or-self FLIP offset, memoized per repaint
   (the memo resets in [repaint]; between repaints the offsets are the
   frame's truth). *)
let flip_offset h id =
  match Hashtbl.find_opt h.flip_memo id with
  | Some v -> v
  | None ->
    let rec walk id =
      match Hashtbl.find_opt h.flip_anims id with
      | Some fa -> Some (fa.fdx, fa.fdy)
      | None ->
        (match Lui_store.parent h.store id with
         | Some pid -> walk pid
         | None -> None) in
    let v = walk id in
    Hashtbl.replace h.flip_memo id v;
    v

let paint_layout h =
  let base =
    match h.layout with
    | Some l when h.hooks.layout == Lui_paint.default_hooks.layout ->
        (match h.scroll_placement with
         | None -> l.lhook
         | Some p -> layout_with_rects l p.current)
    | _ -> h.hooks.layout in
  if Hashtbl.length h.flip_anims = 0 then base
  else fun id ->
    match flip_offset h id with
    | Some (dx, dy) when dx <> 0. || dy <> 0. -> flip_shift_placement (dx, dy) (base id)
    | _ -> base id

let frame_with_layout h layout id =
  Lui_paint.frame_at ~scale:h.scale ~viewport:(viewport h) ~hidden:(hidden h)
    h.store ~layout id

let presented_frame h id = frame_with_layout h (paint_layout h) id

let presented_frame_at_scroll h ~scrollport ~x ~y id =
  match h.layout, h.scroll_placement with
  | Some l, Some p when h.hooks.layout == Lui_paint.default_hooks.layout ->
      frame_with_layout h (layout_with_rects l (p.at_scroll ~scrollport ~x ~y)) id
  | _ -> None

let sticky_ids h =
  let store = h.store in
  let revision = Lui_store.layout_rev store in
  if h.sticky_revision <> revision then begin
    h.sticky_revision <- revision;
    let ids = ref [] in
    Lui_store.iter_preorder store (fun id ->
      if Scroll_placement.sticky store id && h.sticky_enabled store id then
        ids := id :: !ids);
    h.sticky_ids <- List.rev !ids;
    Hashtbl.filter_map_inplace (fun id rect ->
      if Lui_store.mem store id && Scroll_placement.sticky store id
      then Some rect else None) h.sticky_previous
  end;
  h.sticky_ids

let add_sticky_moves h moved =
  List.iter (fun id ->
    let rect = presented_rect h id in
    if Hashtbl.find_opt h.sticky_previous id <> Some rect then begin
      Hashtbl.replace h.sticky_previous id rect;
      Lui_store.iter_preorder ~root:id h.store (fun child ->
        Hashtbl.replace moved child ())
    end) (sticky_ids h)
let wants_repaint h = h.dirty || Hashtbl.length h.transitions > 0
  || Hashtbl.length h.color_transitions > 0
  || Hashtbl.length h.flip_anims > 0
  || Lui_retained.animating h.retained

let set_popup_presenter h presenter =
  h.present_popup <- presenter;
  Lui_retained.invalidate h.retained;
  h.dirty <- true

let set_hidden h pred =
  h.hidden <- (match pred with Some p -> p | None -> fun _ -> false);
  h.inv_count <- h.inv_count + 1;
  Lui_retained.invalidate h.retained;
  h.dirty <- true

let set_ctx_anchor h accessor =
  h.ctx_anchor <-
    (match accessor with Some f -> f | None -> fun () -> None);
  h.inv_count <- h.inv_count + 1

(* Install the virtual-list viewport feed: [f id] reports the node's
   content-space visible range (start, extent, device px) — scroll
   offset for a directly-scrolled list, the mapped clip for one nested
   in an outer scroller. Evaluated inside every layout sync. *)
let set_vport h f = h.vport <- f
let set_anchor_shift h read =
  h.anchor_shift <- read;
  h.inv_count <- h.inv_count + 1;
  h.dirty <- true


(* Virtual-list queries the driver needs for hit-test slicing, scroll
   caps and scroll-to-item: all forward to the layout engine and
   answer [[]]/[None] when no engine is installed. *)
let layout_vlists h =
  match h.layout with Some l -> l.llists () | None -> []

let layout_mounted_range h id =
  match h.layout with Some l -> l.lrange id | None -> None

let layout_mounted_children h id =
  match h.layout with Some l -> l.lchildren id | None -> None

let reveal_below_sticky h ~scrollport ~x ~y id =
  match h.layout, h.scroll_placement with
  | Some l, Some p when h.hooks.layout == Lui_paint.default_hooks.layout ->
      let store = h.store in
      let rec path id =
        id :: (match Lui_store.parent store id with
               | Some parent -> path parent | None -> []) in
      let target_path = path id in
      let sticky = Hashtbl.create 8 in
      List.iter (fun node ->
        if not (List.mem node target_path)
           && Option.is_some (Scroll_placement.inset store node "inset-top") then
          let parents = List.tl (path node) in
          let nearest = List.find_opt (fun parent ->
            not (Lui_paint.unboxed store parent)
            && Scroll_placement.is_scrollport store parent) parents in
          if nearest = Some scrollport then Hashtbl.replace sticky node parents)
        (sticky_ids h);
      if Hashtbl.length sticky = 0 then y else
      let relevant = Hashtbl.create 16 in
      List.iter (fun id -> Hashtbl.replace relevant id ()) target_path;
      Hashtbl.iter (fun id parents ->
        List.iter (fun ancestor -> Hashtbl.replace relevant ancestor ()) (id :: parents))
        sticky;
      let rec follows_scroll = function
        | node :: _ when node = scrollport -> true
        | node :: parents ->
            Option.is_some (l.lrect node)
            && not (Lui_paint.popup_kind (Lui_store.kind store node))
            && Lui_store.float_prop store node "y" = None
            && (match Lui_store.string_prop store node "position" with
                | None | Some ("static" | "relative") -> true
                | _ -> false)
            && follows_scroll parents
        | [] -> false in
      let moving_target = follows_scroll target_path in
      let viewport = viewport h in
      let probe y =
        let layout = layout_with_rects l (p.at_scroll ~scrollport ~x ~y) in
        let target = ref None and cover = ref [] in
        let covers_whole = ref [] in
        let style node =
          let state = Lui_paint.effective_state h.hooks store node in
          state, Lui_paint.resolve_style store node state in
        let opacity alpha node state style =
          alpha *. style.Lui_paint.rs_opacity *. Lui_paint.disabled_alpha store node state in
        Lui_paint.walk ~scale:h.scale ~viewport store ~layout
          ~mounted:(layout_mounted_children h)
          ~hidden:(fun id -> hidden h id || not (Hashtbl.mem relevant id))
          ~enter:(fun alpha (frame : Lui_paint.frame) ->
            let node = frame.f_id in
            let state, style = style node in
            let alpha =
              if frame.f_contents then alpha
              else opacity alpha node state style in
            let visible = rect_intersect frame.f_clipped viewport in
            if node = id then target := Some (frame.f_rect, visible)
            else if alpha = 1. && not frame.f_contents && Hashtbl.mem sticky node
                    && Lui_paint.opaque_background h.hooks style then
              Option.iter (fun ((box : rect), (area : rect)) ->
                let bottom = visible.y +. visible.h in
                if not (rect_empty area) && visible.x <= area.x
                   && visible.x +. visible.w >= area.x +. area.w
                   && visible.y < area.y +. area.h && bottom > area.y then begin
                  cover := (visible.y, bottom) :: !cover;
                  if moving_target && area = box
                     && visible.y <= box.y && bottom >= box.y +. box.h
                     && Option.is_some (l.lrect node)
                     && not (Lui_paint.popup_kind (Lui_store.kind store node))
                     && Lui_store.float_prop store node "y" = None
                     && follows_scroll (Hashtbl.find sticky node) then
                    covers_whole := node :: !covers_whole
                end) !target;
            { Lui_paint.b_emit = false; b_down = true; b_ctx = alpha })
          ~ghost_enter:(fun alpha node contents ->
            if contents then alpha
            else let state, style = style node in opacity alpha node state style)
          ~leave:(fun _ _ -> ()) 1.;
        match !target with
        | Some ((box : rect), area) when not (rect_empty area) ->
            let bottom = area.y +. area.h in
            let last, uncovered =
              List.fold_left (fun (y, uncovered) (top, bottom) ->
                max y bottom, uncovered +. max 0. (top -. y))
                (area.y, 0.) (List.sort compare !cover) in
            let uncovered = uncovered +. max 0. (bottom -. last) in
            let next = if !cover = [] then y else max 0. (y -. (last -. box.y)) in
            Some (uncovered, area = box && !cover = [], next, !covers_whole)
        | _ -> None in
      (match probe y with
      | None -> y
      | Some (revealed, _, _, _) when revealed > 0. -> y
      | Some (_, _, next, cover) ->
        (* Use the projected clearance unless a single header covers
           the whole flowing row across a longer interval. The header
           can move with the row or stay pinned. At whole-pixel steps
           its edges relative to the row therefore remain monotone. *)
        let rec search offset next cover best pixels step floor =
          if offset -. next < 0.001 then best else
          let expanded = max floor (offset -. step *. 2.) in
          let next, result =
            if cover = [] || expanded >= next
               || offset -. expanded <> Float.floor (offset -. expanded) then
              next, probe next
            else match probe expanded with
              | Some (_, _, _, later) as covered
                when List.exists (fun node -> List.mem node later) cover ->
                  expanded, covered
              | _ -> next, probe next in
          match result with
          | None ->
              (* The clearance can exit the clip if the whole row does
                 not fit. Bracket its edge to recover a partial reveal. *)
              search offset ((next +. offset) /. 2.) [] best pixels 0. next
          | Some (_, true, _, _) -> next
          | Some (uncovered, _, after, later) ->
              let best, pixels =
                if uncovered > pixels then next, uncovered else best, pixels in
              if after >= next then best
              else
                search next (max floor after) later best pixels (offset -. next) floor in
        search y next cover y 0. 0. 0.)
  | _ -> y

let layout_virtual_extent h id =
  match h.layout with Some l -> l.lextent id | None -> None

let layout_virtual_item h id ~index =
  match h.layout with Some l -> l.litem id ~index | None -> None

let layout_virtual_index_of_key h id key =
  match h.layout with Some l -> l.lkey id key | None -> None

let layout_virtual_index_of_id h id cid =
  match h.layout with Some l -> l.lid id cid | None -> None

let layout_virtual_view h id =
  match h.layout with Some l -> l.lview id | None -> None

(* Consume-on-read scroll correction from virtual-list measurement
   drift — the driver adds it to the list's scroll offset. *)
let layout_take_drift h id =
  match h.layout with Some l -> l.ldrift id | None -> 0.

(* The layout engine memoizes on (store revision, frame, input
   identities); a measure/hidden closure whose answers changed under a
   stable identity — e.g. a font stack that finished loading — needs
   this poke to be seen. *)
let invalidate_layout h =
  h.inv_count <- h.inv_count + 1;
  match h.layout with Some l -> l.linvalidate () | None -> ()

let invalidation_count h = h.inv_count

(* Host-side paint inputs the store cannot see (interaction state,
     images that finished decoding): the next repaint re-derives these
     fragments instead of replaying stale ops. *)
let note_paint h id = Hashtbl.replace h.paint_hints id ()

let note_paints h ids = List.iter (note_paint h) ids

(* Geometry-only change — a scroll offset that shifted a subtree.
     Marks like a moved rect: the fragment pass may reuse ops under a
     uniform translation instead of re-planning. *)
let note_moved h id = Hashtbl.replace h.moved_hints id ()

let note_moveds h ids = List.iter (note_moved h) ids

(* The retained fragment cache — tests invalidate it wholesale when
   their hooks change under a stable store (e.g. a theme swap). *)
let invalidate_paint h = Lui_retained.invalidate h.retained

let eased easing progress =
  if easing = "linear" then progress
  else begin
    let x1,y1,x2,y2 = match easing with
      | "standard" -> 0.42,0.,0.58,1.
      | "emphasized" -> 0.2,0.,0.,1.
      | "spring" -> 0.16,1.2,0.3,1.
      | _ -> invalid_arg "Unknown split easing" in
    let coordinate a b t =
      let inv = 1. -. t in
      3. *. inv *. inv *. t *. a +. 3. *. inv *. t *. t *. b +. t *. t *. t in
    let low = ref 0. and high = ref 1. in
    for _ = 1 to 16 do
      let middle = (!low +. !high) /. 2. in
      if coordinate x1 x2 middle < progress then low := middle else high := middle
    done;
    coordinate y1 y2 ((!low +. !high) /. 2.)
  end

let set_transition_value h id property value =
  Lui_store.apply_op h.store (Lui_protocol.SetProp
    (id,property,Lui_protocol.FloatValue value));
  h.dirty <- true

let lerp_color a b t =
  let mix x y = int_of_float (Float.of_int x +. ((Float.of_int y -. Float.of_int x) *. t)) in
  color (mix a.r b.r) (mix a.g b.g) (mix a.b b.b) (mix a.a b.a)

let string_of_color c =
  if c.a >= 255 then Printf.sprintf "rgb(%d,%d,%d)" c.r c.g c.b
  else Printf.sprintf "rgba(%d,%d,%d,%.3f)" c.r c.g c.b (Float.of_int c.a /. 255.)

let set_color_value h id p str =
  Lui_store.apply_op h.store (Lui_protocol.SetProp (id, p, Lui_protocol.StringValue str));
  h.dirty <- true

let tick h ~now =
  if not (Float.is_finite now) then invalid_arg "Invalid native animation time";
  (match h.animation_time with
   | Some previous when now < previous -> invalid_arg "Native animation clock moved backwards"
   | _ -> ());
  h.animation_time <- Some now;
  if Lui_retained.tick h.retained ~now then h.dirty <- true;
  if Hashtbl.length h.transitions > 0 then
    Hashtbl.filter_map_inplace (fun (id, _) motion ->
      if not (Lui_store.mem h.store id) then None
      else begin
        let clamped value =
          match motion.property with
          | Lui_protocol.ProgressValue -> max 0. (min 1. value)
          | FirstPaneWidth -> max 0. value
          | _ -> value in
        match motion.spring with
        | Some spring ->
            (* Physics channels advance in fixed-dt substeps from the
               last integration timestamp — correct under any frame
               cadence, and retargeting continues from the live
               velocity. *)
            let dt = now -. motion.advanced in
            if dt < 0. then Some motion
            else begin
              let state = Lui_motion.Spring.step spring ~target:motion.target ~dt
                (Lui_motion.Spring.state ~x:motion.x ~v:motion.v) in
              motion.x <- state.x;
              motion.v <- state.v;
              motion.advanced <- now;
              if Lui_motion.Spring.settled spring ~target:motion.target state then begin
                set_transition_value h id motion.property (clamped motion.target);
                None
              end
              else begin
                set_transition_value h id motion.property (clamped motion.x);
                Some motion
              end
            end
        | None ->
            let progress = min 1. ((now -. motion.started) /. motion.duration) in
            let value = if progress >= 1. then motion.target
              else motion.from_value +.
                (motion.target -. motion.from_value) *. eased motion.easing progress in
            set_transition_value h id motion.property (clamped value);
            if progress >= 1. then None else Some motion
      end) h.transitions;
  if Hashtbl.length h.color_transitions > 0 then
    Hashtbl.filter_map_inplace (fun (id, _) ct ->
      if not (Lui_store.mem h.store id) then None
      else begin
        let progress = min 1. ((now -. ct.cstarted) /. ct.cduration) in
        if progress >= 1. then begin
          (* completion restores the original target string — var()
             references must stay live for theme switches *)
          set_color_value h id ct.cproperty ct.ctarget_string;
          None
        end
        else begin
          let c = lerp_color ct.cfrom ct.cto (eased ct.ceasing progress) in
          ct.ccurrent <- c;
          set_color_value h id ct.cproperty (string_of_color c);
          Some ct
        end
      end) h.color_transitions;
  if Hashtbl.length h.flip_anims > 0 then begin
    let completed = ref false in
    Hashtbl.filter_map_inplace (fun id fa ->
      if not (Lui_store.mem h.store id) then begin
        completed := true;
        None
      end
      else begin
        let progress = min 1. ((now -. fa.fstarted) /. fa.fduration) in
        if progress >= 1. then begin
          (* completing an animation must still paint one last frame at the
             settled position: the last painted frame carries a decayed
             offset, and the node's layout position never changes, so
             without re-emitting it the residual offset would stay frozen
             on screen — and diverge from the hit-test mirror, which reads
             the true layout position. *)
          Hashtbl.replace h.moved_hints id ();
          completed := true;
          None
        end
        else begin
          let decay = 1. -. eased fa.feasing progress in
          fa.fdx <- fa.fx0 *. decay;
          fa.fdy <- fa.fy0 *. decay;
          Some fa
        end
      end) h.flip_anims;
    if Hashtbl.length h.flip_anims > 0 || !completed then h.dirty <- true
  end

let set_reduced_motion h enabled =
  if h.reduced_motion <> enabled then h.dirty <- true;
  Lui_retained.set_reduced_motion h.retained enabled;
  h.reduced_motion <- enabled;
  if enabled && Hashtbl.length h.transitions > 0 then begin
    Hashtbl.iter (fun (id, _) motion ->
      if Lui_store.mem h.store id then set_transition_value h id motion.property motion.target) h.transitions;
    Hashtbl.clear h.transitions
  end

let apply_batch ?(animate_resize=true) h (batch : Lui_protocol.patch_batch) =
  let previous = Hashtbl.create 4 and reset = Hashtbl.create 4 in
  let previous_colors = Hashtbl.create 4 in
  let flip_checks = ref [] in
  let spatial = function Lui_protocol.PopupX | PopupY -> true | _ -> false in
  let positioned id = Option.map (Lui_store.kind h.store) (Lui_store.parent h.store id) = Some "overlay"
    && not (Lui_paint.popup_kind (Lui_store.kind h.store id)) in
  (* CSS transition parsing: map a color-capable protocol property to its
     declared (duration, easing) when the element's transition string
     covers it. Only the first time token is the duration; a second would
     be the delay, which this backend does not schedule — segments with a
     delay still animate immediately, matching the reduced behavior of
     other channels. *)
  let css_names_of_property = function
    | Lui_protocol.BackgroundValue -> [ "background"; "background-color" ]
    | ForegroundValue -> [ "color"; "foreground" ]
    | BorderColorValue -> [ "border-color" ]
    | _ -> [] in
  let parse_time_ms token =
    let len = String.length token in
    if len > 2 && String.sub token (len - 2) 2 = "ms" then
      float_of_string_opt (String.sub token 0 (len - 2))
    else if len > 1 && token.[len - 1] = 's' then
      Option.map (fun v -> v *. 1000.)
        (float_of_string_opt (String.sub token 0 (len - 1)))
    else None in
  let css_channel_of id p =
    match css_names_of_property p with
    | [] -> None
    | names -> (
      match Lui_store.string_prop h.store id "transition" with
      | None -> None
      | Some spec ->
        let segments = String.split_on_char ',' spec in
        let find_segment seg =
          let tokens = List.filter (fun t -> t <> "")
            (String.split_on_char ' ' (String.trim seg)) in
          match tokens with
          | prop_token :: rest when List.mem prop_token names ->
            let times = List.filter_map parse_time_ms rest in
            (match times with
             | duration :: _ when duration > 0. ->
               let easing =
                 if List.exists (fun t -> t = "linear") rest then "linear"
                 else "standard" in
               Some (duration /. 1000., easing)
             | _ -> None)
          | _ -> None
        in
        List.find_map find_segment segments) in
  let eligible id p = if spatial p then positioned id else Lui_store.kind h.store id = "split" in
  List.iter (function
    | Lui_protocol.DropNode id | DetachSubtree id ->
        Hashtbl.replace reset id ();
        Hashtbl.remove h.flip_anims id;
        Hashtbl.remove h.flip_eligible id;
        Hashtbl.remove h.flip_snapshot id
    | Lui_protocol.CreateNode (id,_) | CreateExtension (id,_,_) ->
        Hashtbl.replace reset id ()
    | SetProp (id, ((ProgressValue | FirstPaneWidth | PopupX | PopupY) as p), _)
      when not (Hashtbl.mem reset id) && eligible id p ->
        let old = Lui_store.float_prop h.store id (Lui_wire_schema.property_name p) in
        let from = match old, p with
          | None, (PopupX | PopupY) when
              Lui_store.prop h.store id (if p = PopupX then "y" else "x") <> None -> Some 0.
          | _ -> old in
        Option.iter (Hashtbl.replace previous (id,p)) from
    | SetProp (id, Lui_protocol.Transition, _) ->
        flip_checks := id :: !flip_checks
    | SetProp (id, ((Lui_protocol.BackgroundValue | ForegroundValue | BorderColorValue) as p),
               Lui_protocol.StringValue target)
      when not (Hashtbl.mem reset id) && css_channel_of id p <> None ->
        (* pre-batch value: the store still holds the outgoing color *)
        (match Lui_store.string_prop h.store id (Lui_wire_schema.property_name p) with
         | Some old when old <> target -> Hashtbl.replace previous_colors (id, p) (old, target)
         | _ -> ())
    | _ -> ()) batch.ops;
  match
    try Lui_store.apply_batch h.store batch; Ok ()
    with Invalid_argument _ -> Error ()
  with
  | Error () -> false
  | Ok () ->
    Hashtbl.filter_map_inplace (fun (id,p) motion ->
      let name = Lui_wire_schema.property_name p in
      if Hashtbl.mem reset id || not (Lui_store.mem h.store id) || not (eligible id p)
         || Lui_store.prop h.store id name = None then None
      else if spatial p && Lui_store.prop h.store id "position-easing" = None then begin
        if not (Hashtbl.mem previous (id,p)) then set_transition_value h id p motion.target;
        None
      end else Some motion) h.transitions;
    Hashtbl.filter_map_inplace (fun (id,p) ct ->
      if Hashtbl.mem reset id || not (Lui_store.mem h.store id)
         || Lui_store.prop h.store id (Lui_wire_schema.property_name p) = None then None
      else Some ct) h.color_transitions;
    Hashtbl.iter (fun ((id, property) as key) (from_str, target_str) ->
      match h.animation_time, css_channel_of id property with
      | Some started, Some (duration, easing)
        when (not h.reduced_motion) && Lui_store.mem h.store id ->
          let resolve s =
            let mapped = if property = Lui_protocol.ForegroundValue
              then Lui_paint.foreground_token s else s in
            (match Lui_paint.color_of_value h.hooks.Lui_paint.color_of mapped with
             | Some _ as c -> c
             | None -> Lui_paint.color_of_value h.hooks.Lui_paint.color_of s) in
          (* retargeting continues from the in-flight interpolated color,
             the color analogue of carrying spring velocity *)
          let from_color =
            match Hashtbl.find_opt h.color_transitions key with
            | Some ct -> Some ct.ccurrent
            | None -> resolve from_str in
          (match from_color, resolve target_str with
           | Some cf, Some ct when cf <> ct ->
               Hashtbl.replace h.color_transitions key
                 { cproperty = property; ctarget_string = target_str;
                   cfrom = cf; cto = ct; cstarted = started;
                   cduration = duration; ceasing = easing; ccurrent = cf };
               set_color_value h id property (string_of_color cf)
           | _ ->
               (* unresolvable endpoints (or a no-op) snap: animation is an
                  upgrade, never a gate on correctness *)
               Hashtbl.remove h.color_transitions key)
      | _ -> ()) previous_colors;
    List.iter (fun id ->
      if not (Lui_store.mem h.store id) then begin
        Hashtbl.remove h.flip_eligible id;
        Hashtbl.remove h.flip_anims id;
        Hashtbl.remove h.flip_snapshot id
      end
      else match layout_channel_of h.store id with
        | Some _ -> Hashtbl.replace h.flip_eligible id ()
        | None ->
          Hashtbl.remove h.flip_eligible id;
          Hashtbl.remove h.flip_anims id;
          Hashtbl.remove h.flip_snapshot id) !flip_checks;
    Hashtbl.iter (fun ((id, property) as key) from_value ->
      let position = spatial property in
      let prefix = if position then "position-" else "resize-" in
      match h.animation_time, Lui_store.prop h.store id (Lui_wire_schema.property_name property) with
      | Some started, Some (Lui_protocol.FloatValue target)
          when not (Hashtbl.mem reset id) && eligible id property
            && (position || animate_resize) && not h.reduced_motion && from_value <> target ->
          let duration = Option.value ~default:0 (Lui_store.int_prop h.store id (prefix ^ "duration")) in
          let declared = Lui_store.string_prop h.store id (prefix ^ "easing") in
          if (duration > 0 && (not position || declared <> None))
             || (position && declared = Some "spring") then begin
            let easing = Option.value ~default:"standard"
              declared in
            (* [spring] easing means physics on this host: response and
               damping read from the element's props, defaulting to the
               ADR 0008 split values (response 0.28, damping 0.8 — the
               250–300 ms class). The duration prop stays the opt-in. *)
            let spring =
              if easing <> "spring" then None
              else
                let response = Option.value ~default:0.28
                  (Lui_store.float_prop h.store id "spring-response")
                and damping = Option.value ~default:0.8
                  (Lui_store.float_prop h.store id "spring-damping") in
                if response > 0. && damping > 0.
                then Some Lui_motion.{ response; damping }
                else None in
            (match Hashtbl.find_opt h.transitions key with
             | Some motion when motion.property = property && motion.target = target -> ()
             | previous_motion ->
                 (* Retarget smoothly: the new channel starts at the
                    current value and — for springs — carries the
                    in-flight velocity instead of restarting. *)
                 let v =
                   match previous_motion, spring with
                   | Some motion, Some _ when motion.property = property -> motion.v
                   | _ -> 0. in
                 Hashtbl.replace h.transitions key
                   { property; from_value; target; started;
                     duration = float duration /. 1000.; easing; spring;
                     x = from_value; v; advanced = started });
            set_transition_value h id property from_value
          end else Hashtbl.remove h.transitions key
      | _ -> Hashtbl.remove h.transitions key) previous;
    h.dirty <- true;
    true

let resize h ~width ~height ~scale =
  h.width <- width;
  h.height <- height;
  h.scale <- scale;
  h.inv_count <- h.inv_count + 1;
  h.layout_epoch <- h.layout_epoch + 1;
  h.dirty <- true

let prof_t0 = Sys.time ()
let prof msg =
  if Sys.getenv_opt "LUI_HOST_PROF" <> None then
    Printf.eprintf "[host +%.3f] %s\n%!" (Sys.time () -. prof_t0) msg

let sync_layout h l =
  let sticky_anchors () =
    let shifts = Hashtbl.create 4 in
    if Option.is_some h.scroll_placement then
      Lui_store.iter_anchor_targets h.store (fun popup ->
        match Lui_store.string_prop h.store popup "anchor-target" with
        | Some target ->
            Option.iter (fun id ->
              Hashtbl.replace shifts id (h.sticky_shift id);
              Hashtbl.replace shifts popup (h.sticky_shift popup))
              (Lui_store.find_identifier h.store target)
        | None -> ());
    shifts in
  let sync shifts =
    let anchor_shift id =
      let x, y = h.anchor_shift id in
      match Hashtbl.find_opt shifts id with
      | Some (dx, dy) -> x +. dx, y +. dy
      | None -> x, y in
    l.lsync ~scale:h.scale ~measure:h.measure ~hidden:h.hidden
      ~ctx_anchor:(h.ctx_anchor ()) ~vport:h.vport ~anchor_shift
      ~width:(float h.width) ~height:(float h.height) h.store;
    let moved = l.lchanges () in
    if Hashtbl.length moved > 0 then h.layout_epoch <- h.layout_epoch + 1;
    moved in
  let before = sticky_anchors () in
  let moved = sync before in
  if Hashtbl.length before = 0 || Hashtbl.length moved = 0 then moved
  else begin
    (* Resize or reflow can change sticky translation while the engine
       solves the flow boxes. Refresh the dependent popup placements. *)
    let after = sticky_anchors () in
    if Hashtbl.fold (fun id shift changed ->
         changed || Hashtbl.find_opt before id <> Some shift) after false then
      let popup_moves = sync after in
      Hashtbl.iter (fun id () -> Hashtbl.replace popup_moves id ()) moved;
      popup_moves
    else moved
  end

(* FLIP measurement: after the layout sync, each eligible element
   whose origin moved at unchanged size starts (or retargets) a decay
   animation from its previous painted position. Size changes snap —
   resize interpolation is the resize channel's job, not FLIP's. *)
let detect_flips h l =
  Hashtbl.filter_map_inplace (fun id () ->
    if not (Lui_store.mem h.store id) then begin
      Hashtbl.remove h.flip_snapshot id;
      None
    end
    else begin
      (match l.lrect id with
       | Some newr ->
         (match Hashtbl.find_opt h.flip_snapshot id with
          | Some oldr when oldr.x <> newr.x || oldr.y <> newr.y
              || oldr.w <> newr.w || oldr.h <> newr.h ->
            (* flex layout rounds positions and sizes independently, so a
               pure translation can still carry sub-pixel size noise —
               exact float equality here would suppress nearly every
               legitimate move *)
            if Float.abs (oldr.w -. newr.w) < 1.5 && Float.abs (oldr.h -. newr.h) < 1.5
               && (oldr.x <> newr.x || oldr.y <> newr.y) then begin
            (match h.animation_time, layout_channel_of h.store id with
             | Some started, Some (duration, easing) when not h.reduced_motion ->
               (* Retarget from the visual position. An in-flight anim
                  keeps its original start time so noise-level layout
                  jitter cannot reset the clock forever — the decay
                  completes on the original schedule. *)
               let ox, oy, fstarted =
                 match Hashtbl.find_opt h.flip_anims id with
                 | Some fa -> fa.fdx, fa.fdy, fa.fstarted
                 | None -> 0., 0., started in
               let fx0 = oldr.x +. ox -. newr.x and fy0 = oldr.y +. oy -. newr.y in
               Hashtbl.replace h.flip_anims id
                 { fx0; fy0; fstarted; fduration = duration;
                   feasing = easing; fdx = fx0; fdy = fy0 };
               h.dirty <- true
             | _ -> ())
            end
          | _ -> ());
         Hashtbl.replace h.flip_snapshot id newr
       | None -> Hashtbl.remove h.flip_snapshot id);
      Some ()
    end) h.flip_eligible

(* Paint the current tree and render; returns pixel bytes. *)
let repaint h =
  prof "repaint begin";
  let moved =
    match h.layout with
    | None -> None
    | Some l ->
      (* Rebuilt every repaint, never per batch: the engine must see
         the store as it is NOW (several batches may land between
         paints) and the current frame size — layout is the single
         place that resolves both. *)
      let mv = sync_layout h l in
      detect_flips h l;
      if Option.is_some h.scroll_placement then add_sticky_moves h mv;
      Hashtbl.iter
        (fun id () -> Hashtbl.replace mv id ())
        h.moved_hints;
      (* FLIP-animated subtrees re-emit every frame while decaying. *)
      Hashtbl.iter
        (fun id _ -> Hashtbl.replace mv id ())
        h.flip_anims;
      Some mv
  in
  Hashtbl.reset h.flip_memo;
  if Hashtbl.length h.flip_anims > 0 then Lui_retained.invalidate h.retained;
  let hooks = { h.hooks with layout = paint_layout h; hidden = hidden h } in
  prof "layout done";
  (* The window clear follows the app theme's "background" token —
     what the web paints on <body>. Regions the tree does not cover
     must not flash the raw framebuffer. *)
  let clear =
    match hooks.color_of "background" with
    | Some c -> c
    | None -> { r = 0; g = 0; b = 0; a = 0 }
  in
  let vlists =
    match h.layout with Some l -> Some (l.llists ()) | None -> None
  in
  Lui_retained.paint_retained h.retained hooks h.store h.scene ?moved
    ?vlists ?present_popup:h.present_popup
    ~hints:h.paint_hints ~width:h.width ~height:h.height ~scale:h.scale
    ~clear ();
  Hashtbl.reset h.paint_hints;
  Hashtbl.reset h.moved_hints;
  prof "paint done";
  h.dirty <- false;
  let bytes = h.renderer.render h.scene in
  prof "render done";
  bytes

(* The backend record Lui_app.create consumes. *)
let backend h (profile : Lui_protocol.platform_profile) : Lui_protocol.backend =
  { backend_profile = profile; apply_batch = apply_batch h }
