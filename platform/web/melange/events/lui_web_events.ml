(* DOM event wiring for the web backend: per-control listeners plus the
   attach_events! dispatcher. Source: web.cljc — see PORTING.md. *)

open Lui_protocol

external has_pointer_capture : Dom.element -> int -> bool = "hasPointerCapture" [@@mel.send]
external release_pointer_capture : Dom.element -> int -> unit = "releasePointerCapture" [@@mel.send]
external queue_microtask : (unit -> unit) -> unit = "queueMicrotask"
open Lui_web_types

module W = Webapi.Dom
module Store = Lui_web_store
module Util = Lui_web_util

external event_key : Dom.event -> string = "key" [@@mel.get]

type navigator
external navigator : navigator = "navigator"
external navigator_platform : navigator -> string = "platform" [@@mel.get]

let host_platform () = try navigator_platform navigator with _ -> ""
let host_macos () = String.starts_with ~prefix:"Mac" (host_platform ())

(* web.cljc enabled-node? — a node is interactive unless Enabled is
   explicitly BoolValue false; an absent property means enabled. *)
let enabled_node renderer node =
  match Store.property renderer.web_store node Enabled with
  | Some (BoolValue false) -> false
  | _ -> true

let emit renderer event = ignore (!(renderer.web_event_handler) event)

let record_modal_return_focus renderer element =
  renderer.web_modal_return_focus := Some element

let combobox_keydown renderer node event =
  let key = W.KeyboardEvent.key event in
  let dropdown = Lui_web_menu.picker_dropdown renderer node in
  if key = "ArrowDown" || key = "ArrowUp" then begin
    W.KeyboardEvent.preventDefault event;
    match dropdown with
    | Some menu ->
        let items = Lui_web_menu.picker_menu_items renderer menu in
        let current = Lui_web_menu.combobox_active_index renderer node items in
        let navigation_key =
          if key = "ArrowDown" then "ArrowRight" else "ArrowLeft"
        in
        (match
           Lui_web_focus.horizontal_focus_index
             navigation_key current (List.length items)
         with
         | Some index ->
             ignore (Lui_web_menu.set_combobox_active renderer node menu index)
         | None -> ())
    | None -> emit renderer (Press node)
  end
  else if key = "Enter" then begin
    W.KeyboardEvent.preventDefault event;
    match dropdown with
    | Some menu ->
        let items = Lui_web_menu.picker_menu_items renderer menu in
        (match Lui_web_menu.combobox_active_index renderer node items with
         | Some index ->
             ignore
               (Lui_web_menu.activate_menu_item renderer (List.nth items index))
         | None ->
             if items <> [] then
               ignore
                 (Lui_web_menu.set_combobox_active renderer node menu 0))
    | None ->
        emit renderer
          (if Store.submit_enabled renderer node then Submit node
           else Press node)
  end

let text_keydown renderer node kind composing event =
  if enabled_node renderer node then begin
    let composing_now = !composing || W.KeyboardEvent.isComposing event in
    let key = W.KeyboardEvent.key event in
    let enter = key = "Enter" in
    let shift = W.KeyboardEvent.shiftKey event in
    let meta = W.KeyboardEvent.metaKey event in
    let ctrl = W.KeyboardEvent.ctrlKey event in
    let modified = meta || ctrl in
    let macos = host_macos () in
    let cocoa_line_break =
      enter && kind = Textarea && macos && ctrl && not meta && not shift
      && not (W.KeyboardEvent.altKey event)
    in
    let submit_primary = if macos then meta && not ctrl else modified in
    let submit =
      (not composing_now)
      && not cocoa_line_break
      &&
      (if enter then
         (if kind = Textarea then
            (if Store.submit_on_enter renderer node then not shift
             else submit_primary)
          else true)
       else false)
    in
    if not composing_now && not shift && not modified
       && not (W.KeyboardEvent.altKey event)
       && Store.true_property renderer node NavigateEnabled
       && (key = "ArrowUp" || key = "ArrowDown") then begin
      W.KeyboardEvent.preventDefault event;
      emit renderer (if key = "ArrowUp" then NavigatePrevious node else NavigateNext node)
    end;
    if submit && kind <> Combobox then begin
      W.KeyboardEvent.preventDefault event;
      emit renderer (Submit node)
    end;
    if kind = Combobox && not composing_now && not modified
       && not (W.KeyboardEvent.altKey event) then
      combobox_keydown renderer node event
  end

let attach_text_events renderer node kind dom_node =
  let composing = ref false in
  let committed_composition = ref None in
  let current_value () =
    W.HtmlInputElement.value (Util.text_control_node dom_node)
  in
  let emit_value value =
    if enabled_node renderer node && not (Store.true_property renderer node ReadOnly) then begin
      if
        kind = Combobox
        && Store.true_property renderer node PressEnabled
        && Lui_web_menu.picker_dropdown renderer node = None
      then emit renderer (Press node);
      emit renderer (TextChanged (node, value))
    end
  in
  W.Element.addEventListener "beforeinput"
    (fun event ->
       if not (enabled_node renderer node) || Store.true_property renderer node ReadOnly
       then W.Event.preventDefault event)
    dom_node;
  W.Element.addEventListener "compositionstart"
    (fun _event ->
       composing := true;
       W.Element.setAttribute "data-lui-composing" "" dom_node;
       committed_composition := None)
    dom_node;
  W.Element.addEventListener "compositionend"
    (fun _event ->
       let value = current_value () in
       composing := false;
       W.Element.removeAttribute "data-lui-composing" dom_node;
       committed_composition := Some value;
       emit_value value)
    dom_node;
  W.Element.addEventListener "input"
    (fun _event ->
       if not !composing then begin
         let value = current_value () in
         match !committed_composition with
         | Some committed ->
             committed_composition := None;
             if value <> committed then emit_value value
         | None -> emit_value value
       end)
    dom_node;
  W.Element.addKeyDownEventListener
    (fun event -> text_keydown renderer node kind composing event)
    dom_node;
  W.Element.addEventListener "blur"
    (fun _event ->
      if not !composing && enabled_node renderer node
         && Store.true_property renderer node SubmitOnBlur
         && Store.event_admitted renderer node (Submit node)
      then emit renderer (Submit node))
    dom_node

