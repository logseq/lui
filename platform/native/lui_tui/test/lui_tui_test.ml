open Lui_tui
module A = Lui_app

let equal = Alcotest.(check string)

let decode () =
  let d = Decoder.create () in
  let feed = Decoder.feed d in
  let bytes = "中\027[Z\027[A\027[3~\003\027[200~a\r\n\027[A\003\027[201~\027" in
  let keys = String.to_seq bytes |> Seq.flat_map (fun c ->
    List.to_seq (feed (String.make 1 c))) |> List.of_seq in
  Alcotest.(check bool) "fragmented keys" true
    (keys = [Text "中"; Backtab; Up; Delete; Ctrl 'c'; Paste "a\r\n\027[A\003"]);
  Alcotest.(check bool) "escape" true (Decoder.timeout d = [Escape]);
  Alcotest.(check bool) "interrupted CSI" true (feed "\027[1;\003" = [Ctrl 'c']);
  Alcotest.(check bool) "bad UTF-8" true (feed "\240a" = [Text "�"; Text "a"])

let with_app t app f =
  Fun.protect ~finally:(fun () -> ignore (A.dispose app)) (fun () ->
    assert (A.start app && A.flush app);
    f (handle t app))

let todos () =
  let t = create ~cols:50 ~rows:8 () in
  let app = A.create (backend t) Model.initial Model.update View.view in
  with_app t app (fun key ->
    equal "initial" "Todos\nWhat needs to be done? [Add]\nNotes\n0 remaining / 0 total"
      (snapshot t);
    List.iter key [Paste "中😀é"; Left; Backspace; Home; Delete; End; Text "x"];
    equal "graphemes" "éx" (A.model app).draft;
    key Enter;
    equal "submit" "" (A.model app).draft;
    List.iter key [Tab; Tab; Paste "a\tb\r\n"; Text "c"];
    equal "textarea" "a\tb\nc" (A.model app).notes;
    List.iter key [Escape; Tab; Enter];
    equal "reactive row"
      "Todos\nWhat needs to be done? [Add]\na b\nc\n[x] éx [Undo] [Up] [Delete]\n0 remaining / 1 total"
      (snapshot t);
    List.iter key [Tab; Tab; Enter];
    Alcotest.(check int) "remove" 0 (List.length (A.model app).items));
  equal "disposed" "" (snapshot t)

let full_line_newline () =
  List.iter (fun text ->
    let t = create ~cols:4 ~rows:4 () in
    let view _ _ send =
      Lui_elements.textarea ~text ~on_input:(fun s -> ignore (send s)) [] in
    let app = A.create (backend t) text (fun _ s -> s) view in
    with_app t app (fun key ->
      equal "at end" text (snapshot t);
      List.iter key [Left; Left];
      equal "before newline" text (snapshot t);
      key Right;
      equal "after newline" text (snapshot t)))
    ["abcd\nx"; "中中\nx"; "abc\nx"]

let controls () =
  let t = create ~cols:32 ~rows:2 () in
  let view _ _ send =
    let open Lui_elements in
    column [
      button ~text:"Skip" ~disabled:true ~on_press:(fun () -> assert false) [];
      checkbox ~text:"Flag" ~on_toggle:(fun b -> ignore (send b)) [];
      secure_field ~text:"secret" [];
      text_field ~read_only:true ~text:"locked" [];
    ] in
  let app = A.create (backend t) false (fun _ b -> b) view in
  with_app t app (fun key ->
    key (Text " ");
    Alcotest.(check bool) "toggle" true (A.model app);
    key Tab;
    equal "auto scroll" "[x] Flag\n••••••" (snapshot t);
    key Tab; key Backspace;
    equal "read only" "••••••\nlocked" (snapshot t);
    key Backtab; key Backspace;
    equal "password" "•••••\nlocked" (snapshot t))

let patches () =
  let open Lui_protocol in
  let t = create ~cols:4 ~rows:5 () in
  let apply generation ops = (backend t).apply_batch {generation;ops} in
  assert (apply 1 [CreateNode (1, Root); CreateNode (2, Text);
    SetProp (2, TextValue, StringValue "中😀é\027[2J"); InsertChild (1,2,0)]);
  equal "wide and escaped" "中😀\né[2J" (snapshot t);
  assert (not (apply 2 [SetProp (2, TextValue, StringValue "oops"); InsertChild (2,1,0)]));
  resize t ~cols:2 ~rows:5;
  equal "atomic, rewrap" "中\n😀\né[\n2J" (snapshot t);
  assert (apply 3 [SetProp (2, Visible, BoolValue false)]);
  equal "hidden" "" (snapshot t)

