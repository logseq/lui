open Alcotest
open Lui_scene

let store () = Lui_store.create ()

let apply t ops = Lui_store.apply_batch t { Lui_protocol.generation = 1; ops }

let test_hex () =
  check bool "#rgb" true
    (Lui_paint.color_of_hex "#fff" = Some (color 255 255 255 255));
  check bool "#rrggbb" true
    (Lui_paint.color_of_hex "#121212" = Some (color 18 18 18 255));
  check bool "#rrggbbaa" true
    (Lui_paint.color_of_hex "#ff000080" = Some (color 255 0 0 128));
  check bool "theme name" true (Lui_paint.color_of_hex "bar" = None)

let test_edges () =
  check bool "one" true (Lui_paint.edges_of_floats [4.] = (4., 4., 4., 4.));
  check bool "two" true (Lui_paint.edges_of_floats [1.; 2.] = (1., 2., 1., 2.));
  check bool "three" true
    (Lui_paint.edges_of_floats [1.; 2.; 3.] = (1., 2., 3., 2.));
  check bool "four" true
    (Lui_paint.edges_of_floats [1.; 2.; 3.; 4.] = (1., 2., 3., 4.))

let default_layout = fun _ -> Lui_paint.placement_of_rect (rect 0. 0. 100. 40.)

let hooks ?(layout = default_layout) () =
  { Lui_paint.default_hooks with
    layout;
    shadow_of = Lui_paint.parse_shadows (fun _ -> None) }

let scene () =
  Lui_scene.create
    ~mask_atlas:(Atlas.create ~bpp:1 ~w:64 ~h:64)
    ~color_atlas:(Atlas.create ~bpp:4 ~w:64 ~h:64)

let paint_with h t ?(width = 200) ?(height = 200) ?(scale = 1.)
    ?spatial () =
  let s = scene () in
  Lui_paint.paint ?spatial h t s ~width ~height ~scale
    ~clear:(color 0 0 0 0);
  s

let test_paint_fill_vector () =
  let t = store () in
  let path =
    [ Lui_paint_ops.Move_to (0., 0.);
      Lui_paint_ops.Line_to (20., 0.);
      Lui_paint_ops.Line_to (20., 10.);
      Lui_paint_ops.Line_to (0., 10.);
      Lui_paint_ops.Close ]
  in
  apply t
    [ Lui_protocol.CreateNode (1, Paint);
      SetProp (1, PaintOps,
        PaintOpsValue [ Lui_paint_ops.Fill_path {
          Lui_paint_ops.fill_commands = path; fill_color = "#ff0000" } ]) ];
  let painted = paint_with (hooks ()) t () in
  let vectors =
    List.filter_map (function Lui_scene.Vector v -> Some v | _ -> None) painted.ops
  in
  match vectors with
  | [ v ] ->
    check bool "fill color" true (v.vcolor = color 255 0 0 255);
    check bool "fill bounds" true (v.vbounds = rect 0. 0. 20. 10.);
    check int "one full-coverage span per row" 10 (Array.length v.vspans);
    check bool "first span" true
      (v.vspans.(0).vsrect = rect 0. 0. 20. 1. && v.vspans.(0).vsalpha = 1.);
    check bool "vector is clipped to the paint viewport" true
      (List.exists (function Lui_scene.Push_clip _ -> true | _ -> false) painted.ops
       && List.exists (function Lui_scene.Pop_clip -> true | _ -> false) painted.ops)
  | _ -> fail "expected one vector op"

let test_paint_stroke_and_cubic () =
  let t = store () in
  let stroke =
    Lui_paint_ops.Stroke_path {
      Lui_paint_ops.stroke_commands =
        [ Lui_paint_ops.Move_to (5., 5.); Lui_paint_ops.Line_to (35., 5.) ];
      stroke_color = "accent";
      stroke_width = 10.;
      stroke_cap = `butt;
      stroke_join = `miter;
    }
  in
  let cubic =
    Lui_paint_ops.Fill_path {
      Lui_paint_ops.fill_commands =
        [ Lui_paint_ops.Move_to (40., 20.);
          Lui_paint_ops.Cubic_to (45., 5., 55., 5., 60., 20.);
          Lui_paint_ops.Close ];
      fill_color = "#0000ff";
    }
  in
  apply t
    [ Lui_protocol.CreateNode (1, Paint);
      SetProp (1, PaintOps, PaintOpsValue [ stroke; cubic ]) ];
  let accent = color 1 2 3 255 in
  let h =
    { (hooks ()) with
      Lui_paint.color_of = (function "accent" -> Some accent | _ -> None) }
  in
  let vectors =
    List.filter_map (function Lui_scene.Vector v -> Some v | _ -> None)
      (paint_with h t ()).ops
  in
  match vectors with
  | [ stroked; filled ] ->
    check bool "semantic stroke color resolves" true (stroked.vcolor = accent);
    check bool "butt stroke bounds" true (stroked.vbounds = rect 5. 0. 30. 10.);
    check int "stroke rows" 10 (Array.length stroked.vspans);
    check bool "cubic flattening emits coverage" true (Array.length filled.vspans > 0);
    check bool "cubic color" true (filled.vcolor = color 0 0 255 255)
  | _ -> fail "expected stroke and fill vector ops"


let test_paint_round_cap_bounds () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Paint);
      SetProp (1, PaintOps,
        PaintOpsValue
          [ Lui_paint_ops.Stroke_path {
              Lui_paint_ops.stroke_commands =
                [ Lui_paint_ops.Move_to (5., 5.); Lui_paint_ops.Line_to (35., 5.) ];
              stroke_color = "#ff0000"; stroke_width = 10.;
              stroke_cap = `round; stroke_join = `round } ]) ];
  let vectors =
    List.filter_map (function Lui_scene.Vector v -> Some v | _ -> None)
      (paint_with (hooks ()) t ()).ops
  in
  match vectors with
  | [ v ] ->
    check bool "round caps extend stroke bounds" true
      (v.vbounds = rect 0. 0. 40. 10.)
  | _ -> fail "expected round-cap stroke vector"

let test_table_hover_requires_interaction () =
  let t = store () in
  apply t [Lui_protocol.CreateNode (1, Table);
    CreateNode (2, TableRow); CreateNode (3, TableCell);
    InsertChild (1, 2, 0); InsertChild (2, 3, 0)];
  let render hovered =
    let h = {(hooks ()) with Lui_paint.state_of = (fun id ->
      {Lui_paint.state_neutral with hovered = hovered && id = 2})} in
    (paint_with h t ()).ops in
  check bool "read-only table rows retain their paint on hover" true
    (render false = render true);
  apply t [Lui_protocol.SetProp (3, PressEnabled, BoolValue true)];
  check bool "interactive table rows retain hover feedback" true
    (render false <> render true);
  apply t [Lui_protocol.RemoveProp (3, PressEnabled)];
  check bool "removing the action removes hover feedback" true
    (render false = render true)

let test_link_theme () =
  let t = store () in
  apply t [Lui_protocol.CreateNode (1,Link);
    SetProp (1,TextValue,StringValue "Changelog")];
  let primary = color 211 77 12 255 and neutral = color 40 42 45 255 in
  let ink = ref None in
  let h = {(hooks ()) with
    Lui_paint.color_of = (function "primary" -> Some primary
      | "accent" -> Some neutral | _ -> None);
    text_ops = (fun _ _ foreground _ -> ink := Some foreground; [])} in
  ignore (paint_with h t ());
  check bool "link uses the primary color like Web" true (!ink = Some primary);
  apply t [Lui_protocol.SetProp (1,ForegroundValue,StringValue "accent")];
  ignore (paint_with h t ());
  check bool "an explicit neutral link color is retained" true (!ink = Some neutral)

let test_form_control_chrome () =
  List.iter
    (fun (background, input, ring) ->
      List.iter
        (fun kind ->
          List.iter
            (fun scale ->
              let t = store () in
              apply t
                [
                  Lui_protocol.CreateNode (1, kind);
                  SetProp (1, TextValue, StringValue "Value");
                ];
              let r =
                rect (20. *. scale) (20. *. scale) (100. *. scale) (40. *. scale)
              in
              let h =
                {
                  (hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) ()) with
                  Lui_paint.color_of =
                    (function
                    | "background" -> Some background
                    | "input" -> Some input
                    | "ring" -> Some ring
                    | _ -> None);
                }
              in
              let fills painted =
                List.filter_map
                  (function Fill f -> Some f | _ -> None)
                  painted.ops
              in
              List.iter
                (fun focused ->
                  let h =
                    {
                      h with
                      Lui_paint.state_of =
                        (fun _ -> { Lui_paint.state_neutral with focused; focus_visible = focused });
                    }
                  in
                  let painted =
                    paint_with h t ~width:400 ~height:200 ~scale ()
                  in
                  let controls =
                    List.filter (fun f -> f.frect = r) (fills painted)
                  in
                  let filled = kind = Lui_protocol.Select || kind = Combobox in
                  check bool
                    "text entries remain transparent and pickers use background"
                    true
                    (List.for_all
                       (fun f ->
                         if f.fcolor.a = 0 then true
                         else filled && f.fcolor = background)
                       controls);
                  check bool "picker keeps its background surface" true
                    ((not filled)
                    || List.exists (fun f -> f.fcolor = background) controls);
                  check bool "field keeps the input border token when focused"
                    true
                    (List.exists
                       (fun f ->
                         f.fborder = (scale, scale, scale, scale)
                         && f.fborder_color = input)
                       controls);
                  if focused then begin
                    let outer =
                      rect
                        (r.x -. (4. *. scale))
                        (r.y -. (4. *. scale))
                        (r.w +. (8. *. scale))
                        (r.h +. (8. *. scale))
                    in
                    let offset =
                      rect
                        (r.x -. (2. *. scale))
                        (r.y -. (2. *. scale))
                        (r.w +. (4. *. scale))
                        (r.h +. (4. *. scale))
                    in
                    let border =
                      (2. *. scale, 2. *. scale, 2. *. scale, 2. *. scale)
                    in
                    check bool
                      "focus ring uses the ring token outside a two-point gap"
                      true
                      (List.exists
                         (fun f ->
                           f.frect = outer && f.fborder = border
                           && f.fborder_color = ring)
                         (fills painted));
                    check bool "focus gap uses the background token" true
                      (List.exists
                         (fun f ->
                           f.frect = offset && f.fborder = border
                           && f.fborder_color = background)
                         (fills painted));
                    check bool
                      "focus ring follows the field's default corner radius"
                      true
                      (List.exists
                         (fun f ->
                           f.frect = outer
                           && f.fradii
                              = ( 10. *. scale,
                                  10. *. scale,
                                  10. *. scale,
                                  10. *. scale ))
                         (fills painted))
                  end)
                [ false; true ];
              apply t
                [
                  Lui_protocol.SetProp
                    (1, BackgroundValue, StringValue "#010203");
                  SetProp (1, BorderWidth, IntValue 2);
                  SetProp (1, BorderColorValue, StringValue "#040506");
                  SetProp (1, FocusShadow, StringValue "none");
                ];
              let focused =
                {
                  h with
                  Lui_paint.state_of =
                    (fun _ -> { Lui_paint.state_neutral with focused = true; focus_visible = true });
                }
              in
              let painted =
                paint_with focused t ~width:400 ~height:200 ~scale ()
              in
              check bool
                "authored field appearance suppresses default focus chrome" true
                (List.for_all (fun f -> f.frect = r) (fills painted));
              check bool "authored field background and border remain intact"
                true
                (List.exists
                   (fun f ->
                     f.frect = r
                     && f.fcolor = color 1 2 3 255
                     && f.fborder_color = color 4 5 6 255)
                   (fills painted)))
            [ 1.; 2. ])
        [
          Lui_protocol.TextField;
          SecureField;
          Input;
          SearchField;
          Textarea;
          Select;
          Combobox;
        ])
    [
      (color 250 248 246 255, color 120 110 100 255, color 10 80 170 255);
      (color 20 24 28 255, color 70 80 90 255, color 120 180 240 255);
    ]

