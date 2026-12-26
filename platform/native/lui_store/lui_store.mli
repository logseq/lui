(* Retained mirror of LUI patch batches for the native backend. *)

type node
type t

val create : unit -> t
val node_count : t -> int
val generation : t -> int
val revision : t -> int

(** {1 Typed dirty tracking} *)

type dirty_mask = int

val d_structure : dirty_mask (* produced child set/order changed *)
val d_layout : dirty_mask (* own flex style or measure inputs changed *)
val d_paint : dirty_mask (* scene ops changed *)
val d_semantics : dirty_mask (* a11y tree *)
val d_input : dirty_mask (* focus/selection/interactive state *)
val d_layout_kids : dirty_mask
(* a prop that rewrites the styles or order of the node's produced
   children (grid [columns], split [value], edge-inset [edge]) *)
val d_all : dirty_mask

val mask_has : dirty_mask -> dirty_mask -> bool

(** [mask_of_prop name] classifies a wire prop name into the stages it
    feeds. Unknown names return the conservative layout|paint default. *)
val mask_of_prop : string -> dirty_mask

(** Declare which pipeline stages a host-owned extension property changes.
    Install before applying its patches. Undeclared properties retain the
    conservative all-stages mask. Classifications belong to this store. *)
val set_extension_prop_mask :
  t -> identifier:string -> property:string -> dirty_mask -> unit

(** Bumped by every op that can move geometry (structure, layout or
    layout-kids masks). Pure paint churn leaves it untouched — the
    layout memo keys on it so a background flip never rebuilds the
    flex mirror. *)
val layout_rev : t -> int

(** [changes_since t rev] replays the ops applied after store revision
    [rev], oldest first, or [None] when the bounded journal no longer
    reaches that far back (consumer must resync wholesale). *)
val changes_since : t -> int -> Lui_protocol.patch_op list option

val find_identifier : t -> string -> int option
val anchor_available : t -> int -> bool
val iter_anchor_targets : t -> (int -> unit) -> unit

(** Visit retained tooltip nodes without walking the full tree. Tooltips are
    indexed incrementally because input hit paths consult them on pointer
    motion. *)
val iter_tooltips : t -> (int -> unit) -> unit
val iter_toasts : t -> (int -> unit) -> unit
(** Visit retained toast nodes without walking the full tree. *)

val has_toasts : t -> bool
(** Whether any retained toast node is present. *)

val find_opt : t -> int -> node option
val mem : t -> int -> bool
val node_id : node -> int
val node_kind : node -> string
val node_ext_id : node -> string option
val node_parent : node -> int option
val node_children : node -> int list
val node_prop : node -> string -> Lui_protocol.wire_value option
val node_revision : node -> int
val node_child_count : node -> int

val apply_batch : t -> Lui_protocol.patch_batch -> unit
(** Apply [batch] atomically. Structural ops that name missing nodes,
    remove a child from the wrong parent, or would create a parent-cycle
    raise [Invalid_argument] with op context and leave the store
    unchanged so the host can reject the batch and resync. Property ops
    on missing nodes are ignored. *)

val apply_op : t -> Lui_protocol.patch_op -> unit

(* Incremental invalidation: ids touched since the last drain,
   sorted ascending. A drop marks the removed id and its old parent. *)
val drain_dirty : t -> int list

(** Same drain, with the OR-ed mask of everything that touched the id. *)
val drain_dirty_masked : t -> (int * dirty_mask) list

val peek_dirty : t -> int -> bool

(** [peek_dirty_mask t id] is the pending mask for [id] (0 when clean). *)
val peek_dirty_mask : t -> int -> dirty_mask

val kind : t -> int -> string

(** Editable text kinds have an intrinsic line height even when empty. *)
val is_editable_text_kind : string -> bool

val ext_id : t -> int -> string option
val parent : t -> int -> int option

(** Parent id, or zero at the root/for a missing node. This sentinel
    form avoids an option allocation in frame-hot paint paths. *)
val parent_id : t -> int -> int
val children : t -> int -> node list
val child_ids : t -> int -> int list

(** [exists_child t id f] is true when [f] returns true for any direct child
    id of [id]. It walks the intrusive child links without materializing the
    child list or allocating the missing-node option. [f] must not apply a
    store patch or otherwise mutate the child links while the walk is active. *)
val exists_child : t -> int -> (int -> bool) -> bool
val child_count : t -> int -> int

(** [child_id_at t id i] is the [i]-th child id of [id], or [-1] when
    out of range or [id] is unknown. Walks from the nearer end —
    O(min(i, count-i)); per-frame window slices come from the layout
    engine's mounted-window snapshot instead. *)

val child_id_at : t -> int -> int -> int
val last_child_id : t -> int -> int option
val prop : t -> int -> string -> Lui_protocol.wire_value option

(** [mem_prop t id name] is whether [id] carries [name], without
    materializing its value. *)
val mem_prop : t -> int -> string -> bool

(** [string_prop_equal t id name expected] compares a string-valued
    property in place. Wrongly typed, missing, and unknown nodes are
    false. *)
val string_prop_equal : t -> int -> string -> string -> bool

val bool_prop : t -> int -> string -> bool

(** Whether the node or an ancestor suspends subtree interaction. *)
val inert_in_chain : t -> int -> bool
val string_prop : t -> int -> string -> string option
val float_prop : t -> int -> string -> float option
val int_prop : t -> int -> string -> int option
val depth : t -> int -> int
val root_ids : t -> int list

(** Visit each node once in preorder without materializing child lists.
    [descend id = false] visits [id] but skips its descendants. *)
val iter_preorder : ?root:int -> ?descend:(int -> bool) -> t -> (int -> unit) -> unit

val preorder : ?root:int -> t -> int list
val all_nodes : t -> node list
