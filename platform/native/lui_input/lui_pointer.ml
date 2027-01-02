(* Pointer tracking state — see lui_pointer.mli for the contract.
   Owns the last pointer position, hover/hover-detail tracking and
   press capture. Pure transitions: they consume a precomputed hit
   path and return actions for the driver. *)

open Lui_protocol

module Nodes = Set.Make (Int)

type split_resize = { node : int; origin : float; fraction : float; span : float }

type state = {
  resize : split_resize option;
  x : float;          (* last pointer position, logical px *)
  y : float;
  hovered : int;      (* topmost hit node under the pointer *)
  details : int list; (* pointer-enabled hovered ancestors, deepest first *)
  targets : Nodes.t;
  revision : int;
  pressed : int;      (* activation target captured on button down *)
  press_detail : int; (* node that received PointerDown *)
  capture : (Lui_store.node * Lui_input.mods) option;
}

let initial =
  { resize = None; x = 0.; y = 0.; hovered = 0; details = [];
    targets = Nodes.empty; revision = -1; pressed = 0; press_detail = 0; capture = None }

let position st = (st.x, st.y)
let hovered st = st.hovered
let detail st = match st.details with id :: _ -> id | [] -> 0
let pressed st = st.pressed
let press_detail st = st.press_detail
let note_pos st ~x ~y = { st with x; y }

let resizing st = Option.is_some st.resize

let start_resize st ~node ~x ~fraction ~span =
  if not (Float.is_finite span) || span <= 0. then
    invalid_arg "Split resize requires a positive finite track";
  { st with pressed = 0; press_detail = 0; capture = None;
    resize = Some {node; origin=x; fraction; span} }

let resize store st ~x =
  match st.resize with
  | None -> st,None
  | Some drag when not (Lui_store.mem store drag.node)
      || not (Lui_query.node_enabled store drag.node)
      || Lui_store.int_prop store drag.node "resize-handle-width" = Some 0 ->
      {st with resize=None},None
  | Some drag ->
    let value = max 0. (min 1. (drag.fraction +. (x -. drag.origin) /. drag.span)) in
    if Lui_store.float_prop store drag.node "value" = Some value then st,None
    else st,Some (drag.node,value)

(* Pointer enter/leave belongs to every opted-in ancestor, as on Web.
   Cache the chain until the hit node or store changes: coordinate-only moves
   must not rebuild ancestor collections or repeat event eligibility checks. *)
