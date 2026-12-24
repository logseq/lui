(* Backend-neutral input events for the native window hosts and the
   interaction runtime. Platform drivers translate their OS events
   (SDL, X11, Win32) into these; the interaction machines in this
   library consume them and emit actions for the driver to perform.
   Pure tables and types only — no SDL, no store, no scene. *)

type key =
  | Return
  | Escape
  | Backspace
  | Delete
  | Tab
  | Space
  | Arrow_left
  | Arrow_right
  | Arrow_up
  | Arrow_down
  | Home
  | End
  | Page_up
  | Page_down
  | Other of int

type mouse_button =
  | Left
  | Middle
  | Right
  | Other of int

let button_to_int = function
  | Left -> 0
  | Middle -> 1
  | Right -> 2
  | Other n -> n

type mods = {
  ctrl : bool;
  shift : bool;
  alt : bool;
  meta : bool;
}

let mods_none = { ctrl = false; shift = false; alt = false; meta = false }

(* Same bitmask the web backend emits: 1 ctrl, 2 shift, 4 meta, extended
   with 16 alt. The secondary-button bit 8 is set by the detail builder
   on right clicks, matching press_detail's modifiers field. *)
let mods_to_int m =
  (if m.ctrl then 1 else 0)
  lor (if m.shift then 2 else 0)
  lor (if m.meta then 4 else 0)
  lor (if m.alt then 16 else 0)

type t =
  | Move of float * float
  | Button_down of float * float * mouse_button * int * mods
  | Button_up of float * float * mouse_button * mods
  | Text_input of string
  | Text_editing of string * int * int
  | Caret of Lui_scene.rect
  | Key_down of key * mods * bool
  | Paste of string
  | Resize of int * int
  | Wheel of float * float
  | Wheel_mods of float * float * mods
  | Drop_file of string
  | Drop_text of string
  | Quit_input

(* SDL_Scancode integer constants, kept in this module (not the
   driver) so the table is unit-testable without SDL linked. *)
let key_of_sdl_scancode = function
  | 40 | 88 -> Return (* return, keypad-enter *)
  | 41 -> Escape
  | 42 -> Backspace
  | 76 -> Delete
  | 43 -> Tab
  | 44 -> Space
  | 74 -> Home
  | 75 -> Page_up
  | 77 -> End
  | 78 -> Page_down
  | 80 -> Arrow_left
  | 79 -> Arrow_right
  | 81 -> Arrow_down
  | 82 -> Arrow_up
  | n -> Other n

(* Inverse of the letter/digit half of the table above — used by
   host-side typeahead and the accelerator table, which match on
   characters rather than named keys. *)
let char_of_scancode ?(shift = false) = function
  | n when n >= 4 && n <= 29 ->
    let c = Char.chr (Char.code 'a' + n - 4) in
    Some (if shift then Char.uppercase_ascii c else c)
  | n when n >= 30 && n <= 38 ->
    Some (Char.chr (Char.code '1' + n - 30))
  | 39 -> Some '0'
  | _ -> None

(* SDL_BUTTON_* integer constants: 1 left, 2 middle, 3 right. *)
let button_of_sdl = function
  | 1 -> Left
  | 2 -> Middle
  | 3 -> Right
  | n -> Other n

module Input_tape = struct
  type input = t
  type frame = { at_ms : float; inputs_rev : input list }
  type t = frame list

  let empty = []

  let time = function [] -> 0. | frame :: _ -> frame.at_ms

  let check_time tape at_ms =
    if not (Float.is_finite at_ms) || at_ms < time tape then
      invalid_arg "Input_tape: invalid timestamp"

  let record ~at_ms input tape =
    check_time tape at_ms;
    match tape with
    | frame :: rest when frame.at_ms = at_ms ->
      { frame with inputs_rev = input :: frame.inputs_rev } :: rest
    | _ -> { at_ms; inputs_rev = [input] } :: tape

  let wait ~ms tape =
    let previous = time tape in
    let at_ms = previous +. ms in
    if ms < 0. || not (Float.is_finite at_ms) || (ms > 0. && at_ms = previous) then
      invalid_arg "Input_tape.wait: invalid duration";
    { at_ms; inputs_rev = [] } :: tape

  let replay tape ~frame =
    List.iter (fun { at_ms; inputs_rev } ->
      frame ~now_ms:at_ms (List.rev inputs_rev)) (List.rev tape)

  module Json = Lui_virtual_json

  let invalid () = invalid_arg "Input_tape.decode: invalid trace"

  let integer s = match int_of_string_opt s with
    | Some n when string_of_int n = s -> n
    | _ -> invalid ()

  let bits value = Int64.to_string (Int64.bits_of_float value)
  let number s = match Int64.of_string_opt s with
    | Some n when Int64.to_string n = s -> Int64.float_of_bits n
    | _ -> invalid ()

  let mods m = string_of_int (mods_to_int m)
  let read_mods s =
    let mask = integer s in
    if mask land 23 <> mask then invalid ();
    let has bit = mask land bit <> 0 in
    { ctrl = has 1; shift = has 2; meta = has 4; alt = has 16 }

  let button : mouse_button -> string = function
    | Left -> "left" | Middle -> "middle" | Right -> "right"
    | Other n -> string_of_int n

  let read_button : string -> mouse_button = function
    | "left" -> Left | "middle" -> Middle | "right" -> Right
    | s -> Other (integer s)

  let keys =
    [ "return", Return; "escape", Escape; "backspace", Backspace;
      "delete", Delete; "tab", Tab; "space", Space;
      "left", Arrow_left; "right", Arrow_right; "up", Arrow_up;
      "down", Arrow_down; "home", Home; "end", End;
      "page-up", Page_up; "page-down", Page_down ]

  let key (k : key) = match k with
    | Other n -> string_of_int n
    | _ -> fst (List.find (fun (_, value) -> value = k) keys)

  let read_key s = match List.assoc_opt s keys with
    | Some k -> k
    | None -> Other (integer s)

  let fields = function
    | Move (x, y) -> ["move"; bits x; bits y]
    | Button_down (x, y, b, clicks, m) ->
      ["down"; bits x; bits y; button b; string_of_int clicks; mods m]
    | Button_up (x, y, b, m) -> ["up"; bits x; bits y; button b; mods m]
    | Text_input s -> ["text"; s]
    | Text_editing (s, start, len) -> ["editing"; s; string_of_int start; string_of_int len]
    | Caret r -> ["caret"; bits r.x; bits r.y; bits r.w; bits r.h]
    | Key_down (k, m, repeat) -> ["key"; key k; mods m; string_of_bool repeat]
    | Paste s -> ["paste"; s]
    | Resize (w, h) -> ["resize"; string_of_int w; string_of_int h]
    | Wheel (x, y) -> ["wheel"; bits x; bits y]
    | Wheel_mods (x, y, m) -> ["wheel-mods"; bits x; bits y; mods m]
    | Drop_file s -> ["file"; s]
    | Drop_text s -> ["drop"; s]
    | Quit_input -> ["quit"]

  let read_input json = match Json.strings json with
    | ["move"; x; y] -> Move (number x, number y)
    | ["down"; x; y; b; clicks; m] ->
      Button_down (number x, number y, read_button b, integer clicks, read_mods m)
    | ["up"; x; y; b; m] -> Button_up (number x, number y, read_button b, read_mods m)
    | ["text"; s] -> Text_input s
    | ["editing"; s; start; len] -> Text_editing (s, integer start, integer len)
    | ["caret"; x; y; w; h] -> Caret { x = number x; y = number y; w = number w; h = number h }
    | ["key"; k; m; repeat] -> Key_down (read_key k, read_mods m, bool_of_string repeat)
    | ["paste"; s] -> Paste s
    | ["resize"; w; h] -> Resize (integer w, integer h)
    | ["wheel"; x; y] -> Wheel (number x, number y)
    | ["wheel-mods"; x; y; m] -> Wheel_mods (number x, number y, read_mods m)
    | ["file"; s] -> Drop_file s
    | ["drop"; s] -> Drop_text s
    | ["quit"] -> Quit_input
    | _ -> invalid ()

  let encode tape =
    let input event = Json.Array (List.map (fun s -> Json.String s) (fields event)) in
    let frame { at_ms; inputs_rev } =
      Json.Array [Json.String (Printf.sprintf "%.17g" at_ms);
                  Json.Array (List.rev_map input inputs_rev)]
    in
    Json.encode (Json.Array [Json.Int 1; Json.Array (List.rev_map frame tape)])

  let decode text =
    let frame tape = function
      | Json.Array [Json.String timestamp; Json.Array inputs] ->
        (match float_of_string_opt timestamp with
         | Some at_ms ->
           check_time tape at_ms;
           { at_ms; inputs_rev = List.rev_map read_input inputs } :: tape
         | _ -> invalid ())
      | _ -> invalid ()
    in
    match Json.decode_document text with
    | Json.Array [Json.Int 1; Json.Array frames] -> List.fold_left frame empty frames
    | _ -> invalid ()
end