let attach_toggle_event renderer node _kind dom_node =
  let control = Util.child_element dom_node 0 in
  let modifiers = ref 0 in
  W.Element.addEventListener "click"
    (fun event ->
       if not (enabled_node renderer node) then W.Event.preventDefault event
       else
         let mouse = Util.pointer_mouse_event event in
         modifiers :=
           ((Util.pointer_detail_of event).modifiers land 7)
           lor (if W.MouseEvent.altKey mouse then 8 else 0))
    control;
  W.Element.addEventListener "change"
    (fun _event ->
       if enabled_node renderer node then
         let checked =
           W.HtmlInputElement.checked (Util.text_control_node dom_node)
         in
         let mixed = Store.true_property renderer node Indeterminate in
         let checked = if mixed then true else checked in
         if mixed then W.HtmlInputElement.setChecked (Util.text_control_node dom_node) true;
         if Store.true_property renderer node ToggleEnabled then
           emit renderer (ToggleChanged (node, checked));
         if Store.true_property renderer node ToggleDetailEnabled then
           emit renderer (ToggleChangedDetail (node, checked, !modifiers));
         modifiers := 0)
    control

(* Emits PressDetail for a real click only when the runtime would admit it
   (pointer-enabled property plus kind support). Button/picker/radio click
   paths call this directly so suppressed clicks stay suppressed; other
   kinds get it from the plain click listener in attach_pointer_events. *)
let emit_press_detail renderer node event =
  let candidate = PressDetail (node, Util.pointer_detail_of event) in
  if
    enabled_node renderer node
    && Store.event_admitted renderer node candidate
  then emit renderer candidate

let attach_radio_event renderer node dom_node =
  let control = Util.child_element dom_node 0 in
  W.Element.addEventListener "click"
    (fun event ->
       if not (enabled_node renderer node) then W.Event.preventDefault event
       else emit_press_detail renderer node event)
    control;
  W.Element.addEventListener "change"
    (fun _event ->
       if
         enabled_node renderer node
         && W.HtmlInputElement.checked (Util.text_control_node dom_node)
       then
         emit renderer
           (if Store.true_property renderer node ChangeEnabled then Change node
            else if Store.true_property renderer node ToggleEnabled then
              ToggleChanged (node, true)
            else Press node))
    control

let attach_slider_event renderer node dom_node =
  W.Element.addEventListener "input"
    (fun _event ->
       emit renderer
         (ValueChanged
            (node,
             W.HtmlInputElement.valueAsNumber
               (Util.text_control_node dom_node))))
    dom_node

let attach_number_stepper_event renderer node dom_node =
  let input = Util.child_element dom_node 0 in
  W.Element.addEventListener "input"
    (fun _event ->
       let raw =
         W.HtmlInputElement.valueAsNumber (Util.text_control_node dom_node)
       in
       (* Clearing the field reports NaN; only finite values in range emit. *)
       if Float.is_finite raw then begin
         let minimum = Store.float_property renderer node MinValue 0.0 in
         let maximum =
           Store.float_property renderer node MaxValue Float.max_float
         in
         emit renderer
           (ValueChanged
              (node,
               Float.min (Float.max raw minimum) (Float.max minimum maximum)))
       end)
    input

let attach_load_event renderer node dom_node =
  let pixels = Util.child_element dom_node 0 in
  W.Element.addEventListener "load"
    (fun _event -> emit renderer (Load node))
    pixels

let attach_accordion_event renderer node dom_node =
  W.Element.addEventListener "click"
    (fun event ->
       W.Event.preventDefault event;
       if Store.true_property renderer node ToggleEnabled then begin
         let selected = Store.true_property renderer node Selected in
         emit renderer (ToggleChanged (node, not selected))
       end)
    (Util.accordion_trigger_node dom_node)

external event_target_element : Dom.event -> Dom.element option = "target"
  [@@mel.get] [@@mel.return nullable]
external element_tag_name : Dom.element -> string option = "tagName"
  [@@mel.get] [@@mel.return nullable]
external element_parent : Dom.element -> Dom.element option = "parentElement"
  [@@mel.get] [@@mel.return nullable]
external element_content_editable : Dom.element -> bool option = "isContentEditable"
  [@@mel.get] [@@mel.return nullable]
external element_has_attribute_fn : Dom.element -> (string -> bool) option = "hasAttribute"
  [@@mel.get] [@@mel.return nullable]
external element_get_attribute_fn : Dom.element -> (string -> string Js.nullable) option = "getAttribute"
  [@@mel.get] [@@mel.return nullable]

let is_interactive_role = function
  | "button" | "link" | "checkbox" | "switch" | "radio" | "menuitem"
  | "option" | "combobox" | "slider" | "spinbutton" | "tab" | "textbox" -> true
  | _ -> false

let has_class_token class_attr token =
  List.exists (String.equal token) (String.split_on_char ' ' class_attr)

let is_interactive_element el =
  match element_tag_name el with
  | None -> false
  | Some raw_tag ->
      let tag = String.uppercase_ascii raw_tag in
      match tag with
      | "BUTTON" | "A" | "INPUT" | "TEXTAREA" | "SELECT" | "SUMMARY" -> true
      | _ ->
          element_content_editable el = Some true
          || (Option.is_some (element_has_attribute_fn el)
              && (W.Element.hasAttribute "data-press-enabled" el
                  || W.Element.hasAttribute "data-toggle-enabled" el
                  || W.Element.hasAttribute "data-change-enabled" el
                  || W.Element.hasAttribute "data-pointer-capture" el))
          || (Option.is_some (element_get_attribute_fn el)
              && ((match W.Element.getAttribute "role" el with
                   | Some role -> is_interactive_role role
                   | None -> false)
                  || (tag = "LABEL"
                      && match W.Element.getAttribute "class" el with
                         | Some cls ->
                             has_class_token cls "lui-checkbox"
                             || has_class_token cls "lui-switch"
                             || has_class_token cls "lui-radio"
                             || has_class_token cls "lui-number-stepper"
                         | None -> false)))

(* Walk from the click target up to (excluding) [dom_node]: an inner
   interactive control owns its own click, so an enclosing pressable
   container must not also emit Press. *)
