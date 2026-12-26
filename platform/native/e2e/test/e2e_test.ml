(* Headless end-to-end coverage for the native backend pipeline:
   Lui_app.create → reducer_app → flush emits patch_batch →
   Lui_host.apply_batch → Lui_store mirror → Lui_paint → Lui_scene ops
   → stub renderer. Store-level create/insert/remove/move coverage
   uses hand-built patch batches on the same backend entry point. *)

open Alcotest
open Lui_e2e
open Lui_scene
open Lui_protocol

(* A custom extension renderer proving the extension dispatch path:
   emits a Hole op at the node's rect. *)
let () =
  Lui_paint.register_extension ~identifier:"test.hole"
    { paint =
        (fun _hooks _store _node r ->
          [ Hole
              { hrect = r; hradii = (0., 0., 0., 0.);
                hcontinuous = false; hopacity = 1. } ]) }

let boot () =
  let h = E2e_harness.create () in
  let backend = E2e_harness.backend h (generic_profile ()) in
  let app =
    Lui_app.create backend E2e_app.initial E2e_app.update E2e_app.view
  in
  check bool "start" true (Lui_app.start app);
  check bool "initial flush" true (Lui_app.flush app);
  (h, app)

let require_id = function
  | Some id -> id
  | None -> fail "node not found"

let kind_id store kind =
  match E2e_harness.kind_nodes store kind with
  | id :: _ -> id
  | [] -> fail ("no node of kind " ^ kind)

let ops_named name ops =
  List.filter (fun o -> E2e_harness.op_name o = name) ops

(* ---------- app pipeline ---------- *)

let test_boot_pipeline () =
  let h, _app = boot () in
  let store = E2e_harness.store h in
  check int "generation 1" 1 (Lui_store.generation store);
  check int "node count" 12 (Lui_store.node_count store);
  check (list int) "single root" [ 1 ] (Lui_store.root_ids store);
  check string "root kind" "column" (Lui_store.kind store 1);
  check int "columns" 1 (List.length (E2e_harness.kind_nodes store "column"));
  check int "texts" 3 (List.length (E2e_harness.kind_nodes store "text"));
  check int "fields" 1
    (List.length (E2e_harness.kind_nodes store "text-field"));
  check int "buttons" 5
    (List.length (E2e_harness.kind_nodes store "button"));
  check int "rows" 2 (List.length (E2e_harness.kind_nodes store "row"));
  let fid = kind_id store "text-field" in
  check string "field placeholder" "new item"
    (match Lui_store.prop store fid "placeholder" with
     | Some (StringValue s) -> s
     | _ -> "");
  check string "add button text" "add"
    (E2e_harness.text_prop store
       (require_id (E2e_harness.find_text_id store "button" "add")));
  check string "add button background" "#3366ff"
    (match Lui_store.prop store
             (require_id (E2e_harness.find_text_id store "button" "add"))
             "background" with
     | Some (StringValue s) -> s
     | _ -> "");
  check bool "repaint wanted" true (E2e_harness.wants_repaint h);
  let ops = E2e_harness.repaint h in
  check bool "repaint clears dirty" false (E2e_harness.wants_repaint h);
  check (list string) "op sequence"
    [ "glyphs"; "fill"; "glyphs"; "fill"; "glyphs"; "glyphs";
      "fill"; "fill"; "glyphs"; "fill"; "fill"; "glyphs"; "glyphs";
      "fill"; "fill"; "glyphs"; "fill"; "fill"; "glyphs" ]
    (E2e_harness.op_names ops);
  check int "one frame" 1 (E2e_harness.cap h).frames;
  check int "pixel bytes" (320 * 240 * 4) (E2e_harness.cap h).bytes;
  (match
     (* the add button's #3366ff fill among the frame's fills *)
     List.find_opt
       (function
         | Lui_scene.Fill f ->
           f.fcolor.r = 51 && f.fcolor.g = 102 && f.fcolor.b = 255
         | _ -> false)
       ops
   with
   | Some (Fill f) ->
     let add = require_id (E2e_harness.find_text_id store "button" "add") in
     let r = E2e_harness.rect_of h add in
     check (float 0.001) "fill x" r.x f.frect.x;
     check (float 0.001) "fill w" r.w f.frect.w
   | _ -> fail "expected the add-button fill op")

let test_text_changed () =
  let h, app = boot () in
  let store = E2e_harness.store h in
  ignore (Lui_store.drain_dirty store);
  let fid = kind_id store "text-field" in
  check bool "dispatch text" true
    (Lui_app.dispatch_event app (TextChanged (fid, "gamma")));
  check bool "flush" true (Lui_app.flush app);
  let m : E2e_app.model = Lui_app.model app in
  check string "model draft" "gamma" m.E2e_app.draft;
  check string "field prop" "gamma" (E2e_harness.text_prop store fid);
  ignore (require_id (E2e_harness.find_text_id store "text" "items=2 draft=gamma"));
  let dirty = Lui_store.drain_dirty store in
  check bool "field marked dirty" true (List.mem fid dirty);
  let ops = E2e_harness.repaint h in
  check int "glyph ops" 9 (List.length (ops_named "glyphs" ops));
  match ops with
  | Glyphs g :: _ ->
    check int "summary len" (String.length "items=2 draft=gamma") g.gend
  | _ -> fail "first op must be the summary glyphs"

let test_press_add_remove_promote () =
  let h, app = boot () in
  let store = E2e_harness.store h in
  ignore (Lui_store.drain_dirty store);
  let fid = kind_id store "text-field" in
  ignore (Lui_app.dispatch_event app (TextChanged (fid, "gamma")));
  ignore (Lui_app.flush app);
  ignore (Lui_store.drain_dirty store);
  let add = require_id (E2e_harness.find_text_id store "button" "add") in
  check bool "dispatch press" true (Lui_app.dispatch_event app (Press add));
  check bool "flush" true (Lui_app.flush app);
  let m : E2e_app.model = Lui_app.model app in
  check (list string) "items" [ "alpha"; "beta"; "gamma" ] m.E2e_app.items;
  check int "nodes" 16 (Lui_store.node_count store);
  let kids = Lui_store.child_ids store 1 in
  check int "column children" 6 (List.length kids);
  let gamma_row = List.nth kids 5 in
  check string "gamma label" "item:gamma"
    (match Lui_store.child_ids store gamma_row with
     | c :: _ -> E2e_harness.text_prop store c
     | [] -> "");
  let dirty = Lui_store.drain_dirty store in
  check bool "new row dirty" true (List.mem gamma_row dirty);
  let ops = E2e_harness.repaint h in
  check (list string) "op sequence"
    [ "glyphs"; "fill"; "glyphs"; "fill"; "glyphs"; "glyphs";
      "fill"; "fill"; "glyphs"; "fill"; "fill"; "glyphs"; "glyphs";
      "fill"; "fill"; "glyphs"; "fill"; "fill"; "glyphs"; "glyphs";
      "fill"; "fill"; "glyphs"; "fill"; "fill"; "glyphs" ]
    (E2e_harness.op_names ops);

  (* promote moves the gamma row to the front of the keyed list *)
  let up = require_id (E2e_harness.find_text_id store "button" "^-gamma") in
  ignore (Lui_app.dispatch_event app (Press up));
  ignore (Lui_app.flush app);
  let m : E2e_app.model = Lui_app.model app in
  check (list string) "items reordered" [ "gamma"; "alpha"; "beta" ]
    m.E2e_app.items;
  let row_texts =
    Lui_store.child_ids store 1
    |> List.filter (fun id -> Lui_store.kind store id = "row")
    |> List.map (fun r ->
        match Lui_store.child_ids store r with
        | c :: _ -> E2e_harness.text_prop store c
        | [] -> "")
  in
  check (list string) "row order" [ "item:gamma"; "item:alpha"; "item:beta" ]
    row_texts;

  (* delete drops the row subtree from the store *)
  let beta_row =
    match Lui_store.parent store
            (require_id (E2e_harness.find_text_id store "text" "item:beta"))
    with
    | Some p -> p
    | None -> fail "beta text has no parent"
  in
  let beta_kids = Lui_store.child_ids store beta_row in
  let del = require_id (E2e_harness.find_text_id store "button" "x-beta") in
  ignore (Lui_app.dispatch_event app (Press del));
  ignore (Lui_app.flush app);
  let m : E2e_app.model = Lui_app.model app in
  check (list string) "items" [ "gamma"; "alpha" ] m.E2e_app.items;
  check int "nodes" 12 (Lui_store.node_count store);
  check bool "row gone" false (Lui_store.mem store beta_row);
  List.iter
    (fun c -> check bool "child gone" false (Lui_store.mem store c))
    beta_kids;
  let dirty = Lui_store.drain_dirty store in
  List.iter
    (fun c -> check bool "dropped id dirty" true (List.mem c dirty))
    (beta_row :: beta_kids)

let test_unsupported_event_rejected () =
  let _h, app = boot () in
  let store = E2e_harness.store _h in
  let fid = kind_id store "text-field" in
  check_raises "value change on text-field"
    (Invalid_argument "event is unsupported by node kind")
    (fun () -> ignore (Lui_app.dispatch_event app (ValueChanged (fid, 0.5))));
  check_raises "press on text-field"
    (Invalid_argument "event is unsupported by node kind")
    (fun () -> ignore (Lui_app.dispatch_event app (Press fid)))

let test_echo_suppressed () =
  let _h, app = boot () in
  let store = E2e_harness.store _h in
  let fid = kind_id store "text-field" in
  (* re-reporting the current value is an echo: dispatched but the
     handler is suppressed, so no model change and no new batch *)
  check bool "echo dispatched" true
    (Lui_app.dispatch_event app (TextChanged (fid, "")));
  check bool "flush" true (Lui_app.flush app);
  check int "no new generation" 1 (Lui_store.generation store)

let test_dispose () =
  let h, app = boot () in
  check bool "dispose" true (Lui_app.dispose app);
  check bool "disposed" true (Lui_app.disposed app);
  check int "store emptied" 0 (Lui_store.node_count (E2e_harness.store h))

(* ---------- store / scene half: hand-built patch batches ---------- *)

let scene_batch =
  { generation = 1;
    ops =
      [ CreateNode (1, Scroll);
        CreateNode (2, Box);
        SetProp (2, BackgroundValue, StringValue "#ff0000");
        CreateNode (3, Box);
        SetProp (3, BackgroundValue, StringValue "accent");
        CreateNode (4, Image);
        CreateNode (5, Box);
        SetProp (5, Shadow, StringValue "card");
        SetProp (5, BackgroundValue, StringValue "#00ff00");
        InsertChild (1, 2, 0);
        InsertChild (1, 3, 1);
        InsertChild (1, 4, 2);
        InsertChild (1, 5, 3);
        CreateExtension (8, "test.hole", "");
        SetExtensionProp (8, "w", IntValue 1);
        InsertChild (1, 8, 4);
        CreateNode (6, Column);
        SetProp (6, Visible, BoolValue false);
        CreateNode (7, Box);
        SetProp (7, BackgroundValue, StringValue "#0000ff");
        InsertChild (6, 7, 0) ] }

let test_scene_ops () =
  let h = E2e_harness.create () in
  let store = E2e_harness.store h in
  check bool "apply" true (E2e_harness.apply_batch h scene_batch);
  check int "node count" 8 (Lui_store.node_count store);
  check (list int) "roots" [ 1; 6 ] (Lui_store.root_ids store);
  check (list int) "scroll children" [ 2; 3; 4; 5; 8 ]
    (Lui_store.child_ids store 1);
  check string "ext kind" "extension:test.hole" (Lui_store.kind store 8);
  check (option string) "ext id" (Some "test.hole")
    (Lui_store.ext_id store 8);
  let ops = E2e_harness.repaint h in
  check (list string) "op sequence"
    [ "push_clip"; "fill"; "fill"; "image"; "shadow"; "fill"; "hole";
      "pop_clip" ]
    (E2e_harness.op_names ops);
  let clip = match List.hd ops with
    | Push_clip c -> c
    | _ -> fail "first op must be push_clip"
  in
  let r1 = E2e_harness.rect_of h 1 in
  check (float 0.001) "clip x" r1.x clip.crect.x;
  check (float 0.001) "clip h" r1.h clip.crect.h;
  let fills = ops_named "fill" ops in
  (match fills with
   | [ Fill f2; Fill f3; Fill f5 ] ->
     check int "fill2 r" 255 f2.fcolor.r;
     check int "fill3 accent r" 10 f3.fcolor.r;
     check int "fill3 accent g" 20 f3.fcolor.g;
     check int "fill5 g" 255 f5.fcolor.g;
     let r5 = E2e_harness.rect_of h 5 in
     check (float 0.001) "fill5 y" r5.y f5.frect.y
   | _ -> fail "expected three fills");
  (match ops_named "image" ops with
   | [ Image i ] ->
     check int "image w" 2 i.iimage.iw;
     let r4 = E2e_harness.rect_of h 4 in
     check (float 0.001) "image x" r4.x i.irect2.x
   | _ -> fail "expected one image op");
  (match ops_named "shadow" ops with
   | [ Shadow s ] ->
     let r5 = E2e_harness.rect_of h 5 in
     check (float 0.001) "shadow dy" (r5.y +. 2.) s.srect.y;
     check (float 0.001) "shadow blur" 6. s.sblur;
     check int "shadow alpha" 80 s.scolor.a;
     check bool "not inset" false s.sinset
   | _ -> fail "expected one shadow op");
  (match ops_named "hole" ops with
   | [ Hole hole ] ->
     let r8 = E2e_harness.rect_of h 8 in
     check (float 0.001) "hole y" r8.y hole.hrect.y
   | _ -> fail "expected one hole op");
  (* invisible subtree emits nothing: node 7's #0000ff never appears *)
  check bool "invisible skipped" true
    (List.for_all
       (fun o ->
         match o with
         | Fill f -> not (f.fcolor.b = 255 && f.fcolor.r = 0 && f.fcolor.g = 0)
         | _ -> true)
       ops)

let test_move_remove_drop () =
  let h = E2e_harness.create () in
  let store = E2e_harness.store h in
  ignore (E2e_harness.apply_batch h scene_batch);
  ignore (Lui_store.drain_dirty store);

  (* move: reorder children inside the scroll node *)
  ignore (E2e_harness.apply_batch h
            { generation = 2; ops = [ MoveChild (1, 3, 0) ] });
  check (list int) "moved order" [ 3; 2; 4; 5; 8 ]
    (Lui_store.child_ids store 1);
  let dirty = Lui_store.drain_dirty store in
  check bool "parent dirty" true (List.mem 1 dirty);
  check bool "child dirty" true (List.mem 3 dirty);
  let ops = E2e_harness.repaint h in
  (match ops with
   | _clip :: Fill f :: _ ->
     check int "first fill is accent" 10 f.fcolor.r
   | _ -> fail "expected clip then fill");

  (* remove: orphan node 4 becomes a forest root and keeps painting *)
  ignore (E2e_harness.apply_batch h
            { generation = 3; ops = [ RemoveChild (1, 4) ] });
  check (list int) "after remove" [ 3; 2; 5; 8 ] (Lui_store.child_ids store 1);
  check (option int) "node4 parent" None (Lui_store.parent store 4);
  check bool "node4 is root" true (List.mem 4 (Lui_store.root_ids store));
  let ops = E2e_harness.repaint h in
  check int "image still paints" 1 (List.length (ops_named "image" ops));
  ignore (Lui_store.drain_dirty store);

  (* drop: subtree gone, ids marked dirty *)
  ignore (E2e_harness.apply_batch h
            { generation = 4; ops = [ DropNode 5 ] });
  check bool "dropped" false (Lui_store.mem store 5);
  check (list int) "after drop" [ 3; 2; 8 ] (Lui_store.child_ids store 1);
  let dirty = Lui_store.drain_dirty store in
  check bool "dropped id dirty" true (List.mem 5 dirty);
  (* The .mli says a drop marks the removed id AND its old parent
     dirty — fixed after e2e flagged the gap. *)
  check bool "old parent dirty" true (List.mem 1 dirty);
  let ops = E2e_harness.repaint h in
  check int "no shadow now" 0 (List.length (ops_named "shadow" ops))

(* Real layout, not the stub: a padded/gapped column holding a
   padded/gapped row. The first e2e assertions on numeric flex output —
   every offset below is derived from the wire props, nothing is
   hand-placed. *)
let test_real_layout_positions () =
  let h = E2e_harness.create () in
  ignore
    (E2e_harness.apply_batch h
       { generation = 1;
         ops =
           [ CreateNode (1, Column);
             SetProp (1, PaddingValue, IntValue 8);
             SetProp (1, Gap, IntValue 4);
             CreateNode (2, Row);
             SetProp (2, HeightValue, IntValue 40);
             SetProp (2, PaddingValue, IntValue 6);
             SetProp (2, Gap, IntValue 2);
             InsertChild (1, 2, 0);
             CreateNode (3, Box);
             SetProp (3, WidthValue, IntValue 20);
             SetProp (3, HeightValue, IntValue 10);
             InsertChild (2, 3, 0);
             CreateNode (4, Box);
             SetProp (4, WidthValue, IntValue 30);
             SetProp (4, HeightValue, IntValue 10);
             InsertChild (2, 4, 1);
             CreateNode (5, Box);
             SetProp (5, HeightValue, IntValue 12);
             InsertChild (1, 5, 1) ] });
  ignore (E2e_harness.repaint h);
  let check_rect id x y w hgt =
    let r = E2e_harness.rect_of h id in
    check (float 0.001) (Printf.sprintf "id%d x" id) x r.x;
    check (float 0.001) (Printf.sprintf "id%d y" id) y r.y;
    check (float 0.001) (Printf.sprintf "id%d w" id) w r.w;
    check (float 0.001) (Printf.sprintf "id%d h" id) hgt r.h
  in
  (* the column root grows into the whole 320x240 frame *)
  check_rect 1 0. 0. 320. 240.;
  (* the row sits inside the column's 8px padding, stretched on cross *)
  check_rect 2 8. 8. 304. 40.;
  (* row children: content origin 8+6, laid along main axis with gap 2 *)
  check_rect 3 14. 14. 20. 10.;
  check_rect 4 36. 14. 30. 10.;
  (* second column child: after the 40px row plus the 4px column gap *)
  check_rect 5 8. 52. 304. 12.

let test_invalid_ops_ignored () =
  let h = E2e_harness.create () in
  let store = E2e_harness.store h in
  let accepted =
    E2e_harness.apply_batch h
      { generation = 1;
        ops =
          [ SetProp (99, Gap, IntValue 4);
            RemoveProp (99, Gap);
            InsertChild (1, 99, 0);
            RemoveChild (1, 99);
            DropNode 99 ] }
  in
  check bool "structural ops on missing ids reject the batch" false accepted;
  check int "empty store" 0 (Lui_store.node_count store);
  (* Rejection rolls the batch back — nothing is dirtied. *)
  check int "nothing dirtied" 0
    (List.length (Lui_store.drain_dirty store))

let test_host_flags_and_resize () =
  let h = E2e_harness.create () in
  check bool "clean" false (E2e_harness.wants_repaint h);
  check bool "apply" true
    (E2e_harness.apply_batch h
       { generation = 1; ops = [ CreateNode (1, Box) ] });
  check bool "dirty" true (E2e_harness.wants_repaint h);
  ignore (E2e_harness.repaint h);
  check bool "clean again" false (E2e_harness.wants_repaint h);
  E2e_harness.resize h ~width:64 ~height:48 ~scale:2.;
  check bool "resize dirty" true (E2e_harness.wants_repaint h);
  ignore (E2e_harness.repaint h);
  let cap = E2e_harness.cap h in
  check int "resized bytes" (64 * 48 * 4) cap.bytes;
  check int "scene width" 64 (E2e_harness.scene h).width;
  check (float 0.001) "scene scale" 2. (E2e_harness.scene h).scale

let moving_tab () =
  let host = Lui_host.create ~hooks:Lui_paint.default_hooks ~layout:(module Lui_layout)
      ~renderer:{name="tab-test";render=(fun _ -> Bytes.empty)}
      ~width:320 ~height:64 ~scale:1. () in
  let apply ops =
    check bool "apply tab layout" true (Lui_host.apply_batch host {generation=1;ops}) in
  apply [CreateNode (1,Root); CreateNode (2,Row); InsertChild (1,2,0);
         CreateNode (3,Box); SetProp (3,WidthValue,IntValue 120);
         SetProp (3,HeightValue,IntValue 40);
         SetProp (3,BackgroundValue,StringValue "#ff0000");
         SetProp (3,Transition,StringValue "layout 1s linear");
         InsertChild (2,3,0); CreateNode (4,Box);
         SetProp (4,WidthValue,IntValue 120); InsertChild (2,4,1)];
  let frame now =
    Lui_host.tick host ~now;
    ignore (Lui_host.repaint host);
    List.find_map (function
        | Fill f when f.fcolor.r=255 && f.fcolor.g=0 -> Some f.frect.x
        | _ -> None) (Lui_host.scene host).ops |> Option.get in
  ignore (frame 0.);
  apply [MoveChild (2,3,1)];
  ignore (frame 0.);
  host, frame, (fun () -> apply [MoveChild (2,3,0)])

let test_tab_reorder () =
  let _, frame, _ = moving_tab () in
  check (float 0.01) "moving" 60. (frame 0.5);
  check (float 0.01) "final painted position" 120. (frame 1.);
  let _, frame, reverse = moving_tab () in
  ignore (frame 0.5);
  reverse ();
  check (float 0.01) "retarget starts at visible position" 60. (frame 0.5);
  check (float 0.01) "retarget restarts the clock" 45. (frame 0.75);
  let host, frame, _ = moving_tab () in
  ignore (frame 0.5);
  Lui_host.set_reduced_motion host true;
  check (float 0.01) "reduced motion snaps to target" 120. (frame 0.6)

let image_host scale bitmap =
  let hooks={Lui_paint.default_hooks with image_of=(fun id -> if id=3 then !bitmap else None)} in
  let host=Lui_host.create ~hooks ~layout:(module Lui_layout)
    ~renderer:{name="image-test";render=(fun _ -> Bytes.empty)}
    ~width:(int_of_float (640. *. scale)) ~height:(int_of_float (480. *. scale)) ~scale () in
  ignore (Lui_host.apply_batch host {generation=1;ops=[CreateNode (1,Root);CreateNode (2,Column);
    InsertChild (1,2,0);SetProp (2,CrossAlignment,StringValue "start");
    CreateNode (3,Image);InsertChild (2,3,0);SetProp (3,UrlValue,StringValue "https://example.test/cover.png")]});
  host

let image_bitmap ()=Lui_scene.new_image ~w:192 ~h:144 (Bytes.make (192*144*4) '\255')
let image_size host scale width height =
  ignore (Lui_host.repaint host);
  let rect=Option.get (Lui_host.layout_rect host 3) in
  check (float 0.01) "image width" (Float.round (width *. scale)) rect.w;
  check (float 0.01) "image height" (Float.round (height *. scale)) rect.h

let test_image_intrinsic_frames () =
  List.iter (fun scale ->
    let host=image_host scale (ref (Some (image_bitmap ()))) in
    let apply ops=ignore (Lui_host.apply_batch host {generation=1;ops}) in
    image_size host scale 192. 144.;
    apply [SetProp (3,WidthValue,IntValue 70)];image_size host scale 70. 52.5;
    apply [SetProp (3,HeightValue,StringValue "auto")];image_size host scale 70. 52.5;
    apply [RemoveProp (3,WidthValue);SetProp (3,HeightValue,IntValue 36)];
    image_size host scale 48. 36.;
    apply [SetProp (3,WidthValue,IntValue 70);SetProp (3,HeightValue,IntValue 20)];
    image_size host scale 70. 20.;
    apply [SetProp (3,HeightValue,IntValue 0)];image_size host scale 70. 0.;
    apply [RemoveProp (3,WidthValue);RemoveProp (3,HeightValue);SetProp (3,MaxWidth,IntValue 96)];
    image_size host scale 96. 72.;
    apply [RemoveProp (3,MaxWidth);SetProp (3,MaxHeight,IntValue 36)];
    image_size host scale 48. 36.) [1.;2.]

let test_image_arrival_and_memo () =
  List.iter (fun scale ->
    let bitmap=ref None in
    let host=image_host scale bitmap in
    ignore (Lui_host.apply_batch host {generation=1;ops=[SetProp (3,WidthValue,IntValue 70)]});
    image_size host scale 70. 0.;
    bitmap:=Some (image_bitmap ());Lui_host.invalidate_layout host;Lui_host.note_paint host 3;
    image_size host scale 70. 52.5;
    check bool "ready image reaches scene" true
      (List.exists (function Lui_scene.Image op -> op.iimage=Option.get !bitmap | _ -> false)
        (Lui_host.scene host).ops);
    let rect=Option.get (Lui_host.layout_rect host 3) in
    for _=1 to 10 do ignore (Lui_host.repaint host) done;
    check (float 0.01) "idle retains image geometry" rect.h
      (Option.get (Lui_host.layout_rect host 3)).h;
    bitmap:=None;Lui_host.invalidate_layout host;Lui_host.note_paint host 3;
    image_size host scale 70. 0.) [1.;2.]

let test_image_crop_intrinsic () =
  List.iter (fun scale ->
    let host=image_host scale (ref (Some (image_bitmap ()))) in
    ignore (Lui_host.apply_batch host {generation=1;ops=[SetProp (3,WidthValue,IntValue 70)]});
    image_size host scale 70. 52.5;
    ignore (Lui_host.apply_batch host {generation=1;ops=[SetProp (3,SourceX,FloatValue 16.);SetProp (3,SourceY,FloatValue 8.);
      SetProp (3,SourceWidth,FloatValue 80.);SetProp (3,SourceHeight,FloatValue 40.)]});
    image_size host scale 70. 35.;
    check bool "crop reaches scene" true (List.exists (function
      | Lui_scene.Image op -> op.isrc=Lui_scene.rect 16. 8. 80. 40. | _ -> false)
      (Lui_host.scene host).ops);
    ignore (Lui_host.apply_batch host {generation=1;ops=[RemoveProp (3,SourceX);RemoveProp (3,SourceY);
      RemoveProp (3,SourceWidth);RemoveProp (3,SourceHeight)]});
    image_size host scale 70. 52.5) [1.;2.]

let () =
  run "lui_e2e"
    [ ("images",[test_case "intrinsic frames" `Quick test_image_intrinsic_frames;
        test_case "arrival and memo" `Quick test_image_arrival_and_memo;
        test_case "intrinsic crop" `Quick test_image_crop_intrinsic]);
      ("app",
       [ test_case "boot pipeline" `Quick test_boot_pipeline;
         test_case "text changed" `Quick test_text_changed;
         test_case "add/remove/promote" `Quick test_press_add_remove_promote;
         test_case "unsupported event" `Quick test_unsupported_event_rejected;
         test_case "echo suppressed" `Quick test_echo_suppressed;
         test_case "dispose" `Quick test_dispose ]);
      ("store+scene",
       [ test_case "tab reorder" `Quick test_tab_reorder;
         test_case "scene ops" `Quick test_scene_ops;
         test_case "real layout positions" `Quick test_real_layout_positions;
         test_case "move/remove/drop" `Quick test_move_remove_drop;
         test_case "invalid ops" `Quick test_invalid_ops_ignored;
         test_case "host flags+resize" `Quick test_host_flags_and_resize ]) ]
