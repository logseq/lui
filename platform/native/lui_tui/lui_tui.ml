include Input
module S = Lui_store
module P = Lui_protocol
module App = Lui_app

let clip = Cells.clip

type t = {
  store : S.t;
  mutable cols : int;
  mutable rows : int;
  mutable layout : Layout.t option;
  mutable focus : int option;
  mutable autofocus : int option;
  mutable last : int option;
  mutable editor : (int * int) option;
  mutable top : int;
  mutable dirty : bool;
  mutable stopped : bool;
}

let check cols rows =
  if cols <= 0 || rows <= 0 then invalid_arg "Lui_tui: non-positive viewport"

let create ~cols ~rows () =
  check cols rows;
  {store = S.create (); cols; rows; layout = None; focus = None; autofocus = None; last = None;
   editor = None; top = 0; dirty = true; stopped = false}

let invalidate t = t.layout <- None; t.dirty <- true
let stop t = t.stopped <- true
let size t = t.cols, t.rows
let resize t ~cols ~rows =
  check cols rows;
  t.cols <- cols;
  t.rows <- rows;
  invalidate t

let backend t =
  let apply_batch batch =
    try
      S.apply_batch t.store batch;
      ignore (S.drain_dirty t.store);
      if batch.P.ops <> [] then invalidate t;
      true
    with Invalid_argument _ -> false
  in
  { P.backend_profile = P.generic_profile (); apply_batch }

let set_focus t (target : Layout.target option) =
  let editor = match target with
    | Some {action = Edit; id; _} -> Some (id, String.length (Layout.value t.store id))
    | _ -> None in
  if t.editor <> editor then invalidate t;
  t.editor <- editor;
  t.focus <- Option.map (fun (item : Layout.target) -> item.id) target;
  Option.iter (fun id -> t.last <- Some id) t.focus;
  t.dirty <- true

let lookup layout focus =
  Option.bind focus (Hashtbl.find_opt layout.Layout.index)

let active layout focus =
  Option.map (Array.get layout.Layout.targets) (lookup layout focus)

let clamp top layout rows =
  max 0 (min top (Array.length layout.Layout.lines - rows))

let reveal t layout =
  let row = match layout.Layout.caret with
    | Some (row, _) -> Some row
    | None -> Option.map (fun (item : Layout.target) -> item.row) (active layout t.focus)
  in
  Option.iter (fun row -> t.top <- max (row - t.rows + 1) (min row t.top)) row;
  t.top <- clamp t.top layout t.rows

let layout t =
  match t.layout with
  | Some current -> current
  | None ->
      let build () = Layout.build t.store ~cols:t.cols ~editor:t.editor in
      let before = t.editor in
      let view = build () in
      let requested = view.autofocus <> None && view.autofocus <> t.autofocus in
      t.autofocus <- view.autofocus;
      (match active view t.focus with
       | _ when requested -> set_focus t (active view view.autofocus)
       | None when t.focus <> None || t.last = None || lookup view t.last = None ->
           let target = match active view view.autofocus with
             | Some _ as found -> found
             | None -> if Array.length view.targets = 0 then None else Some view.targets.(0)
           in
           set_focus t target
       | Some {action = Edit; id; _} ->
           let text = Layout.value t.store id in
           let offset = match t.editor with
             | Some (old, 0) when old = id -> 0
             | Some (old, i) when old = id -> Cells.boundary text (i - 1) ~forward:true
             | _ -> String.length text in
           t.editor <- Some (id, offset)
       | _ -> t.editor <- None);
      let view = if before = t.editor then view else build () in
      t.layout <- Some view;
      reveal t view;
      view

let snapshot t =
  let view = layout t in
  let b = Buffer.create 256 in
  for i = t.top to min (Array.length view.lines) (t.top + t.rows) - 1 do
    if i > t.top then Buffer.add_char b '\n';
    Buffer.add_string b view.lines.(i).text
  done;
  Buffer.contents b

let frame t =
  let view = layout t in
  let focus = active view t.focus in
  let lines = Array.init t.rows (fun i ->
    let row = t.top + i in
    if row >= Array.length view.lines then ""
    else
      let line = view.lines.(row) in
      let text = line.text in
      match focus with
      | Some item when item.row = row && item.action <> Edit ->
          let first = item.first_byte and len = String.length text in
          let last = Option.value ~default:len item.last_byte in
          String.sub text 0 first ^ "\027[7m" ^ String.sub text first (last - first)
          ^ "\027[0m" ^ String.sub text last (len - last)
      | _ when line.selected -> "\027[7m" ^ text ^ "\027[0m"
      | _ when line.strong -> "\027[1m" ^ text ^ "\027[0m"
      | _ -> text)
  in
  let cursor = match view.caret, focus with
    | Some _ as c, _ -> c
    | None, Some item -> Some (item.row, item.col)
    | _ -> None in
  lines, Option.bind cursor (fun (row, col) ->
    if row >= t.top && row < t.top + t.rows then Some (row - t.top, col) else None)

let move t view delta =
  let n = Array.length view.Layout.targets in
  if n = 0 then begin
    t.top <- clamp (t.top + delta) view t.rows;
    t.dirty <- true
  end else begin
    let start = match lookup view t.last with
      | Some i -> i
      | None -> if delta > 0 then -1 else 0 in
    set_focus t (Some view.targets.((start + delta + n) mod n));
    reveal t (layout t)
  end

