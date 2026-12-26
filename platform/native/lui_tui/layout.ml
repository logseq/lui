open Lui_protocol
module S = Lui_store

type action = Edit | Choose | Activate | Toggle_value | Toggle_detail | Navigate
type target = {
  id : int;
  action : action;
  row : int;
  col : int;
  first_byte : int;
  mutable last_byte : int option;
}
type line = { text : string; strong : bool; selected : bool }
type t = {
  lines : line array;
  targets : target array;
  index : (int, int) Hashtbl.t;
  autofocus : int option;
  caret : (int * int) option;
}

let kinds =
  let table = Hashtbl.create 97 in
  List.iter (fun k -> Hashtbl.add table (Lui_wire_schema.node_kind_name k) k)
    Lui_wire_schema.all_node_kinds;
  table

let prop store id p = S.prop store id (Lui_wire_schema.property_name p)
let flag store id p = prop store id p = Some (BoolValue true)
let string store id p =
  match prop store id p with Some (StringValue s) -> s | _ -> ""

let value store id =
  Cells.clean ~multiline:(S.kind store id = "textarea") (string store id TextValue)

let action store id kind =
  let has = flag store id in
  let accepts = event_supported_for_lookup kind (prop store id) in
  if S.is_editable_text_kind (S.kind store id)
     || (kind = Combobox && (has ChangeEnabled || has SubmitEnabled))
  then Some Edit
  else if kind = Radio && has ChangeEnabled then Some Choose
  else if has ToggleEnabled && accepts (ToggleChanged (id, true)) then Some Toggle_value
  else if has ToggleDetailEnabled && accepts (ToggleChangedDetail (id, true, 0))
  then Some Toggle_detail
  else if has PressEnabled && accepts (Press id) then Some Activate
  else if accepts (NavigationKey (id, "ArrowDown", false)) then Some Navigate
  else None

let build store ~cols ~editor =
  let lines = Dynarray.create () and targets = Dynarray.create () in
  let index = Hashtbl.create 32 and autofocus = ref None and caret = ref None in
  let buf = Buffer.create 128 and x = ref 0 in
  let strong = ref false and selected = ref false in
  let newline () =
    Dynarray.add_last lines {text = Buffer.contents buf; strong = !strong; selected = !selected};
    Buffer.clear buf; x := 0; strong := false; selected := false
  in
  let break () = if Buffer.length buf > 0 then newline () in
  let fit w = if !x + w > cols then newline () in
  let write_clusters ~bold ~marked ~mask ~cursor s =
    let mark i =
      if cursor = i then
        caret := Some (Dynarray.length lines, min !x (cols - 1))
    in
    let bytes = Cells.fold (fun i cluster ->
      let glyph = if mask then "•" else if cluster = "\t" then " " else cluster in
      let w = Cells.width glyph in
      let glyph, w = if w > cols then "�", 1 else glyph, w in
      if glyph = "\n" then begin
        mark i;
        newline ()
      end else begin
        fit w;
        mark i;
        strong := !strong || bold;
        selected := !selected || marked;
        Buffer.add_string buf glyph;
        x := !x + w
      end;
      i + String.length cluster) 0 s in
    if cursor = bytes then fit 1;
    mark bytes
  in
  let write ?(bold=false) ?(marked=false) ?(mask=false) ?cursor s =
    (* Most labels fit on the current line. Avoid per-cell segmentation
       only when each byte is known to occupy exactly one cell. *)
    if not mask && cursor = None && String.length s <= cols - !x &&
       String.for_all (fun c -> c >= ' ' && c <= '~') s then begin
      strong := !strong || bold;
      selected := !selected || marked;
      Buffer.add_string buf s;
      x := !x + String.length s
    end else
      write_clusters ~bold ~marked ~mask ~cursor:(Option.value ~default:(-1) cursor) s
  in
  let rec visit ~inline ~disabled id =
    let get = prop store id and has = flag store id and str = string store id in
    if get Visible <> Some (BoolValue false) && str DisplayValue <> "none" then begin
      let disabled = disabled || get Enabled = Some (BoolValue false) || has Inert in
      let kind = Hashtbl.find_opt kinds (S.kind store id) in
      let target = if disabled then None else Option.bind kind (action store id) in
      if not inline then break ()
      else if !x > 0 then (if !x + 1 >= cols then newline () else write " ");
      let span = Option.map (fun action ->
        if has Autofocus then autofocus := Some id;
        Hashtbl.add index id (Dynarray.length targets);
        let item = {id; action; row = Dynarray.length lines; col = !x;
                    first_byte = Buffer.length buf; last_byte = None} in
        Dynarray.add_last targets item;
        item) target in
      let marked = has Selected in
      let label () =
        let first props = Option.value ~default:"" (List.find_map (fun p ->
          match str p with "" -> None | s -> Some s) props)
        in
        let s = first [TextValue; TitleValue; AltValue] in
        if s = "" && S.child_count store id = 0
        then first [AccessibilityLabel; IconName; InlineIconName] else s
      in
      let horizontal = match kind with
        | Some (Row | Toolbar | StatusBar | ButtonGroup | TableRow | Button) -> true
        | _ -> false
      in
      (match kind with
       | Some (TextField | Input | SearchField | SecureField | Combobox | Textarea) ->
           let text = value store id in
           let cursor = match editor with
             | Some (active, offset) when active = id -> Some offset
             | _ -> None in
           let mask = kind = Some SecureField || str InputType = "password" in
           if text = "" then write ?cursor:(Option.map (fun _ -> 0) cursor)
             (Cells.clean ~multiline:false (str PlaceholderValue))
           else write ~mask ?cursor text;
           if !x = 0 then write " "
       | Some Divider -> write (String.make cols '-')
       | _ ->
           (match kind with
            | Some (Toggle | ToggleButton | SwitchControl | Checkbox | Radio) ->
                write (if has Checked || marked then "[x] " else "[ ] ")
            | Some Button -> write "["
            | _ -> ());
           write ~bold:(kind = Some Heading) ~marked (Cells.clean ~multiline:true (label ())));
      let collapsed = kind = Some Accordion && not marked
        && (has ToggleEnabled || Option.is_some (get Selected)) in
      if not collapsed then
        List.iter (visit ~inline:horizontal ~disabled) (S.child_ids store id);
      if kind = Some Button then write "]";
      Option.iter (fun item ->
        if item.row = Dynarray.length lines then item.last_byte <- Some (Buffer.length buf))
        span;
      if not inline then break ()
    end
  in
  List.iter (visit ~inline:false ~disabled:false) (S.root_ids store);
  break ();
  { lines = Dynarray.to_array lines; targets = Dynarray.to_array targets;
    index; autofocus = !autofocus; caret = !caret }
