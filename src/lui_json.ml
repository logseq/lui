(* Minimal JSON decoder for host bridge payloads.

   Host→OCaml extension events carry a flat JSON object whose values are
   scalars (strings, booleans, numbers). That is all the bridge needs: the
   runtime validates the decoded map against the declared extension event
   schema, so richer structures are rejected there anyway. *)

open Lui_protocol

type t =
  | String of string
  | Bool of bool
  | Int of int
  | Float of float

exception Parse_error = Lui_json_string.Parse_error

let fail message = raise (Parse_error message)

let is_space = function
  | ' ' | '\t' | '\n' | '\r' -> true
  | _ -> false

let utf8_of_codepoint = Lui_json_string.utf8_of_codepoint
let hex_value = Lui_json_string.hex_value
let parse_hex4 = Lui_json_string.parse_hex4
let parse_string = Lui_json_string.parse_string ~reject_controls:false

let parse_number source index =
  let start = index in
  let rec scan index =
    if index < String.length source then
      match source.[index] with
      | '0' .. '9' | '-' | '+' | '.' | 'e' | 'E' -> scan (index + 1)
      | _ -> index
    else index
  in
  let finish = scan index in
  (String.sub source start (finish - start), finish)

let skip_space source index =
  let rec loop index =
    if index < String.length source && is_space source.[index] then
      loop (index + 1)
    else index
  in
  loop index

let expect source index chars =
  let rec loop offset =
    if offset >= String.length chars then index + offset
    else if index + offset >= String.length source
         || source.[index + offset] <> chars.[offset]
    then fail ("expected " ^ chars)
    else loop (offset + 1)
  in
  loop 0

let parse_value source index =
  let index = skip_space source index in
  if index >= String.length source then fail "truncated value";
  match source.[index] with
  | '"' ->
    let text, next = parse_string source (index + 1) in
    (String text, next)
  | 't' -> (Bool true, expect source index "true")
  | 'f' -> (Bool false, expect source index "false")
  | 'n' -> (Float 0.0, expect source index "null")
  | '-' | '0' .. '9' ->
    let text, next = parse_number source index in
    (* Integer literals keep full 63-bit precision: routing them through
       float_of_string would silently round ids past 2^53. *)
    let float_syntax =
      String.exists
        (fun c -> c = '.' || c = 'e' || c = 'E' || c = '+')
        text
    in
    if not float_syntax then
      match int_of_string_opt text with
      | Some value -> (Int value, next)
      | None ->
        if String.exists (fun c -> c >= '0' && c <= '9') text then
          fail "integer literal out of range"
        else fail "invalid number"
    else
      (match float_of_string_opt text with
       | Some number ->
         let truncated = Float.trunc number in
         if number = truncated && Float.abs number < 4611686018427387904.0
         then (Int (int_of_float truncated), next)
         else (Float number, next)
       | None -> fail "invalid number")
  | _ -> fail "unsupported value kind"

(* Parse a single-level object of scalar values. Objects and arrays are
   intentionally unsupported: extension event payloads are flat by design. *)
let parse_object source =
  let index = skip_space source 0 in
  if index >= String.length source || source.[index] <> '{' then
    fail "expected object";
  let rec loop index fields =
    let index = skip_space source index in
    if index >= String.length source then fail "unterminated object";
    match source.[index] with
    | '}' -> (fields, index + 1)
    | '"' ->
      let name, next = parse_string source (index + 1) in
      let next = skip_space source next in
      if next >= String.length source || source.[next] <> ':' then
        fail "expected colon";
      let value, next = parse_value source (next + 1) in
      let next = skip_space source next in
      if next < String.length source && source.[next] = ',' then
        loop (next + 1) ((name, value) :: fields)
      else if next < String.length source && source.[next] = '}' then
        ((name, value) :: fields, next + 1)
      else fail "expected comma or closing brace"
    | _ -> fail "expected object field"
  in
  let fields, next = loop (index + 1) [] in
  let next = skip_space source next in
  if next < String.length source then fail "trailing content";
  fields

let wire_value = function
  | String text -> StringValue text
  | Bool value -> BoolValue value
  | Int value -> IntValue value
  | Float value -> FloatValue value

let parse_values source =
  let trimmed = String.trim source in
  if trimmed = "" || trimmed = "{}" then String_map.empty
  else
    List.fold_left
      (fun values (name, value) ->
         String_map.add name (wire_value value) values)
      String_map.empty (parse_object trimmed)
