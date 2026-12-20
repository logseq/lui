(* Overlay and menu interaction state — see lui_overlay.mli for the
   contract. Tracks the topmost presented overlay, its focus ownership, the
   trigger-owned open menu and the focus an owning surface saved. Pure
   transitions: they read the store and return actions the driver
   performs. *)

open Lui_protocol

type state = {
  top : int;
      (* topmost overlay-kind node currently tracked (0 = none) *)
  open_menu : int;      (* trigger-owned menu panel currently open *)
  laid_out_menu : int;  (* open_menu as of the last layout pass *)
  return_focus : (int * int) list;
      (* owning surfaces and their return targets, innermost first *)
}

let initial =
  { top = 0; open_menu = 0; laid_out_menu = 0; return_focus = [] }

let top st = st.top
let open_menu st = st.open_menu
let saved_focus st =
  List.fold_left (fun saved (_, target) -> if target=0 then saved else target)
    0 st.return_focus

(* ---- store classification ---------------------------------------- *)

let overlay_class store id =
  match Lui_query.kind_name store id with
  | "dialog" | "sheet" -> `modal
  | "drawer" -> (
    (* [selected] marks the inline pane control, not a presented
       modal — those mount without the prop. *)
    match Lui_store.prop store id "selected" with
    | Some _ -> `none
    | None -> `modal)
  | "popover" ->
    let attrs = Lui_query.data_attrs store id in
    if List.assoc_opt "data-overlay-modal" attrs = Some "true"
       && List.assoc_opt "data-overlay-layer" attrs <> Some "true"
    then `modal else `light
  | "dropdown-menu" | "context-menu" -> `light
  | _ -> `none

(* Host-owned menu tracking: menu panels declared under a
   [menu-trigger] stay hidden until the trigger toggles them — the
   view does not re-render for menu state. *)
let menu_panel_kind store id =
  match Lui_query.kind_name store id with
  | "dropdown-menu" | "context-menu" -> true
  | _ -> false

let trigger_owned store id =
  menu_panel_kind store id
  && (match Lui_store.parent store id with
     | Some p -> Lui_query.kind_name store p = "menu-trigger"
     | None -> false)

let menu_panel store id =
  List.find_opt (trigger_owned store) (Lui_store.child_ids store id)

let menu_hidden store ~open_menu id =
  trigger_owned store id && id <> open_menu
  && (open_menu = 0 || not (Lui_query.is_desc store open_menu id))

let hidden store st id = menu_hidden store ~open_menu:st.open_menu id

(* Overlay-layer hosts (the [data-overlay-layer] marker) are
   permanent containers that lift popup children into the floating
   layer — e.g. an app's shared popover stack mount. They stay in
   the overlay list so Escape and modal bookkeeping still see the
   layer, but a press outside must not Dismiss them: with nothing
   presented they would swallow every outside press (and the Escape
   fallthrough) for their children. *)
let overlay_dismissible store id =
  Lui_query.event_supported store id (Dismiss id)
  && Lui_query.data_attr store id "data-overlay-layer" <> Some "true"

(* Scan eligible overlays in preorder and retain the last one in
   paint order; returns (id, modal, dismiss-admitted). *)
let top_scan ?(modal_only = false) ?(scope = 0) ?(fit_hidden = fun _ -> false) store ~open_menu =
  let top = ref None in
  Lui_store.iter_preorder store (fun id ->
    match overlay_class store id with
    | `none -> ()
    | `light when modal_only -> ()
    | `light when Lui_query.data_attr store id "data-overlay-layer" = Some "true" -> ()
    | _ when menu_hidden store ~open_menu id -> ()
    | _ when Lui_store.inert_in_chain store id
             || not (Lui_focus.chain_visible ~hidden:fit_hidden store id)
             || not (Lui_query.in_scope store ~scope id) -> ()
    | cls ->
        let key = Lui_paint.popup_stack_key store id in
        match !top with
        | Some (_, previous)
          when Lui_paint.compare_popup_stack_priority store key previous < 0 -> ()
        | _ ->
            top := Some ((id, cls = `modal, overlay_dismissible store id), key));
  Option.map fst !top

let inside store ov path =
  List.exists (fun i -> i = ov || Lui_query.is_desc store i ov) path

let inside_anchor store overlay path =
  match Lui_query.popover_anchor store overlay with
  | Some target when Lui_query.kind_name store target <> "root" -> inside store target path
  | _ -> false

(* Modal focus-trap scope for focusables/tab order. *)
let modal_scope ?fit_hidden store st =
  match top_scan ~modal_only:true ?fit_hidden store ~open_menu:st.open_menu with
  | Some (ov, true, _) -> Some ov
  | _ -> None

let in_modal_scope store modal id =
  match modal with
  | None -> true
  | Some scope -> Lui_query.in_scope store ~scope id

let active_overlay ?fit_hidden store st modal =
  match top_scan ?fit_hidden store ~open_menu:st.open_menu with
  | Some (id, _, _) as top ->
    (match modal with
     | Some scope when not (Lui_query.in_scope store ~scope id) ->
       top_scan ~scope ?fit_hidden store ~open_menu:st.open_menu
     | _ -> top)
  | None -> None

(* ---- transitions --------------------------------------------------- *)

let available_focus store id =
  Lui_store.mem store id && Lui_query.node_enabled store id
  && Lui_focus.chain_visible store id
  && not (Lui_store.inert_in_chain store id)

let ordinary_row_menu store menu =
  (match Lui_query.kind_name store menu with
   | "dropdown-menu" -> true
   | "popover" -> Lui_store.string_prop store menu "role" = Some "menu"
   | _ -> false)
  && Lui_gesture.menu_has_items store menu
  && Lui_query.picker_for_menu store menu = None

let initial_menu_focus store menu ~keyboard =
  let is_menu =
    match Lui_query.kind_name store menu with
    | "dropdown-menu" | "context-menu" -> true
    | "popover" -> Lui_store.string_prop store menu "role" = Some "menu"
    | _ -> false
  in
  if not is_menu then None
  else if Lui_gesture.menu_has_items store menu then
    if ordinary_row_menu store menu then
      let row =
        if keyboard then (Lui_gesture.menu_open store ~menu).hl else 0
      in
      Some (if row = 0 then menu else row)
    else None
  else
    let rec first id =
      if
        (not (available_focus store id))
        || (id <> menu && Lui_query.presented_overlay store id)
      then None
      else if id <> menu && Lui_query.focus_candidate store id then Some id
      else List.find_map first (Lui_store.child_ids store id)
    in
    first menu

(* Focus-owning surfaces save their return targets independently. A
   searchable light popover owns initial focus without trapping Tab or
   swallowing outside presses. Nested closure restores the nearest
   available target; closing the whole stack skips removed controls. *)
let sync ?fit_hidden store st ~focused ~kbd ~keyboard =
  let modal = modal_scope ?fit_hidden store st in
  let ov_id, ov_modal =
    match active_overlay ?fit_hidden store st modal with
    | Some (id, modal, _) -> (id, modal)
    | None -> (0, false)
  in
  (* Loading surfaces can acquire autofocus after their first store sync. *)
    let present id =
      Lui_store.mem store id
      && (not (Lui_store.inert_in_chain store id))
      && Lui_store.anchor_available store id
      && Lui_focus.chain_visible store id
      && not (hidden store st id)
    in
    let closed =
      List.filter (fun (id, _) -> not (present id)) st.return_focus
    in
    let can_return target =
      available_focus store target
      && not
           (List.exists
              (fun (id, _) -> target = id || Lui_query.is_desc store target id)
              closed)
    in
    let find_return_target in_scope =
      List.find_map
        (fun (_, target) ->
          if can_return target && in_scope target then Some target else None)
        closed
    in
    let return_target = find_return_target (in_modal_scope store modal) in
    let return_focus =
      List.filter (fun (id, _) -> present id) st.return_focus
    in
    let focus_unmoved =
      focused = 0
      || (not (available_focus store focused))
      || (st.top <> 0 && Lui_query.in_scope store ~scope:st.top focused)
    in
    let focused, restored =
      match return_target with
      | Some target when focus_unmoved -> (target, [ `Focus (target, false) ])
      | _ -> (focused, [])
    in
    (* When a modal replaces a menu in one update, defer restoring the
       menu's opener until the new modal closes. *)
    let return_focus =
      match modal, return_target with
      | Some id, None when focus_unmoved && not (List.mem_assoc id return_focus) ->
        (match find_return_target (fun _ -> true) with
         | Some target -> (id, target) :: return_focus
         | None -> return_focus)
      | _ -> return_focus
    in
    let focused, return_focus, modal_entry =
      match modal with
      | Some id when focused <> 0
                     && not (Lui_query.in_scope store ~scope:id focused) ->
        let return_focus =
          if List.mem_assoc id return_focus then return_focus
          else (id, focused) :: return_focus
        in
        (0, return_focus, [ `Clear_selection; `Focus (0, false) ])
      | _ -> (focused, return_focus, [])
    in
    let action_focus =
      if ov_modal then None else initial_menu_focus store ov_id ~keyboard
    in
    let autofocus =
      if ov_id = 0 || Lui_query.kind_name store ov_id <> "popover" then false
      else
        let found = ref false in
        Lui_store.iter_preorder ~root:ov_id
          ~descend:(fun _ -> not !found)
          store
          (fun id ->
            if
              Lui_store.bool_prop store id "autofocus"
              && available_focus store id
            then found := true);
        !found
    in
    let anchored = Lui_query.kind_name store ov_id = "popover"
      && Option.is_some (Lui_store.string_prop store ov_id "anchor-target") in
    let context_menu = Lui_query.kind_name store ov_id = "context-menu" in
    (* Model-owned context menus are often mounted without a trigger and
       may not take initial focus, but pointer activation can still move
       focus inside them. Treat them as focus-owning so closing the menu
       restores the editor/control that was focused before it opened. *)
    let focus_owned =
      ov_modal || Option.is_some action_focus || autofocus || anchored
      || context_menu
    in
    let outside =
      focused <> 0 && not (Lui_query.in_scope store ~scope:ov_id focused)
    in
    let return_focus =
      if
        focus_owned
        && not (List.exists (fun (id, _) -> id = ov_id) return_focus)
      then (ov_id, if outside then focused else 0) :: return_focus
      else return_focus
    in
    let focus_kbd = if ordinary_row_menu store ov_id then keyboard else kbd in
    let initial =
      if ov_id = st.top then []
      else if ov_modal then
        (if modal_entry = [] then [ `Clear_selection ] else [])
      else
        match action_focus with
        | Some id when outside || focused = 0 -> [ `Focus (id, focus_kbd) ]
        | _ -> []
    in
    ({ st with top = ov_id; return_focus }, restored @ modal_entry @ initial)

let rec parent_menu store id =
  match Lui_store.parent store id with
  | None -> None
  | Some parent when
      menu_panel_kind store parent
      || (Lui_query.kind_name store parent = "popover"
          && Lui_store.string_prop store parent "role" = Some "menu") ->
      Some parent
  | Some parent when overlay_class store parent = `none -> parent_menu store parent
  | Some _ -> None

let open_owned_menu store st trigger =
  match menu_panel store trigger with
  | Some panel -> Some { st with open_menu = panel }
  | None -> None

let close_submenu store st =
  match parent_menu store st.open_menu with
  | None -> None
  | Some parent ->
      let open_menu = if trigger_owned store parent then parent else 0 in
      Some { st with open_menu }

(* Pressing within an ancestor menu closes only its descendant menus.
   The owning trigger counts as inside so a second press toggles it. *)
let close_on_outside_press store st path =
  let rec nearest_open id =
    if id = 0 then 0
    else if inside store id path
         || List.exists (fun node -> Lui_store.parent store id = Some node) path
    then id
    else
      match parent_menu store id with
      | Some parent when trigger_owned store parent -> nearest_open parent
      | _ -> 0
  in
  let open_menu = nearest_open st.open_menu in
  if open_menu = st.open_menu then (st, [])
  else ({ st with open_menu }, [ `Repaint ])

