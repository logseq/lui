(* Layout glue tests: wire store → flex mirror → scene rects. *)

open Lui_protocol
open Alcotest

let batch ops = { generation = 1; ops }

let apply t ops = Lui_store.apply_batch t (batch ops)

let no_measure _id _w _h = None

let no_measure4 _id _text _w _h = None

let () = match Sys.getenv_opt "LUI_LAYOUT_TRACE_REPLAY" with
  | None -> ()
  | Some path ->
    let layout = Lui_layout.create () in
    let hidden_nodes = Hashtbl.create 16 in
    let hidden id = Hashtbl.mem hidden_nodes id in
    In_channel.with_open_bin path (fun channel ->
      let frame = ref 0 in
      let rec replay () = match (Marshal.from_channel channel :
          Lui_store.t * float * float * float * int list * (float * float) option) with
        | store,width,height,scale,hidden_ids,anchor ->
          incr frame;
          Hashtbl.reset hidden_nodes;
          List.iter (fun id -> Hashtbl.add hidden_nodes id ()) hidden_ids;
          Printf.printf "trace frame=%d nodes=%d\n%!" !frame (Lui_store.node_count store);
          Lui_layout.sync ~scale ~hidden ?ctx_anchor:anchor ~width ~height layout store;
          replay ()
        | exception End_of_file -> () in
      replay ())

let place f id = (f id).Lui_paint.p_rect

let eps = 0.01

let check_rect msg x y w h (r : Lui_scene.rect) =
  check (float eps) (msg ^ ".x") x r.x;
  check (float eps) (msg ^ ".y") y r.y;
  check (float eps) (msg ^ ".w") w r.w;
  check (float eps) (msg ^ ".h") h r.h

let check_some_rect msg x y w h = function
  | Some r -> check_rect msg x y w h r
  | None -> fail (msg ^ ": expected a rect")

(* All rows participate in one table column sizing pass. *)
let table_store () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (10, Table);
      CreateNode (20, TableRow); CreateNode (30, TableRow);
      InsertChild (1, 10, 0); InsertChild (10, 20, 0);
      InsertChild (10, 30, 1) ];
  List.iter
    (fun (row, index, cell, label, value) ->
      apply store
        [ CreateNode (cell, TableCell); CreateNode (label, Text);
          InsertChild (row, cell, index); InsertChild (cell, label, 0);
          SetProp (label, TextValue, StringValue value);
          SetProp (cell, GrowValue, FloatValue 1.) ])
    [20, 0, 21, 121, "80"; 20, 1, 22, 122, "20";
     30, 0, 31, 131, "40"; 30, 1, 32, 132, "60"];
  store

let table_measure scale _id text offered_w _offered_h =
  let natural = float_of_string text *. scale in
  let width = if Float.is_finite offered_w && offered_w > 0.
    then min natural offered_w else natural in
  Some (width, 20. *. scale *. ceil (natural /. max 1. width))

module Custom = Lui_custom_layout

let custom_store labels =
  let store = Lui_store.create () in
  apply store [ CreateNode (1, Root); CreateNode (2, Column);
                InsertChild (1, 2, 0); SetProp (2, PaddingValue, IntValue 10) ];
  List.iteri (fun i text ->
    let id = i + 3 in
    apply store [CreateNode (id, Text); SetProp (id, TextValue, StringValue text);
                 InsertChild (2, id, i)]) labels;
  store

let custom_row ~width:_ ~(sizes : Custom.size array) =
  let height = Array.fold_left (fun h (s : Custom.size) -> max h s.height) 0. sizes in
  let x = ref 0. in
  let frames = Array.map (fun (s : Custom.size) ->
    let f : Custom.frame = { x = !x; y = 0.; width = s.width; height } in
    x := !x +. s.width;
    f) sizes in
  { Custom.height; frames }

let test_custom_cards () =
  List.iter (fun scale ->
    let store = custom_store ["20"; "120"] in
    let layout = Lui_layout.create () in
    let measure = table_measure scale in
    let calls = ref 0 and ids = ref [||] and errors = ref [] in
    let algorithm order =
      ids := order;
      { Custom.widths = (fun ~width ~ideal ->
          incr calls;
          Array.make (Array.length ideal) (width /. float_of_int (Array.length ideal)));
        layout = custom_row }
    in
    let provider = function
      | 2 -> Some { Lui_layout.sizing = (fun _ -> Custom.Constrained); algorithm }
      | _ -> None
    in
    let sync w = Lui_layout.sync ~scale ~measure ~width:(scale *. w)
        ~height:(300. *. scale) layout store in
    let cell id x y w h = check_some_rect "custom child" (x *. scale)
      (y *. scale) (w *. scale) (h *. scale) (Lui_layout.rect layout id) in
    Lui_layout.set_custom_layout_provider layout
      ~on_error:(fun _ e -> errors := e :: !errors) (Some provider);
    sync 200.;
    cell 3 10. 10. 90. 40.;
    cell 4 100. 10. 90. 40.;
    check (array int) "source order" [|3;4|] !ids;
    let before = !calls in
    sync 200.;
    check int "memo hit" before !calls;
    sync 100.;
    cell 4 50. 10. 40. 60.;
    apply store [SetProp (4, TextValue, StringValue "20")];
    sync 100.;
    cell 3 10. 10. 40. 20.;
    apply store [MoveChild (2,4,0)];
    sync 100.;
    check (array int) "moved order" [|4;3|] !ids;
    cell 3 50. 10. 40. 20.;
    apply store [SetProp (4, DisplayValue, StringValue "none")];
    sync 100.;
    check (array int) "visible order" [|3|] !ids;
    cell 3 10. 10. 80. 20.;
    apply store [RemoveProp (4, DisplayValue)];
    sync 100.;
    cell 3 50. 10. 40. 20.;
    check int "valid plans" 0 (List.length !errors);
    apply store [SetProp (3, MinWidth, IntValue 60)];
    sync 100.;
    check bool "reject a frame below the child minimum" true
      (List.exists (function Custom.Invalid_frame 1 -> true | _ -> false) !errors);
    cell 3 10. 30. 80. 20.;
    apply store [RemoveProp (3, MinWidth)];
    Lui_layout.set_custom_layout_provider layout None;
    sync 100.;
    cell 3 10. 30. 80. 20.) [1.; 2.]

let test_custom_table_and_tags () =
  let store = custom_store ["100";"20";"30";"50"] in
  let engine = Lui_layout.create () in
  let measure = table_measure 1. in
  let sync () = Lui_layout.sync ~measure ~width:140. ~height:300. engine store in
  let cell id x y w h = check_some_rect "allocated cell" x y w h (Lui_layout.rect engine id) in
  let errors = ref [] in
  let bind widths layout =
    let algorithm _ = { Custom.widths; layout } in
    let spec = { Lui_layout.sizing = (fun _ -> Custom.Intrinsic); algorithm } in
    Lui_layout.set_custom_layout_provider engine
      ~on_error:(fun id e -> errors := (id,e) :: !errors)
      (Some (fun id -> if id = 2 then Some spec else None));
    sync ()
  in
  let rows ~width ~(sizes : Custom.size array) =
    let x = ref 0. and y = ref 0. and line = ref 0. in
    let frames = Array.map (fun (s : Custom.size) ->
      if !x +. s.width > width then (x := 0.; y := !y +. !line; line := 0.);
      let r : Custom.frame = {x = !x; y = !y; width=s.width; height=s.height} in
      x := !x +. s.width; line := max !line s.height;
      r) sizes in
    { Custom.frames; height = !y +. !line }
  in
  bind (fun ~width:_ ~ideal -> Array.map Option.get ideal) rows;
  cell 3 10. 10. 100. 20.;
  cell 4 110. 10. 20. 20.;
  cell 5 10. 30. 30. 20.;
  cell 6 40. 30. 50. 20.;
  bind (fun ~width ~ideal ->
    let last = max (Option.get ideal.(1)) (Option.get ideal.(3)) in
    [|width -. last; last; width -. last; last|]) rows;
  cell 3 10. 10. 70. 40.;
  cell 4 80. 10. 50. 20.;
  cell 5 10. 50. 70. 20.;
  cell 6 80. 50. 50. 20.;
  check int "no rejected plans" 0 (List.length !errors);
  bind (fun ~width:_ ~ideal -> Array.map Option.get ideal)
    (fun ~width ~sizes ->
       let p = rows ~width ~sizes in
       p.frames.(3) <- {p.frames.(3) with x = Float.nan};
       p);
  check bool "invalid final item reported" true
    (List.exists (function (2, Custom.Invalid_frame 3) -> true | _ -> false) !errors);
  cell 3 10. 10. 120. 20.;
  cell 6 10. 70. 120. 20.;
  bind (fun ~width:_ ~ideal:_ -> failwith "plugin unavailable") rows;
  cell 4 10. 30. 120. 20.

let check_table_columns layout scale first second =
  let rect id = Option.get (Lui_layout.rect layout id) in
  let a = rect 21 and b = rect 22 and c = rect 31 and d = rect 32 in
  check (float eps) "first column shared" a.w c.w;
  check (float eps) "second column shared" b.w d.w;
  check (float eps) "column boundary shared" b.x d.x;
  check (float eps) "first column content share" (Float.round (first *. scale)) a.w;
  check (float eps) "second column content share" (Float.round ((first +. second) *. scale) -. Float.round (first *. scale)) b.w;
  check (float eps) "columns touch" (a.x +. a.w) b.x

let test_table_shared_columns () =
  List.iter (fun scale ->
    let store = table_store () in
    let layout = Lui_layout.create () in
    let measure = table_measure scale in
    let sync width = Lui_layout.sync ~scale ~measure
      ~width:(width *. scale) ~height:(400. *. scale) layout store in
    sync 280.;
    check_table_columns layout scale 160. 120.;
    sync 140.;
    check_table_columns layout scale 80. 60.;
    sync 70.;
    check_table_columns layout scale 40. 30.;
    check bool "narrow rows grow to wrapped content" true
      ((Option.get (Lui_layout.rect layout 20)).h >= 40. *. scale);
    apply store [SetProp (122, TextValue, StringValue "120")];
    sync 280.;
    check_table_columns layout scale 112. 168.;
    apply store [SetProp (31, MinWidth, IntValue 140)];
    sync 280.;
    check_table_columns layout scale (280. *. 140. /. 260.) (280. *. 120. /. 260.);
    sync 200.;
    check_table_columns layout scale 140. 60.) [1.; 2.]

let test_table_structure_and_memo () =
  let store = table_store () in
  let layout = Lui_layout.create () in
  let natural_calls = ref 0 in
  let measure id text w h =
    if Float.is_nan w then incr natural_calls;
    table_measure 1. id text w h in
  let sync width = Lui_layout.sync ~measure ~width ~height:400. layout store in
  sync 280.;
  let before = !natural_calls in
  for _ = 1 to 10 do sync 280. done;
  check int "idle does not measure" before !natural_calls;
  sync 560.;
  check int "resize reuses natural column sizes" before !natural_calls;
  check_table_columns layout 1. 320. 240.;
  apply store [SetProp (30, DisplayValue, StringValue "none")];
  sync 280.;
  check_some_rect "hidden row changes column maxima" 0. 0. 224. 20.
    (Lui_layout.rect layout 21);
  check bool "hidden row has no geometry" true (Lui_layout.rect layout 30 = None);
  apply store [RemoveProp (30, DisplayValue); RemoveChild (30, 32)];
  sync 280.;
  check (float eps) "ragged row keeps shared first column"
    (Option.get (Lui_layout.rect layout 21)).w
    (Option.get (Lui_layout.rect layout 31)).w;
  apply store [RemoveChild (10, 20); RemoveChild (10, 30)];
  sync 280.;
  check_some_rect "empty table" 0. 0. 280. 0. (Lui_layout.rect layout 10)

let test_table_nested_and_empty_cells () =
  let store = table_store () in
  apply store
    [ RemoveChild (21, 121); CreateNode (40, Table);
      CreateNode (50, TableRow); CreateNode (51, TableCell);
      CreateNode (52, TableCell); InsertChild (21, 40, 0);
      InsertChild (40, 50, 0); InsertChild (50, 51, 0);
      InsertChild (50, 52, 1); InsertChild (51, 121, 0);
      SetProp (21, PaddingValue, IntValue 5) ];
  let layout = Lui_layout.create () in
  let measure = table_measure 1. in
  let sync width = Lui_layout.sync ~measure ~width ~height:400. layout store in
  sync 300.;
  check_table_columns layout 1. 180. 120.;
  let cell = Option.get (Lui_layout.rect layout 21) in
  let nested = Option.get (Lui_layout.rect layout 40) in
  let leaf = Option.get (Lui_layout.rect layout 51) in
  check (float eps) "nested table fills cell content" (cell.w -. 10.) nested.w;
  check (float eps) "empty column remains finite" nested.w leaf.w;
  sync 150.;
  check_table_columns layout 1. 90. 60.;
  check (float eps) "nested table resizes with outer table" 80.
    (Option.get (Lui_layout.rect layout 51)).w

let test_table_cell_content_alignment () =
  let store = table_store () in
  apply store [SetProp (122, HeightValue, IntValue 40);
    SetProp (22, TextAlignment, StringValue "end")];
  let layout = Lui_layout.create () in
  Lui_layout.sync ~measure:(table_measure 1.) ~width:280. ~height:400. layout store;
  let left = Option.get (Lui_layout.rect layout 121)
  and right = Option.get (Lui_layout.rect layout 122) in
  check (float eps) "short content is vertically centered" 10. left.y;
  check (float eps) "cell aligns its inline content to the trailing edge" 260. right.x;
  check (float eps) "inline content retains its natural width" 20. right.w

(* Column container with padding 10, gap 5, two 20-high children. *)
let test_column_padding_gap () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (2, PaddingValue, IntValue 10); SetProp (2, Gap, IntValue 5);
      SetProp (3, HeightValue, IntValue 20);
      SetProp (4, HeightValue, IntValue 20) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "child1" 10. 10. 180. 20. (place p 3);
  check_rect "child2" 10. 35. 180. 20. (place p 4)

let test_picker_intrinsic_width () =
  List.iter
    (fun scale ->
      List.iter
        (fun kind ->
          List.iter
            (fun padding ->
              List.iter
                (fun gap ->
                  let store = Lui_store.create () in
                  apply store
                    ([
                       CreateNode (1, Root);
                       CreateNode (2, Row);
                       CreateNode (3, kind);
                       InsertChild (1, 2, 0);
                       InsertChild (2, 3, 0);
                       SetProp (3, TextValue, StringValue "Descending");
                       SetProp (3, PaddingHorizontal, IntValue padding);
                     ]
                    @ Option.fold ~none:[]
                        ~some:(fun value ->
                          [ SetProp (3, Gap, IntValue value) ])
                        gap);
                  let layout = Lui_layout.create () in
                  Lui_layout.sync ~scale ~width:(500. *. scale)
                    ~height:(100. *. scale)
                    ~measure:(fun _ _ _ _ -> Some (80. *. scale, 20. *. scale))
                    layout store;
                  let r = Option.get (Lui_layout.rect layout 3) in
                  let tp = Lui_paint.text_placement_of store 3 in
                  let label_end = r.x +. ((tp.tp_pad_left +. 80.) *. scale) in
                  let indicator_start =
                    r.x +. r.w -. ((tp.tp_pad_right +. 16.) *. scale)
                  in
                  let gap = float_of_int (Option.value gap ~default:8) in
                  check bool
                    "picker width reserves the indicator and requested label \
                     gap"
                    true
                    (indicator_start -. label_end >= (gap *. scale) -. 1.);
                  check (float 1.) "picker does not reserve a second indicator"
                    ((80. +. 16. +. gap +. (2. *. float_of_int padding))
                    *. scale)
                    r.w)
                [ None; Some 0; Some 4; Some 16 ])
            [ 0; 8; 20 ])
        [ Select; Combobox ])
    [ 1.; 2. ]

let test_choice_label_gap () =
  List.iter (fun kind -> List.iter (fun scale -> List.iter (fun gap ->
    let store=Lui_store.create () in
    apply store ([CreateNode (1,Root);CreateNode (2,Row);CreateNode (3,kind);
      InsertChild (1,2,0);InsertChild (2,3,0);
      SetProp (3,TextValue,StringValue "Retained café 中文 😀")]
      @ Option.fold ~none:[] ~some:(fun value -> [SetProp (3,Gap,IntValue value)]) gap);
    let layout=Lui_layout.create () in
    Lui_layout.sync ~scale ~measure:(fun _ _ _ _ -> Some (80.*.scale,20.*.scale))
      ~width:(400.*.scale) ~height:(100.*.scale) layout store;
    let r=Option.get (Lui_layout.rect layout 3) in
    check (float 0.1) "choice reserves the indicator and requested label gap"
      ((80.+.16.+.float_of_int (Option.value gap ~default:8))*.scale) r.w)
      [None;Some 0;Some 4;Some 16]) [1.;2.]) [Checkbox;Radio]

let test_button_icon_gap () =
  List.iter (fun scale -> List.iter (fun gap ->
    let store = Lui_store.create () in
    apply store ([CreateNode (1,Root);CreateNode (2,Row);CreateNode (3,Button);
      InsertChild (1,2,0);InsertChild (2,3,0);
      SetProp (3,TextValue,StringValue "Add property");
      SetProp (3,InlineIconName,StringValue "plus");
      SetProp (3,PaddingHorizontal,IntValue 12)]
      @ Option.fold ~none:[] ~some:(fun value -> [SetProp (3,Gap,IntValue value)]) gap);
    let layout = Lui_layout.create () in
    Lui_layout.sync ~scale ~width:(500.*.scale) ~height:(100.*.scale)
      ~measure:(fun _ _ _ _ -> Some (80.*.scale,20.*.scale)) layout store;
    let r = Option.get (Lui_layout.rect layout 3) in
    check (float 0.1) "button reserves its label, icon, requested gap and padding"
      ((80.+.16.+.float_of_int (Option.value gap ~default:6)+.24.)*.scale) r.w)
    [None;Some 0;Some 4;Some 16]) [1.;2.]

let test_list_item_content_flow () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, ListItem);
          CreateNode (3, Box);
          CreateNode (4, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          InsertChild (2, 4, 1);
          SetProp (2, WidthValue, IntValue 100);
          SetProp (2, HeightValue, IntValue 40);
          SetProp (2, PaddingValue, IntValue 0);
          SetProp (3, WidthValue, IntValue 10);
          SetProp (3, HeightValue, IntValue 10);
          SetProp (4, WidthValue, IntValue 20);
          SetProp (4, HeightValue, IntValue 20);
        ];
      let expect x1 y1 x2 y2 =
        Lui_layout.sync ~scale ~width:(200. *. scale) ~height:(80. *. scale)
          layout store;
        let item = Option.get (Lui_layout.rect layout 2) in
        let child id x y w h =
          check_some_rect "list item child"
            (item.x +. (x *. scale))
            (item.y +. (y *. scale))
            (w *. scale) (h *. scale)
            (Lui_layout.rect layout id)
        in
        child 3 x1 y1 10. 10.;
        child 4 x2 y2 20. 20.
      in
      expect 0. 15. 18. 10.;
      apply store
        [
          SetProp (2, MainAlignment, StringValue "end");
          SetProp (2, CrossAlignment, StringValue "start");
        ];
      expect 62. 0. 80. 0.;
      apply store [ SetProp (2, WidthValue, IntValue 160) ];
      expect 122. 0. 140. 0.;
      apply store
        [ RemoveProp (2, CrossAlignment); RemoveProp (2, MainAlignment) ];
      expect 0. 15. 18. 10.)
    [ 1.; 2. ]

let test_padding_edges () =
  let property name =
    match
      List.find_opt
        (fun p -> Lui_wire_schema.property_name p = name)
        Lui_wire_schema.all_properties
    with
    | Some p -> p
    | None -> fail ("Missing typed property: " ^ name)
  in
  let top = property "padding-top"
  and right = property "padding-right"
  and bottom = property "padding-bottom"
  and left = property "padding-left" in
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Column);
          CreateNode (3, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          SetProp (2, WidthValue, IntValue 100);
          SetProp (2, HeightValue, IntValue 80);
          SetProp (2, PaddingValue, IntValue 5);
          SetProp (2, PaddingHorizontal, IntValue 10);
          SetProp (2, PaddingVertical, IntValue 6);
          SetProp (3, GrowValue, FloatValue 1.);
        ];
      let expect label l t r b =
        Lui_layout.sync ~scale ~width:(200. *. scale) ~height:(120. *. scale)
          layout store;
        check_some_rect label (l *. scale) (t *. scale)
          ((100. -. l -. r) *. scale)
          ((80. -. t -. b) *. scale)
          (Lui_layout.rect layout 3)
      in
      expect "axis padding" 10. 6. 10. 6.;
      apply store
        [
          SetProp (2, left, IntValue 28);
          SetProp (2, right, IntValue 8);
          SetProp (2, top, IntValue 3);
          SetProp (2, bottom, IntValue 9);
        ];
      expect "sides override axes" 28. 3. 8. 9.;
      apply store
        [ SetProp (2, left, IntValue 0); SetProp (2, bottom, IntValue 0) ];
      expect "zero side padding invalidates retained layout" 0. 3. 8. 0.;
      apply store
        [
          RemoveProp (2, left);
          RemoveProp (2, right);
          RemoveProp (2, top);
          RemoveProp (2, bottom);
        ];
      expect "removing sides restores axes" 10. 6. 10. 6.;
      apply store
        [ RemoveProp (2, PaddingHorizontal); RemoveProp (2, PaddingVertical) ];
      expect "removing axes restores uniform padding" 5. 5. 5. 5.)
    [ 1.; 2. ]

