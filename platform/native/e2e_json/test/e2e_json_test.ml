(* Discovers every *.json under ../scenarios (copied into the build
   tree by the dune "deps" clause) and runs each as one alcotest case,
   so adding a scenario file is the whole workflow. *)

let scenario_dir = "../scenarios"

let is_scenario f = Filename.check_suffix f ".json"

let virtual_window_event_payload () =
  let module Scenario = Lui_e2e_json.E2e_json_scenario in
  List.iter (fun (node, generation, first, last, pins) ->
    let event = Lui_protocol.VirtualWindow (node, generation, first, last, pins) in
    let expected = `Assoc
      [ "kind", `String "virtual-window"; "node", `Int node;
        "generation", `Int generation; "first", `Int first; "last", `Int last;
        "pins", `List (List.map (fun node -> `Int node) pins) ] in
    List.iter (fun actual ->
      Alcotest.(check string) "typed window payload preserves every integer field"
        (Yojson.Safe.to_string expected) (Yojson.Safe.to_string actual))
      [Scenario.event_json event; Scenario.action_json (Lui_window.Dispatch event)])
    [42, 7, 50_000, 50_009, [17; 23]; 3, 1, 0, 0, []]

let current_event_payloads () =
  let module Scenario = Lui_e2e_json.E2e_json_scenario in
  let events =
    [ Lui_protocol.FocusWithinChanged (42, true),
      `Assoc ["kind", `String "focus-within-changed"; "node", `Int 42;
              "focused", `Bool true]
    ; Lui_protocol.VirtualRetention (7, 3, "retained"),
      `Assoc ["kind", `String "virtual-retention"; "node", `Int 7;
              "epoch", `Int 3; "receipt", `String "retained"] ]
  in
  List.iter (fun (event, expected) ->
    List.iter (fun actual ->
      Alcotest.(check string) "current event contract survives recording"
        (Yojson.Safe.to_string expected) (Yojson.Safe.to_string actual))
      [Scenario.event_json event; Scenario.action_json (Lui_window.Dispatch event)])
    events

(* Exercise the drivers' real layout -> paint -> hit mirror -> indexed
   dispatch pipeline, rather than manufacturing boxes for a query test. *)
let positioned_scene () =
  let open Lui_protocol in
  let open Lui_window in
  let text : Assembly.text = {
    measure = (fun _ _ -> 0.,0.); text_ops = (fun _ _ _ _ -> []);
    hit_text = (fun _ _ ~lx:_ ~ly:_ ~lw:_ ~lh:_ -> 0);
    caret_ops = (fun _ _ ~lw:_ ~lh:_ -> Ui.{c_before=Fun.id; c_after=Fun.id;
      c_up=Fun.id; c_down=Fun.id; c_rect=(fun _ -> 0.,0.,0.)}) } in
  let a = Assembly.create ~layout:(module Lui_layout) ~scale_cell:(ref 2.) ~text
      ~renderer:{Lui_host.name="scene"; render=(fun _ -> Bytes.empty)} ~width:400 ~height:300 () in
  let store = Assembly.store a in
  let patch ops = Lui_store.apply_batch store {generation=1;ops}; ignore (Assembly.repaint a) in
  let node id kind parent index props = CreateNode (id,kind) ::
    List.map (fun (p,v) -> SetProp (id,p,v)) props @
    (if parent = 0 then [] else [InsertChild (parent,id,index)]) in
  let i x = IntValue x and f x = FloatValue x and on = BoolValue true in
  patch (node 1 Column 0 0 [PaddingValue,i 10; Gap,i 0]
    @ node 2 Row 1 0 [HeightValue,i 80; Gap,i 0]
    @ node 3 Box 2 0 [WidthValue,i 20]
    @ node 30 Column 3 0 [GrowValue,f 1.;Gap,i 0]
    @ node 31 Row 30 0 [GrowValue,f 1.;PointerEnabled,on;PointerDownEnabled,on]
    @ node 32 Column 31 0 [GrowValue,f 1.]
    @ node 33 Box 32 0 [GrowValue,f 1.;PointerEnabled,on]
    @ node 4 Column 2 1 [WidthValue,i 120; Gap,i 0]
    @ node 5 Overlay 4 0 [HeightValue,i 60; PaddingValue,i 4]
    @ node 6 Box 5 0 []
    @ node 7 Row 5 1 [PopupX,f (-8.); PopupY,f 5.; WidthValue,i 40; HeightValue,i 28;
        Layer,i 3; PointerEnabled,on; PointerDownEnabled,on; PointerCapture,on; PressEnabled,on;
        BackgroundValue,StringValue "#ff0000"]
    @ node 8 Column 7 0 [GrowValue,f 1.]
    @ node 9 Box 8 0 [GrowValue,f 1.;PointerEnabled,on]
    @ node 10 Box 5 2 [PopupX,f 0.;PopupY,f 5.;WidthValue,i 40;HeightValue,i 28;
        PointerEnabled,on;PointerDownEnabled,on; BackgroundValue,StringValue "#0000ff"]);
  let frame id = Rects.get (Assembly.rects a) id in
  let origin id x y = let r = frame id in
    Alcotest.(check (pair (float 0.) (float 0.))) "absolute device origin" (x,y) (r.x,r.y) in
  origin 5 60. 20.; origin 7 52. 38.; origin 9 52. 38.;
  let down x y = Assembly.handle a (Input.Button_down (x,y,Input.Left,1,Input.mods_none)) in
  let up x y = Assembly.handle a (Input.Button_up (x,y,Input.Left,Input.mods_none)) in
  let expect_down id x y = Alcotest.(check bool) "dispatch to actual down handler" true
    (List.exists (function Dispatch (PointerDown (n,d)) -> n=id && d.x=x && d.y=y | _ -> false) (down x y)) in
  expect_down 31 12. 15.; ignore (up 12. 15.); (* fully tiled, no absolute placement *)
  expect_down 7 27. 20.; (* visible region to the left of overlay bounds *)
  Alcotest.(check bool) "move beyond overlay stays captured" true
    (List.exists (function Dispatch (PointerMove (7,d)) -> d.x=180. | _ -> false)
       (Assembly.handle a (Input.Move (180.,145.))));
  Alcotest.(check bool) "release stays captured" true
    (List.exists (function Dispatch (PointerUp (7,_)) -> true | _ -> false) (up 180. 145.));
  expect_down 7 27. 20.;
  Alcotest.(check bool) "escape cancels capture" true
    (List.exists (function Dispatch (PointerCancel (7,_)) -> true | _ -> false)
       (Assembly.handle a (Input.Key_down (Input.Escape,Input.mods_none,false))));
  Alcotest.(check bool) "no release after cancel" false
    (List.exists (function Dispatch (PointerUp _) -> true | _ -> false) (up 27. 20.));
  let colors () = List.filter_map (function Lui_scene.Fill f when
      f.fcolor = Lui_scene.color 255 0 0 255 || f.fcolor = Lui_scene.color 0 0 255 255 -> Some f.fcolor
    | _ -> None) (Lui_host.scene (Assembly.host a)).ops in
  let check_order red_first = let red = Lui_scene.color 255 0 0 255 and blue = Lui_scene.color 0 0 255 255 in
    Alcotest.(check bool) "retained fill order" true (colors () = (if red_first then [red;blue] else [blue;red])) in
  check_order false; expect_down 7 36. 24.;
  Alcotest.(check bool) "captured release is not also a click" false
    (List.exists (function Dispatch (Press _ | PressDetail _) -> true | _ -> false) (up 36. 24.));
  patch (node 11 Button 9 0 [WidthValue,i 20;HeightValue,i 14;PressEnabled,on]);
  Alcotest.(check bool) "button inside titlebar does not start a drag" false
    (List.exists (function Dispatch (PointerDown (7,_)) -> true | _ -> false) (down 36. 24.));
  Alcotest.(check bool) "nested button receives the click" true
    (List.exists (function Dispatch (Press 11) -> true | _ -> false) (up 36. 24.));
  patch [SetProp (7,Layer,i 0)]; check_order true; expect_down 10 36. 24.; ignore (up 36. 24.);
  patch [SetProp (7,Layer,i (-3))]; check_order true;
  patch [SetProp (7,Layer,i 5)]; check_order false; expect_down 7 50. 25.; ignore (up 50. 25.);
  Alcotest.(check (list int)) "raising panels does not reorder the tree" [6;7;10] (Lui_store.child_ids store 5);
  patch [SetProp (7,ClampToOverlay,on);SetProp (7,PopupX,f 200.);SetProp (7,PopupY,f (-10.))];
  origin 7 212. 28.; origin 9 212. 28.;
  patch [SetProp (4,WidthValue,i 80)]; origin 7 132. 28.;
  (* A relatively inset row inside a tiled scroller must move its descendants
     as well, and the scroller's absolute children must keep the scroll shift. *)
  patch (node 20 Column 1 1 [HeightValue,i 40;Overflow,StringValue "auto";Gap,i 0]
    @ node 21 Row 20 0 [HeightValue,i 100;ShrinkValue,f 0.;Position,StringValue "relative";InsetLeft,f 4.]
    @ node 22 Box 21 0 [Position,StringValue "absolute";InsetTop,f 25.;InsetLeft,f 7.;
        WidthValue,i 40;HeightValue,i 12;PointerEnabled,on;PointerDownEnabled,on]
    @ node 23 Box 21 1 [Position,StringValue "fixed";InsetTop,f 105.;InsetLeft,f 100.;
        WidthValue,i 10;HeightValue,i 10;PointerEnabled,on;PointerDownEnabled,on]);
  ignore (Ui.scroll_to (Assembly.ui a) store 20 40.); ignore (Assembly.repaint a);
  origin 21 28. 140.; origin 22 42. 190.; expect_down 22 24. 99.; ignore (up 24. 99.);
  origin 23 200. 210.; expect_down 23 102. 107.; ignore (up 102. 107.);
  expect_down 7 95. 30.;
  patch ([RemoveChild (5,7); DetachSubtree 7] @ node 7 Box 5 2
    [PopupX,f 30.;WidthValue,i 24;HeightValue,i 24;PointerEnabled,on;PointerCapture,on]);
  let moved = Assembly.handle a (Input.Move (180.,145.)) in
  let released = up 180. 145. in
  Alcotest.(check bool) "reused id never inherits the old capture" false
    (List.exists (function Dispatch (PointerMove (7,_) | PointerUp (7,_)) -> true | _ -> false)
       (moved @ released))

let () =
  let files =
    Sys.readdir scenario_dir |> Array.to_list
    |> List.filter is_scenario |> List.sort String.compare
  in
  if files = [] then
    failwith (Printf.sprintf "no scenarios found in %s" scenario_dir);
  Alcotest.run "e2e_json"
    [ ("positioned scenes", [Alcotest.test_case "nested, scrolled, overlapping panels" `Quick positioned_scene]);
      ("event serialization",
        [ Alcotest.test_case "virtual window payload" `Quick virtual_window_event_payload
        ; Alcotest.test_case "current event payloads" `Quick current_event_payloads ]);
      ( "scenarios"
      , List.map
          (fun f ->
            Alcotest.test_case f `Quick (fun () ->
                Lui_e2e_json.E2e_json_scenario.run_file
                  (Filename.concat scenario_dir f)))
          files ) ]
