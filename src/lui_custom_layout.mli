(** Host-measured layout of a bounded group of children (ADR 0016).
    All units are logical. Coordinates start at the content box's top left. *)

type sizing =
  | Intrinsic
  | Constrained
  | Fixed of { width : float; height : float }
  | Aspect_ratio of float
(** [Intrinsic] queries the natural width, [Constrained] needs only a
    height at the allocated width. [Fixed] and [Aspect_ratio] (width
    divided by height) need no queries. *)

type size = { width : float; height : float }
type frame = { x : float; y : float; width : float; height : float }
type plan = { height : float; frames : frame array }
type algorithm = {
  widths : width:float -> ideal:float option array -> float array;
  layout : width:float -> sizes:size array -> plan;
}
(** Both callbacks are synchronous and pure. [ideal] contains [Some] for
    intrinsic and fixed children. Input and output order is source order. *)

type error =
  | Invalid_width
  | Too_many_children
  | Invalid_sizing of int
  | Invalid_measurement of int
  | Invalid_allocation of int
  | Invalid_count
  | Invalid_height
  | Invalid_frame of int
  | Callback_failed of exn

val max_children : int

val plan :
  width:float -> children:sizing array ->
  natural_width:(int -> float) -> height_at:(int -> width:float -> float) ->
  algorithm -> (plan, error) result
(** Nothing is placed on failure. Widths must be positive and preserved.
    Only intrinsic and constrained children may stretch in height. Frames
    can overlap. Empty input produces height zero without callbacks. *)