let test_absolute_cross_alignment () =
  List.iter
    (fun scale ->
      List.iter
        (fun kind ->
          List.iter
            (fun intrinsic ->
              let store = Lui_store.create ()
              and layout = Lui_layout.create () in
              let cross_size = if kind = Row then HeightValue else WidthValue in
              let leading = if kind = Row then InsetTop else InsetLeft in
              let trailing = if kind = Row then InsetBottom else InsetRight in
              apply store
                ([
                   CreateNode (1, Root);
                   CreateNode (2, kind);
                   CreateNode (3, Box);
                   CreateNode (4, Box);
                   CreateNode (5, Box);
                   InsertChild (1, 2, 0);
                   InsertChild (2, 3, 0);
                   InsertChild (2, 4, 1);
                   InsertChild (4, 5, 0);
                   SetProp (2, WidthValue, IntValue 100);
                   SetProp (2, HeightValue, IntValue 80);
                   SetProp (2, PaddingHorizontal, IntValue 10);
                   SetProp (2, PaddingVertical, IntValue 6);
                   SetProp (2, BorderWidth, IntValue 2);
                   SetProp (3, WidthValue, IntValue 30);
                   SetProp (3, HeightValue, IntValue 20);
                   SetProp (4, Position, StringValue "absolute");
                   SetProp (5, WidthValue, IntValue 20);
                   SetProp (5, HeightValue, IntValue 10);
                 ]
                @
                if intrinsic then []
                else
                  [
                    SetProp (4, WidthValue, IntValue 20);
                    SetProp (4, HeightValue, IntValue 10);
                  ]);
              let expect label value =
                Lui_layout.sync ~scale ~width:(200. *. scale)
                  ~height:(160. *. scale) layout store;
                let child = Option.get (Lui_layout.rect layout 4) in
                let actual = if kind = Row then child.y else child.x in
                check (float eps) label (value *. scale) actual
              in
              let origin, available, extent =
                if kind = Row then (8., 64., 10.) else (12., 76., 20.)
              in
              List.iter
                (fun (align, offset) ->
                  apply store [ SetProp (2, CrossAlignment, StringValue align) ];
                  expect "absolute static cross alignment" (origin +. offset))
                [
                  ("start", 0.);
                  ("stretch", 0.);
                  ("center", (available -. extent) /. 2.);
                  ("end", available -. extent);
                ];
              apply store [ SetProp (2, CrossAlignment, StringValue "center") ];
              apply store [ SetProp (4, leading, FloatValue 4.) ];
              expect "leading inset overrides alignment" 6.;
              apply store
                [
                  RemoveProp (4, leading); SetProp (4, trailing, FloatValue 4.);
                ];
              expect "trailing inset overrides alignment"
                ((if kind = Row then 80. else 100.) -. 6. -. extent);
              apply store
                [
                  RemoveProp (4, trailing); SetProp (2, cross_size, IntValue 120);
                ];
              expect "resize recomputes static alignment"
                ((120. -. extent) /. 2.);
              let cross_before, cross_after, delta =
                if kind = Row then (PaddingTop, PaddingBottom, 8.)
                else (PaddingLeft, PaddingRight, 20.)
              in
              apply store
                [
                  SetProp
                    (2, cross_before, IntValue (if kind = Row then 10 else 28));
                  SetProp
                    (2, cross_after, IntValue (if kind = Row then 2 else 8));
                ];
              expect "static alignment uses asymmetric content edges"
                ((120. -. extent +. delta) /. 2.);
              if not intrinsic then begin
                apply store [ SetProp (4, cross_size, IntValue 200) ];
                expect "oversized absolute content retains center alignment"
                  ((120. -. 200. +. delta) /. 2.)
              end)
            [ false; true ])
        [ Row; Column ])
    [ 1.; 2. ]

let test_border_box_layout () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Column);
          CreateNode (3, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          SetProp (2, WidthValue, IntValue 100);
          SetProp (2, HeightValue, IntValue 80);
          SetProp (2, PaddingValue, IntValue 5);
          SetProp (3, GrowValue, FloatValue 1.);
        ];
      let sync () =
        Lui_layout.sync ~scale ~width:(200. *. scale) ~height:(120. *. scale)
          layout store
      in
      let expect label (top, right, bottom, left) =
        sync ();
        (* Exported geometry snaps edges to physical pixels. *)
        let x = Float.round ((5. +. left) *. scale) in
        let y = Float.round ((5. +. top) *. scale) in
        check_some_rect label x y
          (Float.round ((95. -. right) *. scale) -. x)
          (Float.round ((75. -. bottom) *. scale) -. y)
          (Lui_layout.rect layout 3)
      in
      List.iter
        (fun (value, edges) ->
          apply store [ SetProp (2, BorderWidth, value) ];
          expect "border insets the child" edges)
        [
          (IntValue 3, (3., 3., 3., 3.));
          (FloatValue 1.5, (1.5, 1.5, 1.5, 1.5));
          (StringValue "1 2 3 4", (1., 2., 3., 4.));
          (IntValue 6, (6., 6., 6., 6.));
          (IntValue 0, (0., 0., 0., 0.));
        ];
      let revision = Lui_store.layout_rev store in
      apply store [ SetProp (2, BorderColorValue, StringValue "red") ];
      check int "border color remains paint-only" revision
        (Lui_store.layout_rev store))
    [ 1.; 2. ]

(* Grid = horizontal flow that wraps: columns=2 → two cells per row. *)
let test_grid_wraps () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Grid);
      CreateNode (3, Text); CreateNode (4, Text); CreateNode (5, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      InsertChild (2, 5, 2);
      SetProp (2, GridColumns, IntValue 2);
      SetProp (3, HeightValue, IntValue 10);
      SetProp (4, HeightValue, IntValue 10);
      SetProp (5, HeightValue, IntValue 10) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "cell1" 0. 0. 100. 10. (place p 3);
  check_rect "cell2" 100. 0. 100. 10. (place p 4);
  check_rect "cell3" 0. 10. 100. 10. (place p 5)

(* Absolute child positioned by inset edges inside its parent. *)
let test_absolute_inset () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (3, Position, StringValue "absolute");
      SetProp (3, InsetTop, FloatValue 7.);
      SetProp (3, InsetLeft, FloatValue 9.);
      SetProp (3, WidthValue, IntValue 30);
      SetProp (3, HeightValue, IntValue 10) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "abs" 9. 7. 30. 10. (place p 3)

(* Text leaf gets a measure callback fed by the injectable fn. *)
let test_text_measured () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Row); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (3, TextValue, StringValue "hello") ];
  let t = Lui_layout.create () in
  let measure id text _w _h =
    if id = 3 && text = "hello" then Some (80., 12.) else None
  in
  Lui_layout.sync ~measure ~width:200. ~height:100. t store;
  check_some_rect "text" 0. 0. 80. 12. (Lui_layout.rect t 3)

let test_image_alt_fallback_measure () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (10, Row); CreateNode (2, Image);
      InsertChild (1, 10, 0); InsertChild (10, 2, 0);
      SetProp (2, AltValue, StringValue "missing image") ];
  let layout = Lui_layout.create () in
  let measure id text _w _h =
    if id = 2 && text = "missing image" then Some (64., 13.)
    else if id = 2 && text = "a much longer missing image label" then Some (96., 13.)
    else None
  in
  Lui_layout.sync ~measure ~width:200. ~height:100. layout store;
  check_some_rect "image alt fallback" 0. 0. 64. 13. (Lui_layout.rect layout 2);
  apply store [SetProp (2, AltValue, StringValue "a much longer missing image label")];
  Lui_layout.sync ~measure ~width:200. ~height:100. layout store;
  check_some_rect "image alt updates invalidate layout" 0. 0. 96. 13. (Lui_layout.rect layout 2)

let test_inline_white_space () =
  List.iter (fun scale ->
    List.iter (fun width ->
      let store = Lui_store.create () in
      apply store
        [CreateNode (1,Root);CreateNode (2,Text);CreateNode (3,Text);
         CreateNode (4,Text);CreateNode (5,Text);
         InsertChild (1,2,0);InsertChild (2,3,0);
         InsertChild (3,4,0);InsertChild (3,5,1);
         SetProp (2,WidthValue,IntValue width);SetProp (3,WidthValue,IntValue width);
         SetProp (4,WidthValue,IntValue (width*3/4));
         SetProp (5,WidthValue,IntValue (width*3/4));
         SetProp (4,HeightValue,IntValue 20);SetProp (5,HeightValue,IntValue 20)];
      let layout = Lui_layout.create () in
      List.iter (fun (parent,child,nowrap) ->
        List.iter (fun (id,value) ->
          apply store [match value with
            | None -> RemoveProp (id,WhiteSpace)
            | Some value -> SetProp (id,WhiteSpace,StringValue value)])
          [2,parent;3,child];
        Lui_layout.sync ~scale ~measure:no_measure4
          ~width:(400.*.scale) ~height:(300.*.scale) layout store;
        let first = Option.get (Lui_layout.rect layout 4)
        and second = Option.get (Lui_layout.rect layout 5) in
        check bool "inline fragments inherit and override white-space" nowrap
          (abs_float (first.y-.second.y)<0.01);
        if nowrap then begin
          check (float eps) "nowrap fragments retain their authored width"
            (float_of_int (width*3/4)*.scale) first.w;
          check bool "nowrap fragments follow the preceding full width" true
            (second.x >= first.x +. float_of_int (width*3/4)*.scale -. eps)
        end)
        [None,None,false;Some "nowrap",None,true;
         Some "nowrap",Some "normal",false;Some "normal",Some "nowrap",true;
         Some "nowrap",None,true;None,None,false];
      List.iter (fun nowrap ->
        apply store [SetProp (2,WhiteSpace,StringValue (if nowrap then "nowrap" else "normal"))];
        Lui_layout.sync ~scale ~measure:no_measure4
          ~width:(400.*.scale) ~height:(300.*.scale) layout store;
        let first = Option.get (Lui_layout.rect layout 4)
        and second = Option.get (Lui_layout.rect layout 5) in
        check bool "ancestor-only changes refresh nested inline flow" nowrap
          (abs_float (first.y-.second.y)<0.01);
        if nowrap then
          check (float eps) "ancestor-only changes refresh fragment widths"
            (float_of_int (width*3/4)*.scale) first.w) [true;false;true]) [80;200]) [1.;2.]

(* Nonwrapping labels keep readable ink beside a shrinkable sibling. *)
let test_nowrap_label_in_row () =
  List.iter (fun scale ->
    let store = Lui_store.create () in
    apply store
      [CreateNode (1,Root);CreateNode (2,Row);CreateNode (3,Text);CreateNode (4,Text);
       InsertChild (1,2,0);InsertChild (2,3,0);InsertChild (2,4,1);
       SetProp (2,Gap,IntValue 8);SetProp (3,MinWidth,IntValue 0);
       SetProp (3,Overflow,StringValue "hidden");
       SetProp (3,TextValue,StringValue "long path");
       SetProp (4,TextValue,StringValue "badge");
       SetProp (4,WhiteSpace,StringValue "nowrap")];
    let layout = Lui_layout.create () in
    let measure _id text _w _h =
      Some ((if text="badge" then 80. else 800.) *. scale,16. *. scale) in
    let sync () = Lui_layout.sync ~scale ~measure ~width:(200.*.scale)
      ~height:(100.*.scale) layout store in
    let width id = (Option.get (Lui_layout.rect layout id)).w in
    List.iter (fun clipped ->
      apply store (if clipped then [SetProp (4,MinWidth,IntValue 0)]
        else [RemoveProp (4,MinWidth)]);
      sync ();
      if clipped then
        check bool "explicit zero minimum permits label shrinking" true (width 4 < 80.*.scale)
      else begin
        check (float eps) "nowrap label retains its intrinsic width" (80.*.scale) (width 4);
        check (float eps) "sibling takes the remaining width" (112.*.scale) (width 3)
      end) [false;true;false];
    apply store [SetProp (4,Overflow,StringValue "hidden")];sync ();
    check bool "clipped label can shrink" true (width 4 < 80.*.scale);
    apply store [RemoveProp (4,Overflow);SetProp (4,MaxWidth,IntValue 50)];sync ();
    check (float eps) "authored maximum still caps the label" (50.*.scale) (width 4)) [1.;2.]

(* 'NN%' string lengths resolve against the parent's inner extent. *)
let test_percent_size () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (3, WidthValue, StringValue "50%");
      SetProp (3, HeightValue, IntValue 10) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "half" 0. 0. 100. 10. (place p 3)

(* Column nested inside a row: its children stack, siblings flow right. *)
let test_nested_column_in_row () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Row);
      CreateNode (3, Column); CreateNode (4, Text); CreateNode (5, Text);
      CreateNode (6, Column);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (3, 4, 0);
      InsertChild (3, 5, 1); InsertChild (2, 6, 1);
      SetProp (3, WidthValue, IntValue 40);
      SetProp (4, HeightValue, IntValue 10);
      SetProp (5, HeightValue, IntValue 10);
      SetProp (6, WidthValue, IntValue 30);
      SetProp (6, HeightValue, IntValue 15) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "nested1" 0. 0. 40. 10. (place p 4);
  check_rect "nested2" 0. 10. 40. 10. (place p 5);
  check_rect "sibling" 40. 0. 30. 15. (place p 6)

(* End-to-end: real store, batch ops, run → placements in frame space. *)
let test_run_placements () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (2, PaddingValue, IntValue 10); SetProp (2, Gap, IntValue 5);
      SetProp (3, HeightValue, IntValue 20);
      SetProp (4, HeightValue, IntValue 20) ];
  let p = Lui_layout.run ~scale:1. store ~measure:no_measure
      ~width:200. ~height:100. in
  check_rect "p3" 10. 10. 180. 20. (place p 3);
  check_rect "p4" 10. 35. 180. 20. (place p 4);
  check (option reject) "p_override" None (p 3).Lui_paint.p_override

(* display:none nodes never reach the mirror. *)
let test_display_none_absent () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (3, DisplayValue, StringValue "none");
      SetProp (4, HeightValue, IntValue 10) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check (option reject) "no rect" None (Lui_layout.rect t 3);
  check_some_rect "sibling top" 0. 0. 200. 10. (Lui_layout.rect t 4)

(* Mutation between syncs: dropped node gone, new node laid out. *)
let test_rebuild_after_mutation () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (3, HeightValue, IntValue 20);
      SetProp (4, HeightValue, IntValue 20) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_some_rect "before" 0. 0. 200. 20. (Lui_layout.rect t 3);
  apply store
    [ DropNode 3; CreateNode (6, Text); InsertChild (2, 6, 0);
      SetProp (6, HeightValue, IntValue 30) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check (option reject) "dropped" None (Lui_layout.rect t 3);
  check_some_rect "new node" 0. 0. 200. 30. (Lui_layout.rect t 6);
  check_some_rect "old sibling shifted" 0. 30. 200. 20. (Lui_layout.rect t 4)

(* Sync over an untouched store is memoized: the measure counter shows
   no rebuild ran. A store mutation or an explicit {!invalidate}
   re-runs layout and measures again. *)
let test_sync_memoized () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Row); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (3, TextValue, StringValue "hello") ];
  let calls = ref 0 in
  let measure _id _text _w _h = incr calls; Some (40., 10.) in
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure ~width:200. ~height:100. t store;
  let first = !calls in
  check bool "measured once" true (first > 0);
  Lui_layout.sync ~measure ~width:200. ~height:100. t store;
  check int "unchanged inputs skip rebuild" first !calls;
  Lui_layout.invalidate t;
  Lui_layout.sync ~measure ~width:200. ~height:100. t store;
  check bool "invalidate forces rebuild" true (!calls > first);
  let after_invalidate = !calls in
  apply store [ SetProp (3, WidthValue, IntValue 30) ];
  Lui_layout.sync ~measure ~width:200. ~height:100. t store;
  check bool "store mutation resyncs" true (!calls > after_invalidate)

let test_overlay_move_preserves_sibling_measurements () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store [CreateNode (1, Overlay); CreateNode (2, Text); CreateNode (3, Box);
    CreateNode (4, Box); InsertChild (1,2,0); InsertChild (1,3,1); InsertChild (3,4,0);
    SetProp (2,TextValue,StringValue "base"); SetProp (3,WidthValue,IntValue 32);
    SetProp (3,HeightValue,IntValue 32); SetProp (3,PopupX,FloatValue 0.);
    SetProp (4,HeightValue,IntValue 12)];
  let calls = ref 0 in
  let measure _id _text _w _h = incr calls; Some (50., 20.) in
  let sync () = Lui_layout.sync ~width:200. ~height:100. ~measure layout store in
  sync ();
  check bool "base was measured" true (!calls > 0);
  ignore (Lui_layout.take_rect_changes layout);
  let measured = !calls in
  for x = 1 to 100 do
    apply store [SetProp (3,PopupX,FloatValue (float_of_int x))]; sync ();
    let changed = Lui_layout.take_rect_changes layout in
    check (list int) "only positioned subtree geometry changes" [3;4]
      (Hashtbl.to_seq_keys changed |> List.of_seq |> List.sort Int.compare)
  done;
  check int "no sibling measurements during drag" measured !calls

(* A paint-only prop change never re-enters the mirror: the store's
   layout revision does not move, so sync stays memoized. *)
