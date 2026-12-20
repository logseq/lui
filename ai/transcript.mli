(** Transcript: a keyed message list with tail-follow autoscroll.

    Rows keep identity across reordering, duplication and streaming
    updates of the same {!Model.item.id}. Items render strictly in the
    order the host supplies — the transcript never sorts. *)

open Lui_elements

(** Tail-follow contract. {!Anchored} (the default) mounts
    [virtual_list] — the virtualized message list — and drives the
    scroll contract ([scroll-target]/[scroll-anchor]/[scroll-token]
    plus [visible-range] tracking) implemented by virtualizing
    backends; {!Anchored_list} mounts [list] instead. {!Host_driven}
    mounts the chosen container and hands scrolling to the host —
    e.g. a web extension that tracks the scroll offset and calls
    [scrollIntoView] on the row carrying the key. *)
type viewport =
  | Anchored
  | Anchored_list
  | Host_driven of host_viewport

and host_viewport = {
  container : [ `list | `virtual_list ];
  at_bottom : bool Signal.signal;
      (** Borrowed: must publish [true] while the viewport's tail is
          within reach; the transcript latches its internal pin from it.
          The signal is never retained or disposed by the library. *)
  scroll_to : key:string -> animated:bool -> unit;
      (** Called on the signal push path when the transcript wants the
          row carrying [KeyValue key] brought into view. [animated]
          distinguishes user jumps from live follow. *)
}

val transcript :
  ?key:string ->
  ?viewport:viewport ->
  ?overscan:int ->
  ?item_extent:float ->
  ?content_width:int ->
  ?row_gap:int ->
  ?row_padding_vertical:int ->
  ?content_padding_vertical:int ->
  ?group_tools:bool ->
  ?render_item:(Model.item Signal.signal -> t option) ->
  ?render_attachment:(Model.attachment -> t) ->
  ?item_class:(Model.item -> string) ->
  ?item_data_attrs:(Model.item -> (string * string) list) ->
  ?container_class:string ->
  ?container_data_attrs:(string * string) list ->
  ?item_actions:(Model.item Signal.signal -> t) ->
  ?on_retry:(Model.id -> unit) ->
  ?retry_label:string ->
  ?on_load_full:(Model.id -> unit) ->
  ?load_full_label:(Model.item -> string) ->
  ?on_reach_top:(unit -> unit) ->
  ?scroll_start_threshold:float ->
  ?scroll_end_threshold:float ->
  ?scroll_animated:bool ->
  ?container_data_attrs_signal:(string * string) list Signal.signal ->
  ?on_scroll_completed:(Lui_elements.scroll_completed -> unit) ->
  messages:Model.item list Signal.signal ->
  unit ->
  t
(** Keyed message list plus tail-follow autoscroll and a "Jump to
    latest" affordance while unpinned.

    - Consecutive [Tool_call] items collapse into one "Working on N
      steps" / "Worked through N steps" section ([group_tools], default
      [true]); the section auto-expands while any call is active and
      stays user-toggleable, keyed by the first member's id.
    - [render_item] is consulted for both single items and grouped tool
      children. Returning [None] uses the built-in body. Group children keep
      their item identity and use non-interactive containers, so host tool
      accordions and controls are not nested inside list-item buttons.
    - [on_retry] adds a resend control on [`uncertain] items (labelled
      [retry_label], default ["Retry same message"]); [item_actions]
      mounts host actions per row (copy, etc.) and receives the borrowed
      item signal so callbacks read current content.
    - [on_load_full] is the lazy-payload action shown on items with
      [truncated] or a truncated tool output; [load_full_label] names it
      (default ["Load full item"]).
    - [on_reach_top] fires when the first transcript row becomes visible
      after the user leaves the bottom-follow state, and on the rising edge of
      the scroll viewport reaching its top edge (history paging). When older
      rows are prepended before the viewport leaves that edge, the transcript
      scrolls the previous first row back to the top instead of letting the
      inserted rows shift the reading position.
    - [scroll_start_threshold]/[scroll_end_threshold] override the exact
      one-point edge distances used for top/bottom edge events on backends
      that implement geometric edge tracking. Supplying
      [scroll_start_threshold] also disables the legacy first-visible-row
      approximation, so [on_reach_top] follows the geometric start edge.
    - [row_gap] is the spacing between transcript rows (default [12]),
      [row_padding_vertical] is the vertical padding inside each row wrapper
      (default [4]), and [content_padding_vertical] is vertical padding on the scroll container (default [0]). They are layout-only and apply identically
      to list and virtual-list viewports.
    - [container_class]/[container_data_attrs] land on the scroll
      container itself (list or virtual_list) for host CSS/locators;
      [item_class]/[item_data_attrs] land on each item, including grouped
      children. Data attributes update from the current item signal without
      remounting its body. *)

val item_row : Model.item -> t
(** A single message row mounted outside [transcript] (previews). *)
