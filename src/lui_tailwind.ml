open Lui_responsive
module Scale = Lui_tw_scale
module Bounds = Lui_responsive_bounds

type t = { container : string option; rules : rule list }

exception Unsupported
let require = function Some value -> value | None -> raise Unsupported
let check condition = if not condition then raise Unsupported
let drop n s = String.sub s n (String.length s - n)
let unbracket s =
  let len = String.length s in
  check (len > 2 && s.[0] = '[' && s.[len - 1] = ']');
  String.sub s 1 (len - 2)

let split_first c s =
  match String.index_opt s c with
  | None -> s, ""
  | Some i -> String.sub s 0 i, drop (i + 1) s

let percent s =
  let n = require (Scale.uint s) in
  check (n <= 100);
  float_of_int n /. 100.

let hex s =
  check (String.starts_with ~prefix:"#" s);
  let digits = drop 1 s in
  check (String.for_all (function
    | '0' .. '9' | 'A' .. 'F' | 'a' .. 'f' -> true | _ -> false) digits);
  match String.length digits with
  | 3 | 4 -> "#" ^ String.init (String.length digits * 2) (fun i -> digits.[i / 2])
  | 6 | 8 -> s
  | _ -> raise Unsupported

let color s =
  let name, alpha = split_first '/' s in
  let value = match name with
    | "black" -> "#000000" | "white" -> "#ffffff"
    | "background" | "foreground" | "card" | "card-foreground"
    | "primary" | "primary-foreground" | "secondary" | "secondary-foreground"
    | "accent" | "accent-foreground" | "muted" | "muted-foreground"
    | "destructive" | "destructive-foreground" | "success" | "success-foreground"
    | "warning" | "warning-foreground" | "error" | "error-foreground"
    | "input" | "ring" | "border" | "surface" | "surface-raised"
    | "surface-foreground" | "surface-raised-foreground" | "info" | "info-foreground"
    | "transparent" | "glass" | "bar" -> name
    | _ when String.starts_with ~prefix:"[" name -> hex (unbracket name)
    | _ -> require (Lui_tw_colors.find name)
  in
  if name = s then value else begin
    check (String.length value = 7 && value.[0] = '#');
    Printf.sprintf "%s%02x" value (int_of_float (Float.round (255. *. percent alpha)))
  end

let spacing s = require (Scale.spacing s)
let px n = string_of_int n ^ "px"

let font_size = function
  | "xs" -> Some (12, 16) | "sm" -> Some (14, 20) | "base" -> Some (16, 24)
  | "lg" -> Some (18, 28) | "xl" -> Some (20, 28) | "2xl" -> Some (24, 32)
  | "3xl" -> Some (30, 36) | "4xl" -> Some (36, 40) | "5xl" -> Some (48, 48)
  | "6xl" -> Some (60, 60) | "7xl" -> Some (72, 72) | "8xl" -> Some (96, 96)
  | "9xl" -> Some (128, 128) | _ -> None

let leading = function
  | "none" -> "1" | "tight" -> "1.25" | "snug" -> "1.375"
  | "normal" -> "1.5" | "relaxed" -> "1.625" | "loose" -> "2"
  | s -> px (spacing s)

let text s =
  let size, line = split_first '/' s in
  match font_size size with
  | Some (font, height) ->
      [Font_size (px font); Line_height (if size = s then px height else leading line)]
  | None when String.starts_with ~prefix:"[" size && not (String.starts_with ~prefix:"[#" size) ->
      let font = Font_size (px (spacing size)) in
      if size = s then [font] else [font; Line_height (leading line)]
  | None -> [Foreground (color s)]

let radius = function
  | "none" -> 0 | "xs" -> 2 | "sm" -> 4 | "md" -> 6 | "lg" -> 8
  | "xl" -> 12 | "2xl" -> 16 | "3xl" -> 24 | "4xl" -> 32
  | "full" -> 9999 | s -> require (Scale.length (unbracket s))

let shadow = function
  | "none" -> "none"
  | "2xs" -> "0 1px 0 #0000000d"
  | "xs" -> "0 1px 2px #0000000d"
  | "sm" -> "0 1px 3px #0000001a"
  | "md" -> "0 4px 6px -1px #0000001a"
  | "lg" -> "0 10px 15px -3px #0000001a"
  | "xl" -> "0 20px 25px -5px #0000001a"
  | "2xl" -> "0 25px 50px -12px #00000040"
  | _ -> raise Unsupported

let count s =
  let n = require (Scale.uint s) in
  check (n >= 1 && n <= 1024);
  n

