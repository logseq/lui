(* Native backend assembly: a Lui_protocol.backend whose apply_batch
   mirrors patches into the store and schedules a repaint, plus the
   paint→render pipeline shared by the window loop and headless tests.

   The window/event loop lives in the app driver; this module is the
   pure part: apply → layout → paint → pixels, so headless tests can
   drive it without a display. *)

(* A renderer evaluates a scene into pixels (CPU today, GL later). *)
val stability : [ `Experimental ]
(** The self-drawn OCaml native backend is experimental. Existing host
    defaults remain unchanged; applications select this backend explicitly. *)

type renderer = {
  render : Lui_scene.t -> Bytes.t; (* premultiplied BGRA, width*height*4 *)
  name : string;
}

(* Text measure the host forwards to the layout engine on every sync:
   [id text offered_w offered_h] reports the intrinsic size of [text]
   on node [id] in device px. Offered dims may be NaN when the engine
   leaves the axis unconstrained; [None] means "no intrinsic size". *)
type text_measure = int -> string -> float -> float -> (float * float) option

(* The slice of a layout engine the host drives. [Lui_layout]
   satisfies this signature; declaring it here keeps the host decoupled
   from the concrete engine. *)
module type LAYOUT_ENGINE = sig
  type t

  val create : unit -> t

  val sync :
    ?scale:float -> ?measure:text_measure ->
    ?text_flow:(int -> float -> Lui_paint.text_flow_layout option) ->
    ?image_measure:(int -> (float * float) option) -> ?hidden:(int -> bool) ->
    ?ctx_anchor:(float * float) ->
    ?vport:(int -> (float * float) option) ->
    ?anchor_shift:(int -> float * float) ->
    width:float -> height:float -> t -> Lui_store.t -> unit

  val invalidate : t -> unit
  (** Drop any cached layout state so the next {!sync} rebuilds — see
      {!Lui_host.invalidate_layout}. *)

  val layout_hook : t -> int -> Lui_paint.placement

  val rect : t -> int -> Lui_scene.rect option
  val fit_child_hidden : t -> int -> bool

  (* Virtual-list surface: engines without virtualization return
     [[]]/[None] everywhere, which reproduces the unwindowed path. *)
  val vlists : t -> int list
  val mounted_range : t -> int -> (int * int) option
  val mounted_children : t -> int -> int list option
  val virtual_extent : t -> int -> float option
  val virtual_item_rect : t -> int -> index:int -> Lui_scene.rect option
  val virtual_index_of_key : t -> Lui_store.t -> int -> string -> int option
  val virtual_index_of_id : t -> Lui_store.t -> int -> int -> int option
  val virtual_view : t -> int -> (float * float) option

  (** Pending anchor correction in device px, consume-on-read: how far
      the row at the viewport top moved because rows above it measured
      off-estimate. Add it to the list's scroll offset. *)
  val virtual_take_drift : t -> int -> float

  (** Store ids whose absolute rect changed under the last {!sync};
      drained by the paint pass to re-emit only moved subtrees. *)
  val take_rect_changes : t -> (int, unit) Hashtbl.t
end

type t

val tick : t -> now:float -> unit
(** Advance the monotonic presentation clock before input and repaint.
    Promoted surfaces fade and zoom in over 150 ms (200 ms for modal
    surfaces); dismissal retains only an inert display-list snapshot until
    exit finishes. Split transitions share this clock. *)

val set_reduced_motion : t -> bool -> unit

val create :
  hooks:Lui_paint.hooks ->
  ?layout:(module LAYOUT_ENGINE) ->
  ?measure:text_measure ->
  renderer:renderer -> width:int -> height:int -> scale:float ->
  unit -> t
(** [create ~hooks ~renderer ~width ~height ~scale ()] builds a host
    holding a fresh store and scene.

    Layout: pass [~layout:(module Lui_layout)] — the production path —
    and the host owns an engine it re-syncs inside every {!repaint},
    before {!Lui_paint.paint} runs. Syncing per repaint (not per batch)
    is the cheap-correct choice: several batches may land between
    paints, and resize only marks dirty, so the engine must always see
    the current store and frame size at paint time. [?measure] is
    forwarded to each sync — production callers wire a real text
    measure (e.g. backed by [Lui_text.measure]), tests a deterministic
    stub.

    The engine's placement hook replaces [hooks.layout] only while that
    field is still {!Lui_paint.default_hooks.layout}; an explicitly
    supplied [hooks.layout] always wins, so [~hooks] overrides keep
    working — the engine still syncs, keeping {!layout_rect} fresh.

    Hit-testing (the window driver): do NOT keep a second engine —
    query laid-out rects through {!layout_rect}. Scroll-offset
    composition wraps the same placements, per the engine module's
    documented contract. *)

val store : t -> Lui_store.t
val scene : t -> Lui_scene.t
val viewport : t -> Lui_scene.rect
(** Current host viewport in device pixels, with its origin at [(0, 0)]. *)

val wants_repaint : t -> bool

val set_popup_presenter :
  t ->
  ((int -> string -> Lui_scene.rect -> (unit -> Lui_scene.t) -> bool)
   * (unit -> unit)) option ->
  unit
(** Present a promoted popup outside the parent. The scene is local
    to the popup and shares the parent's atlases. Return [false] to
    retain in-window presentation. The second callback completes each
    updated frame, even when no popups were painted. *)

val set_hidden : t -> (int -> bool) option -> unit
(** Host-owned transient visibility: [pred id] returns true for store
    nodes the layout engine should skip entirely (closed menu panels).
    [None] clears the predicate. Marks the host dirty so the change
    lands on the next repaint. *)

val set_ctx_anchor : t -> (unit -> (float * float) option) option -> unit
(** Host-owned popup anchor: the accessor returns the pointer point
    (frame px) an unanchored [context-menu] opens at, read live on each
    repaint. [None] clears it — context menus then fall back to their
    containing block. *)

val invalidate_layout : t -> unit
(** Force the layout engine's next sync to rebuild. Layout memoizes on
    the store's mutation revision plus the frame and input identities,
    so this is only needed when a function input keeps its identity
    but changes its answers — e.g. a text measure whose font stack
    finished loading, or a [hidden] predicate whose captured state
    flipped without going through {!set_hidden}. Store edits never
    need it — every applied op already bumps the revision the memo
    keys on, and sync always runs between batches, so the memo can
    never observe a half-applied tree. *)

val invalidation_count : t -> int
(** Monotonic counter bumped by every host-side input that can move
    layout output without a store revision: {!invalidate_layout},
    {!resize}, {!set_hidden}, {!set_ctx_anchor}. Epoch keys that must
    stay honest about resolved geometry mix it in. *)

val note_paint : t -> int -> unit
(** [note_paint h id] marks a node whose host-side paint inputs
    changed outside the store — interaction state the hooks report,
    an image that finished decoding. The next {!repaint} re-derives
    the fragment instead of replaying its cached ops. *)

val note_paints : t -> int list -> unit

val note_moved : t -> int -> unit
(** [note_moved h id] marks a node whose emitted rect shifted under
    unchanged props and state — a scroll subtree, a translated
    overlay. The next repaint may slide its cached ops instead of
    re-planning them. *)

val note_moveds : t -> int list -> unit

val invalidate_paint : t -> unit
(** Drop every cached paint fragment — the wholesale counterpart of
    {!note_paint} for inputs that moved globally (a theme swap under
    a stable store). *)

val apply_batch : ?animate_resize:bool -> t -> Lui_protocol.patch_batch -> bool
(** Returns [false] when the store rejects the batch (cycles, ops on
    missing nodes, wrong parent) so the runtime can resync. The store
    is left unchanged on rejection.
    [animate_resize=false] applies direct manipulation feedback, including
    dependent split corrections, without scheduling eased catch-up. *)

val resize : t -> width:int -> height:int -> scale:float -> unit

val repaint : t -> Bytes.t
(** Syncs the layout engine (when present) on the current store, runs
    the paint pass and renders the scene; clears the dirty flag and
    returns the frame's premultiplied-BGRA bytes. *)

val layout_rect : t -> int -> Lui_scene.rect option
(** The node's flow rect from the last engine sync. Returns [None] when
    the host has no engine or the layout engine skipped the node. *)

val set_scroll_offsets : ?sticky:(Lui_store.t -> int -> bool) -> t -> epoch:(unit -> int) ->
  x:(int -> float) -> y:(int -> float) -> unit
(** Install the live scroll offsets in device pixels. Advance [epoch] on
    every offset change. [sticky] can limit sticky placement to selected
    nodes during adoption. By default every sticky node is eligible.
    The eligibility predicate should be stable for a layout revision. *)

val presented_rect : t -> int -> Lui_scene.rect option
(** Content-space layout translated by the live ancestor scroll offsets
    and sticky constraints. Clipping and popup presentation are applied
    by the paint walk. Use {!layout_rect} when computing scroll extents. *)

val paint_layout : t -> int -> Lui_paint.placement
(** The exact placement hook consumed by the paint walk, including absolute
    overrides and accumulated ancestor scroll/sticky translation. *)

val presented_frame : t -> int -> Lui_paint.frame option

val fit_child_hidden : t -> int -> bool
(** Resolve the node's paint geometry and clip against its paint
    ancestors and the window viewport, using the last synced layout.
    The clip is bounded by the viewport. Promoted popups start a fresh
    clip at the viewport. Use [Lui_scene.rect_empty] to test for an empty rect since
    clipping preserves the intersection on each axis independently. *)

val presented_frame_at_scroll :
  t -> scrollport:int -> x:float -> y:float -> int -> Lui_paint.frame option
(** Project the frame at absolute device-pixel offsets in one scrollport,
    using the last synced layout and the same clip rules as
    {!presented_frame}. Available with the default layout hook. *)

val reveal_below_sticky : t -> scrollport:int -> x:float -> y:float -> int -> float
(** Adjust a proposed vertical focus-reveal offset in device pixels if a
    later-painted, opaque top-sticky box in the scrollport fully covers the
    target's visible frame. Available with the default layout hook. *)

val set_vport : t -> (int -> (float * float) option) -> unit
(** Install the virtual-list viewport feed: [f id] reports the node's
    content-space visible range (start, extent, device px) — the scroll
    offset for a directly-scrolled list, or the on-screen clip mapped
    into the list's content when an outer scroller clips it. Evaluated
    inside every engine sync, including memo hits. *)

val set_anchor_shift : t -> (int -> float * float) -> unit
(** Supply each node's visual translation in device pixels. Retained anchor
    positioning reads this on repaint without rebuilding the document. *)

(** {2 Virtual lists}

    Forwards to the layout engine's virtual-list surface; all answer
    [[]]/[None] when no engine is installed. *)

val layout_vlists : t -> int list
val layout_mounted_range : t -> int -> (int * int) option
val layout_mounted_children : t -> int -> int list option
val layout_virtual_extent : t -> int -> float option
val layout_virtual_item : t -> int -> index:int -> Lui_scene.rect option
val layout_virtual_index_of_key : t -> int -> string -> int option
val layout_virtual_index_of_id : t -> int -> int -> int option
val layout_virtual_view : t -> int -> (float * float) option

(** Consume-on-read anchor correction in device px; the driver adds it
    to the list's scroll offset so the top row keeps its screen
    position while variable heights settle. *)
val layout_take_drift : t -> int -> float

val backend : t -> Lui_protocol.platform_profile -> Lui_protocol.backend
