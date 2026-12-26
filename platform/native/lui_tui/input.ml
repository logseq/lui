type key =
  | Text of string | Paste of string | Ctrl of char
  | Enter | Escape | Tab | Backtab | Up | Down | Left | Right
  | Home | End | Page_up | Page_down | Backspace | Delete

module Decoder = struct
  type state = Plain | Esc | Sequence | Pasting of int | Utf8 of int
  type t = { mutable state : state; buf : Buffer.t }
  let create () = { state = Plain; buf = Buffer.create 32 }
  let close = "\027[201~"

  let timeout t =
    match t.state with
    | Esc -> t.state <- Plain; [Escape]
    | _ -> []

  let feed t bytes =
    let keys = ref [] in
    let emit k = keys := k :: !keys in
    let finish () =
      let s = Buffer.contents t.buf in
      Buffer.reset t.buf;
      t.state <- Plain;
      s
    in
    let sequence () =
      match finish () with
      | "200~" -> t.state <- Pasting 0
      | "A" -> emit Up | "B" -> emit Down
      | "C" -> emit Right | "D" -> emit Left
      | "H" | "1~" | "7~" -> emit Home
      | "F" | "4~" | "8~" -> emit End
      | "Z" -> emit Backtab | "3~" -> emit Delete
      | "5~" -> emit Page_up | "6~" -> emit Page_down
      | _ -> ()
    in
    let rec byte c =
      match t.state with
      | Pasting n ->
          Buffer.add_char t.buf c;
          let n = if c = close.[n] then n + 1 else if c = '\027' then 1 else 0 in
          if n = String.length close then begin
            Buffer.truncate t.buf (Buffer.length t.buf - n);
            emit (Paste (finish ()))
          end else t.state <- Pasting n
      | Sequence ->
          if c < ' ' then (ignore (finish ()); byte c)
          else begin
            if Buffer.length t.buf < 32 then Buffer.add_char t.buf c;
            if c >= '@' && c <= '~' then sequence ()
          end
      | Esc ->
          if c = '[' || c = 'O' then t.state <- Sequence
          else (t.state <- Plain; emit Escape; byte c)
      | Utf8 left ->
          if Char.code c land 0xc0 <> 0x80 then begin
            ignore (finish ());
            emit (Text "�");
            byte c
          end else begin
            Buffer.add_char t.buf c;
            if left = 1 then begin
              let s = finish () in
              emit (Text (if String.is_valid_utf_8 s then s else "�"))
            end else t.state <- Utf8 (left - 1)
          end
      | Plain ->
          match c with
          | '\027' -> t.state <- Esc
          | '\r' | '\n' -> emit Enter
          | '\t' -> emit Tab
          | '\127' | '\008' -> emit Backspace
          | '\001' .. '\026' -> emit (Ctrl (Char.chr (Char.code c + 96)))
          | ' ' .. '~' -> emit (Text (String.make 1 c))
          | '\194' .. '\244' ->
              Buffer.add_char t.buf c;
              t.state <- Utf8 (if c < '\224' then 1 else if c < '\240' then 2 else 3)
          | _ -> ()
    in
    String.iter byte bytes;
    List.rev !keys
end
