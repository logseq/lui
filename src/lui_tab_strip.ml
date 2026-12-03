(* First-class tab strip (ADR 0008), built on existing elements so every
   backend renders it today. See the .mli for the model, the event
   vocabulary and the reorder/overflow contract. *)

module Tokens = Lui_tokens

type tab = {
  id : string;
  title : string;
  icon : Lui_elements.icon option;
  dirty : bool;
  activity : bool;
  attention : bool;
  closable : bool;
}

let tab ?icon ?(dirty = false) ?(activity = false) ?(attention = false)
    ?(closable = true) ~id ~title () =
  { id; title; icon; dirty; activity; attention; closable }

(* In-flight drag reorder: pointer anchor in the tab's coordinate stream,
   the index the tab started at and the slot the drag currently targets. *)
type drag = {
  drag_id : string;
  start_x : float;
  origin_index : int;
  target_index : int;
  width : float;
}

(* Click detection: the row elements report pointer events but no press,
   so a press-and-release within a small displacement is the click, and
   two clicks inside the platform's double-click window ask for rename. *)
let click_slop_px = 6.
let double_click_ms = 400.

let move_to_index items id target =
  let rec split acc index = function
    | [] -> List.rev acc, [], index
    | item :: rest ->
        if item.id = id then List.rev acc, item :: rest, index
        else split (item :: acc) (index + 1) rest
  in
  let before, found, _ = split [] 0 items in
  match found with
  | [] -> items
  | dragged :: rest ->
      let others = List.rev_append before rest in
      let rec insert index acc = function
        | [] -> List.rev (dragged :: acc)
        | item :: tail as all ->
            if index = 0 then List.rev_append acc (dragged :: all)
            else insert (index - 1) (item :: acc) tail
      in
      insert target [] others

let index_of items id =
  let rec loop index = function
    | [] -> None
    | item :: _ when item.id = id -> Some index
    | _ :: rest -> loop (index + 1) rest
  in
  loop 0 items

let tab_strip ?key ?tab_width ?editing ?on_tab_selected ?on_tab_closed
    ?on_tab_moved ?on_tab_renamed ?on_tab_rename_requested ?on_new_tab
    ?accessibility_identifier ~tabs:model ~selected () =
  Lui_elements.scoped (fun context ->
    let open Lui_elements in
    let tabs = model in
    let scheduler = context.Lui_ui.ui_scheduler in
    let drag_state = Signal.state scheduler None in
    let rename_text = Signal.state scheduler "" in
    let last_click = ref ("", -.double_click_ms) in
    ignore
      (Signal.own_signal context.Lui_ui.ui_scope (Signal.value drag_state));
    ignore
      (Signal.own_signal context.Lui_ui.ui_scope (Signal.value rename_text));
    let count = List.length tabs in
    let reorderable = tab_width <> None && on_tab_moved <> None in
    (* The presented order: the application's model with the dragged tab
       previewing at its target slot. Keying the row collection by id keeps
       each row mounted across the reorder, so backends with layout-change
       animation slide the siblings aside (FLIP). *)
    let display_s =
      Signal.map
        (fun drag ->
          match drag with
          | Some { drag_id; target_index; _ } ->
              move_to_index tabs drag_id target_index
          | None -> tabs)
        (Signal.value drag_state)
    in
    let finish_drag detail_drag commit =
      match detail_drag with
      | Some { drag_id; origin_index; target_index; _ } ->
          Signal.set drag_state None;
          if commit && reorderable && target_index <> origin_index then
            Option.iter (fun f -> f drag_id target_index) on_tab_moved
      | None -> ()
    in
    let press detail id index width =
      Signal.set drag_state
        (Some
           { drag_id = id; start_x = detail.Lui_protocol.x;
             origin_index = index; target_index = index; width })
    in
    let drag_move detail id =
      match Signal.get_state drag_state with
      | Some drag when drag.drag_id = id && reorderable && drag.width > 0. ->
          let slots =
            int_of_float
              (Float.round ((detail.Lui_protocol.x -. drag.start_x) /. drag.width))
          in
          let target_index = max 0 (min (count - 1) (drag.origin_index + slots)) in
          if target_index <> drag.target_index then
            Signal.set drag_state (Some { drag with target_index })
      | _ -> ()
    in
    let release detail _id =
      match Signal.get_state drag_state with
      | None -> ()   (* already released through a sibling or ancestor *)
      | Some drag ->
        let dragged =
          Float.abs (detail.Lui_protocol.x -. drag.start_x) > click_slop_px
        in
        finish_drag (Some drag) true;
        if not dragged then begin
          Option.iter (fun f -> f drag.drag_id) on_tab_selected;
          let now = Lui_clock.now (Lui_ui.clock context) in
          let previous_id, previous_at = !last_click in
          last_click := (drag.drag_id, now);
          if previous_id = drag.drag_id && now -. previous_at <= double_click_ms then begin
            last_click := ("", -.double_click_ms);
            Option.iter (fun f -> f drag.drag_id) on_tab_rename_requested
          end
        end
    in
    let cancel_drag id =
      match Signal.get_state drag_state with
      | Some drag when drag.drag_id = id -> finish_drag (Some drag) false
      | _ -> ()
    in
    let badge () =
      text ~value:"\xc2\xb7" ~font_size:"9" []
    in
    let close_button id =
      icon_button ~icon:`x ~size:`sm ~variant:`ghost
        ~accessibility_identifier:"tab-close"
        ~label:"Close tab"
        ~on_press:(fun () -> Option.iter (fun f -> f id) on_tab_closed)
        []
    in
    let tab_row (item : tab) index =
      let width = match tab_width with
        | Some width -> width
        | None -> 0 in
      let selected_here = item.id = selected in
      let editing_here = editing = Some item.id in
      let content =
        row ~cross:`center ~gap:(Tokens.space_value `xs)
          ~padding_horizontal:(Tokens.space_value `sm)
          ~grow:1.
          ((match item.icon with
            | Some name -> [icon ~name ~size:`sm []]
            | None -> [])
           @
           (if editing_here then
              [ input ~kind:`text
                  ~text:item.title ~autofocus:true
                  ~accessibility_identifier:"tab-rename"
                  ~on_input:(fun value -> Signal.set rename_text value)
                  ~on_submit:(fun () ->
                    (* an untouched field submits empty: keep the title *)
                    let value = Signal.get_state rename_text in
                    let value = if value = "" then item.title else value in
                    Option.iter (fun f -> f item.id value) on_tab_renamed)
                  [] ]
            else
              [ text ~value:item.title ~role:`subheadline
                  ~foreground:
                    (Tokens.color_value
                       (if selected_here then `foreground else `muted_foreground))
                  [] ])
           @ (if item.dirty then [ text ~value:"\xe2\x97\x8f" ~font_size:"8"
                 ~foreground:(Tokens.color_value `warning) [] ] else [])
           @ (if item.activity then [ badge () ] else [])
           @ (if item.attention then [ text ~value:"\xe2\x97\x8f" ~font_size:"8"
                 ~foreground:(Tokens.color_value `destructive) [] ] else [])
           @ (if item.closable && on_tab_closed <> None then [ close_button item.id ] else []))
      in
      row ~key:item.id ~cross:`center
        ?width:(if width > 0 then Some width else None)
        ~corner_radius:(Tokens.radius_value `sm)
        ~background:
          (if selected_here then Tokens.color_value `surface_raised
           else Tokens.color_value `transparent)
        ~accessibility_identifier:("tab-" ^ item.id)
        ~data_attrs:[ "role", "tab" ]
        ~on_pointer_down:(fun detail -> press detail item.id index (float width))
        ~on_pointer_move:(fun detail ->
          match Signal.get_state drag_state with
          | Some drag -> drag_move detail drag.drag_id
          | None -> ())
        ~on_pointer_up:(fun detail ->
          match Signal.get_state drag_state with
          | Some drag -> release detail drag.drag_id
          | None -> ())
        ~on_pointer_cancel:(fun _ ->
          match Signal.get_state drag_state with
          | Some drag -> cancel_drag drag.drag_id
          | None -> ())
        [ content ]
    in
    let strip =
      keyed ~source:display_s ~key:(fun (item : tab) -> item.id)
        ~cmp:String.compare
        ~mount:(fun item_s ->
          let item = Signal.get item_s in
          let index =
            match index_of tabs item.id with Some index -> index | None -> 0
          in
          tab_row item index)
    in
    let new_tab_button =
      match on_new_tab with
      | None -> []
      | Some handler ->
          [ icon_button ~icon:`plus ~size:`sm ~variant:`ghost
              ~accessibility_identifier:"tab-strip-new"
              ~label:"New tab" ~on_press:handler [] ]
    in
    let strip_move detail =
      match Signal.get_state drag_state with
      | Some drag -> drag_move detail drag.drag_id
      | None -> ()
    in
    let strip_up detail =
      match Signal.get_state drag_state with
      | Some drag -> release detail drag.drag_id
      | None -> ()
    in
    let strip_cancel _ =
      match Signal.get_state drag_state with
      | Some drag -> cancel_drag drag.drag_id
      | None -> ()
    in
    scroll ~orientation:`horizontal ?key ?accessibility_identifier
      [ row ~cross:`center ~gap:(Tokens.space_value (`px 1))
          ~on_pointer_move:strip_move ~on_pointer_up:strip_up
          ~on_pointer_cancel:strip_cancel
          ~on_pointer_leave:(fun () ->
            match Signal.get_state drag_state with
            | Some drag -> cancel_drag drag.drag_id
            | None -> ())
          ([ strip ] @ new_tab_button) ])
