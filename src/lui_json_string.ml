(* Shared by the bridge and paint parsers, below Lui_protocol. *)
exception Parse_error of string

let fail message = raise (Parse_error message)

let utf8_of_codepoint buffer code =
  let scalar = Uchar.of_int code in
  match Sys.backend_type with
  | Other "Melange" ->
    (* Melange stores char values as JS UTF-16 units. Char.chr enforces
       the native byte limit, so only emit units of a validated scalar. *)
    let add_unit unit = Buffer.add_char buffer (Char.unsafe_chr unit) in
    if code <= 0xFFFF then add_unit code
    else begin
      let offset = code - 0x10000 in
      add_unit (0xD800 lor (offset lsr 10));
      add_unit (0xDC00 lor (offset land 0x3FF))
    end
  | _ -> Buffer.add_utf_8_uchar buffer scalar

let hex_value c =
  match c with
  | '0' .. '9' -> Char.code c - Char.code '0'
  | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
  | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
  | _ -> fail "invalid unicode escape"

let parse_hex4 source index =
  if index + 4 > String.length source then fail "truncated unicode escape";
  let value = ref 0 in
  for i = 0 to 3 do
    value := (!value lsl 4) lor hex_value source.[index + i]
  done;
  !value

let parse_string ~reject_controls source index =
  let buffer = Buffer.create 16 in
  let rec loop index =
    if index >= String.length source then fail "unterminated string";
    match source.[index] with
    | '"' -> (Buffer.contents buffer, index + 1)
    | '\\' ->
      if index + 1 >= String.length source then fail "unterminated escape";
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
           (* High surrogate: a low surrogate escape must follow. *)
           if index + 7 >= String.length source
              || source.[index + 6] <> '\\' || source.[index + 7] <> 'u'
           then fail "unpaired surrogate escape";
           let low = parse_hex4 source (index + 8) in
           if low < 0xDC00 || low > 0xDFFF then
             fail "invalid surrogate pair";
           let combined =
             0x10000 + ((code - 0xD800) lsl 10) + (low - 0xDC00)
           in
           utf8_of_codepoint buffer combined;
           loop (index + 12)
         end
         else if code >= 0xDC00 && code <= 0xDFFF then
           fail "unpaired surrogate escape"
         else begin
           utf8_of_codepoint buffer code;
           loop (index + 6)
         end
       | _ -> fail "invalid escape")
    | c when reject_controls && Char.code c < 0x20 -> fail "unescaped control character"
    | c -> Buffer.add_char buffer c; loop (index + 1)
  in
  loop index
