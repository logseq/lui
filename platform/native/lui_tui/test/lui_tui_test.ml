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
    List.iter key [Tab; Tab; Paste "a\r\nb"];
    equal "textarea" "a\nb" (A.model app).notes;
    List.iter key [Escape; Tab; Enter];
    equal "reactive row"
      "Todos\nWhat needs to be done? [Add]\na\nb\n[x] éx [Undo] [Up] [Delete]\n0 remaining / 1 total"
      (snapshot t);
    List.iter key [Tab; Tab; Enter];
    Alcotest.(check int) "remove" 0 (List.length (A.model app).items));
  equal "disposed" "" (snapshot t)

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

let () =
  let case name f = Alcotest.test_case name `Quick f in
  Alcotest.run "lui.tui" ["host", [
    case "decoder" decode;
    case "todos" todos;
    case "focus and editing" controls;
    case "patches and resize" patches;
  ]]
