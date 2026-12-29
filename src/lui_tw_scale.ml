let max_units = 1_000_000

let is_digit c = c >= '0' && c <= '9'
let digit_value c = Char.code c - Char.code '0'

let bracketed_inner value =
  let value_length = String.length value in
  if value_length >= 2 && value.[0] = '[' && value.[value_length - 1] = ']' then
    Some (String.sub value 1 (value_length - 2))
  else None

let uint value =
  let rec loop i acc =
    if i = String.length value then Some acc
    else if not (is_digit value.[i]) then None
    else
      let n = acc * 10 + digit_value value.[i] in
      if n > max_units then None else loop (i + 1) n
  in
  if value = "" then None else loop 0 0

(* Multiply the fractional digits right to left, keeping only the carry
   and the tenths digit. This gives identical half-up rounding on JS and OCaml. *)
let decimal_units ~scale value =
  let units whole fraction =
    Option.bind (uint whole) (fun n ->
      let n = n * scale + fraction in
      if n > max_units then None else Some n)
  in
  match String.index_opt value '.' with
  | None -> units value 0
  | Some i ->
      let whole = if i = 0 then "0" else String.sub value 0 i in
      let rec multiply j carry =
        if not (is_digit value.[j]) then None
        else
          let n = digit_value value.[j] * scale + carry in
          if j = i + 1 then units whole ((n + 5) / 10)
          else multiply (j - 1) (n / 10)
      in
      multiply (String.length value - 1) 0

let length value =
  let value_length = String.length value in
  if value = "0" then Some 0
  else if String.ends_with ~suffix:"rem" value then
    decimal_units ~scale:16 (String.sub value 0 (value_length - 3))
  else if String.ends_with ~suffix:"px" value then
    decimal_units ~scale:1 (String.sub value 0 (value_length - 2))
  else None

let spacing value =
  if value = "px" then Some 1
  else
    match bracketed_inner value with
    | Some inner -> length inner
    | None -> decimal_units ~scale:4 value

let breakpoint value =
  match value with
  | "3xs" -> Some 256
  | "2xs" -> Some 288
  | "xs" -> Some 320
  | "sm" -> Some 384
  | "md" -> Some 448
  | "lg" -> Some 512
  | "xl" -> Some 576
  | "2xl" -> Some 672
  | "3xl" -> Some 768
  | "4xl" -> Some 896
  | "5xl" -> Some 1024
  | "6xl" -> Some 1152
  | "7xl" -> Some 1280
  | _ ->
    match bracketed_inner value with
    | Some inner -> length inner
    | None -> None

let viewport value =
  let named value =
    match value with
    | "sm" -> Some 640
    | "md" -> Some 768
    | "lg" -> Some 1024
    | "xl" -> Some 1280
    | "2xl" -> Some 1536
    | _ -> None
  in
  let prefixed prefix =
    let prefix_length = String.length prefix in
    if String.starts_with ~prefix value then
      Some (String.sub value prefix_length (String.length value - prefix_length))
    else None
  in
  let width value =
    match named value with
    | Some _ as width -> width
    | None -> (
        match bracketed_inner value with
        | Some inner -> length inner
        | None -> None)
  in
  match (prefixed "max-", prefixed "min-") with
  | Some size, None -> Option.map (fun width -> (true, width)) (width size)
  | None, Some size -> Option.map (fun width -> (false, width)) (width size)
  | None, None -> Option.map (fun width -> (false, width)) (named value)
  | Some _, Some _ -> None
