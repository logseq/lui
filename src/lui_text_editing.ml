(* Platform text-editing key interpretation shared by custom text
   controls. This module intentionally contains no widget state: it
   turns macOS Cocoa control-key chords into editing commands and
   provides small text-range calculations each control can apply to
   its own buffer representation. *)

type movement =
  | Paragraph_start
  | Paragraph_end
  | Backward
  | Forward
  | Up
  | Down
  | Line_start
  | Line_end
  | Word_backward
  | Word_forward
  | Page_down
  | Page_up

type deletion =
  | Delete_backward
  | Delete_forward
  | Delete_backward_decomposing
  | Delete_word_backward
  | Delete_to_paragraph_end

type command =
  | Move of movement
  | Delete of deletion
  | Transpose
  | Insert_line_break
  | Insert_newline_after_caret
  | Yank
  | Center_selection

(* Cocoa's standard control-key bindings (StandardKeyBinding.dict).
   [key] uses DOM-style names for non-printing keys and lower-case
   letters for printing keys. Movement consumers use [shift] to extend
   the selection; shifted non-movement chords are not bindings. *)
let cocoa_command ~shift ~key ~ctrl ~alt ~meta =
  if (not ctrl) || meta then None
  else
    let key = String.lowercase_ascii key in
    let command =
    match key, alt with
    | "a", false -> Some (Move Paragraph_start)
    | "e", false -> Some (Move Paragraph_end)
    | "b", false -> Some (Move Backward)
    | "f", false -> Some (Move Forward)
    | "n", false -> Some (Move Down)
    | "p", false -> Some (Move Up)
    | "v", false -> Some (Move Page_down)
    | "h", false -> Some (Delete Delete_backward)
    | "d", false -> Some (Delete Delete_forward)
    | "k", false -> Some (Delete Delete_to_paragraph_end)
    | "t", false -> Some Transpose
    | "o", false -> Some Insert_newline_after_caret
    | "enter", false | "return", false -> Some Insert_line_break
    | "backspace", false -> Some (Delete Delete_backward_decomposing)
    | "y", false -> Some Yank
    | "l", false -> Some Center_selection
    | "b", true -> Some (Move Word_backward)
    | "f", true -> Some (Move Word_forward)
    | "backspace", true -> Some (Delete Delete_word_backward)
    | "arrowleft", false -> Some (Move Line_start)
    | "arrowright", false -> Some (Move Line_end)
    | "arrowup", false -> Some (Move Page_up)
    | "arrowdown", false -> Some (Move Page_down)
    | _ -> None
    in
    (* Shifted movement has its own Cocoa selectors, represented here by
       the same movement plus the caller's shift state. Shift does not
       implicitly extend deletion, transposition, insertion, yank, or
       centering bindings, so chords such as Ctrl+Shift+O remain free for
       application shortcuts. *)
    (match command, shift with
     | Some (Move _), _ -> command
     | Some _, true -> None
     | _ -> command)

(* Paragraph means the hard newline-delimited run, not a visual
   soft-wrapped line. Newline is one byte/code unit in every string
   representation LUI uses, so scanning it is representation-safe. *)
let paragraph_bounds text pos =
  let n = String.length text in
  let pos = min (max 0 pos) n in
  let rec left i =
    if i > 0 && text.[i - 1] <> '\n' then left (i - 1) else i
  in
  let rec right i =
    if i < n && text.[i] <> '\n' then right (i + 1) else i
  in
  (left pos, right pos)

(* Range deleted by deleteToEndOfParagraph:. Inside a paragraph this
   is caret .. paragraph end; at the end it consumes the newline. *)
let delete_to_paragraph_end_range text pos =
  let n = String.length text in
  let pos = min (max 0 pos) n in
  let _, hi = paragraph_bounds text pos in
  if pos < hi then Some (pos, hi)
  else if pos < n && text.[pos] = '\n' then Some (pos, pos + 1)
  else None

(* Range/replacement for transpose:. [prev]/[next] must step over the
   control's user-perceived character unit (grapheme when available)
   and stay inside [text]. The edit is expressed in the same units as
   [String.sub], so callers keep ownership of their offset model. *)
let transpose_edit text ~caret ~prev ~next =
  let len = String.length text in
  if len < 2 then None
  else
    let caret = min (max 0 caret) len in
    if caret >= len then
      let hi = len in
      let mid = prev hi in
      let lo = prev mid in
      if lo < mid && mid < hi then
        Some
          ( lo,
            hi,
            String.sub text mid (hi - mid) ^ String.sub text lo (mid - lo) )
      else None
    else if caret = 0 then
      let a = caret in
      let mid = next a in
      let b = next mid in
      if a < mid && mid < b then
        Some
          ( a,
            b,
            String.sub text mid (b - mid) ^ String.sub text a (mid - a) )
      else None
    else
      let a = prev caret in
      let b = next caret in
      if a < caret && caret < b then
        Some
          ( a,
            b,
            String.sub text caret (b - caret) ^ String.sub text a (caret - a) )
      else None