let test_button_icon_gap () =
  List.iter (fun scale -> List.iter (fun trailing -> List.iter (fun gap ->
    let t = store () in
    apply t ([Lui_protocol.CreateNode (1,Button);
      SetProp (1,TextValue,StringValue "Add property");
      SetProp (1,InlineIconName,StringValue "plus");
      SetProp (1,PaddingHorizontal,IntValue 12);
      SetProp (1,PaddingVertical,IntValue 4);
      SetProp (1,IconPlacementValue,StringValue (if trailing then "trailing" else "leading"))]
      @ Option.fold ~none:[] ~some:(fun value -> [Lui_protocol.SetProp (1,Gap,IntValue value)]) gap);
    let image = new_image ~w:1 ~h:1 (Bytes.make 4 '\255') in
    let label = ref None in
    let h = {(hooks ~layout:(fun _ -> Lui_paint.placement_of_rect
      (rect 0. 0. (160.*.scale) (28.*.scale))) ()) with
      Lui_paint.image_of=(fun _ -> Some image);image_in=(fun _ _ -> Some image);
      text_ops=(fun _ region _ _ -> label:=Some region;[])} in
    let painted = paint_with h t ~width:400 ~height:100 ~scale () in
    let icon = List.find_map (function Image i -> Some i.irect2 | _ -> None) painted.ops |> Option.get in
    let label = Option.get !label in
    let actual = (if trailing then icon.x-.label.x-.label.w else label.x-.icon.x-.icon.w)
      +.12.*.scale in
    check (float 0.1) "button label and icon honor the requested gap"
      (float_of_int (Option.value gap ~default:6)*.scale) actual)
    [None;Some 0;Some 4;Some 16]) [false;true]) [1.;2.]

let test_icon_opacity () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Row)
    ; SetProp (1, Opacity, FloatValue 0.5)
    ; CreateNode (2, Icon)
    ; SetProp (2, IconName, StringValue "chevron_down")
    ; SetProp (2, Opacity, FloatValue 0.4)
    ; InsertChild (1, 2, 0) ];
  let image = new_image ~w:1 ~h:1 (Bytes.make 4 '\255') in
  let h = { (hooks ()) with Lui_paint.image_of = (fun _ -> Some image);
    image_in = (fun _ _ -> Some image) } in
  let painted = paint_with h t () in
  let images = List.filter_map (function Image i -> Some i | _ -> None) painted.ops in
  check int "icon paints once" 1 (List.length images);
  check (float 0.0001) "icon multiplies its own and inherited opacity" 0.2
    (List.hd images).iopacity

let test_select_indicator () =
  List.iter
    (fun kind ->
      List.iter
        (fun scale ->
          let t = store () in
          apply t
            [
              Lui_protocol.CreateNode (1, kind);
              SetProp (1, BorderWidth, IntValue 1);
              SetProp (1, TextValue, StringValue "A very long language name");
            ];
          let image = new_image ~w:1 ~h:1 (Bytes.make 4 '\255') in
          let requested = ref None and text_rect = ref None in
          let r =
            rect (20. *. scale) (10. *. scale) (256. *. scale) (32. *. scale)
          in
          let h =
            {
              (hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) ()) with
              Lui_paint.image_in =
                (fun _ slot ->
                  requested := Some slot;
                  Some image);
              text_ops =
                (fun _ region _ _ ->
                  text_rect := Some region;
                  []);
            }
          in
          let s = paint_with h t ~width:600 ~height:160 ~scale () in
          let expected =
            rect (247. *. scale) (18. *. scale) (16. *. scale) (16. *. scale)
          in
          check bool "select requests a trailing sixteen-point indicator" true
            (!requested = Some (rect 247. 18. 16. 16.));
          let images =
            List.filter_map (function Image i -> Some i | _ -> None) s.ops
          in
          check int "indicator painted exactly once" 1 (List.length images);
          check bool "indicator retains the requested slot" true
            ((List.hd images).irect2 = expected);
          let label = Option.get !text_rect in
          check bool "label ends before the icon" true
            (label.x +. label.w <= expected.x);
          check bool "label is clipped away from the icon" true
            (List.exists
               (function Push_clip c -> c.crect = label | _ -> false)
               s.ops);
          apply t [ SetProp (1, Enabled, BoolValue false) ];
          let disabled = paint_with h t ~width:600 ~height:160 ~scale () in
          let opacity =
            List.find_map
              (function Image i -> Some i.iopacity | _ -> None)
              disabled.ops
          in
          check bool "disabled indicator follows control opacity" true
            (Option.get opacity < 1.);
          requested := None;
          let narrow =
            {
              h with
              Lui_paint.layout =
                (fun _ ->
                  Lui_paint.placement_of_rect
                    (rect (20. *. scale) (10. *. scale) (20. *. scale)
                       (32. *. scale)));
            }
          in
          ignore (paint_with narrow t ~width:600 ~height:160 ~scale ());
          check bool "a narrow control does not request an out-of-bounds icon"
            true (!requested = None))
        [ 1.; 2. ])
    [ Lui_protocol.Select; Combobox ]

let test_image_alt_fallback_paint () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Lui_protocol.Image);
      SetProp (1, AltValue, StringValue "missing image") ];
  let painted = ref None in
  let marker =
    Hole
      { hrect = rect 1. 2. 3. 4.; hradii = (0., 0., 0., 0.);
        hcontinuous = false; hopacity = 1. }
  in
  let h =
    { (hooks ()) with
      Lui_paint.text_ops =
        (fun _ _ _ text ->
          painted := Some text;
          [ marker ]) }
  in
  let scene = paint_with h t () in
  check (option string) "alt text paints while no bitmap is available"
    (Some "missing image") !painted;
  let rec scan depth pushes clip_rect marker_inside = function
    | [] ->
        depth = 0 && pushes = 1 && marker_inside
        && clip_rect = Some (rect 0. 0. 100. 40.)
    | Lui_scene.Push_clip c :: rest ->
        scan (depth + 1) (pushes + 1)
          (if depth = 0 then Some c.crect else clip_rect)
          marker_inside rest
    | Lui_scene.Pop_clip :: rest ->
        scan (depth - 1) pushes clip_rect marker_inside rest
    | Hole h :: rest when h.hrect = rect 1. 2. 3. 4. ->
        scan depth pushes clip_rect (marker_inside || depth > 0) rest
    | _ :: rest -> scan depth pushes clip_rect marker_inside rest
  in
  check bool "alt text is clipped to the image bounds" true
    (scan 0 0 None false scene.ops)

let test_image_fill_crop () =
  List.iter (fun kind -> List.iter (fun scale -> List.iter
    (fun (width, height, expected) ->
      let t = store () in
      apply t
        [
          Lui_protocol.CreateNode (1, kind);
          SetProp (1, (if kind=Lui_protocol.Image then UrlValue else PathValue), StringValue "image.png");
          SetProp (1, ImageFitValue, StringValue "fill");
        ];
      let image =
        new_image ~w:width ~h:height (Bytes.make (width * height * 4) '\255')
      in
      let hooks =
        { (hooks ~layout:(fun _ -> Lui_paint.placement_of_rect
            (rect 0. 0. (100.*.scale) (40.*.scale))) ()) with Lui_paint.image_of = (fun _ -> Some image) }
      in
      let scene = paint_with hooks t ~scale () in
      let op =
        List.find_map (function Image i -> Some i | _ -> None) scene.ops
        |> Option.get
      in
      check bool "fill preserves the destination" true
        (op.irect2 = rect 0. 0. (100.*.scale) (40.*.scale));
      check bool "fill crops the source without distorting its aspect" true
        (op.isrc = expected))
    [
      (200, 40, rect 50. 0. 100. 40.);
      (100, 100, rect 0. 30. 100. 40.);
      (100, 40, rect 0. 0. 100. 40.);
    ]) [1.;2.]) [Lui_protocol.FileImage; Image]

let test_fill_op () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ff0000");
      SetProp (1, CornerRadius, StringValue "8") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] ->
    check int "red" 255 f.fcolor.r;
    (match f.fradii with
     | (tl, _, _, _) -> check bool "radius" true (tl = 8.))
  | _ -> fail "expected one Fill op"

let test_children_order () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column); CreateNode (2, ViewThatFits);
      CreateNode (3, ViewThatFits);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      SetProp (3, BackgroundValue, StringValue "#00ff00");
      InsertChild (1, 2, 0); InsertChild (1, 3, 1) ];
  let s = paint_with (hooks ()) t ~width:100 ~height:100 () in
  match s.ops with
  | [Fill a; Fill b] ->
    check int "first red" 255 a.fcolor.r;
    check int "second green" 255 b.fcolor.g
  | _ -> fail "expected two Fill ops in paint order"

(* The mounted_children hook restricts the child walk to its window —
   the mechanism a virtual list uses to skip unmounted rows without
   the paint pass touching them at all. *)
let test_mounted_range () =
  let t = store () in
  apply t
    ([ Lui_protocol.CreateNode (1, VirtualList) ]
    @ List.flatten
        (List.init 10 (fun i ->
             [ Lui_protocol.CreateNode (10 + i, ListItem);
               SetProp (10 + i, BackgroundValue, StringValue "#ff0000");
               Lui_protocol.InsertChild (1, 10 + i, i) ])));
  let h =
    { (hooks ()) with
      Lui_paint.mounted_children =
        (fun id -> if id = 1 then Some [ 12; 13; 14 ] else None) }
  in
  let s = paint_with h t ~width:100 ~height:10000 () in
  let fills =
    List.filter (function Lui_scene.Fill _ -> true | _ -> false) s.ops
  in
  check int "sliced fills" 3 (List.length fills)

let test_invisible () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ff0000");
      SetProp (1, Visible, BoolValue false) ];
  let s = paint_with (hooks ()) t ~width:100 ~height:100 () in
  check int "no ops" 0 (List.length s.ops)

let test_clip () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Scroll);
      CreateNode (2, ViewThatFits);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let s = paint_with (hooks ()) t ~width:100 ~height:100 () in
  match s.ops with
  | [Push_clip _; Fill _; Pop_clip] -> ()
  | _ -> fail "expected clip-wrapped fill"

(* ---------- fills ---------- *)

let test_gradient () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp
        (1, BackgroundValue,
          StringValue "linear-gradient(45deg, #ff0000, #0000ff)") ];
  let placement = Lui_paint.placement_of_rect (rect 16. 24. 200. 80.) in
  let s =
    paint_with (hooks ~layout:(fun _ -> placement) ()) t
      ~width:400 ~height:400 ~scale:2. ()
  in
  match s.ops with
  | [ Fill f ] ->
    check bool "linear" true (f.fpaint = Linear);
    check int "from red" 255 f.fcolor.r;
    check int "to blue" 255 f.fcolor2.b;
    (match f.fgradient with
     | (x0, y0, x1, y1) ->
       let near a b = Float.abs (a -. b) < 0.001 in
       check bool "device endpoints span the diagonal of an offset box" true
         (near x0 46. && near y0 134. && near x1 186. && near y1 (-6.)))
  | _ -> fail "expected one Fill op"

let test_gradient_variants () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp
        (1, BackgroundValue,
          StringValue "oklab-gradient(to right, #ff0000, #0000ff)");
      SetProp
        (2, BackgroundValue,
          StringValue "stripes(45deg, #ff0000, #0000ff)");
      InsertChild (1, 2, 0) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill a; Fill b ] ->
    check bool "oklab" true (a.fpaint = Oklab);
    check bool "stripes" true (b.fpaint = Stripes);
    (match b.fgradient with
     | (x0, _y0, x1, _y1) ->
       check bool "45deg" true (Float.abs (x0 -. 0.1464) < 0.001
                                && Float.abs (x1 -. 0.8535) < 0.001))
  | _ -> fail "expected two Fill ops"

let test_dashed_border () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BorderWidth, StringValue "2");
      SetProp (1, BorderColorValue, StringValue "#ff0000");
      SetExtensionProp (1, "border-style", StringValue "dashed") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] -> check bool "dashed" true f.fdashed
  | _ -> fail "expected one Fill op"

let test_per_edge_borders () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BorderWidth, StringValue "1 2 3 4");
      SetProp (1, BorderColorValue, StringValue "#ff0000") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] ->
    check bool "widths" true (f.fborder = (1., 2., 3., 4.))
  | _ -> fail "expected one Fill op"

