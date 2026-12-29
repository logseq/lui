(** Compile portable Tailwind utilities into existing LUI properties.
    Unsupported tokens are reported together in source order. *)
type t = private {
  container : string option;
  rules : Lui_responsive.rule list;
}

val parse : ?class_list:(string * bool) list -> string -> (t, string list) result
val parse_exn : ?class_list:(string * bool) list -> string -> t
