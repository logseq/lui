(* Unit tests for the flexbox layout engine. Expected rectangles are
   hand-computed; positions are relative to the parent's content box
   (or to the tree root for [absolute_layout]). *)

open Lui_flex

let eps = 1e-3

let rect_testable =
  let eq (a : rect) (b : rect) =
    Float.abs (a.x -. b.x) < eps
    && Float.abs (a.y -. b.y) < eps
    && Float.abs (a.w -. b.w) < eps
    && Float.abs (a.h -. b.h) < eps
  in
  let pp fmt (r : rect) =
    Format.fprintf fmt "(%g, %g, %g x %g)" r.x r.y r.w r.h
  in
  Alcotest.testable pp eq

let r x y w h = { x; y; w; h }

let check_rect msg expected node =
  Alcotest.check rect_testable msg expected (layout node)

let check_abs msg expected node =
  Alcotest.check rect_testable msg expected (absolute_layout node)

let leaf ?(style = default_style) () = create ~style []
let box ?(style = default_style) kids = create ~style kids

let run ?(w = 100.) ?(h = 100.) ?direction root =
  compute_layout root ~width:w ~height:h ?direction ()

(* -- axis distribution -------------------------------------------------- *)

let test_row () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c2 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row }
      [c0; c1; c2]
  in
  run root;
  check_rect "c0" (r 0. 0. 10. 10.) c0;
  check_rect "c1" (r 10. 0. 10. 10.) c1;
  check_rect "c2" (r 20. 0. 10. 10.) c2

let test_column () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 20. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 20. } () in
  let root = box [c0; c1] in
  run root;
  check_rect "c0" (r 0. 0. 10. 20.) c0;
  check_rect "c1" (r 0. 20. 10. 20.) c1

let test_justify_center () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row;
                 justify_content = Justify_center } [c0]
  in
  run root;
  check_rect "c0" (r 45. 0. 10. 10.) c0

let test_justify_space_between () =
  let mk () = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c0, c1, c2 = mk (), mk (), mk () in
  let root =
    box ~style:{ default_style with flex_direction = Row;
                 justify_content = Justify_space_between } [c0; c1; c2]
  in
  run root;
  (* 70 free / 2 gaps = 35 between items *)
  check_rect "c0" (r 0. 0. 10. 10.) c0;
  check_rect "c1" (r 45. 0. 10. 10.) c1;
  check_rect "c2" (r 90. 0. 10. 10.) c2

let test_justify_space_evenly () =
  let mk () = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c0, c1, c2 = mk (), mk (), mk () in
  let root =
    box ~style:{ default_style with flex_direction = Row;
                 justify_content = Justify_space_evenly } [c0; c1; c2]
  in
  run root;
  (* 70 free / 4 = 17.5 between and around items *)
  check_rect "c0" (r 17.5 0. 10. 10.) c0;
  check_rect "c1" (r 45. 0. 10. 10.) c1;
  check_rect "c2" (r 72.5 0. 10. 10.) c2

let test_unbounded_basis () =
  let child = leaf ~style:{ default_style with height = Pt 10.; flex_basis = Pt 64. } () in
  let root = box ~style:{ default_style with flex_direction = Column } [child] in
  run ~h:nan root;
  check_rect "point basis without a height limit" (r 0. 0. 100. 64.) child

let test_flex_grow () =
  let c0 = leaf ~style:{ default_style with flex_grow = 1. } () in
  let c1 = leaf ~style:{ default_style with flex_grow = 1. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row; height = Pt 50. }
      [c0; c1]
  in
  run root ~h:50.;
  check_rect "c0" (r 0. 0. 50. 50.) c0;
  check_rect "c1" (r 50. 0. 50. 50.) c1

let test_flex_shrink () =
  let c0 = leaf ~style:{ default_style with width = Pt 80.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 80.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0; c1]
  in
  run root;
  (* 160 wanted, 100 available: each shrinks 30 *)
  check_rect "c0" (r 0. 0. 50. 10.) c0;
  check_rect "c1" (r 50. 0. 50. 10.) c1

let test_min_max () =
  let c0 =
    leaf ~style:{ default_style with width = Pt 80.; height = Pt 10.;
                  max_width = Pt 50. } ()
  in
  let c1 =
    leaf ~style:{ default_style with width = Pt 10.; height = Pt 10.;
                  min_width = Pt 30. } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0; c1]
  in
  run root;
  check_rect "clamped to max" (r 0. 0. 50. 10.) c0;
  check_rect "clamped to min" (r 50. 0. 30. 10.) c1

(* -- wrap --------------------------------------------------------------- *)

let test_wrap () =
  let mk () = leaf ~style:{ default_style with width = Pt 60.; height = Pt 10. } () in
  let c0, c1, c2 = mk (), mk (), mk () in
  let root =
    box ~style:{ default_style with flex_direction = Row; flex_wrap = Wrap }
      [c0; c1; c2]
  in
  run root;
  check_rect "line0" (r 0. 0. 60. 10.) c0;
  check_rect "line1" (r 0. 10. 60. 10.) c1;
  check_rect "line2" (r 0. 20. 60. 10.) c2

let test_wrap_gap () =
  let mk () = leaf ~style:{ default_style with width = Pt 60.; height = Pt 10. } () in
  let c0, c1 = mk (), mk () in
  let root =
    box ~style:{ default_style with flex_direction = Row; flex_wrap = Wrap;
                 row_gap = Pt 5. } [c0; c1]
  in
  run root;
  (* Wrapped lines are separated by row_gap *)
  check_rect "line0" (r 0. 0. 60. 10.) c0;
  check_rect "line1" (r 0. 15. 60. 10.) c1

