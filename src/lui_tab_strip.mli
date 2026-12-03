(** First-class tab strip (ADR 0008): application-owned tabs with
    selection, close, reorder, inline rename and overflow behaviour,
    built on existing elements so every backend renders it today.

    The model is application-owned: a list of stable string ids with
    per-tab title/icon/dirty/activity/attention badges and a closable
    flag, plus the selected id. The event vocabulary — [on_tab_selected],
    [on_tab_closed], [on_tab_moved], [on_tab_renamed],
    [on_tab_rename_requested], [on_new_tab] — mirrors the wire events
    [tab-selected]/[tab-closed]/[tab-moved]/[tab-renamed]/
    [new-tab-requested] the split extension already uses, so a tab strip
    and a split pane are interchangeable hosts for the same tab model.

    Reorder: with [~tab_width] (fixed-width tabs) pointer drag moves a
    tab live — siblings slide aside through the keyed reorder, which
    backends with layout animation (FLIP) interpolate; drop commits
    [on_tab_moved] with the final index. Dragging out of the strip is
    cancellable without side effects. Without [~tab_width] tabs size to
    their content and drag reordering is disabled: index arithmetic needs
    geometry only the backend measures, which is why the ADR makes FLIP
    measurement a backend obligation.

    Overflow: the strip scrolls horizontally once the tabs exceed the
    available width; labels clip rather than ellipsize. *)

type tab = {
  id : string;  (** stable, application-assigned *)
  title : string;
  icon : Lui_elements.icon option;
  dirty : bool;  (** unsaved-changes dot *)
  activity : bool;  (** ongoing-activity dot *)
  attention : bool;  (** attention-requesting badge *)
  closable : bool;
}

val tab :
  ?icon:Lui_elements.icon ->
  ?dirty:bool ->
  ?activity:bool ->
  ?attention:bool ->
  ?closable:bool ->
  id:string ->
  title:string ->
  unit -> tab

val tab_strip :
  ?key:string ->
  ?tab_width:int ->
  ?editing:string ->
  ?on_tab_selected:(string -> unit) ->
  ?on_tab_closed:(string -> unit) ->
  ?on_tab_moved:(string -> int -> unit) ->
  ?on_tab_renamed:(string -> string -> unit) ->
  ?on_tab_rename_requested:(string -> unit) ->
  ?on_new_tab:(unit -> unit) ->
  ?accessibility_identifier:string ->
  tabs:tab list ->
  selected:string ->
  unit -> Lui_elements.t
(** [tab_strip ~tabs ~selected ()] renders the strip.

    [~editing] is the id of the tab in inline rename: the strip swaps the
    label for a text field, committing [on_tab_renamed] on submit;
    dismissal without submit cancels. Entering rename is
    application-owned — double-click on a tab reports
    [on_tab_rename_requested] so the app can set [~editing].

    [~tab_width] fixes every tab's width in points and enables drag
    reordering (see the module documentation). *)