let test_paint_prop_skips_layout () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Row); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (3, TextValue, StringValue "hi");
      SetProp (3, WidthValue, IntValue 200);
      SetProp (3, HeightValue, IntValue 10) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check int "first sync builds" 1 (Lui_layout.stat_syncs t);
  apply store [ SetProp (3, BackgroundValue, StringValue "#ff0000") ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check int "paint-only prop skips rebuild" 1 (Lui_layout.stat_syncs t);
  check_some_rect "rect intact" 0. 0. 200. 10. (Lui_layout.rect t 3);
  apply store [ SetProp (3, WidthValue, IntValue 30) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check int "layout prop resyncs" 2 (Lui_layout.stat_syncs t)

let test_discard_mirror_preserves_rects () =
  let store = Lui_store.create () and t = Lui_layout.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Box);
      InsertChild (1, 2, 0);
      SetProp (2, WidthValue, IntValue 60);
      SetProp (2, HeightValue, IntValue 20) ];
  Lui_layout.discard_mirror t;
  Lui_layout.sync ~width:200. ~height:100. t store;
  Lui_layout.discard_mirror t;
  check_some_rect "retained rect" 0. 0. 60. 20. (Lui_layout.rect t 2);
  Lui_layout.sync ~width:200. ~height:100. t store;
  check int "paint-only sync stays memoized" 1 (Lui_layout.stat_syncs t);
  apply store [ SetProp (2, WidthValue, IntValue 30) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_some_rect "rebuilt rect" 0. 0. 30. 20. (Lui_layout.rect t 2)

(* Grid cells subtract the gap share: columns=2 + gap 10 in a 200-wide
   frame gives two 95-wide cells per row, not one. *)
let test_grid_gap_fits_columns () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Grid);
      CreateNode (3, Text); CreateNode (4, Text);
      CreateNode (5, Text); CreateNode (6, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      InsertChild (2, 5, 2); InsertChild (2, 6, 3);
      SetProp (2, GridColumns, IntValue 2);
      SetProp (2, Gap, IntValue 10);
      SetProp (3, HeightValue, IntValue 10);
      SetProp (4, HeightValue, IntValue 10);
      SetProp (5, HeightValue, IntValue 10);
      SetProp (6, HeightValue, IntValue 10) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "cell1" 0. 0. 95. 10. (place p 3);
  check_rect "cell2" 105. 0. 95. 10. (place p 4);
  check_rect "cell3" 0. 20. 95. 10. (place p 5);
  check_rect "cell4" 105. 20. 95. 10. (place p 6)

let test_nested_grid_uses_final_container_width () =
  List.iter (fun scale ->
    let store=Lui_store.create () and layout=Lui_layout.create () in
    apply store [CreateNode (1,Root);CreateNode (2,Column);
      CreateNode (3,Grid);CreateNode (4,Box);CreateNode (5,Row);
      CreateNode (6,Box);CreateNode (7,Grid);CreateNode (8,Box);
      InsertChild (1,2,0);InsertChild (2,3,0);
      InsertChild (3,4,0);InsertChild (3,5,1);
      InsertChild (5,6,0);InsertChild (5,8,1);InsertChild (6,7,0);
      SetProp (3,GridColumns,IntValue 3);SetProp (3,Gap,IntValue 16);
      SetProp (5,GridColumnSpan,IntValue 2);SetProp (5,Gap,IntValue 8);
      SetProp (4,HeightValue,IntValue 20);
      SetProp (7,GridColumns,IntValue 8);SetProp (7,Gap,IntValue 8);
      SetProp (7,ContainerRelativeFrameValue,StringValue "horizontal");
      SetProp (7,MaxWidth,IntValue 250);
      SetProp (8,WidthValue,IntValue 160);SetProp (8,HeightValue,IntValue 20)];
    for i=0 to 15 do
      apply store [CreateNode (10+i,Box);InsertChild (7,10+i,i);
        SetProp (10+i,WidthValue,IntValue 20);SetProp (10+i,HeightValue,IntValue 20)]
    done;
    List.iter (fun width ->
      Lui_layout.sync ~scale ~width:(width*.scale) ~height:(200.*.scale) layout store;
      let rect id = let r=Option.get (Lui_layout.rect layout id) in
        Lui_scene.rect (r.x/.scale) (r.y/.scale) (r.w/.scale) (r.h/.scale) in
      let grid=rect 7 and first=rect 10 and second=rect 11 and next_row=rect 18 in
      check (float eps) "nested palette retains two rows" 48. grid.h;
      check (float (1. /. scale)) "nested palette columns use its final width"
        ((grid.w-.56.)/.8.+.8.)
        (second.x-.first.x);
      check (float eps) "ninth swatch starts the second row" 28. (next_row.y-.first.y);
      check (float eps) "second row aligns with the first" first.x next_row.x)
      [600.;800.;700.;600.]) [1.;2.]

let test_grid_column_spans () =
  let span = match List.find_opt
    (fun property -> Lui_wire_schema.property_name property="grid-column-span")
    Lui_wire_schema.all_properties with
    | Some property -> property
    | None -> fail "Missing typed property: grid-column-span" in
  List.iter (fun scale -> List.iter (fun incremental ->
    let store=Lui_store.create () and layout=Lui_layout.create () in
    apply store [CreateNode (1,Root)];
    if incremental then
      Lui_layout.sync ~scale ~width:(600.*.scale) ~height:(300.*.scale) layout store;
    apply store [CreateNode (9,Column);CreateNode (2,Grid);
      CreateNode (3,Box);CreateNode (4,Box);CreateNode (5,Box);
      InsertChild (2,3,0);InsertChild (2,4,1);InsertChild (2,5,2);
      InsertChild (9,2,0);InsertChild (1,9,0);
      SetProp (2,Gap,IntValue 24);SetProp (2,GridColumns,IntValue 3);
      SetProp (4,span,IntValue 2);
      SetProp (3,HeightValue,IntValue 20);SetProp (4,HeightValue,IntValue 30);
      SetProp (5,HeightValue,IntValue 40)] ;
    if incremental then (
      Lui_layout.sync ~scale ~width:(600.*.scale) ~height:(300.*.scale) layout store;
      let label=Option.get (Lui_layout.rect layout 3) in
      check (float eps) "new nested grid label width" 184. (label.w/.scale));
    List.iter (fun columns ->
      apply store [SetProp (2,GridColumns,IntValue columns);
        SetProp (4,span,IntValue (if columns=1 then 1 else 2))];
      Lui_layout.sync ~scale ~width:(600.*.scale) ~height:(300.*.scale) layout store;
      let rect id = let r=Option.get (Lui_layout.rect layout id) in
        Lui_scene.rect (r.x/.scale) (r.y/.scale) (r.w/.scale) (r.h/.scale) in
      if columns=3 then (
        check_rect "one-column label" 0. 0. 184. 20. (rect 3);
        check_rect "two-column control" 208. 0. 392. 30. (rect 4);
        check_rect "next grid row" 0. 54. 184. 40. (rect 5))
      else (
        check_rect "stacked label" 0. 0. 600. 20. (rect 3);
        check_rect "stacked control" 0. 44. 600. 30. (rect 4);
        check_rect "stacked tail" 0. 98. 600. 40. (rect 5))) [3;1;3];
    apply store [SetProp (4,span,IntValue 4)];
    let rejected = try
      Lui_layout.sync ~scale ~width:(600.*.scale) ~height:(300.*.scale) layout store;false
    with Invalid_argument _ -> true in
    check bool "a span larger than its grid must fail fast" true rejected) [false;true]) [1.;2.]

(* Content taller than the offered frame grows the frame instead of
   being compressed or cut; content_extent reports it. *)
let test_frame_grows_to_content () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text); CreateNode (5, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      InsertChild (2, 5, 2);
      SetProp (3, HeightValue, IntValue 100);
      SetProp (4, HeightValue, IntValue 100);
      SetProp (5, HeightValue, IntValue 100) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:200. ~height:100. t store;
  check_some_rect "third row uncut" 0. 200. 200. 100. (Lui_layout.rect t 5);
  let ew, eh = Lui_layout.content_extent t in
  check (float eps) "extent w" 200. ew;
  check (float eps) "extent h" 300. eh

(* A popup-family node with no positioning props centers in its
   containing block; explicit insets still win. *)
let test_popup_default_centered () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Dialog); CreateNode (4, Dialog);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (2, WidthValue, IntValue 200);
      SetProp (2, HeightValue, IntValue 100);
      SetProp (3, WidthValue, IntValue 40);
      SetProp (3, HeightValue, IntValue 20);
      SetProp (4, Position, StringValue "absolute");
      SetProp (4, InsetLeft, FloatValue 5.);
      SetProp (4, InsetTop, FloatValue 6.);
      SetProp (4, WidthValue, IntValue 40);
      SetProp (4, HeightValue, IntValue 20) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "default centered" 80. 40. 40. 20. (place p 3);
  check_rect "explicit inset" 5. 6. 40. 20. (place p 4)

(* Dialog width caps also respect the viewport during repeated resize. *)
let test_dialog_viewport_width () =
  List.iter
    (fun (scale, child_width) ->
      List.iter
        (fun (declared, explicit_width) ->
          let store = Lui_store.create () and layout = Lui_layout.create () in
          apply store
            ([
               CreateNode (1, Root);
               CreateNode (2, Dialog);
               CreateNode (3, Box);
               InsertChild (1, 2, 0);
               InsertChild (2, 3, 0);
               SetProp (3, WidthValue, IntValue child_width);
               SetProp (3, HeightValue, IntValue 100);
             ]
            @ (match explicit_width with
              | None -> []
              | Some width -> [ SetProp (2, WidthValue, IntValue width) ])
            @
            match declared with
            | None -> []
            | Some cap -> [ SetProp (2, MaxWidth, IntValue cap) ]);
          List.iter
            (fun width ->
              Lui_layout.sync ~scale ~width:(width *. scale)
                ~height:(600. *. scale) layout store;
              let r = Option.get (Lui_layout.rect layout 2) in
              let cap =
                match declared with
                | Some cap -> float_of_int cap
                | None -> (
                    match explicit_width with
                    | Some size -> float_of_int size
                    | None -> float_of_int child_width)
              in
              let natural = float_of_int (Option.value explicit_width ~default:child_width) in
              let expected = Float.min natural (Float.min cap (width -. 32.)) *. scale in
              check (float eps)
                "dialog width respects its declared cap and available viewport"
                expected r.w;
              check (float eps) "bounded dialog stays centered"
                (((width *. scale) -. expected) /. 2.)
                r.x)
            [ 1440.; 600.; 800.; 1440. ])
        [
          (None, None);
          (Some 768, None);
          (Some 1246, None);
          (Some 400, None);
          (None, Some 898);
        ])
    [ 1.,80; 1.,1400; 2.,80; 2.,1400 ]

(* A store-root popup centers in the offered frame extent. *)
let test_root_popup_centered_in_frame () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Dialog);
      InsertChild (1, 2, 0);
      SetProp (2, WidthValue, IntValue 50);
      SetProp (2, HeightValue, IntValue 30) ];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  check_rect "root popup" 75. 35. 50. 30. (place p 2)

let test_popup_collision_flip () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Popover);
      InsertChild (1, 2, 0);
      SetProp (2, WidthValue, IntValue 60);
      SetProp (2, HeightValue, IntValue 40);
      SetProp (2, AnchorOffset, FloatValue 4.) ];
  let check_at ~scale side x y expected_x expected_y =
    apply store [SetProp (2, AnchorValue, StringValue side);
      SetProp (2, PopupX, FloatValue x); SetProp (2, PopupY, FloatValue y)];
    let p = Lui_layout.run ~scale store ~measure:no_measure
      ~width:(200. *. scale) ~height:(160. *. scale) in
    check_rect (side ^ " popup") (expected_x *. scale) (expected_y *. scale)
      (60. *. scale) (40. *. scale) (place p 2)
  in
  List.iter (fun scale ->
    check_at ~scale "below" 80. 140. 80. 96.;
    check_at ~scale "above" 80. 20. 80. 24.;
    check_at ~scale "right" 180. 60. 116. 60.;
    check_at ~scale "left" 20. 60. 24. 60.;
    check_at ~scale "below" 80. 40. 80. 44.;
    check_at ~scale "above" 80. 100. 80. 56.;
    check_at ~scale "right" 80. 60. 84. 60.;
    check_at ~scale "left" 100. 60. 36. 60.;
    (* Cross-axis overflow shifts without changing the preferred side. *)
    check_at ~scale "below" 190. 40. 140. 44.) [1.; 2.];
  (* Neither side fits: use the side with more room, then clamp. *)
  apply store [SetProp (2, HeightValue, IntValue 140);
    SetProp (2, PopupY, FloatValue 100.)];
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:160. in
  check_rect "oversized popup stays in frame" 140. 0. 60. 140. (place p 2)

let test_popup_inside_centered_dialog () =
  List.iter (fun scale ->
    let store=Lui_store.create () and layout=Lui_layout.create () in
    apply store [CreateNode (1,Root);CreateNode (2,Dialog);CreateNode (3,Column);
      CreateNode (4,Spacer);CreateNode (5,Box);InsertChild (1,2,0);
      InsertChild (2,3,0);InsertChild (3,4,0);InsertChild (3,5,1);
      SetProp (2,WidthValue,IntValue 600);SetProp (2,HeightValue,IntValue 400);
      SetProp (2,PaddingValue,IntValue 24);SetProp (4,HeightValue,IntValue 100);
      SetProp (5,WidthValue,IntValue 200);SetProp (5,HeightValue,IntValue 32)];
    let sync width height = Lui_layout.sync ~scale ~width:(width*.scale)
      ~height:(height*.scale) layout store in
    sync 800. 600.;
    apply store [CreateNode (6,DropdownMenu);InsertChild (5,6,0);
      SetProp (6,WidthValue,IntValue 180);SetProp (6,HeightValue,IntValue 120);
      SetProp (6,AnchorValue,StringValue "below")];
    sync 800. 600.;
    let rect id=Option.get (Lui_layout.rect layout id) in
    let anchor=rect 5 and popup=rect 6 in
    check (float eps) "nested popup follows final trigger x" anchor.x popup.x;
    check (float eps) "nested popup follows final trigger y"
      (anchor.y+.anchor.h+.4.*.scale) popup.y;
    apply store [SetProp (6,HeightValue,IntValue 500)];
    sync 800. 600.;
    let popup=rect 6 in
    check bool "nested tall popup stays in viewport" true
      (popup.y>=0. && popup.y+.popup.h<=600.*.scale+.eps);
    sync 640. 480.;
    let popup=rect 6 in
    check bool "nested popup remains bounded after resize" true
      (popup.x>=0. && popup.y>=0. && popup.x+.popup.w<=640.*.scale+.eps
       && popup.y+.popup.h<=480.*.scale+.eps);
    Lui_layout.invalidate layout;
    sync 640. 480.;
    let popup=rect 6 in
    check bool "nested popup remains bounded after rebuilding the open tree" true
      (popup.x>=0. && popup.y>=0. && popup.x+.popup.w<=640.*.scale+.eps
       && popup.y+.popup.h<=480.*.scale+.eps)) [1.;2.]

(* A menu-trigger's dropdown panel: hidden until opened, then anchored
   below the trigger with its items stacked inside. *)
let test_menu_panel () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Toolbar);
      CreateNode (3, MenuTrigger); CreateNode (4, DropdownMenu);
      CreateNode (5, MenuItem); CreateNode (6, MenuItem);
      CreateNode (7, MenuItem);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      InsertChild (3, 4, 0);
      InsertChild (4, 5, 0); InsertChild (4, 6, 1);
      InsertChild (4, 7, 2);
      SetProp (3, TextValue, StringValue "File");
      SetProp (3, HeightValue, IntValue 20);
      SetProp (5, TextValue, StringValue "open");
      SetProp (6, TextValue, StringValue "new item");
      SetProp (7, TextValue, StringValue "close") ];
  let open_ = ref 0 in
  let h id =
    (match Lui_store.kind store id with
     | "dropdown-menu" | "context-menu" -> (
       match Lui_store.parent store id with
       | Some p -> Lui_store.kind store p = "menu-trigger" && id <> !open_
       | None -> false)
     | _ -> false)
  in
  let p = Lui_layout.run ~hidden:h store ~measure:no_measure ~width:200. ~height:100. in
  check (float eps) "panel hidden" 0. (place p 4).w;
  open_ := 4;
  (* The frame must leave room for the open panel below the trigger —
     viewport clamping otherwise pulls it up to stay on-screen. *)
  let p = Lui_layout.run ~hidden:h store ~measure:(fun _ _ _ -> Some (30., 10.)) ~width:200. ~height:400. in
  let trig = place p 3 and panel = place p 4 in
  (* anchored default: side below, 4pt offset *)
  check (float eps) "panel below" (trig.y +. trig.h +. 4.) panel.y;
  (* menu-item carries the 2rem min-height contract, so the measured
     10px text grows to a 32px row. *)
  check_rect "item1" panel.x panel.y panel.w 32. (place p 5);
  check_rect "item3" panel.x (panel.y +. 64.) panel.w 32. (place p 7)


(* AC menu row: scroll > column > wrap > horizontal extension row >
   grow box > box > row > icon + text — the slash popup shape. *)
let test_ac_row () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Scroll); CreateNode (3, Column);
      CreateNode (4, Box); CreateExtension (5, "logseq-a", "");
      CreateNode (6, Box); CreateNode (7, Box); CreateNode (8, Row);
      CreateNode (9, Icon); CreateNode (10, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (3, 4, 0);
      InsertChild (4, 5, 0); InsertChild (5, 6, 0); InsertChild (6, 7, 0);
      InsertChild (7, 8, 0); InsertChild (8, 9, 0); InsertChild (8, 10, 1);
      SetProp (5, OrientationValue, StringValue "horizontal");
      SetProp (10, TextValue, StringValue "Query") ];
  let p =
    Lui_layout.run store
      ~measure:(fun id _ _ ->
        (match Lui_store.string_prop store id "text" with
         | Some _ -> Some (30., 10.)
         | None -> None))
      ~width:200. ~height:100.
  in
  check (float eps) "text h" 10. (place p 10).h;
  check (float eps) "wrap h" 10. (place p 4).h

(* ---------- virtual lists ---------- *)

(* root > virtual-list(2) > n 20-px rows keyed "row-i". *)
let vlist_store ?(item_h = 20.) ~n () =
  let store = Lui_store.create () in
  let ops =
    ref
      [ InsertChild (1, 2, 0); CreateNode (2, VirtualList);
        CreateNode (1, Root) ]
  in
  for i = 0 to n - 1 do
    let id = 10 + i in
    ops :=
      InsertChild (2, id, i)
      :: SetProp (id, KeyValue, StringValue (Printf.sprintf "row-%d" i))
      :: SetProp (id, HeightValue, FloatValue item_h)
      :: CreateNode (id, ListItem)
      :: !ops
  done;
  Lui_store.apply_batch store { generation = 1; ops = List.rev !ops };
  store

let vport y h id = if id = 2 then Some (y, h) else None

let check_rounded_text_audit kind =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column); CreateNode (3, kind);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (2, CornerRadius, IntValue 20);
      SetProp (2, BackgroundValue, StringValue "#ffffff");
      SetProp (2, HeightValue, IntValue 40);
      SetProp (3, TextValue, StringValue "Title") ];
  let layout = Lui_layout.create () in
  let measure _ _ _ _ = Some (60., 20.) in
  let audit padding =
    apply store [ SetProp (3, PaddingValue, IntValue padding) ];
    Lui_layout.sync ~scale:2. ~measure ~width:200. ~height:100. layout store;
    Lui_layout.audit ~width:200. ~height:100. layout store
  in
  (match audit 2 with
   | [ Lui_layout.Crowded_text { path; container; radius; text_box; bounds } ] ->
     check (list int) "text path" [1; 2; 3] path;
     check int "rounded ancestor" 2 container;
     check (float eps) "scaled radius" 40. radius;
     check_rect "rounded box" 0. 0. 200. 80. bounds;
     check (float eps) "text inset" 4. text_box.x
   | _ -> fail "expected a crowded text box");
  check bool "padding clears the arc" true (audit 8 = [])

let test_rounded_text_audit () =
  List.iter check_rounded_text_audit [Text; Label; Heading; Paragraph; Link; Kbd]

let test_scroll_audit () =
  let audit ?(outer = Column) ?(props = []) size viewport content =
    let minimum, cross = match size with
      | HeightValue -> MinHeight, WidthValue
      | _ -> MinWidth, HeightValue
    in
    let store = Lui_store.create () in
    apply store
      [ CreateNode (1, Root); CreateNode (2, outer); CreateNode (3, Column);
        CreateNode (4, Scroll); CreateNode (5, Box);
        InsertChild (1, 2, 0); InsertChild (2, 3, 0);
        InsertChild (3, 4, 0); InsertChild (4, 5, 0);
        SetProp (2, WidthValue, IntValue 100);
        SetProp (2, HeightValue, IntValue 100);
        SetProp (3, minimum, IntValue viewport);
        SetProp (4, size, IntValue viewport);
        SetProp (5, cross, IntValue 50);
        SetProp (5, size, IntValue content) ];
    apply store props;
    let layout = Lui_layout.create () in
    Lui_layout.sync ~width:160. ~height:160. layout store;
    Lui_layout.audit ~width:160. ~height:160. layout store
  in
  List.iter (fun (size, expected_axis) ->
    let props = [ SetProp (2, Overflow, StringValue "hidden") ] in
    let trapped source limit = function
      | [ Lui_layout.Trapped_scroller
            { path; axis; constraint_by; clip; viewport; content_extent } ] ->
        check (list int) "store path" [1; 2; 3; 4] path;
        check bool "scroll axis" true (axis = expected_axis);
        check bool "clip owner" true (constraint_by = source);
        let extent (r : Lui_scene.rect) =
          match axis with X -> r.w | Y -> r.h in
        check (float eps) "constraint" limit (extent clip);
        check (float eps) "viewport" 300. (extent viewport);
        check (float eps) "content" 300. content_extent
      | _ -> fail "expected a single trapped scroller"
    in
    trapped (Lui_layout.Ancestor 2) 100. (audit ~props size 300 300);
    let margin = if size = HeightValue then MarginTop else MarginLeft in
    List.iter (fun offset ->
      let props = SetProp (3, margin, IntValue offset) :: props in
      trapped (Lui_layout.Ancestor 2) 100. (audit ~props size 300 300))
      [100; 120];
    trapped Lui_layout.Frame 160. (audit size 300 300);
    check bool "reachable overflow" true (audit ~props size 100 300 = []);
    check bool "short content" true (audit ~props size 300 50 = []);
    check bool "outer scroll reaches inner" true
      (audit ~outer:Scroll size 300 300 = []);
    let outer_size = [SetProp (2, size, IntValue 200)] in
    trapped Lui_layout.Frame 160. (audit ~outer:Scroll ~props:outer_size size 300 300))
    [ HeightValue, Lui_layout.Y; WidthValue, Lui_layout.X ];
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column); CreateNode (3, Scroll);
      CreateNode (4, Box); InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      InsertChild (3, 4, 0); SetProp (4, HeightValue, IntValue 300) ];
  let layout = Lui_layout.create () in
  Lui_layout.sync ~width:100. ~height:100. layout store;
  (match Lui_layout.audit ~width:100. ~height:100. layout store with
   | [ Trapped_scroller { path = [1; 2; 3]; axis = Y; constraint_by = Frame; viewport; _ } ] ->
     check (float eps) "unbounded column expands viewport" 300. viewport.h
   | _ -> fail "expected the frame to trap the auto-sized scroll");
  let store = vlist_store ~n:1000 () in
  apply store [ SetProp (2, HeightValue, IntValue 300) ];
  let layout = Lui_layout.create () in
  Lui_layout.sync ~width:100. ~height:100. ~vport:(vport 0. 100.) layout store;
  check_some_rect "oversized list" 0. 0. 100. 300. (Lui_layout.rect layout 2);
  check bool "virtual range extends past mounted rows" true
    (Lui_layout.audit ~width:100. ~height:100. layout store = [])

(* The mounted window is the fed viewport plus overscan — 1000 logical
   rows never materialize more than a couple dozen. *)
