(* Typed vector paint operations shared by the element DSL and host replay
   backends. The representation is deliberately flat: every operation owns
   its path and paint state, so replay has no mutable painter state. *)

type path_command =
  | Move_to of float * float
  | Line_to of float * float
  | Cubic_to of float * float * float * float * float * float
  | Close

type stroke_cap = [ `butt | `round | `square ]
type stroke_join = [ `miter | `round | `bevel ]

type stroke_path = {
  stroke_commands : path_command list;
  stroke_color : string;
  stroke_width : float;
  stroke_cap : stroke_cap;
  stroke_join : stroke_join;
}

type fill_path = {
  fill_commands : path_command list;
  fill_color : string;
}

type operation =
  | Stroke_path of stroke_path
  | Fill_path of fill_path

exception Parse_error of string

let parse_error message = raise (Parse_error message)

let finite value =
  value = value && value <> infinity && value <> neg_infinity

let valid_color color = String.trim color <> ""

let valid_command = function
  | Move_to (x, y) | Line_to (x, y) -> finite x && finite y
  | Cubic_to (x1, y1, x2, y2, x, y) ->
    List.for_all finite [ x1; y1; x2; y2; x; y ]
  | Close -> true

let valid_operation = function
  | Stroke_path path ->
    valid_color path.stroke_color
    && finite path.stroke_width
    && path.stroke_width > 0.0
    && List.for_all valid_command path.stroke_commands
  | Fill_path path ->
    valid_color path.fill_color
    && List.for_all valid_command path.fill_commands

let valid_operations operations = List.for_all valid_operation operations

let require_valid operations =
  if not (valid_operations operations) then
    invalid_arg "paint operations contain a non-finite coordinate or invalid paint state"

let cap_string = function
  | `butt -> "butt"
  | `round -> "round"
  | `square -> "square"

let join_string = function
  | `miter -> "miter"
  | `round -> "round"
  | `bevel -> "bevel"

let add_escaped buffer value =
  String.iter
    (fun c ->
       match c with
       | '\\' -> Buffer.add_string buffer "\\\\"
       | '"' -> Buffer.add_string buffer "\\\""
       | '\n' -> Buffer.add_string buffer "\\n"
       | '\r' -> Buffer.add_string buffer "\\r"
       | '\t' -> Buffer.add_string buffer "\\t"
       | c when Char.code c < 0x20 ->
         let code = Char.code c in
         Buffer.add_string buffer "\\u00";
         Buffer.add_char buffer "0123456789abcdef".[code lsr 4];
         Buffer.add_char buffer "0123456789abcdef".[code land 15]
       | c -> Buffer.add_char buffer c)
    value

let add_string buffer value =
  Buffer.add_char buffer '"';
  add_escaped buffer value;
  Buffer.add_char buffer '"'

let add_float buffer value =
  if not (finite value) then invalid_arg "paint coordinate is not finite";
  let encoded = Printf.sprintf "%.17g" value in
  Buffer.add_string buffer encoded;
  if not (String.exists (fun c -> c = '.' || c = 'e' || c = 'E') encoded) then
    Buffer.add_string buffer ".0"

let add_field_string buffer name value first =
  if not !first then Buffer.add_char buffer ',';
  first := false;
  add_string buffer name;
  Buffer.add_char buffer ':';
  add_string buffer value

let add_field_float buffer name value first =
  if not !first then Buffer.add_char buffer ',';
  first := false;
  add_string buffer name;
  Buffer.add_char buffer ':';
  add_float buffer value

let add_command buffer command =
  Buffer.add_char buffer '{';
  let first = ref true in
  (match command with
   | Move_to (x, y) ->
     add_field_string buffer "op" "move-to" first;
     add_field_float buffer "x" x first;
     add_field_float buffer "y" y first
   | Line_to (x, y) ->
     add_field_string buffer "op" "line-to" first;
     add_field_float buffer "x" x first;
     add_field_float buffer "y" y first
   | Cubic_to (x1, y1, x2, y2, x, y) ->
     add_field_string buffer "op" "cubic-to" first;
     add_field_float buffer "x1" x1 first;
     add_field_float buffer "y1" y1 first;
     add_field_float buffer "x2" x2 first;
     add_field_float buffer "y2" y2 first;
     add_field_float buffer "x" x first;
     add_field_float buffer "y" y first
   | Close -> add_field_string buffer "op" "close" first);
  Buffer.add_char buffer '}'

let add_commands buffer commands =
  Buffer.add_char buffer '[';
  List.iteri
    (fun index command ->
       if index <> 0 then Buffer.add_char buffer ',';
       add_command buffer command)
    commands;
  Buffer.add_char buffer ']'