(* Overlay press semantics: a press outside the top overlay
   light-dismisses it when its kind admits Dismiss; a modal surface
   swallows the press entirely (focus trap). *)
let press ?fit_hidden store st path =
  let modal = modal_scope ?fit_hidden store st in
  let outside_modal =
    match modal with
    | None -> false
    | Some scope ->
      match path with
      | id :: _ -> not (Lui_query.in_scope store ~scope id)
      | [] -> true
  in
  let dismiss =
    match active_overlay ?fit_hidden store st modal with
    | Some (oid, false, true)
      when not (inside store oid path || inside_anchor store oid path) ->
      [ `Dispatch (Dismiss oid) ]
    | _ -> []
  in
  (st, if outside_modal then `Swallow dismiss else `Proceed dismiss)

(* A click landing anywhere on a menu trigger toggles its owned panel
   (the trigger itself may not be pressable); activating a node inside
   the open panel closes it after the press. *)
let click_menu store st ~path ~pressed =
  let rec trigger_before_panel = function
    | [] -> None
    | id :: _ when menu_panel_kind store id -> None
    | id :: _ when Lui_query.kind_name store id = "menu-trigger" -> Some id
    | _ :: rest -> trigger_before_panel rest
  in
  match trigger_before_panel path with
  | Some trigger ->
      (match open_owned_menu store st trigger with
       | Some opened when opened.open_menu = st.open_menu ->
           (Option.value (close_submenu store st) ~default:{ st with open_menu = 0 },
            [ `Repaint ])
       | Some opened -> (opened, [ `Repaint ])
       | None -> (st, []))
  | None when st.open_menu <> 0 && Lui_query.is_desc store pressed st.open_menu ->
      ({ st with open_menu = 0 }, [ `Repaint ])
  | None -> (st, [])

(* Escape peels one layer at a time: the open menu, then a
   dismissible overlay; a non-dismissible top overlay eats the key.
   [`Pass] leaves focus-clear/quit to the driver. *)
type esc =
  [ `Closed_menu
  | `Dismissed of int
  | `Blocked
  | `Pass ]

let escape ?fit_hidden store st =
  let modal = modal_scope ?fit_hidden store st in
  if st.open_menu <> 0 && in_modal_scope store modal st.open_menu then
    (Option.value (close_submenu store st) ~default:{ st with open_menu = 0 },
     `Closed_menu)
  else
    match active_overlay ?fit_hidden store st modal with
    | Some (oid, _, true) -> (st, `Dismissed oid)
    | Some _ -> (st, `Blocked)
    | None -> (st, `Pass)

(* Repaint pacing: the open menu changing under a fixed layout needs a
   layout invalidation before the next frame. *)
let menu_moved st = st.laid_out_menu <> st.open_menu
let menu_laid_out st = { st with laid_out_menu = st.open_menu }
