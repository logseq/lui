(** Composer: the accessible send/stop input capsule.

    Built on [Lui_element_combine.composer]. While [generating]
    publishes [true] a labelled stop control appears and send stays
    disabled. The draft [text] signal is borrowed host state — it
    survives streaming updates and supports controlled reset. *)

open Lui_elements

(** Optional platform file/photo/camera picker wiring. With [picker],
    the attach control drives an internal request token and the host
    receives the encoded batch string via [on_picked] — decode it with
    [Lui_picked_files.decode] and copy/import files BEFORE
    acknowledging. The library never auto-acks a pick: echo the batch's
    request token through [picker_completion] when the import settles
    (success or error); a stale token that does not match the
    outstanding request is ignored by the backend. A [Dismiss] cancels
    any outstanding request automatically unless [picker_completion] is
    supplied (then the host acknowledges it too). Without [picker],
    [on_attach] is a plain callback for host-supplied pickers. *)
type picker = {
  source : file_picker_source;
  types : string option;   (* UTI list, comma-separated *)
  accept : string option;  (* web accept filter *)
  multiple : bool;
}

val composer :
  ?key:string ->
  ?label:string ->
  ?placeholder:string ->
  ?submit_on_enter:bool ->
  ?autofocus:bool ->
  ?autofocus_signal:bool Signal.signal ->
  ?send_label:string ->
  ?stop_label:string ->
  ?attach_label:string ->
  draft:string Signal.signal ->
  generating:bool Signal.signal ->
  ?send_disabled:bool Signal.signal ->
  ?disabled_reason:string Signal.signal ->
  ?status:t ->
  ?preface:t ->
  ?attachments:t ->
  ?attachments_visible_signal:bool Signal.signal ->
  ?controls:t list ->
  ?trailing_controls:t list ->
  ?picker:picker ->
  ?on_picked:(string -> unit) ->
  ?on_picker_dismiss:(unit -> unit) ->
  ?picker_completion:Lui_elements.file_picker_token Signal.signal ->
  ?on_attach:(unit -> unit) ->
  on_input:(string -> unit) ->
  on_send:(unit -> unit) ->
  ?on_stop:(unit -> unit) ->
  unit ->
  t
(** - [on_send] fires on the send button and (with [submit_on_enter])
      on Enter; [on_stop] renders a stop control only while
      [generating].
    - [send_disabled] is OR'd with [generating]; [disabled_reason]
      greys the field and explains why on the feedback line; [status]
      is a free slot for errors/notices.
    - [controls]/[trailing_controls] flank the action row around the
      library's attach/stop controls (account select, refresh, retry).
    - No attach control mounts unless [picker] or [on_attach] is given.
    - Enter, the send button and [send_disabled] share one gate:
      [generating] or [send_disabled] or a non-empty [disabled_reason]
      disables the control AND swallows submits (no drop, no queue).
    - [autofocus_signal] is edge-triggered: each boolean transition is a
      composer focus request, so hosts can toggle it for repeated requests. *)
