let () =
  let terminal = Lui_tui.create ~cols:80 ~rows:24 () in
  let app = Lui_app.create (Lui_tui.backend terminal) Model.initial Model.update View.view in
  Fun.protect
    ~finally:(fun () -> ignore (Lui_app.dispose app))
    (fun () -> Lui_tui.run terminal app)