let test_wrap_intrinsic_height () =
  let item () =
    box ~style:{ default_style with width = Pt 60. }
      [leaf ~style:{ default_style with flex_grow = 1.; height = Pt 10. } ()]
  in
  let first, second = item (), item () in
  let strip =
    box ~style:{ default_style with flex_direction = Row; flex_wrap = Wrap;
                 align_items = Align_center; width = Pt 100.; row_gap = Pt 5. }
      [first; second]
  in
  let root =
    box ~style:{ default_style with flex_direction = Row; align_items = Align_center }
      [strip]
  in
  run root ~h:40.;
  Alcotest.(check (float eps)) "strip remains content-sized" 25. (layout strip).h;
  check_rect "first intrinsic line" (r 0. 0. 60. 10.) first;
  check_rect "second intrinsic line" (r 0. 15. 60. 10.) second

let test_grow_to_minimum () =
  let label = leaf ~style:{ default_style with width = Pt 20.; height = Pt 10. } () in
  let measure _ ~width ~width_mode:_ ~height:_ ~height_mode:_ =
    { width; height = (if width < 30. then 20. else 10.) }
  in
  let spacer =
    create ~style:{ default_style with flex_grow = 1.; flex_basis = Pt 0. }
      ~measure []
  in
  let trailing =
    leaf ~style:{ default_style with width = Pt 10.; height = Pt 10.;
                  margin = { edges_auto with left = Auto } } ()
  in
  let row =
    box ~style:{ default_style with flex_direction = Row; min_width = Pt 80.;
                 max_width = Pt 100.; padding = edges_xy ~h:(Pt 10.) ~v:Unset }
      [label; spacer; trailing]
  in
  let root = box ~style:{ default_style with align_items = Align_center } [row] in
  run root ~w:120.;
  check_rect "row takes minimum width" (r 20. 0. 80. 10.) row;
  check_rect "spacer fills remaining content width" (r 30. 0. 30. 10.) spacer;
  check_rect "auto margin receives no residual space" (r 60. 0. 10. 10.) trailing

let test_bounded_flex_constraints () =
  let child ?(grow = 0.) ?(min_width = Unset) ?(max_width = Unset) basis =
    leaf ~style:{ default_style with flex_basis = Pt basis; flex_grow = grow;
                  min_width; max_width; height = Pt 10. } ()
  in
  let verify ?(min_width = Unset) ?(justify_content = Justify_flex_start)
      ?(x = 0.) ?(between = 0.)
      ~row_width children =
    let row =
      box ~style:{ default_style with flex_direction = Row; min_width;
                   max_width = Pt 120.; justify_content }
        (List.map fst children)
    in
    let root = box ~style:{ default_style with align_items = Align_center } [row] in
    run root ~w:140.;
    check_rect "bounded row" (r ((140. -. row_width) /. 2.) 0. row_width 10.) row;
    let x = ref x in
    List.iter (fun (item, width) ->
      check_rect "child bound and position" (r !x 0. width 10.) item;
      x := !x +. width +. between) children
  in
  verify ~min_width:(Pt 80.) ~row_width:80.
    [child ~grow:1. ~min_width:(Pt 30.) 0., 30.;
     child ~grow:1. ~max_width:(Pt 10.) 0., 10.; child 30., 30.];
  verify ~min_width:(Pt 80.) ~row_width:100.
    [child ~grow:1. ~min_width:(Pt 40.) 0., 40.; child 60., 60.];
  verify ~justify_content:Justify_flex_end ~row_width:75.
    [child ~max_width:(Pt 25.) 80., 25.; child 50., 50.];
  verify ~min_width:(Pt 80.) ~justify_content:Justify_space_around
    ~x:10. ~between:20. ~row_width:80.
    [child ~grow:1. ~max_width:(Pt 20.) 0., 20.; child 20., 20.];
  verify ~min_width:(Pt 80.) ~justify_content:Justify_space_around ~row_width:120.
    [child ~grow:1. ~min_width:(Pt 90.) 0., 90.;
     child ~min_width:(Pt 40.) 40., 40.];
  let grower = child ~grow:1. ~max_width:(Pt 50.) 0. in
  let sibling = child 20. in
  let row =
    box ~style:{ default_style with flex_direction = Row; min_width = Pt 80.;
                 max_width = Pt 120. } [grower; sibling]
  in
  let root = box ~style:{ default_style with align_items = Align_center } [row] in
  run root ~w:140.;
  check_rect "before relayout grower reaches its maximum" (r 0. 0. 50. 10.) grower;
  set_style sibling { default_style with flex_basis = Pt 40.; height = Pt 10. };
  run root ~w:140.;
  check_rect "retained grower uses the current remainder" (r 0. 0. 40. 10.) grower

(* -- gap ---------------------------------------------------------------- *)

let test_column_gap () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row; column_gap = Pt 5. }
      [c0; c1]
  in
  run root;
  check_rect "c0" (r 0. 0. 10. 10.) c0;
  check_rect "c1" (r 15. 0. 10. 10.) c1

let test_row_gap () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with row_gap = Pt 7. } [c0; c1]
  in
  run root;
  check_rect "c0" (r 0. 0. 10. 10.) c0;
  check_rect "c1" (r 0. 17. 10. 10.) c1

(* -- absolute positioning ------------------------------------------------ *)

let test_absolute_offsets () =
  let c0 =
    leaf ~style:{ default_style with
                  position_type = Absolute;
                  width = Pt 10.; height = Pt 10.;
                  position = { edges_auto with left = Pt 20.; top = Pt 30. } } ()
  in
  let root = box [c0] in
  run root;
  check_rect "abs" (r 20. 30. 10. 10.) c0