let interactive_click_descendant dom_node event =
  let rec walk = function
    | None -> false
    | Some el when el == dom_node -> false
    | Some el ->
        if is_interactive_element el then true
        else walk (element_parent el)
  in
  walk (event_target_element event)

let pressable_click renderer node dom_node event =
  if not (Store.true_property renderer node PointerCapture)
     && Store.event_capability renderer node PressEnabled
     && not (interactive_click_descendant dom_node event) then begin
    Util.record_click_open_method dom_node event;
    emit renderer (Press node)
  end

let pressable_keydown renderer node dom_node event =
  let key = W.KeyboardEvent.key event in
  if
    W.KeyboardEvent.target event == W.KeyboardEvent.currentTarget event
    && Store.event_capability renderer node PressEnabled
    && (key = "Enter" || key = " ")
  then begin
    W.KeyboardEvent.preventDefault event;
    W.Element.setAttribute "data-lui-open-method" "keyboard" dom_node;
    emit renderer (Press node)
  end

type press_listeners = {
  press_click_listener : Dom.event -> unit;
  press_keydown_listener : Dom.keyboardEvent -> unit;
}

type press_navigation_listeners = {
  mutable press : press_listeners option;
  mutable navigation : (Dom.keyboardEvent -> unit) option;
}

type press_navigation_states

external make_press_navigation_states : unit -> press_navigation_states = "WeakMap" [@@mel.new]
external get_press_navigation_state :
  press_navigation_states -> Dom.element -> press_navigation_listeners option
  = "get" [@@mel.send] [@@mel.return undefined_to_opt]
external set_press_navigation_state :
  press_navigation_states -> Dom.element -> press_navigation_listeners -> unit
  = "set" [@@mel.send]
external delete_press_navigation_state :
  press_navigation_states -> Dom.element -> unit = "delete" [@@mel.send]

let press_navigation_states = make_press_navigation_states ()

let make_press_listeners renderer node dom_node =
  { press_click_listener = pressable_click renderer node dom_node;
    press_keydown_listener = pressable_keydown renderer node dom_node }

let attach_link_events renderer node dom_node =
  W.Element.addEventListener "click" (fun event ->
    if not (enabled_node renderer node) then W.Event.preventDefault event
    else if Util.click_button event=0 && Store.event_capability renderer node PressEnabled then begin
      W.Event.preventDefault event;
      Util.record_click_open_method dom_node event;
      emit renderer (Press node)
    end) dom_node;
  W.Element.addKeyDownEventListener (fun event ->
    if W.KeyboardEvent.key event="Enter" then
      if not (enabled_node renderer node) then W.KeyboardEvent.preventDefault event
      else if Store.event_capability renderer node PressEnabled then begin
        W.KeyboardEvent.preventDefault event;
        W.Element.setAttribute "data-lui-open-method" "keyboard" dom_node;
        emit renderer (Press node)
      end) dom_node

let attach_list_item_events renderer node dom_node =
  W.Element.addEventListener "dblclick"
    (fun _event ->
       if Store.event_capability renderer node DoublePressEnabled then
         emit renderer (DoublePress node))
    dom_node;
  W.Element.addKeyDownEventListener
    (fun event ->
       if
         W.KeyboardEvent.key event = "Enter"
         && Store.event_capability renderer node SubmitEnabled
       then begin
         W.KeyboardEvent.preventDefault event;
         emit renderer (Submit node)
       end)
    dom_node

type button_state = {
  button_timer : Js.Global.timeoutId option ref;
  button_suppress_click : bool ref;
  button_active_pointer : int option ref;
  button_origin_x : int ref;
  button_origin_y : int ref;
}

let button_long_press_enabled renderer node dom_node =
  enabled_node renderer node
  && W.Element.hasAttribute "data-long-press-enabled" dom_node
  && not (W.Element.hasAttribute "disabled" dom_node)

let button_connected renderer dom_node =
  W.Element.contains
    (W.Element.asNode dom_node)
    (W.Document.documentElement renderer.web_document)

let release_appear renderer node =
  Hashtbl.remove renderer.web_appear_pending node;
  Hashtbl.remove renderer.web_appear_seen node;
  if Hashtbl.length renderer.web_appear_pending = 0 then begin
    Option.iter Js.Global.clearTimeout !(renderer.web_appear_timer);
    renderer.web_appear_timer := None
  end

let update_appear renderer node =
  if
    enabled_node renderer node
    && Store.event_admitted renderer node (Appear node)
  then
    begin if not (Hashtbl.mem renderer.web_appear_seen node) then
      Hashtbl.replace renderer.web_appear_pending node ()
    end
  else release_appear renderer node

let appear_ready renderer node =
  Hashtbl.mem renderer.web_appear_pending node
  && enabled_node renderer node
  && Store.event_admitted renderer node (Appear node)
  &&
  match Store.node renderer.web_store node with
  | Some current when Lazy.is_val current.platform_node ->
      button_connected renderer (Lazy.force current.platform_node)
  | _ -> false

(* Lifecycle callbacks run after the batch and root attachment. One shared
   timeout coalesces mounts; unchanged patches and idle hosts queue none. *)
let schedule_appear renderer =
  if !(renderer.web_appear_timer) = None then begin
    let ready = ref false in
    Hashtbl.iter
      (fun node () -> if appear_ready renderer node then ready := true)
      renderer.web_appear_pending;
    if !ready then
      renderer.web_appear_timer :=
        Some
          (Js.Global.setTimeout
             ~f:(fun () ->
               renderer.web_appear_timer := None;
               let candidates = ref [] in
               let rec visit node =
                 if appear_ready renderer node then
                   candidates := node :: !candidates;
                 match Store.node renderer.web_store node with
                 | Some current ->
                     Lui_sequence.iter visit current.retained_children
                 | None -> ()
               in
               Hashtbl.fold
                 (fun root _ roots -> root :: roots)
                 renderer.web_mounted_roots []
               |> List.sort Int.compare |> List.iter visit;
               List.iter
                 (fun node ->
                   if appear_ready renderer node then begin
                     Hashtbl.remove renderer.web_appear_pending node;
                     Hashtbl.replace renderer.web_appear_seen node ();
                     emit renderer (Appear node)
                   end)
                 (List.rev !candidates))
             0)
  end