let test_vlist_window_mounts_slice () =
  let store = vlist_store ~n:1000 () in
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "first" 0 f;
  (* 200px viewport over 20px rows = 10 rows (+1 touching) and 4
     overscan past the end *)
  check int "last" 15 l;
  check bool "mounted bounded" true
    (Lui_layout.mounted_count t 2 <= 15);
  check int "one vlist" 1 (List.length (Lui_layout.vlists t));
  (* the list claims the full virtual extent as its frame height *)
  check (float eps) "extent" 20000.
    (Option.get (Lui_layout.virtual_extent t 2));
  check_some_rect "vlist" 0. 0. 100. 20000. (Lui_layout.rect t 2);
  (* mounted rows sit at model positions *)
  check_some_rect "row0" 0. 0. 100. 20. (Lui_layout.rect t 10);
  check_some_rect "row5" 0. 100. 100. 20. (Lui_layout.rect t 15);
  (* unmounted rows have no rect *)
  check bool "unmounted no rect" true
    (Lui_layout.rect t (10 + 500) = None)

(* A memo-hit sync only remounts the window that slid — same store
   revision, no mirror rebuild, just a different fed viewport. *)
let test_vlist_window_moves () =
  let store = vlist_store ~n:1000 () in
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 500. 200.) t store;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  (* [420,780) over 20px rows: items 21..39 *)
  check int "first" 21 f;
  check int "last" 40 l;
  check bool "mounted bounded" true
    (Lui_layout.mounted_count t 2 <= 19);
  check_some_rect "row30" 0. 600. 100. 20. (Lui_layout.rect t 40);
  check bool "before window" true (Lui_layout.rect t 30 = None);
  check bool "after window" true (Lui_layout.rect t 50 = None);
  (* scroll-to-item reaches unmounted rows through the model *)
  check (option int) "key" (Some 30)
    (Lui_layout.virtual_index_of_key t store 2 "row-30");
  check_some_rect "item500" 0. 10000. 100. 20.
    (Lui_layout.virtual_item_rect t 2 ~index:500)

let test_discard_mirror_preserves_virtual_geometry () =
  let store = vlist_store ~n:1000 () and t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  let mounted = Lui_layout.mounted_children t 2 in
  Lui_layout.discard_mirror t;
  check (option (list int)) "mounted window survives" mounted
    (Lui_layout.mounted_children t 2);
  check_some_rect "visible row survives" 0. 100. 100. 20. (Lui_layout.rect t 15);
  check_some_rect "unmounted target survives" 0. 10000. 100. 20.
    (Lui_layout.virtual_item_rect t 2 ~index:500);
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 500. 200.) t store;
  check (option (pair int int)) "new window" (Some (21, 40))
    (Lui_layout.mounted_range t 2);
  check bool "old row is gone" true (Lui_layout.rect t 15 = None);
  check_some_rect "new row rect" 0. 600. 100. 20. (Lui_layout.rect t 40)

(* Measured extents: a row taller than the estimate refines the model
   once mounted, and the total reflects measured + estimated parts. *)
let test_vlist_measured_extents () =
  let store = Lui_store.create () in
  let ops =
    ref
      [ InsertChild (1, 2, 0); CreateNode (2, VirtualList);
        CreateNode (1, Root) ]
  in
  for i = 0 to 99 do
    let id = 10 + i in
    ops :=
      InsertChild (2, id, i)
      :: SetProp (id, HeightValue, FloatValue (if i = 0 then 100. else 20.))
      :: CreateNode (id, ListItem)
      :: !ops
  done;
  Lui_store.apply_batch store { generation = 1; ops = List.rev !ops };
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  (* Estimate = first child's height (100) → the initial window is
     [0,600) → rows 0..6; mounting them measures rows 1-6 at 20, so
     the post-patch remount reaches further down the shrunk strides:
     rows 0..10. Total = 100 + 10*20 + 89*100 estimated. *)
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "first" 0 f;
  check int "last" 11 l;
  check (float eps) "extent" 9200.
    (Option.get (Lui_layout.virtual_extent t 2));
  (* row 1 sits right after the 100px row 0 *)
  check_some_rect "row1" 0. 100. 100. 20. (Lui_layout.rect t 11)

(* A gap between rows participates in the stride: positions and the
   total both include it. *)
