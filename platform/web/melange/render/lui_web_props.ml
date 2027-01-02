(* Property application for the LUI web (DOM) backend: apply_property! and
   remove_property! plus the DOM refresh helpers they share. Ported from
   web.cljc — see PORTING.md. *)

open Lui_protocol
open Lui_web_types

module W = Webapi.Dom
module Store = Lui_web_store
module Util = Lui_web_util
module Widgets = Lui_web_widgets
module Focus = Lui_web_focus
module Nodes = Lui_web_nodes

let set_style dom_node name value =
  let scope = W.HtmlElement.style (W.Element.unsafeAsHtmlElement dom_node) in
  Util.set_style scope name value

let set_theme_mode dom_node mode =
  if W.Element.getAttribute "data-kb-theme" dom_node <> mode then
    match mode with
    | Some value -> W.Element.setAttribute "data-kb-theme" value dom_node
    | None -> W.Element.removeAttribute "data-kb-theme" dom_node

(* Typed edges have the same specificity on every host: side, axis, all.
   CSS shorthand assignment order must not change that contract. *)
let refresh_spacing renderer node dom_node ~margin =
  let properties = match Store.node renderer.web_store node with
    | Some current -> current.retained_properties
    | None -> Property_map.empty in
  let edge property inherited =
    match Property_map.find_opt property properties with
    | Some (IntValue number) -> string_of_int number ^ "px"
    | _ -> inherited
  in
  if margin then begin
    let all = edge MarginValue "" in
    let x = edge MarginHorizontal all and y = edge MarginVertical all in
    set_style dom_node "margin-top" (edge MarginTop y);
    set_style dom_node "margin-right" (edge MarginRight x);
    set_style dom_node "margin-bottom" (edge MarginBottom y);
    set_style dom_node "margin-left" (edge MarginLeft x)
  end else begin
    let all = edge PaddingValue "" in
    let x = edge PaddingHorizontal all and y = edge PaddingVertical all in
    set_style dom_node "padding-top" (edge PaddingTop y);
    set_style dom_node "padding-right" (edge PaddingRight x);
    set_style dom_node "padding-bottom" (edge PaddingBottom y);
    set_style dom_node "padding-left" (edge PaddingLeft x);
    set_style dom_node "--lui-content-padding" all
  end

let transition_surface kind dom_node =
  match kind with
  | DropdownMenu | Popover -> Util.child_element dom_node 0
  | _ -> dom_node

let popup_kind = function DropdownMenu | Popover -> true | _ -> false