external listen_scheme : W.Window.mediaQueryList -> string -> (Dom.event -> unit) -> unit
  = "addEventListener" [@@mel.send]
external unlisten_scheme : W.Window.mediaQueryList -> string -> (Dom.event -> unit) -> unit
  = "removeEventListener" [@@mel.send]

let release_environment renderer node =
  Option.iter (fun stop -> stop ()) (Hashtbl.find_opt renderer.web_environment_observers node);
  Hashtbl.remove renderer.web_environment_observers node

let observe_environment renderer node enabled =
  release_environment renderer node;
  if enabled then
    match W.HtmlDocument.defaultView (W.Document.unsafeAsHtmlDocument renderer.web_document) with
    | None -> ()
    | Some window ->
        let scheme = W.Window.matchMedia "(prefers-color-scheme: dark)" window in
        let live = ref true and last = ref None in
        let publish () =
          let width = Lui_web_layers.window_inner_width window in
          let dark = Util.media_query_matches scheme in
          if !live && !last <> Some (width, dark) then begin
            last := Some (width, dark);
            emit renderer (EnvironmentChanged (node, width, dark))
          end
        in
        let changed _ = publish () in
        W.Window.addEventListener "resize" changed window;
        listen_scheme scheme "change" changed;
        Hashtbl.replace renderer.web_environment_observers node (fun () ->
          live := false;
          W.Window.removeEventListener "resize" changed window;
          unlisten_scheme scheme "change" changed);
        (* Never re-enter the runtime while its first patch is being applied. *)
        queue_microtask publish

