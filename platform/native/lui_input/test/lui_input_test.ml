(* Unit tests for the platform-neutral interaction machines. Each
   machine is a pure transition: a state goes in with a snapshot of
   the store (and, where geometry matters, the rect table and text
   hooks) and a next state plus intents comes out. The composer in
   Lui_window.Ui performs the intents; these tests pin the machine
   semantics on their own — the split's whole point is that they do
   not need a window. *)

open Lui_scene
open Lui_protocol

let store_of ops =
  let s = Lui_store.create () in
  Lui_store.apply_batch s { generation = 1; ops };
  s

let rects_of l =
  let t = Lui_query.Rects.create () in
  List.iter (fun (id, r) -> Hashtbl.replace t id r) l;
  t

(* root 1 → column 2 → text-field 4 ("hello"), list 5 → items
   6,7,8; dialog 9 → button 10 mounts on demand *)
let base_ops =
  [ CreateNode (1, Root);
    CreateNode (2, Column);
    CreateNode (4, TextField);
    CreateNode (5, ListContainer);
    CreateNode (6, ListItem);
    CreateNode (7, ListItem);
    CreateNode (8, ListItem);
    InsertChild (1, 2, 0);
    InsertChild (2, 4, 0);
    InsertChild (2, 5, 1);
    InsertChild (5, 6, 0);
    InsertChild (5, 7, 1);
    InsertChild (5, 8, 2);
    SetProp (4, TextValue, StringValue "hello");
    SetProp (6, TextValue, StringValue "apple");
    SetProp (7, TextValue, StringValue "banana");
    SetProp (8, TextValue, StringValue "cherry") ]

let dialog_ops =
  [ CreateNode (9, Dialog);
    CreateNode (10, Button);
    InsertChild (1, 9, 1);
    InsertChild (9, 10, 0) ]

let base_store () = store_of (base_ops @ dialog_ops)
let hooks = Lui_query.default_hooks
let none = Lui_input.mods_none

(* ---------- Lui_focus ---------- *)

let test_focus_step () =
  let store = store_of base_ops in
  (* 4 (text-field) is the only focusable here — buttons alone do
     not count without activation props? activatable kinds do. *)
  let st = Lui_focus.initial in
  let n = Lui_focus.step store ~scope:None ~cur:0 ~dir:1 in
  Alcotest.(check bool) "a focusable exists" true (n <> 0);
  (* modal scope: nothing inside dialog 9 except button 10 — but
     the dialog is not in base_ops' store; scope on subtree 2 *)
  let n2 =
    Lui_focus.step store ~scope:(Some 2) ~cur:0 ~dir:1
  in
  Alcotest.(check bool) "in-scope focusable" true (n2 <> 0);
  ignore st

let test_focus_step_from_disabled_position () =
  let store = store_of
    [ CreateNode (1, Root); CreateNode (2, Button); CreateNode (3, Button);
      CreateNode (4, Button); InsertChild (1, 2, 0); InsertChild (1, 3, 1);
      InsertChild (1, 4, 2); SetProp (3, Enabled, BoolValue false);
      SetProp (3, DataAttrs, StringValue (data_attrs_encode [ "tabindex", "-1" ])) ] in
  Alcotest.(check int) "forward keeps the disabled position" 4
    (Lui_focus.step store ~scope:None ~cur:3 ~dir:1);
  Alcotest.(check int) "backward keeps the disabled position" 2
    (Lui_focus.step store ~scope:None ~cur:3 ~dir:(-1))

let test_pointer_control_focus () =
  List.iter (fun kind ->
    let store=store_of [CreateNode (1,Root);CreateNode (2,Button);CreateNode (3,kind);
      CreateNode (4,Text);InsertChild (1,2,0);InsertChild (2,3,0);InsertChild (3,4,0)] in
    if kind=ListItem then Lui_store.apply_op store (SetProp (3,PressEnabled,BoolValue true));
    Alcotest.(check (option int)) "caption press focuses its nearest control" (Some 3)
      (Lui_query.focus_target store [4;3;2;1]);
    Alcotest.(check bool) "pointer controls also participate in keyboard focus" true
      (List.mem 3 (Lui_focus.focusables store ~scope:None));
    Lui_store.apply_op store (SetProp (3,Enabled,BoolValue false));
    Alcotest.(check (option int)) "disabled controls swallow focus without falling through" None
      (Lui_query.focus_target store [4;3;2;1]))
    [Button;ToggleButton;Toggle;Checkbox;Radio;SwitchControl;Slider;NumberStepper;
     Select;Combobox;MenuItem;MenuTrigger;Link;ListItem;BottomTab]

let test_link_actions () =
  Alcotest.(check bool) "Link admits a custom action" true
    (Lui_protocol.property_supported Link PressEnabled);
  let store=store_of [CreateNode (1,Root);CreateNode (2,Link);InsertChild (1,2,0);
    SetProp (2,UrlValue,StringValue "https://example.test/topic");
    SetProp (2,PressEnabled,BoolValue true)] in
  Alcotest.(check bool) "Link pointer activation emits its action" true
    (Lui_query.primary_press store 2=[`Dispatch (Press 2)]);
  let _,enter=Lui_gesture.control_key store Lui_gesture.initial ~node:2
    ~key:Lui_input.Return ~mods:none in
  Alcotest.(check bool) "Link Return activates once" true (enter=[`Dispatch (Press 2)]);
  let _,space=Lui_gesture.control_key store Lui_gesture.initial ~node:2
    ~key:Lui_input.Space ~mods:none in
  Alcotest.(check bool) "Link Space keeps page navigation semantics" true (space=[]);
  Lui_store.apply_op store (SetProp (2,Enabled,BoolValue false));
  Alcotest.(check bool) "Disabled Link activation stays blocked" true
    (Lui_query.primary_press store 2=[]);
  Lui_store.apply_op store (SetProp (2,Enabled,BoolValue true));
  Lui_store.apply_op store (RemoveProp (2,PressEnabled));
  Alcotest.(check bool) "Removing the action restores a URL-only Link" true
    (Lui_query.primary_press store 2=[])

let test_focus_dead () =
  let store = store_of base_ops in
  let st = Lui_focus.set Lui_focus.initial ~id:4 ~kbd:false in
  Alcotest.(check int) "focused" 4 (Lui_focus.focused st);
  let acts = Lui_focus.sync_dead store st in
  Alcotest.(check int) "live node: no intents" 0 (List.length acts);
  (* drop the node *)
  Lui_store.apply_op store (DropNode 4);
  match Lui_focus.sync_dead store st with
  | [ `Focus (0, false) ] -> ()
  | _ -> Alcotest.fail "expected a clear-focus intent"

let test_inert_subtree () =
  let store = store_of
    [ CreateNode (1, Column); CreateNode (2, Box); CreateNode (3, Box); CreateNode (6, Button);
      CreateNode (4, TextField); CreateNode (5, Button);
      InsertChild (1,2,0); InsertChild (2,3,0); InsertChild (3,6,0); InsertChild (2,4,1);
      InsertChild (1,5,1); SetProp (6,TextValue,StringValue "Hidden action");
      SetProp (6,PointerEnabled,BoolValue true);
      SetProp (4,Autofocus,BoolValue true);
      SetProp (4,AppearEnabled,BoolValue true);
      SetProp (2,Inert,BoolValue true);
      SetProp (3,Inert,BoolValue false) ] in
  let failures = ref [] in
  let expect label value = if not value then failures := label :: !failures in
  expect "inert descendants leave Tab order"
    (Lui_focus.focusables store ~scope:None = [5]);
  expect "inert descendants cannot autofocus"
    (snd (Lui_focus.scan_autofocus store Lui_focus.initial ~scope:0) = None);
  let focused = Lui_focus.set Lui_focus.initial ~id:4 ~kbd:false in
  expect "making the focused subtree inert releases focus"
    (Lui_focus.sync_dead store focused = [`Focus (0,false)]);
  expect "inert descendants reject user events"
    (not (Lui_query.event_supported store 6 (Press 6))
     && not (Lui_query.event_supported store 4 (TextChanged (4,"x"))));
  expect "inert preserves mount lifecycle events"
    (Lui_query.event_supported store 4 (Appear 4));
  let mask = Lui_store.mask_of_prop "inert" in
  expect "inert changes input and semantics without relayout"
    (Lui_store.mask_has mask Lui_store.d_input
     && Lui_store.mask_has mask Lui_store.d_semantics
     && not (Lui_store.mask_has mask Lui_store.d_layout));
  let rects = rects_of [1,rect 0. 0. 200. 100.; 2,rect 0. 0. 100. 100.;
    3,rect 0. 0. 100. 40.; 6,rect 0. 0. 100. 40.; 4,rect 0. 40. 100. 40.; 5,rect 100. 0. 100. 40.] in
  expect "inert descendants cannot opt back into pointer hits"
    (not (List.mem 6 (Lui_query.hit_path store rects ~x:20. ~y:20.)));
  Lui_store.apply_op store (RemoveProp (2,Inert));
  expect "removing inert restores the same controls"
    (Lui_focus.focusables store ~scope:None = [6;4;5]
     && Lui_query.event_supported store 6 (Press 6));
  List.iter prerr_endline (List.rev !failures);
  Alcotest.(check (list string)) "inert interaction contract" [] (List.rev !failures)

let test_inert_overlay () =
  let store = store_of
    [CreateNode (1,Column); CreateNode (2,Box); CreateNode (3,Dialog);
     CreateNode (4,Button); InsertChild (1,2,0); InsertChild (2,3,0);
     InsertChild (3,4,0); SetProp (2,Inert,BoolValue true);
     SetProp (4,PointerEnabled,BoolValue true)] in
  Alcotest.(check (option (triple int bool bool)))
    "inert modal cannot capture the active interaction scope" None
    (Lui_overlay.top_scan store ~open_menu:0)

(* ---------- Lui_overlay: the modal focus scope (C3) ---------- *)