let add_operation buffer operation =
  Buffer.add_char buffer '{';
  let first = ref true in
  (match operation with
   | Stroke_path path ->
     add_field_string buffer "op" "stroke-path" first;
     if not !first then Buffer.add_char buffer ',';
     first := false;
     add_string buffer "commands";
     Buffer.add_char buffer ':';
     add_commands buffer path.stroke_commands;
     add_field_string buffer "color" path.stroke_color first;
     add_field_float buffer "width" path.stroke_width first;
     add_field_string buffer "cap" (cap_string path.stroke_cap) first;
     add_field_string buffer "join" (join_string path.stroke_join) first
   | Fill_path path ->
     add_field_string buffer "op" "fill-path" first;
     if not !first then Buffer.add_char buffer ',';
     first := false;
     add_string buffer "commands";
     Buffer.add_char buffer ':';
     add_commands buffer path.fill_commands;
     add_field_string buffer "color" path.fill_color first);
  Buffer.add_char buffer '}'

let encode operations =
  require_valid operations;
  let buffer = Buffer.create 256 in
  Buffer.add_char buffer '[';
  List.iteri
    (fun index operation ->
       if index <> 0 then Buffer.add_char buffer ',';
       add_operation buffer operation)
    operations;
  Buffer.add_char buffer ']';
  Buffer.contents buffer

(* Small recursive JSON parser sufficient for the typed paint payload. It
   accepts ordinary JSON arrays/objects/strings/numbers so malformed input is
   rejected by shape validation rather than by a hand-rolled positional
   grammar. *)
type json =
  | JString of string
  | JNumber of float
  | JObject of (string * json) list
  | JArray of json list


(* String/number lexers mirror Lui_json, duplicated here so this module can
   sit underneath the protocol without a dependency cycle. *)
let hex_value c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
  | _ -> parse_error "invalid unicode escape"

let parse_hex4 source index =
  if index + 4 > String.length source then parse_error "truncated unicode escape";
  let value = ref 0 in
  for i = 0 to 3 do
    value := (!value lsl 4) lor hex_value source.[index + i]
  done;
  !value

let utf8_of_codepoint buffer code =
  if code < 0x80 then Buffer.add_char buffer (Char.chr code)
  else if code < 0x800 then begin
    Buffer.add_char buffer (Char.chr (0xC0 lor (code lsr 6)));
    Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3F)))
  end
  else if code < 0x10000 then begin
    Buffer.add_char buffer (Char.chr (0xE0 lor (code lsr 12)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
    Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3F)))
  end
  else begin
    Buffer.add_char buffer (Char.chr (0xF0 lor (code lsr 18)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 12) land 0x3F)));
    Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
    Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3F)))
  end

let parse_string_literal source index =
  let buffer = Buffer.create 16 in
  let rec loop index =
    if index >= String.length source then parse_error "unterminated string";
    match source.[index] with
    | '"' -> (Buffer.contents buffer, index + 1)
    | '\\' ->
      if index + 1 >= String.length source then parse_error "unterminated escape";
      (match source.[index + 1] with
       | '"' -> Buffer.add_char buffer '"'; loop (index + 2)
       | '\\' -> Buffer.add_char buffer '\\'; loop (index + 2)
       | '/' -> Buffer.add_char buffer '/'; loop (index + 2)
       | 'b' -> Buffer.add_char buffer '\b'; loop (index + 2)
       | 'f' -> Buffer.add_char buffer '\012'; loop (index + 2)
       | 'n' -> Buffer.add_char buffer '\n'; loop (index + 2)
       | 'r' -> Buffer.add_char buffer '\r'; loop (index + 2)
       | 't' -> Buffer.add_char buffer '\t'; loop (index + 2)
       | 'u' ->
         let code = parse_hex4 source (index + 2) in
         if code >= 0xD800 && code <= 0xDBFF then begin
           if index + 7 >= String.length source
              || source.[index + 6] <> '\\' || source.[index + 7] <> 'u'
           then parse_error "unpaired surrogate escape";
           let low = parse_hex4 source (index + 8) in
           if low < 0xDC00 || low > 0xDFFF then
             parse_error "invalid surrogate pair";
           let combined =
             0x10000 + ((code - 0xD800) lsl 10) + (low - 0xDC00)
           in
           utf8_of_codepoint buffer combined;
           loop (index + 12)
         end
         else begin
           utf8_of_codepoint buffer code;
           loop (index + 6)
         end
       | _ -> parse_error "invalid escape")
    | c when Char.code c < 0x20 -> parse_error "unescaped control character"
    | c -> Buffer.add_char buffer c; loop (index + 1)
  in
  loop index

let parse_number_literal source index =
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

type cursor = { source : string; mutable position : int }

let whitespace cursor =
  while
    cursor.position < String.length cursor.source
    && (match cursor.source.[cursor.position] with
       | ' ' | '\t' | '\n' | '\r' -> true
       | _ -> false)
  do
    cursor.position <- cursor.position + 1
  done

