(** Shared platform text-editing key interpretation for custom text
    controls. *)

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

val cocoa_command :
  shift:bool -> key:string -> ctrl:bool -> alt:bool -> meta:bool -> command option
(** Interpret a key chord using macOS Cocoa's standard control-key
    text-editing bindings. [key] uses DOM-style names for non-printing
    keys and lower-case letters for printing keys. Movement consumers use
    [shift] to extend selection; shifted non-movement chords are not Cocoa
    editing bindings. *)

val paragraph_bounds : string -> int -> int * int
(** Hard newline-delimited paragraph bounds around a byte/code-unit
    offset. *)

val delete_to_paragraph_end_range : string -> int -> (int * int) option
(** Range deleted by Cocoa [deleteToEndOfParagraph:]. *)

val transpose_edit :
  string ->
  caret:int ->
  prev:(int -> int) ->
  next:(int -> int) ->
  (int * int * string) option
(** Range and replacement for Cocoa [transpose:], in the caller's string
    units. [prev]/[next] step over the user-perceived character unit. *)