let test_absolute_trailing () =
  let c0 =
    leaf ~style:{ default_style with
                  position_type = Absolute;
                  width = Pt 10.; height = Pt 10.;
                  position = { edges_auto with right = Pt 5.; bottom = Pt 5. } } ()
  in
  let root = box [c0] in
  run root;
  (* right/bottom only: pinned to the trailing corner *)
  check_rect "abs" (r 85. 85. 10. 10.) c0

let test_absolute_ignored_in_flow () =
  let rel = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let abs =
    leaf ~style:{ default_style with position_type = Absolute;
                  width = Pt 10.; height = Pt 10. } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [rel; abs]
  in
  run root;
  (* The absolute child takes no flex space: the relative child sits
     at index 0. *)
  check_rect "rel" (r 0. 0. 10. 10.) rel;
  check_rect "abs" (r 0. 0. 10. 10.) abs

(* -- nesting ------------------------------------------------------------- *)

let test_nested_padding () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let mid =
    box ~style:{ default_style with flex_direction = Row;
                 width = Pt 100.; height = Pt 50.;
                 padding = edges_ltrb ~left:(Pt 10.) ~top:(Pt 5.)
                   ~right:Unset ~bottom:Unset }
      [c0; c1]
  in
  let root = box [mid] in
  run root;
  check_rect "mid" (r 0. 0. 100. 50.) mid;
  (* Children start inside the padding box *)
  check_abs "c0" (r 10. 5. 10. 10.) c0;
  check_abs "c1" (r 20. 5. 10. 10.) c1

let test_deep_nesting () =
  let leaf0 = leaf ~style:{ default_style with width = Pt 5.; height = Pt 5. } () in
  let inner =
    box ~style:{ default_style with flex_direction = Row;
                 padding = edges_all (Pt 2.) } [leaf0]
  in
  let mid =
    box ~style:{ default_style with
                 margin = edges_ltrb ~left:(Pt 10.) ~top:(Pt 10.)
                   ~right:Unset ~bottom:Unset } [inner]
  in
  let root = box [mid] in
  run root ~w:100. ~h:100.;
  (* mid margin 10 + inner padding 2 = 12 *)
  check_abs "leaf0" (r 12. 12. 5. 5.) leaf0

(* -- percentages and auto sizes ------------------------------------------ *)

let test_percent_dims () =
  let c0 =
    leaf ~style:{ default_style with width = Percent 50.; height = Percent 20. } ()
  in
  let root = box [c0] in
  run root;
  check_rect "c0" (r 0. 0. 50. 20.) c0

let test_percent_against_inner () =
  let c0 = leaf ~style:{ default_style with width = Percent 50.; height = Pt 10. } () in
  let mid =
    box ~style:{ default_style with width = Pt 80.; flex_direction = Row;
                 padding = edges_ltrb ~left:(Pt 10.) ~top:Unset
                   ~right:Unset ~bottom:Unset }
      [c0]
  in
  let root = box [mid] in
  run root;
  (* mid inner width = 80 - 10 = 70; 50% = 35 *)
  check_rect "c0" (r 10. 0. 35. 10.) c0

let test_percent_margin () =
  let c0 =
    leaf ~style:{ default_style with width = Pt 10.; height = Pt 10.;
                  margin = { edges_auto with left = Percent 10. } } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0]
  in
  run root;
  check_rect "c0" (r 10. 0. 10. 10.) c0

let test_auto_container () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 20. } () in
  let root = box [c0] in
  run root ~w:undefined ~h:undefined;
  (* Root with no size spec shrinks to its contents *)
  check_rect "root" (r 0. 0. 10. 20.) root;
  check_rect "c0" (r 0. 0. 10. 20.) c0

let test_percent_flex_basis () =
  let c0 =
    leaf ~style:{ default_style with flex_basis = Percent 50.; height = Pt 10. } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0]
  in
  run root;
  check_rect "c0" (r 0. 0. 50. 10.) c0

(* -- auto margins --------------------------------------------------------- *)

let test_custom_margin_bounds () =
  let child = leaf ~style:{ default_style with width = Pt 40.; height = Pt 20.;
    min_width = Pt 40.; margin = { edges_auto with left = Auto } } () in
  let root = box [child] in
  set_custom_layout root (Some (fun ~width ~count:_ ~natural_width:_ ~height_at:_ ->
    if width < 150. then None
    else Some (20., [|r 8. 0. (Float.pred 40.) 20.|], (fun _ -> Alcotest.fail "valid offer"))));
  run root;
  run ~w:200. root;
  check_rect "clear resolved auto margin and tolerate rounding" (r 8. 0. 40. 20.) child

let test_auto_margin_main () =
  let c0 =
    leaf ~style:{ default_style with width = Pt 10.; height = Pt 10.;
                  margin = { edges_auto with left = Auto } } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0]
  in
  run root;
  (* 90 free space is absorbed by the auto left margin *)
  check_rect "c0" (r 90. 0. 10. 10.) c0

let test_auto_margin_split () =
  let c0 =
    leaf ~style:{ default_style with width = Pt 10.; height = Pt 10.;
                  margin = edges_all Auto } ()
  in
  let root =
    box ~style:{ default_style with flex_direction = Row } [c0]
  in
  run root;
  (* left+right auto share the 90 free: 45 each; top+bottom auto share
     the 90 cross free: 45 each *)
  check_rect "c0" (r 45. 45. 10. 10.) c0

(* -- alignment ------------------------------------------------------------ *)

let test_align_stretch () =
  let c0 = leaf ~style:{ default_style with width = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row; height = Pt 50. } [c0]
  in
  run root ~h:50.;
  check_rect "stretched" (r 0. 0. 10. 50.) c0