let peek cursor =
  whitespace cursor;
  if cursor.position < String.length cursor.source then
    cursor.source.[cursor.position]
  else '\000'

let expect_char cursor expected =
  if peek cursor <> expected then parse_error ("expected " ^ String.make 1 expected);
  cursor.position <- cursor.position + 1

let parse_json_string cursor =
  if peek cursor <> '"' then parse_error "expected string";
  let value, next = parse_string_literal cursor.source (cursor.position + 1) in
  cursor.position <- next;
  value

let parse_json_number cursor =
  whitespace cursor;
  let text, next = parse_number_literal cursor.source cursor.position in
  if next = cursor.position then parse_error "expected number";
  cursor.position <- next;
  match float_of_string_opt text with
  | Some value when finite value -> value
  | _ -> parse_error "paint number is not a finite float"

let rec parse_json cursor =
  match peek cursor with
  | '"' -> JString (parse_json_string cursor)
  | '-' | '0' .. '9' -> JNumber (parse_json_number cursor)
  | '[' ->
    cursor.position <- cursor.position + 1;
    let rec items acc =
      match peek cursor with
      | ']' -> cursor.position <- cursor.position + 1; JArray (List.rev acc)
      | _ ->
        let item = parse_json cursor in
        (match peek cursor with
         | ',' -> cursor.position <- cursor.position + 1; items (item :: acc)
         | ']' -> cursor.position <- cursor.position + 1; JArray (List.rev (item :: acc))
         | _ -> parse_error "expected ',' or ']'")
    in
    items []
  | '{' ->
    cursor.position <- cursor.position + 1;
    let rec fields acc =
      match peek cursor with
      | '}' -> cursor.position <- cursor.position + 1; JObject (List.rev acc)
      | '"' ->
        let name = parse_json_string cursor in
        expect_char cursor ':';
        let value = parse_json cursor in
        (match peek cursor with
         | ',' -> cursor.position <- cursor.position + 1; fields ((name, value) :: acc)
         | '}' ->
           cursor.position <- cursor.position + 1;
           JObject (List.rev ((name, value) :: acc))
         | _ -> parse_error "expected ',' or '}'")
      | _ -> parse_error "expected object field"
    in
    fields []
  | _ -> parse_error "unsupported paint JSON value"

let field name fields =
  match List.find_opt (fun (key, _) -> key = name) fields with
  | Some (_, value) -> value
  | None -> parse_error ("missing paint field " ^ name)

let object_fields = function
  | JObject fields -> fields
  | _ -> parse_error "paint entry must be an object"

let array_items = function
  | JArray items -> items
  | _ -> parse_error "paint field must be an array"

let string_value = function
  | JString value -> value
  | _ -> parse_error "paint field must be a string"

let number_value = function
  | JNumber value -> value
  | _ -> parse_error "paint field must be a number"

let required_number fields name = number_value (field name fields)

let decode_command json =
  let fields = object_fields json in
  match string_value (field "op" fields) with
  | "move-to" -> Move_to (required_number fields "x", required_number fields "y")
  | "line-to" -> Line_to (required_number fields "x", required_number fields "y")
  | "cubic-to" ->
    Cubic_to
      ( required_number fields "x1", required_number fields "y1",
        required_number fields "x2", required_number fields "y2",
        required_number fields "x", required_number fields "y" )
  | "close" -> Close
  | _ -> parse_error "unknown paint path command"

let decode_cap fields =
  match string_value (field "cap" fields) with
  | "butt" -> `butt
  | "round" -> `round
  | "square" -> `square
  | _ -> parse_error "unknown paint stroke cap"

let decode_join fields =
  match string_value (field "join" fields) with
  | "miter" -> `miter
  | "round" -> `round
  | "bevel" -> `bevel
  | _ -> parse_error "unknown paint stroke join"

let decode_operation json =
  let fields = object_fields json in
  let commands = List.map decode_command (array_items (field "commands" fields)) in
  let color = string_value (field "color" fields) in
  match string_value (field "op" fields) with
  | "stroke-path" ->
    Stroke_path {
      stroke_commands = commands;
      stroke_color = color;
      stroke_width = required_number fields "width";
      stroke_cap = decode_cap fields;
      stroke_join = decode_join fields;
    }
  | "fill-path" ->
    Fill_path { fill_commands = commands; fill_color = color }
  | _ -> parse_error "unknown paint operation"

let decode source =
  let cursor = { source; position = 0 } in
  let json = parse_json cursor in
  if peek cursor <> '\000' then parse_error "trailing paint JSON content";
  let operations = List.map decode_operation (array_items json) in
  require_valid operations;
  operations
