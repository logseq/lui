(* All editor offsets are UTF-8 bytes at extended grapheme boundaries. *)
let fold f = Uuseg_string.fold_utf_8 `Grapheme_cluster f

let clean ~multiline s =
  let b = Buffer.create (String.length s) in
  let rec loop i =
    if i < String.length s then begin
      let d = String.get_utf_8_uchar s i in
      let u = Uchar.utf_decode_uchar d in
      let next = i + Uchar.utf_decode_length d in
      (match Uchar.to_int u with
       | 13 when next < String.length s && s.[next] = '\n' -> ()
       | 10 | 13 -> Buffer.add_char b (if multiline then '\n' else ' ')
       | 9 -> Buffer.add_char b (if multiline then '\t' else ' ')
       | n when n < 32 || (n >= 127 && n < 160) -> ()
       | _ -> Buffer.add_utf_8_uchar b u);
      loop next
    end
  in
  loop 0;
  Buffer.contents b

let width cluster =
  let rec loop i w =
    if i = String.length cluster then w
    else
      let d = String.get_utf_8_uchar cluster i in
      let n = Uchar.to_int (Uchar.utf_decode_uchar d) in
      let cells = if n = 0xfe0f then 2 else Terminal_wcwidth.width n in
      loop (i + Uchar.utf_decode_length d) (max cells w)
  in
  loop 0 0

let clip ~cols s =
  if cols <= 0 then ""
  else
    let text = clean ~multiline:false s in
    let bytes = ref 0 in
    let exception Full in
    try
      ignore (fold (fun remaining cluster ->
        let remaining = remaining - width cluster in
        if remaining < 0 then raise_notrace Full;
        bytes := !bytes + String.length cluster;
        remaining) cols text);
      text
    with Full -> String.sub text 0 !bytes

let boundary s offset ~forward =
  let _, result = fold (fun (i, result) cluster ->
    let next = i + String.length cluster in
    next, if forward then (if i <= offset then next else result)
          else if i < offset then i else result)
    (0, 0) s in
  result

let replace s first last insert =
  let value = String.sub s 0 first ^ insert ^
    String.sub s last (String.length s - last) in
  let target = first + String.length insert in
  value, if target = 0 then 0 else boundary value (target - 1) ~forward:true