let move store st ~path ~x ~y =
  let hover = match path with id :: _ -> id | [] -> 0 in
  let revision = Lui_store.revision store in
  if hover = st.hovered && revision = st.revision then
    ({ st with x; y }, [])
  else
    let details = List.filter (fun id ->
      Lui_query.pointer_enabled store id && Lui_query.node_enabled store id
      && Lui_query.event_supported store id (PointerEnter id)) path in
    let targets, acts =
      if details = st.details then st.targets, []
      else
        let targets = List.fold_left (fun nodes id -> Nodes.add id nodes) Nodes.empty details in
        let leaves = List.filter_map (fun id ->
          if not (Nodes.mem id targets) && Lui_query.node_enabled store id
             && Lui_query.event_supported store id (PointerLeave id)
          then Some (`Dispatch (PointerLeave id)) else None) st.details in
        let enters = List.fold_left (fun actions id ->
          if Nodes.mem id st.targets then actions
          else `Dispatch (PointerEnter id) :: actions) [] details in
        targets, leaves @ enters
    in
    let changed = hover <> st.hovered || details <> st.details in
    let st = { st with x; y; hovered = hover; details; targets; revision } in
    (st, if changed then acts @ [ `Repaint ] else acts)

(* Button down: record position, capture the press-detail and
   activation targets, emit PointerDown / DoublePress /
   ContextMenuPress dispatches. *)
let down store st ~path ~x ~y ~button ~clicks ~mods =
  let st = note_pos st ~x ~y in
  match button with
  | Lui_input.Left ->
    let down_acts, press_detail =
      let event id = PointerDown (id, Lui_query.dummy_detail) in
      (* pointer-enabled is shared with hover, input and press. An opted-in
         passive leaf is not a down listener; keep searching its hit ancestry.
         Old raw clients which only set pointer-enabled retain their fallback. *)
      let explicit = Lui_query.pick store path (fun s id ->
          (Lui_query.bool_prop s id "pointer-down-enabled" || Lui_query.bool_prop s id "pointer-capture")
          && Lui_query.event_supported s id (event id)) in
      match (match explicit with Some _ -> explicit | None -> Lui_query.detail_target store path event) with
      | Some id ->
        ( [ `Dispatch
              (PointerDown
                 (id, Lui_query.detail_of store id x y mods 0)) ],
          id )
      | None -> ([], 0)
    in
    let pressed =
      match Lui_query.press_target store path with
      | Some id -> id
      | None -> 0
    in
    let double =
      if clicks = 2 then
        match
          Lui_query.pick store path (fun s id ->
              Lui_query.event_supported s id (DoublePress id))
        with
        | Some id -> [ `Dispatch (DoublePress id) ]
        | None -> []
      else []
    in
    let capture =
      if press_detail <> 0 && Lui_query.bool_prop store press_detail "pointer-capture" then
        Option.map (fun node -> node, mods) (Lui_store.find_opt store press_detail)
      else None in
    (match capture with
     | Some _ when pressed <> 0 && pressed <> press_detail
         && (Lui_query.bool_prop store pressed "press-enabled" || Lui_query.focus_candidate store pressed)
         && List.find_opt (fun id -> id = pressed || id = press_detail) path = Some pressed ->
         (* A button inside a titlebar owns its own click, not a titlebar drag. *)
         ({ st with press_detail = 0; pressed; capture = None }, double)
     | Some _ ->
         (* The captured sequence finishes with PointerUp, not a second Press. *)
         ({ st with press_detail; pressed = 0; capture }, down_acts)
     | None -> ({ st with press_detail; pressed; capture }, down_acts @ double))
  | Lui_input.Right ->
    ( st,
      let event id = ContextMenuPress (id, Lui_query.dummy_detail) in
      (* pointer-enabled is shared with hover, press and pointer-down; only
         explicit context-menu hosts opt into ContextMenuPress so hover-only
         or press-only descendants never swallow right-clicks meant for an
         ancestor. *)
      match
        Lui_query.pick store path (fun s id ->
            Lui_query.bool_prop s id "context-menu-enabled"
            && Lui_store.prop s id "pointer-enabled" <> Some (BoolValue false)
            && Lui_query.event_supported s id (event id))
      with
      | Some id ->
        [ `Dispatch
            (ContextMenuPress
               (id, Lui_query.detail_of store id x y mods 2)) ]
      | None -> [] )
  | _ -> (st, [])

(* A retained id may be reused after a drop, so validate the capture
   against the mounted node, not just its integer id. *)
let clear_press st = { st with pressed = 0; press_detail = 0; resize = None; capture = None }

let validate_capture store st =
  match st.capture with
  | Some (node, _) when
      not (Option.fold ~none:false ~some:(( == ) node) (Lui_store.find_opt store st.press_detail)
           && Lui_query.chain_enabled store st.press_detail
           && not (Lui_store.inert_in_chain store st.press_detail)
           && Lui_query.pointer_enabled store st.press_detail
           && Lui_query.bool_prop store st.press_detail "pointer-capture") -> clear_press st
  | _ -> st

let captured_event store st make =
  Option.bind st.capture (fun (_, mods) ->
    let id = st.press_detail in
    let event = make id (Lui_query.detail_of store id st.x st.y mods 0) in
    if Lui_query.event_supported store id event then Some event else None)

(* [pressed] survives up — the driver's click step compares the activation
   target before calling [clear_press]. *)
let up store st ~x ~y ~button ~mods =
  let st = validate_capture store st in
  let st = note_pos st ~x ~y in
  match button with
  | Lui_input.Left ->
    let acts =
      if st.press_detail <> 0
         && Lui_query.node_enabled store st.press_detail
         && Lui_query.event_supported store st.press_detail
              (PointerUp (st.press_detail, Lui_query.dummy_detail))
      then
        [ `Dispatch
            (PointerUp
               (st.press_detail,
                Lui_query.detail_of store st.press_detail x y mods 0)) ]
      else []
    in
    ({ st with press_detail = 0; capture = None }, acts)
  | _ -> (st, [])
