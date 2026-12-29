(** Layout inputs shared by retained containers. Lengths use host logical units. *)
type track = Auto | Px of int | Fr of int
type columns = Adaptive of int | Tracks of track list
type target = Row | Column | Columns of int
type rule = { min_width : int; min_height : int; target : target }

val at : ?width:int -> ?height:int -> target -> rule
(** Both minima are inclusive. The last matching rule wins. *)

val encode_columns : columns -> string
val encode_tracks : track list -> string
val encode_query : rule list -> string
val parse_columns : string -> columns option
val parse_tracks : string -> track list option
val parse_query : string -> rule list option
val resolve_query : width:float -> height:float -> string -> target option
(** Pass zero for an unconstrained dimension. *)