(* Frame measurement is DOM-best-effort: ResizeObserver reports size changes,
   while batch-end passes catch position changes caused by LUI layout updates.
   Coordinates are CSS pixels relative to the DOM parent's border box. *)
let release_frame renderer node =
  (match Hashtbl.find_opt renderer.web_frame_observers node with
   | Some disconnect -> disconnect ()
   | None -> ());
  Hashtbl.remove renderer.web_frame_observers node;
  Hashtbl.remove renderer.web_frame_last node

let measure_frame renderer node dom_node =
  if Store.event_admitted renderer node (FrameChanged (node, 0., 0., 0., 0.)) then begin
    let bounds = W.Element.getBoundingClientRect dom_node in
    let parent_left, parent_top =
      match W.Element.parentElement dom_node with
      | Some parent ->
          let parent_bounds = W.Element.getBoundingClientRect parent in
          (W.DomRect.left parent_bounds, W.DomRect.top parent_bounds)
      | None -> (0., 0.)
    in
    let frame =
      ( W.DomRect.left bounds -. parent_left,
        W.DomRect.top bounds -. parent_top,
        W.DomRect.width bounds,
        W.DomRect.height bounds )
    in
    match Hashtbl.find_opt renderer.web_frame_last node with
    | Some previous when previous = frame -> ()
    | _ ->
        Hashtbl.replace renderer.web_frame_last node frame;
        let x, y, width, height = frame in
        emit renderer (FrameChanged (node, x, y, width, height))
  end

let update_frame renderer node dom_node =
  if Store.true_property renderer node FrameEnabled then begin
    if not (Hashtbl.mem renderer.web_frame_observers node) then begin
      let observer =
        Webapi.ResizeObserver.make (fun _ -> measure_frame renderer node dom_node)
      in
      Webapi.ResizeObserver.observe observer dom_node;
      Hashtbl.replace renderer.web_frame_observers node
        (fun () -> Webapi.ResizeObserver.disconnect observer)
    end;
    measure_frame renderer node dom_node
  end
  else release_frame renderer node

let schedule_frames renderer =
  if !(renderer.web_frame_timer) = None && Hashtbl.length renderer.web_frame_observers > 0 then
    renderer.web_frame_timer :=
      Some
        (Js.Global.setTimeout
           ~f:(fun () ->
             renderer.web_frame_timer := None;
             let ids =
               Hashtbl.fold (fun node _ ids -> node :: ids) renderer.web_frame_observers []
               |> List.sort Int.compare
             in
             List.iter
               (fun node ->
                  match Store.node renderer.web_store node with
                  | Some current when Lazy.is_val current.platform_node ->
                      measure_frame renderer node (Lazy.force current.platform_node)
                  | _ -> release_frame renderer node)
               ids)
           0)

let button_cancel_timer state =
  (match !(state.button_timer) with
   | Some timer_id -> Js.Global.clearTimeout timer_id
   | None -> ());
  state.button_timer := None

let button_cancel_long_press state =
  button_cancel_timer state;
  state.button_active_pointer := None

let button_dispatch_long_press renderer node dom_node state suppress =
  if button_long_press_enabled renderer node dom_node then begin
    state.button_suppress_click := suppress;
    emit renderer (LongPress node)
  end

let button_dispatch_primary renderer node kind dom_node =
  record_modal_return_focus renderer dom_node;
  if kind = ToggleButton || kind = Toggle then begin
    let selected =
      match W.Element.getAttribute "aria-pressed" dom_node with
      | Some "true" -> true
      | _ -> false
    in
    let next_selected = not selected in
    if next_selected then W.Element.setAttribute "data-selected" "" dom_node
    else W.Element.removeAttribute "data-selected" dom_node;
    W.Element.setAttribute "aria-pressed"
      (if next_selected then "true" else "false")
      dom_node;
    emit renderer (ToggleChanged (node, next_selected))
  end
  else if kind = ListItem then begin
    if Store.event_capability renderer node PressEnabled then
      emit renderer (Press node);
    if
      Store.treeitem renderer node
      && Store.event_capability renderer node ToggleEnabled
    then
      match Store.property renderer.web_store node Expanded with
      | Some (BoolValue expanded) ->
          emit renderer (ToggleChanged (node, not expanded))
      | _ -> ()
  end
  else emit renderer (Press node)

let button_schedule_long_press renderer node dom_node state =
  state.button_timer :=
    Some
      (Js.Global.setTimeout
         ~f:(fun () ->
           state.button_timer := None;
           if button_connected renderer dom_node then
             button_dispatch_long_press renderer node dom_node state true)
         350)

let button_pointer_down renderer node dom_node state event =
  button_cancel_long_press state;
  state.button_suppress_click := false;
  if
    button_long_press_enabled renderer node dom_node
    && W.MouseEvent.button (Util.pointer_mouse_event event) = 0
  then begin
    state.button_active_pointer := Some (Util.pointer_id event);
    state.button_origin_x :=
      W.MouseEvent.clientX (Util.pointer_mouse_event event);
    state.button_origin_y :=
      W.MouseEvent.clientY (Util.pointer_mouse_event event);
    if W.Event.isTrusted event then
      W.Element.setPointerCapture
        (W.PointerEvent.pointerId (Util.as_pointer_event event))
        dom_node;
    button_schedule_long_press renderer node dom_node state
  end

let button_pointer_move state event =
  match !(state.button_active_pointer) with
  | Some pointer when pointer = Util.pointer_id event ->
      let delta_x =
        abs (W.MouseEvent.clientX (Util.pointer_mouse_event event)
             - !(state.button_origin_x))
      in
      let delta_y =
        abs (W.MouseEvent.clientY (Util.pointer_mouse_event event)
             - !(state.button_origin_y))
      in
      if delta_x > 10 || delta_y > 10 then begin
        button_cancel_long_press state;
        state.button_suppress_click := false
      end
  | _ -> ()

let button_pointer_end state event =
  match !(state.button_active_pointer) with
  | Some pointer when pointer = Util.pointer_id event ->
      button_cancel_long_press state
  | _ -> ()

let button_pointer_cancel state event =
  match !(state.button_active_pointer) with
  | Some pointer when pointer = Util.pointer_id event ->
      button_cancel_long_press state;
      state.button_suppress_click := false
  | _ -> ()

let button_context_menu renderer node dom_node state event =
  if button_long_press_enabled renderer node dom_node then begin
    button_cancel_long_press state;
    W.Event.preventDefault event;
    button_dispatch_long_press renderer node dom_node state false
  end

let button_click renderer node kind dom_node state event =
  if not (enabled_node renderer node) then W.Event.preventDefault event
  else if !(state.button_suppress_click) then begin
    state.button_suppress_click := false;
    W.Event.preventDefault event
  end
  else begin
    Util.record_click_open_method dom_node event;
    emit_press_detail renderer node event;
    button_dispatch_primary renderer node kind dom_node
  end

let button_navigation_keydown renderer node event =
  let key = W.KeyboardEvent.key event in
  let candidate = NavigationKey (node,key,W.KeyboardEvent.shiftKey event) in
  let container = match Store.node renderer.web_store node with
    | Some current -> Store.standard_kind_is current Row || Store.standard_kind_is current Box
    | None -> false in
  let owner = not container ||
    W.KeyboardEvent.target event == W.KeyboardEvent.currentTarget event in
  let rec interactive node =
    match Store.node renderer.web_store node with
    | Some current ->
        enabled_node renderer node && not (Store.true_property renderer node Inert) &&
        (match current.retained_parent with None -> true | Some parent -> interactive parent)
    | None -> false in
  if owner && interactive node
     && List.mem key ["ArrowLeft"; "ArrowRight"; "ArrowUp"; "ArrowDown";
                      "Home"; "End"; "PageUp"; "PageDown"; "Enter"; " "; "Escape"]
     && not (W.KeyboardEvent.isComposing event)
     && not (W.KeyboardEvent.ctrlKey event || W.KeyboardEvent.metaKey event
             || W.KeyboardEvent.altKey event)
     && Store.event_admitted renderer node candidate then begin
    W.KeyboardEvent.preventDefault event;
    if container then W.KeyboardEvent.stopPropagation event;
    emit renderer candidate
  end

let detach_press_listeners dom_node state =
  match state.press with
  | Some listeners ->
      W.Element.removeEventListener "click" listeners.press_click_listener
        dom_node;
      W.Element.removeKeyDownEventListener listeners.press_keydown_listener
        dom_node;
      state.press <- None
  | None -> ()

let attach_press_listeners renderer node dom_node state =
  match state.press with
  | Some _ -> ()
  | None ->
      let listeners = make_press_listeners renderer node dom_node in
      state.press <- Some listeners;
      W.Element.addEventListener "click" listeners.press_click_listener
        dom_node;
      W.Element.addKeyDownEventListener listeners.press_keydown_listener
        dom_node

let detach_navigation_listener dom_node state =
  match state.navigation with
  | Some listener ->
      W.Element.removeKeyDownEventListener listener dom_node;
      state.navigation <- None
  | None -> ()

let attach_navigation_listener renderer node dom_node state =
  match state.navigation with
  | Some _ -> ()
  | None ->
      let listener = button_navigation_keydown renderer node in
      state.navigation <- Some listener;
      W.Element.addKeyDownEventListener listener dom_node

let release_press_navigation_events dom_node =
  match get_press_navigation_state press_navigation_states dom_node with
  | Some state ->
      detach_press_listeners dom_node state;
      detach_navigation_listener dom_node state;
      delete_press_navigation_state press_navigation_states dom_node
  | None -> ()

let register_press_navigation_state renderer node dom_node =
  let state = { press = None; navigation = None } in
  set_press_navigation_state press_navigation_states dom_node state;
  let previous = Hashtbl.find_opt renderer.web_cleanups node in
  Hashtbl.replace renderer.web_cleanups node (fun () ->
      release_press_navigation_events dom_node;
      Option.iter (fun cleanup -> cleanup ()) previous);
  state

let sync_press_navigation_state renderer node dom_node state press navigation =
  let press_detached = match state.press with None -> true | Some _ -> false in
  let navigation_attached =
    match state.navigation with None -> false | Some _ -> true
  in
  if press && press_detached && navigation_attached then
    detach_navigation_listener dom_node state;
  if press then attach_press_listeners renderer node dom_node state
  else detach_press_listeners dom_node state;
  if navigation then attach_navigation_listener renderer node dom_node state
  else detach_navigation_listener dom_node state

let press_navigation_kind kind =
  match kind with
  | Row | Box | Card | Text | TableCell | TimelineItem | FileImage | Column -> true
  | _ -> false

let sync_press_navigation_events renderer node kind dom_node =
  if press_navigation_kind kind then begin
    let press = Store.event_capability renderer node PressEnabled in
    let navigation =
      (kind = Row || kind = Box)
      && Store.event_capability renderer node NavigateEnabled
    in
    match get_press_navigation_state press_navigation_states dom_node with
    | None when not press && not navigation -> ()
    | state ->
        let state =
          match state with
          | Some state -> state
          | None -> register_press_navigation_state renderer node dom_node
        in
        sync_press_navigation_state renderer node dom_node state press
          navigation
  end

let attach_button_events renderer node kind dom_node =
  let state =
    { button_timer = ref None;
      button_suppress_click = ref false;
      button_active_pointer = ref None;
      button_origin_x = ref 0;
      button_origin_y = ref 0 }
  in
  let pointer_move = button_pointer_move state in
  let pointer_end = button_pointer_end state in
  let pointer_cancel = button_pointer_cancel state in
  let context_menu = button_context_menu renderer node dom_node state in
  let click = button_click renderer node kind dom_node state in
  let keydown = button_navigation_keydown renderer node in
  let previous_cleanup = Hashtbl.find_opt renderer.web_cleanups node in
  (* move/up/cancel only matter while a long-press candidate is armed, so
     they are bound on the qualifying pointerdown and removed when the press
     ends instead of sitting on the element permanently. *)
  let transient_attached = ref false in
  let pointer_up_ref = ref (fun (_event : Dom.event) -> ()) in
  let pointer_cancel_ref = ref (fun (_event : Dom.event) -> ()) in
  let detach_transient () =
    if !transient_attached then begin
      transient_attached := false;
      W.Element.removeEventListener "pointermove" pointer_move dom_node;
      W.Element.removeEventListener "pointerup" !pointer_up_ref dom_node;
      W.Element.removeEventListener "pointercancel" !pointer_cancel_ref
        dom_node;
      W.Element.removeEventListener "lostpointercapture" !pointer_cancel_ref
        dom_node
    end
  in
  let pointer_up event = pointer_end event; detach_transient () in
  let pointer_cancel_capture event = pointer_cancel event; detach_transient () in
  pointer_up_ref := pointer_up;
  pointer_cancel_ref := pointer_cancel_capture;
  let pointer_down event =
    button_pointer_down renderer node dom_node state event;
    if !(state.button_active_pointer) <> None && not !transient_attached
    then begin
      transient_attached := true;
      W.Element.addEventListener "pointermove" pointer_move dom_node;
      W.Element.addEventListener "pointerup" pointer_up dom_node;
      W.Element.addEventListener "pointercancel" pointer_cancel_capture
        dom_node;
      W.Element.addEventListener "lostpointercapture" pointer_cancel_capture
        dom_node
    end
  in
  W.Element.addEventListener "pointerdown" pointer_down dom_node;
  W.Element.addEventListener "contextmenu" context_menu dom_node;
  W.Element.addEventListener "click" click dom_node;
  W.Element.addKeyDownEventListener keydown dom_node;
  Hashtbl.replace renderer.web_cleanups node (fun () ->
      (match previous_cleanup with
       | Some cleanup -> cleanup ()
       | None -> ());
      button_cancel_long_press state;
      detach_transient ();
      W.Element.removeEventListener "pointerdown" pointer_down dom_node;
      W.Element.removeEventListener "contextmenu" context_menu dom_node;
      W.Element.removeEventListener "click" click dom_node;
      W.Element.removeKeyDownEventListener keydown dom_node)

(* Kinds whose click path owns PressDetail emission (button family,
   pickers, radio): a suppressed click there must not still emit it, so the
   shared listener below skips them. *)
let press_detail_via_click kind =
  match kind with
  | Button | ToggleButton | Toggle | ListItem | Select | Combobox | Radio ->
      true
  | _ -> false

(* PointerDetail-family listeners, attached when the node opted in via the
   pointer-enabled property. Emission re-checks admission at event time so
   kind/property mismatches stay silent instead of crashing dispatch. *)
let release_pointer_events renderer node =
  match Hashtbl.find_opt renderer.web_pointer_cleanups node with
  | Some (_, cleanup) ->
      cleanup ();
      Hashtbl.remove renderer.web_pointer_cleanups node
  | None -> ()

(* Pointer listeners follow PointerEnabled, PointerCapture and
   ContextMenuEnabled, including updates after the node was created. A second
   sync while the binding is unchanged is a no-op so hot reload does not stack
   listeners. *)
let rec sync_pointer_events renderer node kind dom_node =
  let enabled = enabled_node renderer node in
  let pointer_disabled =
    Store.property renderer.web_store node PointerEnabled = Some (BoolValue false)
  in
  let pointer_enabled =
    enabled && Store.true_property renderer node PointerEnabled
  in
  let pointer_captured =
    pointer_enabled && Store.true_property renderer node PointerCapture
  in
  let pointer_context_menu =
    enabled && (not pointer_disabled)
    && Store.true_property renderer node ContextMenuEnabled
  in
  let binding = { pointer_enabled; pointer_captured; pointer_context_menu } in
  let any_enabled = pointer_enabled || pointer_context_menu in
  match Hashtbl.find_opt renderer.web_pointer_cleanups node with
  | Some (previous, _) when any_enabled && previous = binding -> ()
  | Some _ ->
      release_pointer_events renderer node;
      sync_pointer_events renderer node kind dom_node
  | None when not any_enabled -> ()
  | None ->
      let captured = pointer_captured in
      let active = ref None in
      let last_detail = ref None in
      let release_capture = ref (fun () -> ()) in
      let cancel () =
        match !active, !last_detail with
        | Some _, Some detail ->
            active := None;
            last_detail := None;
            let release = !release_capture in
            release_capture := (fun () -> ());
            release ();
            emit renderer (PointerCancel (node, detail))
        | _ -> active := None
      in
      let emit_detail make_event event =
        let candidate = make_event event in
        if
          enabled_node renderer node
          && Store.event_admitted renderer node candidate
        then emit renderer candidate
      in
      let pointer_down =
        (fun event ->
           W.Element.setAttribute "data-lui-open-method"
             (Util.pointer_type event) dom_node;
           let detail = Util.pointer_detail_of event in
           if captured && detail.button = 0 && !active = None
              && Store.event_admitted renderer node (PointerDown (node, detail))
              && enabled_node renderer node then begin
             active := Some (Util.pointer_id event);
             last_detail := Some detail;
             W.Event.preventDefault event;
             W.Event.stopPropagation event;
             if W.Event.isTrusted event then begin
               let pointer_id = W.PointerEvent.pointerId (Util.as_pointer_event event) in
               W.Element.setPointerCapture
                 pointer_id dom_node;
               release_capture := (fun () ->
                 let id = Util.pointer_id event in
                 if has_pointer_capture dom_node id then
                   release_pointer_capture dom_node id)
             end
           end;
           emit_detail (fun _ -> PointerDown (node, detail)) event)
      in
      let pointer_up =
        (fun event ->
           if not captured || (Util.pointer_detail_of event).button <> 0 then
             emit_detail (fun event -> PointerUp (node, Util.pointer_detail_of event)) event
           else if !active = Some (Util.pointer_id event) then begin
             let detail = Util.pointer_detail_of event in
             active := None;
             last_detail := None;
             release_capture := (fun () -> ());
             W.Event.stopPropagation event;
             emit_detail (fun _ -> PointerUp (node, detail)) event
           end)
      in
      let pointer_move event =
        if captured && !active = Some (Util.pointer_id event) then begin
          let detail = Util.pointer_detail_of event in
          last_detail := Some detail;
          emit_detail (fun _ -> PointerMove (node, detail)) event
        end
      in
      let pointer_cancel event =
        if captured && !active = Some (Util.pointer_id event) then cancel ()
      in
      let lost_pointer_capture event =
        (* a reorder patch can disconnect and reinsert the capturing
           element inside one synchronous batch, and the browser drops
           capture on the removal even though the pointer never lifted.
           Defer the decision one microtask — the reinsertion has landed
           by then — and re-capture the still-active pointer instead of
           killing the gesture; only when the pointer is genuinely gone
           does this fall back to cancelling *)
        if captured && !active = Some (Util.pointer_id event) then begin
          let active_id = Util.pointer_id event in
          let capture_id = W.PointerEvent.pointerId (Util.as_pointer_event event) in
          queue_microtask (fun () ->
            if !active = Some active_id then begin
              (try
                 if not (has_pointer_capture dom_node active_id) then
                   W.Element.setPointerCapture capture_id dom_node
               with _ -> ());
              if not (has_pointer_capture dom_node active_id) then cancel ()
            end)
        end
      in
      let window =
        if captured then
          W.HtmlDocument.defaultView
            (W.Document.unsafeAsHtmlDocument renderer.web_document)
        else None
      in
      let blur _event = cancel () in
      let escape event =
        if captured && !active <> None && event_key event = "Escape" then begin
          W.Event.preventDefault event;
          W.Event.stopPropagation event;
          cancel ()
        end
      in
      let pointer_enter = emit_detail (fun _event -> PointerEnter node) in
      let pointer_leave = emit_detail (fun _event -> PointerLeave node) in
      let context_menu =
        (fun event ->
          if captured && (not pointer_context_menu || !active <> None) then begin
            W.Event.preventDefault event;
            W.Event.stopPropagation event
          end
          else if pointer_context_menu then begin
            let candidate = ContextMenuPress (node, Util.pointer_detail_of event) in
            if enabled_node renderer node
               && Store.true_property renderer node ContextMenuEnabled
               && Store.event_admitted renderer node candidate then begin
              W.Event.preventDefault event;
              W.Event.stopPropagation event;
              emit renderer candidate
            end
          end)
      in
      let click =
        (fun event ->
           if captured then begin
             W.Event.preventDefault event;
             W.Event.stopPropagation event
           end else
             emit_detail (fun event -> PressDetail (node, Util.pointer_detail_of event)) event)
      in
      let attach_click = pointer_enabled && not (press_detail_via_click kind) in
      let attach_context_menu = captured || pointer_context_menu in
      if pointer_enabled then begin
        W.Element.addEventListener "pointerdown" pointer_down dom_node;
        W.Element.addEventListener "pointerup" pointer_up dom_node;
        if captured then begin
          W.Element.addEventListener "pointermove" pointer_move dom_node;
          W.Element.addEventListener "pointercancel" pointer_cancel dom_node;
          W.Element.addEventListener "lostpointercapture" lost_pointer_capture dom_node;
          Option.iter (W.Window.addEventListener "blur" blur) window
          ; Option.iter (W.Window.addEventListener "keydown" escape) window
        end;
        W.Element.addEventListener "pointerenter" pointer_enter dom_node;
        W.Element.addEventListener "pointerleave" pointer_leave dom_node
      end;
      if attach_context_menu then
        W.Element.addEventListener "contextmenu" context_menu dom_node;
      if attach_click then
        W.Element.addEventListener "click" click dom_node;
      Hashtbl.replace renderer.web_pointer_cleanups node (binding, (fun () ->
          cancel ();
          if pointer_enabled then begin
            W.Element.removeEventListener "pointerdown" pointer_down dom_node;
            W.Element.removeEventListener "pointerup" pointer_up dom_node;
            if captured then begin
              W.Element.removeEventListener "pointermove" pointer_move dom_node;
              W.Element.removeEventListener "pointercancel" pointer_cancel dom_node;
              W.Element.removeEventListener "lostpointercapture" lost_pointer_capture dom_node;
              Option.iter (W.Window.removeEventListener "blur" blur) window
              ; Option.iter (W.Window.removeEventListener "keydown" escape) window
            end;
            W.Element.removeEventListener "pointerenter" pointer_enter dom_node;
            W.Element.removeEventListener "pointerleave" pointer_leave dom_node
          end;
          if attach_context_menu then
            W.Element.removeEventListener "contextmenu" context_menu dom_node;
          if attach_click then
            W.Element.removeEventListener "click" click dom_node))

let attach_pointer_events renderer node kind dom_node =
  sync_pointer_events renderer node kind dom_node

external queue_focus_check : (unit -> unit) -> unit = "queueMicrotask"
external focus_node_connected : Dom.element -> bool = "isConnected" [@@mel.get]

let release_focus_within renderer node =
  match Hashtbl.find_opt renderer.web_focus_within_observers node with
  | None -> ()
  | Some (_, dispose) ->
      Hashtbl.remove renderer.web_focus_within_observers node;
      dispose ()

let refresh_focus_within renderer node =
  Option.iter (fun (refresh, _) -> refresh ())
    (Hashtbl.find_opt renderer.web_focus_within_observers node)

let refresh_focus_within_subtree renderer node =
  let rec refresh node =
    refresh_focus_within renderer node;
    match Store.node renderer.web_store node with
    | None -> ()
    | Some current -> Lui_sequence.iter refresh current.retained_children
  in
  if Hashtbl.length renderer.web_focus_within_observers > 0 then refresh node

let sync_focus_within renderer node dom_node =
  if not (Store.true_property renderer node FocusWithinEnabled) then
    release_focus_within renderer node
  else if not (Hashtbl.mem renderer.web_focus_within_observers node) then begin
    let alive = ref true and pending = ref false and last = ref None in
    let rec interactive node =
      match Store.node renderer.web_store node with
      | None -> false
      | Some current ->
          enabled_node renderer node
          && not (Store.true_property renderer node Inert)
          && (match current.retained_parent with
              | None -> true
              | Some parent -> interactive parent)
    in
    let check () =
      pending := false;
      if !alive && Store.true_property renderer node FocusWithinEnabled then
        match Store.node renderer.web_store node with
        | Some current when Lazy.is_val current.platform_node
            && Lazy.force current.platform_node == dom_node ->
            let document = W.Document.unsafeAsHtmlDocument renderer.web_document in
            let within = focus_node_connected dom_node && interactive node
              && (match W.HtmlDocument.activeElement document with
                  | None -> false
                  | Some focused -> W.Element.contains (W.Element.asNode focused) dom_node)
            in
            if !last <> Some within then begin
              last := Some within;
              emit renderer (FocusWithinChanged (node, within))
            end
        | _ -> ()
    in
    let refresh () =
      if !alive && not !pending then begin
        pending := true;
        queue_focus_check check
      end
    in
    let listener _event = refresh () in
    W.Element.addEventListener "focusin" listener dom_node;
    W.Element.addEventListener "focusout" listener dom_node;
    Hashtbl.add renderer.web_focus_within_observers node
      (refresh, (fun () ->
        alive := false;
        W.Element.removeEventListener "focusin" listener dom_node;
        W.Element.removeEventListener "focusout" listener dom_node));
    refresh ()
  end

let attach_events renderer node kind dom_node =
  sync_focus_within renderer node dom_node;
  (* The context-menu host bundle is only worth wiring when the node
     actually has a ContextMenu child; later inserts re-check via
     apply_dom_op's structural ops. *)
  if kind <> ContextMenu then
    Lui_web_menu.sync_context_host_events renderer node dom_node;
  attach_pointer_events renderer node kind dom_node;
  if tree_row_kind kind then
    ignore
      (Lui_web_focus.attach_tree_item_events renderer node kind dom_node);
  if kind = Tree then
    ignore (Lui_web_focus.attach_tree_events renderer node dom_node);
  if kind = Toolbar then
    ignore (Lui_web_focus.attach_toolbar_events renderer node dom_node);
  match kind with
  | Link -> attach_link_events renderer node dom_node
  | Row | Box | Card | Text | TableCell | TimelineItem | FileImage | Column ->
      sync_press_navigation_events renderer node kind dom_node
  | Button | ToggleButton | Toggle ->
      attach_button_events renderer node kind dom_node
  | TextField | SecureField | Input | SearchField | Textarea ->
      attach_text_events renderer node kind dom_node
  | Select ->
      ignore (Lui_web_menu.attach_picker_trigger_events renderer node dom_node)
  | Combobox ->
      attach_text_events renderer node kind dom_node;
      ignore
        (Lui_web_menu.attach_picker_trigger_events renderer node
           (Util.child_element dom_node 1))
  | DropdownMenu ->
      ignore
        (Lui_web_menu.attach_dropdown_events renderer node
           (Util.child_element dom_node 0))
  | Popover ->
      ignore
        (Lui_web_menu.attach_popover_events renderer node
           (Util.child_element dom_node 0))
  | ContextMenu ->
      ignore (Lui_web_menu.attach_context_menu_events renderer node dom_node)
  | Dialog | Sheet ->
      ignore (Lui_web_overlay.attach_modal_events renderer node dom_node)
  | Image -> attach_load_event renderer node dom_node
  | MenuItem | MenuTrigger ->
      ignore (Lui_web_menu.attach_picker_press_event renderer node dom_node);
      W.Element.addEventListener "focusin"
        (fun _event ->
           W.Element.setAttribute "data-highlighted" "" dom_node)
        dom_node;
      W.Element.addEventListener "focusout"
        (fun _event -> W.Element.removeAttribute "data-highlighted" dom_node)
        dom_node
  | ListItem ->
      attach_button_events renderer node kind dom_node;
      attach_list_item_events renderer node dom_node
  | Checkbox | SwitchControl ->
      attach_toggle_event renderer node kind dom_node
  | Radio -> attach_radio_event renderer node dom_node
  | Slider -> attach_slider_event renderer node dom_node
  | NumberStepper -> attach_number_stepper_event renderer node dom_node
  | Split -> ignore (Lui_web_split.attach_split_events renderer node dom_node)
  | Tabs | ButtonGroup | ToggleGroup | Breadcrumb | Pagination ->
      ignore (Lui_web_focus.attach_horizontal_focus renderer node kind dom_node)
  | Accordion -> attach_accordion_event renderer node dom_node
  | _ -> ()

let attach_events_bang = attach_events
let attach_pointer_events_bang = attach_pointer_events
let emit_press_detail_bang = emit_press_detail
let attach_text_events_bang = attach_text_events
let attach_toggle_event_bang = attach_toggle_event
let attach_radio_event_bang = attach_radio_event
let attach_slider_event_bang = attach_slider_event
let attach_number_stepper_event_bang = attach_number_stepper_event
let attach_list_item_events_bang = attach_list_item_events
let attach_accordion_event_bang = attach_accordion_event
let attach_button_events_bang = attach_button_events