(* A positioner owns placement and lifecycle; its child is the retained
   component's painted, measured and scrollable box. *)
let property_surface kind dom_node property =
  if kind = SwitchControl then
    (match property with
     | PaddingValue | PaddingHorizontal | PaddingVertical | PaddingTop
     | PaddingRight | PaddingBottom | PaddingLeft | BackgroundValue
     | BorderColorValue | BorderWidth | CornerRadius -> Util.child_element dom_node 0
     | _ -> dom_node)
  else if not (popup_kind kind) then dom_node
  else
    match property with
    | Gap | MainAlignment | CrossAlignment | GridColumns | PaddingValue
    | PaddingHorizontal | PaddingVertical | PaddingTop | PaddingRight
    | PaddingBottom | PaddingLeft | BackgroundValue | ForegroundValue
    | BorderColorValue | BorderWidth | CornerRadius | WidthValue | HeightValue
    | MinWidth | MaxWidth | MinHeight | MaxHeight | AvailableHeight
    | WidthViewport | HeightViewport | MinWidthViewport | MaxWidthViewport
    | MinHeightViewport | MaxHeightViewport | FontFamily | FontStyle | FontSize
    | FontWeight | LineHeight | LetterSpacing | TextDecoration | WhiteSpace
    | TextOverflow | LineClamp | Overflow | Opacity | Cursor | UserSelect | Shadow
    | HoverBackground | HoverForeground | HoverBorder | HoverOpacity
    | HoverShadow | PressedBackground | PressedOpacity | PressedShadow
    | FocusShadow | FocusWithinBackground | FocusWithinBorder | SelectedBackground | SelectedShadow | SelectedHoverShadow
    | DisabledOpacity | DataAttrs ->
        Util.child_element dom_node 0
    | _ -> dom_node

let set_dimension kind dom_node name value =
  set_style dom_node name value;
  if kind = SwitchControl then set_style (Util.child_element dom_node 0) name value

let popup_limit axis value =
  "min(" ^ value ^ ", var(--lui-popup-available-" ^ axis ^ ", " ^ value ^ "))"

let refresh_popup_height renderer node kind surface =
  let property = Store.property renderer.web_store node in
  let declared =
    List.filter_map Fun.id
      [
        (match property MaxHeight with
        | Some (IntValue height) -> Some (string_of_int height ^ "px")
        | _ -> None);
        (match property MaxHeightViewport with
        | Some (FloatValue height) ->
            Some (Js.Float.toString (height *. 100.) ^ "dvh")
        | _ -> None);
      ]
  in
  let requested =
    match property AvailableHeight with
    | Some (FloatValue height) -> [ Js.Float.toString height ^ "px" ]
    | _ -> []
  in
  if declared = [] && requested = [] then set_style surface "max-height" ""
  else
    let declared =
      if
        declared = []
        && (kind = DropdownMenu
           || property RoleValue = Some (StringValue "menu"))
      then [ "18rem" ]
      else declared
    in
    set_style surface "max-height"
      ("min("
      ^ String.concat ", "
          (declared @ requested
          @ [ "var(--lui-popup-available-height, 100dvh)" ])
      ^ ")")

(* webapi declares mediaQueryList but exposes no `matches` accessor; the LG
   source read it through a dict lookup on the same value. *)
external media_query_matches : W.Window.mediaQueryList -> bool = "matches"
  [@@mel.get]

let prefers_reduced_motion document =
  let html_document = W.Document.unsafeAsHtmlDocument document in
  match W.HtmlDocument.defaultView html_document with
  | Some window ->
      media_query_matches
        (W.Window.matchMedia "(prefers-reduced-motion: reduce)" window)
  | None -> false

let transition_event_from target event =
  W.Element.isSameNode
    (W.Element.asNode
       (W.EventTarget.unsafeAsElement (W.Event.target event)))
    target

let after_transition document target fallback_duration finish_on_cancel
    complete =
  if prefers_reduced_motion document then complete ()
  else begin
    let finished = ref false in
    let timer = ref None in
    let finish_ref = ref (fun () -> ()) in
    let transition_handler event =
      if transition_event_from target event then !finish_ref ()
    in
    let finish () =
      if not !finished then begin
        finished := true;
        (match !timer with
         | Some timer_id -> Js.Global.clearTimeout timer_id
         | None -> ());
        W.Element.removeEventListener "transitionend" transition_handler
          target;
        if finish_on_cancel then
          W.Element.removeEventListener "transitioncancel" transition_handler
            target;
        complete ()
      end
    in
    finish_ref := finish;
    W.Element.addEventListener "transitionend" transition_handler target;
    if finish_on_cancel then
      W.Element.addEventListener "transitioncancel" transition_handler target;
    timer := Some (Js.Global.setTimeout ~f:finish fallback_duration)
  end

let finish_accordion_close panel =
  if W.Element.hasAttribute "data-ending-style" panel then begin
    W.Element.removeAttribute "data-ending-style" panel;
    W.Element.setAttribute "hidden" "" panel
  end

let accordion_transition panel =
  let attribute = "data-lui-accordion-transition" in
  let previous =
    Option.bind (W.Element.getAttribute attribute panel) int_of_string_opt
    |> Option.value ~default:0
  in
  let token = string_of_int (previous + 1) in
  W.Element.setAttribute attribute token panel;
  fun () -> W.Element.getAttribute attribute panel = Some token

let accordion_height panel =
  if W.Element.hasAttribute "hidden" panel then "0px"
  else
    Js.Float.toString
      (W.DomRect.height (W.Element.getBoundingClientRect panel)) ^ "px"

let open_accordion renderer dom_node panel =
  let current = accordion_transition panel in
  let height = accordion_height panel in
  W.Element.removeAttribute "data-closed" dom_node;
  W.Element.setAttribute "data-open" "" dom_node;
  W.Element.removeAttribute "hidden" panel;
  W.Element.removeAttribute "data-closed" panel;
  W.Element.removeAttribute "data-ending-style" panel;
  W.Element.setAttribute "data-open" "" panel;
  set_style panel "--lui-accordion-panel-height" height;
  if height = "0px" then W.Element.setAttribute "data-starting-style" "" panel
  else W.Element.removeAttribute "data-starting-style" panel;
  ignore (W.HtmlElement.offsetHeight (W.Element.unsafeAsHtmlElement panel));
  if prefers_reduced_motion renderer.web_document then begin
    W.Element.removeAttribute "data-starting-style" panel;
    set_style panel "--lui-accordion-panel-height" "auto"
  end
  else begin
    let measure () =
      set_style panel "--lui-accordion-panel-height"
        (string_of_int (W.Element.scrollHeight (Util.child_element panel 0)) ^ "px")
    in
    measure ();
    Webapi.requestAnimationFrame (fun _time ->
        if current () then begin
          measure ();
          W.Element.removeAttribute "data-starting-style" panel;
          after_transition renderer.web_document panel 190 false
            (fun () ->
               if current () then
                 set_style panel "--lui-accordion-panel-height" "auto")
        end)
  end

let close_accordion renderer dom_node panel =
  let current = accordion_transition panel in
  let height = accordion_height panel in
  W.Element.removeAttribute "data-open" dom_node;
  W.Element.setAttribute "data-closed" "" dom_node;
  if not (W.Element.hasAttribute "hidden" panel) then begin
    W.Element.removeAttribute "data-starting-style" panel;
    W.Element.removeAttribute "data-ending-style" panel;
    set_style panel "--lui-accordion-panel-height" height;
    ignore
      (W.HtmlElement.offsetHeight (W.Element.unsafeAsHtmlElement panel));
    W.Element.removeAttribute "data-open" panel;
    W.Element.setAttribute "data-closed" "" panel;
    if prefers_reduced_motion renderer.web_document then begin
      W.Element.setAttribute "data-ending-style" "" panel;
      finish_accordion_close panel
    end
    else begin
      after_transition renderer.web_document panel 190 false
        (fun () -> if current () then finish_accordion_close panel);
      W.Element.setAttribute "data-ending-style" "" panel
    end
  end

let set_accordion_open renderer _node dom_node opened =
  let trigger = Util.accordion_trigger_node dom_node in
  let panel = Util.accordion_panel_node dom_node in
  W.Element.setAttribute "aria-expanded"
    (if opened then "true" else "false") trigger;
  if opened then open_accordion renderer dom_node panel
  else close_accordion renderer dom_node panel

let set_accordion_open_bang = set_accordion_open

let main_alignment_value alignment =
  match alignment with
  | "start" -> "flex-start"
  | "center" -> "center"
  | "end" -> "flex-end"
  | "space_between" -> "space-between"
  | _ -> invalid_arg "invalid main alignment"

let cross_alignment_value alignment =
  match alignment with
  | "stretch" -> "stretch"
  | "start" -> "flex-start"
  | "center" -> "center"
  | "end" -> "flex-end"
  | _ -> invalid_arg "invalid cross alignment"

let select_display_text renderer node =
  match Store.property renderer.web_store node TextValue with
  | Some (StringValue text) ->
      if text <> "" then text
      else
        (match Store.property renderer.web_store node PlaceholderValue with
         | Some (StringValue placeholder) -> placeholder
         | _ -> "")
  | _ ->
      (match Store.property renderer.web_store node PlaceholderValue with
       | Some (StringValue placeholder) -> placeholder
       | _ -> "")

(* An empty Select value shows its placeholder in the same slot. Mark that
   state so the placeholder reads as a hint rather than a committed value. *)
let sync_select_value renderer node dom_node =
  let showing_placeholder =
    match Store.property renderer.web_store node TextValue with
    | Some (StringValue text) when text <> "" -> false
    | _ -> (
        match Store.property renderer.web_store node PlaceholderValue with
        | Some (StringValue placeholder) -> placeholder <> ""
        | _ -> false)
  in
  W.Element.setTextContent
    (Util.child_element dom_node 0)
    (select_display_text renderer node);
  Util.set_state_attribute dom_node "data-placeholder" showing_placeholder

let apply_menu_shortcut kind dom_node value =
  if kind = MenuItem || kind = MenuTrigger then
    Util.set_optional_text (Util.menu_item_shortcut_node dom_node) value

let refresh_node_class renderer node kind dom_node =
  let style_class =
    match Store.property renderer.web_store node StyleClass with
    | Some (StringValue value) -> value
    | _ -> ""
  in
  let tree_class =
    if Store.treeitem renderer node then "lui-tree-item" else ""
  in
  W.Element.setClassName
    (if kind = DropdownMenu || kind = Popover then
       Util.child_element dom_node 0
     else dom_node)
    (String.trim
       (Nodes.base_class_name kind ^ " " ^ tree_class ^ " " ^ style_class))

let refresh_node_class_bang = refresh_node_class

let set_text_control_value dom_node text =
  let control = Util.text_control_node dom_node in
  if not (W.Element.hasAttribute "data-lui-composing" dom_node)
     && text <> W.HtmlInputElement.value control then (
    W.HtmlInputElement.setValue control text;
    (* keep textarea textContent matching its value so innerText and text
       selectors observe the buffer *)
    if W.Element.tagName dom_node = "TEXTAREA" then
      W.Element.setTextContent dom_node text)

let set_visible_text kind dom_node text =
  if Store.button_like kind || kind = MenuItem || kind = MenuTrigger then
    Util.set_optional_text (Util.button_label_node dom_node) text
  else
    let target =
      if Store.direct_toggle kind then Util.toggle_label_node dom_node
      else dom_node
    in
    if text <> W.Element.textContent target then
      W.Element.setTextContent target text

let apply_text_value renderer node kind dom_node text =
  match kind with
  | Alert -> W.Element.setTextContent (Util.child_element dom_node 0) text
  | Bubble -> W.Element.setTextContent (Util.child_element dom_node 1) text
  | Accordion ->
      W.Element.setTextContent (Util.accordion_label_node dom_node) text
  | Step ->
      W.Element.setTextContent (Util.child_element dom_node 1) text;
      Widgets.update_stepper_parent renderer node
  | Dialog | Sheet ->
      W.Element.setTextContent
        (Util.child_element (Util.child_element dom_node 0) 0) text
  | NumberStepper ->
      W.Element.setTextContent (Util.toggle_label_node dom_node) text
  | Avatar ->
      W.Element.setTextContent (Util.child_element dom_node 1) text;
      Widgets.update_avatar renderer node dom_node
  | Select -> sync_select_value renderer node dom_node
  | Link ->
      W.Element.setTextContent (Util.child_element dom_node 1) text
  | TextField | SecureField | Input | SearchField | Textarea | Combobox ->
      set_text_control_value dom_node text
  | _ -> set_visible_text kind dom_node text

let apply_text_value_bang = apply_text_value

let apply_enabled renderer node kind dom_node enabled =
  if kind = BottomTab then begin
    (match Widgets.bottom_tab_trigger renderer node with
     | Some trigger ->
         if enabled then begin
           W.Element.removeAttribute "disabled" trigger;
           W.Element.setAttribute "aria-disabled" "false" trigger
         end
         else begin
           W.Element.setAttribute "disabled" "disabled" trigger;
           W.Element.setAttribute "aria-disabled" "true" trigger
         end
     | None -> ());
    (* the parent's selected/tabindex refresh is queued by
       refresh_parent_for_prop for this same property *)
    ()
  end
  else begin
    let control_node =
      if Store.direct_toggle kind || kind = NumberStepper then
        Util.child_element dom_node 0
      else if kind = Combobox then Util.child_element dom_node 0
      else dom_node
    in
    if enabled then W.Element.removeAttribute "disabled" control_node
    else W.Element.setAttribute "disabled" "disabled" control_node;
    if kind = Combobox then begin
      let trigger = Util.child_element dom_node 1 in
      if enabled then W.Element.removeAttribute "disabled" trigger
      else W.Element.setAttribute "disabled" "disabled" trigger;
      Util.set_state_attribute dom_node "data-disabled" (not enabled)
    end;
    if Store.direct_toggle kind then
      Util.set_state_attribute dom_node "data-disabled" (not enabled);
    if Store.treeitem renderer node then
      W.Element.setAttribute "aria-disabled"
        (if enabled then "false" else "true") dom_node;
    if Store.node_has_ancestor_kind renderer.web_store node Toolbar then
      ignore
        (Focus.apply_toolbar_disabled_semantics renderer node)
  end

let apply_grid_columns dom_node columns =
  if columns = 0 then begin
    set_style dom_node "grid-auto-flow" "column";
    set_style dom_node "grid-auto-columns" "minmax(0, 1fr)";
    set_style dom_node "grid-template-columns" "none"
  end
  else begin
    set_style dom_node "grid-auto-flow" "row";
    set_style dom_node "grid-auto-columns" "auto";
    set_style dom_node "grid-template-columns"
      ("repeat(" ^ string_of_int columns ^ ", minmax(0, 1fr))")
  end

let apply_gap _renderer queue_split node kind dom_node gap =
  if kind = Split then queue_split node
  else set_style dom_node "gap" (string_of_int gap ^ "px");
  if kind = TableRow then
    set_style dom_node "--lui-table-gap" (string_of_int gap ^ "px")

let apply_placeholder renderer node kind dom_node placeholder =
  if kind = Select then sync_select_value renderer node dom_node
  else
    W.HtmlInputElement.setPlaceholder (Util.text_control_node dom_node)
      placeholder

let accessibility_target kind dom_node =
  if kind = BottomTabs then Util.bottom_tabs_bar_node dom_node
  else if Store.direct_toggle kind || kind = NumberStepper then Util.child_element dom_node 0
  else dom_node

let apply_accessibility_label kind dom_node label =
  if kind = Split then
    W.Element.setAttribute "aria-label" (label ^ " divider")
      (Util.child_element dom_node 1)
  else
    W.Element.setAttribute "aria-label" label (accessibility_target kind dom_node)

let apply_accessibility_hint kind dom_node hint =
  W.Element.setAttribute "aria-description" hint (accessibility_target kind dom_node)

let apply_accessibility_value kind dom_node value =
  W.Element.setAttribute "aria-description" value (accessibility_target kind dom_node)

external set_input_indeterminate : W.HtmlInputElement.t_htmlInputElement -> bool -> unit = "indeterminate" [@@mel.set]

let apply_checked kind dom_node checked =
  if kind = Toggle then begin
    Util.set_state_attribute dom_node "data-checked" checked;
    W.Element.setAttribute "aria-pressed"
      (if checked then "true" else "false") dom_node
  end
  else begin
    W.HtmlInputElement.setChecked (Util.text_control_node dom_node) checked;
    Util.set_state_attribute dom_node "data-checked" checked;
    W.Element.setAttribute "aria-checked"
      (if checked then "true" else "false") (Util.child_element dom_node 0)
  end

let text_control_element dom_node =
  match W.Element.ofNode (W.HtmlInputElement.asNode (Util.text_control_node dom_node)) with
  | Some element -> element
  | None -> invalid_arg "DOM node is not an element"

let apply_progress_value renderer node kind dom_node value =
  if kind = Split then Lui_web_split.reconcile_split renderer node dom_node value
  else if kind = Progress then Widgets.update_progress renderer node dom_node
  else
    W.HtmlInputElement.setValue (Util.text_control_node dom_node)
      (Js.Float.toString value)

let reapply_progress_value renderer node kind dom_node =
  match Store.property renderer.web_store node ProgressValue with
  | Some (FloatValue value) -> apply_progress_value renderer node kind dom_node value
  | _ -> ()

let reset_range_attribute kind dom_node name default =
  let control = text_control_element dom_node in
  if kind = Slider then W.Element.setAttribute name default control
  else W.Element.removeAttribute name control

let inline_icon_node renderer node kind dom_node =
  if kind = BottomTab then
    Option.map (fun trigger -> Util.child_element trigger 0)
      (Widgets.bottom_tab_trigger renderer node)
  else
    Some (if kind = ListItem then dom_node else Util.button_icon_node dom_node)

let apply_inline_icon_name renderer node kind dom_node name =
  if kind = TimelineItem then
    Widgets.update_timeline_indicator renderer node dom_node
  else
    Option.iter (fun icon ->
        W.Element.setAttribute "data-name" name icon;
        Widgets.update_icon_name renderer node icon name)
      (inline_icon_node renderer node kind dom_node)

let apply_selected renderer node kind dom_node selected =
  (* BottomTab selection lands on the trigger via the parent's refresh,
     queued by refresh_parent_for_prop — nothing to write on the panel *)
  if kind = BottomTab then ()
  else if kind = Accordion then
    set_accordion_open renderer node dom_node selected
  else if
    kind = TableRow || kind = TimelineItem || Store.treeitem renderer node
  then begin
    Util.set_state_attribute dom_node "data-selected" selected;
    W.Element.setAttribute "aria-selected"
      (if selected then "true" else "false") dom_node
  end
  else begin
    Util.set_state_attribute dom_node "data-selected" selected;
    W.Element.setAttribute
      (if kind = MenuItem || Focus.direct_tab_trigger renderer node then
         "aria-selected"
       else "aria-pressed")
      (if selected then "true" else "false") dom_node
  end

(* The `data-attrs` prop: name/value pairs decoded by
   [Lui_protocol.data_attrs_decode]. The `__luiDataAttrs` expando lists the
   managed names (joined by \x1f, which validation keeps out of names) so
   updates can drop attributes that disappeared. Host re-validates names —
   a bad name is skipped, never raises. *)
external data_attrs_managed_get :
  W.Element.t -> string Js.Undefined.t = "__luiDataAttrs"
[@@mel.get]

external data_attrs_managed_set : W.Element.t -> string -> unit =
  "__luiDataAttrs"
[@@mel.set]

external element_style : W.Element.t -> Dom.cssStyleDeclaration = "style"
[@@mel.get]

external style_get : Dom.cssStyleDeclaration -> string -> string
  = "getPropertyValue"
[@@mel.send]

external style_set : Dom.cssStyleDeclaration -> string -> string -> string -> unit
  = "setProperty"
[@@mel.send]

external style_remove : Dom.cssStyleDeclaration -> string -> string
  = "removeProperty"
[@@mel.send]

(* User `style` declarations layered on top of LUI-owned inline style.
   Stored as name \x1e baseline records joined by \x1f. A baseline of ""
   means the property was unset before the user override. *)
external user_style_get : W.Element.t -> string Js.undefined = "__luiUserStyle"
[@@mel.get]

external user_style_set : W.Element.t -> string -> unit = "__luiUserStyle"
[@@mel.set]

let parse_user_style text =
  let trim value =
    let start = ref 0 in
    let stop = ref (String.length value) in
    while !start < !stop && value.[!start] = ' ' do incr start done;
    while !stop > !start && value.[!stop - 1] = ' ' do decr stop done;
    String.sub value !start (!stop - !start)
  in
  List.filter_map
    (fun declaration ->
       let declaration = trim declaration in
       match String.index_opt declaration ':' with
       | None -> None
       | Some colon ->
         let name =
           trim (String.sub declaration 0 colon) |> String.lowercase_ascii
         in
         let value =
           trim
             (String.sub declaration (colon + 1)
                (String.length declaration - colon - 1))
         in
         if name = "" then None else Some (name, value))
    (String.split_on_char ';' text)

let decode_user_style encoded =
  if encoded = "" then []
  else
    List.filter_map
      (fun entry ->
         match String.index_opt entry '\x1e' with
         | None -> None
         | Some split ->
           Some
             ( String.sub entry 0 split,
               String.sub entry (split + 1) (String.length entry - split - 1) ))
      (String.split_on_char '\x1f' encoded)

let encode_user_style entries =
  String.concat "\x1f"
    (List.map (fun (name, baseline) -> name ^ "\x1e" ^ baseline) entries)

let remove_empty_style_attribute dom_node =
  if W.Element.getAttribute "style" dom_node = Some "" then
    W.Element.removeAttribute "style" dom_node

let clear_user_style dom_node =
  let style = element_style dom_node in
  (match Js.Undefined.toOption (user_style_get dom_node) with
   | Some encoded ->
       List.iter
         (fun (name, baseline) ->
            if baseline = "" then ignore (style_remove style name)
            else style_set style name baseline "")
         (decode_user_style encoded)
   | None -> ());
  user_style_set dom_node "";
  remove_empty_style_attribute dom_node

let apply_user_style dom_node payload =
  let style = element_style dom_node in
  let previous =
    match Js.Undefined.toOption (user_style_get dom_node) with
    | Some encoded -> decode_user_style encoded
    | None -> []
  in
  let next = parse_user_style payload in
  List.iter
    (fun (name, baseline) ->
       if not (List.exists (fun (next_name, _) -> next_name = name) next) then
         if baseline = "" then ignore (style_remove style name)
         else style_set style name baseline "")
    previous;
  let recorded =
    List.map
      (fun (name, value) ->
         let baseline =
           match List.find_opt (fun (previous_name, _) -> previous_name = name) previous with
           | Some (_, baseline) -> baseline
           | None -> style_get style name
         in
         style_set style name value "";
         (name, baseline))
      next
  in
  user_style_set dom_node (encode_user_style recorded);
  remove_empty_style_attribute dom_node

let apply_data_attrs dom_node payload =
  match data_attrs_decode payload with
  | pairs ->
      let next_names = List.map fst pairs in
      (match Js.Undefined.toOption (data_attrs_managed_get dom_node) with
       | Some managed ->
           List.iter
             (fun name ->
                if name <> "" && not (List.mem name next_names) then
                  if name = "style" then clear_user_style dom_node
                  else W.Element.removeAttribute name dom_node)
             (String.split_on_char '\x1f' managed)
       | None -> ());
      List.iter
        (fun (name, value) ->
           if data_attr_name_ok name then
             if name = "style" then apply_user_style dom_node value
             else W.Element.setAttribute name value dom_node)
        pairs;
      data_attrs_managed_set dom_node (String.concat "\x1f" next_names);
      List.mem_assoc "tabindex" pairs
  | exception Invalid_argument _ ->
      clear_user_style dom_node;
      data_attrs_managed_set dom_node "";
      false

let remove_data_attrs dom_node =
  match Js.Undefined.toOption (data_attrs_managed_get dom_node) with
  | Some managed ->
      List.iter
        (fun name ->
           if name = "style" then clear_user_style dom_node
           else if name <> "" then W.Element.removeAttribute name dom_node)
        (String.split_on_char '\x1f' managed);
      data_attrs_managed_set dom_node ""
  | None -> ()

let apply_autofocus dom_node autofocus =
  if autofocus then begin
    W.Element.setAttribute "autofocus" "autofocus" dom_node;
    ignore
      (Js.Global.setTimeout
         ~f:(fun () ->
           W.HtmlElement.focus (W.Element.unsafeAsHtmlElement dom_node))
         0)
  end
  else W.Element.removeAttribute "autofocus" dom_node

let apply_pressable_target kind dom_node enabled =
  if kind = Text then begin
    Util.set_state_attribute dom_node "data-pressable" enabled;
    if enabled then begin
      W.Element.setAttribute "role" "button" dom_node;
      W.Element.setAttribute "tabindex" "0" dom_node
    end
    else begin
      W.Element.removeAttribute "role" dom_node;
      W.Element.removeAttribute "tabindex" dom_node
    end
  end

let apply_pressable_cell kind dom_node enabled =
  if kind = TableCell then begin
    Util.set_state_attribute dom_node "data-pressable" enabled;
    if enabled then W.Element.setAttribute "tabindex" "0" dom_node
    else W.Element.removeAttribute "tabindex" dom_node
  end

let apply_pressable_timeline_item kind dom_node enabled =
  if kind = TimelineItem then begin
    Util.set_state_attribute dom_node "data-pressable" enabled;
    if enabled then begin
      W.Element.setAttribute "tabindex" "0" dom_node;
      W.Element.removeAttribute "hidden" (Util.child_element dom_node 2)
    end
    else begin
      W.Element.removeAttribute "tabindex" dom_node;
      W.Element.setAttribute "hidden" "" (Util.child_element dom_node 2)
    end
  end

let pressable_container_kind = function
  | Row | Column | Box | Card -> true
  | _ -> false

let authored_tabindex renderer node =
  match Store.property renderer.web_store node DataAttrs with
  | Some (StringValue payload) ->
      (match data_attrs_decode payload with
       | pairs -> List.assoc_opt "tabindex" pairs
       | exception Invalid_argument _ -> None)
  | _ -> None

let sync_container_press_tabindex ?(attrs_applied = false) renderer node kind dom_node =
  if pressable_container_kind kind then begin
    let tree_managed =
      Store.treeitem renderer node
      && Option.is_some (Store.tree_ancestor renderer node)
    in
    if not tree_managed then
      match (if attrs_applied then None else authored_tabindex renderer node) with
      | Some value -> W.Element.setAttribute "tabindex" value dom_node
      | None ->
          if Store.true_property renderer node PressEnabled then
            W.Element.setAttribute "tabindex" "0" dom_node
          else W.Element.removeAttribute "tabindex" dom_node
  end

let apply_press_enabled renderer node kind dom_node enabled =
  Util.set_state_attribute dom_node "data-press-enabled" enabled;
  apply_pressable_target kind dom_node enabled;
  apply_pressable_cell kind dom_node enabled;
  apply_pressable_timeline_item kind dom_node enabled;
  sync_container_press_tabindex renderer node kind dom_node;
  if kind = BottomTab then
    Util.set_state_attribute dom_node "data-press-enabled" enabled

let apply_title renderer node kind dom_node title =
  if kind = BottomTab then
    (match Widgets.bottom_tab_trigger renderer node with
     | Some trigger ->
         W.Element.setTextContent (Util.child_element trigger 1) title
     | None -> ())
  else begin
    W.Element.setTextContent
      (Util.child_element (Util.child_element dom_node 1) 0)
      title;
    W.Element.setAttribute "aria-label" title dom_node
  end

let apply_media_source renderer node kind dom_node =
  if kind = Avatar then Widgets.update_avatar renderer node dom_node
  else Widgets.update_image renderer node dom_node

(* container-relative-frame: fills (or min-sizes against) the nearest
   container. Axes and inset arrive as separate properties, so each is cached
   on the element and the styles recomputed on either update. *)
let apply_container_frame dom_node axes inset =
  let inset_px = "calc(100% - " ^ string_of_int inset ^ "px)" in
  match axes with
  | "horizontal" -> set_style dom_node "width" "100%"
  | "vertical" -> set_style dom_node "height" "100%"
  | "both" ->
      set_style dom_node "width" "100%";
      set_style dom_node "height" "100%"
  | "min-horizontal" -> set_style dom_node "min-width" inset_px
  | "min-vertical" -> set_style dom_node "min-height" inset_px
  | "min-both" ->
      set_style dom_node "min-width" inset_px;
      set_style dom_node "min-height" inset_px
  | _ -> ()

let apply_frame_axes dom_node axes =
  W.Element.setAttribute "data-lui-frame-axes" axes dom_node;
  let inset =
    match W.Element.getAttribute "data-lui-frame-inset" dom_node with
    | Some value -> int_of_string_opt value |> Option.value ~default:0
    | None -> 0
  in
  apply_container_frame dom_node axes inset

let apply_frame_inset dom_node inset =
  W.Element.setAttribute "data-lui-frame-inset" (string_of_int inset) dom_node;
  match W.Element.getAttribute "data-lui-frame-axes" dom_node with
  | Some axes -> apply_container_frame dom_node axes inset
  | None -> ()

let apply_anchor_offset kind dom_node offset =
  set_style dom_node "--lui-anchor-offset" (Js.Float.toString offset ^ "px");
  if kind = Tooltip then
    W.Element.setAttribute "data-anchor-offset"
      (Js.Float.toString offset) dom_node

(* queue_split defers a Split re-render to the batch epilogue: each render
   measures clientWidth, so running it per property op forced layout once
   per op on splits touched by several ops. *)
let svg_number value = Printf.sprintf "%.17g" value

let paint_command_d commands =
  let piece = function
    | Lui_paint_ops.Move_to (x, y) ->
      "M" ^ svg_number x ^ " " ^ svg_number y
    | Lui_paint_ops.Line_to (x, y) ->
      "L" ^ svg_number x ^ " " ^ svg_number y
    | Lui_paint_ops.Cubic_to (x1, y1, x2, y2, x, y) ->
      "C" ^ svg_number x1 ^ " " ^ svg_number y1 ^ " "
      ^ svg_number x2 ^ " " ^ svg_number y2 ^ " "
      ^ svg_number x ^ " " ^ svg_number y
    | Lui_paint_ops.Close -> "Z"
  in
  String.concat "" (List.map piece commands)

let paint_cap_name = function
  | `butt -> "butt"
  | `round -> "round"
  | `square -> "square"

let paint_join_name = function
  | `miter -> "miter"
  | `round -> "round"
  | `bevel -> "bevel"

let clear_element_children element =
  let rec loop () =
    match W.Element.firstChild element with
    | Some child ->
      ignore (W.Element.removeChild child element);
      loop ()
    | None -> ()
  in
  loop ()

let apply_paint_ops document dom_node operations =
  match W.Element.querySelector "svg" dom_node with
  | None -> invalid_arg "paint node is missing its SVG viewport"
  | Some svg ->
    clear_element_children svg;
    let create tag =
      W.Document.createElementNS "http://www.w3.org/2000/svg" tag document
    in
    List.iter
      (fun operation ->
         let path = create "path" in
         let set name value = W.Element.setAttribute name value path in
         (match operation with
          | Lui_paint_ops.Stroke_path stroke ->
            set "d" (paint_command_d stroke.Lui_paint_ops.stroke_commands);
            set "fill" "none";
            set "stroke" (Util.web_color_value stroke.Lui_paint_ops.stroke_color);
            set "stroke-width" (svg_number stroke.Lui_paint_ops.stroke_width);
            set "stroke-linecap" (paint_cap_name stroke.Lui_paint_ops.stroke_cap);
            set "stroke-linejoin" (paint_join_name stroke.Lui_paint_ops.stroke_join)
          | Lui_paint_ops.Fill_path fill ->
            set "d" (paint_command_d fill.Lui_paint_ops.fill_commands);
            set "fill" (Util.web_color_value fill.Lui_paint_ops.fill_color);
            set "stroke" "none");
         W.Element.appendChild (W.Element.asNode path) svg)
      operations

(* CSS resolves the overlay's grid-area percentages on resize. Only a
   clamped child needs its own border-box extent as well. Observe it once
   rather than reading layout on every pointer-driven position update. *)
let observe_overlay_extent renderer node child =
  if not (W.Element.hasAttribute "data-lui-overlay-observed" child) then begin
    W.Element.setAttribute "data-lui-overlay-observed" "" child;
    let measure () =
      let bounds = W.Element.getBoundingClientRect child in
      set_style child "--lui-child-w" (Js.Float.toString (W.DomRect.width bounds) ^ "px");
      set_style child "--lui-child-h" (Js.Float.toString (W.DomRect.height bounds) ^ "px")
    in
    let observer = Webapi.ResizeObserver.make (fun _ -> measure ()) in
    Webapi.ResizeObserver.observe observer child;
    let previous = Hashtbl.find_opt renderer.web_cleanups node in
    Hashtbl.replace renderer.web_cleanups node (fun () ->
      Webapi.ResizeObserver.disconnect observer;
      Option.iter (fun cleanup -> cleanup ()) previous)
  end

(* CSS transitions use the current presented position on a retarget. Sample
   the same spring response as the native host as a CSS linear() curve;
   the browser owns scheduling and no DOM reads are needed for a move. *)
let overlay_motion renderer node element =
  let easing = Store.string_property renderer node PositionEasing in
  let duration = Store.int_property renderer node PositionDuration 0 in
  let ms, curve =
    match easing with
    | "spring" ->
        let spring = Lui_motion.spring
          ~response:(Store.float_property renderer node SpringResponse 0.28)
          ~damping:(Store.float_property renderer node SpringDamping 0.8) in
        let omega, zeta = Lui_motion.Spring.coefficients spring in
        let rate = if zeta <= 1. then zeta *. omega
          else omega /. (zeta +. sqrt (zeta *. zeta -. 1.)) in
        let seconds = min 10. (max 0.05 (8. /. rate)) in
        let samples = List.init 101 (fun index ->
          if index = 100 then "1" else Js.Float.toString
            (Lui_motion.Spring.eval spring ~target:1. ~x0:0. ~v0:0.
               ~t:(seconds *. float index /. 100.))) in
        int_of_float (seconds *. 1000.), "linear(" ^ String.concat ", " samples ^ ")"
    | "linear" -> duration, "linear"
    | "emphasized" -> duration, "cubic-bezier(.2,0,0,1)"
    | "standard" -> duration, "ease-in-out"
    | _ -> 0, "linear" in
  Util.set_state_attribute element "data-overlay-motion" (ms > 0);
  set_style element "--lui-position-time" (string_of_int ms ^ "ms");
  set_style element "--lui-position-curve" curve

let rec apply_property renderer queue_split node kind dom_node property
    value =
  let dom_node = property_surface kind dom_node property in
  match (property, value) with
  | ThemeMode, StringValue mode -> set_theme_mode dom_node (Some mode)
  | TextValue, StringValue text ->
      apply_text_value renderer node kind dom_node text
  | ReadOnly, BoolValue read_only ->
      let control = Util.text_control_node dom_node in
      W.HtmlInputElement.setReadOnly control read_only
  | (VirtualOverscan | VirtualItemExtent), _ -> ()
  | Enabled, BoolValue enabled ->
      apply_enabled renderer node kind dom_node enabled;
      Lui_web_events.update_appear renderer node
  | Gap, IntValue gap ->
      apply_gap renderer queue_split node kind dom_node gap;
      if kind = Grid then Lui_web_layout.size_changed renderer node kind dom_node
  | MainAlignment, StringValue alignment ->
      set_style dom_node "justify-content" (main_alignment_value alignment)
  | CrossAlignment, StringValue alignment ->
      set_style dom_node "align-items" (cross_alignment_value alignment)
  | GrowValue, FloatValue grow ->
      set_style dom_node "flex-grow" (Js.Float.toString grow);
      Lui_web_layout.size_changed renderer node kind dom_node
  | ShrinkValue, FloatValue shrink ->
      set_style dom_node "flex-shrink" (Js.Float.toString shrink)
  | FlexBasis, IntValue basis ->
      set_style dom_node "flex-basis" (string_of_int basis ^ "px")
  | FlexLayout, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-flex-layout" enabled
  | GridColumns, IntValue _ ->
      Lui_web_layout.sync renderer node kind dom_node
  | (GridTemplateColumns | GridTemplateRows | ContainerQuery), StringValue _ ->
      Lui_web_layout.sync renderer node kind dom_node
  | GridColumnSpan, IntValue span ->
      let parent_grid =
        match Store.node renderer.web_store node with
        | Some current ->
            (match current.retained_parent with
             | Some parent ->
                 (match Store.node renderer.web_store parent with
                  | Some parent_node when Store.standard_kind_is parent_node Grid -> Some parent
                  | _ -> None)
             | None -> None)
        | None -> None
      in
      (match parent_grid with
       | Some parent -> Lui_web_layout.sync_grid_child renderer parent node
       | None ->
           set_style dom_node "grid-column"
             ("span " ^ string_of_int span ^ " / span " ^ string_of_int span))
  | GridRowSpan, IntValue span ->
      set_style dom_node "grid-row" ("span " ^ string_of_int span ^ " / span " ^ string_of_int span)
  | (PaddingValue | PaddingHorizontal | PaddingVertical | PaddingTop
    | PaddingRight | PaddingBottom | PaddingLeft), IntValue _ ->
      refresh_spacing renderer node dom_node ~margin:false
  | (MarginValue | MarginHorizontal | MarginVertical | MarginTop
    | MarginRight | MarginBottom | MarginLeft), IntValue _ ->
      refresh_spacing renderer node dom_node ~margin:true
  | BackgroundValue, StringValue background when kind = MenuTrigger ->
      set_style dom_node "--lui-menu-trigger-bg" (Util.web_color_value background)
  | BackgroundValue, StringValue background ->
      set_style dom_node "background"
        ("var(--lui-current-focus-within-bg, var(--lui-current-selected-bg, var(--lui-current-pressed-bg, var(--lui-current-hover-bg, "
         ^ Util.web_color_value background ^ "))))" )
  | ForegroundValue, StringValue foreground ->
      set_style dom_node "color"
        ("var(--lui-current-hover-fg, " ^ Util.web_color_value ~foreground:true foreground ^ ")")
  | BorderColorValue, StringValue border ->
      set_style dom_node "border-color"
        ("var(--lui-current-focus-within-border, var(--lui-current-hover-border, " ^ Util.web_color_value border ^ "))")
  | BorderWidth, IntValue width ->
      set_style dom_node "border-style" "solid";
      set_style dom_node "border-width" (string_of_int width ^ "px")
  | CornerRadius, IntValue radius ->
      set_style dom_node "border-radius" (string_of_int radius ^ "px")
  | WidthValue, StringValue (("auto" | "100%") as value) ->
      set_dimension kind dom_node "width" value;
      if kind = Image then Widgets.update_image renderer node dom_node;
      if kind = Bubble then W.Element.removeAttribute "data-width" dom_node;
      Lui_web_layout.size_changed renderer node kind dom_node
  | WidthValue, IntValue width ->
      set_dimension kind dom_node "width" (string_of_int width ^ "px");
      if kind = Image then Widgets.update_image renderer node dom_node;
      if kind = Bubble then
        W.Element.setAttribute "data-width" "explicit" dom_node;
      Lui_web_layout.size_changed renderer node kind dom_node
  | HeightValue, StringValue "auto" ->
      set_dimension kind dom_node "height" "auto";
      if kind = Image then Widgets.update_image renderer node dom_node;
      Lui_web_layout.size_changed renderer node kind dom_node
  | HeightValue, IntValue height ->
      set_dimension kind dom_node "height" (string_of_int height ^ "px");
      if kind = Image then Widgets.update_image renderer node dom_node;
      Lui_web_layout.size_changed renderer node kind dom_node
  | MinWidth, IntValue width ->
      set_style dom_node "min-width" (string_of_int width ^ "px")
  | MaxWidth, IntValue width ->
      let value = string_of_int width ^ "px" in
      set_style dom_node "max-width" (if popup_kind kind then popup_limit "width" value else value)
  | MinHeight, IntValue height ->
      set_style dom_node "min-height" (string_of_int height ^ "px")
  | MaxHeight, IntValue height ->
      if popup_kind kind then refresh_popup_height renderer node kind dom_node
      else set_style dom_node "max-height" (string_of_int height ^ "px")
  | PlaceholderValue, StringValue placeholder ->
      apply_placeholder renderer node kind dom_node placeholder
  | AccessibilityLabel, StringValue label ->
      apply_accessibility_label kind dom_node label
  | AccessibilityHint, StringValue hint ->
      apply_accessibility_hint kind dom_node hint
  | AccessibilityValue, StringValue value ->
      apply_accessibility_value kind dom_node value
  | AccessibilityIdentifier, StringValue identifier ->
      W.Element.setAttribute "id" identifier dom_node
  | StyleClass, StringValue _class_name ->
      refresh_node_class renderer node kind dom_node
  | HeadingLevel, IntValue level ->
      W.Element.setAttribute "aria-level" (string_of_int level) dom_node
  | _ ->
      apply_secondary_property renderer queue_split node kind dom_node
        property value

(* Sheets honour `detents` (medium|large|fraction list — the largest caps
   the surface height as a viewport fraction) and `sizing` (form|fitted
   narrow the surface to a centered column; page stretches full width). *)
and sheet_detent_max value =
  String.split_on_char ',' value
  |> List.fold_left
       (fun cap token ->
         match String.trim token with
         | "medium" -> max cap 0.5
         | "large" -> max cap 1.0
         | trimmed ->
             (match float_of_string_opt trimmed with
              | Some fraction when fraction > 0.0 && fraction <= 1.0 ->
                  max cap fraction
              | _ -> cap))
       0.0

and apply_sheet_detents dom_node value =
  let cap = sheet_detent_max value in
  if cap > 0.0 then
    set_style dom_node "max-height"
      (Printf.sprintf "%gdvh" (cap *. 100.0))
  else
    set_style dom_node "max-height" ""

and apply_sheet_sizing dom_node value =
  match value with
  | "form" | "fitted" ->
      set_style dom_node "max-width" "560px";
      set_style dom_node "margin-inline" "auto"
  | _ ->
      set_style dom_node "max-width" "";
      set_style dom_node "margin-inline" ""


and apply_secondary_property renderer queue_split node kind dom_node
    property value =
  match (property, value) with
  | Checked, BoolValue checked ->
      apply_checked kind dom_node checked;
      if Store.true_property renderer node Indeterminate then
        W.Element.setAttribute "aria-checked" "mixed" (Util.child_element dom_node 0)
  | Indeterminate, BoolValue mixed ->
      W.Element.setAttribute "aria-checked" (if mixed then "mixed" else
          if W.HtmlInputElement.checked (Util.text_control_node dom_node) then "true" else "false")
        (Util.child_element dom_node 0);
      Util.set_state_attribute dom_node "data-indeterminate" mixed;
      set_input_indeterminate (Util.text_control_node dom_node) mixed
  | ProgressValue, FloatValue value ->
      apply_progress_value renderer node kind dom_node value
  | PaintOps, PaintOpsValue operations ->
      apply_paint_ops renderer.web_document dom_node operations
  | MinValue, FloatValue value ->
      W.Element.setAttribute "min" (Js.Float.toString value)
        (text_control_element dom_node);
      reapply_progress_value renderer node kind dom_node
  | MaxValue, FloatValue value ->
      W.Element.setAttribute "max" (Js.Float.toString value)
        (text_control_element dom_node);
      reapply_progress_value renderer node kind dom_node
  | StepValue, FloatValue value ->
      W.Element.setAttribute "step" (Js.Float.toString value)
        (text_control_element dom_node);
      reapply_progress_value renderer node kind dom_node
  | InteractiveDismissDisabled, BoolValue _ -> ()
  | Detents, StringValue value ->
      W.Element.setAttribute "data-detents" value dom_node;
      if kind = Sheet then apply_sheet_detents dom_node value
  | Sizing, StringValue value ->
      W.Element.setAttribute "data-sizing" value dom_node;
      if kind = Sheet then apply_sheet_sizing dom_node value
  | ResizeDuration, IntValue _duration -> queue_split node
  | ResizeEasing, StringValue _easing -> queue_split node
  | ResizeOrigin, FloatValue _origin -> queue_split node
  | FirstPaneWidth, FloatValue _ | ResizeHandleWidth, IntValue _
  | ResizeHandleOffset, FloatValue _ -> queue_split node
  | OrientationValue, StringValue orientation ->
      W.Element.setAttribute "data-orientation" orientation dom_node;
      if kind = Row then begin
        set_style dom_node "flex-direction"
          (if orientation="vertical" then "column" else "row");
        Lui_web_layout.size_changed renderer node kind dom_node
      end
      else W.Element.setAttribute "aria-orientation" orientation dom_node
  | SizeValue, StringValue size ->
      W.Element.setAttribute "data-size" size dom_node
  | IconName, StringValue name ->
      W.Element.setAttribute "data-name" name dom_node;
      Widgets.update_icon_name renderer node dom_node name
  | VariantValue, StringValue variant ->
      W.Element.setAttribute "data-variant" variant dom_node
  | InlineIconName, StringValue name ->
      apply_inline_icon_name renderer node kind dom_node name
  | IconPlacementValue, StringValue placement ->
      W.Element.setAttribute "data-icon-placement" placement dom_node
  | SelectionPlacementValue, StringValue placement ->
      W.Element.setAttribute "data-selection-placement" placement dom_node;
      set_style (Util.menu_item_check_node dom_node) "order"
        (if placement = "leading" then "-4" else "1")
  | Selected, BoolValue selected ->
      apply_selected renderer node kind dom_node selected
  | Autofocus, BoolValue autofocus -> apply_autofocus dom_node autofocus
  | AppearEnabled, BoolValue _ -> Lui_web_events.update_appear renderer node
  | EnvironmentEnabled, BoolValue enabled -> Lui_web_events.observe_environment renderer node enabled
  | FrameEnabled, BoolValue _ -> Lui_web_events.update_frame renderer node dom_node
  | SubmitOnEnter, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-submit-on-enter" enabled
  | LongPressEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-long-press-enabled" enabled
  | ChangeEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-change-enabled" enabled
  | ToggleEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-toggle-enabled" enabled
  | ToggleDetailEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-toggle-detail-enabled" enabled
  | FocusWithinEnabled, BoolValue _ -> ()
  | PressEnabled, BoolValue enabled ->
      apply_press_enabled renderer node kind dom_node enabled
  | PointerEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-pointer-enabled" enabled
  | PointerDownEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-pointer-down-enabled" enabled
  | ContextMenuEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-context-menu-enabled" enabled
  | PointerCapture, BoolValue capture ->
      Util.set_state_attribute dom_node "data-pointer-capture" capture
  | RoleValue, StringValue role ->
      W.Element.setAttribute "role" role
        (if kind = Popover then Util.child_element dom_node 0 else dom_node);
      W.Element.removeAttribute "aria-pressed" dom_node;
      if kind = Popover then
        Lui_web_layers.set_policy renderer.web_layers renderer.web_document node
          (Lui_web_layers.popover_policy (Store.property renderer.web_store node));
      refresh_node_class renderer node kind dom_node;
      sync_container_press_tabindex renderer node kind dom_node;
      if popup_kind kind then
        refresh_popup_height renderer node kind (transition_surface kind dom_node)
  | TreeLevel, IntValue level ->
      W.Element.setAttribute "aria-level" (string_of_int level) dom_node
  | Expanded, BoolValue expanded ->
      Util.set_state_attribute dom_node "data-expanded" expanded;
      W.Element.setAttribute "aria-expanded"
        (if expanded then "true" else "false") dom_node
  | SubmitEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-submit-enabled" enabled
  | NavigateEnabled, BoolValue _ | SubmitOnBlur, BoolValue _ -> ()
  | DoublePressEnabled, BoolValue enabled ->
      Util.set_state_attribute dom_node "data-double-press-enabled" enabled
  | ImageIdValue, IntValue _image_id ->
      apply_media_source renderer node kind dom_node
  | SurfaceIdValue, IntValue _surface_id ->
      Widgets.update_media_surface renderer node dom_node
  | ActiveIndex, IntValue _active ->
      Widgets.update_stepper renderer node
  | TitleValue, StringValue title ->
      apply_title renderer node kind dom_node title
  | DescriptionValue, StringValue description ->
      Util.set_optional_text
        (if modal_surface kind then
           Util.child_element (Util.child_element dom_node 0) 1
         else Util.child_element (Util.child_element dom_node 1) 1)
        description
  | MetaValue, StringValue meta ->
      Util.set_optional_text
        (Util.child_element (Util.child_element dom_node 1) 2)
        meta
  | IndicatorValue, StringValue _indicator ->
      Widgets.update_timeline_indicator renderer node dom_node
  | Connector, BoolValue connector ->
      Util.set_state_attribute
        (Util.child_element (Util.child_element dom_node 0) 1)
        "hidden" (not connector)
  | SourceX, FloatValue _value | SourceY, FloatValue _value
  | SourceWidth, FloatValue _value | SourceHeight, FloatValue _value ->
      apply_media_source renderer node kind dom_node
  | AnchorValue, StringValue anchor ->
      W.Element.setAttribute "data-anchor" anchor dom_node
  | AnchorTarget, StringValue identifier ->
      W.Element.setAttribute "data-anchor-target" identifier dom_node
  | AnchorRect, StringValue value ->
      W.Element.setAttribute "data-anchor-rect" value dom_node
  | AnchorAlignmentValue, StringValue alignment ->
      W.Element.setAttribute "data-anchor-alignment" alignment dom_node
  | (AnchorAlignmentOffset | CollisionPadding), FloatValue _ -> ()
  | AnchorOffset, FloatValue offset ->
      apply_anchor_offset kind dom_node offset
  | UrlValue, StringValue url ->
      if kind = Image then Widgets.update_image renderer node dom_node
      else begin
        W.Element.setAttribute "href" url dom_node;
        let target =
          match Store.property renderer.web_store node TargetValue with
          | Some (StringValue target) -> target
          | _ -> "_blank"
        in
        W.Element.setAttribute "target" target dom_node
      end
  | Opacity, FloatValue value ->
      set_style dom_node "opacity"
        ("var(--lui-current-disabled-opacity, var(--lui-current-pressed-opacity, var(--lui-current-hover-opacity, "
         ^ Js.Float.toString value ^ ")))" )
  | IndicatorBorderColor, StringValue value ->
      set_style (Util.child_element dom_node 0) "--lui-indicator-border-color" (Util.web_color_value value)
  | CheckedIndicatorBorderColor, StringValue value ->
      let indicator = Util.child_element dom_node 0 in
      set_style indicator "--lui-checked-indicator-border-color" (Util.web_color_value value);
      set_style indicator "--lui-checked-indicator-border-width" "1px"
  | LabelOpacity, FloatValue value ->
      set_style (Util.child_element dom_node 1) "opacity" (Js.Float.toString value)
  | (IconOpacity | HoverIconOpacity | PressedIconOpacity), FloatValue _ -> ()
  | DisplayValue, StringValue value -> set_style dom_node "display" value
  | FontFamily, StringValue value -> set_style dom_node "font-family" value
  | FontStyle, StringValue value -> set_style dom_node "font-style" value
  | TextDecoration, StringValue value ->
      set_style dom_node "text-decoration" value
  | ListStyle, StringValue value -> set_style dom_node "list-style" value
  | FlexWrap, StringValue value -> set_style dom_node "flex-wrap" value
  | Transition, StringValue value ->
      set_style (transition_surface kind dom_node) "transition" value
  | TooltipText, StringValue value ->
      W.Element.setAttribute "data-tooltip" value dom_node
  | TooltipKeys, StringValue value ->
      W.Element.setAttribute "data-tooltip-keys" value dom_node;
      apply_menu_shortcut kind dom_node value
  | InputType, StringValue value ->
      W.Element.setAttribute "type" value dom_node
  | PickerAccept, StringValue value ->
      W.Element.setAttribute "data-accept" value dom_node
  | PickerDirectory, BoolValue value ->
      Util.set_state_attribute dom_node "data-directory" value
  | (PopupX | PopupY), FloatValue value ->
      (* Popup positioners read the retained coordinates after the batch. *)
      if not (popup_kind kind) then begin
        let axis = if property = PopupX then "x" else "y" in
        W.Element.setAttribute ("data-overlay-" ^ axis) "" dom_node;
        set_style dom_node ("--lui-overlay-" ^ axis) (Js.Float.toString value ^ "px")
      end
  | Layer, IntValue layer ->
      W.Element.setAttribute "data-overlay-layer" "" dom_node;
      set_style dom_node "--lui-overlay-layer" (string_of_int layer)
  | (PositionDuration | PositionEasing | SpringResponse | SpringDamping), _ ->
      overlay_motion renderer node dom_node
  | ClampToOverlay, BoolValue clamp ->
      Util.set_state_attribute dom_node "data-overlay-clamp" clamp;
      if clamp then observe_overlay_extent renderer node dom_node
  | AvailableHeight, FloatValue _ ->
      refresh_popup_height renderer node kind dom_node
  | TargetValue, StringValue target ->
      if kind = Link then begin
        W.Element.setAttribute "target" target dom_node;
        if target = "_blank" then
          W.Element.setAttribute "rel" "noopener noreferrer" dom_node
        else W.Element.removeAttribute "rel" dom_node
      end
  | AltValue, StringValue alt ->
      let image_node = Util.child_element dom_node 0 in
      W.Element.setAttribute "alt" alt image_node;
      Util.set_state_attribute image_node "aria-hidden" (alt = "")
  | LoadingValue, StringValue value ->
      W.Element.setAttribute "loading" value
        (Util.child_element dom_node 0)
  | ReferrerPolicy, StringValue value ->
      W.Element.setAttribute "referrerpolicy" value
        (Util.child_element dom_node 0)
  | PathValue, StringValue path ->
      W.Element.setAttribute "data-path" path dom_node
  | ImageFitValue, StringValue value ->
      if kind = Image then Widgets.update_image renderer node dom_node
      else begin
        W.Element.setAttribute "data-image-fit" value dom_node;
        set_style dom_node "object-fit" (if value = "fill" then "cover" else "contain")
      end
  | MaxPixelSize, IntValue size ->
      W.Element.setAttribute "data-max-pixel-size" (string_of_int size)
        dom_node
  | TooltipDelay, IntValue delay ->
      W.Element.setAttribute "data-tooltip-delay"
        (string_of_int delay) dom_node
  | DurationValue, IntValue duration ->
      W.Element.setAttribute "data-duration" (string_of_int duration)
        dom_node
  | TextAlignment, StringValue alignment ->
      if kind = Bubble then
        W.Element.setAttribute "data-reactions-alignment" alignment dom_node
      else set_style dom_node "text-align" alignment
  | ContainerRelativeFrameValue, StringValue axes ->
      apply_frame_axes dom_node axes;
      if kind = Image then Widgets.update_image renderer node dom_node
  | ContainerRelativeFrameInset, IntValue inset ->
      apply_frame_inset dom_node inset
  | EdgeValue, StringValue edge ->
      W.Element.setAttribute "data-edge" edge dom_node
  | Inert, BoolValue inert -> Util.set_state_attribute dom_node "inert" inert
  | Visible, BoolValue visible ->
      Util.set_state_attribute dom_node "data-pinned-hidden" (not visible)
  | AlignmentValue, StringValue alignment ->
      W.Element.setAttribute "data-alignment" alignment dom_node
  | DataAttrs, StringValue payload ->
      if not (apply_data_attrs dom_node payload) then
        sync_container_press_tabindex ~attrs_applied:true renderer node kind dom_node
  | KeyValue, StringValue key ->
      W.Element.setAttribute "data-key" key dom_node
  | StyleValue, StringValue style ->
      W.Element.setAttribute "data-list-style" style dom_node
  | (ScrollTarget | ScrollAnchor | ScrollToken | ScrollAnimated | TrackVisibleRange
     | ScrollStartThreshold | ScrollEndThreshold | ScrollEndPin | RefreshCompletion
     | VirtualTotalCount | VirtualGeneration | VirtualIndices | VirtualScrollIndex), _ -> ()
  | SeparatorValue, StringValue separator ->
      W.Element.setAttribute "data-separator" separator dom_node
  | FontSize, StringValue size -> set_style dom_node "font-size" size
  | FontWeight, IntValue weight ->
      set_style dom_node "font-weight" (string_of_int weight)
  | LineHeight, StringValue height ->
      set_style dom_node "line-height" height
  | LetterSpacing, FloatValue spacing ->
      set_style dom_node "letter-spacing" (Js.Float.toString spacing ^ "px")
  | Position, StringValue position ->
      W.Element.setAttribute "data-lui-position" position dom_node;
      set_style dom_node "position" position
  | Inset, FloatValue inset ->
      set_style dom_node "inset" (Js.Float.toString inset ^ "px")
  | InsetTop, FloatValue inset ->
      set_style dom_node "top" (Js.Float.toString inset ^ "px")
  | InsetRight, FloatValue inset ->
      set_style dom_node "right" (Js.Float.toString inset ^ "px")
  | InsetBottom, FloatValue inset ->
      set_style dom_node "bottom" (Js.Float.toString inset ^ "px")
  | InsetLeft, FloatValue inset ->
      set_style dom_node "left" (Js.Float.toString inset ^ "px")
  | ZIndex, IntValue index ->
      set_style dom_node "z-index" (string_of_int index)
  | LineClamp, IntValue value ->
      W.Element.setAttribute "data-lui-line-clamp" "" dom_node;
      set_style dom_node "-webkit-line-clamp" (string_of_int value)
  | WhiteSpace, StringValue value ->
      set_style dom_node "white-space" value
  | TextOverflow, StringValue value ->
      set_style dom_node "text-overflow" value
  | Overflow, StringValue value -> set_style dom_node "overflow" value
  | UserSelect, StringValue value -> set_style dom_node "user-select" value
  | Cursor, StringValue value -> set_style dom_node "cursor" value
  | Shadow, StringValue shadow ->
      set_style dom_node "--lui-shadow" (Util.web_shadow_value shadow)
  | HoverBackground, StringValue color ->
      set_style dom_node "--lui-hover-bg" (Util.web_color_value color)
  | HoverForeground, StringValue color ->
      set_style dom_node "--lui-hover-fg" (Util.web_color_value ~foreground:true color)
  | HoverBorder, StringValue color ->
      set_style dom_node "--lui-hover-border" (Util.web_color_value color)
  | HoverOpacity, FloatValue opacity ->
      set_style dom_node "--lui-hover-opacity" (Js.Float.toString opacity)
  | HoverShadow, StringValue shadow ->
      set_style dom_node "--lui-hover-shadow" (Util.web_shadow_value shadow)
  | PressedBackground, StringValue color ->
      set_style dom_node "--lui-pressed-bg" (Util.web_color_value color)
  | PressedOpacity, FloatValue opacity ->
      set_style dom_node "--lui-pressed-opacity" (Js.Float.toString opacity)
  | PressedShadow, StringValue shadow ->
      set_style dom_node "--lui-pressed-shadow" (Util.web_shadow_value shadow)
  | FocusShadow, StringValue shadow ->
      set_style dom_node "--lui-focus-shadow" (Util.web_shadow_value shadow);
      set_style dom_node "box-shadow" "var(--lui-current-focus-shadow, revert-layer)"
  | FocusWithinBackground, StringValue color ->
      set_style dom_node "--lui-focus-within-bg" (Util.web_color_value color)
  | FocusWithinBorder, StringValue color ->
      set_style dom_node "--lui-focus-within-border" (Util.web_color_value color)
  | SelectedBackground, StringValue color ->
      set_style dom_node "--lui-selected-bg" (Util.web_color_value color)
  | SelectedShadow, StringValue shadow ->
      set_style dom_node "--lui-selected-shadow" (Util.web_shadow_value shadow)
  | SelectedHoverShadow, StringValue shadow ->
      set_style dom_node "--lui-selected-hover-shadow" (Util.web_shadow_value shadow)
  | DisabledOpacity, FloatValue opacity ->
      set_style dom_node "--lui-disabled-opacity" (Js.Float.toString opacity)
  | WidthViewport, FloatValue width ->
      set_style dom_node "width"
        (Printf.sprintf "%gdvw" (width *. 100.0));
      if kind = Image then Widgets.update_image renderer node dom_node
  | HeightViewport, FloatValue height ->
      set_style dom_node "height"
        (Printf.sprintf "%gdvh" (height *. 100.0));
      if kind = Image then Widgets.update_image renderer node dom_node
  | MinWidthViewport, FloatValue width ->
      set_style dom_node "min-width"
        (Printf.sprintf "%gdvw" (width *. 100.0))
  | MaxWidthViewport, FloatValue width ->
      let value = Printf.sprintf "%gdvw" (width *. 100.0) in
      set_style dom_node "max-width" (if popup_kind kind then popup_limit "width" value else value)
  | MinHeightViewport, FloatValue height ->
      set_style dom_node "min-height"
        (Printf.sprintf "%gdvh" (height *. 100.0))
  | MaxHeightViewport, FloatValue height ->
      if popup_kind kind then refresh_popup_height renderer node kind dom_node
      else set_style dom_node "max-height" (Printf.sprintf "%gdvh" (height *. 100.0))
  | _ ->
      invalid_arg
        ("invalid DOM property value: " ^ Lui_wire_schema.property_name property)

let apply_property_bang = apply_property

let remove_property renderer queue_split node kind dom_node property =
  let dom_node = property_surface kind dom_node property in
  match Store.node renderer.web_store node with
  | Some _current ->
      (match property with
       | ThemeMode -> set_theme_mode dom_node None
       | SelectionPlacementValue ->
           W.Element.removeAttribute "data-selection-placement" dom_node;
           set_style (Util.menu_item_check_node dom_node) "order" ""
       | IconName ->
           Widgets.release_app_icon renderer node;
           W.Element.removeAttribute "data-name" dom_node;
           set_style dom_node "--lui-icon-image" ""
       | InlineIconName ->
           Widgets.release_app_icon renderer node;
           if kind = TimelineItem then
             Widgets.update_timeline_indicator renderer node dom_node
           else
             Option.iter (fun icon ->
                 W.Element.removeAttribute "data-name" icon;
                 set_style icon "--lui-icon-image" "")
               (inline_icon_node renderer node kind dom_node)
       | AppearEnabled -> Lui_web_events.release_appear renderer node
       | EnvironmentEnabled -> Lui_web_events.release_environment renderer node
       | FrameEnabled -> Lui_web_events.release_frame renderer node
       | StyleValue -> W.Element.removeAttribute "data-list-style" dom_node
       | SizeValue -> W.Element.removeAttribute "data-size" dom_node
       | Selected when kind = ListItem ->
           Util.set_state_attribute dom_node "data-selected" false;
           if Store.treeitem renderer node then
             W.Element.setAttribute "aria-selected" "false" dom_node
           else W.Element.removeAttribute "aria-pressed" dom_node
       | NavigateEnabled | SubmitOnBlur | ScrollTarget | ScrollAnchor | ScrollToken | ScrollAnimated | TrackVisibleRange
       | ScrollStartThreshold | ScrollEndThreshold | ScrollEndPin | RefreshCompletion -> ()
       | ToggleDetailEnabled ->
           W.Element.removeAttribute "data-toggle-detail-enabled" dom_node
       | FocusWithinEnabled -> ()
       | PressEnabled -> apply_press_enabled renderer node kind dom_node false
       | PointerEnabled ->
           W.Element.removeAttribute "data-pointer-enabled" dom_node
       | PointerDownEnabled ->
           W.Element.removeAttribute "data-pointer-down-enabled" dom_node
       | ContextMenuEnabled ->
           W.Element.removeAttribute "data-context-menu-enabled" dom_node
       | PointerCapture ->
           W.Element.removeAttribute "data-pointer-capture" dom_node
       | TextValue -> apply_text_value renderer node kind dom_node ""
       | PaintOps -> apply_paint_ops renderer.web_document dom_node []
       | ReadOnly -> W.HtmlInputElement.setReadOnly (Util.text_control_node dom_node) false
       | VirtualOverscan | VirtualItemExtent | VirtualTotalCount
       | VirtualGeneration | VirtualIndices | VirtualScrollIndex -> ()
       | Enabled ->
           apply_property renderer queue_split node kind dom_node Enabled
             (BoolValue true)
       | FirstPaneWidth | ProgressValue | ResizeHandleWidth | ResizeHandleOffset when kind = Split -> queue_split node
       | Gap ->
           if kind = Split then queue_split node
           else set_style dom_node "gap" "";
           if kind = Grid then Lui_web_layout.size_changed renderer node kind dom_node
       | MainAlignment -> set_style dom_node "justify-content" ""
       | CrossAlignment -> set_style dom_node "align-items" ""
       | GrowValue ->
           set_style dom_node "flex-grow" "";
           Lui_web_layout.size_changed renderer node kind dom_node
       | ShrinkValue -> set_style dom_node "flex-shrink" ""
       | FlexBasis -> set_style dom_node "flex-basis" ""
       | FlexLayout -> W.Element.removeAttribute "data-flex-layout" dom_node
       | GridColumns | GridTemplateColumns | GridTemplateRows | ContainerQuery ->
           Lui_web_layout.sync renderer node kind dom_node
       | PaddingValue | PaddingHorizontal | PaddingVertical | PaddingTop
       | PaddingRight | PaddingBottom | PaddingLeft ->
           refresh_spacing renderer node dom_node ~margin:false
       | MarginValue | MarginHorizontal | MarginVertical | MarginTop
       | MarginRight | MarginBottom | MarginLeft ->
           refresh_spacing renderer node dom_node ~margin:true
       | BackgroundValue when kind = MenuTrigger ->
           set_style dom_node "--lui-menu-trigger-bg" ""
       | BackgroundValue -> set_style dom_node "background" ""
       | ForegroundValue -> set_style dom_node "color" ""
       | BorderColorValue -> set_style dom_node "border-color" ""
       | BorderWidth ->
           set_style dom_node "border-style" "";
           set_style dom_node "border-width" ""
       | CornerRadius -> set_style dom_node "border-radius" ""
       | WidthValue ->
           set_dimension kind dom_node "width" "";
           if kind = Image then Widgets.update_image renderer node dom_node;
           Lui_web_layout.size_changed renderer node kind dom_node
       | HeightValue ->
           set_dimension kind dom_node "height" "";
           if kind = Image then Widgets.update_image renderer node dom_node;
           Lui_web_layout.size_changed renderer node kind dom_node
       | MinWidth -> set_style dom_node "min-width" ""
       | MaxWidth -> set_style dom_node "max-width" ""
       | MinHeight -> set_style dom_node "min-height" ""
       | MaxHeight ->
           if popup_kind kind then refresh_popup_height renderer node kind dom_node
           else set_style dom_node "max-height" ""
       | ContainerRelativeFrameValue ->
           W.Element.removeAttribute "data-lui-frame-axes" dom_node;
           set_style dom_node "width" "";
           set_style dom_node "height" "";
           set_style dom_node "min-width" "";
           set_style dom_node "min-height" "";
           if kind = Image then Widgets.update_image renderer node dom_node
       | ContainerRelativeFrameInset ->
           W.Element.removeAttribute "data-lui-frame-inset" dom_node
       | EdgeValue -> W.Element.removeAttribute "data-edge" dom_node
       | Inert -> W.Element.removeAttribute "inert" dom_node
       | Visible -> W.Element.removeAttribute "data-pinned-hidden" dom_node
       | AlignmentValue ->
           W.Element.removeAttribute "data-alignment" dom_node
       | PlaceholderValue ->
           if kind = Select then sync_select_value renderer node dom_node
           else
             W.HtmlInputElement.setPlaceholder
               (Util.text_control_node dom_node) ""
       | AccessibilityLabel ->
           W.Element.removeAttribute "aria-label" (accessibility_target kind dom_node)
       | AccessibilityHint ->
           W.Element.removeAttribute "aria-description" (accessibility_target kind dom_node)
       | AccessibilityValue ->
           W.Element.removeAttribute "aria-description" (accessibility_target kind dom_node)
       | MinValue ->
           reset_range_attribute kind dom_node "min" "0";
           reapply_progress_value renderer node kind dom_node
       | MaxValue ->
           reset_range_attribute kind dom_node "max" "1";
           reapply_progress_value renderer node kind dom_node
       | StepValue ->
           reset_range_attribute kind dom_node "step" "any";
           reapply_progress_value renderer node kind dom_node
       | InteractiveDismissDisabled -> ()
       | Detents ->
           W.Element.removeAttribute "data-detents" dom_node;
           if kind = Sheet then set_style dom_node "max-height" ""
       | Sizing ->
           W.Element.removeAttribute "data-sizing" dom_node;
           if kind = Sheet then begin
             set_style dom_node "max-width" "";
             set_style dom_node "margin-inline" ""
           end
       | UrlValue ->
           if kind = Image then Widgets.update_image renderer node dom_node
           else begin
             W.Element.removeAttribute "href" dom_node;
             W.Element.removeAttribute "target" dom_node
           end
       | ImageIdValue | SourceX | SourceY | SourceWidth | SourceHeight when kind = Image ->
           Widgets.update_image renderer node dom_node
       | Opacity -> set_style dom_node "opacity" ""
       | IndicatorBorderColor ->
           set_style (Util.child_element dom_node 0) "--lui-indicator-border-color" ""
       | CheckedIndicatorBorderColor ->
           let indicator = Util.child_element dom_node 0 in
           set_style indicator "--lui-checked-indicator-border-color" "";
           set_style indicator "--lui-checked-indicator-border-width" ""
       | LabelOpacity -> set_style (Util.child_element dom_node 1) "opacity" ""
       | IconOpacity | HoverIconOpacity | PressedIconOpacity -> ()
       | DisplayValue -> set_style dom_node "display" ""
       | FontFamily -> set_style dom_node "font-family" ""
       | FontStyle -> set_style dom_node "font-style" ""
       | TextDecoration -> set_style dom_node "text-decoration" ""
       | ListStyle -> set_style dom_node "list-style" ""
       | FlexWrap -> set_style dom_node "flex-wrap" ""
       | Transition -> set_style (transition_surface kind dom_node) "transition" ""
       | TooltipText -> W.Element.removeAttribute "data-tooltip" dom_node
       | TooltipKeys ->
           W.Element.removeAttribute "data-tooltip-keys" dom_node;
           apply_menu_shortcut kind dom_node ""
       | InputType -> W.Element.removeAttribute "type" dom_node
       | PickerAccept -> W.Element.removeAttribute "data-accept" dom_node
       | PickerDirectory ->
           W.Element.removeAttribute "data-directory" dom_node
       | PositionDuration | PositionEasing | SpringResponse | SpringDamping ->
           overlay_motion renderer node dom_node
       | PopupX | PopupY ->
           if not (popup_kind kind) then begin
             let axis = if property = PopupX then "x" else "y" in
             W.Element.removeAttribute ("data-overlay-" ^ axis) dom_node;
             set_style dom_node ("--lui-overlay-" ^ axis) ""
           end
       | Layer ->
           W.Element.removeAttribute "data-overlay-layer" dom_node;
           set_style dom_node "--lui-overlay-layer" ""
       | ClampToOverlay -> W.Element.removeAttribute "data-overlay-clamp" dom_node
       | AnchorAlignmentOffset | CollisionPadding -> ()
       | AnchorTarget -> W.Element.removeAttribute "data-anchor-target" dom_node
       | AnchorRect -> W.Element.removeAttribute "data-anchor-rect" dom_node
       | AnchorAlignmentValue ->
           W.Element.removeAttribute "data-anchor-alignment" dom_node
       | AnchorOffset ->
           set_style dom_node "--lui-anchor-offset" "";
           if kind = Tooltip then
             W.Element.removeAttribute "data-anchor-offset" dom_node
       | AvailableHeight ->
           refresh_popup_height renderer node kind dom_node
       | RoleValue ->
           W.Element.removeAttribute "role" (transition_surface kind dom_node);
           if kind = Popover then
             Lui_web_layers.set_policy renderer.web_layers renderer.web_document node
               (Lui_web_layers.popover_policy (Store.property renderer.web_store node));
           refresh_node_class renderer node kind dom_node;
           sync_container_press_tabindex renderer node kind dom_node;
           if popup_kind kind then
             refresh_popup_height renderer node kind (transition_surface kind dom_node)
       | TargetValue ->
           if kind = Link then begin
             W.Element.removeAttribute "target" dom_node;
             W.Element.setAttribute "rel" "noopener noreferrer" dom_node
           end
       | AltValue ->
           let image_node = Util.child_element dom_node 0 in
           W.Element.setAttribute "alt" "" image_node;
           Util.set_state_attribute image_node "aria-hidden" true
       | LoadingValue ->
           W.Element.removeAttribute "loading"
             (Util.child_element dom_node 0)
       | ReferrerPolicy ->
           W.Element.removeAttribute "referrerpolicy"
             (Util.child_element dom_node 0)
       | PathValue -> W.Element.removeAttribute "data-path" dom_node
       | ImageFitValue ->
           if kind = Image then Widgets.update_image renderer node dom_node
           else begin
             W.Element.removeAttribute "data-image-fit" dom_node;
             set_style dom_node "object-fit" "contain"
           end
       | MaxPixelSize ->
           W.Element.removeAttribute "data-max-pixel-size" dom_node
       | AccessibilityIdentifier -> W.Element.removeAttribute "id" dom_node
       | OrientationValue ->
           if kind = Row then begin
             W.Element.removeAttribute "data-orientation" dom_node;
             set_style dom_node "flex-direction" "";
             Lui_web_layout.size_changed renderer node kind dom_node
           end else
           if kind = Tabs then begin
             W.Element.setAttribute "data-orientation" "horizontal" dom_node;
             W.Element.setAttribute "aria-orientation" "horizontal" dom_node
           end
       | GridColumnSpan -> set_style dom_node "grid-column" ""
       | GridRowSpan -> set_style dom_node "grid-row" ""
       | StyleClass -> refresh_node_class renderer node kind dom_node
       | DataAttrs ->
           remove_data_attrs dom_node;
           sync_container_press_tabindex renderer node kind dom_node
       | FontSize -> set_style dom_node "font-size" ""
       | FontWeight -> set_style dom_node "font-weight" ""
       | LineHeight -> set_style dom_node "line-height" ""
       | LetterSpacing -> set_style dom_node "letter-spacing" ""
       | Position ->
           W.Element.removeAttribute "data-lui-position" dom_node;
           set_style dom_node "position" ""
       | Inset -> set_style dom_node "inset" ""
       | InsetTop -> set_style dom_node "top" ""
       | InsetRight -> set_style dom_node "right" ""
       | InsetBottom -> set_style dom_node "bottom" ""
       | InsetLeft -> set_style dom_node "left" ""
       | ZIndex -> set_style dom_node "z-index" ""
       | LineClamp ->
           W.Element.removeAttribute "data-lui-line-clamp" dom_node;
           set_style dom_node "-webkit-line-clamp" ""
       | WhiteSpace -> set_style dom_node "white-space" ""
       | TextOverflow -> set_style dom_node "text-overflow" ""
       | Overflow -> set_style dom_node "overflow" ""
       | UserSelect -> set_style dom_node "user-select" ""
       | Cursor -> set_style dom_node "cursor" ""
       | Shadow -> set_style dom_node "--lui-shadow" ""
       | HoverBackground -> set_style dom_node "--lui-hover-bg" ""
       | HoverForeground -> set_style dom_node "--lui-hover-fg" ""
       | HoverBorder -> set_style dom_node "--lui-hover-border" ""
       | HoverOpacity -> set_style dom_node "--lui-hover-opacity" ""
       | HoverShadow -> set_style dom_node "--lui-hover-shadow" ""
       | PressedBackground -> set_style dom_node "--lui-pressed-bg" ""
       | PressedOpacity -> set_style dom_node "--lui-pressed-opacity" ""
       | PressedShadow -> set_style dom_node "--lui-pressed-shadow" ""
       | FocusShadow -> set_style dom_node "--lui-focus-shadow" "";set_style dom_node "box-shadow" ""
       | FocusWithinBackground -> set_style dom_node "--lui-focus-within-bg" ""
       | FocusWithinBorder -> set_style dom_node "--lui-focus-within-border" ""
       | SelectedBackground -> set_style dom_node "--lui-selected-bg" ""
       | SelectedShadow -> set_style dom_node "--lui-selected-shadow" ""
       | SelectedHoverShadow ->
           set_style dom_node "--lui-selected-hover-shadow" ""
       | DisabledOpacity -> set_style dom_node "--lui-disabled-opacity" ""
       | WidthViewport -> set_style dom_node "width" "";
           if kind = Image then Widgets.update_image renderer node dom_node
       | HeightViewport -> set_style dom_node "height" "";
           if kind = Image then Widgets.update_image renderer node dom_node
       | MinWidthViewport -> set_style dom_node "min-width" ""
       | MaxWidthViewport -> set_style dom_node "max-width" ""
       | MinHeightViewport -> set_style dom_node "min-height" ""
       | MaxHeightViewport ->
           if popup_kind kind then refresh_popup_height renderer node kind dom_node
           else set_style dom_node "max-height" ""
       | _ -> ())
  | None -> invalid_arg "unknown DOM node"

let remove_property_bang = remove_property

(* Portals retain authored logical inheritance outside their DOM ancestry.
   Keep tokens live and avoid separate application CSS inheritance rules. *)
let refresh_portal_property renderer node dom_node property css_name =
  let authored id =
    match Store.property renderer.web_store id property with
    | Some (StringValue value)
      when value <> "inherit"
           && (property <> ForegroundValue || value <> "currentColor") ->
        Some
          (if property = ForegroundValue then Util.web_color_value ~foreground:true value
           else value)
    | _ -> None
  in
  let rec ancestor_value id =
    match Store.node renderer.web_store id with
    | None -> invalid_arg "unknown logical portal ancestor"
    | Some current -> (
        match authored id with
        | Some value -> Some value
        | None -> Option.bind current.retained_parent ancestor_value)
  in
  match Store.node renderer.web_store node with
  | None -> ()
  (* Logical detach precedes the transport's exit animation. *)
  | Some { retained_parent = None; _ } -> ()
  | Some current -> (
      match Store.standard_kind current with
      | None -> invalid_arg "portal index requires a standard node"
      | Some kind ->
          let wrapper =
            modal_surface kind
            || property = ForegroundValue
               && (kind = DropdownMenu || kind = Popover)
          in
          let target =
            if modal_surface kind then Util.modal_layer_node dom_node
            else dom_node
          in
          let explicit = Option.is_some (authored node) in
          if wrapper || not explicit then begin
            let inherited =
              Option.bind current.retained_parent ancestor_value
            in
            let value =
              match inherited with
              | None -> ""
              | Some value when property = ForegroundValue && not wrapper ->
                  "var(--lui-current-hover-fg, " ^ value ^ ")"
              | Some value -> value
            in
            let style =
              W.HtmlElement.style (W.Element.unsafeAsHtmlElement target)
            in
            if W.CssStyleDeclaration.getPropertyValue css_name style <> value
            then Util.set_style style css_name value
          end)

let refresh_portal_theme_mode renderer node dom_node =
  let rec nearest_mode id =
    match Store.node renderer.web_store id with
    | None -> invalid_arg "unknown logical portal ancestor"
    | Some current -> (
        match Store.property renderer.web_store id ThemeMode with
        | Some (StringValue mode) -> Some mode
        | _ -> Option.bind current.retained_parent nearest_mode)
  in
  match Store.node renderer.web_store node with
  | None | Some { retained_parent = None; _ } -> ()
  | Some current -> (
      match Store.standard_kind current with
      | None -> invalid_arg "portal index requires a standard node"
      | Some kind ->
          let target =
            if modal_surface kind then Util.modal_layer_node dom_node
            else dom_node
          in
          set_theme_mode target (nearest_mode node))

let refresh_portal_inheritance renderer =
  Hashtbl.iter
    (fun node dom_node ->
      refresh_portal_property renderer node dom_node ForegroundValue "color";
      refresh_portal_property renderer node dom_node FontFamily "font-family";
      refresh_portal_theme_mode renderer node dom_node)
    renderer.web_portal_nodes