let test_align_center () =
  let m _node ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ =
    { width = 10.; height = 10. }
  in
  let c0 = create ~measure:m [] in
  let root =
    box ~style:{ default_style with flex_direction = Row; height = Pt 50.;
                 align_items = Align_center } [c0]
  in
  run root ~h:50.;
  check_rect "centered" (r 0. 20. 10. 10.) c0

let test_row_reverse () =
  let c0 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let c1 = leaf ~style:{ default_style with width = Pt 10.; height = Pt 10. } () in
  let root =
    box ~style:{ default_style with flex_direction = Row_reverse } [c0; c1]
  in
  run root;
  (* Row-reverse packs to the trailing edge, first child rightmost *)
  check_rect "c0" (r 90. 0. 10. 10.) c0;
  check_rect "c1" (r 80. 0. 10. 10.) c1

(* A non-stretch align must not inflate a child's measured basis: the
   grow distribution waits for an exact main-axis offer, so a nested
   row's intrinsic basis stays content-sized and free space reaches the
   top-level grow items. *)
let test_align_center_grow_basis () =
  let sp w =
    leaf ~style:{ default_style with flex_grow = 1.; width = Pt w;
                  height = Pt 1. } ()
  in
  let txt w h =
    leaf ~style:{ default_style with width = Pt w; height = Pt h } ()
  in
  let inner () =
    box ~style:{ default_style with flex_direction = Row }
      [sp 2.; txt 28. 14.]
  in
  let inner2 () =
    box ~style:{ default_style with flex_direction = Row }
      [sp 6.; txt 14. 14.]
  in
  let grow () = leaf ~style:{ default_style with flex_grow = 1. } () in
  let r1, r2, g1, g2 = inner (), inner2 (), grow (), grow () in
  let root =
    box ~style:{ default_style with flex_direction = Row;
                 align_items = Align_center;
                 column_gap = Pt 8.;
                 padding = edges_xy ~h:(Pt 12.) ~v:Unset }
      [r1; r2; g1; g2]
  in
  run root ~w:898. ~h:32.;
  (* inner width 874; gaps 24; free space 800 split between g1/g2 *)
  check_rect "r1" (r 12. 9. 30. 14.) r1;
  check_rect "r2" (r 50. 9. 20. 14.) r2;
  check_rect "g1" (r 78. 16. 400. 0.) g1;
  check_rect "g2" (r 486. 16. 400. 0.) g2

(* -- measure leaves -------------------------------------------------------- *)