let edit t send id offset key =
  let text = Layout.value t.store id in
  let has = Layout.flag t.store id in
  let multiline = S.kind t.store id = "textarea" in
  let caret pos = t.editor <- Some (id, pos); invalidate t in
  let replace first last insert =
    if not (has ReadOnly) then begin
      let value, pos = Cells.replace text first last insert in
      if value <> text then begin
        S.apply_op t.store (SetProp (id, TextValue, StringValue value));
        caret pos;
        send (P.TextChanged (id, value))
      end
    end in
  let previous () = Cells.boundary text offset ~forward:false in
  let next () = Cells.boundary text offset ~forward:true in
  match key with
  | Left | Ctrl 'b' -> caret (previous ())
  | Right | Ctrl 'f' -> caret (next ())
  | Home | Ctrl 'a' -> caret 0
  | End | Ctrl 'e' -> caret (String.length text)
  | Text s | Paste s -> replace offset offset (Cells.clean ~multiline s)
  | Delete | Ctrl 'd' -> replace offset (next ()) ""
  | Backspace -> replace (previous ()) offset ""
  | Enter when multiline && has NavigationKeyEnabled ->
      send (P.NavigationKey (id, "Enter", false))
  | Enter when multiline && not (has SubmitOnEnter) -> replace offset offset "\n"
  | Down when S.kind t.store id = "combobox" && has PressEnabled -> send (P.Press id)
  | Enter when S.kind t.store id = "combobox" && has PressEnabled && not (has SubmitEnabled) ->
      send (P.Press id)
  | Enter -> send (P.Submit id)
  | Up when has NavigateEnabled -> send (P.NavigatePrevious id)
  | Down when has NavigateEnabled -> send (P.NavigateNext id)
  | Up -> move t (layout t) (-1)
  | Down -> move t (layout t) 1
  | _ -> ()

let navigation = function
  | Up -> Some "ArrowUp" | Down -> Some "ArrowDown"
  | Left -> Some "ArrowLeft" | Right -> Some "ArrowRight"
  | Home -> Some "Home" | End -> Some "End"
  | _ -> None

let flush_app app =
  if not (App.flush app) then failwith "LUI terminal batch rejected"

let handle t app key =
  let view = layout t in
  let send event = ignore (App.dispatch_event app event) in
  (match key, active view t.focus with
   | Ctrl 'c', _ -> stop t
   | Escape, _ -> set_focus t None
   | Tab, _ -> move t view 1
   | Backtab, _ -> move t view (-1)
   | (Page_up | Page_down), _ ->
       let delta = if key = Page_up then -t.rows else t.rows in
       t.top <- clamp (t.top + delta) view t.rows;
       set_focus t None
   | _, Some {action = Edit; id; _} ->
       Option.iter (fun (_, offset) -> edit t send id offset key) t.editor
   | (Enter | Text " "), Some item ->
       let id = item.id in
       (match item.action with
        | Choose -> send (P.Change id)
        | Activate -> send (P.Press id)
        | Toggle_value | Toggle_detail ->
            let property = match S.kind t.store id with
              | "toggle-button" | "accordion" | "drawer" -> P.Selected
              | "list-item" -> P.Expanded
              | _ -> P.Checked in
            let checked = not (Layout.flag t.store id property) in
            S.apply_op t.store (SetProp (id, property, BoolValue checked));
            invalidate t;
            send (if item.action = Toggle_detail then P.ToggleChangedDetail (id, checked, 0)
                  else P.ToggleChanged (id, checked))
        | Navigate | Edit -> ())
   | _, Some item when Layout.flag t.store item.id NavigateEnabled && navigation key <> None ->
       Option.iter (fun name -> send (P.NavigationKey (item.id, name, false))) (navigation key)
   | Up, _ -> move t view (-1)
   | Down, _ -> move t view 1
   | _ -> ());
  flush_app app

let run ?(on_key = fun _ -> false) ?(on_resize = fun ~cols:_ ~rows:_ -> ())
    ?(on_tick = fun () -> ()) t app =
  let decoder = Decoder.create () and bytes = Bytes.create 4096 in
  let previous = ref [||] in
  let dimensions () =
    let packed = Terminal.dimensions () in
    let cols, rows = packed land 65535, packed lsr 16 in
    if cols > 0 && rows > 0 && (cols <> t.cols || rows <> t.rows) then begin
      resize t ~cols ~rows;
      previous := [||]
    end;
    if Array.length !previous = 0 then on_resize ~cols:t.cols ~rows:t.rows
  in
  Terminal.with_raw (fun () ->
    ignore (App.start app);
    while not (t.stopped || App.disposed app) do
      dimensions ();
      ignore (App.tick_clock app ~now:(Unix.gettimeofday () *. 1000.));
      on_tick ();
      flush_app app;
      if t.dirty || Array.length !previous = 0 then begin
        let lines, cursor = frame t in
        Terminal.paint !previous lines cursor;
        previous := lines;
        t.dirty <- false
      end;
      if not t.stopped then
        match Terminal.read decoder bytes with
        | None -> stop t
        | Some keys -> List.iter (fun key ->
            if not t.stopped then
              if on_key key then flush_app app else handle t app key) keys
    done)
