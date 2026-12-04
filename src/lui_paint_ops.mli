(** Typed vector paint operations. Each operation is self-contained: there
    is no save/restore or mutable painter state on the wire. *)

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

val valid_operations : operation list -> bool
val encode : operation list -> string
val decode : string -> operation list
