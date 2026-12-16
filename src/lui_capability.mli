(** Typed identity and admission for asynchronous completions.

    A subsystem that starts work which may complete later mints a capability
    from one door before the work leaves the application. The completion is
    admitted only through {!deliver}. The door is intentionally small: it does
    not schedule work, serialize payloads, or own application state; it only
    decides whether one completion still has the right to touch that state. *)

type owner =
  | Node_owner of int
  | Resource_owner of string
  | Service_owner of string

type capability_class =
  | Read_completion
  | Write_completion
  | Effect_completion
  | Timer_completion
  | Retention_completion

type ordering =
  | Unordered
  | Ordered

type capability = private {
  capability_session : int;
  capability_generation : int;
  capability_owner : owner;
  capability_class : capability_class;
  capability_ordering : ordering;
  capability_sequence : int;
  capability_ticket : int;
}

type refusal =
  | Invalid_identity
  | Owner_retired
  | Door_suspended
  | Wrong_class
  | Wrong_sequence

type door

(** [create_door ~session ()] starts generation [1]. Session values should be
    unique within the process; the door does not guess or allocate them
    globally. *)
val create_door : session:int -> unit -> door

val session : door -> int
val generation : door -> int

(** Advance the generation and invalidate every outstanding capability. *)
val advance_generation : door -> int

(** Suspending invalidates outstanding work. A completion that arrives while
    suspended is consumed and refused as [Door_suspended]; resuming never
    revives it. *)
val suspend : door -> unit
val resume : door -> unit
val suspended : door -> bool

(** Registering is idempotent but never resurrects a retired owner: owner
    values must identify an incarnation, not a reusable mutable object. *)
val register_owner : door -> owner -> unit
val retire_owner : door -> owner -> unit
val owner_active : door -> owner -> bool

(** [mint door owner class_] creates a fresh capability for an active owner.
    Ordered capabilities receive monotonically increasing sequence numbers per
    owner and class. Raises [Invalid_argument] when the owner is retired or
    unknown. Minting while suspended is allowed so callers can preserve one
    construction order, but its completion can never be admitted unless the
    door resumes first. *)
val mint : ?ordering:ordering -> door -> owner -> capability_class -> capability

(** Cancel one outstanding capability. Cancellation is idempotent. *)
val cancel : door -> capability -> unit

(** Admit a completion for [expected_class]. A successful delivery consumes
    the capability. A refused delivery consumes the capability so a queued
    completion cannot be replayed. Cancellation or invalidation records an
    ordered sequence as skipped because its effect will never be applied, so
    discarded work cannot permanently stall the stream. When an ordered
    completion arrives ahead of its predecessor, that broken completion and
    every later ordered completion for the same owner and class are
    invalidated; the missing earlier completion may still arrive, and no
    ordered effect is applied out of issue order. *)
val deliver :
  door -> capability -> capability_class -> (unit, refusal) result

val refusal_message : refusal -> string
val owner_name : owner -> string
val class_name : capability_class -> string
