(** One agent protocol for every host.

    A request is a flat JSON object naming an [op]; the reply is one JSON
    object with ["ok"]. Hosts only carry request and reply strings: the
    operations, selectors and node lookups are answered here, against the
    runtime's retained tree, so a script that drives one backend drives all
    of them. Selectors use the Drive scenario grammar ([id:N], [kind:name],
    [ext:identifier], [text:needle], [prop:name=value], [prop:name=prefix*],
    conjunctions joined with [&]; a bare number is an id and a bare word is
    a text needle).

    A request the agent cannot satisfy (malformed JSON, unknown op, no
    matching node, an event the node does not handle) is answered with
    [{"ok":false,"error":...}] and changes nothing. An exception raised by
    an application handler while an action runs is not caught: it reaches
    the host as a refused call, exactly like a refused native event.

    Version 2 adds deterministic clock control, an accepted-input journal,
    provenance and flush evidence queries, evidence checkpoints, and shadow
    replay. Replay constructs a fresh reducer application against an accepting
    in-memory backend and compares trees; it never rewinds or mutates the live
    application. Applications expose that shadow only when created with
    [Lui_app.create_replayable]. *)

val protocol : string
val version : int

(** Every operation the protocol defines, in a stable order. [hello]
    advertises the target-specific subset: uncertified targets omit [replay]. *)
val operations : string list

type clock_action =
  | Clock_pause
  | Clock_resume
  | Clock_advance of float
  | Clock_settle of int

type journal_step =
  | Input_event of Lui_protocol.event
  | Clock_step of clock_action

type journal_entry = {
  entry_sequence : int;
  entry_op : string;
  entry_selector : string option;
  entry_node : int option;
  entry_step : journal_step;
  entry_generation_before : int;
  entry_generation_after : int;
  entry_clock_before : float option;
  entry_clock_after : float option;
  entry_timers_fired : int;
  entry_patch_nodes : int list;
}

type session_checkpoint = {
  checkpoint_id : int;
  checkpoint_generation : int;
  checkpoint_journal_length : int;
  checkpoint_clock : float option;
  checkpoint_tree : string;
}

type target = {
  host : string;
  runtime : Lui_runtime.application;
  dispatch : Lui_protocol.event -> unit;
  flush : unit -> unit;
  clock : Lui_clock.t option;
  release : unit -> unit;
  spawn_shadow : (unit -> target) option;
  journal : journal_entry list ref;
  journal_next_sequence : int ref;
  checkpoints : (int, session_checkpoint) Hashtbl.t;
  next_checkpoint_id : int ref;
}

(** A target that dispatches through [Lui_app.dispatch_event] and flushes
    after every action and before every query. Prefer this constructor over
    filling [target] directly so session journal, clock, checkpoint and
    shadow-replay ownership are initialized consistently. *)
val app_target : ?host:string -> ('model, 'action) Lui_app.reducer_app -> target

val handle : target -> string -> string
