(* DOM application of retained patch batches — port of web.cljc apply-dom-op. *)

open Lui_protocol
open Lui_web_types
module W = Webapi.Dom
module Store = Lui_web_store
module Nodes = Lui_web_nodes
module Util = Lui_web_util
module Ext = Lui_web_extensions

external element_is_connected : W.Element.t -> bool = "isConnected"
  [@@mel.get]

(* Web Animations API for FLIP playback. *)
type waapi_animation

external waapi_animate : W.Element.t -> 'a -> 'b -> waapi_animation = "animate"
  [@@mel.send]

external waapi_cancel : waapi_animation -> unit = "cancel" [@@mel.send]

external waapi_play_state : waapi_animation -> string = "playState" [@@mel.get]

(* finished-playback callback: cancel() never fires it, so retargeted
   playbacks do not double-measure — only the slide that truly settles does *)
external set_waapi_onfinish : waapi_animation -> (unit -> unit) -> unit = "onfinish"
[@@mel.set]

type flip_state

external make_flip_state : animation:waapi_animation -> x:float -> y:float ->
  ms:float -> dist:float -> flip_state = "" [@@mel.obj]

external fs_animation : flip_state -> waapi_animation = "animation" [@@mel.get]
external fs_x : flip_state -> float = "x" [@@mel.get]
external fs_y : flip_state -> float = "y" [@@mel.get]
external fs_ms : flip_state -> float = "ms" [@@mel.get]
external fs_dist : flip_state -> float = "dist" [@@mel.get]

external set_own_flip : W.Element.t -> flip_state -> unit = "__luiFlip"
  [@@mel.set]

external own_flip : W.Element.t -> flip_state option = "__luiFlip"
  [@@mel.get] [@@mel.return nullable]

