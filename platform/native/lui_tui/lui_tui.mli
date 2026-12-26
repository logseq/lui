(** Keyboard-driven terminal host for a single LUI application. *)
type t
type key =
  | Text of string | Paste of string | Ctrl of char
  | Enter | Escape | Tab | Backtab | Up | Down | Left | Right
  | Home | End | Page_up | Page_down | Backspace | Delete

val create : cols:int -> rows:int -> unit -> t
val backend : t -> Lui_protocol.backend
val size : t -> int * int
val clip : cols:int -> string -> string
(** Sanitize as single-line text and keep the longest whole-grapheme
    prefix that fits. Non-positive budgets return the empty string. *)

val resize : t -> cols:int -> rows:int -> unit
val snapshot : t -> string
(** Plain viewport without ANSI escapes or trailing blank rows. *)

val handle : t -> ('m, 'a) Lui_app.reducer_app -> key -> unit
(** Send one key through default bindings and flush synchronously. *)

val stop : t -> unit
val run :
  ?on_key:(key -> bool) ->
  ?on_resize:(cols:int -> rows:int -> unit) ->
  ?on_tick:(unit -> unit) ->
  t -> ('m, 'a) Lui_app.reducer_app -> unit
(** Start the app and run on a POSIX TTY. Return on EOF, Ctrl+C or [stop].
    The caller owns disposal. [on_key] returns true to consume a key.
    [on_resize] receives initial dimensions and subsequent changes. *)

module Decoder : sig
  type t
  val create : unit -> t
  val feed : t -> string -> key list
  val timeout : t -> key list
  (** Resolve a pending standalone Escape after an input pause. *)
end