let test_per_edge_border_colors () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BorderWidth, StringValue "1");
      SetProp
        (1, BorderColorValue, StringValue "#ff0000 #00ff00") ];
  let s = paint_with (hooks ()) t () in
  (* two colors → one border fill per edge, each carrying its color *)
  match s.ops with
  | [ Fill t'; Fill r'; Fill b'; Fill l' ] ->
    check int "top red" 255 t'.fborder_color.r;
    check int "right green" 255 r'.fborder_color.g;
    check int "bottom red" 255 b'.fborder_color.r;
    check int "left green" 255 l'.fborder_color.g;
    check bool "top width" true (t'.fborder = (1., 0., 0., 0.))
  | _ -> fail "expected four edge fills"

let test_hover_border_colors () =
  List.iter (fun scale ->
    let t=store () in
    apply t [Lui_protocol.CreateNode (1,Button);
      SetProp (1,TextValue,StringValue "Reference");
      SetProp (1,BorderWidth,IntValue 1);
      SetProp (1,BorderColorValue,StringValue "#112233");
      SetProp (1,HoverBorder,StringValue "#445566")];
    let expect label state expected =
      let h={(hooks ()) with Lui_paint.state_of=(fun _ -> state)} in
      let painted=paint_with h t ~scale () in
      let edges=List.filter_map (function Fill fill
        when fill.fborder<>(0.,0.,0.,0.) -> Some fill.fborder_color | _ -> None) painted.ops in
      check bool label true (edges=[expected]) in
    let neutral=Lui_paint.state_neutral in
    let hovered={neutral with hovered=true} in
    expect "base border" neutral (color 17 34 51 255);
    expect "hover changes the emitted border" hovered (color 68 85 102 255);
    expect "hover survives pressed selection" {hovered with pressed=true;selected=true} (color 68 85 102 255);
    apply t [SetProp (1,FocusWithinBorder,StringValue "#778899")];
    expect "descendant focus takes precedence over hover" {hovered with focus_within=true} (color 119 136 153 255);
    expect "leaving focus restores hover" hovered (color 68 85 102 255);
    apply t [SetProp (1,HoverBorder,StringValue "#aabbcc")];
    expect "live hover color replacement" hovered (color 170 187 204 255);
    apply t [RemoveProp (1,HoverBorder)];
    expect "removing hover color restores the base border" hovered (color 17 34 51 255);
    expect "leaving hover restores the base border" neutral (color 17 34 51 255)) [1.;2.]

(* ---------- shadows ---------- *)

let test_shadow_parse () =
  let resolve = function "ring" -> Some (color 0 120 255 255) | _ -> None in
  (match Lui_paint.parse_shadows resolve "0 2px 4px #00000080" with
   | [ (sp : Lui_paint.shadow_spec) ] ->
     check bool "dx" true (sp.dx = 0.);
     check bool "dy" true (sp.dy = 2.);
     check bool "blur" true (sp.blur = 4.);
     check bool "alpha" true (sp.scolor.a = 128);
     check bool "outset" true (not sp.inset)
   | _ -> fail "shadow parse failed");
  (match Lui_paint.parse_shadows resolve "inset 0 0 0 2px ring" with
   | [ (sp : Lui_paint.shadow_spec) ] ->
     check bool "inset" true sp.inset;
     check bool "spread" true (sp.spread = 2.);
     check int "ring blue" 255 sp.scolor.b
   | _ -> fail "inset parse failed");
  (match Lui_paint.parse_shadows resolve "0 1px 0 red inset, 0 -1px 0 blue inset" with
   | [ a; b ] ->
     check bool "two layers" true (a.inset && b.inset);
     check bool "css order kept" true (a.dy = 1. && b.dy = -1.)
   | _ -> fail "multi-layer parse failed");
  check bool "none" true
    (Lui_paint.parse_shadows resolve "none" = [])

let test_scroll_surface_shadow_clip () =
  List.iter
    (fun scale ->
      let t = store () in
      apply t
        [
          Lui_protocol.CreateNode (1, Column);
          CreateNode (2, Box);
          CreateNode (3, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          SetProp (1, Overflow, StringValue "hidden");
          SetProp (2, Overflow, StringValue "auto");
          SetProp (2, BackgroundValue, StringValue "#ffffff");
          SetProp
            ( 2,
              Shadow,
              StringValue "0 2px 4px #00000080, inset 0 0 0 1px #000000" );
          SetProp (3, BackgroundValue, StringValue "#ff0000");
        ];
      let r x y w h =
        rect (x *. scale) (y *. scale) (w *. scale) (h *. scale)
      in
      let parent = r 0. 0. 200. 200. and surface = r 40. 40. 100. 80. in
      let layout id =
        Lui_paint.placement_of_rect
          (match id with
          | 1 -> parent
          | 2 -> surface
          | _ -> r 30. 30. 160. 120.)
      in
      let s =
        paint_with (hooks ~layout ()) t
          ~width:(int_of_float (200. *. scale))
          ~height:(int_of_float (200. *. scale))
          ~scale ()
      in
      let clips = ref [] and outside = ref 0 and inside = ref 0 in
      List.iter
        (function
          | Push_clip c -> clips := c.crect :: !clips
          | Pop_clip -> clips := List.tl !clips
          | Shadow shadow when not shadow.sinset ->
              incr outside;
              check bool "outer shadow retains only ancestor clipping" true
                (!clips = [ parent ])
          | Shadow _ ->
              incr inside;
              check bool "inset shadow retains surface clipping" true
                (!clips = [ surface; parent ])
          | Fill f when f.fcolor = color 255 0 0 255 ->
              check bool "overflowing child remains clipped" true
                (!clips = [ surface; parent ])
          | _ -> ())
        s.ops;
      check int "one outer shadow" 1 !outside;
      check int "one inset shadow" 1 !inside;
      check bool "clip stack is balanced" true (!clips = []))
    [ 1.; 2. ]

let test_popover_overflow_clip_parity () =
  List.iter
    (fun scale ->
      let r x y w h = rect (x *. scale) (y *. scale) (w *. scale) (h *. scale) in
      let parent = r 197. 200. 280. 414. and child = r 8. 210. 185. 410. in
      let t = store () in
      apply t
        [ Lui_protocol.CreateNode (1, Column);
          CreateNode (2, Popover);
          CreateNode (3, Box);
          CreateNode (4, Popover);
          CreateNode (5, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          InsertChild (3, 4, 0);
          InsertChild (4, 5, 0);
          SetProp (5, BackgroundValue, StringValue "#ff0000") ];
      let layout id =
        Lui_paint.placement_of_rect
          (match id with
           | 1 -> r 0. 0. 640. 620.
           | 2 -> parent
           | 3 -> r 197. 200. 0. 0.
           | 4 -> child
           | _ -> r 8. 210. 382. 410.)
      in
      let painted =
        paint_with (hooks ~layout ()) t
          ~width:(int_of_float (640. *. scale))
          ~height:(int_of_float (620. *. scale))
          ~scale ()
      in
      let clips = ref [] and child_clips = ref None in
      List.iter
        (function
          | Push_clip c -> clips := c.crect :: !clips
          | Pop_clip -> clips := List.tl !clips
          | Fill f when f.fcolor = color 255 0 0 255 ->
              child_clips := Some !clips
          | _ -> ())
        painted.ops;
      (match !child_clips with
       | Some clips ->
           check bool "nested popover content uses its own surface clip" true
             (List.mem child clips);
           check bool "nested popover escapes the parent surface clip" false
             (List.mem parent clips)
       | None -> fail "expected the nested popover child fill");

      let visible = store () in
      apply visible
        [ Lui_protocol.CreateNode (1, Column);
          CreateNode (2, Popover);
          CreateNode (3, Box);
          InsertChild (1, 2, 0);
          InsertChild (2, 3, 0);
          SetProp (2, Overflow, StringValue "visible");
          SetProp (3, BackgroundValue, StringValue "#ff0000") ];
      let layout id =
        Lui_paint.placement_of_rect
          (match id with
           | 1 -> r 0. 0. 640. 620.
           | 2 -> child
           | _ -> r 8. 210. 382. 410.)
      in
      let painted =
        paint_with (hooks ~layout ()) visible
          ~width:(int_of_float (640. *. scale))
          ~height:(int_of_float (620. *. scale))
          ~scale ()
      in
      let clips = ref [] and explicitly_visible = ref None in
      List.iter
        (function
          | Push_clip c -> clips := c.crect :: !clips
          | Pop_clip -> clips := List.tl !clips
          | Fill f when f.fcolor = color 255 0 0 255 ->
              explicitly_visible := Some (List.mem child !clips)
          | _ -> ())
        painted.ops;
      check bool "an explicit visible overflow opt-out is preserved" true
        (!explicitly_visible = Some false))
    [ 1.; 2. ]

let test_modal_scrim_escapes_card_overflow () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Dialog);
      SetProp (1, Overflow, StringValue "hidden") ];
  let card = rect 40. 40. 100. 80. in
  let h = hooks ~layout:(fun _ -> Lui_paint.placement_of_rect card) () in
  let s = paint_with h t ~width:200 ~height:200 () in
  let clips = ref [] and scrim_clips = ref None in
  let scrim_index = ref None and card_index = ref None in
  List.iteri
    (fun i -> function
      | Push_clip c -> clips := c.crect :: !clips
      | Pop_clip -> clips := List.tl !clips
      | Fill f when f.frect = rect 0. 0. 200. 200. && f.fcolor.a = 128 ->
          scrim_clips := Some !clips;
          scrim_index := Some i
      | Fill f when f.frect = card && !card_index = None ->
          card_index := Some i
      | _ -> ())
    s.ops;
  check bool "scrim outside card clip" true (!scrim_clips = Some []);
  match !scrim_index, !card_index with
  | Some scrim, Some card -> check bool "scrim paints behind card" true (scrim < card)
  | _ -> fail "missing modal scrim or card fill"

let test_shadow_op () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ffffff");
      SetProp (1, Shadow, StringValue "0 2px 4px #00000080") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Shadow sh; Fill _ ] ->
    check bool "dy" true (sh.srect.y = 2.);
    check bool "blur" true (sh.sblur = 4.);
    check bool "not inset" true (not sh.sinset)
  | _ -> fail "expected shadow then fill"

let test_inset_shadow_op () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ffffff");
      SetProp (1, Shadow, StringValue "inset 0 0 0 2px #000000") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill _; Shadow sh ] ->
    check bool "inset" true sh.sinset;
    (* spread 2 deflates the shadow rect by 2 on every side *)
    check bool "deflate" true
      (sh.srect.x = 2. && sh.srect.w = 96.)
  | _ -> fail "expected fill then inset shadow"

(* ---------- state ---------- *)

let test_state_background () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ff0000");
      SetProp (1, HoverBackground, StringValue "#00ff00") ];
  let h =
    { (hooks ()) with
      Lui_paint.state_of =
        (fun _ -> { Lui_paint.state_neutral with hovered = true }) }
  in
  let s = paint_with h t () in
  match s.ops with
  | [ Fill f ] -> check int "hover green" 255 f.fcolor.g
  | _ -> fail "expected one Fill op"

let test_hover_foreground () =
  let t = store () in
  apply t [Lui_protocol.CreateNode (1,Column);CreateNode (2,Button);
    CreateNode (3,Text);CreateNode (4,Text);InsertChild (1,2,0);
    InsertChild (2,3,0);InsertChild (2,4,1);
    SetProp (1,ForegroundValue,StringValue "#112233");
    SetProp (2,ForegroundValue,StringValue "inherit");
    SetProp (2,HoverForeground,StringValue "#abcdef");
    SetProp (2,TextValue,StringValue "button");
    SetProp (3,TextValue,StringValue "inherited child");
    SetProp (4,TextValue,StringValue "explicit child");
    SetProp (4,ForegroundValue,StringValue "#456789")];
  let verify ~hovered ~disabled expected =
    let inks=Hashtbl.create 4 in
    let h={ (hooks ()) with
      Lui_paint.state_of=(fun id -> if id=2 then {Lui_paint.state_neutral with hovered;disabled} else Lui_paint.state_neutral);
      text_ops=(fun id _ ink _ -> Hashtbl.replace inks id ink;[])} in
    ignore (paint_with h t ());
    List.iter (fun id -> check bool "control and inherited label share the active foreground" true
      (Hashtbl.find_opt inks id=Some expected)) [2;3];
    check bool "a child declared color keeps its own foreground" true
      (Hashtbl.find_opt inks 4=Some (color 69 103 137 255)) in
  verify ~hovered:false ~disabled:false (color 17 34 51 255);
  verify ~hovered:true ~disabled:false (color 171 205 239 255);
  verify ~hovered:true ~disabled:true (color 17 34 51 255);
  apply t [RemoveProp (2,HoverForeground)];
  verify ~hovered:true ~disabled:false (color 17 34 51 255)

let test_state_precedence () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, Shadow, StringValue "0 0 0 1px #000000");
      SetProp (1, HoverShadow, StringValue "0 0 0 2px #000000");
      SetProp (1, PressedShadow, StringValue "0 0 0 3px #000000") ];
  let h =
    { (hooks ()) with
      Lui_paint.state_of =
        (fun _ ->
          { Lui_paint.state_neutral with hovered = true; pressed = true }) }
  in
  let s = paint_with h t () in
  match s.ops with
  | [ Shadow sh ] ->
    (* pressed comes after hover in the cascade *)
    check bool "pressed wins" true (sh.srect.w = 106.)
  | _ -> fail "expected one Shadow op"