(* FLIP layout animation, mirroring the native host's contract: an element
   opts in by naming [layout] in its transition prop ("layout 180ms
   ease-out"). When a structurally relevant batch lands, eligible elements
   whose position changed play the delta back to zero through the Web
   Animations API. [layout] is not a CSS property, so the browser ignores
   the segment in the stylesheet while this backend reads it as the
   opt-in. *)
(* Transition segments split on top-level commas only: a cubic-bezier
   easing carries commas inside its parentheses and must survive as one
   token for the browser to accept it. *)
let split_transition_segments spec =
  let len = String.length spec in
  let rec scan index depth start acc =
    if index >= len then
      List.rev (String.sub spec start (len - start) :: acc)
    else
      match spec.[index] with
      | '(' -> scan (index + 1) (depth + 1) start acc
      | ')' -> scan (index + 1) (max 0 (depth - 1)) start acc
      | ',' when depth = 0 ->
          scan (index + 1) depth (index + 1)
            (String.sub spec start (index - start) :: acc)
      | _ -> scan (index + 1) depth start acc
  in
  scan 0 0 0 []

let parse_layout_segment spec =
  let parse_time_ms tok =
    let len = String.length tok in
    if len > 2 && String.sub tok (len - 2) 2 = "ms" then
      Float.of_string_opt (String.sub tok 0 (len - 2))
    else if len > 1 && String.sub tok (len - 1) 1 = "s" then
      Option.map (fun s -> s *. 1000.) (Float.of_string_opt (String.sub tok 0 (len - 1)))
    else None
  in
  List.find_map (fun seg ->
    let tokens = List.filter (fun t -> t <> "")
      (String.split_on_char ' ' (String.trim seg)) in
    match tokens with
    | "layout" :: rest -> (
        match List.filter_map parse_time_ms rest with
        | duration :: _ when duration > 0. ->
            (* honor the declared CSS easing keyword — the browser resolves
               it natively. Non-time tokens make up the easing, defaulting
               to ease-in-out like the native host's standard. *)
            let easing_tokens =
              List.filter (fun tok -> Option.is_none (parse_time_ms tok)) rest
            in
            let easing =
              match easing_tokens with
              | [] -> "ease-in-out"
              | tokens -> String.concat " " tokens
            in
            Some (duration, easing)
        | _ -> None)
    | _ -> None)
    (split_transition_segments spec)

let flip_befores_of_store renderer =
  let befores = ref [] in
  Node_table.iter
    (fun node current ->
      match Property_map.find_opt Transition current.retained_properties with
      | Some (StringValue spec) -> (
          match parse_layout_segment spec with
          | Some (ms, easing) ->
              let element = Lazy.force current.platform_node in
              if element_is_connected element then begin
                let rect = W.Element.getBoundingClientRect element in
                befores :=
                  (node, element, W.DomRect.left rect, W.DomRect.top rect, ms, easing)
                  :: !befores
              end
          | None -> ())
      | _ -> ())
    renderer.web_store.retained_nodes;
  !befores

let playback_flip renderer befores =
  (* raw absolute displacement per eligible node *)
  let raw = Hashtbl.create 8 in
  (* Retargeting: a reorder landing mid-animation must continue from the
     visible position, not jump. The before measurement already reads the
     displaced rect (getBoundingClientRect includes transforms); cancel our
     own in-flight playback here so the after measurement reads the final
     layout position, then the new animation spans the true remaining
     delta. No frame paints between cancel and the replacement animate
     within this task. *)
  (* cancel upfront so measurements are clean, but remember each running
     playback's destination: an element whose layout target did not move in
     this batch continues its slide with a velocity-scaled tail instead of
     restarting the full duration. *)
  let previous = Hashtbl.create 4 in
  List.iter
    (fun (node, element, _x0, _y0, _ms, _easing) ->
      match own_flip element with
      | Some state ->
          (* only a live playback continues: a finished one leaves the
             expando behind, and scaling a fresh reorder by its stale
             timing would stretch the slide arbitrarily. Read playState
             before cancelling — cancel itself drops it to idle. *)
          let play_state = waapi_play_state (fs_animation state) in
          waapi_cancel (fs_animation state);
          if play_state = "running" || play_state = "pending" then
            Hashtbl.replace previous node state
      | None -> ())
    befores;
  let entries =
    List.filter_map
      (fun (node, element, x0, y0, ms, easing) ->
        if element_is_connected element then begin
          let rect = W.Element.getBoundingClientRect element in
          let dx = x0 -. W.DomRect.left rect in
          let dy = y0 -. W.DomRect.top rect in
          if Float.abs dx > 0.5 || Float.abs dy > 0.5 then begin
            Hashtbl.replace raw node (dx, dy);
            Some (node, element, dx, dy, ms, easing,
                  W.DomRect.left rect, W.DomRect.top rect)
          end
          else None
        end
        else None)
      befores
  in
  if entries <> [] then begin
    (* DOM transforms compose down the tree, so each element animates only
       the delta not already carried by its nearest animated ancestor:
       raw minus the ancestor's raw, telescoping back to the absolute
       displacement the measurement saw. *)
    let nearest_animated node =
      let rec walk id =
        match Store.node renderer.web_store id with
        | Some current -> (
            match current.retained_parent with
            | Some pid when Hashtbl.mem raw pid -> Some pid
            | Some pid -> walk pid
            | None -> None)
        | None -> None
      in
      walk node
    in
    List.iter
      (fun (node, element, dx, dy, ms, easing, x1, y1) ->
        let pdx, pdy =
          match nearest_animated node with
          | Some pid -> Hashtbl.find raw pid
          | None -> 0., 0.
        in
        let ox = dx -. pdx and oy = dy -. pdy in
        if Float.abs ox > 0.5 || Float.abs oy > 0.5 then begin
          let transform_from =
            Printf.sprintf "translate(%spx, %spx)" (Js.Float.toString ox)
              (Js.Float.toString oy)
          in
          let keyframes =
            [%mel.obj { transform = [| transform_from; "translate(0px, 0px)" |] }]
          in
          let ms =
            match Hashtbl.find_opt previous node with
            | Some state
              when Float.abs (x1 -. fs_x state) <= 0.5
                   && Float.abs (y1 -. fs_y state) <= 0.5
                   && fs_dist state > 0.5 ->
                (* same destination as the cancelled playback: the layout
                   move already animating is the one we still want, so the
                   tail keeps the original average velocity instead of
                   restarting a full-duration slide *)
                let residual = Float.sqrt ((ox *. ox) +. (oy *. oy)) in
                fs_ms state *. (residual /. fs_dist state)
            | _ -> ms
          in
          let options =
            [%mel.obj
              { duration = ms; easing; composite = "replace" }]
          in
          let animation = waapi_animate element keyframes options in
          let dist = Float.sqrt ((ox *. ox) +. (oy *. oy)) in
          set_own_flip element
            (make_flip_state ~animation ~x:x1 ~y:y1 ~ms ~dist);
          (* translations are invisible to ResizeObserver and a batch-end
             sample mid-flight reads the transform-shifted rect — measure
             again when the slide truly finishes. A timer would risk firing
             early because the browser can start playback a frame late *)
          set_waapi_onfinish animation (fun () ->
              Lui_web_events.schedule_frames renderer)
        end)
      entries
  end

let prev_node previous_nodes node_id = previous_nodes node_id

let prev_kind_is previous_nodes node_id expected =
  match prev_node previous_nodes node_id with
  | Some current -> Store.standard_kind_is current expected
  | None -> false

let prev_modal previous_nodes node_id =
  match prev_node previous_nodes node_id with
  | Some current -> (
      match Store.standard_kind current with
      | Some kind -> modal_surface kind
      | None -> false)
  | None -> false

let prev_anchored_tooltip previous_nodes node_id =
  match prev_node previous_nodes node_id with
  | Some current -> Store.anchored_tooltip current
  | None -> false

let retained_content_container current dom_node =
  match Store.standard_kind current with
  | Some kind -> Util.content_container kind dom_node
  | None -> dom_node

let dom_child_container renderer node dom_node =
  match Store.node renderer.web_store node with
  | Some current -> retained_content_container current dom_node
  | None -> dom_node

let dom_child_container_before renderer previous_nodes node dom_node =
  match Store.node renderer.web_store node with
  | Some current -> retained_content_container current dom_node
  | None -> (
      match prev_node previous_nodes node with
      | Some previous -> retained_content_container previous dom_node
      | None -> dom_node)

let portal_parent renderer previous_nodes parent child =
  if prev_kind_is previous_nodes child Toast then renderer.web_toast_viewport
  else if
    prev_kind_is previous_nodes child DropdownMenu
    || prev_kind_is previous_nodes child Popover
    || prev_modal previous_nodes child
    || prev_anchored_tooltip previous_nodes child
  then renderer.web_portal_root
  else if prev_kind_is previous_nodes child ContextMenu then
    renderer.web_portal_root
  else
    dom_child_container_before renderer previous_nodes parent
      (Nodes.dom_node_before renderer previous_nodes parent)

let cleanup_node ?(preserve_icons=false) renderer node =
  if preserve_icons then Lui_web_widgets.forget_app_icon renderer node
  else Lui_web_widgets.release_app_icon renderer node;
  Lui_web_layout.cleanup renderer node;
  Hashtbl.remove renderer.web_portal_nodes node;
  Lui_web_events.release_appear renderer node;
  Lui_web_events.release_environment renderer node;
  Lui_web_events.release_frame renderer node;
  (match Hashtbl.find_opt renderer.web_virtual_lists node with
   | Some state -> state.dispose_virtual ()
   | None -> ());
  Lui_web_menu.release_context_host_events renderer node;
  Lui_web_events.release_pointer_events renderer node;
  Lui_web_events.release_focus_within renderer node;
  match Hashtbl.find_opt renderer.web_cleanups node with
  | Some cleanup ->
      cleanup ();
      Hashtbl.remove renderer.web_cleanups node
  | None -> ()

(* a retained child only advances the DOM insertion index when its
   platform node is a DOM child of the container right now — portal
   children (menus, modals, toasts), never-mounted segments and nodes
   dropped inside the same batch all sit outside it and must be skipped *)
let child_counted_in_container child container =
  match (Lazy.force child.platform_node) |> W.Element.parentElement with
  | Some actual -> actual == container
  | None -> false

type child_shadow = {
  items : Lui_indexed_sequence.t;
  mutable prefix_container : W.Element.t option;
}

let shadow_of_list children =
  { items = Lui_indexed_sequence.of_list children; prefix_container = None }

let shadow_insert shadow index child =
  Lui_indexed_sequence.insert shadow.items index child;
  Lui_indexed_sequence.set_weight shadow.items child 0


let shadow_remove shadow child =
  if Lui_indexed_sequence.index shadow.items child <> None then
    Lui_indexed_sequence.remove shadow.items child

let shadow_refresh_weight renderer previous_nodes shadow child =
  match shadow.prefix_container with
  | None -> ()
  | Some container ->
    let current = match Store.node renderer.web_store child with
      | Some _ as current -> current
      | None -> previous_nodes child in
    let counted = match current with
      | Some current when Lazy.is_val current.platform_node ->
        child_counted_in_container current container
      | _ -> false in
    Lui_indexed_sequence.set_weight shadow.items child (if counted then 1 else 0)

let visible_child_index renderer previous_nodes ~container ~children index =
  (match children.prefix_container with
   | Some previous when previous == container -> ()
   | _ ->
     children.prefix_container <- Some container;
     Lui_indexed_sequence.iter
       (shadow_refresh_weight renderer previous_nodes children) children.items);
  Lui_indexed_sequence.prefix_weight children.items index

let focused_descendant renderer dom_node =
  let document =
    W.Document.unsafeAsHtmlDocument renderer.web_document
  in
  match W.HtmlDocument.activeElement document with
  | Some focused ->
      if W.Element.contains (W.Element.asNode focused) dom_node then
        Some focused
      else None
  | None -> None

let refresh_structured_children renderer parent =
  match Store.node renderer.web_store parent with
  | Some current -> (
      match Store.standard_kind current with
      | Some Stepper -> Lui_web_widgets.update_stepper renderer parent
      | Some Timeline -> Lui_web_widgets.update_timeline renderer parent
      | _ -> ())
  | None -> ()

let refresh_dropdown_parent renderer parent =
  match Store.node renderer.web_store parent with
  | Some parent_node ->
      if Store.standard_kind_is parent_node DropdownMenu then begin
        Lui_web_menu.refresh_dropdown_item_roles renderer parent;
        ignore (Lui_web_menu.refresh_combobox_list_state renderer parent)
      end
  | None -> ()

(* Parent-scoped follow-ups that ops used to run once per patch op: a menu
   with n inserted children re-scanned all of them n times, each pass ending
   in a combobox state sync that reads popup geometry. The ops loop now only
   records the touched parent ids and the batch epilogue runs each refresh
   once per parent. *)
type batch_effects = {
  dropdowns : (int, unit) Hashtbl.t;
  comboboxes : (int, unit) Hashtbl.t;
  splits : (int, unit) Hashtbl.t;
  popups : (int, unit) Hashtbl.t;
  bottom_tabs : (int, unit) Hashtbl.t;
}

let new_effects () =
  { dropdowns = Hashtbl.create 4;
    comboboxes = Hashtbl.create 4;
    splits = Hashtbl.create 4;
    popups = Hashtbl.create 4;
    bottom_tabs = Hashtbl.create 4 }

let queue_split effects node = Hashtbl.replace effects.splits node ()

let run_effects renderer effects =
  Lui_web_props.refresh_portal_inheritance renderer;
  Hashtbl.iter
    (fun parent () -> refresh_dropdown_parent renderer parent)
    effects.dropdowns;
  Hashtbl.iter
    (fun parent () ->
      match Store.node renderer.web_store parent with
      | Some parent_node
        when Store.standard_kind_is parent_node DropdownMenu ->
          ignore
            (Lui_web_menu.refresh_combobox_list_state renderer parent)
      | _ -> ())
    effects.comboboxes;
  (* one geometry pass per touched split — inside the ops loop each call
     re-read clientWidth right after style writes *)
  Hashtbl.iter
    (fun node () -> Lui_web_split.update_split renderer node)
    effects.splits;
  Hashtbl.iter
    (fun parent () -> Lui_web_widgets.refresh_bottom_tabs renderer parent)
    effects.bottom_tabs;
  (* Anchor changes can leave every observed size unchanged. Position once
     after the batch's final styles and split geometry have landed. *)
  Hashtbl.iter
    (fun node () ->
      match Store.node renderer.web_store node with
      | Some current ->
          (match Store.standard_kind current with
           | Some DropdownMenu -> Lui_web_position.position_dropdown renderer node
           | Some Popover -> Lui_web_position.position_popover renderer node
           | Some Tooltip when Store.anchored_tooltip current ->
               Lui_web_position.position_tooltip renderer node
           | _ -> ())
      | None -> ())
    effects.popups

let refresh_parent_for_prop renderer effects node property =
  (match property with
   | AnchorValue | AnchorTarget | AnchorRect | AnchorAlignmentValue | AnchorOffset | AnchorAlignmentOffset | CollisionPadding | PopupX | PopupY ->
       Hashtbl.replace effects.popups node ()
   | _ -> ());
  match Store.node renderer.web_store node with
  | Some current -> (
      match current.retained_parent with
      | Some parent -> (
          if property = MinWidth then queue_split effects parent;
          match Store.node renderer.web_store parent with
          | Some parent_node ->
              if
                Store.standard_kind_is parent_node Tabs
                && (property = Selected || property = Enabled)
              then
                Lui_web_focus.refresh_tabs_roving renderer.web_store
                  renderer.web_document parent;
              if
                Store.standard_kind_is parent_node BottomTabs
                && (property = Selected || property = Enabled)
              then Hashtbl.replace effects.bottom_tabs parent ();
              if Store.standard_kind_is parent_node DropdownMenu then
                Hashtbl.replace effects.comboboxes parent ()
          | None -> ())
      | None -> ())
  | None -> ()

let attach_mounted_root renderer node =
  match Store.node renderer.web_store node,
    Hashtbl.find_opt renderer.web_mounted_roots node with
  | Some current, Some host when current.retained_parent = None ->
      W.Element.appendChild (W.Element.asNode (Lazy.force current.platform_node)) host
  | _ -> ()

let apply_create renderer node kind =
  let created = Nodes.dom_node renderer node in
  (* the store already holds this batch's `as` prop at DOM-apply time, so a
     phrasing kind created with an override tag gets swapped before the id
     and event wiring below are attached. *)
  let created =
    match
      Store.node renderer.web_store node
      |> Option.map (fun current ->
             Property_map.find_opt As current.retained_properties)
    with
    | Some (Some (StringValue tag)) -> (
        match Nodes.retag renderer node tag with
        | Some next -> next
        | None -> created)
    | _ -> created
  in
  W.Element.setAttribute "id" (Util.node_dom_id node) created;
  if kind = Accordion then Util.initialize_accordion_semantics node created;
  if kind = ViewThatFits then Lui_web_fit.attach renderer node created;
  if kind = ListContainer then Lui_web_list.install renderer node;
  Lui_web_events.attach_events renderer node kind created;
  attach_mounted_root renderer node

let popup_container = Nodes.popup_container

let insert_menu_item_role renderer _child current parent =
  if Store.menu_item_row current then
    match popup_container renderer parent with
    | Some (container_id, `Menu) ->
        W.Element.setAttribute "role" "menuitem" (Lazy.force current.platform_node);
        W.Element.setAttribute "tabindex" "-1" (Lazy.force current.platform_node);
        W.Element.removeAttribute "aria-selected" (Lazy.force current.platform_node);
        Lui_web_menu.initialize_menu_focus renderer container_id
    | _ -> ()

(* a child removed or reparented by a later op in the same batch has no
   mount to perform — its wiring belongs to the parent it ends under *)
let mount_inserted_child renderer parent child current =
  if current.retained_parent = Some parent then
    match Store.standard_kind current with
  | Some Radio -> Lui_web_focus.update_radio_group renderer child
  | Some DropdownMenu ->
      (match current.retained_parent with
       | Some parent ->
           Lui_web_menu.update_picker_expanded renderer parent true
       | None -> ());
      Lui_web_menu.mount_dropdown renderer child
  | Some Popover -> Lui_web_menu.mount_popover renderer child
  | Some (Dialog | Sheet) ->
      Lui_web_overlay.open_modal renderer child (Lazy.force current.platform_node)
  | Some Tooltip ->
      if Store.anchored_tooltip current then
        Lui_web_overlay.mount_tooltip renderer child (Lazy.force current.platform_node)
  | Some Toast ->
      Lui_web_overlay.mount_toast renderer child (Lazy.force current.platform_node)
  | _ -> ()

let insert_child_dom renderer previous_nodes children_of effects parent
    child index =
  let parent_dom = Nodes.dom_node_before renderer previous_nodes parent in
  let child_dom = Nodes.dom_node_before renderer previous_nodes child in
  match Store.node renderer.web_store child with
  | None ->
      (* dropped again inside this batch — insert anyway so the later
         remove op finds the element where the op stream put it *)
      Util.insert_dom_child parent_dom child_dom index
  | Some current -> (
      if Store.portal_surface_node renderer.web_store child
         || Store.standard_kind_is current Popover then
        Hashtbl.replace renderer.web_portal_nodes child child_dom;
      match Store.standard_kind current with
      | Some BottomTab -> (
          match Store.node renderer.web_store parent with
          | Some parent_node
            when Store.standard_kind_is parent_node BottomTabs ->
              Util.insert_dom_child
                (Util.bottom_tabs_pages_node parent_dom) child_dom index;
              ignore
                (Lui_web_widgets.create_bottom_tab_trigger renderer parent
                   child index);
              Hashtbl.replace effects.bottom_tabs parent ()
          | _ ->
              let container =
                dom_child_container renderer parent parent_dom
              in
              Util.insert_dom_child container child_dom
                (visible_child_index renderer previous_nodes ~container
                   ~children:(children_of parent) index))
      | Some Toast ->
          W.Element.appendChild (W.Element.asNode child_dom)
            renderer.web_toast_viewport
      | Some DropdownMenu | Some Popover ->
          W.Element.appendChild (W.Element.asNode child_dom)
            renderer.web_portal_root
      | Some Tooltip when Store.anchored_tooltip current ->
          W.Element.appendChild (W.Element.asNode child_dom)
            renderer.web_portal_root
      | Some kind when modal_surface kind ->
          W.Element.appendChild
            (W.Element.asNode (Util.modal_layer_node child_dom))
            renderer.web_portal_root
      | Some ContextMenu ->
          W.Element.appendChild (W.Element.asNode child_dom)
            renderer.web_portal_root
      | Some (SwipeActions | SwipeAction) -> ()
      | _ ->
          let container =
            dom_child_container renderer parent parent_dom
          in
          Util.insert_dom_child container child_dom
            (visible_child_index renderer previous_nodes ~container
               ~children:(children_of parent) index))

let apply_insert_child renderer previous_nodes children_of effects parent
    child index =
  insert_child_dom renderer previous_nodes children_of effects parent
    child index;
  (* Restore the authored weight when moving out of a normalized flex row. *)
  (match Store.node renderer.web_store child with
   | Some item when Property_map.mem GrowValue item.retained_properties ->
       Lui_web_layout.set_style (Lazy.force item.platform_node) "flex-grow"
         (Js.Float.toString (Store.float_property renderer child GrowValue 0.))
   | _ -> ());
  Lui_web_layout.sync_grid_child renderer parent child;
  queue_split effects parent;
  Lui_web_focus.refresh_button_context renderer child;
  refresh_structured_children renderer parent;
  (match Store.node renderer.web_store child with
   | Some current ->
       insert_menu_item_role renderer child current parent;
       mount_inserted_child renderer parent child current;
       Lui_web_layers.reconcile_owner renderer.web_layers
         renderer.web_document child current.retained_parent;
       (* a freshly inserted ContextMenu arm its host's listener bundle *)
       if Store.standard_kind_is current ContextMenu then
         Lui_web_menu.sync_context_host_events renderer parent
           (Nodes.dom_node_before renderer previous_nodes parent)
   | None -> ());
  Hashtbl.replace effects.dropdowns parent ()

let remove_bottom_tab renderer parent child =
  let tabs_dom = Nodes.dom_node renderer parent in
  let pages = Util.bottom_tabs_pages_node tabs_dom in
  let bar = Util.bottom_tabs_bar_node tabs_dom in
  let child_dom = Nodes.dom_node renderer child in
  if W.Element.contains (W.Element.asNode child_dom) pages then
    ignore (W.Element.removeChild (W.Element.asNode child_dom) pages);
  match
    W.Element.querySelector ("#" ^ Util.bottom_tab_trigger_id child) bar
  with
  | Some trigger ->
      ignore (W.Element.removeChild (W.Element.asNode trigger) bar)
  | None -> ()

let clear_submenu_trigger _renderer previous_nodes parent =
  match prev_node previous_nodes parent with
  | Some parent_node ->
      if Store.menu_item_row parent_node then begin
        W.Element.removeAttribute "data-submenu-trigger"
          (Lazy.force parent_node.platform_node);
        W.Element.removeAttribute "aria-haspopup" (Lazy.force parent_node.platform_node);
        W.Element.removeAttribute "aria-expanded" (Lazy.force parent_node.platform_node)
      end
  | None -> ()

let apply_remove_child renderer previous_nodes effects parent child =
  let surface = Nodes.dom_node_before renderer previous_nodes child in
  let modal = prev_modal previous_nodes child in
  let bottom_tab = prev_kind_is previous_nodes child BottomTab in
  let bottom_tabs = prev_kind_is previous_nodes parent BottomTabs in
  let child_node =
    if modal then Util.modal_layer_node surface else surface
  in
  let parent_node = portal_parent renderer previous_nodes parent child in
  (if bottom_tab && bottom_tabs then remove_bottom_tab renderer parent child
   else if modal then
     match prev_node previous_nodes child with
     | Some _ ->
           ignore
             (Lui_web_overlay.remove_modal_layer_after_exit
              renderer child parent_node child_node surface)
     | None -> ()
   else if prev_kind_is previous_nodes child DropdownMenu then
     Lui_web_menu.remove_dropdown_after_exit renderer child parent_node
       child_node
   else if prev_kind_is previous_nodes child Popover then
     Lui_web_menu.remove_popover_after_exit renderer child parent_node
       child_node
   else if prev_kind_is previous_nodes child Toast then
     Lui_web_overlay.remove_toast_after_exit renderer child_node
   else (
     (* parent_node is re-resolved from the previous snapshot and can be
        stale for portal-rendered children; remove from the actual DOM
        parent instead *)
     match W.Element.parentElement child_node with
     | Some actual_parent ->
         (* a child inside an already-detached subtree leaves the
            document with its ancestor — skipping that detach keeps
            outside element references (captured nodes) intact *)
         if element_is_connected actual_parent then
           ignore
             (W.Element.removeChild
                (W.Element.asNode child_node) actual_parent)
     | None -> ()));
  Lui_web_focus.refresh_button_context renderer child;
  refresh_structured_children renderer parent;
  (* removing a pane changes the split's minima — queue one epilogue pass *)
  queue_split effects parent;
  (match prev_node previous_nodes parent with
   | Some parent_node ->
       if Store.standard_kind_is parent_node BottomTabs then
         Hashtbl.replace effects.bottom_tabs parent ()
   | None -> ());
  (match prev_node previous_nodes child with
   | Some previous ->
       if Store.standard_kind_is previous DropdownMenu then begin
         Lui_web_menu.update_picker_expanded renderer parent false;
         clear_submenu_trigger renderer previous_nodes parent
       end;
       (* losing a ContextMenu child releases the host listener bundle when
          no other menu remains *)
       if Store.standard_kind_is previous ContextMenu then
         Lui_web_menu.sync_context_host_events renderer parent
           (Nodes.dom_node_before renderer previous_nodes parent)
   | None -> ());
  Hashtbl.replace effects.dropdowns parent ()

let move_bottom_tab renderer parent child index =
  let tabs_dom = Nodes.dom_node renderer parent in
  let pages = Util.bottom_tabs_pages_node tabs_dom in
  let bar = Util.bottom_tabs_bar_node tabs_dom in
  let child_node = Nodes.dom_node renderer child in
  if W.Element.contains (W.Element.asNode child_node) pages then
    ignore (W.Element.removeChild (W.Element.asNode child_node) pages);
  Util.insert_dom_child pages child_node index;
  match Lui_web_widgets.bottom_tab_trigger renderer child with
  | Some trigger ->
      if W.Element.contains (W.Element.asNode trigger) bar then
        ignore (W.Element.removeChild (W.Element.asNode trigger) bar);
      Util.insert_dom_child bar trigger index
  | None -> ()

let apply_move_child renderer previous_nodes children_of effects parent
    child index =
  let dropdown = prev_kind_is previous_nodes child DropdownMenu in
  let modal = prev_modal previous_nodes child in
  let tooltip = prev_anchored_tooltip previous_nodes child in
  let toast = prev_kind_is previous_nodes child Toast in
  let metadata = prev_kind_is previous_nodes child ContextMenu in
  let swipe_meta =
    prev_kind_is previous_nodes child SwipeActions
    || prev_kind_is previous_nodes child SwipeAction
  in
  let bottom_tab =
    match Store.node renderer.web_store child with
    | Some current -> Store.standard_kind_is current BottomTab
    | None -> false
  in
  let bottom_tabs =
    match Store.node renderer.web_store parent with
    | Some current -> Store.standard_kind_is current BottomTabs
    | None -> false
  in
  let parent_node = portal_parent renderer previous_nodes parent child in
  let surface_node = Nodes.dom_node_before renderer previous_nodes child in
  let child_node =
    if modal then Util.modal_layer_node surface_node else surface_node
  in
  let focused = focused_descendant renderer surface_node in
  if bottom_tab && bottom_tabs then move_bottom_tab renderer parent child index
  else begin
    (* the resolved parent can be stale for portal children; detach via the
       actual DOM parent *)
    (match W.Element.parentElement child_node with
     | Some actual_parent ->
         ignore
           (W.Element.removeChild
              (W.Element.asNode child_node) actual_parent)
     | None -> ());
    if swipe_meta then ()
    else if dropdown || modal || tooltip || toast || metadata then
      W.Element.appendChild (W.Element.asNode child_node) parent_node
    else
      Util.insert_dom_child parent_node child_node
        (visible_child_index renderer previous_nodes ~container:parent_node
           ~children:(children_of parent) index)
  end;
  queue_split effects parent;
  refresh_structured_children renderer parent;
  if bottom_tab && bottom_tabs then
    Hashtbl.replace effects.bottom_tabs parent ();
  Hashtbl.replace effects.dropdowns parent ();
  if dropdown then Lui_web_position.position_dropdown renderer child;
  if metadata then
    Lui_web_menu.sync_context_host_events renderer parent
      (Nodes.dom_node_before renderer previous_nodes parent);
  if tooltip && W.Element.hasAttribute "data-open" surface_node then
    Lui_web_position.position_tooltip renderer child;
  (match Store.node renderer.web_store child with
   | Some current ->
       Lui_web_layers.reconcile_owner renderer.web_layers
         renderer.web_document child current.retained_parent
   | None -> ());
  Lui_web_focus.restore_focus renderer focused

let apply_set_prop renderer effects node property value =
  match Store.node renderer.web_store node with
  | Some current -> (
      match Store.standard_kind current with
      | Some kind ->
          (match property with
           | As -> (
               (* a mid-life tag change replaces the element, which drops
                  listeners — clean up first, then re-attach onto the new
                  element. *)
               match value with
               | StringValue tag -> (
                   match Nodes.retag renderer node tag with
                   | Some next ->
                       cleanup_node renderer node;
                       Lui_web_events.attach_events renderer node kind next;
                       (* retagging drops the frame observer with the old
                          element — re-establish reporting on the new one *)
                       Lui_web_events.update_frame renderer node next;
                       if kind = Row || kind = Column || kind = Grid then
                         Lui_web_layout.sync renderer node kind next
                   | None -> ())
               | _ -> ())
           | _ ->
               Lui_web_props.apply_property renderer (queue_split effects)
                 node kind
                 (Lazy.force current.platform_node) property value);
          if property = PointerEnabled || property = PointerCapture
             || property = ContextMenuEnabled || property = Enabled then
            Lui_web_events.sync_pointer_events renderer node kind
              (Lazy.force current.platform_node);
          if property = PressEnabled || property = NavigateEnabled then
            Lui_web_events.sync_press_navigation_events renderer node kind
              (Lazy.force current.platform_node);
          refresh_parent_for_prop renderer effects node property;
          if property = FocusWithinEnabled then
            Lui_web_events.sync_focus_within renderer node (Lazy.force current.platform_node);
          if property = Enabled || property = Inert then
            Lui_web_events.refresh_focus_within_subtree renderer node
      | None -> invalid_arg "standard property targets extension node")
  | None -> ()

let apply_remove_prop renderer effects node property =
  (match Store.node renderer.web_store node with
   | Some current -> (
       match Store.standard_kind current with
       | Some kind ->
           (match property with
            | As -> (
                match Nodes.retag renderer node (Nodes.simple_node_tag kind) with
                | Some next ->
                    cleanup_node renderer node;
                    Lui_web_events.attach_events renderer node kind next;
                    Lui_web_events.update_frame renderer node next;
                    if kind = Row || kind = Column || kind = Grid then
                      Lui_web_layout.sync renderer node kind next
                | None -> ())
            | _ ->
                Lui_web_props.remove_property renderer (queue_split effects)
                  node kind
                  (Lazy.force current.platform_node) property);
           if property = PointerEnabled || property = PointerCapture
              || property = ContextMenuEnabled || property = Enabled then
             Lui_web_events.sync_pointer_events renderer node kind
               (Lazy.force current.platform_node);
           if property = PressEnabled || property = NavigateEnabled then
             Lui_web_events.sync_press_navigation_events renderer node kind
               (Lazy.force current.platform_node);
           refresh_parent_for_prop renderer effects node property;
           if property = FocusWithinEnabled then
             Lui_web_events.sync_focus_within renderer node (Lazy.force current.platform_node);
           if property = Enabled || property = Inert then
             Lui_web_events.refresh_focus_within_subtree renderer node
       | None -> invalid_arg "standard property targets extension node")
   | None -> ())

(* A node created and dropped inside the same batch never reaches the DOM:
   the store already reflects the batch's final state, so ops that mention it
   have no element to act on and are skipped. *)
let known_node renderer previous_nodes node =
  match Store.node renderer.web_store node with
  | Some _ -> true
  | None -> prev_node previous_nodes node <> None

(* The retained mirror contains every row. Only rows in a virtual window
   have platform resources; patches to other rows remain in the mirror until
   the row enters a window. *)
(* [cache] is batch-local: the store is committed before the DOM ops run
   and virtual mount sets only change in the epilogue's refresh pass, so a
   node's answer is stable for the whole batch — without it every op
   re-walks the same ancestor chain. *)
let rec visible_in_virtual renderer previous_nodes cache node =
  match Node_table.find_opt cache node with
  | Some result -> result
  | None ->
    let current = match Store.node renderer.web_store node with
      | Some _ as current -> current | None -> previous_nodes node in
    let result =
      match current with
      | Some current -> (match current.retained_parent with
        | None -> true
        | Some parent ->
          let parent_node = match Store.node renderer.web_store parent with
            | Some _ as current -> current | None -> previous_nodes parent in
          (match parent_node with
           | Some current when Store.standard_kind_is current VirtualList ->
             (match Hashtbl.find_opt renderer.web_virtual_lists parent with
              | Some state -> state.virtual_row_live node
              | None -> false)
             && visible_in_virtual renderer previous_nodes cache parent
           | _ -> visible_in_virtual renderer previous_nodes cache parent))
      | None -> false
    in
    Node_table.replace cache node result;
    result

let reset_platform renderer node current =
  let platform_node = match current.semantic_kind with
    | StandardSemantic kind -> lazy (Nodes.platform_node renderer kind)
    | ExtensionSemantic (identifier, _) ->
      lazy (Ext.extension_platform_node renderer node identifier) in
  Node_table.replace renderer.web_store.retained_nodes node {current with platform_node}

let rec unmount_retained renderer node =
  match Store.node renderer.web_store node with
  | None -> ()
  | Some current ->
    if Lazy.is_val current.platform_node then begin
      cleanup_node renderer node;
      Ext.cleanup_extension_node renderer (Store.node renderer.web_store) node;
      Lui_web_layers.remove renderer.web_layers renderer.web_document node;
      let element = Lazy.force current.platform_node in
      (match W.Element.parentElement element with
       | Some parent -> ignore (W.Element.removeChild (W.Element.asNode element) parent)
       | None -> ());
      Lui_sequence.iter (unmount_retained renderer) current.retained_children;
      reset_platform renderer node current
    end

let rec materialize_in renderer effects node =
  match Store.node renderer.web_store node with
  | None -> invalid_arg "cannot materialize an unknown node"
  | Some current ->
    (match current.semantic_kind with
     | StandardSemantic kind ->
       apply_create renderer node kind;
       Property_map.iter (apply_set_prop renderer effects node) current.retained_properties
     | ExtensionSemantic _ ->
       W.Element.setAttribute "id" (Util.node_dom_id node) (Lazy.force current.platform_node);
       String_map.iter (Ext.apply_extension_property renderer node)
         current.retained_extension_properties);
    if Store.standard_kind_is current VirtualList then
      Lui_web_virtual.install renderer node ~materialize:(materialize renderer)
        ~unmount:(unmount_retained renderer)
    else begin
      let shadow = shadow_of_list [] in
      let children_of _ = shadow in
      Lui_sequence.iteri (fun index child ->
        ignore (materialize_in renderer effects child);
        shadow_insert shadow index child;
        apply_insert_child renderer (Store.node renderer.web_store) children_of
          effects node child index;
        shadow_refresh_weight renderer (Store.node renderer.web_store) shadow child) current.retained_children
    end;
    Nodes.dom_node renderer node

and materialize renderer node =
  let effects = new_effects () in
  let element = materialize_in renderer effects node in
  run_effects renderer effects;
  element

(* detach-subtree replaces the per-node remove/drop op pair for a whole
   removed subtree: one pass unmounts every member — layer registrations,
   extension resources, registered cleanups — and removes the elements
   mounted outside the detaching parent chain (portal members, modal
   layer shells, bottom-tab triggers). Members inside the subtree leave
   the document with their ancestor's detach; only elements whose actual
   parent is still connected get removed here. A departing popup root keeps
   its visual subtree until its existing exit transition completes. *)
let apply_detach_subtree renderer previous_nodes children_of effects node =
  let exit_boundary =
    match prev_node previous_nodes node with
    | Some previous
      when Store.standard_kind_is previous Toast
           || (Lui_web_layers.is_present renderer.web_layers node
           && (prev_modal previous_nodes node
               || Store.standard_kind_is previous DropdownMenu
               || Store.standard_kind_is previous Popover)) ->
        (match previous.retained_parent with
         | Some parent ->
             let boundary =
               if prev_modal previous_nodes node then
                 Util.modal_layer_node (Lazy.force previous.platform_node)
               else (Lazy.force previous.platform_node)
             in
             apply_remove_child renderer previous_nodes effects parent node;
             Some boundary
         | None -> None)
    | _ -> None
  in
  let toast_boundaries = ref [] in
  let rec retain_toasts node_id =
    (match prev_node previous_nodes node_id with
     | Some previous when Store.standard_kind_is previous Toast
                          && Lazy.is_val previous.platform_node ->
         let toast = Lazy.force previous.platform_node in
         (match W.Element.parentElement toast with
          | Some _ ->
              if not (W.Element.hasAttribute "data-ending-style" toast) then
                Lui_web_overlay.remove_toast_after_exit renderer toast;
              toast_boundaries := toast :: !toast_boundaries
          | None -> ())
     | _ -> ());
    Lui_indexed_sequence.iter retain_toasts (children_of node_id).items
  in
  retain_toasts node;
  let retained_for_exit element =
    List.exists (fun toast -> W.Element.contains (W.Element.asNode element) toast)
      !toast_boundaries || match exit_boundary with
    | Some boundary ->
        W.Element.contains (W.Element.asNode element) boundary
    | None -> false
  in
  let detach_element node_id =
    match prev_node previous_nodes node_id with
    | Some previous when Lazy.is_val previous.platform_node ->
        let surface = (Lazy.force previous.platform_node) in
        let target =
          if prev_modal previous_nodes node_id then
            Util.modal_layer_node surface
          else surface
        in
        (match W.Element.parentElement target with
         | Some actual_parent ->
             if element_is_connected actual_parent
                && not (retained_for_exit target) then
               ignore
                 (W.Element.removeChild
                    (W.Element.asNode target) actual_parent)
         | None -> ())
    | Some _ -> ()
    | None ->
        (* a member created inside this batch has no pre-batch record but
           a portal-mounted element can still sit outside the subtree *)
        (match
           W.Document.getElementById (Util.node_dom_id node_id)
             renderer.web_document
         with
         | Some element ->
             (match W.Element.parentElement element with
              | Some actual_parent ->
                  if element_is_connected actual_parent
                     && not (retained_for_exit element) then
                    ignore
                      (W.Element.removeChild
                         (W.Element.asNode element) actual_parent)
              | None -> ())
         | None -> ())
  in
  let detach_bottom_tab_trigger node_id =
    if prev_kind_is previous_nodes node_id BottomTab then
      match prev_node previous_nodes node_id with
      | Some previous ->
          (match previous.retained_parent with
           | Some parent when prev_kind_is previous_nodes parent BottomTabs ->
               (match prev_node previous_nodes parent with
                | Some tabs_node ->
                    let bar =
                      Util.bottom_tabs_bar_node (Lazy.force tabs_node.platform_node)
                    in
                    (match
                       W.Element.querySelector
                         ("#" ^ Util.bottom_tab_trigger_id node_id) bar
                     with
                     | Some trigger when not (retained_for_exit trigger) ->
                         ignore
                           (W.Element.removeChild
                              (W.Element.asNode trigger) bar)
                     | Some _ | None -> ())
                | None -> ())
           | _ -> ())
      | None -> ()
  in
  let rec visit node_id =
    (* Outside an exiting popup, the root leaves first so member parents
       read disconnected and skip their own detach. The exit callback owns
       the root layer registration until it removes the retained visuals. *)
    (if (node_id <> node || exit_boundary = None)
        && Lui_web_layers.layer_at renderer.web_layers node_id <> None then
       Lui_web_layers.remove renderer.web_layers renderer.web_document
         node_id);
    detach_element node_id;
    detach_bottom_tab_trigger node_id;
    Ext.cleanup_extension_node renderer previous_nodes node_id;
    (* Exiting popup visuals must keep their inline icons until the exit
       callback removes the boundary; the store cleanup only drops ownership. *)
    cleanup_node ~preserve_icons:(exit_boundary <> None || !toast_boundaries <> []) renderer node_id;
    Lui_indexed_sequence.iter visit (children_of node_id).items
  in
  visit node;
  (* Layer cleanup restores its inert snapshot. Retained exit visuals no longer
     own live nodes, so keep their whole boundary inactive until removal. *)
  Option.iter (W.Element.setAttribute "inert" "") exit_boundary;
  (* parent-side follow-ups mirror apply_remove_child *)
  match (exit_boundary, prev_node previous_nodes node) with
  | None, Some previous ->
      (match previous.retained_parent with
       | Some parent ->
           Lui_web_focus.refresh_button_context renderer parent;
           refresh_structured_children renderer parent;
           queue_split effects parent;
           (match prev_node previous_nodes parent with
            | Some parent_node ->
                if Store.standard_kind_is parent_node BottomTabs then
                  Hashtbl.replace effects.bottom_tabs parent ()
            | None -> ());
           (if Store.standard_kind_is previous DropdownMenu then begin
              Lui_web_menu.update_picker_expanded renderer parent false;
              clear_submenu_trigger renderer previous_nodes parent
            end);
           (if Store.standard_kind_is previous ContextMenu then
              Lui_web_menu.sync_context_host_events renderer parent
                (Nodes.dom_node_before renderer previous_nodes parent));
           Hashtbl.replace effects.dropdowns parent ()
       | None -> ())
  | _ -> ()

let apply_dom_op renderer previous_nodes children_of effects visible
    operation =
  let virtual_parent parent = match Store.node renderer.web_store parent with
    | Some current -> Store.standard_kind_is current VirtualList | None -> false in
  let apply = match operation with
    | CreateNode (node, _) | CreateExtension (node, _, _)
    | DropNode node | DetachSubtree node
    | SetProp (node, _, _) | RemoveProp (node, _)
    | SetExtensionProp (node, _, _) | RemoveExtensionProp (node, _) -> visible node
    | InsertChild (parent, child, _) | MoveChild (parent, child, _)
    | RemoveChild (parent, child) -> visible child && not (virtual_parent parent) in
  if apply then
  match operation with
  | CreateNode (node, kind) ->
      if Store.node renderer.web_store node <> None then
        apply_create renderer node kind
  | CreateExtension (node, _identifier, _fingerprint) -> (
      match Store.node renderer.web_store node with
      | Some current ->
          W.Element.setAttribute "id" (Util.node_dom_id node)
            (Lazy.force current.platform_node);
          attach_mounted_root renderer node
      | None -> ())
  | DropNode node ->
      if known_node renderer previous_nodes node then begin
        Ext.cleanup_extension_node renderer previous_nodes node;
        cleanup_node renderer node
      end
  | DetachSubtree node ->
      if known_node renderer previous_nodes node then
        apply_detach_subtree renderer previous_nodes children_of effects node
  | SetProp (node, property, value) ->
      let properties = match Node_table.find_opt renderer.web_store.retained_nodes node with
        | Some current -> current.retained_properties
        | None -> Property_map.empty in
      if List.memq property size_properties then
        List.iter (fun property ->
          Option.iter (apply_set_prop renderer effects node property)
            (Property_map.find_opt property properties)) size_properties
      else apply_set_prop renderer effects node property
        (match Property_map.find_opt property properties with
         | Some normalized -> normalized
         | None -> normalize_property_value property value)
  | RemoveProp (node, property) ->
      apply_remove_prop renderer effects node property;
      if List.memq property size_properties then
        Option.iter (fun current ->
          List.iter (fun property ->
            Option.iter (apply_set_prop renderer effects node property)
              (Property_map.find_opt property current.retained_properties)) size_properties)
          (Node_table.find_opt renderer.web_store.retained_nodes node)
  | SetExtensionProp (node, property, value) ->
      Ext.apply_extension_property renderer node property value
  | RemoveExtensionProp (node, property) ->
      Ext.remove_extension_property renderer node property
  | InsertChild (parent, child, index) ->
      if
        known_node renderer previous_nodes parent
        && known_node renderer previous_nodes child
      then
        apply_insert_child renderer previous_nodes children_of effects parent
          child index
  | RemoveChild (parent, child) ->
      if
        known_node renderer previous_nodes parent
        && known_node renderer previous_nodes child
      then apply_remove_child renderer previous_nodes effects parent child
  | MoveChild (parent, child, index) ->
      if
        known_node renderer previous_nodes parent
        && known_node renderer previous_nodes child
      then
        apply_move_child renderer previous_nodes children_of effects parent
          child index
(* DOM ops run after the whole store batch has landed, so
   `retained_children` already reflects every op in the batch; sibling ops
   earlier in the batch need the children list as of their own position,
   so structural ops replay onto a shadow seeded from the pre-batch
   snapshot *)
let apply_dom_batch renderer previous_nodes batch =
  let shadow = Node_table.create () in
  let children_of parent =
    match Node_table.find_opt shadow parent with
    | Some children -> children
    | None ->
        let children =
          match prev_node previous_nodes parent with
          | Some node -> shadow_of_list (Lui_sequence.to_list node.retained_children)
          | None -> shadow_of_list []
        in
        Node_table.replace shadow parent children;
        children
  in
  let mirror operation =
    match operation with
    | InsertChild (parent, child, index) ->
        shadow_insert (children_of parent) index child
    | RemoveChild (parent, child) -> shadow_remove (children_of parent) child
    | DetachSubtree node -> (
        match prev_node previous_nodes node with
        | Some previous -> (
            match previous.retained_parent with
            | Some parent -> shadow_remove (children_of parent) node
            | None -> ())
        | None -> ())
    | MoveChild (parent, child, index) ->
        let children = children_of parent in
        shadow_remove children child;
        shadow_insert children index child
    | _ -> ()
  in
  let effects = new_effects () in
  let visibility = Node_table.create () in
  let visible node =
    visible_in_virtual renderer previous_nodes visibility node
  in
  let moves_children =
    List.exists
      (fun operation ->
        match operation with
        | InsertChild _ | RemoveChild _ | MoveChild _ | DetachSubtree _ -> true
        | _ -> false)
      batch.ops
  in
  let flip_befores =
    if moves_children then flip_befores_of_store renderer else []
  in
  List.iter
    (fun operation ->
       mirror operation;
       try
         apply_dom_op renderer previous_nodes children_of effects visible
           operation;
         (match operation with
          | InsertChild (parent, child, _) | MoveChild (parent, child, _) ->
            shadow_refresh_weight renderer previous_nodes (children_of parent) child
          | _ -> ())
       with Invalid_argument msg ->
         invalid_arg
           (Printf.sprintf "op %s: %s" (Lui_wire.encode_op operation) msg))
    batch.ops;
  if flip_befores <> [] then playback_flip renderer flip_befores;
  (* Parent-scoped widget refreshes recorded during the ops loop run once
     per parent here instead of once per op. *)
  run_effects renderer effects;
  (* Refresh roving tabindex only on groups this batch could have changed,
     walking from each touched id to the nearest tree, toolbar, or
     horizontal group instead of scanning the whole store. *)
  let structural = Node_table.create () in
  let focus_touched = Node_table.create () in
  let layout_touched = Node_table.create () in
  let mark_ancestors table id =
    let rec walk id =
      if not (Node_table.mem table id) then begin
        Node_table.replace table id ();
        let current = match Store.node renderer.web_store id with
          | Some current -> Some current
          | None -> prev_node previous_nodes id in
        Option.iter (fun current -> Option.iter walk current.retained_parent) current
      end
    in walk id
  in
  let touched = Node_table.create () in
  let note id = Node_table.replace touched id () in
  List.iter
    (fun operation ->
       match operation with
       | CreateNode (id, _)
       | CreateExtension (id, _, _)
       | DropNode id
       | DetachSubtree id
       | SetProp (id, _, _)
       | RemoveProp (id, _)
       | SetExtensionProp (id, _, _)
       | RemoveExtensionProp (id, _) ->
         note id
       | InsertChild (parent, child, _)
       | RemoveChild (parent, child)
       | MoveChild (parent, child, _) ->
         note parent;
         note child)
    batch.ops;
  let refreshed = Node_table.create () in
  let refresh id kind =
    if not (Node_table.mem refreshed id) then begin
      Node_table.replace refreshed id ();
      if kind = Tree then Lui_web_focus.update_tree_roving renderer id
      else if kind = Toolbar then
        ignore (Lui_web_focus.refresh_toolbar_roving renderer id)
      else if Lui_web_focus.horizontal_focus_kind kind then
        ignore (Lui_web_focus.refresh_horizontal_group_roving renderer id kind)
    end
  in
  let visited = Node_table.create () in
  let rec climb id =
    if Node_table.mem visited id then ()
    else begin
      Node_table.replace visited id ();
      match Store.node renderer.web_store id with
      | Some current ->
          (match Store.standard_kind current with
           | Some kind when Node_table.mem focus_touched id -> refresh id kind
           | _ -> ());
          (match current.retained_parent with
           | Some parent -> climb parent
           | None -> ())
      | None -> (
          match prev_node previous_nodes id with
          | Some previous -> (
              match previous.retained_parent with
              | Some parent -> climb parent
              | None -> ())
          | None -> ())
    end
  in
  List.iter (function
    | InsertChild (parent, _, _) | RemoveChild (parent, _) | MoveChild (parent, _, _) ->
      mark_ancestors structural parent; mark_ancestors focus_touched parent
    | DropNode id | DetachSubtree id ->
      mark_ancestors structural id; mark_ancestors focus_touched id
    | SetProp (id, FlexLayout, _) | RemoveProp (id, FlexLayout) ->
      Node_table.replace layout_touched id ()
    | SetProp (id, (GrowValue | GridRowSpan | DisplayValue), _)
    | RemoveProp (id, (GrowValue | GridRowSpan | DisplayValue)) ->
      Option.iter (fun child -> Option.iter (fun parent ->
        Node_table.replace layout_touched parent ()) child.retained_parent)
        (Store.node renderer.web_store id)
    | SetProp (id, (Enabled | Selected | RoleValue | TreeLevel | Expanded | OrientationValue | TextValue), _)
    | RemoveProp (id, (Enabled | Selected | RoleValue | TreeLevel | Expanded | OrientationValue | TextValue)) ->
      mark_ancestors focus_touched id
    | _ -> ()) batch.ops;
  Node_table.iter (fun id () -> climb id) touched;
  if Hashtbl.length renderer.web_focus_within_observers > 0 then
    Node_table.iter (fun id () -> Lui_web_events.refresh_focus_within renderer id) focus_touched;
  Node_table.iter (fun id () ->
    match Store.node renderer.web_store id with
    | Some current when (Store.standard_kind_is current Row || Store.standard_kind_is current Column)
      && (Node_table.mem structural id || Node_table.mem layout_touched id)
      && (Property_map.mem FlexLayout current.retained_properties ||
          Option.fold ~none:false ~some:(fun old -> Property_map.mem FlexLayout old.retained_properties)
            (prev_node previous_nodes id))
      && visible_in_virtual renderer previous_nodes visibility id ->
      Lui_web_layout.sync_grow_weights renderer current
    | Some current when Store.standard_kind_is current Grid
      && (Node_table.mem structural id || Node_table.mem layout_touched id)
      && not (Property_map.mem GridTemplateColumns current.retained_properties)
      && visible_in_virtual renderer previous_nodes visibility id ->
      Lui_web_layout.sync renderer id Grid (Lazy.force current.platform_node)
    | Some current when Store.standard_kind_is current VirtualList
      && visible_in_virtual renderer previous_nodes visibility id ->
      Lui_web_virtual.install renderer id ~materialize:(materialize renderer)
        ~unmount:(unmount_retained renderer)
    | _ -> ()) visited;
  Node_table.iter (fun id () ->
    Option.iter (fun refresh -> refresh (Node_table.mem structural id)) (Hashtbl.find_opt renderer.web_lists id)) visited;
  Node_table.iter (fun id () ->
    Option.iter (fun state -> state.refresh_virtual ())
      (Hashtbl.find_opt renderer.web_virtual_lists id)) visited;
  List.iter (function
    | SetProp (id, HeightValue, _) | RemoveProp (id, HeightValue) ->
      (match Store.node renderer.web_store id with
       | Some current -> Option.iter (fun parent ->
           Option.iter (fun state -> state.resize_virtual_row id)
             (Hashtbl.find_opt renderer.web_virtual_lists parent)) current.retained_parent
       | None -> ())
    | _ -> ()) batch.ops

(* A platform exception may occur after some DOM writes have succeeded.
   Rebuild from the committed mirror so the next generation starts from the
   same tree on both sides. This exceptional path deliberately visits the
   whole store; normal batches retain their affected-node locality. *)
let recover_dom renderer =
  let resources = Node_table.copy renderer.web_store.retained_nodes in
  Node_table.iter (fun id previous ->
    match previous with
    | Some current when not (Node_table.mem resources id) -> Node_table.replace resources id current
    | _ -> ()) renderer.web_store.retained_prior;
  let cleanup_error = ref None in
  let attempt action = try action () with error ->
    if !cleanup_error = None then cleanup_error := Some error in
  Hashtbl.fold (fun id _ ids -> id :: ids) renderer.web_layers.layers []
  |> List.iter (fun id -> attempt (fun () ->
    Lui_web_layers.remove renderer.web_layers renderer.web_document id));
  Node_table.iter (fun id current ->
    if Lazy.is_val current.platform_node then begin
      attempt (fun () -> cleanup_node renderer id);
      attempt (fun () -> Ext.cleanup_extension_node renderer (Node_table.find_opt resources) id);
      let element = Lazy.force current.platform_node in
      attempt (fun () -> match W.Element.parentElement element with
        | Some parent -> ignore (W.Element.removeChild (W.Element.asNode element) parent)
        | None -> ())
    end) resources;
  Hashtbl.clear renderer.web_cleanups;
  Hashtbl.clear renderer.web_pointer_cleanups;
  Hashtbl.clear renderer.web_focus_within_observers;
  Hashtbl.clear renderer.web_frame_observers;
  Hashtbl.clear renderer.web_frame_last;
  Hashtbl.clear renderer.web_context_hosts;
  Hashtbl.clear renderer.web_menu_highlights;
  Hashtbl.clear renderer.web_virtual_lists;
  Hashtbl.clear renderer.web_lists;
  Node_table.iter (reset_platform renderer) renderer.web_store.retained_nodes;
  let roots = Node_table.fold (fun id current roots ->
    if current.retained_parent = None then id :: roots else roots)
    renderer.web_store.retained_nodes [] in
  List.iter (fun id ->
    let element = materialize renderer id in
    Option.iter (fun host -> W.Element.appendChild (W.Element.asNode element) host)
      (Hashtbl.find_opt renderer.web_mounted_roots id)) roots;
  Hashtbl.iter (fun _ state -> state.refresh_virtual ()) renderer.web_virtual_lists;
  Hashtbl.iter (fun _ refresh -> refresh false) renderer.web_lists;
  Option.iter raise !cleanup_error