let test_modal_clears_background_focus () =
  let store = store_of base_ops in
  let ov = ref Lui_overlay.initial in
  (* no overlay yet *)
  let st, acts = Lui_overlay.sync store !ov ~focused:4 ~kbd:false ~keyboard:false in
  ov := st;
  Alcotest.(check int) "no overlay acts" 0 (List.length acts);
  Alcotest.(check int) "top" 0 (Lui_overlay.top !ov);
  (* mount the dialog while the text-field holds focus *)
  Lui_store.apply_batch store
    { generation = 2; ops = dialog_ops };
  let st, acts = Lui_overlay.sync store !ov ~focused:4 ~kbd:false ~keyboard:false in
  ov := st;
  Alcotest.(check int) "modal on top" 9 (Lui_overlay.top !ov);
  (* the machine must ask the driver to clear focus and drop any
     static selection *)
  (match acts with
   | [ `Clear_selection; `Focus (0, false) ] -> ()
   | _ -> Alcotest.fail "expected clear-selection + clear-focus");
  Alcotest.(check int) "saved focus" 4 (Lui_overlay.saved_focus !ov);
  (* dialog disappears — focus restores *)
  Lui_store.apply_op store (DropNode 9);
  let st, acts = Lui_overlay.sync store !ov ~focused:0 ~kbd:false ~keyboard:false in
  ov := st;
  (match acts with
   | [ `Focus (4, false) ] -> ()
   | _ -> Alcotest.fail "expected restore-focus intent");
  Alcotest.(check int) "save slot reset" 0
    (Lui_overlay.saved_focus !ov)

let test_portaled_modal_popover () =
  let store = base_store () in
  let state, _ =
    Lui_overlay.sync store Lui_overlay.initial ~focused:10 ~kbd:true ~keyboard:true
  in
  Lui_store.apply_batch store { generation = 2; ops =
    [ CreateNode (13, Popover);
      SetProp (13, DataAttrs, StringValue (data_attrs_encode
        [ "data-overlay-layer", "true" ]));
      CreateNode (11, Popover);
      SetProp (11, DataAttrs, StringValue (data_attrs_encode
        [ "data-overlay-modal", "true" ]));
      CreateNode (12, Button);
      InsertChild (1, 13, 1);
      InsertChild (13, 11, 0);
      InsertChild (11, 12, 0) ] };
  let viewport = rect 0. 0. 320. 240. in
  let painted = ref [] in
  let placement = Lui_paint.placement_of_rect viewport in
  Lui_paint.walk ~scale:1. ~viewport store ~layout:(fun _ -> placement)
    ~enter:(fun () frame ->
      if frame.Lui_paint.f_id = 9 || frame.f_id = 11 then
        painted := frame.f_id :: !painted;
      { Lui_paint.b_ctx = (); b_down = true; b_emit = false })
    ~ghost_enter:(fun () _ _ -> ()) ~leave:(fun () _ -> ()) ();
  Alcotest.(check (list int)) "confirmation paints above the dialog"
    [ 9; 11 ] (List.rev !painted);
  let state, _ =
    Lui_overlay.sync store state ~focused:10 ~kbd:true ~keyboard:true
  in
  Alcotest.(check (option int)) "confirmation owns modal scope"
    (Some 11) (Lui_overlay.modal_scope store state);
  (match Lui_overlay.press store state [ 12; 11; 13; 1 ] with
   | _, `Proceed [] -> ()
   | _ -> Alcotest.fail "press inside the frontmost confirmation must proceed");
  (match Lui_overlay.press store state [ 10; 9; 1 ] with
   | _, `Swallow [] -> ()
   | _ -> Alcotest.fail "outside press must leave the confirmation open");
  (match Lui_overlay.escape store state with
   | _, `Dismissed 11 -> ()
   | _ -> Alcotest.fail "Escape must dismiss the confirmation first");
  Lui_store.apply_op store (DropNode 11);
  let _, actions =
    Lui_overlay.sync store state ~focused:0 ~kbd:true ~keyboard:true
  in
  Alcotest.(check bool) "restore the initiating dialog control" true
    (List.mem (`Focus (10, false)) actions)

let test_modal_replaces_menu () =
  let store = store_of (base_ops @
    [ CreateNode (11, Popover);
      SetProp (11, RoleValue, StringValue "menu");
      CreateNode (12, MenuItem);
      InsertChild (1, 11, 1);
      InsertChild (11, 12, 0) ]) in
  let state, _ =
    Lui_overlay.sync store Lui_overlay.initial ~focused:4 ~kbd:true ~keyboard:true
  in
  Lui_store.apply_batch store { generation = 2; ops = DropNode 11 :: dialog_ops };
  let state, entry =
    Lui_overlay.sync store state ~focused:0 ~kbd:true ~keyboard:true
  in
  Alcotest.(check bool) "opener cannot take focus while the dialog is open" false
    (List.exists (function `Focus (4, _) -> true | _ -> false) entry);
  Lui_store.apply_op store (DropNode 9);
  let _, exit =
    Lui_overlay.sync store state ~focused:0 ~kbd:true ~keyboard:true
  in
  Alcotest.(check bool) "dismissing the dialog restores the menu opener" true
    (List.exists (function `Focus (4, _) -> true | _ -> false) exit)


let test_modal_press_swallow_and_dismiss () =
  let store = base_store () in
  (* modal dialog: a press outside its subtree is swallowed *)
  (match Lui_overlay.press store Lui_overlay.initial [ 4; 2; 1 ] with
   | _, `Swallow [] -> ()
   | _ -> Alcotest.fail "modal should swallow an outside press");
  (match Lui_overlay.press store Lui_overlay.initial [ 10; 9; 1 ] with
   | _, `Proceed [] -> ()
   | _ -> Alcotest.fail "inside press proceeds quietly");
  (* a light-dismissible overlay emits Dismiss on an outside press *)
  Lui_store.apply_op store (DropNode 9);
  Lui_store.apply_batch store
    { generation = 3;
      ops =
        [ CreateNode (11, Popover);
          InsertChild (1, 11, 1) ] };
  (match Lui_overlay.press store Lui_overlay.initial [ 4; 2; 1 ] with
   | _, `Proceed [ `Dispatch (Dismiss 11) ] -> ()
   | _ -> Alcotest.fail "popover should light-dismiss");
  Lui_store.apply_batch store {generation=4;ops=
    [DropNode 11;CreateNode (12,ButtonGroup);CreateNode (13,Button);
     CreateNode (14,Text);CreateNode (15,Popover);
     InsertChild (1,12,1);InsertChild (12,13,0);InsertChild (13,14,0);
     InsertChild (12,15,1);SetProp (15,AnchorValue,StringValue "below")]};
  (match Lui_overlay.press store Lui_overlay.initial [14;13;12;1] with
   | _, `Proceed [] -> ()
   | _ -> Alcotest.fail "an anchored popover must let its trigger toggle without dismissing first");
  (match Lui_overlay.press store Lui_overlay.initial [4;2;1] with
   | _, `Proceed [`Dispatch (Dismiss 15)] -> ()
   | _ -> Alcotest.fail "a different owner must still light-dismiss the popover");
  Lui_store.apply_op store (SetProp (15,PopupX,FloatValue 0.));
  (match Lui_overlay.press store Lui_overlay.initial [14;13;12;1] with
   | _, `Proceed [`Dispatch (Dismiss 15)] -> ()
   | _ -> Alcotest.fail "a coordinate-positioned popover has no trigger owner");
  Lui_store.apply_op store (RemoveProp (15,PopupX));
  Lui_store.apply_op store (RemoveProp (15,AnchorValue));
  (match Lui_overlay.press store Lui_overlay.initial [14;13;12;1] with
   | _, `Proceed [`Dispatch (Dismiss 15)] -> ()
   | _ -> Alcotest.fail "an unanchored popover must retain outside dismissal")

let test_escape_peels () =
  let store = base_store () in
  let st, res = Lui_overlay.escape store Lui_overlay.initial in
  (match res with
   | `Dismissed 9 -> ()
   | _ -> Alcotest.fail "dialog dismisses on Escape");
  ignore st;
  Lui_store.apply_op store (DropNode 9);
  let _, res = Lui_overlay.escape store Lui_overlay.initial in
  (match res with
   | `Pass -> ()
   | _ -> Alcotest.fail "no overlay: Escape falls through")

(* ---------- Lui_gesture: list nav inside the modal scope ---------- *)

let test_list_nav () =
  let store = store_of base_ops in
  let st =
    Lui_gesture.note_list_context store Lui_gesture.initial
      ~path:[ 6; 5; 2; 1 ]
  in
  Alcotest.(check int) "pressed item highlights" 6
    (Lui_gesture.hl st);
  let st, _ =
    Lui_gesture.move_hl store st ~scope:0 1
  in
  Alcotest.(check int) "down" 7 (Lui_gesture.hl st);
  let items = Lui_gesture.list_items store st ~scope:0 in
  Alcotest.(check int) "items" 3 (List.length items)

let test_list_modal_scope () =
  let store = base_store () in
  let st =
    Lui_gesture.note_list_context store Lui_gesture.initial
      ~path:[ 6; 5; 2; 1 ]
  in
  (* the list sits outside the dialog: scope 9 hides it *)
  let items = Lui_gesture.list_items store st ~scope:9 in
  Alcotest.(check int) "outside-scope list is dead" 0
    (List.length items);
  let st', acts =
    Lui_gesture.list_key store st ~scope:9
      ~content_rect:(fun _ -> Lui_scene.rect 0. 0. 100. 100.)
      ~key:Lui_input.Arrow_down ~mods:none
  in
  Alcotest.(check int) "no highlight move outside scope" 6
    (Lui_gesture.hl st');
  Alcotest.(check int) "no acts outside scope" 0
    (List.length acts)

(* ---------- Lui_text_input: edits, undo, caret ops ---------- *)

let test_text_session () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"hello"
  in
  Alcotest.(check int) "caret at end" 5 (Lui_text_input.caret st);
  let st, acts = Lui_text_input.splice st "!" in
  Alcotest.(check string) "shadow" "hello!" (Lui_text_input.text st);
  (match acts with
   | `Dispatch (TextChanged (4, "hello!")) :: _ -> ()
   | _ -> Alcotest.fail "expected TextChanged dispatch");
  (* mirror follows *)
  Alcotest.(check bool) "mirror emitted" true
    (List.exists
       (function `Mirror_text (4, "hello!") -> true | _ -> false)
       acts);
  ignore store

let test_read_only_accepts_edits () =
  let store =
    store_of
      [ CreateNode (1, TextField);
        SetProp (1, TextValue, StringValue "ref");
        SetProp (1, ReadOnly, BoolValue true) ]
  in
  Alcotest.(check bool) "editable for focus" true
    (Lui_text_input.editable store 1);
  Alcotest.(check bool) "rejects edits" false
    (Lui_text_input.accepts_edits store 1);
  let st = Lui_text_input.attach Lui_text_input.initial ~node:1 ~text:"ref" in
  let st, acts = Lui_text_input.feed_ime store st (`Commit "x") in
  Alcotest.(check string) "commit ignored" "ref" (Lui_text_input.text st);
  Alcotest.(check bool) "no TextChanged" true
    (not
       (List.exists
          (function `Dispatch (TextChanged _) -> true | _ -> false)
          acts));
  let rects = rects_of [ 1, rect 0. 0. 100. 20. ] in
  let st, _ =
    Lui_text_input.key hooks store rects st ~k:Lui_input.Backspace
      ~mods:none ~prim:false ~cocoa:false
  in
  Alcotest.(check string) "backspace ignored" "ref" (Lui_text_input.text st);
  let st, _ =
    Lui_text_input.key hooks store rects st ~k:Lui_input.Arrow_left
      ~mods:none ~prim:false ~cocoa:false
  in
  Alcotest.(check int) "navigation kept" 2 (Lui_text_input.caret st)

let test_unchanged_committed_replacement () =
  let store = base_store () in
  let initial = Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"hello" in
  let selected, _ = Lui_text_input.select_all store initial in
  let next, actions =
    Lui_text_input.replace_committed store selected { Lui_ime.start = 0; stop = 5 } "hello" in
  Alcotest.(check int) "selection collapses" 5 (Lui_text_input.sel_lo next);
  Alcotest.(check bool) "repaint without TextChanged" true
    (List.mem `Repaint actions
     && not (List.exists (function `Dispatch (TextChanged _) -> true | _ -> false) actions))

