(** Application lifecycle: wires a [Lui_protocol.backend], a reducer over
    your model, and a [view] function into a running application.
    [create backend model reducer view] builds the app, [send] dispatches
    actions through the reducer, [flush] emits pending patch batches, and
    [dispose] tears down signal scopes and the runtime. *)

type lifecycle_state = Running | Disposing | Disposed
type ('model, 'action) reloadable_view_state = {
  reload_model_source : 'model Signal.signal;
  reload_view_scope : Signal.scope ref;
  reload_state_scope : Signal.scope;
  reload_state_scopes : (string, Signal.scope) Hashtbl.t;
  reload_view_node : int ref;
  reload_session :
    (Lui_ui.ui_context -> 'model Signal.signal -> ('action -> bool) ->
     Lui_elements.t)
    Lui_hot_reload.hot_reload_session;
}
type ('model, 'action) reducer_app = {
  app_scheduler : Signal.scheduler;
  app_runtime : Lui_runtime.application;
  app_scope : Signal.scope;
  app_read_model : unit -> 'model;
  app_send_action : 'action -> bool;
  app_root_node : int;
  app_lifecycle_state : lifecycle_state ref;
  app_reload_state : ('model, 'action) reloadable_view_state option;
  app_spawn :
    (Lui_protocol.backend -> ('model, 'action) reducer_app) option;
}
val reduce : 'a Signal.state -> ('a -> 'b -> 'a) -> 'b -> unit
val restore_state_scopes :
  ('a, Signal.scope) Hashtbl.t -> ('a, Signal.scope) Hashtbl.t -> bool
val prune_state_scopes :
  ('a, Signal.scope) Hashtbl.t -> ('a, 'b) Hashtbl.t -> bool

(** [virtual_rows] overrides bounded row-source support without changing the
    backend's semantic platform profile. It defaults to true for Web,
    SwiftUI and Kotlin, and false for Generic hosts. Native embedding code must
    pass its negotiated capability before the view is mounted. *)
val create_with_extensions :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  Lui_extension.extension_registry ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app

(** Like {!create_with_extensions}, but certifies that the initial model,
    reducer and view closure are safe to re-run for shadow replay: they do not
    mutate or depend on external mutable state, hidden process state,
    wall-clock time, or host navigation. *)
val create_replayable_with_extensions :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  Lui_extension.extension_registry ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app
val create :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app

(** Like {!create}, with the same closed-replay certification as
    {!create_replayable_with_extensions}. *)
val create_replayable :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app
val create_reloadable_with_extensions :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  Lui_extension.extension_registry ->
  string ->
  string ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app
val create_reloadable :
  ?virtual_rows:bool ->
  ?virtual_capabilities:Lui_virtual.capability list ->
  Lui_protocol.backend ->
  string ->
  string ->
  'a ->
  ('a -> 'b -> 'a) ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  ('a, 'b) reducer_app
val start : ('a, 'b) reducer_app -> bool
val flush : ('a, 'b) reducer_app -> bool
val dispose : ('a, 'b) reducer_app -> bool
val disposed : ('a, 'b) reducer_app -> bool

(** Create a fresh independent copy of a reducer app against [backend],
    preserving its initial model, reducer, view and extension registry. The
    caller owns starting, flushing and disposing the copy.

    A copy exists only when the app was created with
    {!create_replayable} or
    {!create_replayable_with_extensions}. That certification means the initial model,
    reducer and view closure are safe to re-run: they do not mutate or depend
    on external mutable state, hidden process state, wall-clock time, or host
    navigation. Reloadable and uncertified apps return [None]. *)
val spawn :
  ('a, 'b) reducer_app ->
  Lui_protocol.backend ->
  ('a, 'b) reducer_app option

(** Read the latest reduced model, including pending actions, without flushing
    signal publication or rendering patches. *)
val model : ('a, 'b) reducer_app -> 'a
val root_node : ('a, 'b) reducer_app -> int
val runtime : ('a, 'b) reducer_app -> Lui_runtime.application
val set_theme :
  ('a, 'b) reducer_app -> (string * Lui_ui.theme_token_value) list -> unit
val set_theme_mode : ('a, 'b) reducer_app -> Lui_ui.theme_mode -> unit
val send : ('a, 'b) reducer_app -> 'b -> bool
val dispatch_event : ('a, 'b) reducer_app -> Lui_protocol.event -> bool

(** The application clock that {!Lui_ui.after} and {!Lui_ui.every} use. *)
val clock : ('a, 'b) reducer_app -> Lui_clock.t

(** [tick_clock app ~now] is {!Lui_clock.tick} while [app] is running and
    [0] afterwards. Like {!dispatch_event}, it does not flush. *)
val tick_clock : ('a, 'b) reducer_app -> now:float -> int

(** [advance_clock app ms] is {!Lui_clock.advance} while [app] is running
    and [0] afterwards. It does not flush. *)
val advance_clock : ('a, 'b) reducer_app -> float -> int
val require_reload_state :
  ('a, 'b) reducer_app -> ('a, 'b) reloadable_view_state
val request_reload : ('a, 'b) reducer_app -> int
val reject_view :
  ('a, 'b) reloadable_view_state ->
  int ->
  string ->
  string ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  string -> int -> Lui_hot_reload.reload_status
val reload_view :
  ('a, 'b) reducer_app ->
  int ->
  string ->
  string ->
  (Lui_ui.ui_context -> 'a Signal.signal -> ('b -> bool) -> Lui_elements.t) ->
  int -> Lui_hot_reload.reload_status