let navigation () =
  let t = create ~cols:20 ~rows:2 () in
  let view _ _ send =
    let open Lui_elements in
    column [
      button ~text:"First" ~on_press:(press send "first") [];
      button ~text:"Second" ~autofocus:true ~on_press:(press send "second")
        ~on_navigate:(function
          | Lui_event_payloads.Key k -> ignore (send k.key)
          | _ -> assert false) [];
      button ~text:"Third" ~on_press:(press send "third") [];
    ] in
  let app = A.create (backend t) "" (fun _ s -> s) view in
  with_app t app (fun key ->
    key Enter;
    equal "autofocus" "second" (A.model app);
    key Down;
    equal "navigation callback" "ArrowDown" (A.model app);
    key Escape; key Tab; key Enter;
    equal "resume tab order" "third" (A.model app);
    resize t ~cols:12 ~rows:1;
    equal "focus retained" "[Third]" (snapshot t);
    key Tab; key Enter;
    equal "wrap" "first" (A.model app))

let static_view () =
  let t = create ~cols:4 ~rows:2 () in
  let view _ _ _ = Lui_elements.text ~value:"ab中é👩‍💻!\nend" [] in
  let app = A.create (backend t) () (fun () () -> ()) view in
  with_app t app (fun key ->
    equal "full cells" "ab中\né👩‍💻!" (snapshot t);
    key Page_down;
    equal "scroll" "é👩‍💻!\nend" (snapshot t);
    key Up;
    equal "back" "ab中\né👩‍💻!" (snapshot t);
    resize t ~cols:1 ~rows:3;
    equal "one column" "a\nb\n�" (snapshot t))

let combobox_input () =
  let t = create ~cols:32 ~rows:5 () in
  let view _ _ send =
    let open Lui_elements in
    combobox ~placeholder:"Search" ~on_input:(fun s -> ignore (send s))
      ~on_press:(press send "open") ~on_submit:(press send "commit") [] in
  let app = A.create (backend t) "" (fun _ s -> s) view in
  with_app t app (fun key ->
    equal "placeholder" "Search" (snapshot t);
    key (Text "dev");
    equal "query" "dev" (A.model app);
    key Down;
    equal "open" "open" (A.model app);
    key Enter;
    equal "submit" "commit" (A.model app))

let radio_change () =
  let t = create ~cols:32 ~rows:5 () in
  let view _ _ send =
    let open Lui_elements in
    radio_group ~label:"Density" [radio ~text:"Compact" ~on_change:(press send true) []] in
  let app = A.create (backend t) false (fun _ b -> b) view in
  with_app t app (fun key ->
    key (Text " ");
    Alcotest.(check bool) "choose" true (A.model app))

let disclosures () =
  let t = create ~cols:32 ~rows:5 () in
  let view _ _ send =
    let open Lui_elements in
    column [
      accordion ~title:"Static" [text ~value:"Visible" []];
      accordion ~title:"Details" ~selected:true ~on_toggle:(fun b -> ignore (send b))
        [text ~value:"Inside" []];
      tree ~label:"Files" [tree_list_item ~role:`treeitem ~tree_level:1 ~text:"Documents" ~expanded:true
        ~on_toggle:(fun b -> ignore (send b)) []];
    ] in
  let app = A.create (backend t) [] (fun events b -> b :: events) view in
  with_app t app (fun key ->
    key Enter;
    equal "collapsed" "Static\nVisible\nDetails\nDocuments" (snapshot t);
    key Tab; key Enter;
    Alcotest.(check (list bool)) "close both" [false; false] (A.model app))

let clipping () =
  equal "no budget" "" (clip ~cols:0 "abc");
  equal "wide first" "" (clip ~cols:1 "中a");
  equal "one spare cell" "A" (clip ~cols:2 "A😀é");
  equal "exact fit" "A😀é" (clip ~cols:4 "A😀é中");
  equal "joined emoji" "👩‍💻" (clip ~cols:2 "👩‍💻x");
  equal "single line" "a b c" (clip ~cols:9 "a\r\nb\tc\027");
  equal "malformed UTF-8" "�x" (clip ~cols:2 "\255x")

let () =
  let case name f = Alcotest.test_case name `Quick f in
  Alcotest.run "lui.tui" ["host", [
    case "decoder" decode;
    case "todos" todos;
    case "caret at a hard break" full_line_newline;
    case "focus and editing" controls;
    case "patches and resize" patches;
    case "navigation callbacks and focus" navigation;
    case "cell wrapping and scrolling" static_view;
    case "combobox_input" combobox_input;
    case "radio_change" radio_change;
    case "disclosures" disclosures;
    case "single-line clipping" clipping;
  ]]