let test_text_selection_event () =
  let store = store_of [ CreateNode (1, Textarea); SetProp (1, TextValue, StringValue "hello"); SetProp (1, SelectionEnabled, BoolValue true) ] in
  let rects = rects_of [ 1, rect 0. 0. 100. 40. ] in
  let st = Lui_text_input.attach Lui_text_input.initial ~node:1 ~text:"hello" in
  let st, acts =
    Lui_text_input.key hooks store rects st ~k:Lui_input.Arrow_left
      ~mods:{ none with shift = true } ~prim:false ~cocoa:false
  in
  Alcotest.(check int) "caret" 4 (Lui_text_input.caret st);
  Alcotest.(check int) "anchor" 5 (Lui_text_input.anchor st);
  match acts with
  | [ `Repaint; `Dispatch (SelectionChanged (1, 5, 4)) ] -> ()
  | _ -> Alcotest.fail "expected selection dispatch"


let test_text_edit_event () =
  let store = store_of [ CreateNode (1, Textarea); SetProp (1, TextValue, StringValue "hello"); SetProp (1, EditEnabled, BoolValue true) ] in
  let st = Lui_text_input.attach Lui_text_input.initial ~node:1 ~text:"hello" in
  let _, acts = Lui_text_input.insert store st "!" in
  match acts with
  | [ `Dispatch (TextEdit (1, 5, 5, "!"));
      `Dispatch (TextChanged (1, "hello!"));
      `Mirror_text (1, "hello!");
      `Repaint ] -> ()
  | _ -> Alcotest.fail "expected precise edit before text change"

let test_text_navigation () =
  List.iter (fun kind ->
    let store = store_of [CreateNode (1,kind);
      SetProp (1,TextValue,StringValue "first\nsecond");
      SetProp (1,NavigateEnabled,BoolValue true)] in
    let rects = rects_of [1,rect 0. 0. 200. 60.] in
    let st = Lui_text_input.attach Lui_text_input.initial ~node:1 ~text:"first\nsecond" in
    let run st mods key = Lui_text_input.key hooks store rects st ~k:key ~mods ~prim:false ~cocoa:false in
    List.iter (fun (key,event) ->
      let next,actions = run st none key in
      Alcotest.(check bool) "navigation dispatches without editing" true
        (actions = [`Dispatch event] && next = st))
      [Lui_input.Arrow_up,NavigatePrevious 1;Lui_input.Arrow_down,NavigateNext 1];
    List.iter (fun mods ->
      let _,actions = run st mods Lui_input.Arrow_up in
      Alcotest.(check bool) "modified arrows retain caret semantics" false
        (List.exists (function `Dispatch (NavigatePrevious _ | NavigateNext _) -> true | _ -> false) actions))
      [{none with shift=true};{none with ctrl=true};{none with meta=true};{none with alt=true}];
    let composing,_ = Lui_text_input.feed_ime store st (`Editing ("candidate",0,0)) in
    let _,actions = run composing none Lui_input.Arrow_down in
    Alcotest.(check bool) "composition owns navigation keys" false
      (List.exists (function `Dispatch (NavigatePrevious _ | NavigateNext _) -> true | _ -> false) actions);
    Lui_store.apply_op store (RemoveProp (1,NavigateEnabled));
    let next,actions = run st none Lui_input.Arrow_up in
    Alcotest.(check bool) "unregistered arrows move the caret" true
      (Lui_text_input.caret next <> Lui_text_input.caret st
       && List.mem `Repaint actions);
    Alcotest.(check bool) "unregistered navigation is rejected" false
      (Lui_query.event_supported store 1 (NavigateNext 1));
    Lui_store.apply_op store (SetProp (1,NavigateEnabled,BoolValue true));
    Lui_store.apply_op store (SetProp (1,Enabled,BoolValue false));
    let _,actions = run st none Lui_input.Arrow_down in
    Alcotest.(check bool) "disabled controls cannot navigate" false
      (List.exists (function `Dispatch (NavigatePrevious _ | NavigateNext _) -> true | _ -> false) actions))
    [TextField;SecureField;Input;SearchField;Textarea]