let test_selected_shadow () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, ListItem);
      SetProp (1, Selected, BoolValue true);
      SetProp (1, Shadow, StringValue "0 0 0 1px #000000");
      SetProp (1, SelectedHoverShadow, StringValue "0 0 0 2px #000000") ];
  let h =
    { (hooks ()) with
      Lui_paint.state_of =
        (fun _ -> { Lui_paint.state_neutral with hovered = true }) }
  in
  let s = paint_with h t () in
  (* the list item also gains its selected accent fill from default
     chrome; the shadow assertion still checks the one Shadow op *)
  match List.filter_map (function Lui_scene.Shadow sh -> Some sh | _ -> None) s.ops with
  | [ sh ] -> check bool "sel+hover" true (sh.srect.w = 104.)
  | _ -> fail "expected one Shadow op"

let test_disabled_opacity () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Button);
      SetProp (1, BackgroundValue, StringValue "#ff0000");
      SetProp (1, Enabled, BoolValue false);
      SetProp (1, DisabledOpacity, FloatValue 0.5) ];
  let s = paint_with (hooks ()) t () in
  (* a view-styled background owns the whole surface: no default border
     is added, and the fill carries the disabled opacity *)
  match s.ops with
  | [ Fill bg ] -> check bool "half opacity" true (bg.fopacity = 0.5)
  | _ -> fail "expected bg fill only"

(* ---------- compositing ---------- *)

let test_opacity_multiply () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp (1, Opacity, FloatValue 0.5);
      SetProp (2, Opacity, FloatValue 0.5);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] -> check bool "quarter" true (f.fopacity = 0.25)
  | _ -> fail "expected one Fill op"


let test_viewport_cull () =
  (* Two stacked columns: only the on-screen one should emit a Fill. *)
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column); CreateNode (3, Column);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      SetProp (3, BackgroundValue, StringValue "#00ff00");
      InsertChild (1, 2, 0); InsertChild (1, 3, 1) ];
  let layout = function
    | 1 -> Lui_paint.placement_of_rect (rect 0. 0. 100. 200.)
    | 2 -> Lui_paint.placement_of_rect (rect 0. 0. 100. 40.)
    | 3 -> Lui_paint.placement_of_rect (rect 0. 500. 100. 40.) (* offscreen *)
    | _ -> Lui_paint.placement_of_rect (rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  let fills =
    List.filter_map (function Lui_scene.Fill f -> Some f | _ -> None) s.ops
  in
  check int "one on-screen fill" 1 (List.length fills);
  match fills with
  | [ f ] -> check int "red on-screen" 255 f.fcolor.r
  | _ -> fail "expected the on-screen fill only"

(* ---------- culling: node-not-drawn vs subtree-invisible ---------- *)

let layout_map f = fun id -> Lui_paint.placement_of_rect (f id)

(* A parent whose box misses the frame emits no chrome, but its
   subtree is NOT culled: an overflow:visible child laid out inside
   the viewport still paints. *)
let test_cull_escape_child () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 0. 500. 100. 40. (* parent offscreen *)
      | 2 -> rect 0. 50. 100. 40.  (* child inside the frame *)
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  match s.ops with
  | [ Fill _ ] -> ()
  | _ -> fail "expected the escaped child's fill"

(* A position:fixed descendant resolves against the frame, so it can
   paint even when its parent's box is entirely offscreen. *)
let test_cull_escape_fixed () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp (2, Position, StringValue "fixed");
      SetProp (2, InsetTop, FloatValue 10.);
      SetProp (2, InsetLeft, FloatValue 10.);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 0. 500. 100. 40.
      | 2 -> rect 0. 0. 20. 20.
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  match s.ops with
  | [ Fill f ] ->
    check bool "fixed at frame inset" true (f.frect.x = 10. && f.frect.y = 10.)
  | _ -> fail "expected the fixed child's fill"

(* A popover inside an offscreen parent is still promoted and paints
   at its own coordinates. *)
let test_cull_escape_popup () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Popover);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 0. 500. 100. 40.
      | 2 -> rect 0. 60. 80. 30.
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  (* the popover paints its own chrome (shadow/fill) at y=60 — the
     offscreen parent contributes nothing *)
  let fills =
    List.filter_map (function Lui_scene.Fill f -> Some f | _ -> None) s.ops
  in
  match fills with
  | f :: _ -> check bool "popover painted" true (f.frect.y = 60.)
  | _ -> fail "expected the promoted popover's ops"

(* A scroll container entirely offscreen still culls its clipped
   children — that subtree is provably invisible. *)
let test_cull_dead_clip () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Scroll);
      CreateNode (2, Column);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 0. 500. 100. 100.
      | 2 -> rect 0. 510. 80. 30.
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  check int "dead clip culls" 0 (List.length s.ops)

(* But a promoted popup escapes even a dead clip: it is an overlay,
   not clipped content. *)
let test_cull_dead_clip_popup () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Scroll);
      CreateNode (2, Popover);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 0. 500. 100. 100.
      | 2 -> rect 0. 60. 80. 30.
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t ~width:200 ~height:200 () in
  let fills =
    List.filter_map (function Lui_scene.Fill f -> Some f | _ -> None) s.ops
  in
  match fills with
  | f :: _ -> check bool "popover painted" true (f.frect.y = 60.)
  | _ -> fail "expected the popover to escape the dead clip"

let test_zindex () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Stack);
      CreateNode (2, Column); CreateNode (3, Column);
      SetProp (2, ZIndex, IntValue 2);
      SetProp (3, ZIndex, IntValue 1);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      SetProp (3, BackgroundValue, StringValue "#00ff00");
      InsertChild (1, 2, 0); InsertChild (1, 3, 1) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill a; Fill b ] ->
    check int "z1 first" 255 a.fcolor.g;
    check int "z2 last" 255 b.fcolor.r
  | _ -> fail "expected z-ordered fills"

let test_display_contents () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp (1, DisplayValue, StringValue "contents");
      SetProp (1, BackgroundValue, StringValue "#ff0000");
      SetProp (2, BackgroundValue, StringValue "#00ff00");
      InsertChild (1, 2, 0) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] -> check int "child only" 255 f.fcolor.g
  | _ -> fail "expected only the child's fill"

(* ---------- placement ---------- *)

let test_position_absolute () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Column);
      SetProp (2, Position, StringValue "absolute");
      SetProp (2, InsetTop, FloatValue 5.);
      SetProp (2, InsetLeft, FloatValue 8.);
      SetProp (2, BackgroundValue, StringValue "#ff0000");
      InsertChild (1, 2, 0) ];
  let layout =
    layout_map (function
      | 1 -> rect 10. 10. 100. 50.
      | 2 -> rect 0. 0. 20. 20.
      | _ -> rect 0. 0. 0. 0.)
  in
  let s = paint_with (hooks ~layout ()) t () in
  match s.ops with
  | [ Fill f ] ->
    check bool "placed" true (f.frect.x = 18. && f.frect.y = 15.)
  | _ -> fail "expected placed fill"

let test_position_relative () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, Position, StringValue "relative");
      SetProp (1, InsetLeft, FloatValue 4.);
      SetProp (1, BackgroundValue, StringValue "#ff0000") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] -> check bool "shifted" true (f.frect.x = 4.)
  | _ -> fail "expected shifted fill"

let test_popup_xy () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Popover);
      SetProp (1, PopupX, FloatValue 30.);
      SetProp (1, PopupY, FloatValue 40.);
      SetProp (1, BackgroundValue, StringValue "#ff0000") ];
  let s = paint_with (hooks ()) t () in
  (* Popup x/y are anchor inputs the layout engine resolves into the
     node's rect — paint must not re-apply them over the layout
     result (the default hook reports (0,0 100x40)). *)
  match List.filter_map (function Fill f -> Some f | _ -> None) s.ops with
  | [f] ->
    check bool "popup" true (f.frect.x = 0. && f.frect.y = 0.)
  | _ -> fail "expected popup fill"

let test_layout_override () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      SetProp (1, BackgroundValue, StringValue "#ff0000") ];
  let layout =
    fun _ ->
      { Lui_paint.p_rect = rect 0. 0. 10. 10.;
        p_override = Some (rect 7. 8. 10. 10.) }
  in
  let s = paint_with (hooks ~layout ()) t () in
  match s.ops with
  | [ Fill f ] ->
    check bool "override" true (f.frect.x = 7. && f.frect.y = 8.)
  | _ -> fail "expected override fill"

(* ---------- kinds ---------- *)

let test_divider () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Divider);
      SetProp (1, BorderColorValue, StringValue "#ff0000") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] ->
    (* 100x40 horizontal → 1px-tall line centered vertically *)
    check bool "line" true (f.frect.h = 1. && f.frect.y = 19.5)
  | _ -> fail "expected divider fill"

let test_spacer () =
  let t = store () in
  apply t [ Lui_protocol.CreateNode (1, Spacer) ];
  let s = paint_with (hooks ()) t () in
  check int "no ops" 0 (List.length s.ops)

let test_progress () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Progress);
      SetProp (1, ProgressValue, FloatValue 0.25) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill track; Fill fill' ] ->
    check bool "track full" true (track.frect.w = 100.);
    check bool "fill quarter" true (fill'.frect.w = 25.)
  | _ -> fail "expected track + fill"

let test_checkbox () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Checkbox);
      SetProp (1, Checked, BoolValue true) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill face; Image mark ] ->
    check int "primary fill" 235 face.fcolor.b;
    check bool "check stays in the indicator" true (mark.irect2 = face.frect)
  | _ -> fail "expected the filled indicator and its check mark"

let test_checkbox_primary_palette () =
  List.iter (fun checked ->
    let t=store () in
    apply t [Lui_protocol.CreateNode (1,Checkbox);SetProp (1,Checked,BoolValue checked)];
    let primary=color 12 131 67 255 and ink=color 245 241 224 255 in
    let h={(hooks ()) with Lui_paint.color_of=(function
      | "primary" -> Some primary | "primary-foreground" -> Some ink
      | "accent" -> Some (color 200 20 30 255) | _ -> None)} in
    let scene=paint_with h t () in
    match checked, scene.ops with
    | false, [Fill face] ->
      check bool "unchecked border uses primary" true (face.fborder_color = primary)
    | true, [Fill face; Image mark] ->
      check bool "checked fill uses primary" true (face.fcolor = primary);
      let pixels = mark.iimage.ipix in
      let has_ink i =
        let channel offset = Char.code (Bytes.get pixels ((4 * i) + offset)) in
        channel 0 = ink.r && channel 1 = ink.g && channel 2 = ink.b && channel 3 = ink.a
      in
      check bool "check mark uses primary foreground" true
        (Seq.exists has_ink (Seq.ints 0 |> Seq.take (Bytes.length pixels / 4)))
    | _ -> fail "expected the checkbox indicator") [false;true]

let test_checkbox_indicator_borders () =
  let open Lui_protocol in
  List.iter (fun scale ->
    List.iter (fun (edge, checked_edge) ->
      let t = store () in
      apply t [CreateNode (1, Checkbox); SetProp (1, TextValue, StringValue "Caption");
        SetProp (1, IndicatorBorderColor, StringValue edge);
        SetProp (1, CheckedIndicatorBorderColor, StringValue checked_edge)];
      List.iter (fun checked ->
        apply t [SetProp (1, Checked, BoolValue checked)];
        let primary = color 3 125 186 255 in
        let h = {(hooks ()) with Lui_paint.color_of = (function
          | "primary" -> Some primary | value -> Lui_paint.color_of_hex value)} in
        let face = match checked, (paint_with h t ~scale ()).ops with
          | false, [Fill face] | true, [Fill face; Image _] -> face
          | _ -> fail "Indicator styling must not add a border to the caption" in
        let expected = Option.get (Lui_paint.color_of_hex (if checked then checked_edge else edge)) in
        check bool "independent state border color" true (face.fborder_color = expected);
        check bool "one logical point in either state" true
          (face.fborder = (scale, scale, scale, scale));
        check bool "circular indicator corners in either state" false
          face.fcontinuous;
        check bool "checked fill remains primary; unchecked remains transparent" true
          (if checked then face.fcolor = primary else face.fcolor.a = 0)) [false; true];
      apply t [RemoveProp (1, IndicatorBorderColor); RemoveProp (1, CheckedIndicatorBorderColor)];
      let face = match (paint_with (hooks ()) t ~scale ()).ops with
        | [Fill face; Image _] -> face | _ -> fail "Expected only the indicator" in
      check bool "removing checked border restores the default" true
        (face.fborder = (0.,0.,0.,0.)))
      ["#171717", "#ebeaeb"; "#a4b5b6", "#334447"])
    [1.; 2.]

let test_checkbox_unchecked () =
  let t = store () in
  apply t [ Lui_protocol.CreateNode (1, Checkbox) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill f ] ->
    check bool "bordered" true (f.fborder = (1., 1., 1., 1.));
    check bool "unchecked face remains transparent" true (f.fcolor.a = 0);
    check int "unchecked edge uses primary" 235 f.fborder_color.b
  | _ -> fail "expected bordered box"

