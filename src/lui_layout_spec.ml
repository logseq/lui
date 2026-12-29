type track = Auto | Px of int | Fr of int
type columns = Adaptive of int | Tracks of track list
type target = Row | Column | Columns of int
type rule = { min_width : int; min_height : int; target : target }

let at ?(width = 0) ?(height = 0) target =
  { min_width = width; min_height = height; target }

let encode_tracks tracks =
  String.concat " "
    (List.map (function
       | Auto -> "auto"
       | Px n -> string_of_int n ^ "px"
       | Fr n -> string_of_int n ^ "fr") tracks)

let encode_columns = function
  | Adaptive width -> Printf.sprintf "adaptive(%d)" width
  | Tracks tracks -> encode_tracks tracks

let encode_query rules =
  let encode { min_width; min_height; target } =
    let action = match target with
      | Row -> "row" | Column -> "column" | Columns n -> string_of_int n
    in
    Printf.sprintf "%d:%d:%s" min_width min_height action
  in
  String.concat "," (List.map encode rules)

(* Restrict the wire grammar to canonical ASCII decimal on both OCaml and JS. *)
let number ?(max = 1_000_000) ?(min = 0) s =
  let n = String.length s in
  if n = 0 || n > 7 || (n > 1 && s.[0] = '0')
     || not (String.for_all (function '0' .. '9' -> true | _ -> false) s)
  then None
  else let value = int_of_string s in
    if value < min || value > max then None else Some value

let parse_list separator parse s =
  let rec loop acc count = function
    | [] -> Some (List.rev acc)
    | _ when count >= 1024 -> None
    | token :: rest ->
      match parse token with
      | None -> None
      | Some value -> loop (value :: acc) (count + 1) rest
  in
  (* Bound splitting by the longest rule, including its separator. *)
  if String.length s > 1024 * String.length "1000000:1000000:column," then None
  else loop [] 0 (String.split_on_char separator s)

let parse_track s =
  let magnitude () = String.sub s 0 (String.length s - 2) in
  if s = "auto" then Some Auto
  else if String.ends_with ~suffix:"px" s then
    Option.map (fun n -> Px n) (number (magnitude ()))
  else if String.ends_with ~suffix:"fr" s then
    Option.map (fun n -> Fr n) (number ~min:1 (magnitude ()))
  else None

let parse_tracks s = parse_list ' ' parse_track s

let parse_columns s =
  if String.starts_with ~prefix:"adaptive(" s && String.ends_with ~suffix:")" s then
    Option.map (fun n -> Adaptive n)
      (number ~min:1 (String.sub s 9 (String.length s - 10)))
  else Option.map (fun tracks -> Tracks tracks) (parse_tracks s)

let parse_rule s =
  match String.split_on_char ':' s with
  | [w; h; action] ->
    let target = match action with
      | "row" -> Some Row
      | "column" -> Some Column
      | s -> Option.map (fun n -> Columns n) (number ~min:1 ~max:1024 s)
    in
    (match number w, number h, target with
    | Some min_width, Some min_height, Some target ->
      Some { min_width; min_height; target }
    | _ -> None)
  | _ -> None

let parse_query s = parse_list ',' parse_rule s

let resolve_query ~width ~height s =
  match parse_query s with
  | None -> None
  | Some rules ->
    let matches bound minimum =
      minimum = 0 || (Float.is_finite bound && bound >= float_of_int minimum)
    in
    List.fold_left (fun previous { min_width; min_height; target } ->
      if matches width min_width && matches height min_height then Some target
      else previous) None rules