let test_textarea_enter_navigation_key () =
  let store = store_of
    [ CreateNode (1, Textarea);
      SetProp (1, TextValue, StringValue "first");
      SetProp (1, NavigationKeyEnabled, BoolValue true);
      SetProp (1, SubmitEnabled, BoolValue true) ]
  in
  let rects = rects_of [ 1, rect 0. 0. 200. 60. ] in
  let st = Lui_text_input.attach Lui_text_input.initial ~node:1 ~text:"first" in
  let run mods key = Lui_text_input.key hooks store rects st ~k:key ~mods ~prim:false ~cocoa:false in
  let shift = { none with Lui_input.shift = true } in
  let next, actions = run shift Lui_input.Return in
  Alcotest.(check bool) "opted-in shift enter dispatches navigation key" true
    (actions = [ `Dispatch (NavigationKey (1, "Enter", true)) ] && next = st);
  let next, actions = run none Lui_input.Return in
  Alcotest.(check bool) "plain enter inserts a textarea newline" true
    (actions =
       [ `Dispatch (TextChanged (1, "first\n"));
         `Mirror_text (1, "first\n");
         `Repaint ]
     && Lui_text_input.text next = "first\n");
  let _, actions = run none Lui_input.Arrow_up in
  Alcotest.(check bool) "navigation-key opt-in alone keeps arrow editing local" true
    (not (List.exists (function `Dispatch _ -> true | _ -> false) actions));
  let ctrl_shift = { shift with Lui_input.ctrl = true } in
  let _, actions = run ctrl_shift Lui_input.Return in
  Alcotest.(check bool) "ctrl enter retains submit semantics" true
    (actions = [ `Dispatch (Submit 1) ]);
  Lui_store.apply_op store (RemoveProp (1, NavigationKeyEnabled));
  let next, actions = run shift Lui_input.Return in
  Alcotest.(check bool) "unregistered shift enter falls back to newline editing" true
    (actions =
       [ `Dispatch (TextChanged (1, "first\n"));
         `Mirror_text (1, "first\n");
         `Repaint ]
     && Lui_text_input.text next = "first\n")

let test_scroll_anchor_alignment () =
  List.iter (fun scale ->
    let store = store_of [CreateNode (1,ListContainer);CreateNode (2,ListItem);
      InsertChild (1,2,0)] in
    let aligned ~offset ~top ~height anchor =
      let env = Lui_scroll.{content_rect=(fun id ->
        if id=1 then rect 0. 0. 100. (100. *. scale)
        else rect 0. (top *. scale) 100. (height *. scale));rects_epoch=0;vlist=None} in
      let state,_ = Lui_scroll.set_cap Lui_scroll.initial Lui_scroll.Y 1 (500. *. scale) in
      let state,_ = Lui_scroll.set_offset env store state Lui_scroll.Y 1 (offset *. scale) in
      let state,_ = Lui_scroll.scroll_align env store state 1 2 anchor in
      Lui_scroll.offset state Lui_scroll.Y 1 /. scale in
    List.iter (fun (label,offset,top,height,anchor,expected) ->
      Alcotest.(check (float 0.001)) label expected (aligned ~offset ~top ~height anchor))
      ["visible row stays still",50.,60.,20.,"nearest",50.;
       "reveal above",50.,20.,20.,"nearest",20.;
       "reveal below",50.,140.,30.,"nearest",70.;
       "explicit top aligns",50.,60.,20.,"top",60.;
       "center aligns",50.,160.,20.,"center",120.;
       "bottom aligns",50.,160.,20.,"bottom",80.]) [1.;2.]

let test_text_undo () =
  let store =
    store_of (base_ops @ [ SetProp (4, SelectionEnabled, BoolValue true); SetProp (4, EditEnabled, BoolValue true) ])
  in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"ab"
  in
  let st, _ = Lui_text_input.splice ~store st "c" in
  let st, undo_actions = Lui_text_input.undo store st ~shift:false in
  Alcotest.(check string) "undo restores" "ab"
    (Lui_text_input.text st);
  Alcotest.(check bool) "undo reports precise edit" true
    (List.mem (`Dispatch (TextEdit (4, 2, 3, ""))) undo_actions);
  Alcotest.(check bool) "undo reports selection" true
    (List.mem (`Dispatch (SelectionChanged (4, 2, 2))) undo_actions);
  let st, redo_actions = Lui_text_input.undo store st ~shift:true in
  Alcotest.(check string) "redo replays" "abc"
    (Lui_text_input.text st);
  Alcotest.(check bool) "redo reports precise edit" true
    (List.mem (`Dispatch (TextEdit (4, 2, 2, "c"))) redo_actions);
  Alcotest.(check bool) "redo reports selection" true
    (List.mem (`Dispatch (SelectionChanged (4, 3, 3))) redo_actions)

let test_text_padding_hit () =
  List.iter
    (fun scale ->
      let store =
        store_of
          [
            CreateNode (1, SearchField);
            SetProp (1, PaddingHorizontal, IntValue 10);
            SetProp (1, PaddingVertical, IntValue 6);
            SetProp (1, PaddingLeft, IntValue 28);
            SetProp (1, PaddingRight, IntValue 8);
            SetProp (1, PaddingTop, IntValue 3);
            SetProp (1, PaddingBottom, IntValue 9);
          ]
      in
      let rects =
        rects_of
          [
            ( 1,
              rect (10. *. scale) (20. *. scale) (200. *. scale) (40. *. scale)
            );
          ]
      in
      let hooks =
        {
          hooks with
          Lui_query.scale;
          measure =
            (fun _ _ text ->
              (float (String.length text * 8) *. scale, 16. *. scale));
        }
      in
      List.iter
        (fun (x, expected) ->
          let got =
            Lui_query.offset_at_point hooks store rects 1
              ~x:((10. +. x) *. scale)
              ~y:(28. *. scale) "hello"
          in
          Alcotest.(check int)
            "click maps through the leading inset" expected got)
        [ (12., 0); (28., 0); (36., 1); (44., 2); (68., 5) ];
      let got =
        Lui_query.offset_at_point hooks store rects 1 ~x:(38. *. scale)
          ~y:(39.5 *. scale) "a\nb"
      in
      Alcotest.(check int) "multiline hit uses the top inset" 2 got)
    [ 1.; 2. ]

(* The caret-ops hook (C7): horizontal moves and Backspace/Delete
   consult the engine's grapheme model; without it the codepoint
   fallback stands. *)
let test_text_caret_ops () =
  let store = store_of base_ops in
  let seen = ref [] in
  let ops =
    { Lui_query.c_before = (fun i -> seen := `B i :: !seen; i - 2);
      c_after = (fun i -> seen := `A i :: !seen; i + 2);
      c_up = (fun i -> i);
      c_down = (fun i -> i);
      c_rect = (fun _ -> (0., 0., 0.)) }
  in
  let hooks' =
    { hooks with
      Lui_query.caret_ops =
        Some (fun _s _id _t ~lw:_ ~lh:_ -> ops) }
  in
  let rects = rects_of [ (4, rect 0. 0. 100. 20.) ] in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"hello"
  in
  let st, _ =
    Lui_text_input.key hooks' store rects st ~k:Lui_input.Arrow_left
      ~mods:none ~prim:false ~cocoa:false
  in
  Alcotest.(check int) "engine step back" 3
    (Lui_text_input.caret st);
  Alcotest.(check bool) "op consulted" true (!seen <> []);
  (* the fallback path with no engine steps one codepoint *)
  let st, _ =
    Lui_text_input.key hooks store rects st ~k:Lui_input.Arrow_left
      ~mods:none ~prim:false ~cocoa:false
  in
  Alcotest.(check int) "codepoint step" 2 (Lui_text_input.caret st)

let test_text_ime_commit () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  (* a composition's commit lands through the normal splice path *)
  let st, _acts =
    Lui_text_input.feed_ime store st
      (`Editing ("に", 0, 2))
  in
  Alcotest.(check string) "marked" "に" (Lui_text_input.marked st);
  let st, _acts2 =
    Lui_text_input.feed_ime store st (`Commit "に")
  in
  Alcotest.(check string) "committed" "xに" (Lui_text_input.text st);
  Alcotest.(check bool) "not composing" false
    (Lui_text_input.composing st)

(* ---------- P1-2: the session revision protocol ---------- *)

(* Rapid typing: every local edit mirrors into the prop instantly,
   so the model echo Acks without ever rolling the shadow back —
   local typing never waits on the round trip. *)
let test_revision_rapid_typing () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let st, _ = Lui_text_input.splice st "a" in
  Alcotest.(check int) "local rev" 1
    (Lui_text_input.local_revision st);
  (* the app's echo of the mirrored prop arrives — an Ack *)
  let st, acts =
    Lui_text_input.sync_model store st ~model_text:"xa"
  in
  Alcotest.(check bool) "ack response" true
    (Lui_text_input.model_response st = `Ack);
  Alcotest.(check int) "no repaint churn" 0 (List.length acts);
  Alcotest.(check string) "shadow intact" "xa"
    (Lui_text_input.text st);
  (* type ahead before the next frame — still intact *)
  let st, _ = Lui_text_input.splice st "b" in
  let st, _ =
    Lui_text_input.sync_model store st ~model_text:"xab"
  in
  Alcotest.(check string) "rapid typing stable" "xab"
    (Lui_text_input.text st)

(* A stale model re-write of the attached baseline is a no-op —
   it cannot roll the shadow back over pending local edits. *)
let test_revision_stale_model_ignored () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let st, _ = Lui_text_input.splice st "a" in
  let st, acts =
    Lui_text_input.sync_model store st ~model_text:"x"
  in
  Alcotest.(check string) "stale baseline ignored" "xa"
    (Lui_text_input.text st);
  Alcotest.(check int) "no acts" 0 (List.length acts)

(* A genuinely new model text while local edits are in flight is a
   Correction: the model is canonical — adopt, clamp, drop undo. *)
let test_revision_correction () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let st, _ = Lui_text_input.splice st "a" in
  let st, acts =
    Lui_text_input.sync_model store st ~model_text:"replaced"
  in
  Alcotest.(check bool) "correction" true
    (Lui_text_input.model_response st = `Correction);
  Alcotest.(check string) "model wins" "replaced"
    (Lui_text_input.text st);
  Alcotest.(check int) "model rev" 1
    (Lui_text_input.model_revision st);
  Alcotest.(check bool) "repaint" true
    (List.exists (function `Repaint -> true | _ -> false) acts);
  (* no pending undo across a correction *)
  let st, _ = Lui_text_input.undo store st ~shift:false in
  Alcotest.(check string) "undo does not resurrect" "replaced"
    (Lui_text_input.text st)

(* The same change on a clean session is a Reset, not a
   Correction. *)
let test_revision_reset () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let st, _ =
    Lui_text_input.sync_model store st ~model_text:"remote"
  in
  Alcotest.(check bool) "reset" true
    (Lui_text_input.model_response st = `Reset);
  Alcotest.(check string) "adopted" "remote"
    (Lui_text_input.text st)

(* A model update landing mid-composition cancels it — marked text
   was never dispatched, so rollback on the changed base is the
   only stable answer. *)
let test_revision_cancels_composition () =
  let store = store_of base_ops in
  let st =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let st, _ =
    Lui_text_input.feed_ime store st (`Editing ("に", 0, 2))
  in
  Alcotest.(check bool) "composing" true
    (Lui_text_input.composing st);
  let st, _ =
    Lui_text_input.sync_model store st ~model_text:"new base"
  in
  Alcotest.(check string) "marked cleared" ""
    (Lui_text_input.marked st);
  Alcotest.(check string) "base adopted" "new base"
    (Lui_text_input.text st)

(* Every attach starts a fresh session — responses to the old one
   cannot leak across the boundary. *)
let test_session_ids () =
  let a =
    Lui_text_input.attach Lui_text_input.initial ~node:4 ~text:"x"
  in
  let b = Lui_text_input.attach a ~node:0 ~text:"" in
  let c = Lui_text_input.attach b ~node:4 ~text:"y" in
  Alcotest.(check bool) "session bumps" true
    (Lui_text_input.session_id a <> Lui_text_input.session_id c);
  Alcotest.(check int) "fresh revisions" 0
    (Lui_text_input.local_revision c)

(* ---------- Lui_selection ---------- *)

let test_static_selection () =
  let store =
    store_of
      [ CreateNode (1, Root);
        CreateNode (2, Column);
        CreateNode (3, Text);
        InsertChild (1, 2, 0);
        InsertChild (2, 3, 0);
        SetProp (3, TextValue, StringValue "selectable words");
        SetProp
          (3, DataAttrs,
            StringValue
              (Lui_protocol.data_attrs_encode
                 [ ("data-user-select", "text") ])) ]
  in
  let rects = rects_of [ (3, rect 0. 0. 200. 20.) ] in
  let st, _ =
    Lui_selection.press hooks store rects Lui_selection.initial
      ~path:[ 3; 2; 1 ] ~clicks:1 ~shift:false ~x:10. ~y:10.
  in
  (* default measure is 8px/char: x=10 → byte ~1 *)
  Alcotest.(check bool) "anchor set" true
    (Lui_selection.text st <> None);
  let st, _ =
    Lui_selection.drag_move hooks store rects st ~x:80. ~y:10.
  in
  (match Lui_selection.selected_text store st with
   | Some s ->
     Alcotest.(check bool) "nonempty selection" true
       (String.length s > 0)
   | None -> Alcotest.fail "expected selected text")

(* ---------- Lui_scroll ---------- *)

let scroll_env () =
  { Lui_scroll.content_rect =
      (fun id ->
         if id = 5 then rect 0. 0. 100. 100.
         else rect 0. 0. 100. 20.);
    rects_epoch = 1;
    vlist = None }

let test_repeated_scroll_caps () =
  let open Lui_scroll in
  List.iter (fun axis ->
      let zero, _ = set_cap initial axis 5 0. in
      let caps = match axis with X -> zero.cap_x | Y -> zero.cap in
      Alcotest.(check bool) "zero cap recorded" true (IdMap.mem 5 caps);
      let check_unchanged st value =
        let next, actions = set_cap st axis 5 value in
        Alcotest.(check bool) "reuses state" true (next == st);
        Alcotest.(check bool) "no repaint" true (actions = [])
      in
      check_unchanged zero 0.;
      let st, _ = set_cap zero axis 5 80. in
      let st, _ = set_offset (scroll_env ()) (store_of base_ops) st axis 5 50. in
      check_unchanged st 80.;
      let clamped, actions = set_cap st axis 5 30. in
      Alcotest.(check (float 0.001)) "clamped offset" 30. (offset clamped axis 5);
      Alcotest.(check int) "clamp advances epoch" (epoch st + 1) (epoch clamped);
      Alcotest.(check bool) "clamp repaints" true (actions = [ `Repaint ]);
      check_unchanged clamped 30.)
    [ X; Y ]

let test_scroll_offsets () =
  let store = store_of base_ops in
  let env = scroll_env () in
  let st, _ = Lui_scroll.set_cap Lui_scroll.initial Lui_scroll.Y 5 200. in
  let st, _ = Lui_scroll.scroll_by env store st 5 50. in
  Alcotest.(check (float 0.001)) "offset" 50.
    (Lui_scroll.offset st Lui_scroll.Y 5);
  let st, _ = Lui_scroll.scroll_by env store st 5 500. in
  Alcotest.(check (float 0.001)) "clamped" 200.
    (Lui_scroll.offset st Lui_scroll.Y 5);
  (* a shrinking cap clamps a dangling offset *)
  let st, m = Lui_scroll.set_cap st Lui_scroll.Y 5 30. in
  Alcotest.(check (float 0.001)) "cap clamp" 30.
    (Lui_scroll.offset st Lui_scroll.Y 5);
  Alcotest.(check bool) "repaint emitted" true
    (List.exists (function `Repaint -> true | _ -> false) m)

let test_wheel_reversal () =
  let module W = Lui_scroll.Wheel in
  let motion = W.create () in
  let turn now dy =
    W.feed motion ~now ~reduced_motion:false ~precise:false ~dx:0. ~dy
      ~mods:Lui_input.mods_none |> snd
  in
  let first = turn 0. 1. in
  let reverse = turn 0.030 (-1.) in
  Alcotest.(check bool) "turn immediately" true (first > 0. && reverse < 0.);
  let _, tail, _ = Option.get (W.advance motion ~now:0.200) in
  Alcotest.(check (float 0.001)) "only the reverse notch remains" (-40.)
    (W.points (reverse +. tail))

let test_wheel () =
  let store = store_of base_ops in
  let env = scroll_env () in
  let st, _ =
    Lui_scroll.set_cap Lui_scroll.initial Lui_scroll.Y 5 200.
  in
  let st, _ =
    Lui_scroll.wheel env store st ~path:[ 6; 5; 2; 1 ] ~scale:1.
      ~dx:0. ~dy:(-1.) ~mods:none
  in
  Alcotest.(check bool) "wheel moved content" true
    (Lui_scroll.offset st Lui_scroll.Y 5 > 0.)

let test_wheel_boundary_chaining () =
  let store =
    store_of
      [
        CreateNode (1, Root);
        CreateNode (2, Scroll);
        CreateNode (3, Scroll);
        InsertChild (1, 2, 0);
        InsertChild (2, 3, 0);
      ]
  in
  let env = scroll_env () in
  List.iter
    (fun axis ->
      List.iter
        (fun (inner, delta, expected_inner, expected_outer) ->
          let state, _ = Lui_scroll.set_cap Lui_scroll.initial axis 2 200. in
          let state, _ = Lui_scroll.set_cap state axis 3 100. in
          let state, _ = Lui_scroll.set_offset env store state axis 2 50. in
          let state, _ = Lui_scroll.set_offset env store state axis 3 inner in
          let dx, dy =
            match axis with Lui_scroll.X -> (delta, 0.) | Y -> (0., -.delta)
          in
          let result, _ =
            Lui_scroll.wheel env store state ~path:[ 3; 2; 1 ] ~scale:1. ~dx ~dy
              ~mods:none
          in
          Alcotest.(check (float 0.001))
            "inner scroll owns available movement" expected_inner
            (Lui_scroll.offset result axis 3);
          Alcotest.(check (float 0.001))
            "wheel reaches an ancestor at the inner boundary" expected_outer
            (Lui_scroll.offset result axis 2))
        [
          (100., 1., 100., 94.);
          (0., -1., 0., 6.);
          (50., 1., 94., 50.);
          (50., -1., 6., 50.);
        ])
    [ Lui_scroll.X; Y ]

let test_wheel_overlay_boundary () =
  List.iter
    (fun kind ->
      List.iter
        (fun axis ->
          List.iter
            (fun range ->
              let store =
                store_of
                  [
                    CreateNode (1, Root);
                    CreateNode (2, Scroll);
                    CreateNode (3, kind);
                    CreateNode (4, Scroll);
                    InsertChild (1, 2, 0);
                    InsertChild (2, 3, 0);
                    InsertChild (3, 4, 0);
                    SetProp (3, Overflow, StringValue "auto");
                  ]
              in
              let env = scroll_env () in
              let state, _ =
                Lui_scroll.set_cap Lui_scroll.initial axis 2 200.
              in
              let state, _ = Lui_scroll.set_cap state axis 3 range in
              let state, _ = Lui_scroll.set_cap state axis 4 3. in
              let state, _ = Lui_scroll.set_offset env store state axis 2 50. in
              let wheel state delta =
                let dx, dy =
                  match axis with
                  | Lui_scroll.X -> (delta, 0.)
                  | Y -> (0., -.delta)
                in
                fst
                  (Lui_scroll.wheel env store state ~path:[ 4; 3; 2; 1 ]
                     ~scale:1. ~dx ~dy ~mods:none)
              in
              let check_background state =
                Alcotest.(check (float 0.001))
                  "a presented overlay must contain wheel distance" 50.
                  (Lui_scroll.offset state axis 2)
              in
              let state = wheel state 1000. in
              check_background state;
              Alcotest.(check (float 0.001))
                "inner range consumed" 3.
                (Lui_scroll.offset state axis 4);
              Alcotest.(check (float 0.001))
                "overlay range consumed" range
                (Lui_scroll.offset state axis 3);
              check_background (wheel state 1000.);
              let state = wheel state (-1000.) in
              check_background state;
              Alcotest.(check (float 0.001))
                "inner range reversed" 0.
                (Lui_scroll.offset state axis 4);
              Alcotest.(check (float 0.001))
                "overlay range reversed" 0.
                (Lui_scroll.offset state axis 3))
            [ 0.; 7. ])
        [ Lui_scroll.X; Y ])
    [ Dialog; Sheet; Popover; DropdownMenu; ContextMenu; Toast; Drawer ];
  List.iter
    (fun (kind, props) ->
      let store =
        store_of
          ([
             CreateNode (1, Root);
             CreateNode (2, Scroll);
             CreateNode (3, kind);
             CreateNode (4, Scroll);
             InsertChild (1, 2, 0);
             InsertChild (2, 3, 0);
             InsertChild (3, 4, 0);
             SetProp (3, Overflow, StringValue "auto");
           ]
          @ props)
      in
      let state, _ =
        Lui_scroll.set_cap Lui_scroll.initial Lui_scroll.Y 2 200.
      in
      let state, _ = Lui_scroll.set_cap state Lui_scroll.Y 3 7. in
      let state, _ = Lui_scroll.set_cap state Lui_scroll.Y 4 3. in
      let state, _ =
        Lui_scroll.wheel (scroll_env ()) store state ~path:[ 4; 3; 2; 1 ]
          ~scale:1. ~dx:0. ~dy:(-1.) ~mods:none
      in
      Alcotest.(check (float 0.001))
        "permanent overlay hosts and docked drawers retain ordinary chaining"
        34.
        (Lui_scroll.offset state Lui_scroll.Y 2))
    [
      (Drawer, [ SetProp (3, Selected, BoolValue false) ]);
      ( Popover,
        [
          SetProp
            ( 3,
              DataAttrs,
              StringValue
                (Lui_protocol.data_attrs_encode
                   [ ("data-overlay-layer", "true") ]) );
        ] );
    ]

(* ---------- Lui_drag ---------- *)

let test_drag_flow () =
  let store =
    store_of
      [ CreateNode (1, Root);
        CreateNode (2, Column);
        CreateNode (3, Box);
        CreateNode (4, Box);
        InsertChild (1, 2, 0);
        InsertChild (2, 3, 0);
        InsertChild (2, 4, 1);
        SetProp
          (3, DataAttrs,
            StringValue
              (Lui_protocol.data_attrs_encode
                 [ ("draggable", "true");
                   ("data-drag-payload", "card1") ]));
        SetProp
          (4, DataAttrs,
            StringValue
              (Lui_protocol.data_attrs_encode
                 [ ("data-drop-target", "true") ])) ]
  in
  let st = Lui_drag.note_down Lui_drag.initial ~x:0. ~y:0. in
  let st = Lui_drag.arm store st ~path:[ 3; 2; 1 ] in
  (* below the threshold: no session yet *)
  Alcotest.(check bool) "not live" false (Lui_drag.active st);
  (match Lui_drag.promote store st ~x:3. ~y:2. with
   | Some _ -> Alcotest.fail "premature promote"
   | None -> ());
  (match Lui_drag.promote store st ~x:10. ~y:10. with
   | Some (st', _m) ->
     Alcotest.(check bool) "live" true (Lui_drag.active st');
     let st'', _ =
       Lui_drag.track store st' ~path:[ 4; 2; 1 ]
     in
     Alcotest.(check int) "target" 4 (Lui_drag.target st'');
     let st''', _ = Lui_drag.drop st'' in
     (match Lui_drag.last_drop st''' with
      | Some (4, "card1", _) -> ()
      | _ -> Alcotest.fail "expected drop record")
   | None -> Alcotest.fail "expected promote")

(* ---------- Lui_pointer ---------- *)

let test_pointer_hover_press () =
  let store =
    store_of
      [ CreateNode (1, Root);
        CreateNode (2, Button);
        InsertChild (1, 2, 0);
        SetProp (2, PointerEnabled, BoolValue true) ]
  in
  let st =
    Lui_pointer.move store Lui_pointer.initial ~path:[ 2; 1 ]
      ~x:5. ~y:5.
  in
  ignore st;
  let st, m =
    Lui_pointer.down store Lui_pointer.initial ~path:[ 2; 1 ]
      ~x:5. ~y:5. ~button:Lui_input.Left ~clicks:1 ~mods:none
  in
  Alcotest.(check int) "press target" 2 (Lui_pointer.pressed st);
  Alcotest.(check bool) "down dispatched" true
    (List.exists
       (function `Dispatch (PointerDown (2, _)) -> true | _ -> false)
       m);
  let _st2, m2 =
    Lui_pointer.up store st ~x:5. ~y:5. ~button:Lui_input.Left
      ~mods:none
  in
  Alcotest.(check bool) "up dispatched" true
    (List.exists
       (function `Dispatch (PointerUp (2, _)) -> true | _ -> false)
       m2)

let test_pointer_hover_ancestors () =
  let store = store_of
    [CreateNode (1,Root);CreateNode (2,Column);CreateNode (3,Button);
     CreateNode (4,Button);CreateNode (5,Column);
     InsertChild (1,2,0);InsertChild (2,3,0);InsertChild (2,4,1);InsertChild (1,5,1);
     SetProp (2,PointerEnabled,BoolValue true);SetProp (3,PointerEnabled,BoolValue true);
     SetProp (4,PointerEnabled,BoolValue true);SetProp (5,PointerEnabled,BoolValue true)] in
  let state = ref Lui_pointer.initial in
  let move path =
    let next,actions = Lui_pointer.move store !state ~path ~x:5. ~y:5. in
    state:=next;
    List.filter_map (function `Dispatch (PointerEnter id) -> Some ("enter",id)
      | `Dispatch (PointerLeave id) -> Some ("leave",id) | _ -> None) actions in
  let check = Alcotest.(check (list (pair string int))) in
  check "enter outer ancestors before the child" ["enter",2;"enter",3] (move [3;2;1]);
  check "moving between siblings retains their shared hover owner"
    ["leave",3;"enter",4] (move [4;2;1]);
  check "moving onto a parent only leaves its child" ["leave",4] (move [2;1]);
  check "moving back into a child does not reenter the parent" ["enter",3] (move [3;2;1]);
  Lui_store.apply_op store (RemoveChild (2,3));
  Lui_store.apply_op store (InsertChild (5,3,0));
  check "reparenting the same hit node updates its ancestor boundary"
    ["leave",2;"enter",5] (move [3;5;1]);
  Lui_store.apply_op store (SetProp (5,PointerEnabled,BoolValue false));
  check "removing ancestor pointer handling refreshes a stationary pointer"
    ["leave",5] (move [3;5;1]);
  check "leaving the entire subtree leaves the remaining target" ["leave",3] (move [1]);
  check "remaining outside emits no pointer boundary events" [] (move [1])

let test_pointer_hover_stable_allocation () =
  let ops = ref [CreateNode (1,Root)] in
  let path = ref [1] in
  for id=2 to 32 do
    ops:=SetProp (id,PointerEnabled,BoolValue true)::InsertChild (id-1,id,0)::
      CreateNode (id,Column)::!ops;
    path:=id::!path
  done;
  let store = store_of (List.rev !ops) in
  let state,_ = Lui_pointer.move store Lui_pointer.initial ~path:!path ~x:0. ~y:0. in
  let current = ref state in
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  for i=1 to 1000 do
    let next,actions = Lui_pointer.move store !current ~path:!path ~x:(float i) ~y:0. in
    if actions<>[] then Alcotest.fail "stable hover emitted boundary or repaint actions";
    current:=next
  done;
  let allocated = (Gc.allocated_bytes ()-.before)/.1000. in
  Printf.printf "Stable nested hover allocation: %.0f bytes/move\n%!" allocated;
  if allocated>256. then Alcotest.failf "Stable ancestor hover allocates %.0f bytes/move" allocated

(* ---------- spatial index (P2-2) ---------- *)

(* A tree exercising everything hit-testing must agree on: a scroll
   clip with clipped-away children, a popover promoted out of that
   clip, a wide list exercising the interval index, display:contents,
   a hidden subtree, a spacer and z-reordered overlap. *)
let spatial_hit_store () =
  store_of
    ([ CreateNode (1, Root); CreateNode (2, Scroll);
       CreateNode (3, Button);
       CreateNode (4, Column); CreateNode (50, Popover);
       CreateNode (7, ListContainer);
       CreateNode (8, Column); CreateNode (9, Button);
       CreateNode (10, Button); CreateNode (11, Spacer);
       CreateNode (12, Button); CreateNode (13, Button);
       SetProp (8, DisplayValue, StringValue "contents");
       SetProp (10, Visible, BoolValue false);
       SetProp (12, ZIndex, IntValue 1);
       SetProp (13, ZIndex, IntValue 2);
       InsertChild (1, 2, 0);
       InsertChild (2, 3, 0); InsertChild (2, 4, 1);
       InsertChild (4, 50, 0);
       InsertChild (1, 7, 1);
       InsertChild (1, 8, 2); InsertChild (8, 9, 0);
       InsertChild (1, 10, 3); InsertChild (1, 11, 4);
       InsertChild (1, 12, 5); InsertChild (1, 13, 6) ]
    @ List.concat_map
        (fun i ->
          [ CreateNode (100 + i, ListItem);
            SetProp (100 + i, TextValue, StringValue "row");
            InsertChild (7, 100 + i, i) ])
        (List.init 40 Fun.id))

let spatial_hit_rects =
  [ (1, rect 0. 0. 300. 200.); (2, rect 0. 0. 100. 80.);
    (3, rect 0. 0. 100. 40.); (4, rect 0. 120. 100. 40.);
    (50, rect 0. 120. 60. 20.); (7, rect 100. 0. 200. 200.);
    (8, rect 100. 60. 100. 20.); (9, rect 100. 60. 100. 20.);
    (10, rect 150. 100. 50. 50.); (11, rect 0. 90. 100. 10.);
    (12, rect 150. 150. 50. 40.); (13, rect 150. 150. 50. 40.) ]
  @ List.init 40 (fun i ->
        (100 + i, rect 100. (float_of_int i *. 5.) 200. 5.))

let spatial_index store rects =
  Lui_spatial.build Lui_paint.spatial_env store
    ~rect_of:(Lui_query.Rects.get rects)

(* Indexed and unindexed hit paths must agree on every point. *)
let test_spatial_hit_equiv () =
  let store = spatial_hit_store () in
  let rects = rects_of spatial_hit_rects in
  let idx = spatial_index store rects in
  let y = ref (-10.) in
  while !y < 210. do
    let x = ref (-10.) in
    while !x < 310. do
      let a = Lui_query.hit_path store rects ~x:!x ~y:!y in
      let b = Lui_query.hit_path ~spatial:idx store rects ~x:!x ~y:!y in
      if a <> b then
        Alcotest.failf "hit_path diverged at (%.1f,%.1f): %s vs %s" !x !y
          (String.concat "," (List.map string_of_int a))
          (String.concat "," (List.map string_of_int b));
      x := !x +. 7.5
    done;
    y := !y +. 7.5
  done

(* The promoted popover escapes its off-clip parent: indexed or not,
   a click in its painted area must still land on it. *)
let test_spatial_hit_popup_escape () =
  let store = spatial_hit_store () in
  let rects = rects_of spatial_hit_rects in
  let idx = spatial_index store rects in
  Alcotest.(check (option int)) "popover hits" (Some 50)
    (Lui_query.hit ~spatial:idx store rects ~x:10. ~y:130.);
  Alcotest.(check (option int)) "clipped child misses" (Some 1)
    (Lui_query.hit ~spatial:idx store rects ~x:10. ~y:100.)

(* The interval index enumerates the same candidates in the same
   order the unindexed walk would — a click deep in a 40-row list. *)
let test_spatial_hit_wide_list () =
  let store = spatial_hit_store () in
  let rects = rects_of spatial_hit_rects in
  let idx = spatial_index store rects in
  Alcotest.(check (option int)) "row 20 hits" (Some 120)
    (Lui_query.hit ~spatial:idx store rects ~x:110. ~y:102.);
  Alcotest.(check (option int)) "last row hits" (Some 139)
    (Lui_query.hit ~spatial:idx store rects ~x:110. ~y:197.)

let test_frontmost_hit_ancestry () =
  let check_modes store rects f =
    List.iter
      (fun spatial -> f (Lui_query.hit_path ?spatial store rects))
      [ None; Some (spatial_index store rects) ]
  in
  let store =
    store_of
      [
        CreateNode (1, Root);
        CreateNode (2, Button);
        CreateNode (3, Dialog);
        CreateNode (4, TextField);
        InsertChild (1, 2, 0);
        InsertChild (1, 3, 1);
        InsertChild (3, 4, 0);
        SetProp (2, TextValue, StringValue "Background");
        SetProp (2, PressEnabled, BoolValue true);
      ]
  in
  let rects =
    rects_of
      [
        (1, rect 0. 0. 400. 300.);
        (2, rect 20. 20. 200. 40.);
        (3, rect 10. 10. 250. 100.);
        (4, rect 20. 20. 200. 40.);
      ]
  in
  check_modes store rects (fun hit ->
      let path = hit ~x:50. ~y:40. in
      Alcotest.(check (list int))
        "modal input owns its ancestry" [ 4; 3; 1 ] path;
      Alcotest.(check (option int))
        "modal input keeps text focus" (Some 4)
        (Lui_query.focus_target store path);
      Alcotest.(check bool)
        "modal input never activates the background button" false
        (Lui_query.press_target store path = Some 2));
  let store =
    store_of
      [
        CreateNode (1, Root);
        CreateNode (2, Button);
        CreateNode (3, Button);
        InsertChild (1, 2, 0);
        InsertChild (1, 3, 1);
        SetProp (2, TextValue, StringValue "Back");
        SetProp (3, TextValue, StringValue "Front");
        SetProp (2, PressEnabled, BoolValue true);
        SetProp (3, PressEnabled, BoolValue true);
      ]
  in
  let rects =
    rects_of
      [
        (1, rect 0. 0. 400. 300.);
        (2, rect 20. 20. 200. 40.);
        (3, rect 20. 20. 200. 40.);
      ]
  in
  check_modes store rects (fun hit ->
      Alcotest.(check (list int))
        "overlapping siblings do not share a hit path" [ 3; 1 ]
        (hit ~x:50. ~y:40.));
  Lui_store.apply_op store (SetProp (3, PointerEnabled, BoolValue false));
  check_modes store rects (fun hit ->
      Alcotest.(check (list int))
        "pointer-disabled sibling passes through" [ 2; 1 ] (hit ~x:50. ~y:40.));
  let store =
    store_of
      [
        CreateNode (1, Root);
        CreateNode (2, Scroll);
        CreateNode (3, Column);
        CreateNode (4, Popover);
        CreateNode (5, MenuItem);
        CreateNode (6, Button);
        InsertChild (1, 2, 0);
        InsertChild (1, 6, 1);
        InsertChild (2, 3, 0);
        InsertChild (3, 4, 0);
        InsertChild (4, 5, 0);
        SetProp (5, TextValue, StringValue "Choice");
        SetProp (5, PressEnabled, BoolValue true);
        SetProp (6, TextValue, StringValue "Behind popup");
        SetProp (6, PressEnabled, BoolValue true);
      ]
  in
  let rects =
    rects_of
      [
        (1, rect 0. 0. 400. 300.);
        (2, rect 0. 0. 100. 50.);
        (3, rect 0. 120. 100. 30.);
        (4, rect 0. 120. 100. 30.);
        (5, rect 0. 120. 100. 16.);
        (6, rect 0. 120. 100. 30.);
      ]
  in
  check_modes store rects (fun hit ->
      Alcotest.(check (list int))
        "promoted popup retains only hit ancestors" [ 5; 4; 1 ]
        (hit ~x:20. ~y:125.);
      let path = hit ~x:20. ~y:145. in
      Alcotest.(check (list int))
        "popup blank area excludes the covered button" [ 4; 1 ] path;
      Alcotest.(check bool)
        "popup blank area never activates the covered button" false
        (Lui_query.press_target store path = Some 6))

let test_hit_path_allocation () =
  let depth = 128 in
  let ops = ref [CreateNode (1,Root)] in
  let rects = Lui_query.Rects.create () in
  Hashtbl.add rects 1 (rect 0. 0. 200. 200.);
  for id = 2 to depth do
    ops := InsertChild (id-1,id,0) :: CreateNode (id,Column) :: !ops;
    Hashtbl.add rects id (rect 0. 0. 200. 200.)
  done;
  let store = store_of (List.rev !ops) in
  let hit () = Lui_query.hit_path store rects ~x:100. ~y:100. in
  ignore (hit ());
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  for _ = 1 to 1000 do ignore (Sys.opaque_identity (hit ())) done;
  let allocated = (Gc.allocated_bytes () -. before) /. 1000. in
  Printf.printf "Nested pointer hit allocation: %.0f bytes/hit\n%!" allocated;
  if allocated > 56_000. then
    Alcotest.failf "Pointer state propagation allocates %.0f bytes per hit" allocated

let wide_sync_store () =
  let ops = ref [CreateNode (1, Root)] in
  for id = 2 to 6001 do
    ops := InsertChild (1, id, id - 2) :: CreateNode (id, Column) :: !ops
  done;
  store_of (List.rev !ops)

let test_sync_scan_allocation scan () =
  let store = wide_sync_store () in
  scan store;
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  for _ = 1 to 10 do scan store done;
  let per_scan = (Gc.allocated_bytes () -. before) /. 10. in
  Printf.printf "Interaction scan allocation: %.0f bytes\n%!" per_scan;
  if per_scan > 16_384. then
    Alcotest.failf "Scanning unchanged controls allocates %.0f bytes" per_scan

let scan_focus store =
  ignore (Lui_focus.scan_autofocus store Lui_focus.initial ~scope:0)

let scan_appear store =
  ignore (Lui_focus.scan_appear store Lui_focus.initial)

let scan_overlay store = ignore (Lui_overlay.top_scan store ~open_menu:0)

let scan_scroll store =
  let env = Lui_scroll.{content_rect=(fun _ -> Lui_scene.rect 0. 0. 0. 0.);
    rects_epoch=0; vlist=None} in
  ignore (Lui_scroll.sync env store Lui_scroll.initial)

let test_native_event_admission () =
  let events = [Appear 1; Press 1; Change 1; ToggleChanged (1,true);
    PointerEnter 1; PointerLeave 1; Dismiss 1; Load 1] in
  let gates = [AppearEnabled; PressEnabled; PointerEnabled; ChangeEnabled; ToggleEnabled] in
  List.iter (fun kind ->
    for mask = 0 to 31 do
      List.iter (fun role ->
        let props = List.mapi (fun bit property ->
          property, BoolValue (mask land (1 lsl bit) <> 0)) gates in
        let props = (RoleValue, StringValue role) :: props in
        let store = store_of (CreateNode (1,kind) :: List.map (fun (p,v) -> SetProp (1,p,v)) props) in
        let map = List.fold_left (fun acc (p,v) -> Property_map.add p v acc) Property_map.empty props in
        List.iter (fun event ->
          if event_supported_for_properties kind map event
             <> Lui_query.event_supported store 1 event then
            Alcotest.failf "Native admission diverged: kind=%s role=%s mask=%d"
              (Lui_wire_schema.node_kind_name kind) role mask) events)
        ["";"treeitem"]
    done) Lui_wire_schema.all_node_kinds;
  let store = store_of [CreateExtension (1,"test","");
    SetExtensionProp (1,"appear-enabled",BoolValue true)] in
  Alcotest.(check bool) "unknown extension cannot admit a standard event" false
    (Lui_query.event_supported store 1 (Appear 1))

let test_dense_lifecycle_allocation () =
  let store = wide_sync_store () in
  for id = 2 to 6001 do
    Lui_store.apply_op store (SetProp (id, AppearEnabled, BoolValue true))
  done;
  let state, actions = Lui_focus.scan_appear store Lui_focus.initial in
  Alcotest.(check int) "every eligible node appears" 6000 (List.length actions);
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  let _, actions = Lui_focus.scan_appear store state in
  let allocated = Gc.allocated_bytes () -. before in
  Alcotest.(check int) "existing nodes do not reappear" 0 (List.length actions);
  Printf.printf "Dense appearance scan allocation: %.0f bytes\n%!" allocated;
  if allocated > 1_000_000. then
    Alcotest.failf "A dense appearance scan allocates %.0f bytes" allocated

let test_sync_scan_order () =
  let store = store_of [
    CreateNode (1, Root); CreateNode (2, Column);
    CreateNode (30, TextField); CreateNode (20, TextField);
    CreateNode (10, TextField); CreateNode (9, TextField);
    CreateNode (50, Dialog); CreateNode (6, TextField);
    InsertChild (1, 2, 0); InsertChild (2, 30, 0);
    InsertChild (2, 20, 1); InsertChild (2, 10, 2);
    InsertChild (2, 9, 3); InsertChild (1, 50, 1);
    InsertChild (50, 6, 0);
    SetProp (30, Autofocus, BoolValue true);
    SetProp (30, Enabled, BoolValue false);
    SetProp (20, Autofocus, BoolValue true);
    SetProp (20, Visible, BoolValue false);
    SetProp (10, Autofocus, BoolValue true);
    SetProp (9, Autofocus, BoolValue true);
    SetProp (6, Autofocus, BoolValue true);
    SetProp (10, AppearEnabled, BoolValue true);
    SetProp (9, AppearEnabled, BoolValue true);
    SetProp (6, AppearEnabled, BoolValue true)] in
  let state, candidate = Lui_focus.scan_autofocus store Lui_focus.initial ~scope:0 in
  Alcotest.(check (option int)) "first eligible control in tree order" (Some 10) candidate;
  let _, candidate = Lui_focus.scan_autofocus store state ~scope:0 in
  Alcotest.(check (option int)) "seen controls do not autofocus again" None candidate;
  let _, candidate = Lui_focus.scan_autofocus store Lui_focus.initial ~scope:50 in
  Alcotest.(check (option int)) "autofocus remains in the overlay scope" (Some 6) candidate;
  let state, actions = Lui_focus.scan_appear store Lui_focus.initial in
  let appeared actions = List.map (function `Dispatch (Appear id) -> id
    | _ -> Alcotest.fail "unexpected appearance intent") actions in
  Alcotest.(check (list int)) "appearance follows tree order" [10;9;6] (appeared actions);
  let _, actions = Lui_focus.scan_appear store state in
  Alcotest.(check int) "appearance is emitted once per mount" 0 (List.length actions);
  Lui_store.apply_batch store {generation=2; ops=[RemoveProp (9, AppearEnabled)]};
  let state, _ = Lui_focus.scan_appear store state in
  Lui_store.apply_batch store {generation=3; ops=[SetProp (9, AppearEnabled, BoolValue true)]};
  let _, actions = Lui_focus.scan_appear store state in
  Alcotest.(check (list int)) "remounted appearance is emitted again" [9] (appeared actions);
  let before, _ = Lui_focus.scan_appear store Lui_focus.initial in
  Lui_store.apply_batch store {generation=4; ops=[
    RemoveProp (9, AppearEnabled); CreateNode (7, Column);
    InsertChild (2, 7, 4); SetProp (7, AppearEnabled, BoolValue true)]};
  let after, actions = Lui_focus.scan_appear store before in
  Alcotest.(check (list int)) "equal-size membership replacement appears" [7] (appeared actions);
  let _, actions = Lui_focus.scan_appear store after in
  Alcotest.(check int) "replacement is remembered" 0 (List.length actions);
  Lui_store.apply_batch store {generation=5; ops=[
    CreateNode (40, Dialog); InsertChild (1, 40, 2);
    CreateNode (60, ListContainer); CreateNode (55, ListContainer);
    InsertChild (2, 60, 4); InsertChild (2, 55, 5);
    SetProp (60, TrackVisibleRange, BoolValue true);
    SetProp (55, TrackVisibleRange, BoolValue true)]};
  Alcotest.(check (option (triple int bool bool))) "last overlay in paint order wins"
    (Some (40,true,true)) (Lui_overlay.top_scan store ~open_menu:0);
  let env = Lui_scroll.{content_rect=(fun _ -> Lui_scene.rect 0. 0. 0. 0.);
    rects_epoch=0; vlist=None} in
  let state, _ = Lui_scroll.sync env store Lui_scroll.initial in
  Alcotest.(check (list int)) "tracked lists keep tree order" [60;55] state.Lui_scroll.lists

let test_tape_round_trip () =
  let open Lui_input in
  let module Tape = Input_tape in
  let mods = { ctrl = true; alt = true; meta = false; shift = true } in
  let text = "中😀\000\n\"\\" in
  let inputs =
    [ Move (Float.succ 1., -3.); Button_down (1., 2., Other 0, 3, mods);
      Button_up (1., 2., Right, mods); Text_input text; Text_editing (text, 1, 2);
      Caret { x = -1.; y = 2.; w = 3.; h = 4. };
      Key_down (Other 40, mods, true); Key_down (Return, mods_none, false);
      Paste text; Resize (500, 300); Wheel (-1., 0.25);
      Wheel_mods (1., -2., { mods_none with meta = true });
      Drop_file text; Drop_text text; Quit_input ]
  in
  let at_ms = Float.succ 1. in
  let tape =
    List.fold_left (fun tape input -> Tape.record ~at_ms input tape) Tape.empty inputs
    |> Tape.wait ~ms:0.
    |> Tape.record ~at_ms (Text_input "next")
    |> Tape.wait ~ms:2.
  in
  let restored = Tape.decode (" \t" ^ Tape.encode tape ^ "\r\n") in
  let replay () =
    let frames = ref [] in
    Tape.replay restored ~frame:(fun ~now_ms events ->
      frames := (now_ms, events) :: !frames);
    List.rev !frames
  in
  let expected = [at_ms, inputs; at_ms, [Text_input "next"]; at_ms +. 2., []] in
  Alcotest.(check bool) "all payloads and boundaries survive replay" true
    (replay () = expected && replay () = expected)

let test_tape_invalid_time () =
  let open Lui_input.Input_tape in
  let reject f =
    match f () with
    | exception Invalid_argument _ -> ()
    | _ -> Alcotest.fail "accepted invalid tape"
  in
  let tape = wait ~ms:1. empty in
  List.iter (fun ms ->
    reject (fun () -> wait ~ms tape);
    reject (fun () -> record ~at_ms:ms Quit_input empty))
    [-1.; nan; infinity; neg_infinity];
  reject (fun () -> record ~at_ms:0.5 Quit_input tape);
  reject (fun () -> wait ~ms:Float.max_float (wait ~ms:Float.max_float empty));
  reject (fun () -> wait ~ms:Float.min_float tape);
  List.iter (fun trace -> reject (fun () -> decode trace))
    [""; "[2,[]]"; {|[1,[["2",[]],["1",[]]]]|}; {|[1,[["nan",[]]]]|};
     "[1,[[\"0\",[[\"text\",\"raw\nline\"]]]]]";
     {|[1,[["0",[["unknown"]]]]]|}]

let test_container_context_menu_and_press () =
  (* 1. Every container kind (Row, Column, Box, Card) dispatches ContextMenuPress
        when context-menu-enabled is set, while hover-only and press-only
        descendants do not swallow right-clicks. *)
  List.iter
    (fun kind ->
       let store =
         store_of
           [ CreateNode (1, Root);
             CreateNode (2, kind);
             CreateNode (3, Row);
             CreateNode (4, Button);
             CreateNode (5, Text);
             InsertChild (1, 2, 0);
             InsertChild (2, 3, 0);
             InsertChild (3, 4, 0);
             InsertChild (3, 5, 1);
             SetProp (2, PointerEnabled, BoolValue true);
             SetProp (2, ContextMenuEnabled, BoolValue true);
             SetProp (3, PointerEnabled, BoolValue true);
             SetProp (4, TextValue, StringValue "Action");
             SetProp (4, PressEnabled, BoolValue true);
             SetProp (4, PointerEnabled, BoolValue true) ]
       in
       let right_click path =
         snd
           (Lui_pointer.down store Lui_pointer.initial ~path ~x:10. ~y:12.
              ~button:Lui_input.Right ~clicks:1 ~mods:none)
       in
       let expect_menu label path target =
         match right_click path with
         | [ `Dispatch (ContextMenuPress (id, detail)) ] ->
           Alcotest.(check int) label target id;
           Alcotest.(check int) (label ^ " button") 2 detail.button;
           Alcotest.(check int) (label ^ " secondary mod") 8 (detail.modifiers land 8)
         | _ -> Alcotest.fail (label ^ ": expected ContextMenuPress")
       in
       let kind_name = Lui_wire_schema.node_kind_name kind in
       expect_menu (kind_name ^ " through hover-only row + passive text") [ 5; 3; 2; 1 ] 2;
       expect_menu (kind_name ^ " through press-only button") [ 4; 3; 2; 1 ] 2;
       (* Inner context-menu container wins over outer container. *)
       Lui_store.apply_op store (SetProp (3, ContextMenuEnabled, BoolValue true));
       expect_menu (kind_name ^ " innermost context-menu container wins") [ 5; 3; 2; 1 ] 3;
       (* Removing context-menu-enabled from both leaves hover-only silent. *)
       Lui_store.apply_op store (RemoveProp (3, ContextMenuEnabled));
       Lui_store.apply_op store (RemoveProp (2, ContextMenuEnabled));
       Alcotest.(check int) (kind_name ^ " hover-only emits no ContextMenuPress") 0
         (List.length (right_click [ 5; 3; 2; 1 ]));
       (* ContextMenuEnabled works with PointerEnabled omitted, while explicit
          PointerEnabled = false suppresses ContextMenuPress (Web parity). *)
       Lui_store.apply_op store (RemoveProp (2, PointerEnabled));
       Lui_store.apply_op store (SetProp (2, ContextMenuEnabled, BoolValue true));
       expect_menu (kind_name ^ " context-menu-enabled without pointer-enabled") [ 5; 3; 2; 1 ] 2;
       Lui_store.apply_op store (SetProp (2, PointerEnabled, BoolValue false));
       Alcotest.(check int) (kind_name ^ " explicit pointer-enabled=false suppresses context menu") 0
         (List.length (right_click [ 5; 3; 2; 1 ])))
    [ Row; Column; Box; Card ];

  (* 2. Pressable containers activate on passive children, while nested
        buttons, checkboxes, switches, inputs, links and disabled controls
        keep ownership of their own clicks. *)
  List.iter
    (fun kind ->
       let store =
         store_of
           [ CreateNode (1, Root);
             CreateNode (2, kind);
             CreateNode (3, Text);
             CreateNode (4, Button);
             CreateNode (5, Checkbox);
             CreateNode (6, Input);
             CreateNode (7, Link);
             CreateNode (8, Row);
             CreateNode (9, Button);
             CreateNode (10, Checkbox);
             CreateNode (11, Button);
             CreateNode (12, Button);
             CreateNode (13, Button);
             CreateNode (14, ListItem);
             CreateNode (15, Button);
             InsertChild (1, 2, 0);
             InsertChild (2, 3, 0);
             InsertChild (2, 4, 1);
             InsertChild (2, 5, 2);
             InsertChild (2, 6, 3);
             InsertChild (2, 7, 4);
             InsertChild (2, 8, 5);
             InsertChild (2, 9, 6);
             InsertChild (2, 10, 7);
             InsertChild (2, 11, 8);
             InsertChild (2, 12, 9);
             InsertChild (2, 13, 10);
             InsertChild (2, 14, 11);
             InsertChild (2, 15, 12);
             SetProp (15, PointerEnabled, BoolValue true);
             SetProp (15, PointerDownEnabled, BoolValue true);
             SetProp (2, PressEnabled, BoolValue true);
             SetProp (2, PointerEnabled, BoolValue true);
             SetProp (3, TextValue, StringValue "Title");
             SetProp (4, TextValue, StringValue "Save");
             SetProp (4, PressEnabled, BoolValue true);
             SetProp (5, TextValue, StringValue "Done");
             SetProp (5, ToggleEnabled, BoolValue true);
             SetProp (6, TextValue, StringValue "Draft");
             SetProp (7, UrlValue, StringValue "https://example.com");
             SetProp (8, PressEnabled, BoolValue true);
             SetProp (9, TextValue, StringValue "Disabled");
             SetProp (9, PressEnabled, BoolValue true);
             SetProp (9, Enabled, BoolValue false);
             SetProp (10, TextValue, StringValue "Disabled box");
             SetProp (10, ToggleEnabled, BoolValue true);
             SetProp (10, Enabled, BoolValue false);
             SetProp (11, TextValue, StringValue "Disabled no-press");
             SetProp (11, Enabled, BoolValue false);
             SetProp (12, TextValue, StringValue "Long press only");
             SetProp (12, LongPressEnabled, BoolValue true);
             SetProp (13, TextValue, StringValue "Context menu only");
             SetProp (13, ContextMenuEnabled, BoolValue true);
             SetProp (14, TextValue, StringValue "Disabled list item");
             SetProp (14, Enabled, BoolValue false) ]
       in
       let k = Lui_wire_schema.node_kind_name kind in
       Alcotest.(check (option int)) (k ^ " passive text activates container") (Some 2)
         (Lui_query.press_target store [ 3; 2; 1 ]);
       Alcotest.(check bool) (k ^ " primary press emits Press") true
         (Lui_query.primary_press store 2 = [ `Dispatch (Press 2) ]);
       Alcotest.(check (option int)) (k ^ " nested button keeps click") (Some 4)
         (Lui_query.press_target store [ 4; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " nested checkbox keeps click") (Some 5)
         (Lui_query.press_target store [ 5; 2; 1 ]);
       Alcotest.(check bool) (k ^ " checkbox toggles instead of pressing container") true
         (Lui_query.primary_press store 5 = [ `Dispatch (ToggleChanged (5, true)) ]);
       Alcotest.(check (option int)) (k ^ " nested input keeps click") (Some 6)
         (Lui_query.press_target store [ 6; 2; 1 ]);
       Alcotest.(check bool) (k ^ " input primary press emits nothing") true
         (Lui_query.primary_press store 6 = []);
       Alcotest.(check (option int)) (k ^ " nested link keeps click") (Some 7)
         (Lui_query.press_target store [ 7; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " nested pressable row wins") (Some 8)
         (Lui_query.press_target store [ 8; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " disabled button swallows click") None
         (Lui_query.press_target store [ 9; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " disabled checkbox swallows click") None
         (Lui_query.press_target store [ 10; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " disabled button without press-enabled swallows click") None
         (Lui_query.press_target store [ 11; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " long-press-only button keeps click off container") (Some 12)
         (Lui_query.press_target store [ 12; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " context-menu-only button keeps click off container") (Some 13)
         (Lui_query.press_target store [ 13; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " pointer-down button owns its click") (Some 15)
         (Lui_query.press_target store [ 15; 2; 1 ]);
       Alcotest.(check (option int)) (k ^ " disabled list-item without press-enabled swallows click") None
         (Lui_query.press_target store [ 14; 2; 1 ]))
    [ Row; Column; Box; Card ]

let test_container_keyboard_focus () =
  List.iter
    (fun kind ->
       let store =
         store_of
           [ CreateNode (1, Root);
             CreateNode (2, kind);
             CreateNode (3, kind);
             CreateNode (4, kind);
             CreateNode (5, Box);
             CreateNode (6, kind);
             CreateNode (7, Button);
             InsertChild (1, 2, 0);
             InsertChild (1, 3, 1);
             InsertChild (1, 4, 2);
             InsertChild (1, 5, 3);
             InsertChild (5, 6, 0);
             InsertChild (1, 7, 4);
             SetProp (3, PressEnabled, BoolValue true);
             SetProp (4, PressEnabled, BoolValue true);
             SetProp (4, PointerEnabled, BoolValue true);
             SetProp (4, DataAttrs, StringValue (data_attrs_encode [ ("tabindex", "-1") ]));
             SetProp (5, Inert, BoolValue true);
             SetProp (6, PressEnabled, BoolValue true);
             SetProp (7, TextValue, StringValue "Next") ]
       in
       let k = Lui_wire_schema.node_kind_name kind in
       Alcotest.(check bool) (k ^ " plain container not focus candidate") false
         (Lui_query.focus_candidate store 2);
       Alcotest.(check bool) (k ^ " press-enabled container is focus candidate") true
         (Lui_query.focus_candidate store 3);
       Alcotest.(check int) (k ^ " Tab lands on press-enabled container") 3
         (Lui_focus.step store ~scope:None ~cur:0 ~dir:1);
       Alcotest.(check int) (k ^ " Tab skips tabindex=-1 and inert container") 7
         (Lui_focus.step store ~scope:None ~cur:3 ~dir:1);
       Alcotest.(check int) (k ^ " Shift-Tab returns to press-enabled container") 3
         (Lui_focus.step store ~scope:None ~cur:7 ~dir:(-1));
       let _, on_return =
         Lui_gesture.control_key store Lui_gesture.initial ~node:3
           ~key:Lui_input.Return ~mods:Lui_input.mods_none
       in
       let _, on_space =
         Lui_gesture.control_key store Lui_gesture.initial ~node:3
           ~key:Lui_input.Space ~mods:Lui_input.mods_none
       in
       let _, detailed =
         Lui_gesture.control_key store Lui_gesture.initial ~node:4
           ~key:Lui_input.Return ~mods:Lui_input.mods_none
       in
       Alcotest.(check bool) (k ^ " keyboard reaches detail-only activation") true
         (detailed = [ `Dispatch (PressDetail (4, Lui_query.dummy_detail)); `Dispatch (Press 4) ]);
       Alcotest.(check bool) (k ^ " Return activates focused container") true
         (on_return = [ `Dispatch (Press 3) ]);
       Alcotest.(check bool) (k ^ " Space activates focused container") true
         (on_space = [ `Dispatch (Press 3) ]))
    [ Row; Column; Box; Card ]

let () =
  Alcotest.run "lui_input"
    [ ("tape", [ Alcotest.test_case "round trip" `Quick test_tape_round_trip;
                 Alcotest.test_case "invalid time" `Quick test_tape_invalid_time ]);
      ( "store sync",
        [ Alcotest.test_case "autofocus allocation" `Quick (test_sync_scan_allocation scan_focus);
          Alcotest.test_case "appearance allocation" `Quick (test_sync_scan_allocation scan_appear);
          Alcotest.test_case "overlay allocation" `Quick (test_sync_scan_allocation scan_overlay);
          Alcotest.test_case "scroll allocation" `Quick (test_sync_scan_allocation scan_scroll);
          Alcotest.test_case "native event admission" `Quick test_native_event_admission;
          Alcotest.test_case "dense lifecycle allocation" `Quick test_dense_lifecycle_allocation;
          Alcotest.test_case "tree order and lifecycle" `Quick test_sync_scan_order ] );
      ( "focus",
        [ Alcotest.test_case "inert subtree" `Quick test_inert_subtree;
          Alcotest.test_case "step" `Quick test_focus_step;
          Alcotest.test_case "step from disabled position" `Quick
            test_focus_step_from_disabled_position;
          Alcotest.test_case "pointer controls" `Quick test_pointer_control_focus;
          Alcotest.test_case "pressable containers" `Quick test_container_keyboard_focus;
          Alcotest.test_case "dead" `Quick test_focus_dead ] );
      ( "overlay",
        [ Alcotest.test_case "inert owner" `Quick test_inert_overlay;
          Alcotest.test_case "modal focus scope" `Quick
            test_modal_clears_background_focus;
          Alcotest.test_case "portaled modal popover" `Quick
            test_portaled_modal_popover;
          Alcotest.test_case "modal replaces menu" `Quick test_modal_replaces_menu;

          Alcotest.test_case "press gate" `Quick
            test_modal_press_swallow_and_dismiss;
          Alcotest.test_case "escape" `Quick test_escape_peels ] );
      ( "gesture",
        [ Alcotest.test_case "Link actions" `Quick test_link_actions;
          Alcotest.test_case "list nav" `Quick test_list_nav;
          Alcotest.test_case "modal scope" `Quick
            test_list_modal_scope ] );
      ( "text input",
        [ Alcotest.test_case "navigation" `Quick test_text_navigation;
          Alcotest.test_case "textarea enter navigation key" `Quick test_textarea_enter_navigation_key;
          Alcotest.test_case "splice" `Quick test_text_session;
          Alcotest.test_case "read-only" `Quick test_read_only_accepts_edits;
          Alcotest.test_case "unchanged committed replacement" `Quick test_unchanged_committed_replacement;
          Alcotest.test_case "undo" `Quick test_text_undo;
          Alcotest.test_case "caret ops" `Quick test_text_caret_ops;
          Alcotest.test_case "padding hit" `Quick test_text_padding_hit;
          Alcotest.test_case "ime commit" `Quick test_text_ime_commit;
          Alcotest.test_case "rapid typing" `Quick
            test_revision_rapid_typing;
          Alcotest.test_case "stale model" `Quick
            test_revision_stale_model_ignored;
          Alcotest.test_case "correction" `Quick
            test_revision_correction;
          Alcotest.test_case "reset" `Quick test_revision_reset;
          Alcotest.test_case "model vs composition" `Quick
            test_revision_cancels_composition;
          Alcotest.test_case "session ids" `Quick test_session_ids;
          Alcotest.test_case "selection event" `Quick test_text_selection_event;
          Alcotest.test_case "edit event" `Quick test_text_edit_event ] );
      ( "selection",
        [ Alcotest.test_case "static" `Quick test_static_selection ] );
      ( "scroll",
        [ Alcotest.test_case "anchor alignment" `Quick test_scroll_anchor_alignment;
          Alcotest.test_case "repeated caps" `Quick test_repeated_scroll_caps;
          Alcotest.test_case "offsets" `Quick test_scroll_offsets;
          Alcotest.test_case "wheel" `Quick test_wheel;
          Alcotest.test_case "wheel reversal" `Quick test_wheel_reversal;
          Alcotest.test_case "boundary chaining" `Quick test_wheel_boundary_chaining;
          Alcotest.test_case "overlay boundary" `Quick test_wheel_overlay_boundary ] );
      ( "drag",
        [ Alcotest.test_case "flow" `Quick test_drag_flow ] );
      ( "pointer",
        [ Alcotest.test_case "frontmost ancestry" `Quick test_frontmost_hit_ancestry;
          Alcotest.test_case "allocation" `Quick test_hit_path_allocation;
          Alcotest.test_case "hover+press" `Quick
            test_pointer_hover_press;
          Alcotest.test_case "ancestor boundaries" `Quick test_pointer_hover_ancestors;
          Alcotest.test_case "stable ancestor allocation" `Quick test_pointer_hover_stable_allocation;
          Alcotest.test_case "container press + context menu" `Quick
            test_container_context_menu_and_press ] );
      ( "spatial",
        [ Alcotest.test_case "hit equivalence" `Quick
            test_spatial_hit_equiv;
          Alcotest.test_case "popup escape" `Quick
            test_spatial_hit_popup_escape;
          Alcotest.test_case "wide list" `Quick
            test_spatial_hit_wide_list ] ) ]