let test_choice_label_gap () =
  List.iter (fun kind -> List.iter (fun scale -> List.iter (fun gap ->
    let t=store () and label=ref None in
    apply t ([Lui_protocol.CreateNode (1,kind);
      SetProp (1,TextValue,StringValue "Retained café 中文 😀")]
      @ Option.fold ~none:[] ~some:(fun value -> [Lui_protocol.SetProp (1,Gap,IntValue value)]) gap);
    let h={(hooks ~layout:(fun _ -> Lui_paint.placement_of_rect
      (rect 10. 20. (200.*.scale) (28.*.scale))) ()) with
      Lui_paint.text_ops=(fun _ bounds _ _ -> label:=Some bounds;[])} in
    ignore (paint_with h t ~width:500 ~height:200 ~scale ());
    let label=Option.get !label in
    check (float 0.01) "choice paints its label after the requested gap"
      (10.+.(16.+.float_of_int (Option.value gap ~default:8))*.scale) label.x)
      [None;Some 0;Some 4;Some 16]) [1.;2.]) [Lui_protocol.Checkbox;Radio]

let test_choice_label_opacity () =
  let open Lui_protocol in
  let property=match List.find_opt (fun property ->
      Lui_wire_schema.property_name property="label-opacity") Lui_wire_schema.all_properties with
    | Some property -> property
    | None -> fail "Choice label opacity is missing" in
  List.iter (fun kind -> List.iter (fun scale -> List.iter (fun checked ->
    let t=store () in
    apply t [CreateNode (1,Column);SetProp (1,ForegroundValue,StringValue "#171717");
      SetProp (1,Opacity,FloatValue 0.5);CreateNode (2,kind);
      SetProp (2,TextValue,StringValue "Caption café 中文 😀");
      SetProp (2,Checked,BoolValue checked);SetProp (2,Opacity,FloatValue 0.8);
      InsertChild (1,2,0)];
    let h={(hooks ()) with text_ops=(fun _ _ ink text ->
      if text="Caption café 中文 😀" then
        [Glyphs {gstart=0;gend=0;gpaint=Solid;gcolor=ink;gcolor2=ink;
          ggradient=(0.,0.,0.,0.);gwide2=0;gopacity=1.}]
      else [])} in
    List.iter (fun value ->
      apply t [match value with None -> RemoveProp (2,property)
        | Some value -> SetProp (2,property,FloatValue value)];
      let painted=paint_with h t ~scale () in
      let glyph=Option.get (List.find_map (function Glyphs g -> Some g | _ -> None) painted.ops) in
      check bool "caption inherits its parent's foreground" true (glyph.gcolor=color 23 23 23 255);
      check (float 0.0001) "caption opacity multiplies the existing control opacity"
        (0.4*.Option.value value ~default:1.) glyph.gopacity;
      List.iter (function Fill fill ->
        check (float 0.0001) "caption opacity never fades control chrome" 0.4 fill.fopacity
        | _ -> ()) painted.ops)
      [None;Some 0.;Some 0.7;Some 1.;None]) [false;true]) [1.;2.]) [Checkbox;Radio]

let test_choice_focus_bounds () =
  List.iter (fun kind -> List.iter (fun scale ->
    let t=store () in
    apply t [Lui_protocol.CreateNode (1,kind);SetProp (1,TextValue,StringValue "Caption")];
    let h={(hooks ~layout:(fun _ -> Lui_paint.placement_of_rect
      (rect (10.*.scale) (20.*.scale) (200.*.scale) (28.*.scale))) ()) with
      Lui_paint.state_of=(fun _ -> {Lui_paint.state_neutral with focused=true; focus_visible=true})} in
    let scene=paint_with h t ~scale () in
    let ring=List.find_map (function Fill f when f.fborder=(2.*.scale,2.*.scale,2.*.scale,2.*.scale)
      && f.fborder_color=color 37 99 235 140 -> Some f | _ -> None) scene.ops |> Option.get in
    check (float 0.01) "choice focus ring surrounds its indicator" (24.*.scale) ring.frect.w;
    check (float 0.01) "choice focus ring is square" (24.*.scale) ring.frect.h)
    [1.;2.]) [Lui_protocol.Checkbox;Radio]

let test_switch () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, SwitchControl);
      SetProp (1, Checked, BoolValue true) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill track; Lui_scene.Shadow _; Fill thumb ] ->
    check bool "track accent" true (track.fcolor.b = 235);
    (* track right-aligned in 100x40: 36x20 at x=64; checked thumb
       (d=16) sits 2px off the right edge → x=82, wearing a shadow *)
    check bool "thumb right" true (thumb.frect.x = 82.)
  | _ -> fail "expected track + thumb shadow + thumb"

let test_switch_typed_chrome () =
  let open Lui_protocol in
  check bool "switch admits its typed foreground" true
    (property_supported SwitchControl ForegroundValue);
  List.iter (fun scale ->
    List.iter (fun (width,height,padding,border) ->
      List.iter (fun checked ->
        let t = store () in
        apply t [CreateNode (1, SwitchControl); SetProp (1, Checked, BoolValue checked);
          SetProp (1, WidthValue, IntValue width); SetProp (1, HeightValue, IntValue height);
          SetProp (1, PaddingValue, IntValue padding); SetProp (1, BorderWidth, IntValue border);
          SetProp (1, BackgroundValue, StringValue "#294556");
          SetProp (1, ForegroundValue, StringValue "#002d38")];
        let layout _ = Lui_paint.placement_of_rect
          (rect 0. 0. (float_of_int width *. scale) (float_of_int height *. scale)) in
        let h = {(hooks ~layout ()) with Lui_paint.color_of = Lui_paint.color_of_hex} in
        let painted = paint_with h t ~scale () in
        let fills = List.filter_map (function Fill f -> Some f | _ -> None) painted.ops in
        let thumb, track = match List.rev fills with
          | thumb :: track :: _ -> thumb, track
          | _ -> fail "Expected the track and thumb paint layers" in
        let diameter = float_of_int (height - 2 * (padding + border)) *. scale in
        check bool "switch thumb honors its foreground" true
          (thumb.fcolor = color 0 45 56 255);
        check (float 0.01) "switch thumb respects typed insets" diameter thumb.frect.w;
        check (float 0.01) "switch thumb remains square" diameter thumb.frect.h;
        check (float 0.01) "switch thumb side follows checked state"
          ((if checked then float_of_int width -. float_of_int (padding + border) -. diameter /. scale
            else float_of_int (padding + border)) *. scale) thumb.frect.x;
        check bool "switch track honors its background in both states" true
          (track.frect.w = float_of_int width *. scale
            && track.frect.h = float_of_int height *. scale && track.fcolor = color 41 69 86 255);
        apply t [SetProp (1, BackgroundValue, StringValue "#037dba");
          SetProp (1, ForegroundValue, StringValue "#ffffff")];
        let updated = paint_with h t ~scale () in
        check bool "switch recolors without recreating the control" true
          (List.exists (function Fill f -> f.fcolor = color 3 125 186 255 | _ -> false) updated.ops
           && List.exists (function Fill f -> f.fcolor = color 255 255 255 255 | _ -> false) updated.ops))
        [false;true]) [32,18,3,0;44,24,0,2]) [1.;2.]

let test_radio () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Radio);
      SetProp (1, Checked, BoolValue true) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill outer; Fill inner ] ->
    check int "outer accent" 235 outer.fcolor.b;
    check bool "inner smaller" true (inner.frect.w < outer.frect.w)
  | _ -> fail "expected ring + dot"

let test_spinner () =
  let t = store () in
  apply t [ Lui_protocol.CreateNode (1, Spinner) ];
  let s = paint_with (hooks ()) t () in
  (* radial indicator: twelve fading dots *)
  check int "twelve dots" 12 (List.length s.ops);
  match s.ops with
  | Fill f :: _ -> check int "dot opaque" 255 f.fcolor.a
  | _ -> fail "expected dot fills"

let test_slider () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Slider);
      SetProp (1, ProgressValue, FloatValue 0.5) ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Fill track; Fill fill'; Lui_scene.Shadow _; Lui_scene.Shadow _;
      Fill thumb ] ->
    (* track insets 10px either side for knob travel *)
    check bool "track inset" true (track.frect.w = 80.);
    check bool "half fill" true (fill'.frect.w = 40.);
    (* 20x16 capsule knob centered at the fraction: cx=50 → x=40 *)
    check bool "thumb middle" true (thumb.frect.x = 40.)
  | _ -> fail "expected track + fill + thumb shadows + thumb"

let test_scrollbar () =
  let t = store () in
  apply t [ Lui_protocol.CreateNode (1, Scroll) ];
  let layout _ = Lui_paint.placement_of_rect (rect 0. 0. 100. 100.) in
  let h =
    { (hooks ~layout ()) with
      Lui_paint.scroll_of =
        (fun _ -> Some { Lui_paint.sm_offset = 0.; sm_extent = 0.5 }) }
  in
  let s = paint_with h t ~width:100 ~height:100 () in
  (* scroll container clips; the thumb is the last op inside the clip:
     6px wide, 2.5px off the right edge, half the height *)
  match List.rev s.ops with
  | Pop_clip :: Fill f :: _ ->
    check bool "thumb half" true (f.frect.h = 50.);
    check bool "right edge" true (f.frect.x = 91.5);
    let expanded = { h with scrollbar_width = (fun _ -> 12.) } in
    let s = paint_with expanded t ~width:100 ~height:100 () in
    (match List.rev s.ops with
     | Pop_clip :: Fill wide :: _ ->
       check bool "thumb expands inward without changing travel"
         true (wide.frect = { f.frect with x = 85.5; w = 12. })
     | _ -> fail "expected expanded thumb inside clip")
  | _ -> fail "expected thumb inside clip"

let test_extension () =
  let t = store () in
  apply t [ Lui_protocol.CreateExtension (1, "badge", "") ];
  let s = paint_with (hooks ()) t () in
  (* unregistered extension falls back to a box fill *)
  check int "fallback" 0 (List.length s.ops)

let test_registered_extension_box_decoration () =
  Lui_paint.register_extension ~identifier:"test.decorated"
    { Lui_paint.paint =
        (fun _ctx _store _node r ->
          [ Hole
              { hrect = r; hradii = (0., 0., 0., 0.);
                hcontinuous = false; hopacity = 1. } ]) };
  let t = store () in
  apply t
    [ Lui_protocol.CreateExtension (1, "test.decorated", "");
      Lui_protocol.SetExtensionProp
        (1, "shadow", Lui_protocol.StringValue "0 2px 4px #00000080") ];
  let s = paint_with (hooks ()) t () in
  match s.ops with
  | [ Shadow sh; Hole h ] ->
    check bool "dy" true (sh.srect.y = 2.);
    check bool "blur" true (sh.sblur = 4.);
    check bool "not inset" true (not sh.sinset);
    check bool "custom paint after decoration" true (h.hrect.w = 100.)
  | _ -> fail "registered extension lost its box shadow"

(* ---------- secure field ---------- *)

(* The strings the paint pass hands the text engine, in order. *)
let text_calls t =
  let calls = ref [] in
  let h =
    { (hooks ()) with
      Lui_paint.text_ops =
        (fun _ _ _ s ->
          calls := s :: !calls;
          []) }
  in
  ignore (paint_with h t ());
  List.rev !calls

let test_secure_masked () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, SecureField);
      SetProp (1, TextValue, StringValue "hunter2") ];
  let calls = text_calls t in
  (* The real text must never reach the renderer — only the bullet
     mask, one grapheme one bullet. *)
  check (list string) "mask only" [ "•••••••" ] calls

let test_secure_masked_graphemes () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, SecureField);
      SetProp
        (1, TextValue,
          StringValue
            "e\xcc\x81x\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9") ];
  (* "é"(combining) + "x" + ZWJ-joined pair: three graphemes. *)
  let calls = text_calls t in
  check (list string) "one bullet per grapheme" [ "•••" ] calls

let test_secure_placeholder_unmasked () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, SecureField);
      SetProp (1, PlaceholderValue, StringValue "password hint") ];
  let calls = text_calls t in
  (* the placeholder is a hint, not a secret — it stays readable *)
  check (list string) "placeholder readable" [ "password hint" ] calls