let test_measure_leaf () =
  let seen_w = ref nan and seen_h = ref nan in
  let m _node ~width:w ~width_mode:_ ~height:h ~height_mode:_ =
    seen_w := w;
    seen_h := h;
    { width = 30.; height = 12. }
  in
  let c0 = create ~measure:m [] in
  let root =
    box ~style:{ default_style with align_items = Align_flex_start } [c0]
  in
  run root;
  check_rect "measure" (r 0. 0. 30. 12.) c0;
  (* The callback saw the container's inner size as its constraint *)
  Alcotest.(check bool) "saw inner width" true (!seen_w > 90.);
  Alcotest.(check bool) "saw inner height" true (!seen_h > 90.)

let test_measure_is_leaf () =
  let m _node ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ =
    { width = 1.; height = 1. }
  in
  let c0 = leaf () in
  Alcotest.check_raises "measure with children rejected"
    (Invalid_argument
       "Lui_flex.create: a measure callback is only allowed on leaf nodes")
    (fun () -> ignore (create ~measure:m [c0]))

let test_unbounded_cache () =
  let calls = ref 0 in
  let m _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ =
    incr calls; { width=30.; height=12. } in
  let child = create ~measure:m [] in
  let rec nest depth node =
    if depth=0 then node else nest (depth-1)
      (box ~style:{default_style with flex_direction=Row; align_items=Align_center} [node]) in
  let root = nest 10 child in
  run root ~w:undefined ~h:undefined;
  check_abs "deep intrinsic leaf" (r 0. 0. 30. 12.) child;
  Alcotest.(check bool) "unbounded nested rows reuse measurements" true (!calls < 64);
  let before = !calls in
  run root ~w:undefined ~h:undefined;
  Alcotest.(check int) "unchanged intrinsic layout reuses measurements" before !calls;
  set_measure child (Some (fun _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ ->
    incr calls; {width=40.;height=12.}));
  run root ~w:undefined ~h:undefined;
  check_abs "changed intrinsic leaf" (r 0. 0. 40. 12.) child

let test_mixed_nested_cache () =
  List.iter (fun depth ->
    let calls = ref 0 in
    let text () = create ~measure:(fun _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ ->
      incr calls;
      if !calls > depth * 64 then Alcotest.fail "nested measurement work exceeds its bound";
      {width=30.; height=12.}) [] in
    let rec nest remaining node =
      if remaining=0 then node else
        let direction = if remaining mod 2=0 then Row else Column in
        nest (remaining-1)
          (box ~style:{default_style with flex_direction=direction; align_items=Align_center}
            [text (); node]) in
    let first = text () in
    let root = nest depth first in
    run root ~w:(float depth *. 60.) ~h:(float depth *. 30.);
    Alcotest.(check bool) "mixed nested containers bound text measurements" true (!calls < depth * 64);
    Alcotest.(check (float eps)) "measured leaf width" 30. (layout first).w;
    set_measure first (Some (fun _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ ->
      {width=40.; height=18.}));
    run root ~w:(float depth *. 60.) ~h:(float depth *. 30.);
    Alcotest.(check (float eps)) "updated measured leaf width" 40. (layout first).w)
    [16; 32; 64]

let test_definite_nested_measurement_budget () =
  let terminals = ref [] in
  let branch () =
    let leaf = create ~measure:(fun _ ~width ~width_mode:_ ~height:_ ~height_mode:_ ->
      {width=min width 160.; height=24.}) [] in
    terminals := leaf :: !terminals;
    let rec nest depth child =
      if depth=0 then child else
        nest (depth-1) (box ~style:{default_style with
          flex_direction=(if depth mod 3=0 then Column else Row);
          flex_grow=1.; min_width=Pt 0.} [child]) in
    nest 24 leaf in
  let root = box (List.init 128 (fun _ -> branch ())) in
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  run root ~w:1600. ~h:undefined;
  let allocated = Gc.allocated_bytes () -. before in
  Alcotest.(check bool)
    (Printf.sprintf "definite nested measurements allocate %.0f bytes" allocated)
    true (allocated < 10000000.);
  List.iter (fun leaf -> Alcotest.(check (float eps))
    "content height survives measurement shortcuts" 24. (layout leaf).h) !terminals;
  run root ~w:800. ~h:undefined;
  Alcotest.(check (float eps)) "all branches retain their content height" (128. *. 24.) (layout root).h

let test_nested_height_measurement_budget () =
  let text () = create ~measure:(fun _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ ->
    {width=80.;height=24.}) [] in
  let branch () =
    let rec nest depth child = if depth=0 then child else
      nest (depth-1) (box ~style:{default_style with
        flex_direction=(if depth mod 2=0 then Row else Column);
        align_items=Align_center; flex_grow=1.} [child]) in
    nest 24 (text ()) in
  let root = box (List.init 128 (fun _ -> branch ())) in
  Gc.full_major ();
  let before = Gc.allocated_bytes () in
  run root ~w:1600. ~h:undefined;
  let allocated = Gc.allocated_bytes () -. before in
  Alcotest.(check bool) (Printf.sprintf "height-compatible nested layout allocates %.0f bytes" allocated)
    true (allocated < 10000000.);
  Alcotest.(check (float eps)) "content height" (128. *. 24.) (layout root).h

let test_nested_owner_measurements () =
  let percent = leaf ~style:{default_style with height=Percent 50.} () in
  let wrapper = box [percent] in
  let root = box [wrapper] in
  run root ~w:500. ~h:200.;
  Alcotest.(check (float eps)) "initial auto wrapper" 100. (layout wrapper).h;
  Alcotest.(check (float eps)) "initial percent child" 50. (layout percent).h;
  run root ~w:500. ~h:100.;
  Alcotest.(check (float eps)) "changed owner recomputes wrapper" 50. (layout wrapper).h;
  Alcotest.(check (float eps)) "changed owner recomputes child" 25. (layout percent).h;
  set_style percent {default_style with height=Pt 40.};
  run root ~w:500. ~h:200.;
  Alcotest.(check (float eps)) "fixed child invalidates ancestors" 40. (layout wrapper).h;
  set_style percent {default_style with height=Percent 80.};
  run root ~w:500. ~h:200.;
  Alcotest.(check (float eps)) "new percent dependency invalidates ancestors" 160. (layout wrapper).h;
  Alcotest.(check (float eps)) "new percent child" 128. (layout percent).h

let test_incremental_block_budget () =
  let block () =
    let leaf = create ~measure:(fun _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ ->
      {width=30.; height=18.}) [] in
    let rec nest depth child =
      if depth = 0 then child else
        let direction = if depth mod 2 = 0 then Row else Column in
        nest (depth - 1) (box ~style:{default_style with flex_direction=direction} [child]) in
    nest 12 leaf
  in
  let blocks = ref (List.init 100 (fun _ -> block ())) in
  let content = box ~style:{default_style with flex_direction=Column} !blocks in
  let root = box ~style:{default_style with flex_direction=Column} [content] in
  run root ~w:1200. ~h:900.;
  let timings = Array.init 20 (fun _ ->
    blocks := !blocks @ [block ()];
    set_children content !blocks;
    let started = Sys.time () in
    run root ~w:1200. ~h:900.;
    (Sys.time () -. started) *. 1000.) in
  Array.sort Float.compare timings;
  Alcotest.(check bool)
    (Printf.sprintf "incremental block layout p95 %.2fms fits editing budget" timings.(19))
    true (timings.(19) <= 20.)

let test_measure_fits_offer () =
  let calls = ref 0 in
  let child = create ~measure:(fun _ ~width ~width_mode:_ ~height:_ ~height_mode:_ ->
    incr calls;
    let width = if Float.is_nan width then 100. else min 100. width in
    {width; height=if width < 100. then 20. else 10.}) [] in
  let root = box ~style:{default_style with align_items=Align_flex_start} [child] in
  run root ~w:200. ~h:100.;
  let before = !calls in
  run root ~w:150. ~h:100.;
  Alcotest.(check int) "intrinsic text still fits a smaller offer" before !calls;
  check_rect "fitting text" (r 0. 0. 100. 10.) child;
  run root ~w:60. ~h:100.;
  check_rect "new wrap width reshapes text" (r 0. 0. 60. 20.) child;
  Alcotest.(check bool) "changed wrap width was measured" true (!calls > before)

let test_percent_measurement_owner_change () =
  List.iter (fun border ->
    let calls=ref 0 in
    let edges={default_style.padding with all=Percent 1.} in
    let style=if border then {default_style with width=Pt 100.;border=edges}
      else {default_style with width=Pt 100.;padding=edges} in
    let measure height _ ~width:_ ~width_mode:_ ~height:_ ~height_mode:_ =
      incr calls; {width=100.;height} in
    let child=create ~style ~measure:(measure 24.) [] in
    let root=box [child] in
    let verify width height =
      run root ~w:width ~h:undefined;
      Alcotest.(check (float eps)) "resolved edges affect measured height" height (layout child).h;
      let before= !calls in
      run root ~w:width ~h:undefined;
      Alcotest.(check int) "unchanged owner reuses measurements" before !calls in
    verify 1000. 44.;
    verify 1200. 48.;
    verify 1000. 44.;
    run root ~w:undefined ~h:undefined;
    let before= !calls and geometry=layout child in
    run root ~w:undefined ~h:undefined;
    check_rect "unchanged unbounded owner keeps its geometry" geometry child;
    Alcotest.(check int) "unbounded owner reuses measurements" before !calls;
    set_measure child (Some (measure 40.));
    verify 1000. 60.;
    verify 1200. 64.
  ) [false;true]

let test_percent_measurement_retention () =
  let calls=ref 0 in
  let measure _ ~width ~width_mode:_ ~height:_ ~height_mode:_ =
    incr calls;
    {width=(if Float.is_nan width then 100. else min 100. width);height=24.} in
  let kids=List.init 2048 (fun _ -> create ~style:{default_style with
    width=Percent 100.;padding={default_style.padding with all=Percent 1.}} ~measure []) in
  let root=box kids in
  let retained () =
    Gc.full_major ();
    Gc.full_major ();
    let bytes=(Gc.stat ()).live_words*(Sys.word_size/8) in
    ignore (Sys.opaque_identity root);
    bytes in
  run root ~w:1000. ~h:undefined;
  let before=retained () in
  for index=1 to 12 do run root ~w:(1000.+.float index*.20.) ~h:undefined done;
  run root ~w:1000. ~h:undefined;
  let growth=retained ()-before in
  Printf.printf "Percentage layout retained %d extra bytes after resize\n%!" growth;
  Alcotest.(check bool) "obsolete resolved offers remain bounded" true (growth<=262144);
  Alcotest.(check (float eps)) "resized tree retains its measured content"
    (2048.*.44.) (layout root).h;
  let measured= !calls in
  run root ~w:1000. ~h:undefined;
  Alcotest.(check int) "unchanged resized tree avoids new measurement" measured !calls

let test_percent_owner_axis_reuse () =
  let cases =
    [ "width",Row,{default_style with width=Percent 50.;max_height=Pt 80.}
    ; "padding",Row,{default_style with width=Pt 100.;max_height=Pt 80.;padding=edges_all (Percent 1.)}
    ; "border",Row,{default_style with width=Pt 100.;max_height=Pt 80.;border=edges_all (Percent 1.)}
    ; "margin",Row,{default_style with width=Pt 100.;max_height=Pt 80.;margin=edges_all (Percent 1.)}
    ; "height",Column,{default_style with height=Percent 50.;max_width=Pt 80.}
    ; "row basis",Row,{default_style with flex_basis=Percent 50.;max_height=Pt 80.}
    ; "column basis",Column,{default_style with flex_basis=Percent 50.;max_width=Pt 80.}
    ] in
  List.iter (fun (name,axis,input_style) ->
    let calls=ref 0 in
    let child=create ~style:{input_style with flex_shrink=0.}
      ~measure:(fun _ ~width ~width_mode:_ ~height:_ ~height_mode:_ ->
        incr calls; {width=(if Float.is_nan width then 100. else min 100. width);height=24.}) [] in
    let root=box ~style:{default_style with flex_direction=axis;align_items=Align_flex_start} [child] in
    let resize cross =
      let width,height=if axis=Row then 1000.,cross else cross,200. in
      run root ~w:width ~h:height in
    resize 200.;
    let geometry=layout child and measured= !calls in
    Alcotest.(check bool) (name ^ " has a measured intrinsic dimension") true (measured>0);
    List.iter (fun cross ->
      resize cross;
      check_rect (name ^ " keeps geometry under irrelevant owner changes") geometry child;
      Alcotest.(check int) (name ^ " reuses the same measurement offer") measured !calls)
      [240.;280.;undefined;undefined;200.]) cases

let test_percent_offer_constraints () =
  let calls=ref 0 in
  let child=create ~style:{default_style with width=Percent 50.;max_height=Pt 80.;flex_shrink=0.}
    ~measure:(fun _ ~width ~width_mode:_ ~height ~height_mode:_ ->
      incr calls;
      let natural=if width<550. then 24. else 36. in
      {width;height=(if Float.is_nan height then natural else min natural height)}) [] in
  let root=box ~style:{default_style with flex_direction=Row;align_items=Align_flex_start} [child] in
  run root ~w:1000. ~h:200.;
  check_rect "initial intrinsic height" (r 0. 0. 500. 24.) child;
  let measured= !calls in
  run root ~w:1200. ~h:200.;
  check_rect "relevant owner width changes wrapping" (r 0. 0. 600. 36.) child;
  Alcotest.(check bool) "relevant width reshapes text" true (!calls>measured);
  let widened= !calls in
  run root ~w:1200. ~h:10.;
  check_rect "a tighter actual offer constrains content" (r 0. 0. 600. 10.) child;
  Alcotest.(check bool) "actual height constraints still remeasure" true (!calls>widened)

let test_percent_position_axes () =
  let child position=create ~style:{default_style with position_type=Absolute;
    width=Pt 10.;height=Pt 10.;position} [] in
  let both=child {edges_auto with left=Percent 10.;top=Percent 10.}
  and far=child {edges_auto with right=Percent 10.;bottom=Percent 10.}
  and all=child (edges_all (Percent 10.))
  and vertical=child {edges_auto with vertical=Percent 10.} in
  let root=box [both;far;all;vertical] in
  List.iter (fun (width,height) ->
    run root ~w:width ~h:height;
    check_rect "physical position axes" (r (width*.0.1) (height*.0.1) 10. 10.) both;
    check_rect "far position axes" (r (width*.0.9-.10.) (height*.0.9-.10.) 10. 10.) far;
    check_rect "all-position shorthand uses owner width" (r (width*.0.1) (width*.0.1) 10. 10.) all;
    check_rect "vertical-position shorthand uses owner height" (r 0. (height*.0.1) 10. 10.) vertical)
    [1000.,200.;1000.,300.;1200.,300.]

let test_percent_gap_axes () =
  List.iter (fun axis ->
    let first=leaf ~style:{default_style with width=Pt 10.;height=Pt 10.} ()
    and second=leaf ~style:{default_style with width=Pt 10.;height=Pt 10.} () in
    let root=box ~style:{default_style with flex_direction=axis;
      row_gap=Percent 10.;column_gap=Percent 10.} [first;second] in
    List.iter (fun extent ->
      run root ~w:extent ~h:extent;
      let offset=10.+.extent*.0.1 in
      check_rect "percentage gap uses the container content box"
        (if axis=Row then r offset 0. 10. 10. else r 0. offset 10. 10.) second)
      [100.;200.]) [Row;Column]

let test_percent_owner_axis_allocation () =
  let calls=ref 0 in
  let children=List.init 2048 (fun _ ->
    create ~style:{default_style with width=Percent 50.;max_height=Pt 80.;flex_shrink=0.}
      ~measure:(fun _ ~width ~width_mode:_ ~height:_ ~height_mode:_ ->
        incr calls; {width;height=24.}) []) in
  let root=box ~style:{default_style with flex_direction=Row;align_items=Align_flex_start} children in
  run root ~w:1000. ~h:200.;
  let measured= !calls and before=Gc.allocated_bytes () in
  for index=1 to 12 do run root ~w:1000. ~h:(200.+.float index*.20.) done;
  let allocated=Gc.allocated_bytes ()-.before in
  Printf.printf "Irrelevant owner resizing allocated %.0f bytes; measured %d extra leaves\n%!"
    allocated (!calls-measured);
  Alcotest.(check int) "large unchanged offers reuse measured leaves" measured !calls

let test_fitting_after_hidden_edit () =
  let value = leaf ~style:{default_style with width = Pt 80.; height = Pt 10.} () in
  let preferred = box ~style:{default_style with align_items = Align_flex_start} [value] in
  let fallback = leaf ~style:{default_style with width = Pt 20.; height = Pt 10.} () in
  let fitting = box [preferred; fallback] in
  set_fit_axis fitting (Some Horizontal);
  let root = box [fitting] in
  run ~w:60. root;
  set_style value {default_style with width = Pt 70.; height = Pt 10.};
  run ~w:60. root;
  Alcotest.(check bool) "still too wide" true (fit_child_hidden preferred);
  set_style value {default_style with width = Pt 50.; height = Pt 10.};
  run ~w:60. root;
  Alcotest.(check bool) "now fits" false (fit_child_hidden preferred)

let test_vertical_fitting_after_taller_offer () =
  let preferred = leaf ~style:{default_style with height = Pt 80.} () in
  let fallback = leaf ~style:{default_style with height = Pt 20.} () in
  let fitting = box [preferred; fallback] in
  set_fit_axis fitting (Some Vertical);
  let root = box [fitting] in
  run ~h:60. root;
  Alcotest.(check bool) "too tall" true (fit_child_hidden preferred);
  run ~h:100. root;
  Alcotest.(check bool) "now fits" false (fit_child_hidden preferred)

let test_iterative_shrink_freeze () =
  let c0 =
    leaf ~style:{ default_style with width = Pt 80.; height = Pt 10.;
                  min_width = Pt 50. } ()
  in
  let c1 =
    leaf ~style:{ default_style with width = Pt 80.; height = Pt 10.;
                  min_width = Pt 30. } ()
  in
  let root = box ~style:{ default_style with flex_direction = Row } [c0; c1] in
  run root ~w:70.;
  check_rect "first frozen minimum" (r 0. 0. 50. 10.) c0;
  check_rect "second frozen after redistribution" (r 50. 0. 30. 10.) c1

let test_container_query_direction () =
  let child_style = { default_style with width = Pt 10.; height = Pt 10. } in
  let c0 = leaf ~style:child_style () and c1 = leaf ~style:child_style () in
  let root = box ~style:{ default_style with flex_direction = Row } [c0; c1] in
  set_container_query root
    (Some [{ query_min_width = 50.; query_min_height = 0.; query_target = Query_column }]);
  run root ~w:40.;
  check_rect "small host row first" (r 0. 0. 10. 10.) c0;
  check_rect "small host row second" (r 10. 0. 10. 10.) c1;
  run root ~w:60.;
  check_rect "large host column first" (r 0. 0. 10. 10.) c0;
  check_rect "large host column second" (r 0. 10. 10. 10.) c1

let test_adaptive_grid_threshold_and_host_resize () =
  let child_style = { default_style with height = Pt 10. } in
  let children = List.init 5 (fun _ -> leaf ~style:child_style ()) in
  let root = box ~style:{ default_style with column_gap = Pt 10. } children in
  set_grid_config root
    (Some { template_columns = Some (Grid_adaptive 100.);
            template_rows = None; legacy_columns = None });
  run root ~w:430. ~h:100.;
  check_rect "four columns width" (r 0. 0. 100. 10.) (List.nth children 0);
  check_rect "four columns fourth" (r 330. 0. 100. 10.) (List.nth children 3);
  check_rect "four columns wrap" (r 0. 10. 100. 10.) (List.nth children 4);
  run root ~w:429. ~h:100.;
  let track = 429. -. 20. in
  let track = track /. 3. in
  check_rect "three columns width" (r 0. 0. track 10.) (List.nth children 0);
  check_rect "three columns wrap" (r 0. 10. track 10.) (List.nth children 3)

let test_grid_rtl_order () =
  let child_style = { default_style with height = Pt 10. } in
  let c0 = leaf ~style:child_style () and c1 = leaf ~style:child_style () in
  let root = box [c0; c1] in
  set_grid_config root
    (Some { template_columns = Some (Grid_tracks [Grid_fr 1.; Grid_fr 1.]);
            template_rows = None; legacy_columns = None });
  run root ~w:200. ~h:100. ~direction:Rtl;
  check_rect "first cell visually trailing" (r 100. 0. 100. 10.) c0;
  check_rect "second cell visually leading" (r 0. 0. 100. 10.) c1

let () =
  Alcotest.run "lui_flex"
    [ "fitting",
      [ Alcotest.test_case "hidden edit" `Quick test_fitting_after_hidden_edit;
        Alcotest.test_case "taller offer" `Quick test_vertical_fitting_after_taller_offer ];
      "axis",
      [ Alcotest.test_case "row" `Quick test_row;
        Alcotest.test_case "column" `Quick test_column;
        Alcotest.test_case "justify_center" `Quick test_justify_center;
        Alcotest.test_case "space_between" `Quick test_justify_space_between;
        Alcotest.test_case "space_evenly" `Quick test_justify_space_evenly;
        Alcotest.test_case "flex_grow" `Quick test_flex_grow;
        Alcotest.test_case "grow_to_minimum" `Quick test_grow_to_minimum;
        Alcotest.test_case "bounded_flex_constraints" `Quick test_bounded_flex_constraints;
        Alcotest.test_case "flex_shrink" `Quick test_flex_shrink;
        Alcotest.test_case "min_max" `Quick test_min_max;
        Alcotest.test_case "iterative_shrink_freeze" `Quick test_iterative_shrink_freeze;
        Alcotest.test_case "container_query_direction" `Quick test_container_query_direction ];
      "responsive_grid",
      [ Alcotest.test_case "adaptive threshold and resize" `Quick test_adaptive_grid_threshold_and_host_resize;
        Alcotest.test_case "rtl order" `Quick test_grid_rtl_order ];
      "wrap",
      [ Alcotest.test_case "wrap" `Quick test_wrap;
        Alcotest.test_case "wrap_gap" `Quick test_wrap_gap;
        Alcotest.test_case "wrap_intrinsic_height" `Quick test_wrap_intrinsic_height ];
      "gap",
      [ Alcotest.test_case "column_gap" `Quick test_column_gap;
        Alcotest.test_case "row_gap" `Quick test_row_gap ];
      "absolute",
      [ Alcotest.test_case "offsets" `Quick test_absolute_offsets;
        Alcotest.test_case "trailing" `Quick test_absolute_trailing;
        Alcotest.test_case "ignored_in_flow" `Quick test_absolute_ignored_in_flow ];
      "nesting",
      [ Alcotest.test_case "padding" `Quick test_nested_padding;
        Alcotest.test_case "deep" `Quick test_deep_nesting ];
      "percent_and_auto",
      [ Alcotest.test_case "percent_dims" `Quick test_percent_dims;
        Alcotest.test_case "percent_inner" `Quick test_percent_against_inner;
        Alcotest.test_case "percent_margin" `Quick test_percent_margin;
        Alcotest.test_case "auto_container" `Quick test_auto_container;
        Alcotest.test_case "unbounded point basis" `Quick test_unbounded_basis;
        Alcotest.test_case "percent_basis" `Quick test_percent_flex_basis;
        Alcotest.test_case "custom margin bounds" `Quick test_custom_margin_bounds;
        Alcotest.test_case "auto_margin_main" `Quick test_auto_margin_main;
        Alcotest.test_case "auto_margin_split" `Quick test_auto_margin_split ];
      "align",
      [ Alcotest.test_case "stretch" `Quick test_align_stretch;
        Alcotest.test_case "center" `Quick test_align_center;
        Alcotest.test_case "row_reverse" `Quick test_row_reverse;
        Alcotest.test_case "center_grow_basis" `Quick test_align_center_grow_basis ];
      "measure",
      [ Alcotest.test_case "leaf" `Quick test_measure_leaf;
        Alcotest.test_case "is_leaf" `Quick test_measure_is_leaf;
        Alcotest.test_case "unbounded_cache" `Quick test_unbounded_cache;
        Alcotest.test_case "mixed_cache" `Quick test_mixed_nested_cache;
        Alcotest.test_case "definite nested measurement budget" `Quick test_definite_nested_measurement_budget;
        Alcotest.test_case "nested owner measurements" `Quick test_nested_owner_measurements;
        Alcotest.test_case "nested height measurement budget" `Quick test_nested_height_measurement_budget;
        Alcotest.test_case "incremental block budget" `Quick test_incremental_block_budget;
        Alcotest.test_case "fits_offer" `Quick test_measure_fits_offer;
        Alcotest.test_case "percent owner invalidation" `Quick test_percent_measurement_owner_change;
        Alcotest.test_case "percent cache retention" `Quick test_percent_measurement_retention;
        Alcotest.test_case "percent owner axes" `Quick test_percent_owner_axis_reuse;
        Alcotest.test_case "percent offer constraints" `Quick test_percent_offer_constraints;
        Alcotest.test_case "percent position axes" `Quick test_percent_position_axes;
        Alcotest.test_case "percent gap axes" `Quick test_percent_gap_axes;
        Alcotest.test_case "percent owner allocation" `Quick test_percent_owner_axis_allocation ];
    ]