let test_vlist_gap () =
  let store = vlist_store ~n:100 () in
  apply store [ SetProp (2, Gap, IntValue 10) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  (* 100 rows * 20 + 99 gaps * 10 = 2990 *)
  check (float eps) "extent" 2990.
    (Option.get (Lui_layout.virtual_extent t 2));
  check_some_rect "row2" 0. 60. 100. 20. (Lui_layout.rect t 12)

(* No vport → the list is unwindowed and mounts every row (the legacy
   behavior hosts without a viewport feed keep). *)
let test_vlist_unwindowed () =
  let store = vlist_store ~n:50 () in
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800. t store;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "all" 50 (l - f);
  check int "mounted" 50 (Lui_layout.mounted_count t 2);
  check_some_rect "row49" 0. 980. 100. 20. (Lui_layout.rect t 59)

(* The mounted window's store ids — what paint and hit-test slice to. *)
let test_vlist_mounted_children () =
  let store = vlist_store ~n:1000 () in
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 500. 200.) t store;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  let ids = Option.get (Lui_layout.mounted_children t 2) in
  check int "window size" (l - f) (List.length ids);
  check int "first id" (10 + f) (List.hd ids);
  check int "last id" (10 + l - 1) (List.nth ids (l - f - 1))

(* Typed [overscan]/[item-extent] drive the mount window; legacy
   data-attrs remain a fallback and lose to typed values. Row heights
   match the configured estimate so measurement does not expand the
   window mid-sync. *)
let test_vlist_typed_props () =
  let store = vlist_store ~item_h:40. ~n:1000 () in
  apply store
    [ SetProp (2, VirtualOverscan, IntValue 0);
      SetProp (2, VirtualItemExtent, FloatValue 40.) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t store;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "typed overscan 0 first" 0 f;
  (* 200px / 40px = 5 rows (+1 touching), no overscan past the end *)
  check int "typed overscan 0 last" 6 l;
  (* Legacy attributes alone still configure the estimate/window. *)
  let legacy = vlist_store ~item_h:50. ~n:1000 () in
  apply legacy
    [ SetProp
        (2, DataAttrs,
          StringValue
            (Lui_protocol.data_attrs_encode
               [ ("data-item-extent", "50"); ("data-overscan", "1") ])) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t legacy;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "legacy overscan first" 0 f;
  (* 200/50 = 4 (+1) + 1 overscan → last 6 *)
  check int "legacy overscan last" 6 l;
  (* Typed props win over conflicting legacy attributes. Rebuild with
     matching row heights so measurement does not widen the window. *)
  let prefer = vlist_store ~item_h:100. ~n:1000 () in
  apply prefer
    [ SetProp
        (2, DataAttrs,
          StringValue
            (Lui_protocol.data_attrs_encode
               [ ("data-item-extent", "50"); ("data-overscan", "8") ]));
      SetProp (2, VirtualOverscan, IntValue 0);
      SetProp (2, VirtualItemExtent, FloatValue 100.) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 200.) t prefer;
  let f, l = Option.get (Lui_layout.mounted_range t 2) in
  check int "typed wins first" 0 f;
  (* 200/100 = 2 (+1), overscan 0 → last 3 (legacy overscan 8 ignored) *)
  check int "typed wins last" 3 l

(* Variable heights settle through measured extents: overscan rows
   above the anchor that differ from the estimate shift the prefix
   sums — the drift the scroller folds back into the offset so the
   anchored row does not visibly jump. *)
let test_vlist_anchor_drift () =
  let store = Lui_store.create () in
  let ops =
    ref
      [ InsertChild (1, 2, 0);
        SetProp
          (2, DataAttrs,
            StringValue
              (Lui_protocol.data_attrs_encode
                 [ ("data-item-extent", "20") ]));
        CreateNode (2, VirtualList); CreateNode (1, Root) ]
  in
  for i = 0 to 99 do
    let id = 10 + i in
    (* Rows 46-49 are really 60 px against the 20-px estimate. *)
    ops :=
      InsertChild (2, id, i)
      :: SetProp
           (id, HeightValue,
             FloatValue (if i >= 46 && i < 50 then 60. else 20.))
      :: CreateNode (id, ListItem) :: !ops
  done;
  Lui_store.apply_batch store { generation = 1; ops = List.rev !ops };
  let t = Lui_layout.create () in
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 0. 300.) t store;
  (* Anchor is item 0 — nothing above it can move. *)
  check (float eps) "no drift at top" 0.
    (Lui_layout.virtual_take_drift t 2);
  (* Jump mid-list: rows 46-49 mount in the overscan band and measure
     60 instead of the 20 estimate — prefix(anchor=50) grew by 160. *)
  Lui_layout.sync ~measure:no_measure4 ~width:100. ~height:800.
    ~vport:(vport 1000. 300.) t store;
  check (float eps) "drift" 160. (Lui_layout.virtual_take_drift t 2);
  (* consume-on-read *)
  check (float eps) "consumed" 0. (Lui_layout.virtual_take_drift t 2);
  (* the model reports corrected positions: item 50 sits at
     46*20 + 4*60 = 1160 *)
  check_some_rect "item50" 0. 1160. 100. 20.
    (Lui_layout.virtual_item_rect t 2 ~index:50)

(* Pixel snapping contract: at a fractional backing scale the exported
   rects land on device-pixel edges, and siblings stacked without a
   gap share their boundary exactly — the same snapped geometry feeds
   paint, hit-test and scroll extents. *)
let test_snapped_edges () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (2, PaddingValue, IntValue 3);
      SetProp (3, HeightValue, IntValue 20);
      SetProp (4, HeightValue, IntValue 20) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~scale:1.5 ~width:200. ~height:100. t store;
  let r3 = Option.get (Lui_layout.rect t 3)
  and r4 = Option.get (Lui_layout.rect t 4) in
  let aligned (r : Lui_scene.rect) =
    r.x = Float.round r.x && r.y = Float.round r.y
    && r.w = Float.round r.w && r.h = Float.round r.h
  in
  check bool "child1 aligned" true (aligned r3);
  check bool "child2 aligned" true (aligned r4);
  (* pad 3 logical = 4.5 device: first child spans 4.5..195.5 and
     snaps to 5..196 (w 191); its bottom 34.5 snaps to 35, which the
     second child shares exactly. *)
  check_rect "child1" 5. 5. 191. 30. r3;
  check_rect "child2 shared edge" 5. 35. 191. 30. r4

(* ---------- incremental mirror ---------- *)

let rect_or_zero t id =
  Option.value ~default:(Lui_scene.rect 0. 0. 0. 0.)
    (Lui_layout.rect t id)

(* Differential oracle: the persistent mirror must produce the same
   rects as a wholesale rebuild of the same store state. *)
let check_equiv msg store t =
  let p = Lui_layout.run store ~measure:no_measure ~width:200. ~height:100. in
  List.iter
    (fun id ->
      let expect = (p id).Lui_paint.p_rect in
      let got = rect_or_zero t id in
      check_rect (Printf.sprintf "%s #%d" msg id) expect.x expect.y
        expect.w expect.h got)
    (Lui_store.preorder store)

let test_child_restyle_allocation () =
  let allocation count =
    let store = Lui_store.create () in
    apply store ([CreateNode (1, Root); CreateNode (2, Grid);
      InsertChild (1, 2, 0); SetProp (2, GridColumns, IntValue 2)] @
      List.concat_map (fun i -> [CreateNode (i+10, Text);
        InsertChild (2, i+10, i); SetProp (i+10, HeightValue, IntValue 10)])
        (List.init count Fun.id));
    let layout = Lui_layout.create () in
    let sync () = Lui_layout.sync ~width:200. ~height:100. layout store in
    sync ();
    let change columns = apply store [SetProp (2, GridColumns, IntValue columns)]; sync () in
    change 3; change 2;
    let before = Gc.allocated_bytes () in
    for step=1 to 4 do change (if step mod 2=0 then 2 else 3) done;
    let bytes = (Gc.allocated_bytes () -. before) /. 4. in
    check bool "Restyling retains incremental replay" true (Lui_layout.stat_steps layout >= 6);
    check_some_rect "First grid cell keeps its width" 0. 0. 100. 10.
      (Lui_layout.rect layout 10);
    bytes
  in
  let small = allocation 64 and large = allocation 1024 in
  Printf.printf "Child restyle allocation: 64=%.0f, 1024=%.0f bytes/update\n%!" small large;
  check bool "Restyling 16 times as many children exceeds 1.3 times linear allocation" true
    (large <= small *. 16. *. 1.3)

let test_child_restyle_produced_order () =
  let store = Lui_store.create () in
  apply store [CreateNode (1, Root); CreateNode (2, Overlay);
    CreateNode (3, Text); CreateNode (4, Box); CreateNode (5, Text);
    CreateNode (6, Box); CreateNode (7, Text); CreateNode (8, Box);
    CreateNode (9, Text); CreateNode (10, Text);
    InsertChild (1,2,0); InsertChild (2,3,0); InsertChild (2,4,1);
    InsertChild (4,5,0); InsertChild (4,6,1); InsertChild (6,7,0);
    InsertChild (2,8,2); InsertChild (8,9,0); InsertChild (2,10,3);
    SetProp (4,DisplayValue,StringValue "contents");
    SetProp (6,DisplayValue,StringValue "contents");
    SetProp (8,DisplayValue,StringValue "none");
    SetProp (3,WidthValue,IntValue 40); SetProp (3,HeightValue,IntValue 20);
    SetProp (5,HeightValue,IntValue 10); SetProp (7,HeightValue,IntValue 15);
    SetProp (9,HeightValue,IntValue 30); SetProp (10,HeightValue,IntValue 25)];
  let layout = Lui_layout.create () in
  let verify ops =
    apply store ops;
    Lui_layout.sync ~width:200. ~height:100. layout store;
    check_equiv "Produced child restyle" store layout
  in
  List.iter verify [ [];
    [SetProp (4,ProgressValue,IntValue 1)];
    [SetProp (6,ProgressValue,IntValue 2)];
    [MoveChild (2,4,0)];
    [MoveChild (4,5,1)];
    [SetProp (8,DisplayValue,StringValue "contents"); MoveChild (2,8,0)];
    [SetProp (4,ProgressValue,IntValue 3)];
    [SetProp (4,DisplayValue,StringValue "none")];
    [RemoveProp (4,DisplayValue)];
    [SetProp (4,DisplayValue,StringValue "contents")];
    [SetProp (2,ProgressValue,IntValue 4)] ]

(* A journal replay through moves, toggles, drops and prop churn keeps
   the mirror identical to a rebuild at every step. *)
let test_incremental_equivalence () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Column);
      CreateNode (3, Row); CreateNode (4, Text); CreateNode (5, Text);
      CreateNode (6, Text); CreateNode (7, Column);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 7, 1);
      InsertChild (3, 4, 0); InsertChild (3, 5, 1); InsertChild (7, 6, 0);
      SetProp (4, WidthValue, IntValue 20); SetProp (4, HeightValue, IntValue 10);
      SetProp (5, WidthValue, IntValue 30); SetProp (5, HeightValue, IntValue 10);
      SetProp (6, WidthValue, IntValue 40); SetProp (6, HeightValue, IntValue 10);
      SetProp (3, Gap, IntValue 5) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "init" store t;
  (* Move a leaf across parents — reuse, not rebuild. *)
  apply store [ MoveChild (7, 4, 0) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "move across" store t;
  check bool "incremental path" true (Lui_layout.stat_steps t > 0);
  (* Same-parent reorder. *)
  apply store [ MoveChild (7, 4, 1) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "reorder" store t;
  (* display:none then back. *)
  apply store [ SetProp (6, DisplayValue, StringValue "none") ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "hidden" store t;
  apply store [ RemoveProp (6, DisplayValue) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "reshown" store t;
  (* RemoveChild leaves a root. *)
  apply store [ RemoveChild (3, 5) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "detached root" store t;
  apply store [ InsertChild (2, 5, 0) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "reattached" store t;
  (* Drop a whole subtree. *)
  apply store [ DropNode 7 ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "dropped subtree" store t;
  (* Layout prop on a survivor. *)
  apply store [ SetProp (5, HeightValue, IntValue 42) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "restyle" store t

(* Deterministic op fuzz: leaf props, reorders, cross-parent moves,
   display toggles and drops keep the mirror rebuild-equivalent. *)
let test_incremental_random () =
  let store = Lui_store.create () in
  let leaves = List.init 10 (fun i -> 10 + i) in
  apply store
    ([ CreateNode (1, Root); CreateNode (2, Column); CreateNode (3, Row);
       InsertChild (1, 2, 0); InsertChild (1, 3, 1) ]
     @ List.concat_map
         (fun i ->
           [ CreateNode (i, Text);
             InsertChild ((if i mod 2 = 0 then 2 else 3), i, (i - 10) / 2);
             SetProp (i, WidthValue, IntValue i);
             SetProp (i, HeightValue, IntValue 10) ])
         leaves);
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  let st = Random.State.make [| 42 |] in
  let pick l = List.nth l (Random.State.int st (List.length l)) in
  for round = 1 to 80 do
    let ops =
      List.init (1 + Random.State.int st 3) (fun _ ->
        let leaf = pick leaves in
        match Random.State.int st 6 with
        | 0 -> SetProp (leaf, WidthValue, IntValue (5 + Random.State.int st 60))
        | 1 -> SetProp (leaf, HeightValue, IntValue (5 + Random.State.int st 40))
        | 2 -> (
          match Lui_store.parent store leaf with
          | Some p -> MoveChild (p, leaf, Random.State.int st 3)
          | None -> SetProp (leaf, PaddingValue, IntValue 0))
        | 3 -> InsertChild ((if Random.State.bool st then 2 else 3), leaf,
                            Random.State.int st 3)
        | 4 ->
          if Lui_store.string_prop store leaf "display" = Some "none"
          then RemoveProp (leaf, DisplayValue)
          else SetProp (leaf, DisplayValue, StringValue "none")
        | _ -> SetProp ((if Random.State.bool st then 2 else 3), Gap,
                        IntValue (Random.State.int st 8)))
    in
    apply store ops;
    Lui_layout.sync ~width:200. ~height:100. t store;
    check_equiv (Printf.sprintf "round %d" round) store t
  done

(* Two store roots: growth under the first shifts the second — the
   scoped rect refresh must cover the moved sibling root's subtree. *)
let test_incremental_root_shift () =
  let store = Lui_store.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Root);
      CreateNode (3, Text); CreateNode (4, Text);
      InsertChild (1, 3, 0); InsertChild (2, 4, 0);
      SetProp (3, HeightValue, IntValue 10);
      SetProp (4, HeightValue, IntValue 10) ];
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "roots init" store t;
  apply store [ SetProp (3, HeightValue, IntValue 40) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "root shifted" store t

(* A 10k-sibling tree stays incremental: one text prop edit replays
   through the journal and relayouts only the dirty path, well under
   the cost of a full mirror rebuild. *)
let test_incremental_large_tree () =
  let store = Lui_store.create () in
  apply store
    ([ CreateNode (1, Root); CreateNode (2, Column); InsertChild (1, 2, 0) ]
     @ List.concat_map
         (fun i ->
           [ CreateNode (10 + i, Text);
             InsertChild (2, 10 + i, i);
             SetProp (10 + i, HeightValue, IntValue 1) ])
         (List.init 10_000 Fun.id));
  let t = Lui_layout.create () in
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "big init" store t;
  let before_steps = Lui_layout.stat_steps t in
  let t0 = Sys.time () in
  apply store [ SetProp (5_000, TextValue, StringValue "x") ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  let dt = Sys.time () -. t0 in
  check bool "journal path" true (Lui_layout.stat_steps t > before_steps);
  check_equiv "big restyle" store t;
  check bool "fast incremental" true (dt < 0.5)

(* Journal ops that land inside a virtual list resync its side forest
   instead of rebuilding the mirror — composed row rects still match a
   fresh full layout of the same store. *)
let test_vlist_incremental_child () =
  let store = vlist_store ~n:30 () in
  let t = Lui_layout.create () in
  (* Frame and measure inputs match [check_equiv]'s oracle exactly —
     no vport, so the whole list mounts like an ordinary column. *)
  Lui_layout.sync ~width:200. ~height:100. t store;
  check int "mounted all" 30 (Lui_layout.mounted_count t 2);
  (* Layout prop on a mounted row replays through the journal. *)
  apply store [ SetProp (15, HeightValue, IntValue 60) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check bool "incremental path" true (Lui_layout.stat_steps t > 0);
  check_equiv "row resized" store t;
  (* A structural op under the list: a new row splices in. *)
  apply store
    [ CreateNode (200, ListItem); InsertChild (2, 200, 3);
      SetProp (200, HeightValue, IntValue 25) ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "row inserted" store t;
  (* And one removed again, then dropped. *)
  apply store [ RemoveChild (2, 12); DropNode 12 ];
  Lui_layout.sync ~width:200. ~height:100. t store;
  check_equiv "row dropped" store t

let test_resize_retains_measurements () =
  let store = Lui_store.create () in
  apply store [CreateNode (1, Column); SetProp (1, HeightViewport, FloatValue 1.)];
  for index = 0 to 99 do
    let id = index + 2 in
    apply store [CreateNode (id, Text); InsertChild (1,id,index);
      SetProp (id, WidthValue, IntValue 100); SetProp (id, TextValue, StringValue "hello")]
  done;
  let measured = ref 0 in
  let measure _ _ _ _ = incr measured; Some (100.,20.) in
  let layout = Lui_layout.create () in
  Lui_layout.sync ~measure ~width:400. ~height:800. layout store;
  measured := 0;
  Lui_layout.sync ~measure ~width:500. ~height:700. layout store;
  check int "Fixed-width text is remeasured during viewport resize" 0 !measured;
  check_some_rect "Viewport-height root" 0. 0. 500. 700. (Lui_layout.rect layout 1);
  let fresh = Lui_layout.create () in
  Lui_layout.sync ~measure ~width:500. ~height:700. fresh store;
  for id = 1 to 101 do
    check (option (of_pp (fun formatter rect -> Format.fprintf formatter "%g,%g %gx%g" rect.Lui_scene.x rect.y rect.w rect.h))) "Resize geometry differs from fresh layout"
      (Lui_layout.rect fresh id) (Lui_layout.rect layout id)
  done

let test_deep_rect_refresh_budget () =
  let store = Lui_store.create () in
  Lui_store.apply_op store (CreateNode (1, Column));
  let next = ref 2 and last = ref 0 in
  for branch = 0 to 127 do
    let parent = ref 1 in
    for depth = 0 to 32 do
      let id = !next in incr next;
      Lui_store.apply_op store (CreateNode (id, Column));
      Lui_store.apply_op store (InsertChild (!parent,id,if depth=0 then branch else 0));
      parent := id;
      if depth=32 then begin
        Lui_store.apply_op store (SetProp (id,HeightValue,IntValue 1)); last := id
      end
    done
  done;
  let layout = Lui_layout.create () in
  Lui_layout.sync ~width:1000. ~height:600. layout store;
  Lui_store.apply_op store (SetProp (1,MarginTop,IntValue 1));
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  Lui_layout.sync ~width:1000. ~height:600. layout store;
  let allocated = Gc.allocated_bytes () -. before in
  Printf.printf "deep absolute geometry refresh: %.0f bytes\n%!" allocated;
  check bool (Printf.sprintf "deep absolute geometry refresh allocates %.0f bytes" allocated)
    true (allocated < 1_000_000.);
  check_some_rect "last leaf follows ancestor offset" 0. 128. 1000. 1.
    (Lui_layout.rect layout !last);
  Lui_store.apply_op store (SetProp (!last,HeightValue,IntValue 2));
  Lui_layout.sync ~width:1000. ~height:600. layout store;
  check_some_rect "scoped refresh follows current ancestry" 0. 128. 1000. 2.
    (Lui_layout.rect layout !last)

let test_created_subtree_mirrored_once () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store [CreateNode (1,Column)];
  Lui_layout.sync ~width:200. ~height:100. layout store;
  let ops = ref [] in
  for id = 2 to 81 do
    ops := InsertChild (id-1,id,0)
      :: SetProp (id,MarginTop,IntValue 0) :: SetProp (id,MarginBottom,IntValue 0)
      :: SetProp (id,PaddingValue,IntValue 0) :: SetProp (id,WidthValue,IntValue 200)
      :: SetProp (id,Gap,IntValue 0) :: CreateNode (id,Column) :: !ops
  done;
  apply store (List.rev !ops @ [SetProp (81,HeightValue,IntValue 10)]);
  let before = Gc.allocated_bytes () in
  Lui_layout.sync ~width:200. ~height:100. layout store;
  let allocated = Gc.allocated_bytes () -. before in
  Printf.printf "created subtree allocated %.0f bytes\n%!" allocated;
  check bool "A new subtree must not be mirrored again for each descendant create"
    true (allocated < 1500000.);
  check_some_rect "new leaf" 0. 0. 200. 10. (Lui_layout.rect layout 81);
  check_equiv "new subtree" store layout

let test_created_identity_reuse () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let settle message ops =
    apply store ops;
    Lui_layout.sync ~width:200. ~height:100. layout store;
    check_equiv message store layout in
  settle "initial" [CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Text);
    CreateNode (4,Text); InsertChild (1,2,0); InsertChild (2,3,0); InsertChild (2,4,1)];
  settle "replace parent identity" [DropNode 2; CreateNode (2,Column);
    CreateNode (3,Text); InsertChild (1,2,0); InsertChild (2,3,0);
    SetProp (3,HeightValue,IntValue 20)];
  check (option reject) "old descendants released" None (Lui_layout.rect layout 4);
  settle "replace attached child identity" [CreateNode (3,Text);
    SetProp (3,HeightValue,IntValue 30); InsertChild (2,3,0)];
  settle "drop then recreate newly inserted identity" [CreateNode (5,Column);
    InsertChild (1,5,1); DropNode 5; CreateNode (5,Text);
    SetProp (5,HeightValue,IntValue 15)];
  settle "created subtree disappears in batch" [CreateNode (6,Column);
    CreateNode (7,Text); InsertChild (1,6,1); InsertChild (6,7,0); DetachSubtree 6];
  List.iter (fun id -> check (option reject) "transient descendants released" None
    (Lui_layout.rect layout id)) [6;7]

let test_updates_before_subtree_disposal () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store [CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Column);
    CreateNode (4,Text); InsertChild (1,2,0); InsertChild (2,3,0); InsertChild (3,4,0)];
  Lui_layout.sync ~width:200. ~height:100. layout store;
  (* A queued property update remains valid in the wire transaction even
     when a later scope disposal removes its target and descendants. *)
  apply store [SetProp (3,Gap,IntValue 8); SetExtensionProp (3,"height",StringValue "40");
    DetachSubtree 2];
  Lui_layout.sync ~width:200. ~height:100. layout store;
  Lui_layout.sync ~width:180. ~height:100. layout store;
  Lui_layout.sync ~width:200. ~height:100. layout store;
  check_equiv "queued update then disposal" store layout;
  List.iter (fun id -> check (option reject) "disposed descendant geometry" None
    (Lui_layout.rect layout id)) [2;3;4]

let test_transient_links_before_disposal () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let settle message ops =
    apply store ops;
    Lui_layout.sync ~width:200. ~height:100. layout store;
    Lui_layout.sync ~width:180. ~height:100. layout store;
    Lui_layout.sync ~width:200. ~height:100. layout store;
    check_equiv message store layout in
  settle "initial" [CreateNode (1,Column); CreateNode (2,Column);
    InsertChild (1,2,0)];
  settle "transient editor subtree" [CreateNode (3,Column); CreateNode (4,Column);
    CreateNode (5,Text); InsertChild (2,3,0); InsertChild (3,4,0);
    InsertChild (4,5,0); DetachSubtree 3];
  settle "insert inside disposed owner" [CreateNode (6,Column); InsertChild (2,6,0)];
  settle "queued child inside disposed owner" [CreateNode (7,Column); CreateNode (8,Text);
    InsertChild (6,7,0); InsertChild (7,8,0); DetachSubtree 6];
  settle "reparent final child" [CreateNode (9,Column); CreateNode (10,Text);
    InsertChild (2,9,0); InsertChild (9,10,0); MoveChild (1,10,1); DetachSubtree 9];
  settle "remove and reinsert live child" [RemoveChild (1,10); InsertChild (1,10,0)];
  settle "discard old position before final move" [CreateNode (11,Column);
    InsertChild (2,11,0); MoveChild (11,10,0); MoveChild (1,10,1); DetachSubtree 11]

let test_nested_disposal_purges_geometry () =
  let store = Lui_store.create () in
  apply store [CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Column);
    CreateNode (4,Text); CreateNode (5,Text); InsertChild (1,2,0); InsertChild (1,3,1);
    InsertChild (2,4,0); InsertChild (3,5,0);
    SetProp (4,HeightValue,IntValue 10); SetProp (5,HeightValue,IntValue 10)];
  let layout = Lui_layout.create () in
  Lui_layout.sync ~width:100. ~height:40. layout store;
  (* Scope disposal can drop one child before dropping its enclosing root
     in the same batch. The mirror must retain the other child until purge. *)
  apply store [DetachSubtree 2; DetachSubtree 1];
  Lui_layout.sync ~width:100. ~height:40. layout store;
  for id = 1 to 5 do
    check (option reject) "disposed geometry is released" None (Lui_layout.rect layout id)
  done;
  apply store [CreateNode (6,Text); SetProp (6,HeightValue,IntValue 20)];
  Lui_layout.sync ~width:100. ~height:40. layout store;
  check_some_rect "subsequent root fills frame" 0. 0. 100. 40. (Lui_layout.rect layout 6)

let test_dispose_hidden_text_flow () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let text_flow id _width =
    if id = 6 && Lui_store.mem store id then
      Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
    else None
  in
  let sync () = Lui_layout.sync ~text_flow ~width:200. ~height:100. layout store in
  apply store
    [ CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Column);
      CreateNode (4,Text); InsertChild (1,2,0); InsertChild (2,3,0);
      InsertChild (3,4,0); SetProp (2,DisplayValue,StringValue "none") ];
  sync ();
  apply store
    [ RemoveChild (3,4); DetachSubtree 4; CreateNode (5,Column);
      CreateNode (6,Text); InsertChild (3,5,0); InsertChild (5,6,0) ];
  sync ();
  apply store [RemoveChild (1,2); DetachSubtree 2];
  sync ();
  check (option reject) "disposed text flow has no geometry" None
    (Lui_layout.rect layout 6)

let test_disappearing_text_flow_falls_back () =
  let run overlay =
    let store = Lui_store.create () and layout = Lui_layout.create () in
    let flow_available = ref true in
    let text_flow id _width =
      if id = 2 && !flow_available then
        Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
      else None
    in
    let sync () = Lui_layout.sync ~text_flow ~width:200. ~height:100. layout store in
    apply store
      [ CreateNode (1,Overlay); CreateNode (4,Box); CreateNode (2,Column); CreateNode (3,Text);
        InsertChild (1,4,0); InsertChild (4,2,0); InsertChild (2,3,0);
        SetProp (4,WidthValue,IntValue 80); SetProp (4,HeightValue,IntValue 50);
        SetProp (4,PopupX,FloatValue 0.);
        SetProp (3,HeightValue,IntValue 10) ];
    sync ();
    check (option reject) "flow descendants have no independent rect" None
      (Lui_layout.rect layout 3);
    flow_available := false;
    apply store [ if overlay then SetProp (4,PopupX,FloatValue 20.)
                  else SetProp (1,WidthValue,IntValue 100) ];
    sync ();
    match Lui_layout.rect layout 3 with
    | Some rect -> check (float eps) "ordinary child height" 10. rect.h
    | None -> fail "disappeared text flow did not fall back to ordinary layout"
  in
  run false;
  run true

let test_custom_text_retry () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let text_flow id width =
    if id = 2 && (Float.is_nan width || width >= 150.) then
      Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
    else None in
  apply store
    [ CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Text);
      InsertChild (1,2,0); InsertChild (2,3,0);
      SetProp (3,HeightValue,IntValue 10) ];
  Lui_layout.set_custom_layout_provider layout
    ~on_error:(fun _ _ -> fail "a declined text measurement must retry")
    (Some (function
      | 1 -> Some { Lui_layout.sizing = (fun _ -> Custom.Constrained);
          algorithm = (fun _ -> { Custom.widths = (fun ~width ~ideal:_ -> [|width *. 0.4|]);
            layout = custom_row }) }
      | _ -> None));
  Lui_layout.sync ~text_flow ~width:200. ~height:100. layout store;
  check_some_rect "retry in custom column" 0. 0. 80. 10. (Lui_layout.rect layout 3);
  Lui_layout.sync ~text_flow ~width:500. ~height:100. layout store;
  check (option reject) "wide allocation accepts shaping" None (Lui_layout.rect layout 3);
  Lui_layout.compute layout ~width:250. ~height:100.;
  check_some_rect "frame-only resize retries shaping" 0. 0. 100. 10. (Lui_layout.rect layout 3);
  let rows = vlist_store ~n:100 () and engine = Lui_layout.create () in
  apply rows [ CreateNode (200,Column); CreateNode (201,Text);
               InsertChild (16,200,0); InsertChild (200,201,0);
               SetProp (201,HeightValue,IntValue 10) ];
  let shape id w = if id = 200 then text_flow 2 w else None in
  let sync y = Lui_layout.sync ~text_flow:shape ~width:400. ~height:800.
      ~vport:(vport y 200.) engine rows in
  sync 0.;
  sync 100.;
  Lui_layout.compute engine ~width:100. ~height:800.;
  check (option (pair (float eps) (float eps))) "retain latest scrolled window"
    (Some (100., 200.)) (Lui_layout.virtual_view engine 2)

let test_width_dependent_text_flow () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let text_flow id width =
    if id = 2 && (Float.is_nan width || width >= 300.) then
      Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
    else None in
  apply store
    [ CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Text);
      InsertChild (1,2,0); InsertChild (2,3,0);
      SetProp (3,HeightValue,IntValue 10) ];
  Lui_layout.sync ~text_flow ~width:200. ~height:100. layout store;
  check_some_rect "ordinary child" 0. 0. 200. 10. (Lui_layout.rect layout 3);
  let syncs = Lui_layout.stat_syncs layout in
  Lui_layout.sync ~text_flow ~width:200. ~height:100. layout store;
  check int "idle frame stays memoized" syncs (Lui_layout.stat_syncs layout);
  Lui_layout.sync ~text_flow ~width:400. ~height:100. layout store;
  check (option reject) "shaping resumes at a supported width" None
    (Lui_layout.rect layout 3)

let test_disappearing_row_flow () =
  let store = vlist_store ~n:100 () and layout = Lui_layout.create () in
  let available = ref true in
  let text_flow id _ =
    if id = 200 && !available then
      Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
    else None in
  apply store
    [ CreateNode (200,Column); CreateNode (201,Text);
      InsertChild (16,200,0); InsertChild (200,201,0);
      SetProp (201,HeightValue,IntValue 10) ];
  let sync y = Lui_layout.sync ~text_flow ~width:100. ~height:800.
      ~vport:(vport y 200.) layout store in
  sync 0.;
  check (option reject) "shaped child" None (Lui_layout.rect layout 201);
  available := false;
  sync 100.;
  let rect = Option.get (Lui_layout.rect layout 201) in
  check (float eps) "row child height" 10. rect.h;
  let ordinary = Lui_layout.create () in
  Lui_layout.sync ~width:100. ~height:800. ~vport:(vport 100. 200.) ordinary store;
  check (float eps) "row child top" (Option.get (Lui_layout.rect ordinary 201)).y rect.y;
  check bool "previous row unmounted" true (Lui_layout.rect layout 10 = None)

let sync_declined_row store layout y =
  let text_flow id width =
    if id = 200 && Float.is_nan width then
      Some { Lui_paint.flow_width = 30.; flow_height = 10.; flow_rects = [] }
    else None in
  Lui_layout.sync ~text_flow ~width:100. ~height:800.
    ~vport:(vport y 200.) layout store

let test_flow_retry_preserves_anchor () =
  let store = vlist_store ~n:100 () and layout = Lui_layout.create () in
  apply store
    [ SetProp (56,HeightValue,IntValue 60);
      CreateNode (200,Column); InsertChild (60,200,0) ];
  sync_declined_row store layout 0.;
  (* Item 46 is measured above the anchor before item 50 declines shaping. *)
  sync_declined_row store layout 1000.;
  check (float eps) "keep the anchor" 40. (Lui_layout.virtual_take_drift layout 2);
  check (float eps) "only once" 0. (Lui_layout.virtual_take_drift layout 2);
  check_some_rect "anchor row" 0. 1040. 100. 20.
    (Lui_layout.virtual_item_rect layout 2 ~index:50)

let test_flow_retry_preserves_row_heights () =
  let store = vlist_store ~n:100 () and layout = Lui_layout.create () in
  apply store
    [ SetProp (12,HeightValue,IntValue 60);
      CreateNode (200,Column); InsertChild (60,200,0) ];
  sync_declined_row store layout 0.;
  sync_declined_row store layout 1000.;
  apply store
    [ CreateNode (201,ListItem); SetProp (201,HeightValue,IntValue 20);
      InsertChild (2,201,2) ];
  sync_declined_row store layout 1000.;
  check_some_rect "new offscreen row" 0. 40. 100. 20.
    (Lui_layout.virtual_item_rect layout 2 ~index:2);
  check_some_rect "shifted measured row" 0. 60. 100. 60.
    (Lui_layout.virtual_item_rect layout 2 ~index:3)

let test_move_child_into_revealed_parent () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [ CreateNode (1,Column); CreateNode (2,Column); CreateNode (3,Column);
      CreateNode (4,Text); SetProp (4,HeightValue,IntValue 20);
      SetProp (3,DisplayValue,StringValue "none");
      InsertChild (1,2,0); InsertChild (1,3,1); InsertChild (2,4,0) ];
  Lui_layout.sync ~width:200. ~height:100. layout store;
  apply store [ RemoveProp (3,DisplayValue); RemoveChild (2,4); InsertChild (3,4,0) ];
  Lui_layout.sync ~width:200. ~height:100. layout store;
  check_equiv "reveal destination and move child" store layout

let test_retained_child_through_disposed_parent () =
  List.iter (fun scale -> List.iter (fun reverse ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    apply store [CreateNode (1,Column);CreateNode (2,Column);CreateNode (3,Text);
      CreateNode (4,Text);InsertChild (1,2,0);InsertChild (2,3,0);InsertChild (1,4,1);
      SetProp (3,HeightValue,IntValue 10);SetProp (4,HeightValue,IntValue 20)];
    Lui_layout.sync ~scale ~width:200. ~height:100. layout store;
    (* Filtering can reuse an existing result in an intermediate row that
       is itself discarded before the next layout frame. *)
    let drops = if reverse then [DetachSubtree 5;DetachSubtree 2]
      else [DetachSubtree 2;DetachSubtree 5] in
    apply store ([CreateNode (5,Column);InsertChild (1,5,1);
      RemoveChild (2,3);InsertChild (5,3,0)] @ drops);
    Lui_layout.sync ~scale ~width:200. ~height:100. layout store;
    Lui_layout.sync ~scale ~width:180. ~height:100. layout store;
    Lui_layout.sync ~scale ~width:200. ~height:100. layout store;
    List.iter (fun id -> check (option reject) "discarded result has no geometry" None
      (Lui_layout.rect layout id)) [2;3;5];
    check_some_rect "surviving row stays usable" 0. 0. 200. (20.*.scale)
      (Lui_layout.rect layout 4);
    Lui_layout.sync ~scale ~width:180. ~height:100. layout store;
    check_some_rect "surviving row resizes normally" 0. 0. 180. (20.*.scale)
      (Lui_layout.rect layout 4)) [false;true]) [1.;2.]

let test_fractional_ancestor_offsets () =
  let store = Lui_store.create () in
  apply store [CreateNode (1,Column);CreateNode (2,Column);CreateNode (3,Column);
    InsertChild (1,2,0);InsertChild (2,3,0);
    SetProp (1,MarginLeft,FloatValue 0.3);SetProp (2,MarginLeft,FloatValue 0.3);
    SetProp (3,MarginLeft,FloatValue 0.3);SetProp (3,WidthValue,IntValue 40);
    SetProp (3,HeightValue,IntValue 10)];
  let layout = Lui_layout.create () in
  Lui_layout.sync ~width:100. ~height:40. layout store;
  check_some_rect "ancestors stay unsnapped" 1. 0. 40. 10. (Lui_layout.rect layout 3);
  apply store [SetProp (2,MarginLeft,FloatValue 0.9)];
  Lui_layout.sync ~width:100. ~height:40. layout store;
  check_some_rect "fractional ancestor update" 2. 0. 40. 10. (Lui_layout.rect layout 3)

let test_split_gap_fraction () =
  let store = Lui_store.create () in
  apply store
    [
      CreateNode (1, Split);
      CreateNode (2, Column);
      CreateNode (3, Column);
      SetProp (1, Gap, IntValue 3);
      InsertChild (1, 2, 0);
      InsertChild (1, 3, 1);
    ];
  let layout = Lui_layout.create () in
  List.iter
    (fun scale ->
      List.iter
        (fun value ->
          apply store [ SetProp (1, ProgressValue, FloatValue value) ];
          Lui_layout.sync ~scale ~width:1000. ~height:400. layout store;
          let first = Option.get (Lui_layout.rect layout 2)
          and second = Option.get (Lui_layout.rect layout 3) in
          let available = 1000. -. (3. *. scale) in
          check (float 0.6) "first pane uses the track excluding its divider"
            (available *. value) first.w;
          check (float 0.6) "second pane uses the remaining track"
            (available *. (1. -. value))
            second.w;
          check (float 0.6) "divider keeps its logical width" (3. *. scale)
            (second.x -. first.x -. first.w))
        [ 0.; 0.25; 0.7; 1. ])
    [ 1.; 2. ]

let test_split_first_width () =
  let properties = Property_map.singleton FirstPaneWidth (FloatValue 246.) in
  check bool "pixel sizing is valid" true (node_properties_supported Split properties);
  check bool "fraction and pixel sizing are mutually exclusive" false
    (node_properties_supported Split (Property_map.add ProgressValue (FloatValue 0.5) properties));
  List.iter (fun scale -> List.iter (fun viewport -> List.iter (fun width ->
    let store = Lui_store.create () in
    apply store [CreateNode (1,Split);CreateNode (2,Column);CreateNode (3,Column);
      SetProp (1,Gap,IntValue 3);SetProp (1,FirstPaneWidth,FloatValue width);
      SetProp (2,MinWidth,IntValue 240);InsertChild (1,2,0);InsertChild (1,3,1)];
    let layout = Lui_layout.create () in
    Lui_layout.sync ~scale ~width:(viewport*.scale) ~height:(300.*.scale) layout store;
    let first = Option.get (Lui_layout.rect layout 2)
    and second = Option.get (Lui_layout.rect layout 3) in
    check (float 0.6) "pixel pane stays fixed while its owner resizes" (width*.scale) first.w;
    check (float 0.6) "the other pane takes the divider-free remainder"
      ((viewport-.width-.3.)*.scale) second.w)
      [0.;246.;300.]) [640.;1000.;1440.]) [1.;2.]

let test_select_menu_alignment () =
  List.iter
    (fun scale ->
      List.iter
        (fun (selected, unavailable, expected) ->
          let store = Lui_store.create () and layout = Lui_layout.create () in
          apply store
            [
              CreateNode (1, Root);
              CreateNode (2, Dialog);
              CreateNode (3, Box);
              CreateNode (4, Select);
              CreateNode (5, DropdownMenu);
              InsertChild (1, 2, 0);
              InsertChild (2, 3, 0);
              InsertChild (3, 4, 0);
              InsertChild (3, 5, 1);
              SetProp (2, WidthValue, IntValue 400);
              SetProp (2, HeightValue, IntValue 300);
              SetProp (2, PaddingValue, IntValue 32);
              SetProp (3, WidthValue, IntValue 256);
              SetProp (3, HeightValue, IntValue 32);
              SetProp (4, WidthValue, IntValue 256);
              SetProp (4, HeightValue, IntValue 32);
              SetProp (5, WidthValue, IntValue 190);
              SetProp (5, PaddingValue, IntValue 4);
              SetProp (5, BorderWidth, IntValue 1);
              SetProp (5, AnchorValue, StringValue "below");
            ];
          for index = 0 to 3 do
            let id = index + 6 in
            apply store
              [
                CreateNode (id, MenuItem);
                InsertChild (5, id, index);
                SetProp (id, HeightValue, IntValue 32);
                SetProp (id, Selected, BoolValue (Some index = selected));
                SetProp (id, SelectionPlacementValue, StringValue "leading");
              ]
          done;
          Option.iter
            (fun (property, value) ->
              apply store [ SetProp (7, property, value) ])
            unavailable;
          let rect id = Option.get (Lui_layout.rect layout id) in
          let sync width height =
            Lui_layout.sync ~scale ~width:(width *. scale)
              ~height:(height *. scale) layout store
          in
          let label id =
            let r = rect id and p = Lui_paint.text_placement_of store id in
            ( r.x +. (p.tp_pad_left *. scale),
              r.y
              +. ((r.h +. ((p.tp_pad_top -. p.tp_pad_bottom) *. scale)) /. 2.)
            )
          in
          let aligned () =
            let tx, ty = label 4 and ix, iy = label (6 + expected) in
            check (float 0.6) "selected label aligns with the trigger" tx ix;
            check (float 0.6) "selected row centers on the trigger" ty iy
          in
          sync 800. 600.;
          aligned ();
          sync 1000. 700.;
          aligned ();
          Lui_layout.invalidate layout;
          sync 1000. 700.;
          aligned ();
          (* Keep the trigger at the viewport edge after the dialog's inset
             clamp. Overlapping selection alignment cannot fit here. *)
          apply store [SetProp (3, MarginLeft, IntValue (-32))];
          sync 400. 320.;
          let popup = rect 5 in
          check bool "small viewport retains accessible menu bounds" true
            (popup.x >= 0. && popup.y >= 0.
            && popup.x +. popup.w <= 400. *. scale
            && popup.y +. popup.h <= 320. *. scale);
          check (float eps) "edge collision keeps below-trigger placement"
            ((rect 4).y +. (rect 4).h +. (4. *. scale))
            popup.y;
          apply store
            [
              SetProp (5, Position, StringValue "fixed");
              SetProp (5, PopupX, FloatValue 100.);
              SetProp (5, PopupY, FloatValue 200.);
            ];
          sync 1000. 700.;
          check (float eps) "explicit point keeps ordinary placement"
            (204. *. scale) (rect 5).y)
        [
          (None, None, 0);
          (Some 0, None, 0);
          (Some 1, None, 1);
          (Some 3, None, 3);
          (Some 1, Some (Enabled, BoolValue false), 0);
        ])
    [ 1.; 2. ]

let test_menu_height_cap () =
  List.iter
    (fun scale ->
      List.iter
        (fun (kind, props) ->
          List.iter
            (fun (maximum, available) ->
              let store = Lui_store.create ()
              and layout = Lui_layout.create () in
              apply store
                [
                  CreateNode (1, Root);
                  CreateNode (2, kind);
                  InsertChild (1, 2, 0);
                  SetProp (2, WidthValue, IntValue 200);
                  SetProp (2, AnchorValue, StringValue "below");
                ];
              apply store props;
              Option.iter
                (fun value ->
                  apply store [ SetProp (2, MaxHeight, IntValue value) ])
                maximum;
              Option.iter
                (fun value ->
                  apply store [ SetProp (2, AvailableHeight, FloatValue value) ])
                available;
              for index = 0 to 29 do
                let id = index + 3 in
                apply store
                  [
                    CreateNode (id, MenuItem);
                    InsertChild (2, id, index);
                    SetProp (id, HeightValue, IntValue 32);
                  ]
              done;
              List.iter
                (fun height ->
                  Lui_layout.sync ~scale ~width:(640. *. scale)
                    ~height:(height *. scale) layout store;
                  let popup = Option.get (Lui_layout.rect layout 2) in
                  let limit =
                    float_of_int (Option.value ~default:288 maximum)
                  in
                  let limit =
                    Float.min limit (Option.value ~default:limit available)
                  in
                  check (float eps) "menu height follows its cap and viewport"
                    (Float.min limit (height -. 16.) *. scale)
                    popup.h;
                  check bool "menu stays within the viewport" true
                    (popup.y >= 0. && popup.y +. popup.h <= height *. scale);
                  let first = Option.get (Lui_layout.rect layout 3)
                  and last = Option.get (Lui_layout.rect layout 32) in
                  check (float eps) "constrained menu rows retain their height"
                    (32. *. scale) first.h;
                  check bool "overflow remains available for scrolling" true
                    (last.y +. last.h > popup.y +. popup.h))
                [ 932.; 180.; 600. ])
            [
              (None, None); (Some 128, None); (Some 480, None); (None, Some 96.);
            ])
        [
          (DropdownMenu, []);
          (ContextMenu, []);
          (Popover, [ SetProp (2, RoleValue, StringValue "menu") ]);
        ])
    [ 1.; 2. ]

(* Protect the intrinsic height of a toast whose body can scroll. *)
let test_toast_content_height () =
  List.iter (fun (body_height, viewport_height, with_action) ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    let backend = { backend_profile = profile MacOS GenericHost;
      apply_batch = (fun batch -> Lui_store.apply_batch store batch; true) } in
    let open Lui_elements in
    let body_action =
      if with_action then Some (`After (button ~height:28 ~text:"Copy" [])) else None in
    let app = Lui_app.create backend () (fun () () -> ())
      (fun _ _ _ -> column [toast ~padding:12
        [toast_content ?body_action ~close:(box ~width:32 ~height:32 [])
          [box ~height:body_height []]]]) in
    Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app)) (fun () ->
      ignore (Lui_app.start app);
      ignore (Lui_app.flush app);
      Lui_layout.sync ~width:640. ~height:viewport_height layout store;
      let rect kind =
        let id = List.find (fun id -> Lui_store.kind store id = kind)
            (Lui_store.preorder store) in
        Option.get (Lui_layout.rect layout id) in
      let card = rect "toast" and scroll = rect "scroll" in
      if with_action then begin
        let copy = rect "button" in
        check bool "body remains scrollable" true (scroll.h > 0. && scroll.h < 320.);
        check bool "copy keeps enough height for its label" true (copy.h >= 24.);
        check bool "copy stays below the scroll and inside the card" true
          (copy.y >= scroll.y +. scroll.h && copy.y +. copy.h <= card.y +. card.h);
        check bool "card fits below the top inset" true
          (card.y +. card.h <= viewport_height)
      end else begin
        check (float eps) "body uses its height up to the scroll cap"
          (float_of_int (min body_height 320)) scroll.h;
        check (float 2.) "toast wraps content and padding"
          (float_of_int (24 + max 32 (min body_height 320))) card.h
      end))
    [20, 720., false; 480, 720., false; 480, 400., true]

let test_short_toast_stack () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let backend = { backend_profile = profile MacOS GenericHost;
    apply_batch = (fun batch -> Lui_store.apply_batch store batch; true) } in
  let open Lui_elements in
  let card body_height =
    toast ~padding:12
      [toast_content ~close:(box ~width:32 ~height:32 [])
         [box ~height:body_height []]] in
  let app = Lui_app.create backend () (fun () () -> ())
      (fun _ _ _ -> column [card 480; card 44]) in
  Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app)) (fun () ->
    ignore (Lui_app.start app);
    ignore (Lui_app.flush app);
    Lui_layout.sync ~width:640. ~height:400. layout store;
    let rects kind =
      Lui_store.preorder store
      |> List.filter_map (fun id ->
        if Lui_store.kind store id = kind then Lui_layout.rect layout id else None) in
    match rects "toast", rects "scroll" with
    | [warning; error], [warning_body; error_body] ->
      check bool "warning retains scrollable space" true (warning_body.h > 0.);
      check bool "error stays below the warning" true
        (error.y >= warning.y +. warning.h);
      check (float eps) "error shows its full message" 44. error_body.h;
      check bool "error stays in the viewport" true (error.y +. error.h <= 400.)
    | _ -> fail "expected two toast cards and their scroll bodies")

let test_popover_capped_content () =
  List.iter (fun scale ->
    let store=Lui_store.create () and layout=Lui_layout.create () in
    apply store [CreateNode (1,Root);CreateNode (2,Popover);InsertChild (1,2,0);
      SetProp (2,Position,StringValue "fixed");SetProp (2,InsetRight,FloatValue 32.);
      SetProp (2,InsetBottom,FloatValue 58.);SetProp (2,WidthValue,IntValue 420);
      SetProp (2,HeightValue,IntValue 686);SetProp (2,MaxHeightViewport,FloatValue 0.86);
      SetProp (2,Gap,IntValue 0);SetProp (2,PaddingValue,IntValue 0);
      SetProp (2,BorderWidth,IntValue 1);
      CreateNode (3,Row);InsertChild (2,3,0);SetProp (3,HeightValue,IntValue 48);
      SetProp (3,MinHeight,IntValue 48);
      CreateNode (4,Column);InsertChild (2,4,1);SetProp (4,GrowValue,FloatValue 1.);
      SetProp (4,MinHeight,IntValue 0);
      CreateNode (5,Scroll);InsertChild (4,5,0);SetProp (5,GrowValue,FloatValue 1.);
      SetProp (5,MinHeight,IntValue 0);
      CreateNode (6,Box);InsertChild (5,6,0);SetProp (6,HeightValue,IntValue 1000)];
    List.iter (fun height ->
      Lui_layout.sync ~scale ~width:(1280.*.scale) ~height:(height*.scale) layout store;
      let panel=Option.get (Lui_layout.rect layout 2) and body=Option.get (Lui_layout.rect layout 5) in
      let available=Float.round (min 686. (height*.0.86)*.scale) -.50.*.scale in
      check (float 0.6) "capped popup reflows its scroll body" available body.h;
      check bool "capped popup contains its scroll viewport" true
        (body.y+.body.h<=panel.y+.panel.h-.scale+.0.6)) [720.;600.;900.]) [1.;2.]

let test_positioned_overlay_child kind position () =
  List.iter (fun parent_kind -> List.iter (fun scale ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    apply store [CreateNode (1, Root); CreateNode (2, parent_kind);
      InsertChild (1,2,0); SetProp (2,PaddingValue,IntValue 0);
      SetProp (2,BorderWidth,IntValue 0);
      CreateNode (3,Box); InsertChild (2,3,0);
      SetProp (3,HeightValue,IntValue 600);
      CreateNode (4,kind); InsertChild (2,4,if parent_kind = ViewThatFits then 0 else 1);
      SetProp (4,Position,StringValue position);
      SetProp (4,InsetRight,FloatValue 32.); SetProp (4,InsetBottom,FloatValue 58.);
      SetProp (4,WidthValue,IntValue 200); SetProp (4,HeightValue,IntValue 180);
      SetProp (4,PaddingValue,IntValue 0); SetProp (4,BorderWidth,IntValue 0);
      SetProp (4,Gap,IntValue 0);
      CreateNode (5,Box); InsertChild (4,5,0);
      SetProp (5,WidthValue,IntValue 40); SetProp (5,HeightValue,IntValue 32)];
    let verify width height right top =
      apply store [SetProp (2,WidthValue,IntValue width);SetProp (2,HeightValue,IntValue height)];
      Lui_layout.sync ~scale ~width:(float_of_int width*.scale) ~height:(float_of_int height*.scale) layout store;
      let panel=Option.get (Lui_layout.rect layout 4)
      and child=Option.get (Lui_layout.rect layout 5) in
      check_rect "authored edges survive shared-cell positioning"
        ((float_of_int width-.200.-.right)*.scale) (top*.scale) (200.*.scale) (180.*.scale) panel;
      check_rect "descendants share the positioned surface origin"
        panel.x panel.y (40.*.scale) (32.*.scale) child in
    verify 640 720 32. (720.-.180.-.58.);
    verify 480 600 32. (600.-.180.-.58.);
    apply store [SetProp (4,InsetRight,FloatValue 64.);
      RemoveProp (4,InsetBottom); SetProp (4,InsetTop,FloatValue 20.)];
    verify 640 720 64. 20.) [1.;2.])
    [Stack;Overlay;Panel;Card;Resizable;ViewThatFits]

let test_fixed_child_escapes_zero_height_parent () =
  List.iter (fun kind ->
    List.iter (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store [CreateNode (1, Root); CreateNode (2, Stack);
        InsertChild (1,2,0); SetProp (2,WidthValue,IntValue 640);
        SetProp (2,HeightValue,IntValue 0); SetProp (2,PaddingValue,IntValue 0);
        SetProp (2,BorderWidth,IntValue 0);
        CreateNode (3,Box); InsertChild (2,3,0);
        SetProp (3,HeightValue,IntValue 1);
        CreateNode (4,kind); InsertChild (2,4,1);
        SetProp (4,Position,StringValue "fixed");
        SetProp (4,InsetRight,FloatValue 32.); SetProp (4,InsetBottom,FloatValue 58.);
        SetProp (4,WidthValue,IntValue 200); SetProp (4,HeightValue,IntValue 180);
        SetProp (4,PaddingValue,IntValue 0); SetProp (4,BorderWidth,IntValue 0);
        CreateNode (5,Box); InsertChild (4,5,0);
        SetProp (5,WidthValue,IntValue 40); SetProp (5,HeightValue,IntValue 32)];
      Lui_layout.sync ~scale ~width:(640.*.scale) ~height:(720.*.scale) layout store;
      let panel=Option.get (Lui_layout.rect layout 4)
      and child=Option.get (Lui_layout.rect layout 5) in
      check_rect "fixed position uses viewport height inside a collapsed parent"
        ((640.-.200.-.32.)*.scale) ((720.-.180.-.58.)*.scale)
        (200.*.scale) (180.*.scale) panel;
      check_rect "fixed descendants share the corrected origin"
        panel.x panel.y (40.*.scale) (32.*.scale) child)
      [1.;2.])
    [Box;Popover]

let test_fixed_popup_ordering () =
  List.iter (fun scale ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    apply store [CreateNode (1, Root); CreateNode (2, Dialog);
      InsertChild (1,2,0); SetProp (2,WidthValue,IntValue 400);
      SetProp (2,HeightValue,IntValue 300); SetProp (2,PaddingValue,IntValue 0);
      SetProp (2,BorderWidth,IntValue 0);
      CreateNode (4,Popover); InsertChild (2,4,0);
      SetProp (4,Position,StringValue "fixed");
      SetProp (4,InsetLeft,FloatValue 600.); SetProp (4,InsetTop,FloatValue 450.);
      SetProp (4,WidthValue,IntValue 100); SetProp (4,HeightValue,IntValue 80);
      SetProp (4,PaddingValue,IntValue 0); SetProp (4,BorderWidth,IntValue 0);
      CreateNode (5,Box); InsertChild (4,5,0);
      SetProp (5,AccessibilityIdentifier,StringValue "fixed-target");
      SetProp (5,WidthValue,IntValue 20); SetProp (5,HeightValue,IntValue 20);
      CreateNode (6,DropdownMenu); InsertChild (5,6,0);
      SetProp (6,AnchorTarget,StringValue "fixed-target");
      SetProp (6,AnchorValue,StringValue "below");
      SetProp (6,WidthValue,IntValue 100); SetProp (6,HeightValue,IntValue 40);
      CreateNode (7,Box); InsertChild (2,7,1);
      SetProp (7,Position,StringValue "fixed");
      SetProp (7,InsetRight,FloatValue 20.); SetProp (7,InsetBottom,FloatValue 20.);
      SetProp (7,WidthValue,IntValue 30); SetProp (7,HeightValue,IntValue 30)];
    Lui_layout.sync ~scale ~width:(800.*.scale) ~height:(600.*.scale) layout store;
    let panel = Option.get (Lui_layout.rect layout 4)
    and menu = Option.get (Lui_layout.rect layout 6)
    and fixed_box = Option.get (Lui_layout.rect layout 7) in
    check_rect "fixed popup inside a centered dialog uses viewport coordinates"
      (600.*.scale) (450.*.scale) (100.*.scale) (80.*.scale) panel;
    check_rect "popup anchors follow descendants of corrected fixed popups"
      (600.*.scale) (474.*.scale) (100.*.scale) (40.*.scale) menu;
    check_rect "fixed non-popup inside a centered dialog uses viewport coordinates"
      (750.*.scale) (550.*.scale) (30.*.scale) (30.*.scale) fixed_box)
    [1.;2.]

let test_surface_defaults () =
  List.iter (fun (kind, padding) ->
    List.iter (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store [CreateNode (1, Root); CreateNode (2, kind);
        InsertChild (1,2,0); SetProp (2,WidthValue,IntValue 200);
        CreateNode (3,Box); CreateNode (4,Box);
        InsertChild (2,3,0); InsertChild (2,4,1);
        SetProp (3,HeightValue,IntValue 20); SetProp (4,HeightValue,IntValue 30)];
      let verify padding gap =
        Lui_layout.sync ~scale ~width:(400. *. scale) ~height:(400. *. scale) layout store;
        let first = Option.get (Lui_layout.rect layout 3)
        and second = Option.get (Lui_layout.rect layout 4) in
        check (float eps) "surface padding" (padding *. scale) first.x;
        check (float eps) "surface stretches children" ((200. -. 2. *. padding) *. scale) first.w;
        check (float eps) "vertical gap, not overlap" ((20. +. gap) *. scale) (second.y -. first.y)
      in
      verify padding 12.;
      apply store [SetProp (2,PaddingValue,IntValue 0);SetProp (2,Gap,IntValue 0)];
      verify 0. 0.
    ) [1.; 2.]
  ) [Card,16.;Panel,12.]

let test_popover_available_height () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Popover);
          InsertChild (1, 2, 0);
          SetProp (2, WidthValue, IntValue 200);
          SetProp (2, PopupX, FloatValue 100.);
          SetProp (2, PopupY, FloatValue 40.);
          SetProp (2, AvailableHeight, FloatValue 96.);
        ];
      for index = 0 to 29 do
        let id = index + 3 in
        apply store
          [
            CreateNode (id, Box);
            InsertChild (2, id, index);
            SetProp (id, HeightValue, IntValue 32);
          ]
      done;
      let size height expected =
        Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(height *. scale)
          layout store;
        let popup = Option.get (Lui_layout.rect layout 2) in
        check (float eps) "non-menu popover honors available height"
          (expected *. scale) popup.h;
        check bool "non-menu popover stays in the viewport" true
          (popup.y >= 0. && popup.y +. popup.h <= height *. scale)
      in
      size 932. 96.;
      size 64. 64.;
      size 600. 96.;
      apply store [ SetProp (2, MaxHeight, IntValue 64) ];
      size 600. 64.;
      apply store [ SetProp (2, AvailableHeight, FloatValue 32.) ];
      size 600. 32.)
    [ 1.; 2. ]

let test_frozen_popover_anchor () =
  let property = List.find_opt
    (fun p -> Lui_wire_schema.property_name p = "anchor-rect")
    Lui_wire_schema.all_properties in
  check bool "frozen anchors are supported" true (Option.is_some property);
  let property = Option.get property in
  List.iter (fun scale ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    apply store [CreateNode (1, Root); CreateNode (2, Popover);
      InsertChild (1, 2, 0); SetProp (2, AnchorValue, StringValue "below");
      SetProp (2, property, StringValue "961.5 341.953125 208 20");
      SetProp (2, AnchorAlignmentValue, StringValue "center");
      SetProp (2, AnchorOffset, FloatValue 0.);
      SetProp (2, WidthValue, IntValue 310); SetProp (2, HeightValue, IntValue 342)];
    let geometry width height x y popup_height =
      Lui_layout.sync ~scale ~width:(width *. scale) ~height:(height *. scale) layout store;
      check_rect "frozen anchor geometry" (Float.round (x *. scale)) (Float.round (y *. scale))
        (310. *. scale) (Float.round (popup_height *. scale)) (Option.get (Lui_layout.rect layout 2)) in
    geometry 1280. 720. 910.5 361.953125 342.;
    geometry 1280. 500. 910.5 8. 333.953125;
    geometry 600. 500. 282. 8. 333.953125;
    apply store [SetProp (2, property, StringValue "30 80 40 20")];
    geometry 600. 720. 8. 100. 342.) [1.; 2.]

let test_vlist_inside_centered_dialog () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [
      CreateNode (1, Root);
      CreateNode (40, Dialog);
      InsertChild (1, 40, 0);
      SetProp (40, WidthValue, IntValue 100);
      SetProp (40, HeightValue, IntValue 100);
      CreateNode (2, VirtualList);
      InsertChild (40, 2, 0);
    ];
  for i = 0 to 4 do
    let id = 10 + i in
    apply store
      [
        CreateNode (id, ListItem);
        InsertChild (2, id, i);
        SetProp (id, KeyValue, StringValue (Printf.sprintf "row-%d" i));
        SetProp (id, HeightValue, IntValue 20);
      ]
  done;
  Lui_layout.sync ~measure:no_measure4 ~width:200. ~height:200.
    ~vport:(vport 0. 100.) layout store;
  check_some_rect "centered dialog" 50. 50. 100. 100.
    (Lui_layout.rect layout 40);
  check_some_rect "virtual list follows dialog" 50. 50. 100. 100.
    (Lui_layout.rect layout 2);
  check_some_rect "virtual row follows dialog" 50. 50. 100. 20.
    (Lui_layout.rect layout 10)

let test_retained_popover_target_inside_vlist () =
  let store = vlist_store ~n:8 () and layout = Lui_layout.create () in
  apply store
    [
      CreateNode (20, Box);
      InsertChild (13, 20, 0);
      SetProp (20, AccessibilityIdentifier, StringValue "sort-trigger");
      SetProp (20, WidthValue, IntValue 24);
      SetProp (20, HeightValue, IntValue 20);
      CreateNode (30, Popover);
      InsertChild (1, 30, 1);
      SetProp (30, AnchorValue, StringValue "below");
      SetProp (30, AnchorTarget, StringValue "sort-trigger");
      SetProp (30, AnchorAlignmentValue, StringValue "start");
      SetProp (30, AnchorOffset, FloatValue 4.);
      SetProp (30, WidthValue, IntValue 50);
      SetProp (30, HeightValue, IntValue 20);
    ];
  let scroll = ref 0. in
  let anchor_shift id = if id = 20 then (0., -. !scroll) else (0., 0.) in
  let sync () =
    Lui_layout.sync ~measure:no_measure4 ~anchor_shift ~width:100.
      ~height:200. ~vport:(vport 0. 200.) layout store
  in
  sync ();
  check_some_rect "mounted target" 0. 60. 24. 20. (Lui_layout.rect layout 20);
  check_some_rect "initially mounted virtual target popover" 0. 84. 50. 20.
    (Lui_layout.rect layout 30);
  scroll := 40.;
  sync ();
  check_some_rect "virtual target popover follows scroll" 0. 44. 50. 20.
    (Lui_layout.rect layout 30)

let test_retained_popover_target () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      let scroll = ref (0., 0.) in
      let anchor_shift id =
        if id = 2 then
          let x, y = !scroll in
          (-.x *. scale, -.y *. scale)
        else (0., 0.)
      in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Box);
          CreateNode (3, Popover);
          InsertChild (1, 2, 0);
          InsertChild (1, 3, 1);
          SetProp (2, AccessibilityIdentifier, StringValue "filter-trigger");
          SetProp (2, WidthValue, IntValue 24);
          SetProp (2, HeightValue, IntValue 24);
          SetProp (2, Position, StringValue "fixed");
          SetProp (2, InsetLeft, FloatValue 500.);
          SetProp (2, InsetTop, FloatValue 80.);
          SetProp (3, AnchorValue, StringValue "below");
          SetProp (3, AnchorTarget, StringValue "filter-trigger");
          SetProp (3, AnchorAlignmentValue, StringValue "end");
          SetProp (3, AnchorOffset, FloatValue 4.);
          SetProp (3, WidthValue, IntValue 234);
          SetProp (3, HeightValue, IntValue 178);
        ];
      let check_geometry width height expected =
        Lui_layout.sync ~anchor_shift ~scale ~width:(width *. scale)
          ~height:(height *. scale) layout store;
        let actual = Option.get (Lui_layout.rect layout 3) in
        let x, y, w, h = expected in
        check_rect "retained target geometry" (x *. scale) (y *. scale)
          (w *. scale) (h *. scale) actual
      in
      check_geometry 640. 720. (290., 108., 234., 178.);
      apply store
        [
          SetProp (2, InsetLeft, FloatValue 300.);
          SetProp (2, InsetTop, FloatValue 250.);
        ];
      check_geometry 640. 720. (90., 278., 234., 178.);
      check_geometry 640. 400. (90., 68., 234., 178.);
      let full_builds =
        Lui_layout.stat_syncs layout - Lui_layout.stat_steps layout
      in
      scroll := (40., 100.);
      check_geometry 640. 400. (50., 178., 234., 178.);
      check int "scrolling an anchor preserves the incremental mirror"
        full_builds
        (Lui_layout.stat_syncs layout - Lui_layout.stat_steps layout);
      scroll := (0., 0.);
      check_geometry 640. 400. (90., 68., 234., 178.);
      apply store [ SetProp (3, AnchorAlignmentValue, StringValue "start") ];
      check_geometry 640. 720. (300., 278., 234., 178.);
      apply store [ SetProp (3, HeightValue, IntValue 40) ];
      check_geometry 640. 400. (300., 278., 234., 40.);
      apply store
        [
          SetProp (2, InsetLeft, FloatValue 10.);
          SetProp (3, AnchorAlignmentValue, StringValue "end");
        ];
      Lui_layout.sync ~anchor_shift ~scale ~width:(640. *. scale)
        ~height:(400. *. scale) layout store;
      let clamped = Option.get (Lui_layout.rect layout 3) in
      check bool "left collision remains inside the viewport" true
        (clamped.x >= 0. && clamped.x +. clamped.w <= 640. *. scale);
      let hidden message =
        Lui_layout.sync ~anchor_shift ~scale ~width:(640. *. scale)
          ~height:(400. *. scale) layout store;
        check bool message true
          (match Lui_layout.rect layout 3 with
          | None -> true
          | Some region -> region.w = 0. || region.h = 0.)
      in
      apply store [ SetProp (2, Inert, BoolValue true) ];
      hidden "an inert target cannot leave its popup visible";
      apply store
        [ RemoveProp (2, Inert); SetProp (2, InsetLeft, FloatValue 300.) ];
      check_geometry 640. 400. (90., 278., 234., 40.);
      apply store
        [ SetProp (2, AccessibilityIdentifier, StringValue "renamed-trigger") ];
      hidden "renaming a target invalidates its old reference";
      apply store [ SetProp (3, AnchorTarget, StringValue "renamed-trigger") ];
      check_geometry 640. 400. (90., 278., 234., 40.);
      apply store [ DropNode 2 ];
      Lui_layout.sync ~anchor_shift ~scale ~width:(640. *. scale)
        ~height:(400. *. scale) layout store;
      check bool "missing target does not become a viewport-anchored popup" true
        (match Lui_layout.rect layout 3 with
        | None -> true
        | Some missing -> missing.w = 0. || missing.h = 0.);
      apply store
        [
          CreateNode (4, Box);
          InsertChild (1, 4, 0);
          SetProp (4, AccessibilityIdentifier, StringValue "renamed-trigger");
          SetProp (4, WidthValue, IntValue 24);
          SetProp (4, HeightValue, IntValue 24);
          SetProp (4, Position, StringValue "fixed");
          SetProp (4, InsetLeft, FloatValue 300.);
          SetProp (4, InsetTop, FloatValue 250.);
        ];
      check_geometry 640. 400. (90., 278., 234., 40.);
      apply store [ RemoveProp (4, AccessibilityIdentifier) ];
      hidden "removing a target identifier invalidates its reference")
    [ 1.; 2. ]

let test_anchor_alignment_offset () =
  let open Lui_json_view in
  List.iter (fun value ->
    check bool "Alignment offsets reject nonfinite values" false
      (property_value_supported AnchorAlignmentOffset (FloatValue value)))
    [Float.nan;Float.infinity;Float.neg_infinity];
  check bool "Alignment offsets require an anchor" false
    (node_properties_supported Popover
       (Property_map.singleton AnchorAlignmentOffset (FloatValue 5.5)));
  List.iter (fun scale ->
    List.iter (fun side ->
      List.iter (fun alignment ->
        List.iter (fun offset ->
          let store = Lui_store.create () and layout = Lui_layout.create () in
          let backend = {backend_profile=profile MacOS GenericHost;
            apply_batch=(fun batch -> Lui_store.apply_batch store batch; true)} in
          let view = Obj ["kind",Str "box";"width",Num 80.;"height",Num 32.;
            "margin-left",Num 100.;"margin-top",Num 100.;
            "children",Arr [Obj ["kind",Str "popover";"width",Num 60.;"height",Num 40.;
              "anchor",Str side;"anchor-alignment",Str alignment;
              "anchor-alignment-offset",Num offset]]] in
          let app = Lui_app.create backend () (fun () () -> ())
            (fun _ _ _ -> Lui_elements.column
              [Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ()) view]) in
          ignore (Lui_app.start app); ignore (Lui_app.flush app);
          Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(480. *. scale) layout store;
          let popup = List.find (fun id -> Lui_store.kind store id="popover") (Lui_store.preorder store) in
          let rect = Option.get (Lui_layout.rect layout popup) in
          let vertical = side="above" || side="below" in
          let anchor_size,popup_size,viewport = if vertical then 80.,60.,640. else 32.,40.,480. in
          let baseline = if alignment="end" then 100. +. anchor_size -. popup_size else 100. in
          let expect offset rect =
            let expected = baseline +. (if alignment="end" then -.offset else offset) in
            let expected = Float.round (Float.max 0. (Float.min expected (viewport -. popup_size)) *. scale) in
            check (float eps) (Printf.sprintf "%s/%s offset=%g scale=%g" side alignment offset scale)
              expected (if vertical then rect.Lui_scene.x else rect.y) in
          expect offset rect;
          Lui_store.apply_op store (SetProp (popup,AnchorAlignmentOffset,FloatValue (-.offset)));
          Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(480. *. scale) layout store;
          expect (-.offset) (Option.get (Lui_layout.rect layout popup));
          Lui_store.apply_op store (RemoveProp (popup,AnchorAlignmentOffset));
          Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(480. *. scale) layout store;
          expect 0. (Option.get (Lui_layout.rect layout popup));
          ignore (Lui_app.dispose app)) [0.;5.5;(-5.5);1000.;(-1000.)])
        ["start";"end"])
      ["above";"below";"left";"right"])
    [1.;2.]

let test_anchored_popover_side_height () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Box);
          CreateNode (3, Popover);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          SetProp (2, WidthValue, IntValue 120);
          SetProp (2, HeightValue, IntValue 32);
          SetProp (2, MarginLeft, IntValue 64);
          SetProp (2, MarginTop, IntValue 96);
          SetProp (3, WidthValue, IntValue 226);
          SetProp (3, MaxHeight, IntValue 288);
          SetProp (3, AnchorValue, StringValue "below");
        ];
      for index = 0 to 29 do
        let id = index + 4 in
        apply store
          [
            CreateNode (id, Box);
            InsertChild (3, id, index);
            SetProp (id, HeightValue, IntValue 32);
          ]
      done;
      List.iter
        (fun (height, y, h) ->
          Lui_layout.sync ~scale ~width:(640. *. scale)
            ~height:(height *. scale) layout store;
          let popup = Option.get (Lui_layout.rect layout 3) in
          check (float eps) "anchored popover retains its trigger edge"
            (64. *. scale) popup.x;
          check (float eps) "anchored popover fits its resolved side"
            (h *. scale) popup.h;
          check (float eps) "anchored popover does not cover its trigger"
            (y *. scale) popup.y)
        [
          (932., 132., 288.);
          (329., 132., 189.);
          (220., 8., 84.);
          (932., 132., 288.);
        ])
    [ 1.; 2. ]

let test_nested_popover_side_width () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [
          CreateNode (1, Root);
          CreateNode (2, Popover);
          CreateNode (3, Box);
          CreateNode (4, Popover);
          CreateNode (5, Box);
          CreateNode (6, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          InsertChild (2, 6, 1);
          InsertChild (6, 4, 0);
          InsertChild (4, 5, 0);
          SetProp (2, WidthValue, IntValue 280);
          SetProp (2, HeightValue, IntValue 466);
          SetProp (2, AnchorValue, StringValue "below");
          SetProp (2, AnchorRect, StringValue "337. 200. 1. 1.");
          SetProp (2, AnchorAlignmentValue, StringValue "center");
          SetProp (2, AnchorOffset, FloatValue 0.);
          SetProp (3, AccessibilityIdentifier, StringValue "cm-sub");
          SetProp (3, WidthValue, IntValue 264);
          SetProp (3, HeightValue, IntValue 32);
          SetProp (3, MarginLeft, IntValue 8);
          SetProp (3, MarginTop, IntValue 100);
          SetProp (5, WidthValue, IntValue 382);
          SetProp (5, HeightValue, IntValue 410);
          SetProp (4, AnchorValue, StringValue "right");
          SetProp (4, AnchorTarget, StringValue "cm-sub");
          SetProp (4, AnchorOffset, FloatValue 4.);
        ];
      Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(620. *. scale)
        layout store;
      let target = Option.get (Lui_layout.rect layout 3)
      and popup = Option.get (Lui_layout.rect layout 4) in
      let offset = 4. *. scale and padding = 8. *. scale in
      let right_lane =
        (640. *. scale) -. target.Lui_scene.x -. target.w -. offset -. padding
      and left_lane = target.Lui_scene.x -. offset -. padding in
      check bool "the wider horizontal lane is positive" true
        (left_lane > right_lane && left_lane > 0.);
      check (float eps) "nested popover shrinks into the wider side lane"
        left_lane popup.w;
      check (float eps) "nested popover keeps the flipped side edge"
        (target.x -. offset -. left_lane) popup.x;
      check bool "shrunk popover is horizontally separated from its parent"
        true (popup.x +. popup.w <= target.x -. offset +. eps);
      check bool "shrunk popover stays inside the viewport" true
        (popup.x >= padding -. eps
         && popup.x +. popup.w <= (640. *. scale) -. padding +. eps);

      let ordinary_store = Lui_store.create () and ordinary_layout = Lui_layout.create () in
      apply ordinary_store
        [
          CreateNode (1, Root);
          CreateNode (2, Box);
          CreateNode (3, Popover);
          InsertChild (1, 2, 0);
          InsertChild (1, 3, 1);
          SetProp (2, AccessibilityIdentifier, StringValue "outside-trigger");
          SetProp (2, WidthValue, IntValue 24);
          SetProp (2, HeightValue, IntValue 24);
          SetProp (2, Position, StringValue "fixed");
          SetProp (2, InsetLeft, FloatValue 500.);
          SetProp (2, InsetTop, FloatValue 100.);
          SetProp (3, WidthValue, IntValue 382);
          SetProp (3, HeightValue, IntValue 410);
          SetProp (3, AnchorValue, StringValue "right");
          SetProp (3, AnchorTarget, StringValue "outside-trigger");
          SetProp (3, AnchorOffset, FloatValue 4.);
        ];
      Lui_layout.sync ~scale ~width:(640. *. scale) ~height:(620. *. scale)
        ordinary_layout ordinary_store;
      let ordinary = Option.get (Lui_layout.rect ordinary_layout 3) in
      check (float eps) "ordinary popovers do not shrink into a nested lane"
        (382. *. scale) ordinary.w)
    [ 1.; 2. ]

let test_popup_collision_padding () =
  List.iter (fun value ->
    check bool "collision padding rejects invalid extents" false
      (property_value_supported CollisionPadding (FloatValue value)))
    [-1.; Float.nan; Float.infinity; Float.neg_infinity];
  List.iter (fun scale ->
    let store = Lui_store.create () and layout = Lui_layout.create () in
    apply store [CreateNode (1, Root); CreateNode (2, Box); CreateNode (3, Popover);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0);
      SetProp (2, WidthValue, IntValue 120); SetProp (2, HeightValue, IntValue 32);
      SetProp (2, MarginLeft, IntValue 64); SetProp (2, MarginTop, IntValue 96);
      SetProp (3, WidthValue, IntValue 226); SetProp (3, MaxHeight, IntValue 288);
      SetProp (3, AnchorValue, StringValue "below");
      SetProp (3, CollisionPadding, FloatValue 5.)];
    for index = 0 to 29 do
      let id = index + 4 in
      apply store [CreateNode (id, Box); InsertChild (3, id, index);
        SetProp (id, HeightValue, IntValue 32)]
    done;
    let check_geometry width height x y w h =
      Lui_layout.sync ~scale ~width:(width *. scale) ~height:(height *. scale) layout store;
      check_rect "configured collision padding follows the live viewport"
        (x *. scale) (y *. scale) (w *. scale) (h *. scale)
        (Option.get (Lui_layout.rect layout 3)) in
    List.iter (fun (height,y,h) -> check_geometry 640. height 64. y 226. h)
      [932.,132.,288.;329.,132.,192.;220.,5.,87.;932.,132.,288.];
    apply store [SetProp (3, CollisionPadding, FloatValue 12.)];
    check_geometry 640. 220. 64. 12. 226. 80.;
    apply store [RemoveProp (3, CollisionPadding)];
    check_geometry 640. 220. 64. 8. 226. 84.;
    apply store [SetProp (3, CollisionPadding, FloatValue 5.);
      RemoveProp (3, AnchorValue); SetProp (3, PopupX, FloatValue 999.);
      SetProp (3, PopupY, FloatValue 999.); SetProp (3, MaxHeight, IntValue 64)];
    check_geometry 200. 100. 5. 31. 190. 64.;
    apply store [SetProp (3, PopupX, FloatValue (-999.));
      SetProp (3, PopupY, FloatValue (-999.))];
    check_geometry 200. 100. 5. 5. 190. 64.;
    apply store [SetProp (3, CollisionPadding, FloatValue 0.)];
    check_geometry 200. 100. 0. 0. 200. 64.) [1.;2.]

let test_menu_role_layout () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [
      CreateNode (1, Root);
      CreateNode (2, Popover);
      InsertChild (1, 2, 0);
      SetProp (2, WidthValue, IntValue 200);
    ];
  for index = 0 to 29 do
    let id = index + 3 in
    apply store
      [
        CreateNode (id, MenuItem);
        InsertChild (2, id, index);
        SetProp (id, HeightValue, IntValue 32);
      ]
  done;
  let height () =
    Lui_layout.sync ~width:640. ~height:932. layout store;
    (Option.get (Lui_layout.rect layout 2)).h
  in
  check (float eps) "ordinary popovers retain their content height" 932.
    (height ());
  apply store [ SetProp (2, RoleValue, StringValue "menu") ];
  check (float eps) "adding menu semantics invalidates height" 288. (height ());
  apply store [ SetProp (2, RoleValue, StringValue "") ];
  check (float eps) "removing menu semantics restores content height" 932.
    (height ())

let test_button_custom_content () =
  List.iter (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [ CreateNode (1, Root); CreateNode (2, Row);
          CreateNode (3, Button); CreateNode (4, Row); CreateNode (5, Box);
          CreateNode (6, Button);
          InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 6, 1);
          InsertChild (3, 4, 0); InsertChild (4, 5, 0);
          SetProp (3, InlineIconName, StringValue "keyboard");
          SetProp (3, HeightValue, IntValue 30);
          SetProp (3, PaddingHorizontal, IntValue 10);
          SetProp (3, PaddingVertical, IntValue 0);
          SetProp (5, WidthValue, IntValue 120);
          SetProp (5, HeightValue, IntValue 20);
          SetProp (6, InlineIconName, StringValue "x");
          SetProp (6, HeightValue, IntValue 30) ];
      Lui_layout.sync ~scale ~width:(600. *. scale) ~height:(80. *. scale)
        layout store;
      let rect id = Option.get (Lui_layout.rect layout id) in
      let button = rect 3 and child = rect 5 in
      check (float eps) "custom content determines button width"
        (140. *. scale) button.w;
      check bool "custom content stays inside its button" true
        (child.x >= button.x && child.x +. child.w <= button.x +. button.w);
      check (float eps) "childless icon buttons remain square"
        (30. *. scale) (rect 6).w;
      apply store [RemoveChild (4, 5); RemoveChild (3, 4)];
      Lui_layout.sync ~scale ~width:(600. *. scale) ~height:(80. *. scale)
        layout store;
      check (float eps) "removing custom content restores icon sizing"
        (30. *. scale) (rect 3).w)
    [1.; 2.]

let test_choice_intrinsic_size () =
  List.iter
    (fun kind ->
      List.iter
        (fun scale ->
          List.iter
            (fun labelled ->
              let store = Lui_store.create () in
              apply store
                ([
                   CreateNode (1, Root);
                   CreateNode (2, Row);
                   CreateNode (3, kind);
                   InsertChild (1, 2, 0);
                   InsertChild (2, 3, 0);
                   SetProp (2, WidthValue, IntValue 200);
                   SetProp (2, HeightValue, IntValue 64);
                   SetProp (2, CrossAlignment, StringValue "center");
                 ]
                @
                if labelled then
                  [ SetProp (3, TextValue, StringValue "Choice") ]
                else []);
              let layout = Lui_layout.create () in
              Lui_layout.sync ~scale
                ~measure:(fun _ _ _ _ -> Some (80. *. scale, 20. *. scale))
                ~width:(200. *. scale) ~height:(64. *. scale) layout store;
              let r = Option.get (Lui_layout.rect layout 3) in
              check (float eps) "choice intrinsic width"
                ((if labelled then 104. else 16.) *. scale)
                r.w;
              check (float eps) "choice intrinsic height"
                ((if labelled then 20. else 16.) *. scale)
                r.h;
              apply store
                [
                  SetProp (3, WidthValue, IntValue 12);
                  SetProp (3, HeightValue, IntValue 12);
                ];
              Lui_layout.sync ~scale ~measure:no_measure4 ~width:(200. *. scale)
                ~height:(64. *. scale) layout store;
              check (float eps) "explicit choice width wins" (12. *. scale)
                (Option.get (Lui_layout.rect layout 3)).w;
              check (float eps) "explicit choice height wins" (12. *. scale)
                (Option.get (Lui_layout.rect layout 3)).h)
            [ false; true ])
        [ 1.; 2. ])
    [ Checkbox; Radio ]

let test_auto_container_width () =
  List.iter (fun scale -> List.iter (fun kind ->
    let store=Lui_store.create () and layout=Lui_layout.create () in
    apply store [CreateNode (1,Root);CreateNode (2,Column);InsertChild (1,2,0);
      SetProp (2,CrossAlignment,StringValue "start");
      CreateNode (3,kind);InsertChild (2,3,0);SetProp (3,WidthValue,IntValue 120);
      CreateNode (4,Box);InsertChild (3,4,0);SetProp (4,WidthValue,IntValue 73);
      SetProp (4,HeightValue,IntValue 18)];
    let sync ()=Lui_layout.sync ~scale ~width:(200.*.scale) ~height:(300.*.scale) layout store in
    let width ()=(Option.get (Lui_layout.rect layout 3)).w in
    sync ();check (float eps) "explicit width" (120.*.scale) (width ());
    apply store [SetProp (3,WidthValue,StringValue "auto")];sync ();
    check (float eps) "auto follows its content" (73.*.scale) (width ());
    apply store [SetProp (3,MinWidth,IntValue 90);SetProp (3,MaxWidth,IntValue 100)];sync ();
    check (float eps) "auto honors minimum" (90.*.scale) (width ());
    apply store [RemoveProp (3,MinWidth);SetProp (3,MaxWidth,IntValue 60)];sync ();
    check (float eps) "auto honors maximum" (60.*.scale) (width ());
    apply store [RemoveProp (3,MaxWidth);SetProp (3,WidthValue,IntValue 0)];sync ();
    check (float eps) "zero remains explicit" 0. (width ());
    apply store [SetProp (3,WidthValue,StringValue "auto")];sync ();
    check (float eps) "auto restored without remount" (73.*.scale) (width ())) [Row;Column]) [1.;2.]

let test_auto_field_height () =
  List.iter (fun scale ->
    List.iter (fun kind ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store [CreateNode (1, Root); CreateNode (2, Column); InsertChild (1,2,0);
        CreateNode (3,kind); InsertChild (2,3,0); SetProp (3,TextValue,StringValue "Search");
        SetProp (3,HeightValue,IntValue 40); SetProp (3,PaddingVertical,IntValue 7);
        SetProp (3,BorderWidth,IntValue 0)];
      let measure _ _ _ _ = Some (80. *. scale,19.5 *. scale) in
      let sync () = Lui_layout.sync ~scale ~measure ~width:(200. *. scale)
        ~height:(300. *. scale) layout store in
      let height () = (Option.get (Lui_layout.rect layout 3)).h in
      sync ();
      check (float eps) "explicit field height" (40. *. scale) (height ());
      apply store [SetProp (3,HeightValue,StringValue "auto")]; sync ();
      check (float eps) "auto height follows font plus padding"
        (Float.round (33.5 *. scale)) (height ());
      apply store [SetProp (3,MinHeight,IntValue 50);SetProp (3,MaxHeight,IntValue 60)]; sync ();
      check (float eps) "auto honors minimum" (50. *. scale) (height ());
      apply store [RemoveProp (3,MinHeight);SetProp (3,MaxHeight,IntValue 20)]; sync ();
      check (float eps) "auto honors maximum" (20. *. scale) (height ());
      apply store [RemoveProp (3,MaxHeight);SetProp (3,HeightValue,IntValue 0);SetProp (3,PaddingVertical,IntValue 0)]; sync ();
      check (float eps) "zero remains explicit" 0. (height ());
      apply store [SetProp (3,HeightValue,StringValue "auto");SetProp (3,PaddingVertical,IntValue 7)]; sync ();
      check (float eps) "auto restored without remount" (Float.round (33.5 *. scale)) (height ()))
      [Input;TextField;SearchField]) [1.;2.]

let test_view_that_fits () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [ CreateNode (1, Column); CreateNode (2, ViewThatFits);
      SetProp (2, OrientationValue, StringValue "horizontal");
      CreateNode (3, Row); CreateNode (4, Box); CreateNode (5, Row);
      CreateNode (6, Box); CreateNode (7, Box);
      SetProp (4, WidthValue, IntValue 100);
      SetProp (4, HeightValue, IntValue 20);
      SetProp (6, WidthValue, IntValue 0);
      SetProp (6, GrowValue, FloatValue 1.);
      SetProp (7, WidthValue, IntValue 40);
      SetProp (7, HeightValue, IntValue 30);
      InsertChild (5, 6, 0); InsertChild (5, 7, 1);
      InsertChild (3, 4, 0); InsertChild (2, 3, 0); InsertChild (2, 5, 1);
      InsertChild (1, 2, 0) ];
  List.iter (fun (width, shown, hidden, height) ->
    Lui_layout.sync ~width ~height:100. layout store;
    check bool "only the selected candidate has geometry" true
      (Option.is_some (Lui_layout.rect layout shown)
       && Lui_layout.rect layout hidden = None);
    check (float eps) "only the selected candidate determines height" height
      (Option.get (Lui_layout.rect layout 2)).h;
    if shown = 5 then
      check (float eps) "the selected row distributes the full cell width" 40.
        (Option.get (Lui_layout.rect layout 6)).w)
    [120., 4, 5, 20.; 80., 5, 4, 30.; 120., 4, 5, 20.]

let test_advanced_grid_wire_rows_spans_and_removal () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Grid);
      CreateNode (3, Box); CreateNode (4, Box); CreateNode (5, Box);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      InsertChild (2, 5, 2);
      SetProp (2, GridColumns, IntValue 2);
      SetProp (2, Gap, IntValue 10);
      SetProp (2, GridTemplateColumns, StringValue "1fr 1fr");
      SetProp (2, GridTemplateRows, StringValue "20px auto");
      SetProp (3, GridRowSpan, IntValue 2);
      SetProp (4, HeightValue, IntValue 10);
      SetProp (5, HeightValue, IntValue 10) ];
  Lui_layout.sync ~width:210. ~height:100. layout store;
  check_some_rect "row span covers implicit row" 0. 0. 100. 40. (Lui_layout.rect layout 3);
  check_some_rect "sparse first row cell" 110. 0. 100. 10. (Lui_layout.rect layout 4);
  check_some_rect "occupied cell skipped" 110. 30. 100. 10. (Lui_layout.rect layout 5);
  apply store [ RemoveProp (2, GridTemplateColumns); RemoveProp (2, GridTemplateRows) ];
  Lui_layout.sync ~width:210. ~height:100. layout store;
  check_some_rect "count grid still spans" 110. 20. 100. 10. (Lui_layout.rect layout 5);
  apply store [RemoveProp (3, GridRowSpan)];
  Lui_layout.sync ~width:210. ~height:100. layout store;
  check_some_rect "removal restores legacy columns" 0. 20. 100. 10. (Lui_layout.rect layout 5)

let test_ancestor_overrides () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  let backend = { backend_profile = generic_profile ();
    apply_batch = (fun batch -> Lui_store.apply_batch store batch; true) } in
  let view _ _ _ =
    let open Lui_elements in
    custom (fun context _ ->
      let root = Lui_ui.create context Root in
      let pane = container ~name:"pane" (column ~width:200 ~height:100 [
        responsive Responsive.[at ~min_width:200 [Direction `row; Gap 12]]
          (column ~gap:4 [
            responsive Responsive.[at ~min_width:200 [Order 1]] (box ~width:20 ~height:10 []);
            box ~width:30 ~height:10 []])]) in
      ignore (mount context ~parent:root pane);
      root)
  in
  let app = Lui_app.create backend () (fun () () -> ()) view in
  ignore (Lui_app.flush app);
  let children = Lui_runtime.children (Lui_app.runtime app) in
  let pane = List.hd (children (Lui_app.root_node app)) in
  let tools = List.hd (children pane) in
  let first = List.hd (children tools) and second = List.nth (children tools) 1 in
  let sync width =
    Lui_runtime.set_prop (Lui_app.runtime app) pane WidthValue (IntValue width);
    ignore (Lui_app.flush app);
    let layout_pass () = Lui_layout.sync ~width:300. ~height:180. layout store in
    layout_pass ();
    let frame = Option.get (Lui_layout.rect layout pane) in
    ignore (Lui_app.dispatch_event app (FrameChanged (pane, frame.x, frame.y, frame.w, frame.h)));
    ignore (Lui_app.flush app);
    layout_pass ()
  in
  sync 200;
  check_some_rect "second moves first" 0. 0. 30. 10. (Lui_layout.rect layout second);
  check_some_rect "gap is overridden" 42. 0. 20. 10. (Lui_layout.rect layout first);
  sync 199;
  check_some_rect "source order restored" 0. 0. 20. 10. (Lui_layout.rect layout first);
  check_some_rect "original gap restored" 0. 14. 30. 10. (Lui_layout.rect layout second);
  ignore (Lui_app.dispose app)

let test_container_query_wire_resize_and_removal () =
  List.iter
    (fun scale ->
      let store = Lui_store.create () and layout = Lui_layout.create () in
      apply store
        [ CreateNode (1, Root); CreateNode (2, Row);
          CreateNode (3, Box); CreateNode (4, Box);
          InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
          SetProp (2, ContainerQuery, StringValue "60:0:column");
          SetProp (3, WidthValue, IntValue 10); SetProp (3, HeightValue, IntValue 10);
          SetProp (4, WidthValue, IntValue 10); SetProp (4, HeightValue, IntValue 10) ];
      let sync width =
        Lui_layout.sync ~scale ~width:(width *. scale) ~height:(100. *. scale) layout store
      in
      sync 50.;
      check_some_rect "below query stays row" (10. *. scale) 0. (10. *. scale) (10. *. scale)
        (Lui_layout.rect layout 4);
      sync 70.;
      check_some_rect "matching query switches to column" 0. (10. *. scale) (10. *. scale) (10. *. scale)
        (Lui_layout.rect layout 4);
      apply store [ RemoveProp (2, ContainerQuery) ];
      sync 70.;
      check_some_rect "removed query restores authored row" (10. *. scale) 0. (10. *. scale) (10. *. scale)
        (Lui_layout.rect layout 4))
    [1.; 2.]

let test_flex_basis_wire_and_iterative_minima () =
  let store = Lui_store.create () and layout = Lui_layout.create () in
  apply store
    [ CreateNode (1, Root); CreateNode (2, Row);
      CreateNode (3, Box); CreateNode (4, Box);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      SetProp (3, FlexBasis, IntValue 80); SetProp (3, MinWidth, IntValue 50);
      SetProp (3, HeightValue, IntValue 10);
      SetProp (4, FlexBasis, IntValue 80); SetProp (4, MinWidth, IntValue 30);
      SetProp (4, HeightValue, IntValue 10) ];
  Lui_layout.sync ~width:70. ~height:100. layout store;
  check_some_rect "basis shrinks to first minimum" 0. 0. 50. 10. (Lui_layout.rect layout 3);
  check_some_rect "redistribution reaches second minimum" 50. 0. 30. 10. (Lui_layout.rect layout 4)

let () =
  run "lui_layout"
    [ ("layout",
       [ test_case "custom text flow retry" `Quick test_custom_text_retry;
         test_case "custom cards and updates" `Quick test_custom_cards;
         test_case "custom table tags and fallback" `Quick test_custom_table_and_tags;
         test_case "surface vertical defaults" `Quick test_surface_defaults;
         test_case "table shared columns" `Quick test_table_shared_columns;
         test_case "table structure and memo" `Quick test_table_structure_and_memo;
         test_case "nested table and empty cells" `Quick test_table_nested_and_empty_cells;
         test_case "table cell content alignment" `Quick test_table_cell_content_alignment;
         test_case "dialog viewport width" `Quick test_dialog_viewport_width;
         test_case "toast content height" `Quick test_toast_content_height;
         test_case "short toast stack" `Quick test_short_toast_stack;
         test_case "auto container width" `Quick test_auto_container_width;
         test_case "view that fits" `Quick test_view_that_fits;
         test_case "auto field height" `Quick test_auto_field_height;
         test_case "choice intrinsic size" `Quick test_choice_intrinsic_size;
         test_case "column padding/gap" `Quick test_column_padding_gap;
         test_case "button custom content" `Quick test_button_custom_content;
         test_case "list item content flow" `Quick test_list_item_content_flow;
         test_case "padding edges" `Quick test_padding_edges;
         test_case "absolute cross alignment" `Quick test_absolute_cross_alignment;
         test_case "border box layout" `Quick test_border_box_layout;
         test_case "split divider fraction" `Quick test_split_gap_fraction;
         test_case "split first-pane pixels" `Quick test_split_first_width;
         test_case "grid wraps" `Quick test_grid_wraps;
         test_case "grid gap fits" `Quick test_grid_gap_fits_columns;
         test_case "nested grid final container width" `Quick test_nested_grid_uses_final_container_width;
         test_case "grid column spans" `Quick test_grid_column_spans;
         test_case "responsive grid wire" `Quick test_advanced_grid_wire_rows_spans_and_removal;
         test_case "responsive ancestor properties" `Quick test_ancestor_overrides;
         test_case "container query wire" `Quick test_container_query_wire_resize_and_removal;
         test_case "flex basis iterative minima" `Quick test_flex_basis_wire_and_iterative_minima;
         test_case "absolute inset" `Quick test_absolute_inset;
         test_case "text measured" `Quick test_text_measured;
         test_case "image alt fallback measure" `Quick test_image_alt_fallback_measure;
         test_case "inline white-space inheritance" `Quick test_inline_white_space;
         test_case "nowrap label in row" `Quick test_nowrap_label_in_row;
         test_case "picker intrinsic width" `Quick test_picker_intrinsic_width;
         test_case "button icon gap" `Quick test_button_icon_gap;
         test_case "choice label gap" `Quick test_choice_label_gap;
         test_case "percent size" `Quick test_percent_size;
         test_case "column in row" `Quick test_nested_column_in_row;
         test_case "run placements" `Quick test_run_placements;
         test_case "display none" `Quick test_display_none_absent;
         test_case "rebuild" `Quick test_rebuild_after_mutation;
         test_case "resize retains measurements" `Quick test_resize_retains_measurements;
         test_case "sync memoized" `Quick test_sync_memoized;
         test_case "position-only drag" `Quick test_overlay_move_preserves_sibling_measurements;
         test_case "paint prop skips layout" `Quick test_paint_prop_skips_layout;
         test_case "discarded mirror retains rects" `Quick test_discard_mirror_preserves_rects;
         test_case "frame grows" `Quick test_frame_grows_to_content;
         test_case "scroll audit" `Quick test_scroll_audit;
         test_case "rounded text audit" `Quick test_rounded_text_audit;
         test_case "popup centered" `Quick test_popup_default_centered;
         test_case "root popup" `Quick test_root_popup_centered_in_frame;
         test_case "popup collision flip" `Quick test_popup_collision_flip;
         test_case "popup in centered dialog" `Quick test_popup_inside_centered_dialog;
         test_case "vlist in centered dialog" `Quick test_vlist_inside_centered_dialog;
         test_case "menu panel" `Quick test_menu_panel;
         test_case "select menu alignment" `Quick test_select_menu_alignment;
         test_case "menu height cap" `Quick test_menu_height_cap;
         test_case "popover available height" `Quick test_popover_available_height;
         test_case "popover capped content" `Quick test_popover_capped_content;
         test_case "fixed popup in overlay" `Quick (test_positioned_overlay_child Popover "fixed");
         test_case "absolute popup in overlay" `Quick (test_positioned_overlay_child Popover "absolute");
         test_case "fixed box in overlay" `Quick (test_positioned_overlay_child Box "fixed");
         test_case "absolute box in overlay" `Quick (test_positioned_overlay_child Box "absolute");
         test_case "fixed child in collapsed parent" `Quick test_fixed_child_escapes_zero_height_parent;
         test_case "fixed popup ordering" `Quick test_fixed_popup_ordering;
         test_case "frozen popover anchor" `Quick test_frozen_popover_anchor;
         test_case "retained popover target" `Quick test_retained_popover_target;
         test_case "retained popover target in vlist" `Quick
           test_retained_popover_target_inside_vlist;
         test_case "anchor alignment offset" `Quick test_anchor_alignment_offset;
         test_case "anchored popover side height" `Quick test_anchored_popover_side_height;
         test_case "nested popover side width" `Quick test_nested_popover_side_width;
         test_case "popup collision padding" `Quick test_popup_collision_padding;
         test_case "menu role layout" `Quick test_menu_role_layout;
         test_case "ac row" `Quick test_ac_row;
         test_case "vlist window" `Quick test_vlist_window_mounts_slice;
         test_case "vlist window moves" `Quick test_vlist_window_moves;
         test_case "discarded mirror retains virtual geometry" `Quick
           test_discard_mirror_preserves_virtual_geometry;
         test_case "vlist measured" `Quick test_vlist_measured_extents;
         test_case "vlist gap" `Quick test_vlist_gap;
         test_case "vlist unwindowed" `Quick test_vlist_unwindowed;
         test_case "vlist mounted children" `Quick
           test_vlist_mounted_children;
         test_case "vlist typed props" `Quick test_vlist_typed_props;
         test_case "vlist anchor drift" `Quick test_vlist_anchor_drift;
         test_case "vlist incremental child" `Quick
           test_vlist_incremental_child;
         test_case "snapped edges" `Quick test_snapped_edges;
         test_case "incremental equivalence" `Quick
           test_incremental_equivalence;
         test_case "incremental random" `Quick test_incremental_random;
         test_case "incremental root shift" `Quick
           test_incremental_root_shift;
         test_case "created subtree mirrored once" `Quick test_created_subtree_mirrored_once;
         test_case "created identity reuse" `Quick test_created_identity_reuse;
         test_case "updates before subtree disposal" `Quick test_updates_before_subtree_disposal;
         test_case "transient links before disposal" `Quick test_transient_links_before_disposal;
         test_case "nested disposal purges geometry" `Quick test_nested_disposal_purges_geometry;
         test_case "dispose hidden text flow" `Quick test_dispose_hidden_text_flow;
         test_case "disappearing text flow falls back" `Quick
           test_disappearing_text_flow_falls_back;
         test_case "width-dependent text flow" `Quick test_width_dependent_text_flow;
         test_case "flow retry preserves anchor" `Quick test_flow_retry_preserves_anchor;
         test_case "flow retry preserves row heights" `Quick test_flow_retry_preserves_row_heights;
         test_case "disappearing row flow" `Quick test_disappearing_row_flow;
         test_case "move child into revealed parent" `Quick test_move_child_into_revealed_parent;
         test_case "retained child through disposed parent" `Quick test_retained_child_through_disposed_parent;
         test_case "fractional ancestor offsets" `Quick test_fractional_ancestor_offsets;
         test_case "child restyle allocation" `Quick test_child_restyle_allocation;
         test_case "child restyle produced order" `Quick test_child_restyle_produced_order;
         test_case "deep rect refresh budget" `Quick test_deep_rect_refresh_budget;
         test_case "incremental large tree" `Quick
           test_incremental_large_tree ]) ]