let test_secure_mask_units () =
  let bullets s = Lui_paint.secure_mask s in
  check string "ascii" "•••••••" (bullets "hunter2");
  check string "empty" "" (bullets "");
  (* combining mark attaches: "e" + U+0301 is one grapheme *)
  check string "combining" "•" (bullets "e\xcc\x81");
  (* precomposed counts the same *)
  check string "precomposed" "•" (bullets "\xc3\xa9");
  (* emoji modifier joins its base *)
  check string "skin tone" "•"
    (bullets "\xf0\x9f\x91\x8d\xf0\x9f\x8f\xbb");
  (* ZWJ chain is one grapheme *)
  check string "zwj family" "•"
    (bullets
       "\xf0\x9f\x91\xa8\xe2\x80\x8d\xf0\x9f\x91\xa9\xe2\x80\x8d\xf0\x9f\x91\xa7");
  (* regional indicators pair per flag *)
  check string "two flags" "••"
    (bullets
       "\xf0\x9f\x87\xab\xf0\x9f\x87\xb7\xf0\x9f\x87\xba\xf0\x9f\x87\xb8");
  (* idempotent: masked bullets re-mask one-to-one *)
  check string "idempotent" "•••" (bullets "•••")

let test_secure_byte_of_masked () =
  let s = "hunter2" in
  check int "start" 0 (Lui_paint.secure_byte_of_masked s 0);
  check int "second char" 1 (Lui_paint.secure_byte_of_masked s 3);
  check int "end" 7 (Lui_paint.secure_byte_of_masked s 21);
  (* a masked offset past the end clamps to the text's end *)
  check int "clamp" 7 (Lui_paint.secure_byte_of_masked s 300);
  (* multibyte: "éx" is 2 graphemes, 4 bytes *)
  let m = "e\xcc\x81x" in
  check int "past composed" 3 (Lui_paint.secure_byte_of_masked m 3);
  check int "end composed" 4 (Lui_paint.secure_byte_of_masked m 6)

(* ---------- coverage ---------- *)

let test_coverage_table () =
  let names =
    List.map Lui_wire_schema.property_name Lui_wire_schema.all_properties
  in
  let missing =
    List.filter
      (fun n -> not (List.mem_assoc n Lui_paint.prop_coverage))
      names
  in
  check bool "all props classified" true (missing = [])

(* ---------- spatial index ---------- *)

(* Build an index over the same rects a layout-map hook hands the
   walk — integral rects so [rect_snap] is the identity. *)
let spatial_of store f =
  Lui_spatial.build Lui_paint.spatial_env store
    ~rect_of:(fun id -> f id)

let ops_of s = (s.ops, s.glyphs, s.wide)

let test_spatial_negative_bounds () =
  let t = store () in
  apply t [CreateNode (1, Column); CreateNode (2, Column); InsertChild (1,2,0)];
  let idx = spatial_of t (function
    | 1 -> rect (-100.) (-100.) 10. 10.
    | _ -> rect (-80.) (-80.) 20. 20.) in
  let root = Option.get (Lui_spatial.info idx 1) in
  check bool "Negative subtree bounds must not grow to the coordinate origin"
    true (root.b=rect (-100.) (-100.) 40. 40.);
  check bool "Fully scrolled-off subtrees must not enter the origin viewport"
    false (Lui_spatial.keep idx ~clip:None ~esc:false
      (Lui_spatial.Region (rect 0. 0. 100. 100.)) 1)

let test_spatial_build_allocation () =
  let t = store () in
  for id=1 to 1000 do
    Lui_store.apply_op t (CreateNode (id, Column));
    if id>1 then Lui_store.apply_op t (InsertChild (id-1,id,0))
  done;
  let bounds = rect 10. 20. 100. 80. in
  let env = {Lui_spatial.shown=(fun _ _ -> true); promotes=(fun _ _ -> false);
    ordered=Lui_store.children} in
  let build () = Lui_spatial.build env t ~rect_of:(fun _ -> bounds) in
  ignore (build ());
  let before = Gc.allocated_bytes () in
  let idx = build () in
  let allocated = Gc.allocated_bytes () -. before in
  check bool "Every subtree must retain its complete bounds" true
    ((Option.get (Lui_spatial.info idx 1)).b=bounds
     && (Option.get (Lui_spatial.info idx 1000)).b=bounds);
  Printf.printf "1000-node spatial snapshot allocated %.0f bytes\n%!" allocated;
  check bool "Spatial builds must not allocate mutable bounds and tuples for every node"
    true (allocated <= 150000.)

let test_spatial_paint_equiv () =
  (* Everything the cull must respect at once: a scroll clip with
     off-clip children, a promoted popup inside a fully offscreen
     parent, a hidden subtree, a display:contents wrapper, a zero-area
     spacer and z-reordered siblings. *)
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Column);
      CreateNode (2, Scroll);
      CreateNode (3, Column); CreateNode (4, Column);
      CreateNode (5, Popover);
      CreateNode (6, Column); CreateNode (7, Spacer);
      CreateNode (8, Column); CreateNode (9, Column);
      CreateNode (10, Column); CreateNode (11, Column);
      SetProp (2, BackgroundValue, StringValue "#101010");
      SetProp (3, BackgroundValue, StringValue "#ff0000");
      SetProp (4, BackgroundValue, StringValue "#00ff00");
      SetProp (5, BackgroundValue, StringValue "#0000ff");
      SetProp (6, Visible, BoolValue false);
      SetProp (6, BackgroundValue, StringValue "#ffffff");
      SetProp (8, DisplayValue, StringValue "contents");
      SetProp (9, BackgroundValue, StringValue "#ffff00");
      SetProp (10, ZIndex, IntValue 2);
      SetProp (10, BackgroundValue, StringValue "#00ffff");
      SetProp (11, ZIndex, IntValue 1);
      SetProp (11, BackgroundValue, StringValue "#ff00ff");
      InsertChild (1, 2, 0);
      InsertChild (2, 3, 0); InsertChild (2, 4, 1);
      InsertChild (4, 5, 0);
      InsertChild (1, 6, 1); InsertChild (1, 7, 2);
      InsertChild (1, 8, 3); InsertChild (8, 9, 0);
      InsertChild (1, 10, 4); InsertChild (1, 11, 5) ];
  let rects = function
    | 1 -> rect 0. 0. 200. 200.
    | 2 -> rect 0. 0. 200. 100.
    | 3 -> rect 0. 0. 200. 20.
    | 4 -> rect 0. 300. 200. 20.   (* fully offscreen + off-clip *)
    | 5 -> rect 10. 50. 60. 30.    (* promoted popup back onscreen *)
    | 6 -> rect 0. 100. 200. 50.
    | 7 -> rect 0. 150. 0. 0.
    | 8 -> rect 0. 160. 200. 40.
    | 9 -> rect 0. 160. 200. 40.
    | 10 -> rect 0. 20. 100. 100.
    | 11 -> rect 50. 20. 100. 100.
    | _ -> rect 0. 0. 0. 0.
  in
  let layout = layout_map rects in
  let idx = spatial_of t rects in
  let a = paint_with (hooks ~layout ()) t () in
  let b = paint_with (hooks ~layout ()) t ~spatial:idx () in
  check bool "indexed paint emits identical scene" true
    (ops_of a = ops_of b)

let test_spatial_visit_bound () =
  (* A 300-row column under a 100px viewport: the interval index must
     visit only the band, not every mounted row. *)
  let t = store () in
  let ops = ref [ Lui_protocol.InsertChild (1, 2, 0);
                  CreateNode (2, Column); CreateNode (1, Root) ] in
  for i = 0 to 299 do
    ops :=
      InsertChild (2, 10 + i, i)
      :: CreateNode (10 + i, ViewThatFits)
      :: !ops
  done;
  apply t (List.rev !ops);
  let rects = function
    | 1 -> rect 0. 0. 200. 100.
    | 2 -> rect 0. 0. 200. 6000.
    | id -> rect 0. (float_of_int (id - 10) *. 20.) 200. 20.
  in
  let idx = spatial_of t rects in
  let count ?spatial () =
    let n = ref 0 in
    Lui_paint.walk ~scale:1. ~viewport:(rect 0. 0. 200. 100.) t
      ~layout:(layout_map rects)
      ~enter:(fun () _ -> incr n;
             { Lui_paint.b_emit = false; b_down = true; b_ctx = () })
      ~ghost_enter:(fun () _ _ -> ())
      ~leave:(fun _ _ -> ())
      ?spatial:(Option.map
                  (fun i -> (i, Lui_spatial.Region (rect 0. 0. 200. 100.)))
                  spatial)
      ();
    !n
  in
  let full = count () and pruned = count ~spatial:idx () in
  check int "unindexed visits everything" 302 full;
  check bool "indexed visits the band only" true (pruned <= 12)

let test_spatial_degenerate_kept () =
  (* A zero-area child inside a wide parent must still run its
     emission path — the index keeps zero-bound subtrees reachable
     for region queries. *)
  let t = store () in
  let ops =
    ref [ Lui_protocol.InsertChild (1, 2, 0);
          CreateNode (2, Column); CreateNode (1, Root) ]
  in
  for i = 0 to 39 do
    ops :=
      InsertChild (2, 10 + i, i)
      :: CreateNode (10 + i, ViewThatFits)
      :: SetProp (10 + i, BackgroundValue, StringValue "#ff0000")
      :: !ops
  done;
  (* one zero-area box at a scrolled-off position *)
  ops :=
    InsertChild (2, 500, 40)
    :: CreateNode (500, Column)
    :: SetProp (500, BackgroundValue, StringValue "#00ff00")
    :: !ops;
  apply t (List.rev !ops);
  let rects = function
    | 1 -> rect 0. 0. 200. 200.
    | 2 -> rect 0. 0. 200. 2000.
    | 500 -> rect 0. 5000. 0. 0.
    | id -> rect 0. (float_of_int (id - 10) *. 40.) 200. 40.
  in
  let idx = spatial_of t rects in
  let a = paint_with (hooks ~layout:(layout_map rects) ()) t () in
  let b =
    paint_with (hooks ~layout:(layout_map rects) ()) t ~spatial:idx ()
  in
  check bool "degenerate ops preserved" true (ops_of a = ops_of b)


(* A labeled menu-item with an icon prop paints its glyph exactly once,
   in the fixed leading slot (x+8). The labeled side-slot path used to
   paint a second copy beside it. *)
let test_menu_item_single_icon () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, MenuItem);
      SetProp (1, InlineIconName, StringValue "settings");
      SetProp (1, TextValue, StringValue "Settings") ];
  let img = Lui_scene.new_image ~w:4 ~h:4 (Bytes.make 64 '\255') in
  let h =
    { (hooks ~layout:(fun _ ->
          Lui_paint.placement_of_rect (rect 0. 0. 200. 32.)) ())
      with Lui_paint.image_of = (fun id -> if id = 1 then Some img else None);
      image_in = (fun id _ -> if id = 1 then Some img else None) }
  in
  let s = paint_with h t () in
  let images =
    List.filter_map (function Image i -> Some i | _ -> None) s.ops
  in
  check int "one icon image" 1 (List.length images);
  match images with
  | [ i ] ->
    check (float 0.01) "leading slot x" 8. i.irect2.x;
    apply t [CreateNode (2, Kbd); SetProp (2, TextValue, StringValue "K"); InsertChild (1, 2, 0)];
    let images = List.filter_map (function Image i -> Some i | _ -> None) (paint_with h t ()).ops in
    check int "shortcut children preserve the menu icon" 1 (List.length images)
  | _ -> ()

let test_submenu_row () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, DropdownMenu);
      CreateNode (2, MenuTrigger);
      SetProp (2, TextValue, StringValue "Align");
      CreateNode (3, DropdownMenu);
      InsertChild (2, 3, 0); InsertChild (1, 2, 0) ];
  let placement = Lui_paint.text_placement_of t 2 in
  check bool "left aligned" true (placement.tp_align = Lui_paint.Ta_start);
  check (float 0.01) "label inset" 8. placement.tp_pad_left;
  check bool "room for disclosure" true (placement.tp_pad_right >= 24.);
  let leading = new_image ~w:4 ~h:4 (Bytes.make 64 '\255') in
  let h = { (hooks ()) with hidden = ((=) 3);
            image_of = (fun id -> if id = 2 then Some leading else None) } in
  let glyphs () =
    List.filter_map (function Image i -> Some i.irect2.x | _ -> None)
      (paint_with h t ()).ops in
  check (list (float 0.01)) "trailing chevron" [76.] (glyphs ());
  apply t [SetProp (2, InlineIconName, StringValue "align")];
  check (list (float 0.01)) "icon and chevron" [8.; 76.] (glyphs ());
  let hovered = { h with state_of = (fun id ->
    { Lui_paint.state_neutral with hovered = id = 2 }) } in
  check bool "hover adds a highlight" true
    (List.length (paint_with hovered t ()).ops > List.length (paint_with h t ()).ops);
  apply t [SetProp (2, TextValue, StringValue "")];
  check (list (float 0.01)) "icon-only trigger stays centered" [41.] (glyphs ())