let tracks s = String.map (function '_' -> ' ' | c -> c) (unbracket s)

let utility s =
  match s with
  | "grid" -> [Grid_layout]
  | "w-full" -> [Full_width]
  | "w-auto" -> [Auto_width] | "h-auto" -> [Auto_height]
  | "flex" -> [Show true; Flex_layout true; Direction `row]
  | "flex-col" -> [Direction `column] | "flex-row" -> [Direction `row]
  | "flex-wrap" -> [Wrap true] | "flex-nowrap" -> [Wrap false]
  | "flex-1" -> [Basis 0; Grow 1.; Shrink 1.]
  | "flex-none" -> [Auto_basis; Grow 0.; Shrink 0.]
  | "grow" -> [Grow 1.] | "shrink" -> [Shrink 1.]
  | "justify-start" -> [Main `start] | "justify-center" -> [Main `center]
  | "justify-end" -> [Main `end_] | "justify-between" -> [Main `space_between]
  | "items-start" -> [Cross `start] | "items-center" -> [Cross `center]
  | "items-end" -> [Cross `end_] | "items-stretch" -> [Cross `stretch]
  | "hidden" -> [Show false] | "block" -> [Show true]
  | "order-first" -> [Order (-1_000_001)] | "order-last" -> [Order 1_000_001]
  | "order-none" -> [Order 0]
  | "border" -> [Border_width 1] | "rounded" -> [Radius 4]
  | "shadow" -> [Shadow (shadow "sm")]
  | "text-left" | "text-start" -> [Text_align "start"]
  | "text-center" -> [Text_align "center"]
  | "text-right" | "text-end" -> [Text_align "end"]
  | "font-thin" -> [Weight 100] | "font-extralight" -> [Weight 200]
  | "font-light" -> [Weight 300] | "font-normal" -> [Weight 400]
  | "font-medium" -> [Weight 500] | "font-semibold" -> [Weight 600]
  | "font-bold" -> [Weight 700] | "font-extrabold" -> [Weight 800]
  | "font-black" -> [Weight 900]
  | "italic" -> [Italic true] | "not-italic" -> [Italic false]
  | "underline" | "overline" | "line-through" -> [Decoration s]
  | "no-underline" -> [Decoration "none"]
  | "truncate" -> [White_space "nowrap"; Text_overflow "ellipsis"; Overflow "hidden"]
  | "text-ellipsis" -> [Text_overflow "ellipsis"] | "text-clip" -> [Text_overflow "clip"]
  | _ when String.starts_with ~prefix:"grid-cols-" s ->
      let v = drop 10 s in
      if String.starts_with ~prefix:"[" v then
        [Template (require (Lui_layout_spec.parse_columns (tracks v)))]
      else [Columns (count v)]
  | _ when String.starts_with ~prefix:"grid-rows-" s ->
      let v = drop 10 s in
      if String.starts_with ~prefix:"[" v then
        [Rows (require (Lui_layout_spec.parse_tracks (tracks v)))]
      else [Rows (List.init (count v) (fun _ -> Lui_layout_spec.Fr 1))]
  | _ when String.starts_with ~prefix:"col-span-" s -> [Column_span (count (drop 9 s))]
  | _ when String.starts_with ~prefix:"row-span-" s -> [Row_span (count (drop 9 s))]
  | _ when String.starts_with ~prefix:"-order-" s -> [Order (-require (Scale.uint (drop 7 s)))]
  | _ when String.starts_with ~prefix:"min-w-" s -> [Min_width (spacing (drop 6 s))]
  | _ when String.starts_with ~prefix:"min-h-" s -> [Min_height (spacing (drop 6 s))]
  | _ when String.starts_with ~prefix:"max-w-" s ->
      let v = drop 6 s in
      [Max_width (match Scale.breakpoint v with Some w -> w | None -> spacing v)]
  | _ when String.starts_with ~prefix:"max-h-" s -> [Max_height (spacing (drop 6 s))]
  | _ when String.starts_with ~prefix:"m" s || String.starts_with ~prefix:"-m" s ->
      let neg = s.[0] = '-' in
      let key, v = split_first '-' (if neg then drop 1 s else s) in
      let n = spacing v * (if neg then -1 else 1) in
      [begin match key with
       | "m" -> Margin n | "mx" -> Margin_x n | "my" -> Margin_y n
       | "mt" -> Margin_top n | "mr" -> Margin_right n
       | "mb" -> Margin_bottom n | "ml" -> Margin_left n
       | _ -> raise Unsupported
       end]
  | _ ->
    let key, v = split_first '-' s in
    check (v <> "");
    match key with
    | "gap" -> [Gap (spacing v)] | "basis" -> [Basis (spacing v)]
    | "p" -> [Padding (spacing v)] | "px" -> [Padding_x (spacing v)]
    | "py" -> [Padding_y (spacing v)] | "pt" -> [Padding_top (spacing v)]
    | "pr" -> [Padding_right (spacing v)] | "pb" -> [Padding_bottom (spacing v)]
    | "pl" -> [Padding_left (spacing v)]
    | "w" -> [Width (spacing v)] | "h" -> [Height (spacing v)]
    | "size" -> let n = spacing v in [Width n; Height n]
    | "grow" -> [Grow (float_of_int (require (Scale.uint v)))]
    | "shrink" -> [Shrink (float_of_int (require (Scale.uint v)))]
    | "order" -> [Order (require (Scale.uint v))]
    | "text" -> text v | "leading" -> [Line_height (leading v)]
    | "rounded" -> [Radius (radius v)]
    | "bg" -> [Background (color v)]
    | "border" ->
        (match Scale.uint v with
         | Some n -> [Border_width n]
         | None when String.starts_with ~prefix:"[" v && not (String.starts_with ~prefix:"[#" v) ->
             [Border_width (spacing v)]
         | None -> [Border_color (color v)])
    | "shadow" -> [Shadow (shadow v)]
    | "opacity" -> [Opacity (percent v)]
    | "overflow" when List.mem v ["visible"; "hidden"; "auto"] -> [Overflow v]
    | "whitespace" when List.mem v ["normal"; "nowrap"; "pre-wrap"; "pre-line"] -> [White_space v]
    | _ -> raise Unsupported

let state_variant variant = function
  | Background s when variant = "hover" -> Hover_background s
  | Foreground s when variant = "hover" -> Hover_foreground s
  | Border_color s when variant = "hover" -> Hover_border s
  | Opacity n when variant = "hover" -> Hover_opacity n
  | Shadow s when variant = "hover" -> Hover_shadow s
  | Opacity n when variant = "active" -> Pressed_opacity n
  | Background s when variant = "active" -> Pressed_background s
  | Shadow s when variant = "active" -> Pressed_shadow s
  | Shadow s when variant = "focus" -> Focus_shadow s
  | Background s when variant = "focus-within" -> Focus_background s
  | Border_color s when variant = "focus-within" -> Focus_border s
  | Opacity n when variant = "disabled" -> Disabled_opacity n
  | _ -> raise Unsupported

let valid_name s =
  s <> "" && String.for_all (function
    | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> true
    | _ -> false) s

let named s =
  match String.rindex_opt s '/' with
  | Some i when not (String.ends_with ~suffix:"]" s) ->
      let name = drop (i + 1) s in
      check (valid_name name);
      String.sub s 0 i, Some name
  | _ -> s, None

let ratio s =
  let a, b = split_first '/' (unbracket s) in
  let n = require (Scale.uint a) and d = require (Scale.uint b) in
  check (n > 0 && d > 0);
  float_of_int n /. float_of_int d

(* Sort maximums widest first, then minimums narrowest first. Compare the
   strongest variant first when a utility has multiple conditions. *)
let condition (bounds : Bounds.t) prefix =
  let size = drop 1 prefix in
  let maximum = String.starts_with ~prefix:"max-" size in
  let size =
    if maximum || String.starts_with ~prefix:"min-" size then drop 4 size else size in
  let upper limit n = Some (min n (Option.value ~default:n limit)) in
  let rank axis n = (if maximum then 2 else 3), axis, (if maximum then -.n else n) in
  if String.starts_with ~prefix:"ratio-" size then
    let n = ratio (drop 6 size) in
    let bounds = if maximum then { bounds with max_ratio = upper bounds.max_ratio n }
      else { bounds with min_ratio = Some (max n (Option.value ~default:n bounds.min_ratio)) } in
    bounds, rank 2 n
  else if String.starts_with ~prefix:"h-" size then
    let n = require (Scale.breakpoint (drop 2 size)) in
    let bounds = if maximum then { bounds with max_height = upper bounds.max_height n }
      else { bounds with min_height = max n bounds.min_height } in
    bounds, rank 1 (float_of_int n)
  else
    let n = require (Scale.breakpoint size) in
    let bounds = if maximum then { bounds with max_width = upper bounds.max_width n }
      else { bounds with min_width = max n bounds.min_width } in
    bounds, rank 0 (float_of_int n)

let strip_important s =
  if String.starts_with ~prefix:"!" s then true, drop 1 s
  else if String.ends_with ~suffix:"!" s then true, String.sub s 0 (String.length s - 1)
  else false, s

let compile_token token =
  let important, body = strip_important token in
  let parts = List.rev (String.split_on_char ':' body) in
  let force, key = strip_important (List.hd parts) in
  let important = important || force in
  let variants = List.tl parts in
  check (List.length variants <= 12);
  let key_base, name = if String.starts_with ~prefix:"@" key then named key else key, None in
  if key_base = "@container" || key_base = "@container-size" then begin
    check (not important && variants = []);
    `Container (Option.value ~default:"" name)
  end else begin
    let conditions, states = List.partition (String.starts_with ~prefix:"@") variants in
    let dark = List.mem "dark" states in
    let viewport, states = List.filter_map Scale.viewport states,
      List.filter (fun v -> v <> "dark" && Scale.viewport v = None) states in
    let changes = match states with
      | [] -> utility key
      | [variant] -> List.map (state_variant variant) (utility key)
      | _ -> raise Unsupported
    in
    let bounds, container, ranks =
      List.fold_left (fun (bounds, name, ranks) part ->
        let prefix, target = named part in
        check (target = None || name = None || name = target);
        let name = if target = None then name else target in
        let bounds, rank = condition bounds prefix in
        bounds, name, rank :: ranks) (Bounds.make (), None, []) conditions
    in
    let below n = function Some limit -> n < limit | None -> true in
    check (below bounds.min_width bounds.max_width &&
           below bounds.min_height bounds.max_height &&
           below (Option.value ~default:0. bounds.min_ratio) bounds.max_ratio);
    let bounds = if conditions = [] then None else Some bounds in
    (* Window and container constraints intersect but read different sizes.
       Dark ranks above both, irrespective of the order of the prefixes. *)
    let viewport, ranks = match viewport with
      | [] -> None, ranks
      | widths ->
          let min_width, max_width, ranks = List.fold_left (fun (lo, hi, ranks) (maximum, n) ->
            if maximum then lo, Some (min n (Option.value ~default:n hi)), (0, 0, -.float_of_int n) :: ranks
            else max lo n, hi, (1, 0, float_of_int n) :: ranks) (0, None, ranks) widths in
          check (below min_width max_width);
          Some (Bounds.make ~min_width ?max_width ()), ranks in
    let ranks = if dark then (4, 0, 0.) :: ranks else ranks in
    let ranks = List.sort (fun a b -> compare b a) ranks in
    let rule = Lui_responsive.utility ?viewport ~dark ~important ~container ~bounds changes in
    (* Only an explicit direction can override another explicit direction.
       The row default from flex stays below these at every breakpoint. *)
    `Rule (((key = "flex-row" || key = "flex-col"), ranks), rule)
  end

(* Repeated rows share compiled tokens. Bound retention even when plugins
   generate unique arbitrary values or large track templates. *)
let parse_token =
  let slots = Array.init 256 (fun _ -> Atomic.make None) in
  fun token ->
    if String.length token > 128 then compile_token token
    else
      let slot = slots.(Hashtbl.hash token land (Array.length slots - 1)) in
      match Atomic.get slot with
      | Some (key, result) when String.equal key token -> result
      | _ ->
          let result = compile_token token in
          Atomic.set slot (Some (token, result));
          result

let parse ?(class_list = []) classes =
  let container = ref None and rules = ref [] and errors = ref [] in
  let count = ref 0 and bytes = ref 0 in
  let token s =
    if s <> "" then begin
      incr count;
      if !count > 1024 then raise Unsupported;
      try
        match parse_token s with
        | `Container name -> container := Some name
        | `Rule entry -> rules := entry :: !rules
      with Unsupported -> errors := s :: !errors
    end
  in
  let add s =
    bytes := !bytes + String.length s;
    if !bytes > 65536 then raise Unsupported;
    String.map (function '\t' | '\n' | '\r' | '\012' -> ' ' | c -> c) s
    |> String.split_on_char ' ' |> List.iter token
  in
  try
    add classes;
    List.iter (fun (s, enabled) -> if enabled then add s) class_list;
    match !errors with
    | [] ->
        let rules = List.rev !rules
          |> List.stable_sort (fun (a, _) (b, _) -> compare a b)
          |> List.map snd |> Lui_responsive.cascade in
        Ok { container = !container; rules }
    | errors -> Error (List.rev errors)
  with Unsupported -> Error ["class list exceeds 1024 tokens or 65536 bytes"]

let parse_exn ?class_list classes =
  match parse ?class_list classes with
  | Ok style -> style
  | Error errors -> invalid_arg ("Lui_tailwind: " ^ String.concat ", " errors)