let test_menu_popover_trigger () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, Popover);
      CreateNode (2, MenuTrigger);
      SetProp (2, TextValue, StringValue "Group by");
      InsertChild (1, 2, 0) ];
  check bool "a plain popover retains its button" false (Lui_paint.menu_row t 2);
  apply t [SetProp (1, RoleValue, StringValue "menu")];
  check bool "a menu popover uses a submenu row" true (Lui_paint.menu_row t 2)

let test_menu_trigger_icon_opacity () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, MenuTrigger);
      SetProp (1, InlineIconName, StringValue "dots");
      SetProp (1, BackgroundValue, StringValue "transparent");
      SetProp (1, IconOpacity, FloatValue 0.4);
      SetProp (1, HoverIconOpacity, FloatValue 0.8);
      SetProp (1, PressedIconOpacity, FloatValue 1.);
      CreateNode (2, DropdownMenu);
      SetProp (2, BackgroundValue, StringValue "#fff");
      InsertChild (1, 2, 0) ];
  let image = Lui_scene.new_image ~w:4 ~h:4 (Bytes.make 64 '\255') in
  let render state ~opened =
    let h = { (hooks ()) with
      Lui_paint.state_of = (fun id -> if id = 1 then state else Lui_paint.state_neutral);
      hidden = (fun id -> id = 2 && not opened);
      image_of = (fun id -> if id = 1 then Some image else None) } in
    (paint_with h t ()).ops
  in
  let neutral = Lui_paint.state_neutral in
  List.iter
    (fun (label, state, opened, expected) ->
      let ops = render state ~opened in
      let alphas = List.filter_map (function Image i -> Some i.iopacity | _ -> None) ops in
      check (list (float 0.001)) label [expected] alphas;
      if opened then
        check bool "popup retains an opaque fill" true
          (List.exists (function Fill f -> f.fopacity = 1. && f.fcolor = color 255 255 255 255
            | _ -> false) ops))
    [ ("resting", neutral, false, 0.4);
      ("hovered", {neutral with hovered = true}, false, 0.8);
      ("pressed", {neutral with hovered = true; pressed = true}, false, 1.);
      ("keyboard focus", {neutral with focused = true; focus_visible = true}, false, 1.);
      ("open popup", neutral, true, 1.) ];
  apply t [ SetProp (1, IconOpacity, FloatValue 0.) ];
  let check_hidden_icon label =
    check bool label false
      (List.exists (function Image _ -> true | _ -> false)
         (render neutral ~opened:false))
  in
  check_hidden_icon "zero opacity omits an icon-only glyph";
  apply t [ SetProp (1, TextValue, StringValue "Open menu") ];
  check_hidden_icon "zero opacity omits a labeled glyph"

(* The icon prop's glyph is content, not chrome — a state background
   (hover-background, here painted through box_ops) must not cover it.
   Regression: it used to paint inside default_chrome, under the hover
   fill, so every hovered menu icon disappeared. *)
let test_menu_item_icon_above_state_background () =
  let t = store () in
  apply t
    [ Lui_protocol.CreateNode (1, MenuItem);
      SetProp (1, InlineIconName, StringValue "settings");
      SetProp (1, TextValue, StringValue "Settings");
      SetProp (1, HoverBackground, StringValue "#eeeeee") ];
  let img = Lui_scene.new_image ~w:4 ~h:4 (Bytes.make 64 '\255') in
  let h =
    { (hooks ~layout:(fun _ ->
          Lui_paint.placement_of_rect (rect 0. 0. 200. 32.)) ())
      with Lui_paint.image_of = (fun id -> if id = 1 then Some img else None);
      image_in = (fun id _ -> if id = 1 then Some img else None);
      state_of = (fun id ->
        if id = 1 then { Lui_paint.state_neutral with hovered = true }
        else Lui_paint.state_neutral) }
  in
  let ops = (paint_with h t ()).ops in
  let covers (outer : rect) (inner : rect) =
    outer.x <= inner.x && outer.y <= inner.y
    && outer.x +. outer.w >= inner.x +. inner.w
    && outer.y +. outer.h >= inner.y +. inner.h
  in
  let images =
    List.filter_map
      (fun (i, op) -> match op with Image img -> Some (i, img) | _ -> None)
      (List.mapi (fun i op -> (i, op)) ops)
  in
  check int "one icon image" 1 (List.length images);
  match images with
  | [ (icon_i, icon) ] ->
    List.iter
      (fun (i, op) ->
        match op with
        | Fill f when covers f.frect icon.irect2 ->
            check bool "covering fills precede the menu-item icon" true
              (i < icon_i)
        | _ -> ())
      (List.mapi (fun i op -> (i, op)) ops)
  | _ -> ()

let test_menu_selection_indicator () =
  List.iter
    (fun scale ->
      let t = store () in
      apply t
        [
          Lui_protocol.CreateNode (1, MenuItem);
          SetProp (1, TextValue, StringValue "English");
          SetProp (1, Selected, BoolValue true);
        ];
      let r =
        rect (20. *. scale) (10. *. scale) (200. *. scale) (32. *. scale)
      in
      let h = hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) () in
      let images scene =
        List.filter_map (function Image i -> Some i | _ -> None) scene.ops
      in
      let selected = images (paint_with h t ~width:500 ~height:100 ~scale ()) in
      check int "selected menu row paints one check" 1 (List.length selected);
      let mark = List.hd selected in
      check bool "check contains ink" true
        (Bytes.exists (fun byte -> byte <> '\000') mark.iimage.ipix);
      let repeated =
        List.hd (images (paint_with h t ~width:500 ~height:100 ~scale ()))
      in
      check bool "unchanged rows reuse the check bitmap" true
        (mark.iimage == repeated.iimage);
      check bool "selection check occupies the trailing sixteen-point slot" true
        (mark.irect2
        = rect (196. *. scale) (18. *. scale) (16. *. scale) (16. *. scale));
      let tp = Lui_paint.text_placement_of t 1 in
      check (float 0.01) "selection reserves label space" 32. tp.tp_pad_right;
      apply t [ SetProp (1, Selected, BoolValue false) ];
      check int "unchecked menu row hides its check" 0
        (List.length (images (paint_with h t ~width:500 ~height:100 ~scale ())));
      let tp = Lui_paint.text_placement_of t 1 in
      check (float 0.01) "unchecked options preserve alignment" 32.
        tp.tp_pad_right;
      apply t [ RemoveProp (1, Selected) ];
      check (float 0.01) "ordinary actions need no selection slot" 8.
        (Lui_paint.text_placement_of t 1).tp_pad_right)
    [ 1.; 2. ]

let test_empty_editable_text_hook () =
  List.iter
    (fun kind ->
      List.iter
        (fun focused ->
          let t = store () in
          apply t [ Lui_protocol.CreateNode (1, kind) ];
          let calls = ref [] in
          let h =
            {
              (hooks ()) with
              Lui_paint.state_of =
                (fun _ -> { Lui_paint.state_neutral with focused });
              text_ops =
                (fun _ _ _ value ->
                  calls := value :: !calls;
                  []);
            }
          in
          ignore (paint_with h t ());
          let editable = kind <> Lui_protocol.Button in
          check (list string)
            "focused empty editors still paint their text overlay"
            (if editable && focused then [ "" ] else [])
            !calls)
        [ false; true ])
    [
      Lui_protocol.TextField;
      SecureField;
      Input;
      SearchField;
      Textarea;
      Combobox;
      Button;
    ]

let test_text_border_insets () =
  List.iter
    (fun kind ->
      let t = store () in
      apply t
        [
          CreateNode (1, kind);
          SetProp (1, PaddingHorizontal, IntValue 12);
          SetProp (1, PaddingVertical, IntValue 8);
        ];
      List.iter
        (fun (border, (top, right, bottom, left)) ->
          apply t [ SetProp (1, BorderWidth, StringValue border) ];
          let paint = Lui_paint.text_placement_of t 1
          and measured = Lui_paint.text_measure_placement_of t 1 in
          List.iter
            (fun (label, expected, actual) ->
              check (float 0.01) label expected actual)
            [
              ( "text begins inside the left border",
                12. +. left,
                paint.tp_pad_left );
              ( "text stops inside the right border",
                12. +. right,
                paint.tp_pad_right );
              ("text begins inside the top border", 8. +. top, paint.tp_pad_top);
              ( "text stops inside the bottom border",
                8. +. bottom,
                paint.tp_pad_bottom );
              ( "flex owns horizontal border and padding measurement",
                0.,
                measured.tp_pad_left );
              ( "flex owns vertical border and padding measurement",
                0.,
                measured.tp_pad_top );
            ])
        [
          ("0", (0., 0., 0., 0.));
          ("1", (1., 1., 1., 1.));
          ("1 2 3 4", (1., 2., 3., 4.));
          ("0", (0., 0., 0., 0.));
        ])
    [
      Button;
      TextField;
      SecureField;
      Input;
      SearchField;
      Textarea;
      Select;
      Combobox;
      MenuItem;
      Text;
    ]

let test_menu_measure_padding () =
  let t = store () in
  apply t [CreateNode (1, MenuItem); SetProp (1, TextValue, StringValue "English");
    SetProp (1, Selected, BoolValue true); SetProp (1, SelectionPlacementValue, StringValue "leading");
    SetProp (1, PaddingHorizontal, IntValue 8); SetProp (1, PaddingVertical, IntValue 6)];
  let painted = Lui_paint.text_placement_of t 1 in
  let measured = Lui_paint.text_measure_placement_of t 1 in
  check (float 0.01) "paint includes the outer padding" 6. painted.tp_pad_top;
  check (float 0.01) "measurement leaves vertical padding to flex" 0. measured.tp_pad_top;
  check (float 0.01) "measurement retains only the selection slot" 24. measured.tp_pad_left;
  check (float 0.01) "measurement leaves trailing padding to flex" 0. measured.tp_pad_right

let test_menu_selection_placement () =
  let property =
    List.find_opt
      (fun p -> Lui_wire_schema.property_name p = "selection-placement")
      Lui_wire_schema.all_properties
  in
  check bool "selection placement has a typed wire property" true
    (Option.is_some property);
  let property = Option.get property in
  List.iter
    (fun scale ->
      let t = store () in
      apply t
        [
          Lui_protocol.CreateNode (1, MenuItem);
          SetProp (1, TextValue, StringValue "English");
          SetProp (1, Selected, BoolValue true);
          SetProp (1, property, StringValue "leading");
          SetProp (1, PaddingHorizontal, IntValue 12);
          SetProp (1, Gap, IntValue 4);
        ];
      let r =
        rect (20. *. scale) (10. *. scale) (200. *. scale) (32. *. scale)
      in
      let h = hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) () in
      let images scene =
        List.filter_map (function Image i -> Some i | _ -> None) scene.ops
      in
      let first =
        List.hd (images (paint_with h t ~width:500 ~height:100 ~scale ()))
      in
      check bool "leading selection honors typed padding" true
        (first.irect2
        = rect (32. *. scale) (18. *. scale) (16. *. scale) (16. *. scale));
      let tp = Lui_paint.text_placement_of t 1 in
      check (float 0.01) "leading check and gap reserve label space" 32.
        tp.tp_pad_left;
      check (float 0.01) "leading check leaves trailing padding intact" 12.
        tp.tp_pad_right;
      apply t [ SetProp (1, Enabled, BoolValue false) ];
      let disabled =
        List.hd (images (paint_with h t ~width:500 ~height:100 ~scale ()))
      in
      check bool "disabled check follows row opacity" true
        (disabled.iopacity > 0. && disabled.iopacity < first.iopacity);
      apply t [ SetProp (1, property, StringValue "trailing") ];
      check (float 0.01) "placement changes update trailing label space" 32.
        (Lui_paint.text_placement_of t 1).tp_pad_right)
    [ 1.; 2. ]

let test_control_single_icon () =
  List.iter
    (fun kind ->
      List.iter
        (fun scale ->
          List.iter
            (fun label ->
              List.iter
                (fun placement ->
                  let t = store () in
                  apply t
                    ([
                       Lui_protocol.CreateNode (1, kind);
                       SetProp (1, InlineIconName, StringValue "keyboard");
                       SetProp (1, IconPlacementValue, StringValue placement);
                     ]
                    @
                    match label with
                    | None -> []
                    | Some value ->
                        [ SetProp (1, TextValue, StringValue value) ]);
                  let image = new_image ~w:4 ~h:4 (Bytes.make 64 '\255') in
                  let label_rect = ref None in
                  let r =
                    rect (20. *. scale) (10. *. scale) (240. *. scale)
                      (40. *. scale)
                  in
                  let h =
                    {
                      (hooks
                         ~layout:(fun _ -> Lui_paint.placement_of_rect r)
                         ())
                      with
                      Lui_paint.image_of = (fun _ -> Some image);
                      image_in = (fun _ _ -> Some image);
                      text_ops =
                        (fun _ region _ _ ->
                          label_rect := Some region;
                          []);
                    }
                  in
                  let painted =
                    paint_with h t ~width:600 ~height:160 ~scale ()
                  in
                  let images =
                    List.filter_map
                      (function Image value -> Some value | _ -> None)
                      painted.ops
                  in
                  check int "a control paints its icon once" 1
                    (List.length images);
                  let slot = (List.hd images).irect2 in
                  match label with
                  | Some value when value <> "" ->
                      let ink = Option.get !label_rect in
                      let pad =
                        (Lui_paint.text_placement_of t 1).tp_pad_left *. scale
                      in
                      check bool "the label leaves the icon slot clear" true
                        (if placement = "trailing" then
                           ink.x +. ink.w -. pad <= slot.x
                         else ink.x +. pad >= slot.x +. slot.w)
                  | _ ->
                      check bool "icon-only controls use whole device pixels" true
                        (slot = rect_snap slot && slot.w = slot.h);
                      check bool "an icon-only control stays centered" true
                        (abs_float
                           (slot.x +. (slot.w /. 2.) -. (r.x +. (r.w /. 2.)))
                        <= 0.5))
                [ "leading"; "trailing" ])
            [ None; Some ""; Some "Search by keys" ])
        [ 1.; 1.25; 2. ])
    [ Lui_protocol.Button; ToggleButton; Toggle; MenuTrigger ]

let test_form_text_insets () =
  List.iter
    (fun kind ->
      let t = store () in
      apply t [ Lui_protocol.CreateNode (1, kind) ];
      let check_insets label left right top bottom placement =
        check (float 0.001) (label ^ " left") left
          placement.Lui_paint.tp_pad_left;
        check (float 0.001) (label ^ " right") right placement.tp_pad_right;
        check (float 0.001) (label ^ " top") top placement.tp_pad_top;
        check (float 0.001) (label ^ " bottom") bottom placement.tp_pad_bottom
      in
      check_insets "Web default paint insets" 12. 12. 8. 8.
        (Lui_paint.text_placement_of t 1);
      check_insets "intrinsic measure includes implicit insets" 12. 12. 8. 8.
        (Lui_paint.text_measure_placement_of t 1);
      apply t
        [
          SetProp (1, PaddingHorizontal, IntValue 0);
          SetProp (1, PaddingTop, IntValue 3);
        ];
      check_insets "authored edges override only their axes" 0. 0. 3. 8.
        (Lui_paint.text_placement_of t 1);
      check_insets "flex owns explicit edges exactly once" 0. 0. 0. 8.
        (Lui_paint.text_measure_placement_of t 1);
      apply t [ RemoveProp (1, PaddingHorizontal); RemoveProp (1, PaddingTop) ];
      check_insets "removing overrides restores Web defaults" 12. 12. 8. 8.
        (Lui_paint.text_placement_of t 1))
    [
      Lui_protocol.TextField;
      SecureField;
      Input;
      SearchField;
      Textarea;
      Select;
      Combobox;
    ]

let test_text_edge_placement () =
  let t = store () in
  apply t
    [
      Lui_protocol.CreateNode (1, SearchField);
      SetProp (1, PaddingHorizontal, IntValue 10);
      SetProp (1, PaddingVertical, IntValue 6);
      SetProp (1, PaddingLeft, IntValue 28);
      SetProp (1, PaddingRight, IntValue 8);
      SetProp (1, PaddingTop, IntValue 3);
      SetProp (1, PaddingBottom, IntValue 9);
    ];
  let placement = Lui_paint.text_placement_of t 1 in
  check (float 0.001) "text starts at its left edge inset" 28.
    placement.tp_pad_left;
  check (float 0.001) "text starts at its top edge inset" 3.
    placement.tp_pad_top

let test_choice_chrome_alignment () =
  List.iter
    (fun kind ->
      List.iter
        (fun scale ->
          List.iter
            (fun (alignment, offset) ->
              let t = store () in
              apply t
                [
                  Lui_protocol.CreateNode (1, kind);
                  SetProp (1, MainAlignment, StringValue alignment);
                ];
              let r =
                rect (10. *. scale) (20. *. scale) (32. *. scale) (32. *. scale)
              in
              let s =
                paint_with
                  (hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) ())
                  t ~scale ()
              in
              let chrome =
                List.find_map
                  (function
                    | Fill f
                      when abs_float (f.frect.w -. (16. *. scale)) < 0.01
                           && abs_float (f.frect.h -. (16. *. scale)) < 0.01 ->
                        Some f.frect
                    | _ -> None)
                  s.ops
                |> Option.get
              in
              check (float 0.01) "choice chrome follows main alignment"
                ((10. +. offset) *. scale)
                chrome.x;
              check (float 0.01) "choice chrome stays vertically centered"
                (28. *. scale) chrome.y)
            [ ("start", 0.); ("center", 8.); ("end", 16.) ])
        [ 1.; 2. ])
    [ Lui_protocol.Checkbox; Lui_protocol.Radio ]

let test_toolbar_explicit_chrome () =
  let open Lui_protocol in
  let props =
    [
      (HeightValue, IntValue 32);
      (PaddingValue, IntValue 0);
      (BackgroundValue, StringValue "#ffffff");
      (BorderWidth, IntValue 0);
      (CornerRadius, IntValue 0);
    ]
  in
  List.iter
    (fun (prop, _) ->
      check bool
        ("toolbar admits " ^ Lui_wire_schema.property_name prop)
        true
        (property_supported Toolbar prop))
    props;
  List.iter
    (fun scale ->
      let t = store () in
      apply t
        ([
           CreateNode (1, Toolbar);
           SetProp (1, AccessibilityLabel, StringValue "Actions");
         ]
        @ List.map (fun (prop, value) -> SetProp (1, prop, value)) props);
      let r = rect 0. 0. (200. *. scale) (32. *. scale) in
      let s =
        paint_with
          (hooks ~layout:(fun _ -> Lui_paint.placement_of_rect r) ())
          t ~scale ()
      in
      check bool
        "an explicitly borderless toolbar must not paint a default divider"
        false
        (List.exists
           (function
             | Fill f -> f.frect.h <= 2. *. scale && f.fopacity > 0.
             | _ -> false)
           s.ops))
    [ 1.; 2. ]

let () =
  run "lui_paint"
    [ ("color",
       [ test_case "form control chrome" `Quick test_form_control_chrome;
         test_case "toolbar explicit chrome" `Quick test_toolbar_explicit_chrome;
         test_case "choice chrome alignment" `Quick test_choice_chrome_alignment;
         test_case "hex" `Quick test_hex;
         test_case "select indicator" `Quick test_select_indicator;
         test_case "button icon gap" `Quick test_button_icon_gap;
         test_case "icon opacity" `Quick test_icon_opacity;
         test_case "image fill crop" `Quick test_image_fill_crop;
         test_case "image alt fallback paint" `Quick test_image_alt_fallback_paint;
         test_case "edges" `Quick test_edges ]);
      ("ops",
       [ test_case "fill" `Quick test_fill_op;
         test_case "order" `Quick test_children_order;
         test_case "invisible" `Quick test_invisible;
         test_case "clip" `Quick test_clip ]);
      ("fills",
       [ test_case "gradient" `Quick test_gradient;
         test_case "gradient variants" `Quick test_gradient_variants;
         test_case "dashed border" `Quick test_dashed_border;
         test_case "per-edge borders" `Quick test_per_edge_borders;
         test_case "per-edge colors" `Quick test_per_edge_border_colors;
         test_case "hover border colors" `Quick test_hover_border_colors ]);
      ("shadows",
       [ test_case "scroll surface clip" `Quick test_scroll_surface_shadow_clip;
         test_case "parse" `Quick test_shadow_parse;
         test_case "op" `Quick test_shadow_op;
         test_case "inset op" `Quick test_inset_shadow_op ]);
      ("state",
       [ test_case "hover bg" `Quick test_state_background;
         test_case "hover foreground inheritance" `Quick test_hover_foreground;
         test_case "precedence" `Quick test_state_precedence;
         test_case "submenu row" `Quick test_submenu_row;
         test_case "menu popover trigger" `Quick test_menu_popover_trigger;
         test_case "menu trigger icon opacity" `Quick test_menu_trigger_icon_opacity;
         test_case "selected+hover" `Quick test_selected_shadow;
         test_case "disabled opacity" `Quick test_disabled_opacity ]);
      ("compositing",
       [ test_case "opacity multiply" `Quick test_opacity_multiply;
         test_case "viewport cull" `Quick test_viewport_cull;
         test_case "z-index" `Quick test_zindex;
         test_case "display contents" `Quick test_display_contents;
         test_case "mounted range" `Quick test_mounted_range;
         test_case "cull: escaped child" `Quick test_cull_escape_child;
         test_case "cull: fixed descendant" `Quick test_cull_escape_fixed;
         test_case "cull: promoted popup" `Quick test_cull_escape_popup;
         test_case "cull: dead clip" `Quick test_cull_dead_clip;
         test_case "cull: popup escapes dead clip" `Quick
           test_cull_dead_clip_popup;
         test_case "modal scrim escapes card overflow" `Quick
           test_modal_scrim_escapes_card_overflow;
         test_case "popover overflow clip parity" `Quick
           test_popover_overflow_clip_parity ]);
      ("placement",
       [ test_case "absolute" `Quick test_position_absolute;
         test_case "relative" `Quick test_position_relative;
         test_case "popup xy" `Quick test_popup_xy;
         test_case "layout override" `Quick test_layout_override ]);
      ("kinds",
       [ test_case "empty editable hook" `Quick test_empty_editable_text_hook;
         test_case "text border insets" `Quick test_text_border_insets;
         test_case "table hover requires interaction" `Quick test_table_hover_requires_interaction;
         test_case "link theme" `Quick test_link_theme;
         test_case "divider" `Quick test_divider;
         test_case "spacer" `Quick test_spacer;
         test_case "paint fill vector" `Quick test_paint_fill_vector;
         test_case "paint stroke and cubic" `Quick test_paint_stroke_and_cubic;
         test_case "paint round cap bounds" `Quick test_paint_round_cap_bounds;
         test_case "progress" `Quick test_progress;
         test_case "checkbox" `Quick test_checkbox;
         test_case "checkbox unchecked" `Quick test_checkbox_unchecked;
         test_case "checkbox primary palette" `Quick test_checkbox_primary_palette;
         test_case "checkbox indicator borders" `Quick test_checkbox_indicator_borders;
         test_case "choice label gap" `Quick test_choice_label_gap;
         test_case "choice label opacity" `Quick test_choice_label_opacity;
         test_case "choice focus bounds" `Quick test_choice_focus_bounds;
         test_case "switch" `Quick test_switch;
         test_case "switch typed chrome" `Quick test_switch_typed_chrome;
         test_case "radio" `Quick test_radio;
         test_case "spinner" `Quick test_spinner;
         test_case "slider" `Quick test_slider;
         test_case "scrollbar" `Quick test_scrollbar;
         test_case "extension" `Quick test_extension;
         test_case "registered extension decoration" `Quick
           test_registered_extension_box_decoration;
         test_case "menu item single icon" `Quick test_menu_item_single_icon;
         test_case "menu item icon above state background" `Quick
           test_menu_item_icon_above_state_background;
         test_case "menu selection indicator" `Quick test_menu_selection_indicator;
         test_case "menu selection placement" `Quick test_menu_selection_placement;
         test_case "menu measure padding" `Quick test_menu_measure_padding;
         test_case "control single icon" `Quick test_control_single_icon;
         test_case "text edge placement" `Quick test_text_edge_placement;
         test_case "form text insets" `Quick test_form_text_insets ]);
      ("secure",
       [ test_case "masked paint" `Quick test_secure_masked;
         test_case "mask per grapheme" `Quick test_secure_masked_graphemes;
         test_case "placeholder unmasked" `Quick test_secure_placeholder_unmasked;
         test_case "mask units" `Quick test_secure_mask_units;
         test_case "masked offset map" `Quick test_secure_byte_of_masked ]);
      ("spatial",
       [ test_case "negative bounds" `Quick test_spatial_negative_bounds;
         test_case "build allocation" `Quick test_spatial_build_allocation;
         test_case "paint equivalence" `Quick test_spatial_paint_equiv;
         test_case "visit bound" `Quick test_spatial_visit_bound;
         test_case "degenerate kept" `Quick test_spatial_degenerate_kept ]);
      ("coverage",
       [ test_case "all props" `Quick test_coverage_table ]) ]
