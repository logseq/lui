(* Smoke tests for the lui OCaml runtime: protocol helpers, the element DSL,
   and the Lui_app reducer-app lifecycle against a recording backend. *)

let batches = ref []

let recording_backend () =
  batches := [];
  {
    Lui_protocol.backend_profile = Lui_protocol.generic_profile ();
    apply_batch = (fun batch -> batches := batch :: !batches; true);
  }

let all_ops () = List.concat_map (fun (b : Lui_protocol.patch_batch) -> b.ops)
                   (List.rev !batches)

let flush_app app = ignore (Lui_app.flush app)

let todo_view _context model_source send =
  let items = Signal.sample model_source in
  Lui_elements.column ~gap:8
    (Lui_elements.text ~value:"Todos" []
     :: List.map
          (fun (item : string) ->
             Lui_elements.row
               [ Lui_elements.text ~value:item [];
                 Lui_elements.button ~text:"Done"
                   ~on_press:(Lui_elements.press send (`Done item)) [] ])
          items)

let todo_reducer model action =
  match action with
  | `Done item -> List.filter (fun x -> x <> item) model
  | `Add item -> model @ [ item ]

(* Scenario fixtures re-render on model change: content that must update
   sits under a dyn bound to the model source, since a bare Signal.sample
   does not subscribe the view. *)
let todo_drive_view _context model_source send =
  Lui_elements.column ~gap:8
    [ Lui_elements.text ~value:"Todos" [];
      Lui_elements.dyn ~equal:( = )
        (fun (items : string list) ->
           Lui_elements.column ~gap:8
             (List.map
                (fun item ->
                   Lui_elements.row
                     [ Lui_elements.text ~value:item [];
                       Lui_elements.button ~text:"Done"
                         ~on_press:(Lui_elements.press send (`Done item)) [] ])
                items))
        model_source ]

(* Counter fixture shared with the counter.drive scenario. *)
let counter_view _context model_source send =
  Lui_elements.column
    [ Lui_elements.dyn ~equal:( = )
        (fun n ->
           Lui_elements.text ~value:("count=" ^ string_of_int n) [])
        model_source;
      Lui_elements.button ~text:"Increment"
        ~on_press:(Lui_elements.press send `Increment) [] ]

let counter_reducer model `Increment = model + 1

(* TEST DECISION: KEEP — protects the stable asynchronous identity/order
   contract at the pure door boundary; no existing coverage exercises wrong
   sessions, cancellation, suspension, owner retirement, or ordered delivery. *)
let test_capability_door () =
  let door = Lui_capability.create_door ~session:7 () in
  let owner = Lui_capability.Service_owner "fetch" in
  Lui_capability.register_owner door owner;
  let read = Lui_capability.mint door owner Lui_capability.Read_completion in
  Alcotest.(check bool) "minted capability is admitted" true
    (Lui_capability.deliver door read Lui_capability.Read_completion = Ok ());
  Alcotest.(check bool) "consumed capability cannot repeat" true
    (Lui_capability.deliver door read Lui_capability.Read_completion
     = Error Lui_capability.Invalid_identity);

  let wrong_endpoint =
    Lui_capability.mint door owner Lui_capability.Write_completion
  in
  Alcotest.(check bool) "wrong class is refused" true
    (Lui_capability.deliver door wrong_endpoint Lui_capability.Read_completion
     = Error Lui_capability.Wrong_class);

  let first = Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Effect_completion in
  let second = Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Effect_completion in
  Alcotest.(check bool) "ordered completion cannot skip ahead" true
    (Lui_capability.deliver door second Lui_capability.Effect_completion
     = Error Lui_capability.Wrong_sequence);
  Alcotest.(check bool) "first ordered completion remains ordered" true
    (Lui_capability.deliver door first Lui_capability.Effect_completion = Ok ());

  let cancelled = Lui_capability.mint door owner Lui_capability.Timer_completion in
  Lui_capability.cancel door cancelled;
  Alcotest.(check bool) "cancelled completion is invalid" true
    (Lui_capability.deliver door cancelled Lui_capability.Timer_completion
     = Error Lui_capability.Invalid_identity);

  (* TEST DECISION: KEEP — protects the ordered-completion liveness contract.
     Discarded work must never apply its effect, but it also must not leave a
     permanent sequence gap that rejects every later completion. *)
  let skipped_first =
    Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Timer_completion
  in
  let skipped_second =
    Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Timer_completion
  in
  Lui_capability.cancel door skipped_first;
  Alcotest.(check bool) "cancelled ordered work does not stall the stream" true
    (Lui_capability.deliver door skipped_second Lui_capability.Timer_completion
     = Ok ());

  let before_suspend = Lui_capability.mint door owner Lui_capability.Read_completion in
  Lui_capability.suspend door;
  Alcotest.(check bool) "suspension invalidates outstanding work" true
    (Lui_capability.deliver door before_suspend Lui_capability.Read_completion
     = Error Lui_capability.Invalid_identity);
  let during_suspend = Lui_capability.mint door owner Lui_capability.Read_completion in
  Alcotest.(check bool) "suspended delivery is refused once" true
    (Lui_capability.deliver door during_suspend Lui_capability.Read_completion
     = Error Lui_capability.Door_suspended);
  Lui_capability.resume door;
  let after_resume = Lui_capability.mint door owner Lui_capability.Read_completion in
  Alcotest.(check bool) "resume admits fresh work" true
    (Lui_capability.deliver door after_resume Lui_capability.Read_completion = Ok ());

  let before_generation = Lui_capability.mint door owner Lui_capability.Read_completion in
  let ordered_before_generation =
    Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Write_completion
  in
  ignore (Lui_capability.advance_generation door);
  Alcotest.(check bool) "generation advance invalidates work" true
    (Lui_capability.deliver door before_generation Lui_capability.Read_completion
     = Error Lui_capability.Invalid_identity);
  let ordered_after_generation =
    Lui_capability.mint ~ordering:Lui_capability.Ordered door owner
      Lui_capability.Write_completion
  in
  Alcotest.(check bool) "generation advance does not stall ordered work" true
    (Lui_capability.deliver door ordered_after_generation Lui_capability.Write_completion
     = Ok ());
  Alcotest.(check bool) "invalidated earlier ordered work stays invalid" true
    (Lui_capability.deliver door ordered_before_generation Lui_capability.Write_completion
     = Error Lui_capability.Invalid_identity);

  let before_retire = Lui_capability.mint door owner Lui_capability.Read_completion in
  Lui_capability.retire_owner door owner;
  Alcotest.(check bool) "owner retirement invalidates work" true
    (Lui_capability.deliver door before_retire Lui_capability.Read_completion
     = Error Lui_capability.Invalid_identity);
  Alcotest.(check bool) "retired owner cannot mint" true
    (try ignore (Lui_capability.mint door owner Lui_capability.Read_completion); false
     with Invalid_argument _ -> true);

  let door_a = Lui_capability.create_door ~session:101 () in
  let door_b = Lui_capability.create_door ~session:102 () in
  Lui_capability.register_owner door_a owner;
  Lui_capability.register_owner door_b owner;
  let victim = Lui_capability.mint door_a owner Lui_capability.Read_completion in
  let foreign = Lui_capability.mint door_b owner Lui_capability.Read_completion in
  Lui_capability.cancel door_a foreign;
  Alcotest.(check bool) "foreign door capability cannot cancel a local ticket" true
    (Lui_capability.deliver door_a victim Lui_capability.Read_completion = Ok ())

let test_app_lifecycle () =
  let app =
    Lui_app.create (recording_backend ()) [ "write tests" ]
      todo_reducer todo_view
  in
  Alcotest.(check bool) "not disposed" false (Lui_app.disposed app);
  Alcotest.(check bool) "start" true (Lui_app.start app);
  Alcotest.(check bool) "send" true (Lui_app.send app (`Add "ship it"));
  flush_app app;
  Alcotest.(check (list string)) "model updated"
    [ "write tests"; "ship it" ] (Lui_app.model app);
  Alcotest.(check bool) "send done" true
    (Lui_app.send app (`Done "write tests"));
  flush_app app;
  Alcotest.(check (list string)) "model after done" [ "ship it" ]
    (Lui_app.model app);
  Alcotest.(check bool) "dispose" true (Lui_app.dispose app);
  Alcotest.(check bool) "disposed" true (Lui_app.disposed app);
  Alcotest.(check bool) "send after dispose" false
    (Lui_app.send app (`Add "ignored"))

let test_backend_receives_patches () =
  let app =
    Lui_app.create (recording_backend ()) []
      (fun model _action -> model)
      todo_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  Alcotest.(check bool) "column created" true
    (List.exists
       (function Lui_protocol.CreateNode (_, Lui_protocol.Column) -> true
               | _ -> false)
       ops);
  Alcotest.(check bool) "batches non-empty" true (ops <> []);
  Alcotest.(check bool) "generations positive" true
    (List.for_all (fun (b : Lui_protocol.patch_batch) -> b.generation > 0)
       !batches);
  ignore (Lui_app.dispose app)

let test_model_reads_pending_reductions () =
  let constructors =
    [ "plain", (fun backend ->
        Lui_app.create backend 0 counter_reducer counter_view)
    ; "extensions", (fun backend ->
        Lui_app.create_with_extensions backend (Lui_extension.registry ())
          0 counter_reducer counter_view)
    ; "reloadable", (fun backend ->
        Lui_app.create_reloadable backend "source" "contract"
          0 counter_reducer counter_view)
    ; "reloadable extensions", (fun backend ->
        Lui_app.create_reloadable_with_extensions backend
          (Lui_extension.registry ()) "source" "contract"
          0 counter_reducer counter_view)
    ]
  in
  List.iter
    (fun (name, create) ->
       let app = create (recording_backend ()) in
       ignore (Lui_app.start app);
       let batch_count = List.length !batches in
       ignore (Lui_app.send app `Increment);
       ignore (Lui_app.send app `Increment);
       Alcotest.(check int) (name ^ ": pending reductions")
         2 (Lui_app.model app);
       Alcotest.(check int) (name ^ ": reading does not flush")
         batch_count (List.length !batches);
       flush_app app;
       Alcotest.(check int) (name ^ ": published reductions")
         2 (Lui_app.model app);
       ignore (Lui_app.dispose app))
    constructors

(* A node mounted and dropped inside one pending batch has its ops
   elided; surviving insert/move indices it offset must be renumbered so
   the stream stays incrementally valid for the backend. *)
let test_same_batch_create_drop_renumbers () =
  let list_view _context model_source _send =
    (* The dropped node must sit mid-list and differ in kind from the
       sibling at its position — unkeyed children pair positionally, so
       same-kind siblings reuse the slot and only the tail ever drops. *)
    Lui_elements.column
      [
        Lui_elements.dyn ~equal:(fun a b -> (a : bool) = b)
          (fun (show : bool) ->
             Lui_elements.row
               ([ Lui_elements.text ~value:"a" [] ]
                @ (if show then [ Lui_elements.button ~text:"x" [] ]
                   else [])
                @ [ Lui_elements.text ~value:"b" [];
                    Lui_elements.text ~value:"c" [] ]))
          model_source;
      ]
  in
  let app =
    Lui_app.create (recording_backend ()) true
      (fun _model action -> match action with `Hide -> false)
      list_view
  in
  ignore (Lui_app.start app);
  ignore (Lui_app.send app `Hide);
  flush_app app;
  let children = Hashtbl.create 8 in
  let children_of parent =
    match Hashtbl.find_opt children parent with
    | Some list -> list
    | None -> []
  in
  let rec insert_at list index value =
    match (list, index) with
    | _, 0 -> value :: list
    | x :: rest, n -> x :: insert_at rest (n - 1) value
    | [], _ -> [ value ]
  in
  List.iter
    (fun (operation : Lui_protocol.patch_op) ->
       match operation with
       | InsertChild (parent, child, index) ->
         let current = children_of parent in
         Alcotest.(check bool)
           (Printf.sprintf "insert-child %d at %d of %d" child index
              (List.length current))
           true (index >= 0 && index <= List.length current);
         Hashtbl.replace children parent (insert_at current index child)
       | RemoveChild (parent, child) ->
         Hashtbl.replace children parent
           (List.filter (fun x -> x <> child) (children_of parent))
       | MoveChild (parent, child, index) ->
         let without =
           List.filter (fun x -> x <> child) (children_of parent)
         in
         Alcotest.(check bool)
           (Printf.sprintf "move-child %d to %d of %d" child index
              (List.length without))
           true (index >= 0 && index <= List.length without);
         Hashtbl.replace children parent (insert_at without index child)
       | _ -> ())
    (all_ops ());
  ignore (Lui_app.dispose app)

(* Marks a same-batch drop over a hand-built pending_ops stream (stored
   newest-first inside the runtime), flushes so the elision replay runs,
   and returns the surviving ops in oldest-first order. *)
let elided_ops ops ghost =
  let runtime =
    Lui_runtime.create (Signal.scheduler ()) (recording_backend ())
  in
  runtime.Lui_runtime.pending_ops := List.rev ops;
  List.iter
    (function
      | Lui_protocol.CreateNode (id, _)
      | Lui_protocol.CreateExtension (id, _, _) ->
        Hashtbl.replace runtime.Lui_runtime.pending_creates id ()
      | _ -> ())
    ops;
  Lui_runtime.enqueue_drop runtime ghost;
  ignore (Lui_runtime.flush runtime);
  all_ops ()

let describe_op (operation : Lui_protocol.patch_op) =
  let open Lui_protocol in
  match operation with
  | CreateNode (id, kind) ->
    Printf.sprintf "create:%d:%s" id (Lui_wire_schema.node_kind_name kind)
  | CreateExtension (id, _, _) -> Printf.sprintf "create-ext:%d" id
  | DropNode id -> Printf.sprintf "drop:%d" id
  | DetachSubtree id -> Printf.sprintf "detach:%d" id
  | SetProp (id, _, _) -> Printf.sprintf "set-prop:%d" id
  | RemoveProp (id, _) -> Printf.sprintf "remove-prop:%d" id
  | SetExtensionProp (id, _, _) -> Printf.sprintf "set-ext-prop:%d" id
  | RemoveExtensionProp (id, _) -> Printf.sprintf "remove-ext-prop:%d" id
  | InsertChild (parent, child, index) ->
    Printf.sprintf "insert:%d->%d@%d" child parent index
  | RemoveChild (parent, child) ->
    Printf.sprintf "remove:%d->%d" child parent
  | MoveChild (parent, child, index) ->
    Printf.sprintf "move:%d->%d@%d" child parent index

let check_ops label expected actual =
  Alcotest.(check string) label
    (String.concat " " (List.map describe_op expected))
    (String.concat " " (List.map describe_op actual))

(* move-child is remove-then-insert: moving a sibling from before the
   dropped node onto its slot leaves the phantom at index 0, so the
   survivor must be emitted at index 0 — keeping the ghost-space target
   would reorder the surviving siblings. *)
let test_same_batch_drop_adjusts_foreign_move () =
  let open Lui_protocol in
  let ops =
    elided_ops
      [
        CreateNode (1, Column);
        CreateNode (2, Text);
        InsertChild (1, 2, 0);
        CreateNode (3, Button);
        InsertChild (1, 3, 1);
        CreateNode (4, Text);
        InsertChild (1, 4, 2);
        MoveChild (1, 2, 1);
      ]
      3
  in
  check_ops "foreign move renumbered"
    [
      CreateNode (1, Column);
      CreateNode (2, Text);
      InsertChild (1, 2, 0);
      CreateNode (4, Text);
      InsertChild (1, 4, 1);
      MoveChild (1, 2, 0);
    ]
    ops

(* A sibling attached earlier in the same batch is removed before the
   dropped node: the phantom slot tracks it down to 0, and the next
   insert lands at index 0 in ghost-free space instead of index 1. *)
let test_same_batch_drop_tracks_foreign_remove () =
  let open Lui_protocol in
  let ops =
    elided_ops
      [
        CreateNode (1, Column);
        CreateNode (2, Text);
        InsertChild (1, 2, 0);
        CreateNode (3, Button);
        InsertChild (1, 3, 1);
        CreateNode (4, Text);
        InsertChild (1, 4, 2);
        RemoveChild (1, 2);
        CreateNode (5, Text);
        InsertChild (1, 5, 1);
      ]
      3
  in
  check_ops "insert after foreign remove renumbered"
    [
      CreateNode (1, Column);
      CreateNode (2, Text);
      InsertChild (1, 2, 0);
      CreateNode (4, Text);
      InsertChild (1, 4, 1);
      RemoveChild (1, 2);
      CreateNode (5, Text);
      InsertChild (1, 5, 0);
    ]
    ops

(* A remove or move of a child attached before this batch hides its
   origin index from the stream; while the dropped node's slot is live,
   renumbering cannot recover — elision gives up and the node is dropped
   with a real drop-node op, leaving a stream the backend can apply. *)
let test_same_batch_drop_untracked_aborts () =
  let open Lui_protocol in
  let source =
    [
      CreateNode (1, Column);
      CreateNode (3, Button);
      InsertChild (1, 3, 1);
      RemoveChild (1, 9);
      CreateNode (5, Text);
      InsertChild (1, 5, 1);
    ]
  in
  check_ops "untracked remove aborts elision"
    (source @ [ DropNode 3 ])
    (elided_ops source 3)

let test_same_batch_drop_poisoned_parent_aborts () =
  let open Lui_protocol in
  let source =
    [
      CreateNode (1, Column);
      RemoveChild (1, 9);
      CreateNode (3, Button);
      InsertChild (1, 3, 0);
      RemoveChild (1, 8);
    ]
  in
  check_ops "poisoned parent aborts later elision"
    (source @ [ DropNode 3 ])
    (elided_ops source 3)

let test_protocol_helpers () =
  Alcotest.(check bool) "modal dialog" true
    (Lui_protocol.modal_surface Lui_protocol.Dialog);
  Alcotest.(check bool) "row not modal" false
    (Lui_protocol.modal_surface Lui_protocol.Row);
  Alcotest.(check bool) "row is container" true
    (Lui_protocol.tree_row_kind Lui_protocol.Row);
  Alcotest.(check bool) "event node" true
    (Lui_protocol.event_node (Lui_protocol.Press 7) = 7);
  let profile = Lui_protocol.profile Lui_protocol.MacOS Lui_protocol.SwiftUIHost in
  Alcotest.(check bool) "profile os" true
    (profile.profile_os = Lui_protocol.MacOS)

type dyn_model = { label : string; ticks : int }

let dyn_view ?equal _context model_source _send =
  Lui_elements.column
    [
      (match equal with
      | Some equal ->
        Lui_elements.dyn ~equal
          (fun (m : dyn_model) -> Lui_elements.text ~value:m.label [])
          model_source
      | None ->
        Lui_elements.dyn ~equal:(fun _ _ -> false)
          (fun (m : dyn_model) -> Lui_elements.text ~value:m.label [])
          model_source);
    ]

let creates_text ops =
  List.exists
    (function
     | Lui_protocol.CreateNode (_, Lui_protocol.Text) -> true
     | _ -> false)
    ops

(* A remount reconciles the branch: nodes that map onto their predecessors
   keep their ids, so changed content arrives as prop updates rather than
   drop+create churn. *)
let updates_text ops =
  List.exists
    (function
     | Lui_protocol.SetProp (_, Lui_protocol.TextValue, _) -> true
     | _ -> false)
    ops

let drops_node ops =
  List.exists
    (function
      | Lui_protocol.DropNode _ | Lui_protocol.DetachSubtree _ -> true
      | _ -> false)
    ops

let dyn_reducer model action =
  match action with
  | `Tick -> { model with ticks = model.ticks + 1 }
  | `Rename label -> { model with label }

let test_dyn_equal_skips_remount () =
  let app =
    Lui_app.create (recording_backend ()) { label = "first"; ticks = 0 }
      dyn_reducer
      (dyn_view ~equal:(fun a b -> a.label = b.label))
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  ignore (Lui_app.send app `Tick);
  flush_app app;
  Alcotest.(check bool) "equal republish mounts nothing" true
    (all_ops () = []);
  Alcotest.(check bool) "model still published" true
    ((Lui_app.model app).ticks = 1);
  ignore (Lui_app.send app (`Rename "second"));
  flush_app app;
  Alcotest.(check bool) "changed publish updates in place" true
    (updates_text (all_ops ()));
  Alcotest.(check bool) "changed publish mounts nothing" false
    (creates_text (all_ops ()));
  ignore (Lui_app.dispose app)

type nested_dyn_model = { outer : bool; inner : string }

let nested_dyn_view _context model_source _send =
  Lui_elements.column
    [
      Lui_elements.dyn ~equal:(fun a b -> a.outer = b.outer)
        (fun (_m : nested_dyn_model) ->
          Lui_elements.dyn ~equal:(fun a b -> a.inner = b.inner)
            (fun (m : nested_dyn_model) ->
               Lui_elements.text ~value:m.inner [])
            model_source)
        model_source;
    ]

let test_dyn_nested_bare () =
  let app =
    Lui_app.create (recording_backend ()) { outer = true; inner = "in" }
      (fun model action ->
         match action with
         | `Inner inner -> { model with inner }
         | `Outer outer -> { model with outer })
      nested_dyn_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  Alcotest.(check bool) "nested dyn mounts text" true
    (creates_text (all_ops ()));
  let kinds = Hashtbl.create 8 in
  List.iter (function
    | Lui_protocol.CreateNode (id, kind) -> Hashtbl.replace kinds id kind
    | Lui_protocol.SetProp (id, Lui_protocol.DisplayValue, _) ->
      Alcotest.(check bool) "transparent anchors support native display properties" true
        (List.mem (Hashtbl.find kinds id)
          [Lui_protocol.Box; Lui_protocol.Column; Lui_protocol.Row])
    | _ -> ()) (all_ops ());
  batches := [];
  ignore (Lui_app.send app (`Inner "updated"));
  flush_app app;
  Alcotest.(check bool) "inner republish updates" true
    (updates_text (all_ops ()));
  ignore (Lui_app.dispose app)

let test_extension_names_allow_underscore () =
  Alcotest.(check bool) "underscore identifier valid" true
    (Lui_extension.valid_name "my_extension");
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "with_underscore"
       [ Lui_protocol.generic_profile () ]
       false []
       [
         Lui_extension.property "some_prop" Lui_extension.StringScalar true
           None;
       ]
       [
         Lui_extension.event "some_event"
           [ Lui_extension.event_field "some_field" Lui_extension.IntScalar true ];
       ]);
  Lui_extension.freeze registry

let test_dyn_default_remounts () =
  let app =
    Lui_app.create (recording_backend ()) { label = "first"; ticks = 0 }
      dyn_reducer dyn_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  (* An unchanged publish reconciles to zero ops — no drop+create churn and
     no prop diff. *)
  ignore (Lui_app.send app `Tick);
  flush_app app;
  Alcotest.(check bool) "default republish emits nothing" true
    (all_ops () = []);
  ignore (Lui_app.send app (`Rename "second"));
  flush_app app;
  Alcotest.(check bool) "default republish updates in place" true
    (updates_text (all_ops ()));
  Alcotest.(check bool) "default republish mounts nothing" false
    (creates_text (all_ops ()));
  ignore (Lui_app.dispose app)

(* [~equal] defaults to [(=)]: republishing an equal value skips the
   remount, a different value reconciles in place. *)
let test_dyn_default_equal () =
  let app =
    Lui_app.create (recording_backend ()) { label = "first"; ticks = 0 }
      dyn_reducer
      (fun _context model_source _send ->
        Lui_elements.column
          [
            Lui_elements.dyn
              (fun (label : string) -> Lui_elements.text ~value:label [])
              (Signal.map (fun (m : dyn_model) -> m.label) model_source);
          ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  ignore (Lui_app.send app `Tick);
  flush_app app;
  Alcotest.(check bool) "equal republish emits nothing" true
    (all_ops () = []);
  ignore (Lui_app.send app (`Rename "second"));
  flush_app app;
  Alcotest.(check bool) "changed publish updates in place" true
    (updates_text (all_ops ()));
  Alcotest.(check bool) "changed publish mounts nothing" false
    (creates_text (all_ops ()));
  ignore (Lui_app.dispose app)

(* [if_ ~test] mounts the child while the signal publishes [true]
   and drops it on [false]. *)
let test_if_test_toggles () =
  let app =
    Lui_app.create (recording_backend ()) { outer = true; inner = "in" }
      (fun model action ->
        match action with
        | `Hide -> { model with outer = false }
        | `Show -> { model with outer = true })
      (fun _context model_source _send ->
        Lui_elements.column
          [
            Lui_elements.if_
              ~test:
                (Signal.map (fun (m : nested_dyn_model) -> m.outer)
                   model_source)
              (Lui_elements.text ~value:"child" []);
          ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  Alcotest.(check bool) "if_ mounts child" true (creates_text (all_ops ()));
  batches := [];
  ignore (Lui_app.send app `Hide);
  flush_app app;
  Alcotest.(check bool) "if_ drops child" true (drops_node (all_ops ()));
  batches := [];
  ignore (Lui_app.send app `Show);
  flush_app app;
  Alcotest.(check bool) "if_ remounts child" true
    (creates_text (all_ops ()));
  ignore (Lui_app.dispose app)

(* A derived signal shared across remounts keeps working: consumers do
   not own the sources they are handed, so hiding and re-showing the
   branch re-subscribes to a still-live signal. *)
let test_dyn_shared_source_survives_remount () =
  let app =
    Lui_app.create (recording_backend ()) { outer = true; inner = "in" }
      (fun model action ->
        match action with
        | `Hide -> { model with outer = false }
        | `Show -> { model with outer = true }
        | `Inner inner -> { model with inner })
      (fun _context model_source _send ->
        let derived =
          Signal.map (fun (m : nested_dyn_model) -> m.inner) model_source
        in
        Lui_elements.column
          [
            Lui_elements.if_
              ~test:
                (Signal.map (fun (m : nested_dyn_model) -> m.outer)
                   model_source)
              (Lui_elements.dyn
                 ~equal:(fun a b -> a = b)
                 (fun inner -> Lui_elements.text ~value:inner [])
                 derived);
          ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  ignore (Lui_app.send app `Hide);
  flush_app app;
  ignore (Lui_app.send app (`Inner "changed"));
  batches := [];
  ignore (Lui_app.send app `Show);
  flush_app app;
  Alcotest.(check bool) "remount recreates the text node" true
    (creates_text (all_ops ()));
  Alcotest.(check bool) "remount emits latest inner" true
    (List.exists
       (function
        | Lui_protocol.SetProp
            (_, Lui_protocol.TextValue, Lui_protocol.StringValue "changed") ->
            true
        | _ -> false)
       (all_ops ()));
  ignore (Lui_app.dispose app)

(* [~placeholder_signal] republishes the placeholder prop in place: the
   update is a SetProp on the same node, not a remount. *)
let test_placeholder_signal_updates () =
  let app =
    Lui_app.create (recording_backend ()) "Search"
      (fun _model action -> match action with `Set s -> s)
      (fun _context model_source _send ->
        Lui_elements.column
          [ Lui_elements.input ~placeholder_signal:model_source [] ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  let input_node =
    match
      List.find_map
        (function
          | Lui_protocol.CreateNode (id, Lui_protocol.Input) -> Some id
          | _ -> None)
        (all_ops ())
    with
    | Some id -> id
    | None -> Alcotest.fail "input node not created"
  in
  Alcotest.(check bool) "placeholder emitted" true
    (List.exists
       (function
         | Lui_protocol.SetProp
             (id, Lui_protocol.PlaceholderValue,
              Lui_protocol.StringValue "Search") ->
             id = input_node
         | _ -> false)
       (all_ops ()));
  batches := [];
  ignore (Lui_app.send app (`Set "Move blocks"));
  flush_app app;
  let ops = all_ops () in
  Alcotest.(check bool) "placeholder republished" true
    (List.exists
       (function
         | Lui_protocol.SetProp
             (id, Lui_protocol.PlaceholderValue,
              Lui_protocol.StringValue "Move blocks") ->
             id = input_node
         | _ -> false)
       ops);
  Alcotest.(check bool) "no input remount" false
    (List.exists
       (function
         | Lui_protocol.CreateNode (id, Lui_protocol.Input) ->
             id <> input_node
         | _ -> false)
       ops);
  ignore (Lui_app.dispose app)

let creates_text_count ops =
  List.length
    (List.filter
       (function
        | Lui_protocol.CreateNode (_, Lui_protocol.Text) -> true
        | _ -> false)
       ops)

(* A keyed collection whose items are created and entirely replaced inside
   one batch (mounted but never flushed): every dropped item must elide its
   whole op group, and the elision itself must not replay the pending op
   list per dropped node — that made stabilization O(n^3) in list size. *)
let unflushed_items prefix n = List.init n (fun i -> prefix ^ string_of_int i)

let unflushed_keyed_app n =
  Lui_app.create
    (recording_backend ())
    (unflushed_items "item-" n)
    (fun _model action -> match action with `Replace items -> items)
    (fun _context model_source _send ->
       Lui_elements.column
         [
           Lui_elements.keyed ~source:model_source
             ~key:(fun (s : string) -> s) ~cmp:String.compare
             ~mount:(fun item_source ->
                Lui_elements.text ~value_signal:item_source []);
         ])

let test_keyed_unflushed_replace () =
  let app = unflushed_keyed_app 4 in
  ignore (Lui_app.start app);
  (* the mount already created the first items in the open batch; replacing
     before any flush drops them inside the same batch they were created *)
  ignore (Lui_app.send app (`Replace (unflushed_items "shifted-" 4)));
  flush_app app;
  let ops = all_ops () in
  Alcotest.(check int) "only replacement texts created" 4
    (creates_text_count ops);
  Alcotest.(check bool) "nothing dropped" false (drops_node ops);
  ignore (Lui_app.dispose app)

let test_keyed_unflushed_replace_scaling () =
  let elapsed n =
    let app = unflushed_keyed_app n in
    ignore (Lui_app.start app);
    ignore (Lui_app.send app (`Replace (unflushed_items "shifted-" n)));
    let t0 = Unix.gettimeofday () in
    flush_app app;
    let elapsed = Unix.gettimeofday () -. t0 in
    Printf.printf "unflushed keyed replace N=%d: %.3fs\n%!" n elapsed;
    ignore (Lui_app.dispose app);
    elapsed
  in
  (match Sys.getenv_opt "LUI_PERF_SIZES" with
   | Some sizes ->
     (* opt-in full curve: LUI_PERF_SIZES="250,500,1000,2000,4000" *)
     ignore
       (List.map elapsed
          (List.map int_of_string
             (String.split_on_char ',' sizes)))
   | None ->
     let last = elapsed 2000 in
     (* generous regression budget: the old per-drop replay was ~11s here,
         the shared batch replay finishes in tens of milliseconds *)
     Alcotest.(check bool) "N=2000 within 2s" true (last < 2.0))

(* [keyed ~source] mounts one child per item and diffs republished
   membership by key. *)
let test_keyed_source () =
  let app =
    Lui_app.create (recording_backend ()) [ "a"; "b" ]
      (fun model action -> match action with `Add item -> model @ [ item ])
      (fun _context model_source _send ->
        Lui_elements.column
          [
            Lui_elements.keyed ~source:model_source
              ~key:(fun (s : string) -> s) ~cmp:String.compare
              ~mount:(fun item_source ->
                Lui_elements.text ~value_signal:item_source []);
          ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  Alcotest.(check int) "keyed mounts items" 2
    (creates_text_count (all_ops ()));
  batches := [];
  ignore (Lui_app.send app (`Add "c"));
  flush_app app;
  Alcotest.(check int) "keyed mounts the new item only" 1
    (creates_text_count (all_ops ()));
  Alcotest.(check bool) "keyed drops nothing on add" false
    (drops_node (all_ops ()));
  ignore (Lui_app.dispose app)

type ext_dyn_model = { ex_url : string }

let ext_dyn_registry () =
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "web-view"
       [ Lui_protocol.generic_profile () ]
       false []
       [ Lui_extension.property "url" Lui_extension.StringScalar true None ]
       [ Lui_extension.event "navigated"
           [ Lui_extension.event_field "url" Lui_extension.StringScalar true ] ]);
  Lui_extension.freeze registry;
  registry

let ext_dyn_view _context model_source _send =
  Lui_elements.column
    [
      Lui_elements.dyn ~equal:(fun a b -> a.ex_url = b.ex_url)
        (fun (m : ext_dyn_model) ->
           Lui_elements.column
             [
               Lui_elements.text ~value:"before" [];
               Lui_elements.custom (fun context parent ->
                 let node = Lui_ui.extension context "web-view" in
                 Lui_ui.extension_property context node "url"
                   (Lui_protocol.StringValue m.ex_url);
                 Lui_ui.on_event context node (fun _event -> ());
                 (match parent with
                 | Some parent -> Lui_ui.append context parent node
                 | None -> ());
                 node);
               Lui_elements.text ~value:"after" [];
             ])
        model_source;
    ]

let test_dyn_remount_with_extension () =
  let app =
    Lui_app.create_with_extensions (recording_backend ())
      (ext_dyn_registry ()) { ex_url = "about:blank" }
      (fun _model action -> match action with `Set ex_url -> { ex_url })
      ext_dyn_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  ignore (Lui_app.send app (`Set "https://example.com"));
  flush_app app;
  let ops = all_ops () in
  Alcotest.(check bool) "remount emits prop update" true
    (List.exists
       (function
         | Lui_protocol.SetExtensionProp (_, "url", _) -> true
         | _ -> false)
       ops);
  (* a SECOND publish must also remount — the subscription has to survive
     the first reconcile *)
  batches := [];
  ignore (Lui_app.send app (`Set "https://example.org"));
  flush_app app;
  Alcotest.(check bool) "second remount emits prop update" true
    (List.exists
       (function
         | Lui_protocol.SetExtensionProp (_, "url", _) -> true
         | _ -> false)
       (all_ops ()));
  ignore (Lui_app.dispose app)

(* meng's plugin drawer: outer dyn over a slot list, each card carrying an
   inner dyn over a plugin-owned view tree containing an extension node.
   Both dyns have to keep updating across repeated publishes. *)
type drawer_model = { slots : (string * string) list; views : (string * string) list }

let drawer_view _context model_source _send =
  Lui_elements.column
    [
      Lui_elements.dyn ~equal:(fun a b -> a = b)
    (fun (slots : (string * string) list) ->
       match slots with
       | [] -> Lui_elements.spacer ~width:0 []
       | slots ->
         Lui_elements.column
           (List.map
              (fun (_plugin_id, panel_id) ->
                 Lui_elements.column
                   [
                     Lui_elements.text ~value:panel_id [];
                     Lui_elements.dyn ~equal:(fun a b -> a = b)
                       (fun (url : string option) ->
                          match url with
                          | Some url ->
                            Lui_elements.column
                              [
                                Lui_elements.custom (fun context parent ->
                                  let node =
                                    Lui_ui.extension context "web-view"
                                  in
                                  Lui_ui.extension_property context node "url"
                                    (Lui_protocol.StringValue url);
                                  Lui_ui.on_event context node (fun _ -> ());
                                  (match parent with
                                  | Some parent ->
                                    Lui_ui.append context parent node
                                  | None -> ());
                                  node);
                              ]
                          | None -> Lui_elements.spacer ~width:0 [])
                       (Signal.map
                          (fun (m : drawer_model) ->
                             List.assoc_opt panel_id m.views)
                          model_source);
                   ])
              slots))
        (Signal.map (fun (m : drawer_model) -> m.slots) model_source);
    ]

(* An outer dyn remount renames the card columns an inner dyn mounts
   under; each inner reconcile must not wipe the aliases other branches
   still rely on (or their remounts are skipped forever). *)
let test_alias_preserved_across_reconciles () =
  let initial =
    { slots = [ ("p1", "browser") ]; views = [ ("browser", "u0") ] }
  in
  let app =
    Lui_app.create_with_extensions (recording_backend ())
      (ext_dyn_registry ()) initial
      (fun model action ->
         match action with
         | `View (panel_id, url) ->
           {
             model with
             views =
               (panel_id, url)
               :: List.remove_assoc panel_id model.views;
           }
         | `Slots slots -> { model with slots })
      drawer_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  (* add a second card: outer remount reconciles the first card's column
     onto the existing node, leaving the new inner dyns' parents as
     aliases *)
  ignore
    (Lui_app.send app
       (`Slots [ ("p1", "browser"); ("p2", "main") ]
       |> fun a -> a));
  ignore
    (Lui_app.send app (`View ("main", "m0")));
  flush_app app;
  let has_url_op url =
    List.exists
      (function
        | Lui_protocol.SetExtensionProp (_, "url", Lui_protocol.StringValue v)
          -> v = url
        | _ -> false)
      (all_ops ())
  in
  batches := [];
  ignore (Lui_app.send app (`View ("browser", "b1")));
  flush_app app;
  Alcotest.(check bool) "first inner remount emits" true (has_url_op "b1");
  batches := [];
  ignore (Lui_app.send app (`View ("main", "m1")));
  flush_app app;
  Alcotest.(check bool) "sibling inner remount still emits" true
    (has_url_op "m1");
  batches := [];
  ignore (Lui_app.send app (`View ("browser", "b2")));
  flush_app app;
  Alcotest.(check bool) "first inner dyn still alive after own reconcile"
    true (has_url_op "b2");
  (* discarded candidate ids from finished reconciles must not pile up:
     the table holds only aliases live branches still reference *)
  let alias_count =
    Hashtbl.length
      (Lui_app.runtime app).Lui_runtime.runtime_node_aliases
  in
  Alcotest.(check bool) "alias table stays bounded" true (alias_count < 10);
  ignore (Lui_app.dispose app)

let test_nested_dyn_extension () =
  let initial =
    {
      slots = [ ("p1", "browser") ];
      views = [ ("browser", "about:blank") ];
    }
  in
  let app =
    Lui_app.create_with_extensions (recording_backend ())
      (ext_dyn_registry ()) initial
      (fun model action ->
         match action with
         | `View (panel_id, url) ->
           {
             model with
             views =
               (panel_id, url)
               :: List.remove_assoc panel_id model.views;
           }
         | `Slots slots -> { model with slots })
      drawer_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  ignore (Lui_app.send app (`View ("browser", "https://one.test")));
  flush_app app;
  Alcotest.(check bool) "first inner remount" true
    (List.exists
       (function
         | Lui_protocol.SetExtensionProp (_, "url", _) -> true
         | _ -> false)
       (all_ops ()));
  batches := [];
  ignore (Lui_app.send app (`View ("browser", "https://two.test")));
  flush_app app;
  Alcotest.(check bool) "second inner remount" true
    (List.exists
       (function
         | Lui_protocol.SetExtensionProp (_, "url", _) -> true
         | _ -> false)
       (all_ops ()));
  ignore (Lui_app.dispose app)

type swap_model = { sm_label : string; sm_button : bool }

let swap_view _context model_source _send =
  Lui_elements.column
    [
      Lui_elements.dyn ~equal:(fun _ _ -> false)
        (fun (m : swap_model) ->
           if m.sm_button
           then Lui_elements.button ~text:m.sm_label []
           else Lui_elements.text ~value:m.sm_label [])
        model_source;
    ]

let creates_button ops =
  List.exists
    (function
     | Lui_protocol.CreateNode (_, Lui_protocol.Button) -> true
     | _ -> false)
    ops

let keyed_radio_group_view _context model_source _send =
  Lui_elements.radio_group ~label:"Language"
    [
      Lui_elements.keyed_radio ~source:model_source
        ~key:(fun (choice : string) -> choice)
        ~cmp:String.compare
        ~mount:(fun choice_source ->
          Lui_elements.radio ~text_signal:choice_source []);
    ]

let creates ops kind =
  List.exists
    (function Lui_protocol.CreateNode (_, k) -> k = kind | _ -> false)
    ops

let attached_under ops parent =
  List.exists
    (function
     | Lui_protocol.InsertChild (p, _child, _index) -> p = parent
     | _ -> false)
    ops

let test_keyed_radio_mounts_under_group () =
  let app =
    Lui_app.create (recording_backend ()) [ "en"; "fr" ]
      (fun model action ->
         match action with `Add choice -> model @ [ choice ])
      keyed_radio_group_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let group_node =
    List.find_map
      (function
       | Lui_protocol.CreateNode (node, Lui_protocol.RadioGroup) ->
         Some node
       | _ -> None)
      ops
  in
  Alcotest.(check bool) "radio-group created" true (group_node <> None);
  Alcotest.(check bool) "radios created" true
    (creates ops Lui_protocol.Radio);
  (match group_node with
   | Some node ->
     Alcotest.(check bool) "radios attach under group" true
       (attached_under ops node)
   | None -> ());
  batches := [];
  ignore (Lui_app.send app (`Add "de"));
  flush_app app;
  Alcotest.(check bool) "insert adds a radio" true
    (creates (all_ops ()) Lui_protocol.Radio);
  ignore (Lui_app.dispose app)

let test_dyn_remount_swaps_incompatible_kind () =
  let app =
    Lui_app.create (recording_backend ())
      { sm_label = "first"; sm_button = false }
      (fun model action ->
         match action with `Swap -> { model with sm_button = true })
      swap_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  ignore (Lui_app.send app `Swap);
  flush_app app;
  (* An incompatible root cannot be mapped: reconcile falls back to a real
     drop+create for the branch. *)
  Alcotest.(check bool) "swap mounts the new kind" true
    (creates_button (all_ops ()));
  Alcotest.(check bool) "swap drops the old kind" true
    (drops_node (all_ops ()));
  ignore (Lui_app.dispose app)

let capture_node cell element : Lui_elements.t =
  Lui_elements.custom (fun context parent ->
    let node = Lui_elements.mount context ?parent element in
    cell := node;
    node)

(* Drive-backed sessions mount the app against a replayed node tree, so
   behavior tests dispatch semantic events and assert on the tree a host
   would see — wire-named kinds and props, child order — instead of
   scanning raw patch ops. *)

let drive_mount ?registry ?(profile = Lui_protocol.generic_profile ())
    ~initial ~reducer ~view () =
  Drive.Session.mount ?registry ~profile ~initial ~reducer ~view ()

let drive_app (s : _ Drive.Session.t) = s.Drive.Session.app
let drive_tree (s : _ Drive.Session.t) = s.Drive.Session.tree
let drive_send s ev = (Drive.Session.driver s).send_event ev
let drive_flush s = Drive.Session.flush s
let drive_dispose s = Drive.Session.dispose s

let drive_node s sel =
  match Drive.Model.first (drive_tree s) sel with
  | Some n -> n
  | None ->
    Alcotest.failf "no node matches selector; tree:\n%s"
      (Drive.Model.dump (drive_tree s))

let drive_children s (n : Drive.Model.node) =
  Drive.Model.children (drive_tree s) n.Drive.Model.id

let drive_kind_names s (n : Drive.Model.node) =
  List.map (fun (c : Drive.Model.node) -> c.Drive.Model.kind)
    (drive_children s n)

let drive_prop s (n : Drive.Model.node) name =
  Drive.Model.prop (drive_tree s) n.Drive.Model.id name

let drive_press s sel =
  Drive.Session.press s (drive_node s sel).Drive.Model.id

let test_dynamic_root_key ?(keyed_child = false) old_key next_key retain () =
  let view _context source _send =
    Lui_elements.custom (fun context parent ->
      let host = Lui_ui.column context in
      Option.iter (fun parent -> Lui_ui.append context parent host) parent;
      ignore (Lui_dynamic.switch context host source ( = )
        (fun branch (key, value) ->
          let root = Lui_ui.scroll branch in
          Option.iter (Lui_ui.key branch root) key;
          let child = Lui_ui.create branch Lui_protocol.Text in
          if keyed_child then Lui_ui.key branch child "stable-content";
          Lui_ui.string_property branch child Lui_protocol.TextValue value;
          Lui_ui.append branch root child;
          root));
      host)
  in
  let session = drive_mount ~initial:(old_key, "first")
    ~reducer:(fun _ next -> next) ~view () in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let root () = List.find (fun node -> node.Drive.Model.kind = "scroll")
      (Drive.Model.all_nodes (drive_tree session)) in
    let before = root () in
    let before_child = List.hd (drive_children session before) in
    ignore (Lui_app.send (drive_app session) (next_key, "second"));
    drive_flush session;
    let after = root () in
    let after_child = List.hd (drive_children session after) in
    Alcotest.(check bool) "root identity follows its explicit key" retain
      (before.Drive.Model.id = after.Drive.Model.id);
    Alcotest.(check bool) "descendant identity follows its explicit key" (retain || keyed_child)
      (before_child.Drive.Model.id = after_child.Drive.Model.id);
    Alcotest.(check (option string)) "replacement content is live" (Some "second")
      (Drive.Model.string_prop after_child "text"))

let test_glass_button_actions () =
  let single_presses = ref 0 in
  let information_presses = ref 0 in
  let settings_presses = ref 0 in
  let action label icon presses : Lui_element_combine.action =
    Lui_element_combine.Press
      { label; icon; text = None; on_press = (fun _ -> incr presses) }
  in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_element_combine.buttons
               ~actions:[ action "New note" `plus single_presses ];
             Lui_element_combine.buttons
               ~actions:
                 [ action "Information" `info information_presses;
                   action "Settings" `settings settings_presses ];
           ])
      ()
  in
  let labelled label =
    Drive.Model.(
      All
        [ Kind "button";
          Prop ("accessibility-label", Lui_protocol.StringValue label) ])
  in
  let group_children =
    drive_children s (drive_node s (Drive.Model.Kind "button-group"))
  in
  Alcotest.(check int) "group has two actions" 2 (List.length group_children);
  drive_press s (labelled "New note");
  List.iter
    (fun (n : Drive.Model.node) -> Drive.Session.press s n.Drive.Model.id)
    group_children;
  Alcotest.(check (list int)) "each action has its own callback"
    [ 1; 1; 1 ]
    [ !single_presses; !information_presses; !settings_presses ];
  drive_dispose s

let test_glass_buttons_require_an_action () =
  let rejected =
    try
      let _element = Lui_element_combine.buttons ~actions:[] in
      false
    with Invalid_argument _ -> true
  in
  Alcotest.(check bool) "empty group rejected" true rejected

let test_styled_accordion_mounts () =
  let view _context _model _send =
    Lui_elements.column
      [ Lui_elements.accordion ~title:"Thinking" ~style_class:"thought"
          [ Lui_elements.text ~value:"Inspect the repository." [] ] ]
  in
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model) view
  in
  Alcotest.(check bool) "starts" true (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let accordion =
    List.find_map
      (function
        | Lui_protocol.CreateNode (id, Lui_protocol.Accordion) -> Some id
        | _ -> None)
      ops
    |> Option.get
  in
  Alcotest.(check bool) "accordion receives its public style class" true
    (List.exists
       (function
         | Lui_protocol.SetProp (id, Lui_protocol.StyleClass,
             Lui_protocol.StringValue "thought") -> id = accordion
         | _ -> false)
       ops);
  ignore (Lui_app.dispose app)

let test_button_identity () =
  let presses = ref 0 in
  let session = drive_mount ~initial:() ~reducer:(fun model () -> model)
    ~view:(fun _ _ _ -> Lui_elements.column [
      Lui_elements.button ~text:"Save" ~icon:`save ~variant:`primary ~size:`sm
        ~on_press:(fun _ -> incr presses) [];
      Lui_elements.icon_button ~icon:`plus ~label:"Add" ~size:`icon
        ~variant:`outline ~disabled:true [];
      Lui_elements.icon_button ~icon:`edit ~label:"Edit" ~on_press:(fun _ -> incr presses)
        [Lui_elements.text ~value:"Custom child" []]
    ]) () in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let labelled label = Drive.Model.Prop
      ("accessibility-label", Lui_protocol.StringValue label) in
    let save = drive_node session (Drive.Model.Prop ("text", Lui_protocol.StringValue "Save")) in
    let add = drive_node session (labelled "Add") in
    let edit = drive_node session (labelled "Edit") in
    Alcotest.(check string) "same wire kind" "button" add.Drive.Model.kind;
    List.iter (fun (node, name, value) ->
      Alcotest.(check bool) name true (drive_prop session node name = value)) [
      save, "size", Some (Lui_protocol.StringValue "sm");
      add, "icon", Some (Lui_protocol.StringValue "plus");
      add, "size", Some (Lui_protocol.StringValue "icon");
      add, "variant", Some (Lui_protocol.StringValue "outline");
      add, "enabled", Some (Lui_protocol.BoolValue false);
      add, "text", None;
      edit, "text", None
    ];
    Alcotest.(check (list string)) "empty children" [] (drive_kind_names session add);
    Alcotest.(check (list string)) "custom children retained" ["text"] (drive_kind_names session edit);
    Drive.Session.press session save.Drive.Model.id;
    drive_press session (labelled "Edit");
    Alcotest.(check int) "same press behavior" 2 !presses);
  let open Lui_protocol in
  List.iter (fun properties ->
    Alcotest.(check bool) "empty names still rejected by host validation" false
      (node_properties_supported Button (Property_map.of_seq (List.to_seq properties))))
    [[TextValue, StringValue ""];
     [InlineIconName, StringValue "plus"; AccessibilityLabel, StringValue ""]]

let test_button_label_signal_falls_back_when_empty () =
  let session =
    drive_mount ~initial:"" ~reducer:(fun _model label -> label)
      ~view:(fun _context model_source _send ->
        Lui_elements.column
          [ Lui_elements.icon_button ~icon:`plus ~label:"Add"
              ~label_signal:model_source [] ])
      ()
  in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let button = drive_node session (Drive.Model.Kind "button") in
    Alcotest.(check bool) "empty signal keeps fallback" true
      (drive_prop session button "accessibility-label"
       = Some (Lui_protocol.StringValue "Add"));
    ignore (Lui_app.send (drive_app session) "Add item");
    drive_flush session;
    Alcotest.(check bool) "non-empty signal updates label" true
      (drive_prop session button "accessibility-label"
       = Some (Lui_protocol.StringValue "Add item")))

let test_json_view_button_identity () =
  let open Lui_json_view in
  List.iter (fun fields ->
    let session = drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
        (Obj (("kind", Str "button") :: fields))) () in
    Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
      let node = drive_node session (Drive.Model.Kind "button") in
      List.iter (fun (name, value) ->
        let property = if name = "label" then "accessibility-label" else name in
        match value with
        | Str value -> Alcotest.(check bool) property true
            (drive_prop session node property = Some (Lui_protocol.StringValue value))
        | _ -> assert false) fields))
    [["text", Str "Save"; "size", Str "sm"];
     ["icon", Str "plus"; "label", Str "Add"; "size", Str "icon"]];
  List.iter (fun (fields, missing) ->
    Alcotest.check_raises missing (Invalid_argument ("Lui_json_view: missing " ^ missing))
      (fun () -> let _element = render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
        (Obj (("kind", Str "button") :: fields)) in ()))
    [["icon", Str "plus"], "icon_button.label";
     ["label", Str "Add"], "icon_button.icon"]

let test_glass_button_text_is_optional () =
  let action : Lui_element_combine.action =
    Lui_element_combine.Press
      { label = "New note"; icon = `plus; text = None; on_press = (fun _ -> ()) }
  in
  let with_press ~label ~icon ~text : Lui_element_combine.action =
    Lui_element_combine.Press
      { label; icon; text; on_press = (fun _ -> ()) }
  in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_element_combine.buttons ~actions:[ action ];
             Lui_element_combine.buttons
               ~actions:
                 [ with_press ~label:"New note" ~icon:`plus
                     ~text:(Some "New note") ];
             Lui_element_combine.buttons
               ~actions:
                 [ with_press ~label:"Information" ~icon:`info
                     ~text:(Some "Info")
                 ; with_press ~label:"Settings" ~icon:`settings ~text:None
                 ];
           ])
      ()
  in
  let labelled label =
    Drive.Model.(
      All
        [ Kind "button";
          Prop ("accessibility-label", Lui_protocol.StringValue label) ])
  in
  let text_of (n : Drive.Model.node) = Drive.Model.string_prop n "text" in
  let new_note_buttons =
    Drive.Model.find (drive_tree s) (labelled "New note")
  in
  let icon_only =
    match List.find_opt (fun n -> text_of n = None) new_note_buttons with
    | Some n -> n
    | None -> Alcotest.fail "no icon-only New note button"
  in
  Alcotest.(check (option string)) "icon-only button keeps accessible label"
    (Some "New note")
    (Drive.Model.string_prop icon_only "accessibility-label");
  Alcotest.(check (option string)) "icon-only button has no visible text" None
    (text_of icon_only);
  Alcotest.(check bool) "text button shows its text" true
    (List.exists (fun n -> text_of n = Some "New note") new_note_buttons);
  let group_children =
    drive_children s (drive_node s (Drive.Model.Kind "button-group"))
  in
  Alcotest.(check int) "group has two actions" 2 (List.length group_children);
  Alcotest.(check (option string)) "first group action shows text" (Some "Info")
    (Drive.Model.string_prop (List.hd group_children) "text");
  Alcotest.(check bool) "second group action is icon-only" true
    (Drive.Model.string_prop (List.nth group_children 1) "text"
     <> Some "Settings");
  drive_dispose s

let test_glass_button_menu_action () =
  let picked = ref 0 in
  let menu_entries () =
    [ Lui_elements.dropdown_menu_item ~text:"Duplicate"
        ~on_press:(fun _ -> incr picked) [] ]
  in
  let menu_action : Lui_element_combine.action =
    Lui_element_combine.Menu
      { label = "More actions"; icon = `ellipsis; text = None
      ; menu = menu_entries (); on_dismiss = None }
  in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_element_combine.buttons ~actions:[ menu_action ];
             Lui_element_combine.buttons
               ~actions:
                 [ Lui_element_combine.Press
                     { label = "New note"; icon = `plus; text = None
                     ; on_press = (fun _ -> ()) }
                 ; menu_action
                 ];
           ])
      ()
  in
  let group_with_children n =
    List.find_opt
      (fun (g : Drive.Model.node) ->
         List.length (Drive.Model.node_children g) = n)
      (Drive.Model.find (drive_tree s) (Drive.Model.Kind "button-group"))
  in
  (* A lone menu action still shares the glass capsule shape: a one-member
     button group wraps the sizing cell (box is not a legal toolbar child). *)
  let single =
    match group_with_children 1 with
    | Some g -> g
    | None -> Alcotest.fail "single menu capsule missing"
  in
  Alcotest.(check (option string)) "single menu action capsule is glass"
    (Some "glass") (Drive.Model.string_prop single "background");
  Alcotest.(check (list string)) "single capsule wraps one cell" [ "box" ]
    (drive_kind_names s single);
  let cell = List.hd (drive_children s single) in
  Alcotest.(check (list string)) "single cell wraps one trigger"
    [ "menu-trigger" ] (drive_kind_names s cell);
  let trigger = List.hd (drive_children s cell) in
  Alcotest.(check (list string)) "trigger hosts one dropdown-menu"
    [ "dropdown-menu" ] (drive_kind_names s trigger);
  let menu = List.hd (drive_children s trigger) in
  Alcotest.(check (list string)) "menu has its items" [ "menu-item" ]
    (drive_kind_names s menu);
  (* Mixed press + menu actions share one group capsule *)
  let group =
    match group_with_children 2 with
    | Some g -> g
    | None -> Alcotest.fail "mixed group missing"
  in
  Alcotest.(check (list string)) "group cells" [ "button"; "box" ]
    (drive_kind_names s group);
  (* Menu items dispatch their own presses *)
  List.iter
    (fun (n : Drive.Model.node) -> Drive.Session.press s n.Drive.Model.id)
    (drive_children s menu);
  Alcotest.(check int) "menu item press fires its handler" 1 !picked;
  drive_dispose s

let test_width_container () =
  let open Lui_elements in
  let day = width_container (fun width ->
    scoped (fun context ->
      let inset = Signal.own_signal context.ui_scope
        (Signal.map (fun w -> if w <= 160 then 5 else 10) width) in
      column ~padding_horizontal_signal:inset ~width_signal:width [])) in
  let s = drive_mount ~initial:() ~reducer:(fun () () -> ())
    ~view:(fun _ _ _ -> row [day; day]) () in
  let days = drive_children s (drive_node s (Drive.Model.Kind "row")) in
  let check day width inset =
    drive_send s (Lui_protocol.FrameChanged (day.Drive.Model.id, 0., 0., width, 180.));
    drive_flush s;
    let card = List.hd (drive_children s day) in
    Alcotest.(check bool) "local width"
      (drive_prop s card "width" = Some (Lui_protocol.IntValue (int_of_float width))) true;
    Alcotest.(check bool) "local padding" true
      (drive_prop s card "padding-horizontal" = Some (Lui_protocol.IntValue inset))
  in
  check (List.nth days 0) 160. 5;
  check (List.nth days 1) 161. 10;
  check (List.nth days 0) 161. 10;
  check (List.nth days 1) 160. 5;
  drive_dispose s

let test_dispatch_drops_value_echoes () =
  let inputs = ref 0 in
  let toggles = ref 0 in
  let presses = ref 0 in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [
             Lui_elements.text_field ~text:"hello"
               ~on_input:(fun _event -> incr inputs) [];
             Lui_elements.checkbox ~checked:false
               ~on_toggle:(fun _event -> incr toggles) [];
             Lui_elements.button
               ~text:"Press"
               ~on_press:(fun _event -> incr presses) [];
           ])
      ()
  in
  let field = (drive_node s (Drive.Model.Kind "text-field")).Drive.Model.id in
  let checkbox = (drive_node s (Drive.Model.Kind "checkbox")).Drive.Model.id in
  let button = (drive_node s (Drive.Model.Kind "button")).Drive.Model.id in
  Drive.Session.text_changed s field "hello";
  Drive.Session.toggle s checkbox false;
  Alcotest.(check int) "text echo suppressed" 0 !inputs;
  Alcotest.(check int) "toggle echo suppressed" 0 !toggles;
  Drive.Session.text_changed s field "hello!";
  Drive.Session.toggle s checkbox true;
  Drive.Session.press s button;
  Alcotest.(check int) "changed text delivered" 1 !inputs;
  Alcotest.(check int) "changed toggle delivered" 1 !toggles;
  Alcotest.(check int) "press still delivered" 1 !presses;
  drive_dispose s

let test_adaptive_grid () =
  let open Lui_elements in
  let s = drive_mount ~initial:() ~reducer:(fun () () -> ())
    ~view:(fun _ _ _ ->
      adaptive_grid ~min_column_width:240 ~gap:6 ~padding:8 ~max_columns:3
        [text_field ~text:"Keep this draft" []]) () in
  let grid_node = drive_node s (Drive.Model.Kind "grid") in
  Alcotest.(check bool) "host template" true
    (drive_prop s grid_node "grid-template-columns" = Some (Lui_protocol.StringValue "adaptive(240)"));
  Alcotest.(check bool) "cap" true
    (drive_prop s grid_node "container-query" = Some (Lui_protocol.StringValue "732:0:3"));
  Alcotest.(check bool) "no frame subscription" true
    (drive_prop s grid_node "frame-enabled" = None);
  drive_dispose s;
  List.iter (fun (minimum, gap, padding, cap) ->
    Alcotest.check_raises "invalid track configuration"
      (Invalid_argument "adaptive_grid: invalid track bounds or spacing")
      (fun () ->
        let _view : t = adaptive_grid ~min_column_width:minimum ~gap ~padding
          ~max_columns:cap [] in ()))
    [0,0,0,1; 1,-1,0,1; 1,0,-1,1; 1,0,0,0; 1,0,0,1025;
     1_000_001,0,0,1; 500_000,1,0,2; 240,6,0,max_int]

let test_split_pixel_echoes () =
  let received = ref [] in
  let s = drive_mount ~initial:() ~reducer:(fun model () -> model)
    ~view:(fun _ _ _ -> Lui_elements.split
      ~sizing:(Lui_elements.First_width 246.)
      ~on_resize:(fun event -> received := event :: !received)
      (Lui_elements.column []) (Lui_elements.column [])) () in
  let id = (drive_node s (Drive.Model.Kind "split")).Drive.Model.id in
  drive_send s (Lui_protocol.ValueChanged (id,246.));
  Alcotest.(check int) "the sent pixel width is suppressed as an echo" 0 (List.length !received);
  drive_send s (Lui_protocol.ValueChanged (id,300.));
  drive_send s (Lui_protocol.ValueChanged (id,300.));
  Alcotest.(check int) "a changed pixel width is delivered exactly once" 1 (List.length !received);
  drive_dispose s

let test_text_navigation_callbacks () =
  let open Lui_protocol in
  List.iter (fun (kind,make) ->
    let received = ref [] in
    let s = drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> make (fun event -> received := event :: !received)) () in
    let field = (drive_node s (Drive.Model.Kind kind)).Drive.Model.id in
    drive_send s (NavigatePrevious field);
    drive_send s (NavigateNext field);
    Alcotest.(check bool) "typed handler receives both directions" true
      (!received = [Lui_elements.Next; Lui_elements.Previous]);
    drive_dispose s)
    ["text-field",(fun f -> Lui_elements.text_field ~on_navigate:f []);
     "secure-field",(fun f -> Lui_elements.secure_field ~on_navigate:f []);
     "input",(fun f -> Lui_elements.input ~on_navigate:f []);
     "search-field",(fun f -> Lui_elements.search_field ~on_navigate:f []);
     "textarea",(fun f -> Lui_elements.textarea ~on_navigate:f [])]

let test_button_navigation_callback () =
  let received = ref [] in
  let s = drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> Lui_elements.button ~text:"Day"
        ~on_navigate:(fun event -> received := event :: !received) []) () in
  let id = (drive_node s (Drive.Model.Kind "button")).Drive.Model.id in
  let event = Lui_protocol.NavigationKey (id,"PageDown",true) in
  drive_send s event;
  Alcotest.(check bool) "the public button API delivers typed navigation" true
    (!received=[Lui_elements.Key { key = "PageDown"; shift = true }]);
  drive_dispose s

let test_input_blur_callback () =
  List.iter (fun (kind,make) ->
    let received = ref [] in
    let s = drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> make (fun event -> received:=event::!received)) () in
    let node = drive_node s (Drive.Model.Kind kind) in
    Alcotest.(check bool) "the public constructor enables blur submission" true
      (Drive.Model.prop (drive_tree s) node.id "submit-on-blur"=Some (Lui_protocol.BoolValue true));
    drive_send s (Lui_protocol.Submit node.id);
    Alcotest.(check int) "the constructor retains its submit callback" 1 (List.length !received);
    drive_dispose s)
    ["text-field",(fun f -> Lui_elements.text_field ~submit_on_blur:true ~on_submit:f []);
     "secure-field",(fun f -> Lui_elements.secure_field ~submit_on_blur:true ~on_submit:f []);
     "input",(fun f -> Lui_elements.input ~kind:`time ~submit_on_blur:true ~on_submit:f []);
     "search-field",(fun f -> Lui_elements.search_field ~submit_on_blur:true ~on_submit:f []);
     "textarea",(fun f -> Lui_elements.textarea ~submit_on_blur:true ~on_submit:f [])]

let test_typed_event_decoders () =
  let open Lui_protocol in
  let module E = Lui_event_payloads in
  Alcotest.(check bool) "unit payload" true (E.on_press (Press 7) = Some ());
  Alcotest.(check bool) "modified press has a unit payload" true
    (E.on_press (PressModifiers (7, 3)) = Some ());
  Alcotest.(check bool) "empty text is a valid payload" true
    (E.on_input (TextChanged (7, "")) = Some "");
  Alcotest.(check bool) "text payload" true
    (E.on_input (TextChanged (7, "hello")) = Some "hello");
  Alcotest.(check bool) "false is a valid toggle payload" true
    (E.on_toggle (ToggleChanged (7, false)) = Some false);
  Alcotest.(check bool) "numeric payload" true
    (E.on_value_changed (ValueChanged (7, 2.5)) = Some 2.5);
  Alcotest.(check bool) "picked payload remains the host string" true
    (E.on_picked (Picked (7, "{}")) = Some "{}");
  Alcotest.(check bool) "integral scroll token is preserved" true
    (E.on_scroll_completed (ScrollCompleted (7, 42, "completed"))
     = Some { E.token = 42; outcome = "completed" });
  Alcotest.(check bool) "range payload" true
    (E.on_visible_range (VisibleRange (7, 3, 8))
     = Some (E.Range { first = 3; last = 8 }));
  Alcotest.(check bool) "edge payload" true
    (E.on_visible_range (ScrollEdges (7, true, false))
     = Some (E.Edges { at_start = true; at_end = false }));
  Alcotest.(check bool) "toggle modifiers" true
    (E.on_toggle_detail (ToggleChangedDetail (7, true, 4))
     = Some { E.checked = true; modifiers = 4 });
  let detail = { x = 2.; y = 4.; modifiers = 3; button = 1; target_class = "" } in
  List.iter (fun (decode, event) ->
    Alcotest.(check bool) "pointer fields are preserved" true (decode event = Some detail))
    [ E.on_press_detail, PressDetail (7, detail);
      E.on_pointer_down, PointerDown (7, detail);
      E.on_pointer_up, PointerUp (7, detail);
      E.on_pointer_move, PointerMove (7, detail);
      E.on_pointer_cancel, PointerCancel (7, detail);
      E.on_context_menu, ContextMenuPress (7, detail) ];
  Alcotest.(check bool) "wrong event is not decoded" true (E.on_input (Press 7) = None);
  Alcotest.(check bool) "non-finite number is malformed" true
    (E.on_resize (ValueChanged (7, Float.nan)) = None);
  Alcotest.(check bool) "non-finite coordinate is malformed" true
    (E.on_pointer_down (PointerDown (7, { detail with y = Float.infinity })) = None)

let test_typed_callback_dispatch () =
  let open Lui_protocol in
  let presses = ref 0 and inputs = ref [] and toggles = ref [] and values = ref [] in
  let pointers = ref [] in
  let s = drive_mount ~initial:() ~reducer:(fun model () -> model)
    ~view:(fun _ _ _ ->
      Lui_elements.column
        [ Lui_elements.button ~text:"Typed"
            ~on_press:(fun () -> incr presses)
            ~on_press_detail:(fun detail -> pointers := detail :: !pointers) [];
          Lui_elements.text_field ~text:"initial"
            ~on_input:(fun value -> inputs := value :: !inputs) [];
          Lui_elements.checkbox ~checked:false
            ~on_toggle:(fun checked -> toggles := checked :: !toggles) [];
          Lui_elements.slider ~label:"Typed value" ~value:0.
            ~on_change:(fun value -> values := value :: !values) [] ]) () in
  let node kind = (drive_node s (Drive.Model.Kind kind)).Drive.Model.id in
  drive_send s (Press (node "button"));
  drive_send s (TextChanged (node "text-field", ""));
  drive_send s (TextChanged (node "text-field", "typed"));
  drive_send s (ToggleChanged (node "checkbox", true));
  drive_send s (ValueChanged (node "slider", 0.75));
  let detail = { x = 1.; y = 2.; modifiers = 8; button = 0; target_class = "target" } in
  drive_send s (PressDetail (node "button", detail));
  Alcotest.(check int) "unit handler called" 1 !presses;
  Alcotest.(check (list string)) "string handler called" ["typed"; ""] !inputs;
  Alcotest.(check (list bool)) "bool handler called" [true] !toggles;
  Alcotest.(check bool) "float handler called" true (!values = [0.75]);
  Alcotest.(check bool) "pointer handler called" true (!pointers = [detail]);
  let log = Filename.temp_file "lui-event-diagnostic" ".log" in
  let output = open_out log in
  let stderr_fd = Unix.descr_of_out_channel stderr in
  let saved = Unix.dup stderr_fd in
  flush stderr;
  Fun.protect ~finally:(fun () ->
    flush stderr;
    Unix.dup2 saved stderr_fd;
    Unix.close saved;
    close_out output)
    (fun () ->
      Unix.dup2 (Unix.descr_of_out_channel output) stderr_fd;
      drive_send s (ValueChanged (node "slider", Float.nan));
      drive_send s (PressDetail (node "button", { detail with x = Float.infinity })));
  let input = open_in log in
  let diagnostic = really_input_string input (in_channel_length input) in
  close_in input;
  Sys.remove log;
  Alcotest.(check string) "malformed payloads are diagnosed"
    ("LUI event: malformed on_resize payload; skipping handler\n"
     ^ "LUI event: malformed on_press_detail payload; skipping handler\n")
    diagnostic;
  Alcotest.(check bool) "malformed number skipped" true (!values = [0.75]);
  Alcotest.(check bool) "malformed pointer skipped" true (!pointers = [detail]);
  drive_send s (ValueChanged (node "slider", 0.5));
  Alcotest.(check bool) "valid event after malformed payload still works" true
    (!values = [0.5; 0.75]);
  drive_dispose s

let test_extension_float_events_accept_whole_numbers () =
  let open Lui_protocol in
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "float-probe" [generic_profile ()] false [] []
       [ Lui_extension.event "changed"
           [ Lui_extension.event_field "ratio" Lui_extension.FloatScalar true ] ]);
  Lui_extension.freeze registry;
  let node = ref None and received = ref None in
  let session =
    drive_mount ~registry ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ ->
        Lui_elements.custom (fun context parent ->
          let extension = Lui_ui.extension context "float-probe" in
          Lui_ui.on_event context extension (function
            | ExtensionEvent (_, _, _, values) ->
              received := String_map.find_opt "ratio" values
            | _ -> ());
          Option.iter (fun parent -> Lui_ui.append context parent extension) parent;
          node := Some extension;
          extension))
      ()
  in
  drive_send session
    (ExtensionEvent
       (Option.get !node, "float-probe", "changed",
        String_map.of_list [ "ratio", IntValue 1 ]));
  drive_flush session;
  Alcotest.(check (option (float 0.001))) "whole float wire value is normalized"
    (Some 1.)
    (match !received with Some (FloatValue value) -> Some value | _ -> None);
  drive_dispose session

let test_pointer_events () =
  let open Lui_protocol in
  let detail =
    { x = 12.5; y = 34.5; modifiers = 11; button = 1; target_class = "a b" }
  in
  (* node extraction *)
  Alcotest.(check int) "press-detail node" 7
    (event_node (PressDetail (7, detail)));
  Alcotest.(check int) "pointer-down node" 7
    (event_node (PointerDown (7, detail)));
  Alcotest.(check int) "pointer-up node" 7
    (event_node (PointerUp (7, detail)));
  Alcotest.(check int) "pointer-enter node" 7
    (event_node (PointerEnter 7));
  Alcotest.(check int) "pointer-leave node" 7
    (event_node (PointerLeave 7));
  Alcotest.(check int) "context-menu node" 7
    (event_node (ContextMenuPress (7, detail)));
  (* kind-level support: press-capable kinds take the detail events *)
  List.iter
    (fun kind ->
       Alcotest.(check bool)
         (Printf.sprintf "%s admits press detail"
            (Lui_wire_schema.node_kind_name kind))
         true (event_supported kind (PressDetail (0, detail))))
    [ Button; Column; Radio; Select; Combobox; MenuItem; ListItem; Text;
      TableCell; TimelineItem; FileImage; BottomTab; SwipeAction ];
  Alcotest.(check bool) "input press-detail denied" false
    (event_supported Input (PressDetail (0, detail)));
  Alcotest.(check bool) "text pointer down/up" true
    (event_supported Text (PointerDown (0, detail))
     && event_supported Text (PointerUp (0, detail)));
  (* pointer enter/leave render on every kind but Root *)
  List.iter
    (fun kind ->
       Alcotest.(check bool)
         (Printf.sprintf "%s admits pointer enter/leave"
            (Lui_wire_schema.node_kind_name kind))
         true
         (event_supported kind (PointerEnter 0)
          && event_supported kind (PointerLeave 0)))
    [ Button; Column; Text; Input; Icon; TableCell ];
  Alcotest.(check bool) "root pointer enter denied" false
    (event_supported Root (PointerEnter 0));
  (* context-menu press on the kinds that can host a ContextMenu child *)
  List.iter
    (fun kind ->
       Alcotest.(check bool)
         (Printf.sprintf "%s admits context menu press"
            (Lui_wire_schema.node_kind_name kind))
         true (event_supported kind (ContextMenuPress (0, detail))))
    [ Button; ToggleButton; Toggle; Radio; Slider; NumberStepper; TextField;
      SecureField; Input; SearchField; Textarea; Checkbox; SwitchControl;
      Select; Combobox; MenuItem; ListItem; Accordion; Text; TableCell ];
  Alcotest.(check bool) "column context menu denied" false
    (event_supported Column (ContextMenuPress (0, detail)));
  (* standard nodes admit the family by kind — pointer-enabled only tells
     hosts to attach listeners (same role as press-enabled on Press) *)
  let props entries = List.to_seq entries |> Property_map.of_seq in
  let pointer_on = props [ (PointerEnabled, BoolValue true) ] in
  List.iter
    (fun event ->
       Alcotest.(check bool) "button admits by kind" true
         (event_supported_for_properties Button Property_map.empty event);
       Alcotest.(check bool) "button admits with prop" true
         (event_supported_for_properties Button pointer_on event))
    [ PressDetail (0, detail); PointerDown (0, detail);
      PointerUp (0, detail); PointerEnter 0; PointerLeave 0;
      ContextMenuPress (0, detail) ];
  Alcotest.(check bool) "input press-detail still denied" false
    (event_supported_for_properties Input pointer_on
       (PressDetail (0, detail)));
  Alcotest.(check bool) "input enter admitted" true
    (event_supported_for_properties Input pointer_on (PointerEnter 0));
  (* treeitem rows instead gate the family on pointer-enabled, mirroring
     how Press gates on press-enabled *)
  let treeitem entries =
    props ((RoleValue, StringValue "treeitem") :: entries)
  in
  Alcotest.(check bool) "treeitem detail gated" false
    (event_supported_for_properties Column (treeitem [])
       (PressDetail (0, detail)));
  Alcotest.(check bool) "treeitem enter gated" false
    (event_supported_for_properties Column (treeitem []) (PointerEnter 0));
  Alcotest.(check bool) "treeitem menu gated" false
    (event_supported_for_properties Column (treeitem [])
       (ContextMenuPress (0, detail)));
  Alcotest.(check bool) "treeitem detail with prop" true
    (event_supported_for_properties Column
       (treeitem [ (PointerEnabled, BoolValue true) ])
       (PressDetail (0, detail)));
  Alcotest.(check bool) "treeitem enter with prop" true
    (event_supported_for_properties Column
       (treeitem [ (PointerEnabled, BoolValue true) ])
       (PointerEnter 0));
  (* pointer-enabled is a common bool property (not on root) *)
  Alcotest.(check bool) "pointer-enabled on column" true
    (property_supported Column PointerEnabled);
  Alcotest.(check bool) "pointer-enabled on accordion" true
    (property_supported Accordion PointerEnabled);
  Alcotest.(check bool) "pointer-enabled not on root" false
    (property_supported Root PointerEnabled);
  Alcotest.(check bool) "pointer-enabled bool value" true
    (property_value_supported PointerEnabled (BoolValue true));
  Alcotest.(check bool) "pointer-enabled rejects int" false
    (property_value_supported PointerEnabled (IntValue 1))
;
  let frame_on = props [ (FrameEnabled, BoolValue true) ] in
  Alcotest.(check bool) "frame event gated" false
    (event_supported_for_properties Column Property_map.empty
       (FrameChanged (0, 0., 0., 1., 1.)));
  Alcotest.(check bool) "frame event admitted" true
    (event_supported_for_properties Column frame_on
       (FrameChanged (0, 0., 0., 1., 1.)));
  Alcotest.(check bool) "frame event root denied" false
    (event_supported_for_properties Root frame_on
       (FrameChanged (0, 0., 0., 1., 1.)));
  Alcotest.(check bool) "frame-enabled bool value" true
    (property_value_supported FrameEnabled (BoolValue true));
  Alcotest.(check bool) "frame-enabled rejects int" false
    (property_value_supported FrameEnabled (IntValue 1));
  Alcotest.(check bool) "frame payload extracts" true
    (Lui_event_payloads.on_frame (FrameChanged (0, 1., 2., 3., 4.))
     = Some { x = 1.; y = 2.; width = 3.; height = 4. });
  Alcotest.(check bool) "frame payload rejects nan" true
    (Lui_event_payloads.on_frame (FrameChanged (0, nan, 2., 3., 4.)) = None)

let test_pointer_dispatch () =
  let details = ref 0 in
  let enters = ref 0 in
  let leaves = ref 0 in
  let menus = ref 0 in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [
             Lui_elements.button
               ~text:"Pointer actions"
               ~on_press_detail:(fun _event -> incr details)
               ~on_pointer_enter:(fun _event -> incr enters)
               ~on_pointer_leave:(fun _event -> incr leaves)
               ~on_context_menu:(fun _event -> incr menus) [];
           ])
      ()
  in
  let button = (drive_node s (Drive.Model.Kind "button")).Drive.Model.id in
  let detail =
    { Lui_protocol.x = 1.0; y = 2.0; modifiers = 0; button = 0;
      target_class = "" }
  in
  drive_send s (Lui_protocol.PressDetail (button, detail));
  drive_send s (Lui_protocol.PointerEnter button);
  drive_send s (Lui_protocol.PointerLeave button);
  drive_send s (Lui_protocol.ContextMenuPress (button, detail));
  Alcotest.(check (list int)) "pointer handlers fired" [ 1; 1; 1; 1 ]
    [ !details; !enters; !leaves; !menus ];
  (* kind-unsupported events are still rejected at dispatch *)
  Alcotest.check_raises "unsupported event rejected"
    (Invalid_argument "event is unsupported by node kind")
    (fun () ->
       ignore
         (Lui_app.dispatch_event (drive_app s)
            (Lui_protocol.ValueChanged (button, 0.5))));
  drive_dispose s

let test_dispatch_drops_unset_default_echoes () =
  let inputs = ref 0 in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [
             Lui_elements.text_field
               ~on_input:(fun _event -> incr inputs) [];
           ])
      ()
  in
  let field = (drive_node s (Drive.Model.Kind "text-field")).Drive.Model.id in
  Drive.Session.text_changed s field "";
  Alcotest.(check int) "empty echo on unset text suppressed" 0 !inputs;
  Drive.Session.text_changed s field "x";
  Alcotest.(check int) "typed text delivered" 1 !inputs;
  drive_dispose s

(* A control that already left its unset default must deliver the trip
   back to that default. "" / false / 0.0 are real input, not mount echoes. *)
let test_value_return_to_default_is_delivered () =
  let inputs = ref 0 in
  let toggles = ref 0 in
  let slides = ref 0 in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [
             Lui_elements.text_field ~text:"hello"
               ~on_input:(fun _event -> incr inputs) [];
             Lui_elements.checkbox ~checked:true
               ~on_toggle:(fun _event -> incr toggles) [];
             Lui_elements.slider ~label:"Event value" ~value:0.5
               ~on_change:(fun _event -> incr slides) [];
           ])
      ()
  in
  let field = (drive_node s (Drive.Model.Kind "text-field")).Drive.Model.id in
  let checkbox = (drive_node s (Drive.Model.Kind "checkbox")).Drive.Model.id in
  let slider = (drive_node s (Drive.Model.Kind "slider")).Drive.Model.id in
  Drive.Session.text_changed s field "";
  Alcotest.(check int) "cleared text delivered" 1 !inputs;
  Drive.Session.toggle s checkbox false;
  Alcotest.(check int) "unchecked box delivered" 1 !toggles;
  Drive.Session.value_changed s slider 0.0;
  Alcotest.(check int) "slider zero delivered" 1 !slides;
  drive_dispose s

let test_drop_large_subtree_is_one_detach () =
  let mount count =
    batches := [];
    let app =
      Lui_app.create (recording_backend ()) true
        (fun shown _action -> not shown)
        (fun _context model_source _send ->
          Lui_elements.column
            [
              Lui_elements.if_ ~test:model_source
                (Lui_elements.column
                   (List.init count (fun index ->
                        Lui_elements.text ~value:(string_of_int index) [])));
            ])
    in
    ignore (Lui_app.start app);
    flush_app app;
    batches := [];
    let started = Sys.time () in
    ignore (Lui_app.send app ());
    flush_app app;
    let elapsed = Sys.time () -. started in
    let ops = all_ops () in
    ignore (Lui_app.dispose app);
    (elapsed, ops)
  in
  let count_kind predicate ops =
    List.length (List.filter predicate ops)
  in
  let detaches ops =
    count_kind (function Lui_protocol.DetachSubtree _ -> true | _ -> false) ops
  in
  let removes ops =
    count_kind (function Lui_protocol.RemoveChild _ -> true | _ -> false) ops
  in
  let _elapsed_small, ops_small = mount 50 in
  let elapsed_small, _ = mount 200 in
  let elapsed_large, ops_large = mount 800 in
  Alcotest.(check int) "small drop is one detach" 1 (detaches ops_small);
  Alcotest.(check int) "large drop is one detach" 1 (detaches ops_large);
  (* The branch root is unlinked with one remove-child; descendants leave
     with the detach and are not removed one by one. *)
  Alcotest.(check int) "only the branch root is removed" 1 (removes ops_large);
  if elapsed_large > (elapsed_small *. 12.) +. 0.25 then
    Alcotest.failf "dropping 4x nodes took %gs after %gs" elapsed_large
      elapsed_small

let test_responsive_layout () =
  let open Lui_protocol in
  let open Lui_layout_spec in
  let check = Alcotest.(check bool) in
  List.iter (fun (p, value) ->
      check "invalid layout property" false (property_value_supported p value))
    [ GridTemplateColumns, StringValue "adaptive(0)";
      GridTemplateRows, StringValue "adaptive(5)";
      GridTemplateColumns, StringValue "1fr  2fr";
      GridTemplateRows, StringValue "auto 0fr";
      GridTemplateRows, StringValue "01px";
      GridTemplateRows, StringValue "1000001px";
      GridTemplateColumns, StringValue (String.concat " " (List.init 1025 (fun _ -> "auto")));
      ContainerQuery, StringValue "0:0:1025";
      ContainerQuery, StringValue "320:0:column,";
      ContainerQuery, StringValue "0:0:0";
      FlexBasis, IntValue (-1); GridRowSpan, IntValue 1025; GridRowSpan, IntValue 0 ];
  let rules = [at ~width:480 Row; at ~width:640 ~height:300 Column] in
  let query = encode_query rules in
  check "inclusive query" true (resolve_query ~width:480. ~height:0. query = Some Row);
  check "below threshold" true (resolve_query ~width:479.9 ~height:999. query = None);
  check "last match" true (resolve_query ~width:640. ~height:300. query = Some Column);
  check "unbounded height" true (resolve_query ~width:640. ~height:infinity query = Some Row);
  check "different grid targets" false
    (property_value_supported_for_kind Grid ContainerQuery (StringValue query));
  check "mixed query targets" false
    (property_value_supported_for_kind Lui_protocol.Column ContainerQuery (StringValue "1:0:2,2:0:row"));
  let expected =
    [ GridTemplateColumns, StringValue "auto 120px 2fr";
      GridTemplateRows, StringValue "30px auto";
      GridColumnSpan, IntValue 2; GridRowSpan, IntValue 3;
      ContainerQuery, StringValue "480:0:row,640:300:column";
      FlexLayout, BoolValue true; FlexBasis, IntValue 0; ShrinkValue, FloatValue 2.;
      FlexWrap, StringValue "wrap" ]
  in
  let json = {|{"kind":"grid","grid-template-columns":"auto 120px 2fr",
    "grid-template-rows":"30px auto","children":[
      {"kind":"column","grid-column-span":2,"grid-row-span":3,
       "container-query":"480:0:row,640:300:column","flex-layout":true,"flex-wrap":"wrap",
       "children":[{"kind":"box","flex-basis":0,"shrink":2}]}]}|} in
  let json_view () =
    let data = Result.get_ok (Lui_json_view_parse.parse json) in
    Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ()) data
  in
  let typed_view () =
    let open Lui_elements in
    grid ~grid_template_columns:(Tracks [Auto; Px 120; Fr 2])
      ~grid_template_rows:[Px 30; Auto]
      [grid_span ~columns:2 ~rows:3
         (column ~container_query:rules ~flex_layout:true ~flex_wrap:`wrap
            [box ~flex_basis:0 ~shrink:2. []])]
  in
  List.iter (fun view ->
    let app = Lui_app.create (recording_backend ()) () (fun () () -> ()) (fun _ _ _ -> view ()) in
    flush_app app;
    List.iter (fun (property, value) ->
      check (Lui_wire_schema.property_name property) true
        (List.exists (function SetProp (_, p, v) -> p = property && v = value
          | _ -> false) (all_ops ()))) expected;
    ignore (Lui_app.dispose app)) [typed_view; json_view]

let test_retained_container_size () =
  let open Lui_protocol in
  let open Lui_elements in
  let view label _ _ _ =
    container ~name:"pane" (column [
      responsive Responsive.[at ~min_width:480 [Gap 16]]
        (column ~gap:4 [text ~value:label []])]) in
  let app = Lui_app.create_reloadable (recording_backend ()) "old" "contract"
    () (fun () () -> ()) (view "first") in
  ignore (Lui_app.start app);
  flush_app app;
  let children = Lui_runtime.children (Lui_app.runtime app) in
  let pane = List.hd (children (Lui_app.root_node app)) in
  let item = List.hd (children pane) in
  ignore (Lui_app.dispatch_event app (FrameChanged (pane, 0., 0., 600., 100.)));
  flush_app app;
  Alcotest.(check bool) "wide gap" true (List.mem (SetProp (item, Gap, IntValue 16)) (all_ops ()));
  batches := [];
  let request = Lui_app.request_reload app in
  ignore (Lui_app.reload_view app request "new" "contract" (view "second") 0);
  flush_app app;
  Alcotest.(check bool) "no new measurement required" false
    (List.exists (function SetProp (_, Gap, IntValue 4) | RemoveProp (_, Gap) -> true
      | _ -> false) (all_ops ()));
  ignore (Lui_app.dispose app)

let test_responsive_overrides () =
  let open Lui_protocol in
  let module E = Lui_elements in
  let module R = E.Responsive in
  let json_view () =
    let json = {|{"kind":"column","container-name":"pane","children":[
      {"kind":"row","container-name":"tools","children":[
        {"kind":"column","gap":4,"foreground":"red","responsive":[
          {"container":"pane","min-width":480,"max-width":800,"min-height":200,
           "max-height":400,"min-ratio":1.5,"max-ratio":2.5,
           "set":{"direction":"row","gap":12,"padding":8,"flex-wrap":"wrap",
                  "main":"space-between","cross":"center","width":96,"height":36,
                  "flex-basis":72,"foreground":"blue","order":1}},
          {"max-width":320,"set":{"gap":2,"show":false}}]},
        {"kind":"text","value":"Save"}]}]}|} in
    Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
      (Result.get_ok (Lui_json_view_parse.parse json))
  in
  let typed_view () =
    let open E in
    container ~name:"pane" (column [
      container ~name:"tools" (row [
        responsive R.[
          at ~container:"pane" ~min_width:480 ~max_width:800 ~min_height:200
            ~max_height:400 ~min_ratio:1.5 ~max_ratio:2.5
            [Direction `row; Gap 12; Padding 8; Wrap true; Main `space_between;
             Cross `center; Width 96; Height 36; Basis 72; Foreground "blue"; Order 1];
          at ~max_width:320 [Gap 2; Show false]]
          (column ~gap:4 ~foreground:"red" []);
        text ~value:"Save" []])])
  in
  List.iter (fun view ->
    let app = Lui_app.create (recording_backend ()) () (fun () () -> ()) (fun _ _ _ -> view ()) in
    flush_app app;
    let runtime = Lui_app.runtime app in
    let pane = Lui_app.root_node app in
    let children = Lui_runtime.children runtime in
    let tools = List.hd (children pane) in
    let item = List.hd (children tools) and label = List.nth (children tools) 1 in
    let check = Alcotest.(check bool) in
    let frame id w h =
      batches := [];
      check "measured" true (Lui_app.dispatch_event app (FrameChanged (id, 0., 0., w, h)));
      flush_app app;
      check "no remount" false (List.exists (function
        | CreateNode _ | DropNode _ | DetachSubtree _ -> true | _ -> false) (all_ops ()))
    in
    let emitted op = List.mem op (all_ops ()) in
    let prop key v = check (Lui_wire_schema.property_name key) true
      (emitted (SetProp (item, key, v))) in
    frame pane 480. 320.;
    prop Gap (IntValue 12);
    prop ContainerQuery (StringValue "0:0:row");
    prop MainAlignment (StringValue "space_between");
    prop CrossAlignment (StringValue "center");
    prop FlexWrap (StringValue "wrap");
    prop PaddingValue (IntValue 8);
    prop WidthValue (IntValue 96);
    prop HeightValue (IntValue 36);
    prop FlexBasis (IntValue 72);
    prop ForegroundValue (StringValue "blue");
    check "visual order" true (emitted (MoveChild (tools, label, 0)));
    check "source order" true (children tools = [item; label]);
    frame pane 500. 320.;
    check "same match emits nothing" true (all_ops () = []);
    frame tools 320. 80.;
    prop Gap (IntValue 2);
    prop DisplayValue (StringValue "none");
    frame tools 321. 80.;
    prop Gap (IntValue 12);
    check "visible again" true (emitted (RemoveProp (item, DisplayValue)));
    batches := [];
    Lui_runtime.set_prop runtime item ForegroundValue (StringValue "green");
    flush_app app;
    check "authored update remains masked" true (all_ops () = []);
    frame pane 800. 320.;
    check "inclusive maxima" true (all_ops () = []);
    frame pane 801. 320.;
    prop Gap (IntValue 4);
    prop ForegroundValue (StringValue "green");
    check "restore order" true (emitted (MoveChild (tools, item, 0)));
    check "restore absent" true (emitted (RemoveProp (item, FlexWrap)));
    frame pane 500. 400.;
    check "ratio below range" true (all_ops () = []);
    frame pane 500. 0.;
    check "zero height never matches ratio" true (all_ops () = []);
    ignore (Lui_app.dispose app)) [typed_view; json_view]

let test_clear_absent_properties () =
  let open Lui_protocol in
  let open Lui_elements in
  let app = Lui_app.create (recording_backend ()) () (fun () () -> ())
    (fun _ _ _ -> container (column [
      responsive Responsive.[at ~min_width:400 [Columns 3]] (grid []);
      responsive Responsive.[at ~min_width:400 [Show true]] (text ~value:"draft" [])])) in
  flush_app app;
  Alcotest.(check bool) "stable grid layout before measurement" true
    (List.exists (function SetProp (_, GridTemplateRows, StringValue "auto") -> true
      | _ -> false) (all_ops ()));
  let pane = Lui_app.root_node app in
  List.iter (fun width ->
    batches := [];
    ignore (Lui_app.dispatch_event app (FrameChanged (pane, 0., 0., width, 100.)));
    flush_app app;
    Alcotest.(check bool) "never remove an absent property" false
      (List.exists (function RemoveProp (_, (DisplayValue | GridTemplateColumns | ContainerQuery)) ->
        true | _ -> false) (all_ops ()))) [480.; 320.; 480.];
  ignore (Lui_app.dispose app)

let test_responsive_properties () =
  let open Lui_protocol in
  let module R = Lui_responsive in
  let lookup _ = Some (600., 300.) in
  let expect kind changes expected =
    let rules = [R.at changes] in
    R.validate kind rules;
    let result = R.resolve ~kind ~lookup rules in
    List.iter (fun (key, value) ->
        Alcotest.(check bool) (Lui_wire_schema.property_name key) true
          (Property_map.find_opt key result.props = Some value)) expected
  in
  expect Grid R.[Columns 3]
    [GridTemplateColumns, None; GridColumns, Some (IntValue 3)];
  expect Grid R.[Template (Tracks [Auto; Fr 2]); Rows [Px 24; Auto]]
    [GridTemplateColumns, Some (StringValue "auto 2fr");
     GridTemplateRows, Some (StringValue "24px auto")];
  expect Box R.[Column_span 2; Row_span 3; Background "#eee"; Border_color "#333";
    Border_width 2; Radius 4; Shadow "sm"]
    [GridColumnSpan, Some (IntValue 2); GridRowSpan, Some (IntValue 3);
     BackgroundValue, Some (StringValue "#eee"); BorderColorValue, Some (StringValue "#333");
     BorderWidth, Some (IntValue 2); CornerRadius, Some (IntValue 4); Shadow, Some (StringValue "sm")];
  expect Text R.[Font_size "14px"; Line_height "1.4"; Show true]
    [FontSize, Some (StringValue "14px"); LineHeight, Some (StringValue "1.4"); DisplayValue, None];
  let invalid f = match f () with
    | exception Invalid_argument _ -> ()
    | _ -> Alcotest.fail "invalid responsive input accepted" in
  invalid (fun () -> R.at ~min_width:4 ~max_width:2 [Gap 1]);
  invalid (fun () -> R.at ~min_ratio:nan [Gap 1]);
  invalid (fun () -> R.validate Text [R.at [Columns 2]]);
  invalid (fun () -> R.validate Grid [R.at [Rows [Fr 0]]])

let test_tailwind_classes () =
  let open Lui_protocol in
  let module T = Lui_tailwind in
  let module R = Lui_responsive in
  let resolve ?(lookup = fun _ -> None) ?class_list kind classes =
    let parsed = T.parse_exn ?class_list classes in
    R.validate kind parsed.rules;
    R.resolve ~kind ~lookup parsed.rules in
  let check = Alcotest.(check bool) in
  let expect (result : R.result) props =
    List.iter (fun (key, value) ->
      check (Lui_wire_schema.property_name key) true
        (Property_map.find_opt key result.props = Some (Some value))) props in
  let base = resolve ~class_list:["p-4", true; "unsupported", false; "pl-1.5", true]
    Column "p-1 px-3 p-2\t-mt-0.5 w-[1.5rem] h-px gap-[13px] bg-blue-500/50 rounded-lg" in
  expect base [PaddingValue, IntValue 16; PaddingLeft, IntValue 6; MarginTop, IntValue (-2);
    WidthValue, IntValue 24; HeightValue, IntValue 1; Gap, IntValue 13;
    BackgroundValue, StringValue "#3080ff80"; CornerRadius, IntValue 8];
  check "shorthand clears earlier axis" false (Property_map.mem PaddingHorizontal base.props);
  expect (resolve Text "text-lg/1.5") [LineHeight, StringValue "6px"];
  expect (resolve Text "text-lg/6 text-[#abc] italic font-semibold underline text-center")
    [FontSize, StringValue "18px"; LineHeight, StringValue "24px";
     ForegroundValue, StringValue "#aabbcc"; FontStyle, StringValue "italic";
     FontWeight, IntValue 600; TextAlignment, StringValue "center"];
  expect (resolve Button "hover:bg-primary active:bg-black disabled:opacity-50")
    [HoverBackground, StringValue "primary"; PressedBackground, StringValue "#000000";
     DisabledOpacity, FloatValue 0.5];
  expect (resolve Text "truncate") [WhiteSpace, StringValue "nowrap";
    TextOverflow, StringValue "ellipsis"; Overflow, StringValue "hidden"];
  expect (resolve Column "p-.5 m-[0.03125rem] h-[0.49px]") [PaddingValue, IntValue 2;
    MarginValue, IntValue 1; HeightValue, IntValue 0];
  let grid = resolve Grid "grid grid-cols-[auto_2fr] grid-rows-2" in
  expect grid [GridTemplateColumns, StringValue "auto 2fr"; GridTemplateRows, StringValue "1fr 1fr"];
  let span = resolve Box "col-span-3 row-span-2 -order-2" in
  expect span [GridColumnSpan, IntValue 3; GridRowSpan, IntValue 2];
  Alcotest.(check int) "order" (-2) span.order;
  let at width height =
    resolve Column ~lookup:(function Some "pane" -> Some (width, height) | _ -> None)
      "@lg/pane:gap-8 @md/pane:gap-4 @sm/pane:gap-2 gap-1 @md/other:gap-9 \
       @max-md/pane:p-1 @max-lg/pane:p-2 @sm/pane:@max-lg/pane:w-5 \
       @min-h-[200px]/pane:@min-ratio-[2/1]/pane:h-9 \
       @min-[28rem]/pane:mt-2 @max-ratio-[2/1]/pane:ml-4" in
  expect (at 447.5 240.) [Gap, IntValue 8; PaddingValue, IntValue 4; WidthValue, IntValue 20;
    MarginLeft, IntValue 16];
  expect (at 448. 224.) [Gap, IntValue 16; PaddingValue, IntValue 8; HeightValue, IntValue 36;
    MarginTop, IntValue 8];
  check "ratio max exclusive" false (Property_map.mem MarginLeft (at 448. 224.).props);
  let wide = at 512. 199. in
  expect wide [Gap, IntValue 32];
  List.iter (fun key -> check "outside range" false (Property_map.mem key wide.props))
    [PaddingValue; WidthValue; HeightValue];
  expect (resolve Column "@md:gap-2 gap-1 @max-md:gap-4") [Gap, IntValue 4];
  let invalid = ["bad"; "@sm/a:@md/b:gap-1"; "@md:@max-md:p-1"; "hover:p-2";
    "p-[1e2px]"; "p-[nanpx]"; "p-999999999999"; "p-1..2"; "bg-[#abcde]";
    "grid-cols-[0fr]"; "opacity-101"; "@min-ratio-[1/0]:p-0"] in
  check "all errors in source order" true (T.parse (String.concat " " invalid) = Error invalid);
  check "token limit" true (Result.is_error (T.parse (String.concat " " (List.init 1025 (fun _ -> "p-1")))));
  check "byte limit" true (Result.is_error (T.parse (String.make 65537 ' ')))

let test_tailwind_runtime () =
  let open Lui_protocol in
  let module E = Lui_elements in
  let typed () =
    let open E in
    tw "@container/pane p-2 border" (column [
      tw "@container/inner" (row [
        responsive Responsive.[at ~min_width:200 [Gap 7; Padding 5]]
          (tw ~class_list:["@md/pane:gap-4!", true; "bad", false]
             "gap-1 p-2 @md/pane:max-w-12 @md/pane:!p-4 @md/pane:mt-2 @md:ml-2" (column ~gap:3 ~width:96 []))])]) in
  let json () =
    let json = {|{"kind":"column","class":"@container/pane p-2 border","children":[
      {"kind":"row","class":"@container/inner","children":[
        {"kind":"column","gap":3,"width":96,"class":"gap-1 p-2 @md/pane:max-w-12 @md/pane:!p-4 @md/pane:mt-2 @md:ml-2",
         "classList":{"@md/pane:gap-4!":true,"bad":false},
         "responsive":[{"min-width":200,"set":{"gap":7,"padding":5}}]}]}]}|} in
    Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
      (Result.get_ok (Lui_json_view_parse.parse json)) in
  List.iter (fun view ->
    batches := [];
    let app = Lui_app.create (recording_backend ()) () (fun () () -> ()) (fun _ _ _ -> view ()) in
    flush_app app;
    let runtime = Lui_app.runtime app in
    let pane = Lui_app.root_node app in
    let first node = List.hd (Lui_runtime.children runtime node) in
    let inner = first pane in
    let target = first inner in
    let check = Alcotest.(check bool) in
    let emitted op = List.mem op (all_ops ()) in
    let prop key n = check (Lui_wire_schema.property_name key) true
      (emitted (SetProp (target, key, IntValue n))) in
    let frame node w =
      batches := [];
      check "measured" true (Lui_app.dispatch_event app (FrameChanged (node, 0., 0., w, 100.)));
      flush_app app in
    prop Gap 3;
    prop PaddingValue 8;
    frame inner 200.;
    prop Gap 7;
    prop PaddingValue 5;
    frame pane 465.5;
    check "subtract padding and border" true (all_ops () = []);
    frame pane 466.;
    prop Gap 16;
    prop PaddingValue 16;
    prop WidthValue 48;
    prop MarginTop 8;
    check "nearest does not fall through" false (emitted (SetProp (target, MarginLeft, IntValue 8)));
    batches := [];
    Lui_runtime.set_prop runtime target Gap (IntValue 6);
    flush_app app;
    check "important masks update" true (all_ops () = []);
    batches := [];
    Lui_runtime.set_prop runtime pane PaddingValue (IntValue 9);
    flush_app app;
    prop Gap 7;
    prop PaddingValue 5;
    prop WidthValue 96;
    check "updated content width" true (emitted (RemoveProp (target, MarginTop)));
    frame inner 199.;
    prop Gap 6;
    prop PaddingValue 8;
    ignore (Lui_app.dispose app)) [typed; json]

let test_tailwind_slots_and_grids () =
  let open Lui_protocol in
  let run json check =
    let view = Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
      (Result.get_ok (Lui_json_view_parse.parse json)) in
    batches := [];
    let app = Lui_app.create (recording_backend ()) () (fun () () -> ()) (fun _ _ _ -> view) in
    Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app)) (fun () ->
      flush_app app;
      check (all_ops ())) in
  let check = Alcotest.(check bool) in
  run {|{"kind":"dropdown-menu","class":"@container/pane","children":[]}|}
    (fun ops -> check "standalone menu decorated once" true
      (List.exists (function CreateNode (_, DropdownMenu) -> true | _ -> false) ops));
  run {|{"kind":"column","children":[{"kind":"context-menu","children":[
          {"kind":"menu-item","id":"edit","text":"Edit","class":"text-[#123456]"}]}]}|}
    (fun ops -> check "context menu style" true
      (List.exists (function SetProp (_, ForegroundValue, StringValue "#123456") -> true | _ -> false) ops));
  run {|{"kind":"grid","container-query":"400:0:3","class":"grid-cols-1"}|}
    (fun ops ->
      check "class provides the local query fallback" true
        (List.exists (function SetProp (_, GridColumns, IntValue 1) -> true | _ -> false) ops);
      check "local query remains active" true
        (List.exists (function SetProp (_, ContainerQuery, StringValue "400:0:3") ->
          true | _ -> false) ops);
      check "query is not masked" false
        (List.exists (function RemoveProp (_, ContainerQuery) -> true | _ -> false) ops));
  run {|{"kind":"grid","columns":2,"class":"grid-cols-[80px_1fr]"}|}
    (fun ops -> check "authored count excludes utility template" false
      (List.exists (function SetProp (_, GridTemplateColumns, _) -> true | _ -> false) ops));
  run {|{"kind":"grid","class":"grid-cols-1 md:grid-cols-2","children":[
          {"kind":"box","class":"col-span-2"}]}|}
    (fun ops -> check "numeric grid classes stay on the spanning layout path" true
      (List.exists (function SetProp (_, GridTemplateRows, StringValue "auto") -> true | _ -> false) ops))

let test_tailwind_environment () =
  let open Lui_protocol in
  let module R = Lui_responsive in
  let module T = Lui_tailwind in
  let check = Alcotest.(check bool) in
  let resolve ?viewport_width ?dark ?(pane = 500.) classes =
    let style = T.parse_exn classes in
    let lookup _ = Some (pane, 200.) in
    (R.resolve ?viewport_width ?dark ~kind:Column ~lookup style.rules).props in
  let gap props n =
    check ("gap " ^ string_of_int n) true (Property_map.find_opt Gap props = Some (Some (IntValue n))) in
  List.iter (fun (prefix, size) ->
    let classes = "max-" ^ prefix ^ ":gap-1 " ^ prefix ^ ":gap-2 gap-0" in
    gap (resolve classes) 0;
    gap (resolve ~viewport_width:(size -. 0.5) classes) 4;
    gap (resolve ~viewport_width:size classes) 8)
    ["sm", 640.; "md", 768.; "lg", 1024.; "xl", 1280.; "2xl", 1536.];
  let flex = "flex-1 md:flex-none" in
  check "flex one starts at zero" true
    (Property_map.find_opt FlexBasis (resolve flex) = Some (Some (IntValue 0)));
  check "flex none restores natural sizing" true
    (Property_map.find_opt FlexBasis (resolve ~viewport_width:768. flex) = Some None);
  check "default direction does not override an explicit direction" true
    (Property_map.find_opt ContainerQuery (resolve ~viewport_width:768. "flex-col md:flex") =
      Some (Some (StringValue "0:0:column")));
  let mixed = "dark:md:@md:gap-5 dark:gap-4 @md:gap-3 lg:gap-2 md:gap-1 gap-0" in
  gap (resolve ~viewport_width:1024. ~pane:400. mixed) 8;
  gap (resolve ~viewport_width:1024. mixed) 12;
  gap (resolve ~viewport_width:767. ~dark:true mixed) 16;
  gap (resolve ~viewport_width:768. ~dark:true mixed) 20;
  gap (resolve ~viewport_width:768. ~dark:true ~pane:400. mixed) 16;
  let range = "gap-0 min-[48rem]:max-[900px]:gap-2" in
  gap (resolve ~viewport_width:768. range) 8;
  gap (resolve ~viewport_width:900. range) 0;
  List.iter (fun s -> check s true (Result.is_error (T.parse s)))
    ["md:max-md:p-2"; "max-[0px]:p-1"; "xs:gap-4"; "min-[xx]:p-2"; "w-fuller"];
  let json = {|{"kind":"themed","children":[{"kind":"column","children":[
    {"kind":"column","class":"w-full md:w-20 dark:md:w-full"},
    {"kind":"column","theme-mode":"light","class":"gap-1 dark:gap-2"},
    {"kind":"column","theme-mode":"system","class":"gap-1 dark:gap-2"}
  ]}]}|} in
  let view () = Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
    (Result.get_ok (Lui_json_view_parse.parse json)) in
  batches := [];
  let app = Lui_app.create (recording_backend ()) () (fun () () -> ()) (fun _ _ _ -> view ()) in
  let root = Lui_app.root_node app and runtime = Lui_app.runtime app in
  flush_app app;
  let target, light, system = match Lui_runtime.children runtime root with
    | [a; b; c] -> a, b, c | _ -> Alcotest.fail "expected three children" in
  let emitted op = List.mem op (all_ops ()) in
  let width v = check "resolved width" true (emitted (SetProp (target, WidthValue, v))) in
  let full = StringValue "100%" in
  width full;
  check "one root subscription" true
    (List.filter (function SetProp (_, EnvironmentEnabled, _) -> true | _ -> false) (all_ops ())
     = [SetProp (root, EnvironmentEnabled, BoolValue true)]);
  let update node w dark = Lui_app.dispatch_event app (EnvironmentChanged (node, w, dark)) in
  check "unsubscribed node" false (update target 900. true);
  check "invalid width" false (update root nan true);
  let report w dark =
    batches := [];
    check "accepted" true (update root w dark);
    flush_app app in
  report 768. false;
  width (IntValue 80);
  report 768. false;
  check "duplicate report" true (all_ops () = []);
  report 768. true;
  width full;
  check "local light" false (emitted (SetProp (light, Gap, IntValue 8)));
  check "system dark" true (emitted (SetProp (system, Gap, IntValue 8)));
  batches := [];
  Lui_app.set_theme_mode app `light;
  flush_app app;
  width (IntValue 80);
  check "system ignores parent" false (emitted (SetProp (system, Gap, IntValue 4)));
  report 768. false;
  check "system light" true (emitted (SetProp (system, Gap, IntValue 4)));
  batches := [];
  Lui_app.set_theme_mode app `dark;
  flush_app app;
  width full;
  report 767. false;
  check "no remount" false (List.exists (function CreateNode _ | DropNode _ -> true | _ -> false) (all_ops ()));
  ignore (Lui_app.dispose app)

let test_shrink_contract () =
  let open Lui_protocol in
  let shrink = Lui_wire.property_of_name "shrink" in
  List.iter (fun kind ->
    Alcotest.(check bool) "shrink is restricted to layout containers"
      (List.mem kind [Row; Column; Box]) (property_supported kind shrink))
    Lui_wire_schema.all_node_kinds;
  List.iter (fun (value, accepted) ->
    Alcotest.(check bool) "shrink accepts only finite nonnegative floats"
      accepted (property_value_supported shrink value))
    [FloatValue 0., true; FloatValue 1.5, true; FloatValue (-1.), false;
     FloatValue nan, false; FloatValue infinity, false; IntValue 0, false];
  let mount ?shrink host configure =
    let backend = { (recording_backend ()) with
      backend_profile = profile GenericOS host } in
    Lui_app.create backend () (fun model () -> model)
      (fun _ _ _ ->
        Lui_elements.custom (fun context parent ->
          let node = Lui_elements.mount context ?parent (Lui_elements.row ?shrink []) in
          configure context node;
          node))
  in
  List.iter (fun host ->
    let set = ref (fun () -> ()) and remove = ref (fun () -> ()) in
    let app = mount host (fun context node ->
      set := (fun () -> Lui_ui.float_property context node shrink 0.);
      remove := (fun () ->
        Lui_runtime.remove_prop context.Lui_ui.ui_application node shrink)) in
    flush_app app;
    Alcotest.(check bool) "omitted shrink leaves the host default" false
      (List.exists (function SetProp (_, p, _) -> p = shrink | _ -> false) (all_ops ()));
    !set ();
    flush_app app;
    Alcotest.(check bool) "supported host receives explicit nonshrink" true
      (List.exists (function SetProp (_, p, FloatValue 0.) -> p = shrink | _ -> false) (all_ops ()));
    !remove ();
    flush_app app;
    Alcotest.(check bool) "removal restores the host default" true
      (List.exists (function RemoveProp (_, p) -> p = shrink | _ -> false) (all_ops ()));
    Alcotest.(check bool) "shrink does not author grow" false
      (List.exists (function SetProp (_, GrowValue, _) -> true | _ -> false) (all_ops ()));
    ignore (Lui_app.dispose app))
    [WebHost; GenericHost; SwiftUIHost; KotlinHost];
  let app = mount GenericHost (fun context node ->
    Lui_runtime.set_prop context.Lui_ui.ui_application node FocusWithinEnabled (BoolValue true);
    Lui_runtime.remove_prop context.Lui_ui.ui_application node FocusWithinEnabled) in
  flush_app app;
  Alcotest.(check bool) "generic host observes focus within" true
    (List.exists (function SetProp (_, p, BoolValue true) -> p = FocusWithinEnabled | _ -> false) (all_ops ()));
  ignore (Lui_app.dispose app);
  List.iter (fun host ->
    let app = mount ~shrink:0. host (fun context node ->
      Lui_runtime.set_prop context.Lui_ui.ui_application node FocusWithinEnabled (BoolValue true);
      Lui_runtime.remove_prop context.Lui_ui.ui_application node FocusWithinEnabled) in
    flush_app app;
    Alcotest.(check bool) "native hosts ignore schema web-only hints" false
      (List.exists (function
        | SetProp (_, p, _) | RemoveProp (_, p) -> Lui_wire_schema.property_web_only p
        | _ -> false) (all_ops ()));
    ignore (Lui_app.dispose app))
    [SwiftUIHost; KotlinHost]

let test_float_encoding_rejects_non_finite () =
  let open Lui_protocol in
  Alcotest.check_raises "nan rejected"
    (Invalid_argument "float value is not finite") (fun () ->
      ignore (Lui_wire.encode_value (FloatValue nan)));
  Alcotest.check_raises "infinity rejected"
    (Invalid_argument "float value is not finite") (fun () ->
      ignore (Lui_wire.encode_value (FloatValue infinity)));
  Alcotest.(check string) "integral float keeps a decimal" "1.0"
    (Lui_wire.encode_value (FloatValue 1.0));
  let precise = 1.0 +. epsilon_float in
  Alcotest.(check string) "round-trip digits"
    (Printf.sprintf "%.17g" precise)
    (Lui_wire.encode_value (FloatValue precise));
  Alcotest.(check bool) "progress rejects nan" false
    (property_value_supported ProgressValue (FloatValue nan));
  Alcotest.(check bool) "grow rejects infinity" false
    (property_value_supported GrowValue (FloatValue infinity));
  Alcotest.(check bool) "anchor rejects nan" false
    (property_value_supported AnchorOffset (FloatValue nan))

let test_keyed_mount_failure_keeps_previous_rows () =
  let boom = ref false in
  let app =
    Lui_app.create (recording_backend ()) [ "a" ]
      (fun _model next -> next)
      (fun _context model_source _send ->
        Lui_elements.column
          [
            Lui_elements.keyed ~source:model_source ~key:(fun item -> item)
              ~cmp:String.compare
              ~mount:(fun item_source ->
                if !boom && Signal.sample item_source = "bad" then
                  failwith "keyed mount failed";
                Lui_elements.text ~value_signal:item_source []);
          ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  batches := [];
  boom := true;
  Alcotest.check_raises "mount failure" (Failure "keyed mount failed")
    (fun () ->
      ignore (Lui_app.send app [ "bad" ]);
      flush_app app);
  Alcotest.(check int) "failed mount committed no text" 0
    (creates_text_count (all_ops ()));
  Alcotest.(check bool) "failed mount dropped nothing" false
    (drops_node (all_ops ()));
  ignore (Lui_app.dispose app)

(* Extension fingerprint sync: the gallery declares its extension schemas
   once in Extension_schemas (OCaml); host apps mirror the canonical
   fingerprint strings as literals. Lui_extension_check compares the two so
   drift fails here instead of surfacing as a runtime "extension fingerprint
   mismatch" blank screen. *)

let source_root () =
  match Sys.getenv_opt "DUNE_SOURCEROOT" with
  | Some root -> root
  | None ->
    let rec ascend depth dir =
      if depth > 12 then
        failwith "could not locate repository root (dune-project)"
      else if
        Sys.file_exists (Filename.concat dir "dune-project")
        && not
             (String.equal (Filename.basename dir) "_build"
             || String.equal (Filename.basename (Filename.dirname dir))
                  "_build")
      then dir
      else ascend (depth + 1) (Filename.dirname dir)
    in
    ascend 0 (Sys.getcwd ())

let read_file path =
  let channel = open_in_bin path in
  let contents =
    really_input_string channel (in_channel_length channel)
  in
  close_in channel;
  contents

let contains source pattern =
  let n = String.length pattern in
  let last = String.length source - n in
  let rec loop i = i <= last && (String.sub source i n = pattern || loop (i + 1)) in
  loop 0

let replace_first source pattern replacement =
  let n = String.length pattern in
  let last = String.length source - n in
  let rec loop i =
    if i > last then None
    else if String.sub source i n = pattern then
      Some
        (String.sub source 0 i ^ replacement
        ^ String.sub source (i + n) (String.length source - i - n))
    else loop (i + 1)
  in
  loop 0

let gallery_schema identifier =
  let registry = Extension_schemas.registry () in
  match Lui_extension.schema registry identifier with
  | Some schema -> schema
  | None -> Alcotest.fail ("unregistered schema " ^ identifier)

let test_fingerprint_format () =
  Alcotest.(check string) "apple-map fingerprint"
    "lui-extension-v1|9:apple-map|profiles:ios/swiftui,macos/swiftui|standard-children:0|children:16:apple-map-marker|properties:14:latitude-delta:float:required:none,15:longitude-delta:float:required:none,8:latitude:float:required:none,9:longitude:float:required:none|events:"
    (Lui_extension.fingerprint (gallery_schema "apple-map"));
  Alcotest.(check string) "marker fingerprint"
    "lui-extension-v1|16:apple-map-marker|profiles:ios/swiftui,macos/swiftui|standard-children:0|children:|properties:5:title:string:required:none,8:latitude:float:required:none,9:longitude:float:required:none|events:"
    (Lui_extension.fingerprint (gallery_schema "apple-map-marker"));
  Alcotest.(check string) "tweak fingerprint"
    "lui-tweak-v1|14:gallery-accent|profiles:android/kotlin,ios/swiftui,macos/swiftui,web/web|properties:"
    (Lui_extension.tweak_fingerprint (gallery_schema "gallery-accent"))

let test_drift_is_caught () =
  let registry = Extension_schemas.registry () in
  let source =
    "fingerprint: \"lui-extension-v1|9:apple-map|profiles:ios/swiftui,macos/swiftui|standard-children:0|children:16:apple-map-marker|properties:14:latitude-delta:float:required:none,15:longitude-delta:float:required:none,8:latitude:float:required:none,9:longitude:float:required:none|events:\""
  in
  (* Drop the marker child from apple-map's host literal only. *)
  let drifted =
    match
      replace_first source "|children:16:apple-map-marker|" "|children:|"
    with
    | Some value -> value
    | None -> Alcotest.fail "gallery source did not contain the expected literal"
  in
  (match Lui_extension_check.check_registry registry drifted with
   | [ Lui_extension_check.Drifted { declaration; expected } ] ->
     Alcotest.(check string) "drifted identifier" "apple-map"
       declaration.host_identifier;
     Alcotest.(check bool) "expected keeps the child" true
       (contains expected "16:apple-map-marker")
   | _ -> Alcotest.fail "expected exactly one drifted fingerprint");
  (* A host literal for an extension the OCaml side never declared. *)
  let undeclared =
    source
    ^ "\n    fingerprint: \"lui-extension-v1|8:fake-map|profiles:ios/swiftui|standard-children:0|children:|properties:|events:\"\n"
  in
  (match Lui_extension_check.check_registry registry undeclared with
   | [ Lui_extension_check.Undeclared_identifier declaration ] ->
     Alcotest.(check string) "undeclared identifier" "fake-map"
       declaration.host_identifier
   | _ -> Alcotest.fail "expected exactly one undeclared identifier");
  (* Single-quoted literals are extracted the same way. *)
  let quoted_source =
    "fingerprint: 'lui-extension-v1|9:apple-map|profiles:ios/swiftui,macos/swiftui|standard-children:1|children:16:apple-map-marker|properties:14:latitude-delta:float:required:none,15:longitude-delta:float:required:none,8:latitude:float:required:none,9:longitude:float:required:none|events:'"
  in
  match Lui_extension_check.check_registry registry quoted_source with
  | [ Lui_extension_check.Drifted { declaration; expected } ] ->
    Alcotest.(check string) "quoted identifier" "apple-map"
      declaration.host_identifier;
    Alcotest.(check bool) "expected has standard-children:0" true
      (contains expected "standard-children:0")
  | _ -> Alcotest.fail "expected exactly one drifted single-quoted fingerprint"


let test_menu_trigger_rules () =
  let open Lui_protocol in
  Alcotest.(check bool) "trigger hosts dropdown-menu" true
    (child_kind_supported MenuTrigger DropdownMenu);
  Alcotest.(check bool) "trigger rejects menu-item child" false
    (child_kind_supported MenuTrigger MenuItem);
  Alcotest.(check bool) "dropdown-menu accepts trigger" true
    (child_kind_supported DropdownMenu MenuTrigger);
  Alcotest.(check bool) "menu-item keeps context-menu" true
    (child_kind_supported MenuItem ContextMenu);
  Alcotest.(check bool) "menu-item keeps dropdown-menu" true
    (child_kind_supported MenuItem DropdownMenu);
  Alcotest.(check bool) "context-menu rejects trigger" false
    (child_kind_supported ContextMenu MenuTrigger);
  Alcotest.(check bool) "toolbar accepts trigger" true
    (child_kind_supported Toolbar MenuTrigger);
  Alcotest.(check bool) "trigger allows text" true
    (property_supported MenuTrigger TextValue);
  Alcotest.(check bool) "trigger allows icon" true
    (property_supported MenuTrigger InlineIconName);
  Alcotest.(check bool) "trigger allows explicit text alignment" true
    (property_supported MenuTrigger TextAlignment);
  Alcotest.(check bool) "trigger allows label" true
    (property_supported MenuTrigger AccessibilityLabel);
  Alcotest.(check bool) "trigger drops width" false
    (property_supported MenuTrigger WidthValue);
  Alcotest.(check bool) "trigger drops size" false
    (property_supported MenuTrigger SizeValue);
  Alcotest.(check bool) "trigger drops press" false
    (property_supported MenuTrigger PressEnabled);
  let props entries = List.to_seq entries |> Property_map.of_seq in
  Alcotest.(check bool) "icon+label ok" true
    (node_properties_supported MenuTrigger
       (props [ (InlineIconName, StringValue "ellipsis");
                (AccessibilityLabel, StringValue "Account menu") ]));
  Alcotest.(check bool) "icon without label rejected" false
    (node_properties_supported MenuTrigger
       (props [ (InlineIconName, StringValue "ellipsis") ]));
  Alcotest.(check bool) "empty trigger rejected" false
    (node_properties_supported MenuTrigger (props []));
  Alcotest.(check bool) "text-only ok" true
    (node_properties_supported MenuTrigger
       (props [ (TextValue, StringValue "More") ]))

let test_list_item_accessibility_value () =
  let open Lui_protocol in
  Alcotest.(check bool) "list rows admit accessibility values" true
    (property_supported ListItem AccessibilityValue);
  let session =
    drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ ->
        Lui_elements.list
          [ Lui_elements.list_item ~label:"Reduo account" ~accessibility_value:"artifacttest"
              [ Lui_elements.text ~value:"Reduo account" [] ] ])
      ()
  in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let row = drive_node session (Drive.Model.Kind "list-item") in
    Alcotest.(check bool) "label emits" true
      (drive_prop session row "accessibility-label" = Some (StringValue "Reduo account"));
    Alcotest.(check bool) "value emits" true
      (drive_prop session row "accessibility-value" = Some (StringValue "artifacttest")))

let test_list_suite_rules () =
  let open Lui_protocol in
  (* explicit sections *)
  Alcotest.(check bool) "list hosts section" true
    (child_kind_supported ListContainer ListSection);
  Alcotest.(check bool) "section rejects list parent" false
    (child_kind_supported ListSection ListSection);
  Alcotest.(check bool) "section outside list rejected" false
    (child_kind_supported Row ListSection);
  Alcotest.(check bool) "section hosts row" true
    (child_kind_supported ListSection ListItem);
  Alcotest.(check bool) "section rejects text row" false
    (child_kind_supported ListSection Text);
  Alcotest.(check bool) "section hosts header" true
    (child_kind_supported ListSection ListSectionHeader);
  Alcotest.(check bool) "section hosts footer" true
    (child_kind_supported ListSection ListSectionFooter);
  Alcotest.(check bool) "header needs section parent" false
    (child_kind_supported ListContainer ListSectionHeader);
  (* swipe actions *)
  Alcotest.(check bool) "row hosts swipe-actions" true
    (child_kind_supported ListItem SwipeActions);
  Alcotest.(check bool) "swipe-actions needs list-item" false
    (child_kind_supported ListSection SwipeActions);
  Alcotest.(check bool) "swipe-actions hosts action" true
    (child_kind_supported SwipeActions SwipeAction);
  Alcotest.(check bool) "action needs swipe-actions" false
    (child_kind_supported ListItem SwipeAction);
  Alcotest.(check bool) "swipe-actions rejects row" false
    (child_kind_supported SwipeActions ListItem);
  (* props *)
  Alcotest.(check bool) "section key" true
    (property_supported ListSection KeyValue);
  Alcotest.(check bool) "section separator" true
    (property_supported ListSection SeparatorValue);
  Alcotest.(check bool) "section drops text" false
    (property_supported ListSection TextValue);
  Alcotest.(check bool) "row key" true
    (property_supported ListItem KeyValue);
  Alcotest.(check bool) "row separator" true
    (property_supported ListItem SeparatorValue);
  Alcotest.(check bool) "key rejected elsewhere" false
    (property_supported Button KeyValue);
  Alcotest.(check bool) "list style" true
    (property_supported ListContainer StyleValue);
  Alcotest.(check bool) "list scroll token" true
    (property_supported ListContainer ScrollToken);
  Alcotest.(check bool) "list tracks visible range" true
    (property_supported ListContainer TrackVisibleRange);
  Alcotest.(check bool) "scroll props list-only" false
    (property_supported ListItem ScrollToken);
  Alcotest.(check bool) "action edge" true
    (property_supported SwipeAction EdgeValue);
  Alcotest.(check bool) "action icon" true
    (property_supported SwipeAction InlineIconName);
  Alcotest.(check bool) "action drops width" false
    (property_supported SwipeAction WidthValue);
  Alcotest.(check bool) "swipe-actions container bare" false
    (property_supported SwipeActions TextValue);
  (* prop value vocab *)
  Alcotest.(check bool) "style vocab" true
    (property_value_supported StyleValue (StringValue "inset-grouped"));
  Alcotest.(check bool) "style rejects junk" false
    (property_value_supported StyleValue (StringValue "cards"));
  Alcotest.(check bool) "anchor vocab" true
    (property_value_supported ScrollAnchor (StringValue "center"));
  Alcotest.(check bool) "separator vocab" true
    (property_value_supported SeparatorValue (StringValue "hidden"));
  Alcotest.(check bool) "edge vocab" true
    (property_value_supported EdgeValue (StringValue "leading"));
  Alcotest.(check bool) "token is int" true
    (property_value_supported ScrollToken (IntValue 3));
  Alcotest.(check bool) "token rejects string" false
    (property_value_supported ScrollToken (StringValue "3"));
  Alcotest.(check bool) "list accepts scroll start threshold" true
    (property_supported ListContainer ScrollStartThreshold);
  Alcotest.(check bool) "virtual list accepts scroll end threshold" true
    (property_supported VirtualList ScrollEndThreshold);
  Alcotest.(check bool) "scroll thresholds list-only" false
    (property_supported ListItem ScrollStartThreshold);
  List.iter
    (fun (label, value, expected) ->
       Alcotest.(check (pair bool bool)) label (expected, expected)
         ( property_value_supported ScrollStartThreshold value
         , property_value_supported ScrollEndThreshold value ))
    [ "zero scroll threshold", FloatValue 0., true
    ; "positive scroll threshold", FloatValue 200., true
    ; "negative scroll threshold", FloatValue (-0.1), false
    ; "non-finite scroll threshold", FloatValue nan, false
    ; "typed scroll threshold", IntValue 200, false ];
  (* events *)
  Alcotest.(check bool) "list scroll-completed" true
    (event_supported ListContainer (ScrollCompleted (0, 0, "")));
  Alcotest.(check bool) "list visible-range" true
    (event_supported ListContainer (VisibleRange (0, 0, 0)));
  Alcotest.(check bool) "scroll events list-only" false
    (event_supported ListItem (ScrollCompleted (0, 0, "")));
  Alcotest.(check bool) "action press" true
    (event_supported SwipeAction (Press 0));
  Alcotest.(check bool) "row toggle" true
    (event_supported ListItem (ToggleChanged (0, true)));
  (* disclosure rows *)
  let props entries = List.to_seq entries |> Property_map.of_seq in
  Alcotest.(check bool) "disclosure row ok" true
    (node_properties_supported ListItem
       (props [ (Expanded, BoolValue true); (ToggleEnabled, BoolValue true) ]));
  Alcotest.(check bool) "expanded needs toggle-enabled" false
    (node_properties_supported ListItem
       (props [ (Expanded, BoolValue true) ]));
  Alcotest.(check bool) "tree level still needs treeitem" false
    (node_properties_supported ListItem
       (props [ (TreeLevel, IntValue 1); (Expanded, BoolValue true);
                (ToggleEnabled, BoolValue true) ]));
  (* swipe-action needs a label or icon *)
  Alcotest.(check bool) "action text ok" true
    (node_properties_supported SwipeAction
       (props [ (TextValue, StringValue "Archive") ]));
  Alcotest.(check bool) "action icon ok" true
    (node_properties_supported SwipeAction
       (props [ (InlineIconName, StringValue "trash") ]));
  Alcotest.(check bool) "bare action rejected" false
    (node_properties_supported SwipeAction (props []))

let test_file_picker () =
  let open Lui_protocol in
  Alcotest.(check bool) "file-picker hosts children" true
    (can_contain_children FilePicker);
  Alcotest.(check bool) "picked is a file-picker event" true
    (event_supported_for_properties FilePicker Property_map.empty
       (Picked (0, "{}")));
  Alcotest.(check bool) "dismiss is a file-picker event" true
    (event_supported_for_properties FilePicker Property_map.empty
       (Dismiss 0));
  Alcotest.(check bool) "picked is not a button event" false
    (event_supported_for_properties Button Property_map.empty
       (Picked (0, "{}")));
  Alcotest.(check bool) "request prop allowed" true
    (property_supported FilePicker PickerRequest);
  Alcotest.(check bool) "types prop allowed" true
    (property_supported FilePicker PickerTypes);
  Alcotest.(check bool) "multiple prop allowed" true
    (property_supported FilePicker PickerMultiple);
  Alcotest.(check bool) "source prop allowed" true
    (property_supported FilePicker PickerSource);
  Alcotest.(check bool) "completion prop allowed" true
    (property_supported FilePicker PickerCompletion);
  Alcotest.(check bool) "text prop rejected" false
    (property_supported FilePicker TextValue);
  Alcotest.(check bool) "request accepts a string" true
    (property_value_supported PickerRequest (StringValue "op-1"));
  Alcotest.(check bool) "request accepts an int" true
    (property_value_supported PickerRequest (IntValue 7));
  Alcotest.(check bool) "multiple accepts bool" true
    (property_value_supported PickerMultiple (BoolValue true));
  Alcotest.(check bool) "source accepts camera" true
    (property_value_supported PickerSource (StringValue "camera"));
  Alcotest.(check bool) "source rejects junk" false
    (property_value_supported PickerSource (StringValue "screen"));
  let picked_payloads = ref [] in
  let dismissed = ref 0 in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_elements.file_picker ~source:`photos
               ~request:(`String "op-1") ~types:"public.image" ~multiple:true
               ~completion:(`String "")
               ~on_picked:(fun payload ->
                 picked_payloads := payload :: !picked_payloads)
               ~on_dismiss:(fun _ -> incr dismissed)
               [];
             Lui_elements.file_picker ~request:(`Int 7) [] ])
      ()
  in
  let picker =
    drive_node s
      (Drive.Model.All
         [ Drive.Model.Kind "file-picker";
           Drive.Model.Prop ("request", StringValue "op-1") ])
  in
  Alcotest.(check bool) "int request wired" true
    (Drive.Model.exists (drive_tree s)
       (Drive.Model.All
          [ Drive.Model.Kind "file-picker";
            Drive.Model.Prop ("request", IntValue 7) ]));
  Alcotest.(check bool) "types wired" true
    (drive_prop s picker "types" = Some (StringValue "public.image"));
  Alcotest.(check bool) "multiple wired" true
    (drive_prop s picker "multiple" = Some (BoolValue true));
  Alcotest.(check bool) "source wired" true
    (drive_prop s picker "source" = Some (StringValue "photos"));
  Alcotest.(check bool) "completion wired" true
    (drive_prop s picker "completion" = Some (StringValue ""));
  drive_send s (Picked (picker.Drive.Model.id, {|{"request":"op-1","files":[]}|}));
  Drive.Session.dismiss s picker.Drive.Model.id;
  Alcotest.(check (list string)) "picked delivered"
    [ {|{"request":"op-1","files":[]}|} ] !picked_payloads;
  Alcotest.(check int) "dismiss delivered" 1 !dismissed;
  drive_dispose s

let test_media_file_rules () =
  let open Lui_protocol in
  Alcotest.(check bool) "link is container" true
    (can_contain_children Link);
  Alcotest.(check bool) "file-image is leaf" false
    (can_contain_children FileImage);
  Alcotest.(check bool) "file-preview is leaf" false
    (can_contain_children FilePreview);
  Alcotest.(check bool) "link allows url" true
    (property_supported Link UrlValue);
  Alcotest.(check bool) "link allows text" true
    (property_supported Link TextValue);
  Alcotest.(check bool) "link allows icon" true
    (property_supported Link InlineIconName);
  Alcotest.(check bool) "link drops path" false
    (property_supported Link PathValue);
  Alcotest.(check bool) "file-image allows path" true
    (property_supported FileImage PathValue);
  Alcotest.(check bool) "file-image allows image-fit" true
    (property_supported FileImage ImageFitValue);
  Alcotest.(check bool) "image-fit rejects stretching" false
    (property_value_supported ImageFitValue (StringValue "stretch"));
  Alcotest.(check bool) "file-image allows max-pixel-size" true
    (property_supported FileImage MaxPixelSize);
  Alcotest.(check bool) "file-image allows press" true
    (property_supported FileImage PressEnabled);
  Alcotest.(check bool) "file-image drops url" false
    (property_supported FileImage UrlValue);
  Alcotest.(check bool) "file-preview allows path" true
    (property_supported FilePreview PathValue);
  Alcotest.(check bool) "file-preview drops width" false
    (property_supported FilePreview WidthValue);
  Alcotest.(check bool) "file-preview keeps accessibility-identifier" true
    (property_supported FilePreview AccessibilityIdentifier);
  Alcotest.(check bool) "max-pixel-size positive" true
    (property_value_supported MaxPixelSize (IntValue 1024));
  Alcotest.(check bool) "max-pixel-size rejects zero" false
    (property_value_supported MaxPixelSize (IntValue 0));
  Alcotest.(check bool) "path accepts string" true
    (property_value_supported PathValue (StringValue "/x.png"));
  Alcotest.(check bool) "url accepts string" true
    (property_value_supported UrlValue (StringValue "https://e.com"));
  Alcotest.(check bool) "file-image press event" true
    (event_supported FileImage (Press 0));
  Alcotest.(check bool) "file-preview dismiss event" true
    (event_supported FilePreview (Dismiss 0));
  Alcotest.(check bool) "link drops dismiss" false
    (event_supported Link (Dismiss 0));
  let props entries = List.to_seq entries |> Property_map.of_seq in
  Alcotest.(check bool) "file-image needs path" false
    (node_properties_supported FileImage (props []));
  Alcotest.(check bool) "file-image ok" true
    (node_properties_supported FileImage
       (props [ (PathValue, StringValue "/x.png") ]));
  Alcotest.(check bool) "file-preview needs path" false
    (node_properties_supported FilePreview (props []));
  (* no url requirement on Link: in-app navigation anchors carry no href *)
  Alcotest.(check bool) "link ok without url" true
    (node_properties_supported Link (props []));
  Alcotest.(check bool) "link ok" true
    (node_properties_supported Link
       (props [ (UrlValue, StringValue "https://e.com") ]))

let media_view _context _model _send =
  Lui_elements.column
    [
      Lui_elements.link ~url:"https://example.com" ~text:"Example" [];
      Lui_elements.file_image ~path:"/tmp/pic.png" ~max_pixel_size:512 ~fit:`fill [];
      Lui_elements.file_preview ~path:"/tmp/doc.pdf" [];
    ]

let test_media_file_mount () =
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:media_view ()
  in
  let tree = drive_tree s in
  let has sel = Drive.Model.exists tree sel in
  let open Drive.Model in
  Alcotest.(check bool) "link mounted" true (has (Kind "link"));
  Alcotest.(check bool) "file-image mounted" true (has (Kind "file-image"));
  Alcotest.(check bool) "file-preview mounted" true (has (Kind "file-preview"));
  Alcotest.(check bool) "url prop set" true
    (has (All [ Kind "link";
                Prop ("url", Lui_protocol.StringValue "https://example.com") ]));
  Alcotest.(check bool) "path prop set" true
    (has (All [ Kind "file-image";
                Prop ("path", Lui_protocol.StringValue "/tmp/pic.png") ]));
  Alcotest.(check bool) "proportional fill prop set" true
    (has (All [ Kind "file-image";
                Prop ("image-fit", Lui_protocol.StringValue "fill") ]));
  Alcotest.(check bool) "max-pixel-size prop set" true
    (has (All [ Kind "file-image";
                Prop ("max-pixel-size", Lui_protocol.IntValue 512) ]));
  drive_dispose s

let test_edge_overlay_fit_rules () =
  let open Lui_protocol in
  Alcotest.(check bool) "edge-inset contains children" true
    (can_contain_children EdgeInset);
  Alcotest.(check bool) "overlay contains children" true
    (can_contain_children Overlay);
  Alcotest.(check bool) "view-that-fits contains children" true
    (can_contain_children ViewThatFits);
  Alcotest.(check bool) "overlay accepts a list child" true
    (child_kind_supported Overlay ListContainer);
  Alcotest.(check bool) "overlay accepts a row child" true
    (child_kind_supported Overlay Row);
  Alcotest.(check bool) "overlay rejects root child" false
    (child_kind_supported Overlay Root);
  Alcotest.(check bool) "edge-inset holds edge" true
    (property_supported EdgeInset EdgeValue);
  Alcotest.(check bool) "edge-inset holds visible" true
    (property_supported EdgeInset Visible);
  Alcotest.(check bool) "edge-inset holds gap" true
    (property_supported EdgeInset Gap);
  Alcotest.(check bool) "edge-inset styles background" true
    (property_supported EdgeInset BackgroundValue);
  Alcotest.(check bool) "row drops edge" false
    (property_supported Row EdgeValue);
  Alcotest.(check bool) "row drops visible" false
    (property_supported Row Visible);
  Alcotest.(check bool) "view-that-fits holds orientation" true
    (property_supported ViewThatFits OrientationValue);
  Alcotest.(check bool) "view-that-fits drops edge" false
    (property_supported ViewThatFits EdgeValue);
  Alcotest.(check bool) "alignment lands on overlay" true
    (property_supported Overlay AlignmentValue);
  Alcotest.(check bool) "alignment lands on overlay children" true
    (property_supported Text AlignmentValue);
  (* Restrictive kinds still carry the hint so e.g. an aligned
     menu-trigger overlay child validates. *)
  Alcotest.(check bool) "alignment lands on restrictive kinds" true
    (property_supported MenuTrigger AlignmentValue);
  Alcotest.(check bool) "root drops alignment" false
    (property_supported Root AlignmentValue);
  Alcotest.(check bool) "edge-inset takes foreground" true
    (property_supported EdgeInset ForegroundValue);
  Alcotest.(check bool) "overlay takes foreground" true
    (property_supported Overlay ForegroundValue);
  Alcotest.(check bool) "view-that-fits takes foreground" true
    (property_supported ViewThatFits ForegroundValue);
  Alcotest.(check bool) "edge accepts top" true
    (property_value_supported EdgeValue (StringValue "top"));
  Alcotest.(check bool) "edge accepts leading" true
    (property_value_supported EdgeValue (StringValue "leading"));
  Alcotest.(check bool) "edge rejects side anchors" false
    (property_value_supported EdgeValue (StringValue "left"));
  Alcotest.(check bool) "visible takes a bool" true
    (property_value_supported Visible (BoolValue false));
  Alcotest.(check bool) "alignment accepts corner" true
    (property_value_supported AlignmentValue
       (StringValue "bottom-trailing"));
  Alcotest.(check bool) "alignment rejects anchor vocab" false
    (property_value_supported AlignmentValue (StringValue "above"));
  let props entries = List.to_seq entries |> Property_map.of_seq in
  Alcotest.(check bool) "edge-inset needs edge" false
    (node_properties_supported EdgeInset (props []));
  Alcotest.(check bool) "edge-inset with edge ok" true
    (node_properties_supported EdgeInset
       (props [ (EdgeValue, StringValue "bottom") ]))

let test_data_attrs_protocol () =
  let open Lui_protocol in
  (* Name policy includes documented DOM attributes and inline style. *)
  List.iter
    (fun name ->
       Alcotest.(check bool) name true (data_attr_name_ok name))
    [ "data-x"; "data-testid"; "aria-label"; "aria-hidden"; "role"
    ; "tabindex"; "draggable"; "style" ];
  List.iter
    (fun name ->
       Alcotest.(check bool) name false (data_attr_name_ok name))
    [ "id"; "class"; "onclick"; "data-"; "aria-"; "role-"
    ; "Data-x"; "data"; "aria" ];
  (* serialization round-trip *)
  let pairs =
    [ ("data-testid", "greeting"); ("role", "note")
    ; ("aria-label", "a b c"); ("tabindex", "-1")
    ; ("style", "--accent: teal; overflow-anchor: none") ]
  in
  Alcotest.(check (list (pair string string))) "round-trip" pairs
    (data_attrs_decode (data_attrs_encode pairs));
  Alcotest.(check (list (pair string string))) "empty decodes" []
    (data_attrs_decode (data_attrs_encode []));
  Alcotest.(check (list (pair string string))) "bare payload" []
    (data_attrs_decode "");
  (* call-time validation raises *)
  Alcotest.check_raises "encode rejects id"
    (Invalid_argument "data-attrs: unsupported attribute name: id")
    (fun () -> ignore (data_attrs_encode [ ("id", "x") ]));
  Alcotest.check_raises "encode rejects separator in value"
    (Invalid_argument "data-attrs: control character in name or value")
    (fun () -> ignore (data_attrs_encode [ ("data-x", "a\x1fb") ]));
  Alcotest.check_raises "decode rejects malformed"
    (Invalid_argument "data-attrs: malformed payload")
    (fun () -> ignore (data_attrs_decode "no-separator-here"));
  (* wire-value validation *)
  Alcotest.(check bool) "valid payload" true
    (data_attrs_value_ok
       (data_attrs_encode [ ("data-x", "1"); ("role", "note") ]));
  Alcotest.(check bool) "inline style payload" true
    (data_attrs_value_ok "style\x1f--accent: teal; overflow-anchor: none");
  Alcotest.(check bool) "id payload rejected" false
    (data_attrs_value_ok "id\x1fx");
  Alcotest.(check bool) "mixed payload rejected" false
    (data_attrs_value_ok "data-x\x1f1\x1eonclick\x1fy");
  Alcotest.(check bool) "malformed payload rejected" false
    (data_attrs_value_ok "data-x");
  List.iter (fun payload ->
      let expected =
        try List.for_all (fun (key, _) -> data_attr_name_ok key)
              (data_attrs_decode payload)
        with Invalid_argument _ -> false
      in
      Alcotest.(check bool) "validation agrees with decoding" expected
        (data_attrs_value_ok payload))
    [ ""; "data-\x1fvalue"; "aria-\x1f"; "data-x\x1f\x1earia-label\x1f你好";
      "data-x\x1fa\x1fb"; "style\x1f\x1e"; "\x1erole\x1fx"; "role\x1f\x1etabindex" ];
  (* prop admit/deny per kind *)
  Alcotest.(check bool) "data-attrs on text" true
    (property_supported Text DataAttrs);
  Alcotest.(check bool) "data-attrs on toast" true
    (property_supported Toast DataAttrs);
  Alcotest.(check bool) "data-attrs on kbd" true
    (property_supported Kbd DataAttrs);
  Alcotest.(check bool) "data-attrs off tooltip" false
    (property_supported Tooltip DataAttrs);
  Alcotest.(check bool) "data-attrs off context-menu" false
    (property_supported ContextMenu DataAttrs);
  Alcotest.(check bool) "data-attrs string value" true
    (property_value_supported DataAttrs (StringValue "data-x\x1f1"));
  Alcotest.(check bool) "data-attrs rejects int" false
    (property_value_supported DataAttrs (IntValue 1))

let test_as_protocol () =
  let open Lui_protocol in
  (* Semantic tags retain the layout kind and its child contract. *)
  List.iter (fun tag ->
    Alcotest.(check bool) ("column " ^ tag) true
      (property_value_supported_for_kind Column As (StringValue tag))) ["div";"ul";"ol"];
  Alcotest.(check bool) "row li" true
    (property_value_supported_for_kind Row As (StringValue "li"));
  Alcotest.(check bool) "row ul refused" false
    (property_value_supported_for_kind Row As (StringValue "ul"));
  Alcotest.(check bool) "column li refused" false
    (property_value_supported_for_kind Column As (StringValue "li"));
  Alcotest.(check bool) "as on text" true (property_supported Text As);
  Alcotest.(check bool) "as on heading" true (property_supported Heading As);
  Alcotest.(check bool) "as on paragraph" true
    (property_supported Paragraph As);
  Alcotest.(check bool) "as on label" true (property_supported Label As);
  Alcotest.(check bool) "as off button" false (property_supported Button As);
  Alcotest.(check bool) "as off box" false (property_supported Box As);
  Alcotest.(check bool) "as off tooltip" false (property_supported Tooltip As);
  (* vocabulary admits every supported kind tag, rejects unknown *)
  List.iter
    (fun tag ->
       Alcotest.(check bool) tag true (element_tag_known tag))
    [ "span"; "em"; "strong"; "b"; "i"; "u"; "s"; "del"; "mark"; "small"
    ; "code"; "kbd"; "sub"; "sup"; "pre"; "h1"; "h2"; "h3"; "h4"; "h5"
    ; "h6"; "p"; "div"; "label" ];
  Alcotest.(check bool) "marquee unknown" false
    (element_tag_known "marquee");
  Alcotest.(check bool) "a unknown" false (element_tag_known "a");
  (* per-kind gating: block tags on phrasing kinds are refused *)
  Alcotest.(check bool) "text em ok" true
    (property_value_supported_for_kind Text As (StringValue "em"));
  Alcotest.(check bool) "text div refused" false
    (property_value_supported_for_kind Text As (StringValue "div"));
  Alcotest.(check bool) "text h1 refused" false
    (property_value_supported_for_kind Text As (StringValue "h1"));
  Alcotest.(check bool) "heading h3 ok" true
    (property_value_supported_for_kind Heading As (StringValue "h3"));
  Alcotest.(check bool) "heading em refused" false
    (property_value_supported_for_kind Heading As (StringValue "em"));
  Alcotest.(check bool) "paragraph pre ok" true
    (property_value_supported_for_kind Paragraph As (StringValue "pre"));
  Alcotest.(check bool) "label label ok" true
    (property_value_supported_for_kind Label As (StringValue "label"));
  Alcotest.(check bool) "kind-less value check" true
    (property_value_supported As (StringValue "kbd"));
  Alcotest.(check bool) "non-string refused" false
    (property_value_supported_for_kind Text As (IntValue 1))

let data_attrs_view context _model _send =
  Lui_elements.column
    [
      Lui_elements.text ~as_:`Em ~value:"hello"
        ~data_attrs:[ ("data-testid", "greeting"); ("role", "note") ] [];
      Lui_elements.text ~value:"reactive"
        ~data_attrs_signal:
          (Signal.constant context.Lui_ui.ui_scheduler
             [ ("data-mood", "ok") ])
        [];
      Lui_elements.heading ~level:`h2 ~as_:`H2 ~text_alignment:`center ~value:"Title" [];
      Lui_elements.paragraph ~as_:`P ~text_alignment:`end_ ~value:"para" [];
      Lui_elements.label ~as_:`Span ~value:"lbl" [];
      Lui_elements.kbd ~data_attrs:[ ("aria-label", "key") ] ~value:"esc" [];
      Lui_elements.column ~as_:`Ul [Lui_elements.row ~as_:`Li [Lui_elements.text ~value:"item" []]];
      Lui_elements.column ~as_:`Ol [];
    ]

let test_data_attrs_and_as_emit () =
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model)
      data_attrs_view
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let open Lui_protocol in
  let emitted property value =
    List.exists
      (function
        | SetProp (_, property', value') ->
            property' = property && value' = value
        | _ -> false)
      ops
  in
  Alcotest.(check bool) "data-attrs payload emitted" true
    (emitted DataAttrs
       (StringValue "data-testid\x1fgreeting\x1erole\x1fnote"));
  Alcotest.(check bool) "signal payload encoded" true
    (emitted DataAttrs (StringValue "data-mood\x1fok"));
  Alcotest.(check bool) "aria on kbd" true
    (emitted DataAttrs (StringValue "aria-label\x1fkey"));
  Alcotest.(check bool) "text as em" true
    (emitted As (StringValue "em"));
  Alcotest.(check bool) "heading as h2" true
    (emitted As (StringValue "h2"));
  Alcotest.(check bool) "paragraph as p" true
    (emitted As (StringValue "p"));
  Alcotest.(check bool) "heading center alignment" true
    (emitted TextAlignment (StringValue "center"));
  Alcotest.(check bool) "paragraph end alignment" true
    (emitted TextAlignment (StringValue "end"));
  Alcotest.(check bool) "label as span" true
    (emitted As (StringValue "span"));
  List.iter (fun tag -> Alcotest.(check bool) ("document list as " ^ tag) true
    (emitted As (StringValue tag))) ["ul";"ol";"li"]

let test_vocab_batch2 () =
  let open Lui_protocol in
  (* image url source + alt/loading/referrer-policy/on_load *)
  Alcotest.(check bool) "url allowed on image" true
    (property_supported Image UrlValue);
  Alcotest.(check bool) "alt allowed on image" true
    (property_supported Image AltValue);
  Alcotest.(check bool) "loading eager accepted" true
    (property_value_supported LoadingValue (StringValue "eager"));
  Alcotest.(check bool) "loading junk rejected" false
    (property_value_supported LoadingValue (StringValue "defer"));
  Alcotest.(check bool) "referrer-policy accepted" true
    (property_value_supported ReferrerPolicy
       (StringValue "strict-origin-when-cross-origin"));
  Alcotest.(check bool) "referrer-policy junk rejected" false
    (property_value_supported ReferrerPolicy (StringValue "always"));
  Alcotest.(check bool) "load is an image event" true
    (event_supported_for_properties Image Property_map.empty (Load 0));
  (* link ~target *)
  Alcotest.(check bool) "target allowed on link" true
    (property_supported Link TargetValue);
  Alcotest.(check bool) "blank accepted" true
    (property_value_supported TargetValue (StringValue "_blank"));
  Alcotest.(check bool) "junk target rejected" false
    (property_value_supported TargetValue (StringValue "popup"));
  (* ~opacity *)
  Alcotest.(check bool) "opacity allowed on column" true
    (property_supported Column Opacity);
  Alcotest.(check bool) "opacity allowed on icon" true
    (property_supported Icon Opacity);
  Alcotest.(check bool) "opacity range check" false
    (property_value_supported Opacity (FloatValue 1.5));
  (* ~display:`contents *)
  Alcotest.(check bool) "display allowed on row" true
    (property_supported Row DisplayValue);
  Alcotest.(check bool) "contents accepted" true
    (property_value_supported DisplayValue (StringValue "contents"));
  Alcotest.(check bool) "grid rejected" false
    (property_value_supported DisplayValue (StringValue "grid"));
  List.iter
    (fun value ->
       Alcotest.(check bool)
         (Printf.sprintf "display %s accepted" value)
         true
         (property_value_supported DisplayValue (StringValue value)))
    [ "none"; "inline-flex"; "block"; "inline"; "inline-block" ];
  Alcotest.(check bool) "display allowed on text" true
    (property_supported Text DisplayValue);
  Alcotest.(check bool) "display allowed on paragraph" true
    (property_supported Paragraph DisplayValue);
  Alcotest.(check bool) "flex-wrap on row" true
    (property_supported Row FlexWrap);
  Alcotest.(check bool) "flex-wrap on column" true
    (property_supported Column FlexWrap);
  Alcotest.(check bool) "flex-wrap on box" true
    (property_supported Box FlexWrap);
  Alcotest.(check bool) "flex-wrap rejected on list" false
    (property_supported ListContainer FlexWrap);
  Alcotest.(check bool) "flex-wrap wrap" true
    (property_value_supported FlexWrap (StringValue "wrap"));
  Alcotest.(check bool) "flex-wrap nowrap" true
    (property_value_supported FlexWrap (StringValue "nowrap"));
  Alcotest.(check bool) "flex-wrap rejects wrap-reverse" false
    (property_value_supported FlexWrap (StringValue "wrap-reverse"));
  Alcotest.(check bool) "menu rows accept typed slot spacing" true
    (property_supported MenuItem Gap);
  Alcotest.(check bool) "custom menu rows accept an accessible label" true
    (property_supported MenuItem AccessibilityLabel);
  let menu_properties entries =
    List.fold_left (fun properties (key,value) -> Property_map.add key value properties)
      Property_map.empty entries
  in
  Alcotest.(check bool) "custom menu labels satisfy the naming contract" true
    (node_properties_supported MenuItem
      (menu_properties [AccessibilityLabel,StringValue "Columns visibility"]));
  Alcotest.(check bool) "ordinary menu text still satisfies the naming contract" true
    (node_properties_supported MenuItem
      (menu_properties [TextValue,StringValue "Action"]));
  Alcotest.(check bool) "empty custom menu labels remain invalid" false
    (node_properties_supported MenuItem
      (menu_properties [AccessibilityLabel,StringValue ""]));
  Alcotest.(check bool) "unnamed menu rows remain invalid" false
    (node_properties_supported MenuItem Property_map.empty);
  Alcotest.(check bool) "menu rows accept leading selection placement" true
    (property_supported MenuItem SelectionPlacementValue
     && property_value_supported SelectionPlacementValue (StringValue "leading"));
  Alcotest.(check bool) "selection placement rejects invalid values" false
    (property_value_supported SelectionPlacementValue (StringValue "center"));
  (* ~tooltip/~shortcut_hint *)
  Alcotest.(check bool) "tooltip on button" true
    (property_supported Button TooltipText);
  Alcotest.(check bool) "tooltip-keys on menu-item" true
    (property_supported MenuItem TooltipKeys);
  Alcotest.(check bool) "tooltip rejected on column" false
    (property_supported Column TooltipText);
  (* input ~kind:`color (range stays mapped to `slider`) *)
  Alcotest.(check bool) "input-type on input" true
    (property_supported Input InputType);
  Alcotest.(check bool) "color accepted" true
    (property_value_supported InputType (StringValue "color"));
  Alcotest.(check bool) "range rejected" false
    (property_value_supported InputType (StringValue "range"));
  (* file_picker ~accept/~directory *)
  Alcotest.(check bool) "accept admitted" true
    (property_supported FilePicker PickerAccept);
  Alcotest.(check bool) "directory admitted" true
    (property_supported FilePicker PickerDirectory);
  Alcotest.(check bool) "accept rejected elsewhere" false
    (property_supported Button PickerAccept);
  (* popover *)
  Alcotest.(check bool) "popover hosts children" true
    (can_contain_children Popover);
  Alcotest.(check bool) "dismiss is a popover event" true
    (event_supported_for_properties Popover Property_map.empty (Dismiss 0));
  Alcotest.(check bool) "anchor props on popover" true
    (property_supported Popover AnchorValue);
  Alcotest.(check bool) "x on popover" true
    (property_supported Popover PopupX);
  Alcotest.(check bool) "x admitted for overlay placement" true
    (property_supported Column PopupX);
  Alcotest.(check bool) "available-height on popover" true
    (property_supported Popover AvailableHeight);
  Alcotest.(check bool) "role on popover" true
    (property_supported Popover RoleValue);
  Alcotest.(check bool) "menu role accepted on popover" true
    (property_value_supported_for_kind Popover RoleValue
       (StringValue "menu"));
  Alcotest.(check bool) "dialog role accepted on popover" true
    (property_value_supported_for_kind Popover RoleValue
       (StringValue "dialog"));
  Alcotest.(check bool) "dialog role rejected on ordinary rows" false
    (property_value_supported_for_kind Row RoleValue
       (StringValue "dialog"));
  Alcotest.(check bool) "treeitem role rejected on popover" false
    (property_value_supported_for_kind Popover RoleValue
       (StringValue "treeitem"));
  Alcotest.(check bool) "gap on popover" true
    (property_supported Popover Gap);
  Alcotest.(check bool) "retained target on popover" true
    (property_supported Popover AnchorTarget);
  Alcotest.(check bool) "retained target rejects empty identifiers" false
    (property_value_supported_for_kind Popover AnchorTarget (StringValue ""));
  let target_only = Property_map.add AnchorTarget (StringValue "filter-trigger") Property_map.empty in
  Alcotest.(check bool) "retained target requires an anchor side" false
    (node_properties_supported Popover target_only);
  let target = Property_map.add AnchorValue (StringValue "below") target_only in
  Alcotest.(check bool) "retained target and side accepted" true
    (node_properties_supported Popover target);
  let target_point =
    target_only |> Property_map.add PopupX (FloatValue 10.)
    |> Property_map.add PopupY (FloatValue 20.)
  in
  Alcotest.(check bool) "retained target may own a point popover" true
    (node_properties_supported Popover target_point);
  Alcotest.(check bool) "nullable point bindings may own a target popover" true
    (node_property_presence_supported Popover
       ~definite:(function AnchorTarget -> true | _ -> false)
       ~possible:(function AnchorTarget | PopupX | PopupY -> true | _ -> false));
  Alcotest.(check bool) "retained target and point are distinct modes" false
    (node_properties_supported Popover
       (target |> Property_map.add PopupX (FloatValue 10.)
               |> Property_map.add PopupY (FloatValue 20.)));
  let with_x =
    Property_map.add PopupX (FloatValue 10.0) Property_map.empty
  in
  Alcotest.(check bool) "x without y rejected" false
    (node_properties_supported Popover with_x);
  let with_xy = Property_map.add PopupY (FloatValue 20.0) with_x in
  Alcotest.(check bool) "x and y accepted" true
    (node_properties_supported Popover with_xy);
  let with_xy_anchor =
    Property_map.add AnchorValue (StringValue "below") with_xy
  in
  Alcotest.(check bool) "point + anchor rejected" false
    (node_properties_supported Popover with_xy_anchor);
  let popover_node = ref 0 and target_node = ref 0 in
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model)
      (fun _context _model_source _send ->
         Lui_elements.column
           [ capture_node popover_node
               (Lui_elements.popover ~target:(Lui_elements.At (10.0, 20.0))
                  ~available_height:200.0 ~role:`menu ~gap:8 [])
           ; Lui_elements.button ~accessibility_identifier:"filter-trigger" ~text:"Filter" []
           ; capture_node target_node
               (Lui_elements.popover ~target:(Lui_elements.Anchor {side = `below; source = Target "filter-trigger"; align = `start; offset = 0.; align_offset = 0.}) []) ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let emitted property value =
    List.exists
      (function
         | Lui_protocol.SetProp (id, property', value') ->
           id = !popover_node && property' = property && value' = value
         | _ -> false)
      ops
  in
  Alcotest.(check bool) "popover node created" true
    (List.exists
       (function
          | Lui_protocol.CreateNode (id, Lui_protocol.Popover) ->
            id = !popover_node
          | _ -> false)
       ops);
  Alcotest.(check bool) "retained target emitted" true
    (List.exists (function
      | SetProp (id, AnchorTarget, StringValue "filter-trigger") -> id = !target_node
      | _ -> false) ops);
  Alcotest.(check bool) "x emitted" true
    (emitted PopupX (FloatValue 10.0));
  Alcotest.(check bool) "y emitted" true
    (emitted PopupY (FloatValue 20.0));
  Alcotest.(check bool) "available-height emitted" true
    (emitted AvailableHeight (FloatValue 200.0));
  Alcotest.(check bool) "role emitted" true
    (emitted RoleValue (StringValue "menu"));
  Alcotest.(check bool) "gap emitted" true
    (emitted Gap (IntValue 8));
  (* dropdown_menu ~at — programmatic point anchor *)
  Alcotest.(check bool) "x on dropdown-menu" true
    (property_supported DropdownMenu PopupX);
  Alcotest.(check bool) "y on dropdown-menu" true
    (property_supported DropdownMenu PopupY);
  Alcotest.(check bool) "available-height stays popover-only" false
    (property_supported DropdownMenu AvailableHeight);
  Alcotest.(check bool) "x without y rejected on dropdown-menu" false
    (node_properties_supported DropdownMenu with_x);
  Alcotest.(check bool) "x and y accepted on dropdown-menu" true
    (node_properties_supported DropdownMenu with_xy);
  Alcotest.(check bool) "point + anchor rejected on dropdown-menu" false
    (node_properties_supported DropdownMenu with_xy_anchor);
  let menu_node = ref 0 in
  let menu_app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model)
      (fun _context _model_source _send ->
         Lui_elements.column
           [ capture_node menu_node
               (Lui_elements.dropdown_menu_view
                  (Lui_elements.dropdown_menu ~target:(Lui_elements.Menu_at (48.0, 96.0))
                     ~on_dismiss:(fun _event -> ())
                     [ Lui_elements.dropdown_menu_item ~text:"Item" [] ])) ])
  in
  ignore (Lui_app.start menu_app);
  flush_app menu_app;
  let menu_ops = all_ops () in
  let menu_emitted property value =
    List.exists
      (function
         | Lui_protocol.SetProp (id, property', value') ->
           id = !menu_node && property' = property && value' = value
         | _ -> false)
      menu_ops
  in
  Alcotest.(check bool) "dropdown-menu node created" true
    (List.exists
       (function
          | Lui_protocol.CreateNode (id, Lui_protocol.DropdownMenu) ->
            id = !menu_node
          | _ -> false)
       menu_ops);
  Alcotest.(check bool) "dropdown-menu x emitted" true
    (menu_emitted PopupX (FloatValue 48.0));
  Alcotest.(check bool) "dropdown-menu y emitted" true
    (menu_emitted PopupY (FloatValue 96.0))

let test_visual_appearance_props () =
  let open Lui_protocol in
  (* Typed appearance props: typography, positioning, text overflow,
     user-select, shadows, state channels, viewport-relative sizes. *)
  Alcotest.(check bool) "font-size rem" true
    (property_value_supported FontSize (StringValue "0.75rem"));
  Alcotest.(check bool) "font-size px" true
    (property_value_supported FontSize (StringValue "12px"));
  Alcotest.(check bool) "font-weight range" true
    (property_value_supported FontWeight (IntValue 500));
  Alcotest.(check bool) "font-weight below range" false
    (property_value_supported FontWeight (IntValue 0));
  Alcotest.(check bool) "font-weight above range" false
    (property_value_supported FontWeight (IntValue 1001));
  Alcotest.(check bool) "line-height unitless" true
    (property_value_supported LineHeight (StringValue "1.5"));
  Alcotest.(check bool) "line-height px" true
    (property_value_supported LineHeight (StringValue "18px"));
  Alcotest.(check bool) "letter-spacing negative ok" true
    (property_value_supported LetterSpacing (FloatValue (-0.5)));
  Alcotest.(check bool) "letter-spacing non-finite rejected" false
    (property_value_supported LetterSpacing (FloatValue nan));
  Alcotest.(check bool) "position enum" true
    (property_value_supported Position (StringValue "absolute"));
  Alcotest.(check bool) "position accepts sticky" true
    (property_value_supported Position (StringValue "sticky"));
  Alcotest.(check bool) "position rejects junk" false
    (property_value_supported Position (StringValue "float"));
  (* ~font_family / ~text_decoration: typography props, same kind set as
     font-size (incl. the restrictive kbd kind via its matrix entry). *)
  Alcotest.(check bool) "font-family on text" true
    (property_supported Text FontFamily);
  Alcotest.(check bool) "font-family on row" true
    (property_supported Row FontFamily);
  Alcotest.(check bool) "font-family on kbd" true
    (property_supported Kbd FontFamily);
  Alcotest.(check bool) "font-family rejected on icon" false
    (property_supported Icon FontFamily);
  Alcotest.(check bool) "font-family non-blank" true
    (property_value_supported FontFamily (StringValue "IBM Plex Mono"));
  Alcotest.(check bool) "font-family rejects blank" false
    (property_value_supported FontFamily (StringValue "  "));
  Alcotest.(check bool) "text-decoration on text" true
    (property_supported Text TextDecoration);
  Alcotest.(check bool) "text-decoration on kbd" true
    (property_supported Kbd TextDecoration);
  Alcotest.(check bool) "text-decoration underline" true
    (property_value_supported TextDecoration (StringValue "underline"));
  Alcotest.(check bool) "text-decoration none" true
    (property_value_supported TextDecoration (StringValue "none"));
  Alcotest.(check bool) "text-decoration combination" true
    (property_value_supported TextDecoration
       (StringValue "underline line-through"));
  Alcotest.(check bool) "text-decoration none+underline rejected" false
    (property_value_supported TextDecoration
       (StringValue "none underline"));
  Alcotest.(check bool) "text-decoration junk rejected" false
    (property_value_supported TextDecoration (StringValue "wavy"));
  (* ~list_marker on list-ish kinds *)
  Alcotest.(check bool) "list-style on list" true
    (property_supported ListContainer ListStyle);
  Alcotest.(check bool) "list-style on virtual-list" true
    (property_supported VirtualList ListStyle);
  Alcotest.(check bool) "list-style on list-item" true
    (property_supported ListItem ListStyle);
  Alcotest.(check bool) "list-style rejected on row" false
    (property_supported Row ListStyle);
  Alcotest.(check bool) "list-style disc" true
    (property_value_supported ListStyle (StringValue "disc"));
  Alcotest.(check bool) "list-style rejects circle" false
    (property_value_supported ListStyle (StringValue "circle"));
  (* hover foreground/border state channels ride the hover-* admission *)
  Alcotest.(check bool) "hover-foreground on text" true
    (property_supported Text HoverForeground);
  Alcotest.(check bool) "hover-border on row" true
    (property_supported Row HoverBorder);
  Alcotest.(check bool) "hover-foreground rejected on root" false
    (property_supported Root HoverForeground);
  Alcotest.(check bool) "hover-border rejected on tooltip" false
    (property_supported Tooltip HoverBorder);
  Alcotest.(check bool) "hover-foreground non-blank" true
    (property_value_supported HoverForeground (StringValue "white"));
  Alcotest.(check bool) "hover-border non-blank" true
    (property_value_supported HoverBorder (StringValue "blue-500"));
  (* Transitions include host-owned modal surfaces; Root and Tooltip
     keep their existing exclusions. *)
  Alcotest.(check bool) "transition on text" true
    (property_supported Text Transition);
  Alcotest.(check bool) "transition on row" true
    (property_supported Row Transition);
  Alcotest.(check bool) "transition on kbd" true
    (property_supported Kbd Transition);
  Alcotest.(check bool) "transition rejected on root" false
    (property_supported Root Transition);
  Alcotest.(check bool) "transition rejected on tooltip" false
    (property_supported Tooltip Transition);
  List.iter
    (fun kind ->
      Alcotest.(check bool)
        ("transition on " ^ Lui_wire_schema.node_kind_name kind) true
        (property_supported kind Transition))
    [Dialog; Drawer; Sheet; Popover];
  Alcotest.(check bool) "transition simple" true
    (property_value_supported Transition (StringValue "opacity 0.15s ease"));
  Alcotest.(check bool) "transition with delay" true
    (property_value_supported Transition
       (StringValue "transform 0.2s ease-in-out 0.05s"));
  Alcotest.(check bool) "transition cubic-bezier commas" true
    (property_value_supported Transition
       (StringValue "opacity 0.15s cubic-bezier(0.4, 0, 0.2, 1)"));
  Alcotest.(check bool) "transition list" true
    (property_value_supported Transition
       (StringValue "background-color 0.15s ease, border-color 0.15s ease"));
  Alcotest.(check bool) "transition ms unit" true
    (property_value_supported Transition (StringValue "opacity 150ms ease"));
  Alcotest.(check bool) "transition empty rejected" false
    (property_value_supported Transition (StringValue ""));
  Alcotest.(check bool) "transition no duration rejected" false
    (property_value_supported Transition (StringValue "opacity ease"));
  Alcotest.(check bool) "transition junk property rejected" false
    (property_value_supported Transition (StringValue "0opacity 0.15s"));
  Alcotest.(check bool) "transition junk token rejected" false
    (property_value_supported Transition
       (StringValue "opacity 0.15s red()"));
  Alcotest.(check bool) "transition trailing comma rejected" false
    (property_value_supported Transition (StringValue "opacity 0.15s ease,"));
  Alcotest.(check bool) "inset finite" true
    (property_value_supported Inset (FloatValue 0.0));
  Alcotest.(check bool) "inset non-finite rejected" false
    (property_value_supported InsetTop (FloatValue infinity));
  Alcotest.(check bool) "z-index int" true
    (property_value_supported ZIndex (IntValue 40));
  Alcotest.(check bool) "white-space enum" true
    (property_value_supported WhiteSpace (StringValue "nowrap"));
  Alcotest.(check bool) "white-space preserves wrapping code text" true
    (property_value_supported WhiteSpace (StringValue "pre-wrap"));
  Alcotest.(check bool) "white-space rejects pre" false
    (property_value_supported WhiteSpace (StringValue "pre"));
  Alcotest.(check bool) "text-overflow enum" true
    (property_value_supported TextOverflow (StringValue "ellipsis"));
  Alcotest.(check bool) "overflow enum" true
    (property_value_supported Overflow (StringValue "hidden"));
  Alcotest.(check bool) "overflow rejects scroll" false
    (property_value_supported Overflow (StringValue "scroll"));
  Alcotest.(check bool) "user-select enum" true
    (property_value_supported UserSelect (StringValue "none"));
  Alcotest.(check bool) "cursor enum" true
    (property_value_supported Cursor (StringValue "pointer"));
  Alcotest.(check bool) "shadow inset ring" true
    (property_value_supported Shadow
       (StringValue "inset 0 0 0 1px var(--color-primary)"));
  Alcotest.(check bool) "shadow none" true
    (property_value_supported HoverShadow (StringValue "none"));
  Alcotest.(check bool) "state color props" true
    (property_value_supported HoverBackground (StringValue "accent")
     && property_value_supported PressedBackground (StringValue "accent")
     && property_value_supported SelectedBackground (StringValue "accent"));
  Alcotest.(check bool) "state opacity bounds" true
    (property_value_supported PressedOpacity (FloatValue 0.7)
     && property_value_supported DisabledOpacity (FloatValue 0.5));
  Alcotest.(check bool) "state opacity out of range" false
    (property_value_supported HoverOpacity (FloatValue 1.5));
  Alcotest.(check bool) "state shadow props" true
    (property_value_supported FocusShadow
       (StringValue "0 0 0 2px var(--color-ring)")
     && property_value_supported SelectedShadow
          (StringValue "inset 0 0 0 1px var(--color-primary)")
     && property_value_supported SelectedHoverShadow
          (StringValue "inset 0 0 0 1px var(--color-primary)"));
  Alcotest.(check bool) "viewport fraction" true
    (property_value_supported MaxHeightViewport (FloatValue 0.65));
  Alcotest.(check bool) "viewport out of range" false
    (property_value_supported WidthViewport (FloatValue 1.2));
  Alcotest.(check bool) "typography on text kinds" true
    (property_supported Text FontSize && property_supported Label LineHeight
     && property_supported Heading FontWeight
     && property_supported Paragraph LetterSpacing);
  Alcotest.(check bool) "typography not on icon" false
    (property_supported Icon FontSize);
  Alcotest.(check bool) "position on box" true
    (property_supported Box Position);
  Alcotest.(check bool) "position not on root" false
    (property_supported Root Position);
  Alcotest.(check bool) "position not on tooltip" false
    (property_supported Tooltip Position);
  Alcotest.(check bool) "position not on dialog" false
    (property_supported Dialog Inset);
  Alcotest.(check bool) "overflow on text" true
    (property_supported Text Overflow);
  Alcotest.(check bool) "overflow not on scroll" false
    (property_supported Scroll Overflow);
  Alcotest.(check bool) "state props on list-item" true
    (property_supported ListItem HoverBackground
     && property_supported ListItem SelectedShadow
     && property_supported ListItem DisabledOpacity
     && property_supported Button PressedOpacity
     && property_supported Button FocusShadow);
  Alcotest.(check bool) "state props not on tooltip/root" false
    (property_supported Tooltip HoverBackground
     || property_supported Root HoverBackground);
  Alcotest.(check bool) "viewport sizes on dialog" true
    (property_supported Dialog WidthViewport
     && property_supported Dialog MaxHeightViewport);
  Alcotest.(check bool) "dialog constructor supports typed spacing and inherited ink" true
    (property_supported Dialog Gap && property_supported Dialog ForegroundValue);
  Alcotest.(check bool) "dialog supports content clipping" true
    (property_supported Dialog Overflow);
  Alcotest.(check bool) "rows support responsive orientation" true
    (property_supported Row OrientationValue);
  Alcotest.(check bool) "list items support responsive visibility" true
    (property_supported ListItem DisplayValue);
  Alcotest.(check bool) "choice constructors support their typed label gap" true
    (property_supported Checkbox Gap && property_supported Radio Gap);
  Alcotest.(check bool) "grid constructor supports its alignment properties" true
    (property_supported Grid CrossAlignment && property_supported Grid MainAlignment);
  Alcotest.(check bool) "min-viewport <= max-viewport" true
    (node_properties_supported Row
       (Property_map.add MinHeightViewport (FloatValue 0.3)
          (Property_map.add MaxHeightViewport (FloatValue 0.65)
             Property_map.empty)));
  Alcotest.(check bool) "min-viewport > max-viewport rejected" false
    (node_properties_supported Row
       (Property_map.add MinHeightViewport (FloatValue 0.8)
          (Property_map.add MaxHeightViewport (FloatValue 0.65)
             Property_map.empty)));
  let text_node = ref 0 in
  let row_node = ref 0 in
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model)
      (fun _context _model_source _send ->
         Lui_elements.column
           [ capture_node text_node
               (Lui_elements.text ~font_size:"0.75rem" ~font_weight:500
                  ~line_height:"1.4" ~letter_spacing:(-0.5)
                  ~white_space:`nowrap ~text_overflow:`ellipsis
                  ~overflow:`hidden []);
             capture_node row_node (Lui_elements.custom (fun context parent ->
                let node = Lui_elements.mount context ?parent (Lui_elements.row ~grow:1.0 []) in
                Lui_ui.string_property context node Position "absolute";
                Lui_ui.float_property context node Inset 0.0;
                Lui_ui.int_property context node ZIndex 40;
                Lui_ui.string_property context node UserSelect "none";
                Lui_ui.string_property context node Cursor "pointer";
                Lui_ui.string_property context node Shadow
                  "inset 0 0 0 1px var(--color-primary)";
                Lui_ui.string_property context node HoverBackground "accent";
                Lui_ui.float_property context node PressedOpacity 0.7;
                Lui_ui.string_property context node FocusShadow
                  "0 0 0 2px var(--color-ring)";
                Lui_ui.string_property context node SelectedShadow
                  "inset 0 0 0 1px var(--color-primary)";
                Lui_ui.float_property context node DisabledOpacity 0.5;
                Lui_ui.float_property context node MaxHeightViewport 0.65;
                node)) ])
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let emitted property value =
    List.exists
      (function
         | Lui_protocol.SetProp (id, property', value') ->
           (id = !text_node || id = !row_node)
           && property' = property && value' = value
         | _ -> false)
      ops
  in
  List.iter
    (fun (property, value) ->
       Alcotest.(check bool)
         (Printf.sprintf "emitted %s"
            (Lui_wire_schema.property_name property))
         true (emitted property value))
    [ (FontSize, StringValue "0.75rem");
      (FontWeight, IntValue 500);
      (LineHeight, StringValue "1.4");
      (LetterSpacing, FloatValue (-0.5));
      (WhiteSpace, StringValue "nowrap");
      (TextOverflow, StringValue "ellipsis");
      (Overflow, StringValue "hidden");
      (Position, StringValue "absolute");
      (Inset, FloatValue 0.0);
      (ZIndex, IntValue 40);
      (UserSelect, StringValue "none");
      (Cursor, StringValue "pointer");
      (Shadow, StringValue "inset 0 0 0 1px var(--color-primary)");
      (HoverBackground, StringValue "accent");
      (PressedOpacity, FloatValue 0.7);
      (FocusShadow, StringValue "0 0 0 2px var(--color-ring)");
      (SelectedShadow, StringValue "inset 0 0 0 1px var(--color-primary)");
      (DisabledOpacity, FloatValue 0.5);
      (MaxHeightViewport, FloatValue 0.65) ]

let test_dialog_chrome_props () =
  let open Lui_protocol in
  let node = ref 0 in
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _ -> model)
      (fun _ _ _ ->
        capture_node node
          (Lui_elements.dialog ~background:"#ffffff" ~border_color:"#ebeaeb"
             ~border_width:1 ~corner_radius:8 []))
  in
  ignore (Lui_app.start app);
  flush_app app;
  List.iter
    (fun (property, value) ->
      Alcotest.(check bool)
        ("dialog emits " ^ Lui_wire_schema.property_name property)
        true
        (List.exists
           (function
             | SetProp (id, p, v) -> id = !node && p = property && v = value
             | _ -> false)
           (all_ops ())))
    [
      (BackgroundValue, StringValue "#ffffff");
      (BorderColorValue, StringValue "#ebeaeb");
      (BorderWidth, IntValue 1);
      (CornerRadius, IntValue 8);
    ];
  ignore (Lui_app.dispose app)

let test_property_matrix_sync () =
  (* property_supported's restrictive arms and additive extras must mirror
     schema/components.json (kindProperties / kindExtraProperties) as emitted
     into Lui_wire_schema — the shared single source for OCaml and Swift. *)
  List.iter
    (fun kind ->
       List.iter
         (fun property ->
            match Lui_wire_schema.kind_property_matrix kind with
            | Some allowed ->
              let expected =
                property = Lui_protocol.AccessibilityIdentifier || property = Lui_protocol.EnvironmentEnabled
                || (kind <> Lui_protocol.Root
                    && List.mem property Lui_protocol.[AlignmentValue; PopupX; PopupY; Layer; ClampToOverlay;
                        PositionEasing; PositionDuration; SpringResponse; SpringDamping; PointerDownEnabled;
                        FrameEnabled])
                || List.mem property allowed
              in
              Alcotest.(check bool)
                (Printf.sprintf "matrix %s x %s"
                   (Lui_wire_schema.node_kind_name kind)
                   (Lui_wire_schema.property_name property))
                expected (Lui_protocol.property_supported kind property)
            | None ->
              if List.mem property (Lui_wire_schema.kind_extra_properties kind)
              then
                Alcotest.(check bool)
                  (Printf.sprintf "extra %s x %s"
                     (Lui_wire_schema.node_kind_name kind)
                     (Lui_wire_schema.property_name property))
                  true (Lui_protocol.property_supported kind property))
         Lui_wire_schema.all_properties)
    Lui_wire_schema.all_node_kinds

let test_number_stepper_props () =
  let changes = ref [] in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_elements.number_stepper ~value:5.0 ~min:0.0 ~max:3660.0
               ~step:1.0 ~text:"Days"
               ~on_value_changed:(fun value ->
                 changes := value :: !changes)
               [] ])
      ()
  in
  let stepper = drive_node s (Drive.Model.Kind "number-stepper") in
  let check_prop name value =
    Alcotest.(check bool) name true (drive_prop s stepper name = Some value)
  in
  check_prop "value" (Lui_protocol.FloatValue 5.0);
  check_prop "min" (Lui_protocol.FloatValue 0.0);
  check_prop "max" (Lui_protocol.FloatValue 3660.0);
  check_prop "step" (Lui_protocol.FloatValue 1.0);
  check_prop "text" (Lui_protocol.StringValue "Days");
  Drive.Session.value_changed s stepper.Drive.Model.id 5.0;
  Drive.Session.value_changed s stepper.Drive.Model.id 6.0;
  Alcotest.(check (list (float 0.0))) "echo dropped, change delivered"
    [ 6.0 ] !changes;
  drive_dispose s

let test_number_stepper_schema () =
  let open Lui_protocol in
  List.iter
    (fun (property, kinds) ->
       List.iter
         (fun kind ->
            Alcotest.(check bool)
              (Printf.sprintf "%s x %s"
                 (Lui_wire_schema.property_name property)
                 (Lui_wire_schema.node_kind_name kind))
              true (property_supported kind property))
         kinds)
    [ (MinValue, [ NumberStepper; Slider ]);
      (MaxValue, [ NumberStepper; Slider ]);
      (StepValue, [ NumberStepper; Slider ]);
      (Detents, [ Sheet ]);
      (Sizing, [ Sheet ]) ];
  Alcotest.(check bool) "detents off stepper" false
    (property_supported NumberStepper Detents);
  Alcotest.(check bool) "value on stepper" true
    (property_supported NumberStepper ProgressValue);
  Alcotest.(check bool) "enabled on stepper" true
    (property_supported NumberStepper Enabled);
  Alcotest.(check bool) "value-changed on stepper" true
    (event_supported NumberStepper (ValueChanged (0, 1.0)));
  Alcotest.(check bool) "value-changed off button" false
    (event_supported Button (ValueChanged (0, 1.0)));
  Alcotest.(check bool) "positive step" true
    (property_value_supported StepValue (FloatValue 0.5));
  Alcotest.(check bool) "zero step rejected" false
    (property_value_supported StepValue (FloatValue 0.0));
  Alcotest.(check bool) "finite min" true
    (property_value_supported MinValue (FloatValue 1.0));
  Alcotest.(check bool) "sizing token" true
    (property_value_supported Sizing (StringValue "form"));
  Alcotest.(check bool) "unknown sizing rejected" false
    (property_value_supported Sizing (StringValue "huge"));
  Alcotest.(check bool) "detents is freeform" true
    (property_value_supported Detents (StringValue "medium,0.4,large"));
  let props entries = List.to_seq entries |> Property_map.of_seq in
  Alcotest.(check bool) "stepper node ok" true
    (node_properties_supported NumberStepper
       (props [ (TextValue, StringValue "Days");
                (ProgressValue, FloatValue 1.0);
                (MinValue, FloatValue 0.0);
                (MaxValue, FloatValue 10.0) ]));
  Alcotest.(check bool) "stepper needs value" false
    (node_properties_supported NumberStepper
       (props [ (TextValue, StringValue "Days") ]));
  Alcotest.(check bool) "stepper needs label or text" false
    (node_properties_supported NumberStepper
       (props [ (ProgressValue, FloatValue 1.0) ]));
  Alcotest.(check bool) "label suffices" true
    (node_properties_supported NumberStepper
       (props [ (AccessibilityLabel, StringValue "Days");
                (ProgressValue, FloatValue 1.0) ]));
  Alcotest.(check bool) "min over max rejected" false
    (node_properties_supported NumberStepper
       (props [ (TextValue, StringValue "Days");
                (ProgressValue, FloatValue 1.0);
                (MinValue, FloatValue 10.0);
                (MaxValue, FloatValue 0.0) ]))

let test_sheet_presentation_props () =
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column
           [ Lui_elements.sheet ~title:"Settings"
               ~detents:"medium,large" ~sizing:`form
               ~interactive_dismiss_disabled:true [] ])
      ()
  in
  let sheet = drive_node s (Drive.Model.Kind "sheet") in
  Alcotest.(check bool) "detents emitted" true
    (drive_prop s sheet "detents"
     = Some (Lui_protocol.StringValue "medium,large"));
  Alcotest.(check bool) "sizing emitted" true
    (drive_prop s sheet "sizing" = Some (Lui_protocol.StringValue "form"));
  Alcotest.(check bool) "interactive dismissal disabled emitted" true
    (drive_prop s sheet "interactive-dismiss-disabled"
     = Some (Lui_protocol.BoolValue true));
  Alcotest.(check bool) "interactive dismissal flag only on sheet" true
    (Lui_protocol.property_supported Lui_protocol.Sheet
       Lui_protocol.InteractiveDismissDisabled);
  Alcotest.(check bool) "interactive dismissal flag off dialog" false
    (Lui_protocol.property_supported Lui_protocol.Dialog
       Lui_protocol.InteractiveDismissDisabled);
  Alcotest.(check bool) "interactive dismissal flag accepts bool" true
    (Lui_protocol.property_value_supported
       Lui_protocol.InteractiveDismissDisabled (Lui_protocol.BoolValue true));
  Alcotest.(check bool) "interactive dismissal flag rejects text" false
    (Lui_protocol.property_value_supported
       Lui_protocol.InteractiveDismissDisabled (Lui_protocol.StringValue "true"));
  Alcotest.(check bool) "detents only on sheet" true
    (Lui_protocol.property_supported Lui_protocol.Sheet Lui_protocol.Detents);
  Alcotest.(check bool) "detents off dialog" false
    (Lui_protocol.property_supported Lui_protocol.Dialog
       Lui_protocol.Detents);
  drive_dispose s

let test_mix_srgb () =
  let mix first = Lui_tokens.mix_srgb ~first 0xff0020 0x00ff10 in
  Alcotest.(check string) "rounded midpoint" "#808018" (Lui_tokens.color_value (mix 0.5));
  Alcotest.(check string) "first" "#ff0020" (Lui_tokens.color_value (mix 1.));
  Alcotest.(check string) "second" "#00ff10" (Lui_tokens.color_value (mix 0.));
  List.iter (fun (first, rgb) ->
    Alcotest.check_raises "invalid mix"
      (Invalid_argument "mix_srgb: expected a fraction and two RGB colors")
      (fun () -> ignore (Lui_tokens.mix_srgb ~first rgb 0)))
    [nan, 0; -0.1, 0; 1.1, 0; 0.5, -1; 0.5, 0x1000000]

let test_theme_tokens_json () =
  Alcotest.(check string) "fixed + adaptive values"
    {|{"background":{"light":"#fff","dark":"#000"},"primary":"#7c3aed"}|}
    (Lui_ui.theme_tokens_json
       [ ( "background",
           Lui_ui.Adaptive { light = "#fff"; dark = "#000" } );
         ("primary", Lui_ui.Fixed "#7c3aed") ])

(* ---------- Lui_json_view: the language-neutral view-model layer ---------- *)

let json_view_json =
  {|{"kind":"column","children":[
      {"kind":"card","children":[{"kind":"text","value":"hi"}]},
      {"kind":"switch","id":"sw","checked":true},
      {"kind":"slider","id":"sl","label":"Volume","value":0.5},
      {"kind":"icon","name":"plus"},
      {"kind":"toggle-button","id":"b1","text":"Go"},
      {"kind":"table","children":[{"kind":"table-row","children":[
         {"kind":"table-cell","text":"c"}]}]},
      {"kind":"radio-group","label":"Options","children":[{"kind":"radio","label":"r"}]},
      {"kind":"stepper","active":0,"children":[{"kind":"step","text":"s"}]},
      {"kind":"bottom-tabs","label":"Navigation","children":[{"kind":"bottom-tab","id":"home","title":"Home"}]},
      {"kind":"input-group","children":[
        {"kind":"textarea","id":"tf"},
        {"kind":"input-group-actions","children":[{"kind":"button","text":"a"}]}]},
      {"kind":"split","gap":0,"resize-handle-width":0,"resize-handle-offset":2.5,"children":[{"kind":"text","value":"l"},{"kind":"text","value":"r"}]},
      {"kind":"totally-bogus"}
    ]}|}

let test_json_view_render () =
  let events = ref [] in
  let view _context _model_source _send =
    match Lui_json_view_parse.parse json_view_json with
    | Ok v ->
      Lui_json_view.render
        ~on_event:(fun ~id ~kind ~fields ->
           events := (id, kind, fields) :: !events)
        v
    | Error e -> Lui_elements.text ~value:("parse error: " ^ e) []
  in
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model) ~view ()
  in
  let tree = drive_tree s in
  List.iter
    (fun k ->
       Alcotest.(check bool)
         (Printf.sprintf "created %s" k)
         true (Drive.Model.exists tree (Drive.Model.Kind k)))
    [ "card"; "switch"; "slider"; "icon"; "toggle-button";
      "table"; "table-row"; "table-cell"; "radio-group"; "radio";
      "stepper"; "step"; "bottom-tabs"; "bottom-tab"; "input-group";
      "input-group-actions"; "button"; "split"; "textarea"; "text" ];
  let split=drive_node s (Drive.Model.Kind "split") in
  Alcotest.(check bool) "A controlled split can omit its resize handle" true
    (Hashtbl.find_opt split.Drive.Model.props "resize-handle-width"=Some (Lui_protocol.IntValue 0));
  Alcotest.(check bool) "Negative resize handle widths remain invalid" false
    (Lui_protocol.property_value_supported Lui_protocol.ResizeHandleWidth (Lui_protocol.IntValue (-1)));
  Alcotest.(check bool) "Split handle offset is a logical distance from the track center" true
    (Hashtbl.find_opt split.Drive.Model.props "resize-handle-offset"=Some (Lui_protocol.FloatValue 2.5));
  (* unknown kinds render a visible placeholder, never a blank/raise *)
  Alcotest.(check bool) "placeholder text" true
    (Drive.Model.exists tree (Drive.Model.Text "unsupported component"));
  (* events on a node carrying "id" route through the event sink *)
  let b1 = drive_node s (Drive.Model.Kind "toggle-button") in
  Drive.Session.toggle s b1.Drive.Model.id true;
  Alcotest.(check (list (pair string string))) "event routed"
    [ ("b1", "toggle") ]
    (List.map (fun (id, k, _) -> (id, k)) !events);
  Alcotest.(check bool) "checked field decoded" true
    (match !events with
     | [ (_, _, [ ("checked", Lui_json_view.Bool true) ]) ] -> true
     | _ -> false);
  drive_dispose s

let test_json_view_removed_line_break () =
  let session =
    drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ ->
        Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
          (Lui_json_view.Obj
             [ "kind", Str "column";
               "children", Arr
                 [ Obj [ "kind", Str "br" ];
                   Obj [ "kind", Str "text"; "value", Str "alpha\nbeta" ] ] ])) ()
  in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let tree = drive_tree session in
    Alcotest.(check bool) "removed kind never reaches the host" false
      (Drive.Model.exists tree (Drive.Model.Kind "br"));
    Alcotest.(check bool) "removed kind uses the unsupported component fallback" true
      (Drive.Model.exists tree (Drive.Model.Text "unsupported component"));
    Alcotest.(check bool) "newlines remain ordinary text content" true
      (Drive.Model.exists tree (Drive.Model.Text "alpha\nbeta")))

let test_link_action () =
  let calls=ref 0 in
  let session=drive_mount ~initial:() ~reducer:(fun model () -> model)
    ~view:(fun _ _ _ -> Lui_elements.column
      [Lui_elements.link ~url:"https://example.test/topic" ~text:"Topic"
         ~on_press:(fun _ -> incr calls) []]) () in
  Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
    let node=drive_node session (Drive.Model.Kind "link") in
    Alcotest.(check bool) "Link admits an application press action" true
      (Lui_protocol.property_supported Lui_protocol.Link Lui_protocol.PressEnabled);
    Alcotest.(check bool) "Link constructor enables its action" true
      (Hashtbl.find_opt node.Drive.Model.props "press-enabled"=Some (Lui_protocol.BoolValue true));
    Drive.Session.press session node.Drive.Model.id;
    Alcotest.(check int) "Link press reaches the mounted action" 1 !calls)

let test_rich_text_containers () =
  List.iter (fun kind ->
    let value=match Lui_json_view_parse.parse (Printf.sprintf
      {|{"kind":"%s","children":[{"kind":"text","value":"One "},{"kind":"text","value":"bold café 中文 😀","font-weight":700},{"kind":"link","url":"https://example.test","text":"Topic","id":"topic"}]}|} kind) with
      | Ok value -> value | Error message -> failwith message in
    let calls=ref 0 in
    let session=drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> incr calls) value) () in
    Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
      let container=drive_node session (Drive.Model.Kind kind) in
      let children=Drive.Model.children (drive_tree session) container.Drive.Model.id in
      Alcotest.(check int) (kind ^ " retains every rich child") 3 (List.length children);
      Alcotest.(check bool) (kind ^ " preserves Unicode emphasis") true
        (Drive.Model.exists (drive_tree session) (Drive.Model.Text "bold café 中文 😀"));
      let link=drive_node session (Drive.Model.Kind "link") in
      Drive.Session.press session link.Drive.Model.id;
      Alcotest.(check int) (kind ^ " nested link remains interactive") 1 !calls))
    ["heading";"paragraph";"label"]

let test_json_view_anchor_rect () =
  let mount value = drive_mount ~initial:() ~reducer:(fun model () -> model)
    ~view:(fun _ _ _ -> Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
      (Lui_json_view.Obj ["kind",Str "popover";"anchor",Str "below";"anchor-rect",value])) () in
  let session=mount (Lui_json_view.Str "10 20 30 40") in
  let node=drive_node session (Drive.Model.Kind "popover") in
  Alcotest.(check (option string)) "JSON view keeps its rectangle anchor"
    (Some "10. 20. 30. 40.") (Drive.Model.string_prop node "anchor-rect");
  drive_dispose session;
  List.iter (fun value ->
    Alcotest.check_raises "Invalid JSON rectangle must fail instead of changing anchor mode"
      (Invalid_argument "Invalid popover anchor rectangle")
      (fun () -> let session=mount value in drive_dispose session))
    [Lui_json_view.Str "0 0 -1 2";Str "nan 0 1 2";Str "0 0 1";Num 4.]

let test_json_view_conflicting_modes () =
  let open Lui_json_view in
  List.iter (fun (kind, fields, expected) ->
    let session = drive_mount ~initial:() ~reducer:(fun model () -> model)
      ~view:(fun _ _ _ -> render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ())
        (Obj (("kind", Str kind) :: fields))) () in
    Fun.protect ~finally:(fun () -> drive_dispose session) (fun () ->
      let node = drive_node session (Drive.Model.Kind kind) in
      List.iter (fun (property, value) ->
        Alcotest.(check bool) (kind ^ "." ^ property) true
          (Hashtbl.find_opt node.Drive.Model.props property = value)) expected))
    [ "popover",
        ["anchor", Str "below"; "anchor-target", Str "trigger";
         "anchor-rect", Str "invalid losing rectangle"; "x", Num 10.; "y", Num 20.],
        ["anchor", Some (Lui_protocol.StringValue "below");
         "anchor-target", Some (Lui_protocol.StringValue "trigger");
         "anchor-rect", None; "x", None; "y", None]
    ; "popover", ["anchor-target", Str "orphan"; "x", Num 10.; "y", Num 20.],
        ["anchor", None; "anchor-target", None;
         "x", Some (Lui_protocol.FloatValue 10.); "y", Some (Lui_protocol.FloatValue 20.)]
    ; "popover", ["x", Num 10.], ["anchor", None; "x", None; "y", None]
    ; "split", ["value", Num 0.25; "first-width", Num 246.],
        ["value", None; "first-pane-width", Some (Lui_protocol.FloatValue 246.)]
    ]

let test_context_only_leaf_children () =
  Alcotest.(check bool) "rich table cells keep regular controls" true
    (Lui_protocol.child_kind_supported Lui_protocol.TableCell Lui_protocol.Button);
  Alcotest.(check bool) "text fields accept context menus" true
    (Lui_protocol.child_kind_supported Lui_protocol.TextField Lui_protocol.ContextMenu);
  Alcotest.(check bool) "text fields reject arbitrary controls" false
    (Lui_protocol.child_kind_supported Lui_protocol.TextField Lui_protocol.Button)

let test_portable_editor_and_virtual_tuning () =
  let view _context _source _send =
    let json = Lui_json_view.Obj
      [ "kind", Lui_json_view.Str "text-field"
      ; "text", Lui_json_view.Str "Readable"
      ; "read-only", Lui_json_view.Bool true
      ] in
    Lui_elements.column
      [ Lui_elements.virtual_list ~overscan:0 ~item_extent:24.
          [ Lui_elements.text ~value:"Row" [] ]
      ; Lui_json_view.render ~on_event:(fun ~id:_ ~kind:_ ~fields:_ -> ()) json
      ]
  in
  let s = drive_mount ~initial:() ~reducer:(fun model _ -> model) ~view () in
  let list = drive_node s (Drive.Model.Kind "virtual-list") in
  Alcotest.(check bool) "typed zero overscan is retained" true
    (Hashtbl.find_opt list.Drive.Model.props "overscan" = Some (Lui_protocol.IntValue 0));
  Alcotest.(check bool) "typed row estimate is retained" true
    (Hashtbl.find_opt list.Drive.Model.props "item-extent" = Some (Lui_protocol.FloatValue 24.));
  let editor = drive_node s (Drive.Model.Kind "text-field") in
  Alcotest.(check bool) "read-only editor contract is retained" true
    (Hashtbl.find_opt editor.Drive.Model.props "read-only" = Some (Lui_protocol.BoolValue true))

let test_json_view_parse () =
  (* malformed input is rejected wholesale — never a partial mount *)
  Alcotest.(check bool) "trailing junk rejected" true
    (match Lui_json_view_parse.parse {|{"kind":"text"} junk|} with
     | Error _ -> true
     | Ok _ -> false);
  Alcotest.(check bool) "unterminated rejected" true
    (match Lui_json_view_parse.parse {|{"kind":"tex|} with
     | Error _ -> true
     | Ok _ -> false);
  Alcotest.(check bool) "partial object rejected" true
    (match Lui_json_view_parse.parse {|{"kind":"text",|} with
     | Error _ -> true
     | Ok _ -> false);
  (* escaped surrogate pairs decode to the real emoji *)
  Alcotest.(check bool) "surrogate pair decodes" true
    (match Lui_json_view_parse.parse {|{"kind":"text","value":"\uD83D\uDE00"}|} with
     | Ok (Lui_json_view.Obj fields) ->
       (match List.assoc_opt "value" fields with
        | Some (Lui_json_view.Str s) -> s = "\xF0\x9F\x98\x80"
        | _ -> false)
     | _ -> false);
  (* pathological nesting is capped *)
  let deep =
    let b = Buffer.create 4096 in
    for _ = 1 to 600 do Buffer.add_string b "{\"kind\":\"row\",\"children\":[" done;
    Buffer.add_string b "null";
    for _ = 1 to 600 do Buffer.add_string b "]}" done;
    Buffer.contents b
  in
  Alcotest.(check bool) "deep nesting rejected" true
    (match Lui_json_view_parse.parse deep with
     | Error _ -> true
     | Ok _ -> false);
  (* app: icon names pass through without double-prefixing *)
  Alcotest.(check bool) "app: icon kept" true
    (match Lui_json_view_parse.parse {|{"kind":"icon","name":"app:mine"}|} with
     | Ok _ -> true
     | Error _ -> false)

(* Lui_split: the Bonsplit-style tabbed split-pane extension set. *)

let split_fingerprint identifier =
  let registry = Lui_split.registry () in
  match Lui_extension.schema registry identifier with
  | Some schema -> Lui_extension.fingerprint schema
  | None -> Alcotest.fail ("unregistered schema " ^ identifier)

let test_split_fingerprints () =
  Alcotest.(check string) "split-view fingerprint"
    "lui-extension-v1|10:split-view|profiles:android/kotlin,ios/swiftui,macos/swiftui,web/web|standard-children:0|children:12:split-branch,10:split-pane|properties:17:divider-thickness:float:optional:none,24:accessibility-identifier:string:optional:none,9:animation:bool:optional:none|events:"
    (split_fingerprint "split-view");
  Alcotest.(check string) "split-branch fingerprint"
    "lui-extension-v1|12:split-branch|profiles:android/kotlin,ios/swiftui,macos/swiftui,web/web|standard-children:0|children:12:split-branch,10:split-pane|properties:11:orientation:string:required:none,5:ratio:float:required:none|events:13:ratio-changed[5:ratio:float:required]"
    (split_fingerprint "split-branch");
  Alcotest.(check string) "split-pane fingerprint"
    "lui-extension-v1|10:split-pane|profiles:android/kotlin,ios/swiftui,macos/swiftui,web/web|standard-children:0|children:9:split-tab|properties:24:accessibility-identifier:string:optional:none,7:focused:bool:optional:none,7:pane-id:string:required:none,8:selected:string:optional:none|events:10:split-drop[3:tab:string:required,4:edge:string:required,9:from-pane:string:required],10:tab-closed[3:tab:string:required],11:pane-closed[],12:pane-focused[],12:tab-selected[3:tab:string:required],15:split-requested[11:orientation:string:required],8:navigate[9:direction:string:required],9:tab-moved[3:tab:string:required,5:index:int:required,9:from-pane:string:required]"
    (split_fingerprint "split-pane");
  Alcotest.(check string) "split-tab fingerprint"
    "lui-extension-v1|9:split-tab|profiles:android/kotlin,ios/swiftui,macos/swiftui,web/web|standard-children:1|children:|properties:24:accessibility-identifier:string:optional:none,4:icon:string:optional:none,5:dirty:bool:optional:none,5:title:string:required:none,6:tab-id:string:required:none,8:closable:bool:optional:none|events:"
    (split_fingerprint "split-tab")

(* Check the remaining Web host literals against the shared registry. *)
let split_host_sources () =
  let root = source_root () in
  [ "platform/web/src/lui-split.js" ]
  |> List.filter_map (fun rel ->
       let path = Filename.concat root rel in
       if Sys.file_exists path then Some (read_file path) else None)

let test_split_host_literals_in_sync () =
  let registry = Lui_split.registry () in
  let mismatches =
    split_host_sources ()
    |> List.concat_map (Lui_extension_check.check_registry registry)
  in
  match mismatches with
  | [] -> ()
  | _ ->
    Alcotest.failf "extension fingerprint drift:\n%s"
      (Lui_extension_check.describe_mismatches mismatches)

let split_view_fixture _context _model_source _send =
  Lui_split.split_view
    [ Lui_split.split_branch ~orientation:`horizontal ~ratio:0.4
        [ Lui_split.split_pane ~pane_id:"editor"
            [ Lui_split.split_tab ~tab_id:"welcome" ~title:"Welcome"
                [ Lui_elements.text ~value:"editor content" [] ];
              Lui_split.split_tab ~tab_id:"repl" ~title:"REPL" ~closable:false
                [ Lui_elements.text ~value:"repl content" [] ] ];
          Lui_split.split_pane ~pane_id:"outline"
            [ Lui_split.split_tab ~tab_id:"toc" ~title:"Outline"
                [ Lui_elements.text ~value:"outline content" [] ] ] ] ]

let test_split_extension_ops () =
  batches := [];
  let backend =
    {
      Lui_protocol.backend_profile =
        Lui_protocol.profile Lui_protocol.MacOS Lui_protocol.SwiftUIHost;
      apply_batch = (fun batch -> batches := batch :: !batches; true);
    }
  in
  let app =
    Lui_app.create_with_extensions backend
      (Lui_split.registry ()) ()
      (fun model _action -> model)
      split_view_fixture
  in
  ignore (Lui_app.start app);
  flush_app app;
  let ops = all_ops () in
  let creates identifier =
    List.exists
      (function
       | Lui_protocol.CreateExtension (_, id, _) -> String.equal id identifier
       | _ -> false)
      ops
  in
  Alcotest.(check bool) "creates split-view" true (creates "split-view");
  Alcotest.(check bool) "creates split-branch" true (creates "split-branch");
  Alcotest.(check bool) "creates split-pane (x2)" true
    (List.length
       (List.filter
          (function
           | Lui_protocol.CreateExtension (_, "split-pane", _) -> true
           | _ -> false)
          ops)
     = 2);
  Alcotest.(check bool) "creates split-tab (x3)" true
    (List.length
       (List.filter
          (function
           | Lui_protocol.CreateExtension (_, "split-tab", _) -> true
           | _ -> false)
          ops)
     = 3);
  Alcotest.(check bool) "pane-id prop lands" true
    (List.exists
       (function
        | Lui_protocol.SetExtensionProp (_, "pane-id",
                                         Lui_protocol.StringValue "outline") ->
          true
        | _ -> false)
       ops);
  Alcotest.(check bool) "ratio prop lands" true
    (List.exists
       (function
        | Lui_protocol.SetExtensionProp (_, "ratio",
                                         Lui_protocol.FloatValue r) ->
          Float.abs (r -. 0.4) < 0.001
        | _ -> false)
       ops);
  Alcotest.(check bool) "orientation prop lands" true
    (List.exists
       (function
        | Lui_protocol.SetExtensionProp (_, "orientation",
                                         Lui_protocol.StringValue "horizontal") ->
          true
        | _ -> false)
       ops);
  ignore (Lui_app.dispose app)

let test_split_event_decoders () =
  let open Lui_protocol in
  let event name entries =
    ExtensionEvent
      (42, "split-pane", name,
       String_map.of_list entries)
  in
  (match
     Lui_split.decode_split_pane_tab_moved
       (event "tab-moved"
          [ ("tab", StringValue "a");
            ("index", IntValue 2);
            ("from-pane", StringValue "p1") ])
   with
   | Some { Lui_split.event_node; tab; index; from_pane } ->
     Alcotest.(check int) "node" 42 event_node;
     Alcotest.(check string) "tab" "a" tab;
     Alcotest.(check int) "index" 2 index;
     Alcotest.(check string) "from-pane" "p1" from_pane
   | None -> Alcotest.fail "tab-moved did not decode");
  (match
     Lui_split.decode_split_pane_split_drop
       (event "split-drop"
          [ ("tab", StringValue "a");
            ("from-pane", StringValue "p1");
            ("edge", StringValue "right") ])
   with
   | Some { Lui_split.event_node; tab; from_pane; edge } ->
     Alcotest.(check int) "node" 42 event_node;
     Alcotest.(check string) "tab" "a" tab;
     Alcotest.(check string) "from-pane" "p1" from_pane;
     Alcotest.(check string) "edge" "right" edge
   | None -> Alcotest.fail "split-drop did not decode");
  (* cross-identifier and missing-field events must not decode *)
  Alcotest.(check bool) "wrong identifier rejected" true
    (Lui_split.decode_split_pane_tab_selected
       (ExtensionEvent
          (42, "other", "tab-selected",
           String_map.of_list [ ("tab", StringValue "a") ]))
     = None);
  Alcotest.(check bool) "missing required field rejected" true
    (Lui_split.decode_split_pane_tab_moved
       (event "tab-moved" [ ("tab", StringValue "a") ])
     = None);
  match
    Lui_split.decode_split_branch_ratio_changed
      (ExtensionEvent
         (7, "split-branch", "ratio-changed",
          String_map.of_list [ ("ratio", FloatValue 0.7) ]))
  with
  | Some { Lui_split.event_node; ratio } ->
    Alcotest.(check int) "branch node" 7 event_node;
    Alcotest.(check bool) "ratio" true (Float.abs (ratio -. 0.7) < 0.001)
  | None -> Alcotest.fail "ratio-changed did not decode"


let two_pane_state () =
  Lui_split.Model.create ~focused:"editor"
    (Lui_split.Model.Split
       {
         split_id = "root-split";
         split_orientation = `horizontal;
         split_ratio = 0.5;
         split_first =
           Lui_split.Model.Leaf
             (Lui_split.Model.pane ~pane_id:"editor"
                [
                  Lui_split.Model.tab ~tab_id:"a" ~title:"A" ();
                  Lui_split.Model.tab ~tab_id:"b" ~title:"B" ();
                ]);
         split_second =
           Lui_split.Model.Leaf
             (Lui_split.Model.pane ~pane_id:"outline"
                [ Lui_split.Model.tab ~tab_id:"c" ~title:"C" () ]);
       })

let pane_ids node =
  let rec collect acc = function
    | Lui_split.Model.Leaf p -> p.pane_id :: acc
    | Split { split_first; split_second; _ } ->
      collect (collect acc split_first) split_second
  in
  List.rev (collect [] node)

let tab_ids pane =
  List.map (fun t -> t.Lui_split.Model.tab_id) pane.Lui_split.Model.pane_tabs

let find_pane pane_id node =
  let rec go = function
    | Lui_split.Model.Leaf p ->
      if String.equal p.pane_id pane_id then Some p else None
    | Split { split_first; split_second; _ } -> (
        match go split_first with
        | Some _ as hit -> hit
        | None -> go split_second)
  in
  go node

let test_split_model () =
  let open Lui_split.Model in
  let state = two_pane_state () in
  (* tab selection *)
  let state =
    update state (Select_tab ("editor", "b"))
  in
  Alcotest.(check (option string)) "selected tab" (Some "b")
    (find_pane "editor" (root state)
     |> Option.map (fun p -> p.pane_selected)
     |> Option.join);
  (* moving a tab across panes selects it in the target *)
  let state =
    update state
      (Move_tab
         { move_tab = "a"; move_from = "editor"; move_to = "outline";
           move_index = 1 })
  in
  Alcotest.(check (list string)) "outline tabs" [ "c"; "a" ]
    (find_pane "outline" (root state) |> Option.map tab_ids
     |> Option.value ~default:[]);
  Alcotest.(check (option string)) "moved tab selected" (Some "a")
    (find_pane "outline" (root state)
     |> Option.map (fun p -> p.pane_selected)
     |> Option.join);
  (* same-pane move adjusts the index for the removed slot *)
  let state =
    update state
      (Move_tab
         { move_tab = "c"; move_from = "outline"; move_to = "outline";
           move_index = 2 })
  in
  Alcotest.(check (list string)) "reordered" [ "a"; "c" ]
    (find_pane "outline" (root state) |> Option.map tab_ids
     |> Option.value ~default:[]);
  (* edge drop splits the pane and the dropped edge gets the small share;
     dropping a foreign tab keeps the source pane in place *)
  let state =
    update state
      (Split_drop
         { drop_tab = "c"; drop_from = "outline"; drop_target = "editor";
           drop_edge = `right })
  in
  Alcotest.(check int) "three panes" 3 (List.length (pane_ids (root state)));
  (match root state with
  | Split { split_first = Split s; _ } ->
    Alcotest.(check bool) "split axis" true
      (match s.split_orientation with
      | `horizontal -> true
      | `vertical -> false);
    Alcotest.(check (float 0.001)) "dropped edge share" 0.75 s.split_ratio;
    (match s.split_first with
    | Leaf p -> Alcotest.(check string) "source keeps id" "editor" p.pane_id
    | Split _ -> Alcotest.fail "expected leaf")
  | _ -> Alcotest.fail "expected an inner edge split");
  (* navigation crosses the split in the matching axis *)
  let state = update state (Focus_pane "editor") in
  let state = update state (Navigate ("editor", `right)) in
  Alcotest.(check (option string)) "focus moved right" (Some "pane-0")
    (focused state);
  let state = update state (Navigate ("pane-0", `up)) in
  Alcotest.(check (option string)) "no pane above" (Some "pane-0")
    (focused state);
  (* closing the last tab removes the pane and collapses the split *)
  let state =
    List.fold_left update state
      [ Close_tab ("outline", "a") ]
  in
  Alcotest.(check (list string)) "pane collapsed" [ "editor"; "pane-0" ]
    (pane_ids (root state));
  (* a stale move to a vanished pane leaves the tab in place *)
  let state =
    update state
      (Move_tab
         { move_tab = "b"; move_from = "editor"; move_to = "ghost";
           move_index = 0 })
  in
  Alcotest.(check bool) "tab survived stale move" true
    (Option.is_some
       (Option.bind
          (find_pane "editor" (root state))
          (fun p ->
            List.find_opt
              (fun t -> String.equal t.Lui_split.Model.tab_id "b")
              p.pane_tabs)));
  (* non-closable tabs reject Close_tab *)
  let guarded =
    create
      (Leaf
         (pane ~pane_id:"locked"
            [
              tab ~tab_id:"open" ~title:"Open" ();
              tab ~tab_id:"fixed" ~title:"Fixed" ~closable:false ();
            ]))
  in
  let guarded = update guarded (Close_tab ("locked", "fixed")) in
  Alcotest.(check int) "protected tab kept" 2
    (match find_pane "locked" (root guarded) with
    | Some p -> List.length p.pane_tabs
    | None -> -1);
  (* the last pane never closes *)
  let state = update state (Close_pane "editor") in
  let state = update state (Close_pane "pane-0") in
  Alcotest.(check int) "last pane survives" 1 (List.length (pane_ids (root state)))

let test_composer_content_sizing () =
  let s =
    drive_mount ~initial:() ~reducer:(fun model _ -> model)
      ~view:(fun _context _model _send ->
        Lui_element_combine.composer ~placeholder:"Synthetic draft"
          ~text:"One line"
          ~attachments:(Lui_elements.text ~value:"Synthetic attachment" []) ())
      ()
  in
  let tree = drive_tree s in
  let composer_root =
    match
      Hashtbl.find_opt tree.Drive.Model.nodes (Lui_app.root_node (drive_app s))
    with
    | Some n -> n
    | None -> Alcotest.fail "composer root missing from drive tree"
  in
  Alcotest.(check bool) "composer does not fill available overlay height" true
    (match Drive.Model.prop tree composer_root.Drive.Model.id "grow" with
     | Some (Lui_protocol.FloatValue value) -> value <= 0.
     | _ -> true);
  let textarea = drive_node s (Drive.Model.Kind "textarea") in
  let input_row =
    match textarea.Drive.Model.parent with
    | Some id -> Option.get (Hashtbl.find_opt tree.Drive.Model.nodes id)
    | None -> Alcotest.fail "composer input row missing"
  in
  Alcotest.(check bool) "input row owns the minimum input height" true
    (drive_prop s input_row "min-height" = Some (Lui_protocol.IntValue 36));
  Alcotest.(check bool) "input row centers short drafts" true
    (drive_prop s input_row "cross" = Some (Lui_protocol.StringValue "center"));
  Alcotest.(check bool) "textarea measures its content without spare height" true
    (drive_prop s textarea "min-height" = Some (Lui_protocol.IntValue 0));
  Alcotest.(check bool) "textarea has a bounded content height" true
    (match drive_prop s textarea "max-height" with
     | Some (Lui_protocol.IntValue value) -> value > 36 && value <= 200
     | _ -> false);
  drive_dispose s

let test_composer_attachment_preview_and_remove () =
  List.iter (fun disabled ->
    let removals = ref 0 in
    let s =
      drive_mount ~initial:() ~reducer:(fun model _ -> model)
        ~view:(fun _context _model _send ->
          Lui_element_combine.composer_attachment ~disabled
            ~key:"synthetic-pdf" ~path:"/tmp/synthetic.pdf"
            ~title:"Synthetic PDF" ~file_type:"pdf"
            ~on_remove:(fun _ -> incr removals) ())
        ()
    in
    let labelled name =
      Drive.Model.Prop ("accessibility-label", Lui_protocol.StringValue name)
    in
    drive_press s (labelled "Preview Synthetic PDF");
    let native_preview = drive_node s (Drive.Model.Kind "file-preview") in
    Drive.Session.dismiss s native_preview.Drive.Model.id;
    drive_press s (labelled "Remove Synthetic PDF");
    Alcotest.(check int) "disabled removal cannot mutate a saving draft"
      (if disabled then 0 else 1) !removals;
    drive_dispose s) [false; true]

let test_composer_feedback_above_actions () =
  let s =
    drive_mount ~initial:() ~reducer:(fun model _ -> model)
      ~view:(fun _context _model _send ->
        Lui_element_combine.composer ~placeholder:"Synthetic draft"
          ~feedback:(Lui_elements.text ~value:"Synthetic camera unavailable" [])
          ~on_send:(fun _ -> ())
          ())
      ()
  in
  let tree = drive_tree s in
  let feedback =
    drive_node s
      (Drive.Model.Prop
         ("text", Lui_protocol.StringValue "Synthetic camera unavailable"))
  in
  let actions =
    drive_node s
      (Drive.Model.Prop
         ("accessibility-identifier",
          Lui_protocol.StringValue "row.composer.controls"))
  in
  let index_in_parent (n : Drive.Model.node) =
    match n.Drive.Model.parent with
    | Some p -> (
      match Hashtbl.find_opt tree.Drive.Model.nodes p with
      | Some parent ->
        List.find_index (fun c -> c = n.Drive.Model.id)
          (Drive.Model.node_children parent)
      | None -> None)
    | None -> None
  in
  Alcotest.(check bool) "feedback shares surface and reserves space above controls"
    true
    (match
       ( feedback.Drive.Model.parent
       , actions.Drive.Model.parent
       , index_in_parent feedback
       , index_in_parent actions )
     with
     | Some p, Some p', Some i, Some i' -> p = p' && i < i'
     | _ -> false);
  drive_dispose s

let test_composer_separate_input_and_cards () =
  let s =
    drive_mount ~initial:() ~reducer:(fun model _ -> model)
      ~view:(fun _context _model _send ->
        Lui_element_combine.composer ~placeholder:"Message"
          ~actions:[Lui_elements.icon_button ~icon:`plus ~label:"Add attachment" []]
          ~on_send:(fun _ -> ())
          ~attachments:(Lui_elements.row ~gap:8
            [Lui_element_combine.composer_attachment
               ~key:"photo" ~path:"/tmp/photo.png" ~title:"Photo"
               ~file_type:"image/png" ~on_remove:(fun _ -> ()) ();
             Lui_element_combine.composer_attachment
               ~key:"document" ~path:"/tmp/report.pdf"
               ~title:"A very long report name that must stay inside its card.pdf"
               ~file_type:"application/pdf" ~on_remove:(fun _ -> ()) ()]) ()) ()
  in
  let labelled name = Drive.Model.Prop
      ("accessibility-label", Lui_protocol.StringValue name) in
  let field = drive_node s (Drive.Model.Kind "textarea") in
  let add = drive_node s (labelled "Add attachment") in
  let send = drive_node s (labelled "Send") in
  let input_row = match field.Drive.Model.parent with
    | Some id -> Option.get (Hashtbl.find_opt (drive_tree s).Drive.Model.nodes id)
    | None -> Alcotest.fail "input row missing" in
  Alcotest.(check (list string)) "input owns its whole row" ["textarea"]
    (drive_kind_names s input_row);
  Alcotest.(check bool) "actions never compete with input width" true
    (field.Drive.Model.parent <> add.Drive.Model.parent
     && field.Drive.Model.parent <> send.Drive.Model.parent);
  let image = drive_node s (Drive.Model.Kind "file-image") in
  Alcotest.(check bool) "MIME image fills a square thumbnail" true
    (drive_prop s image "width" = Some (Lui_protocol.IntValue 120)
     && drive_prop s image "height" = Some (Lui_protocol.IntValue 120)
     && drive_prop s image "image-fit" = Some (Lui_protocol.StringValue "fill"));
  let remove = drive_node s (labelled "Remove Photo") in
  Alcotest.(check bool) "removal uses a 44pt icon target" true
    (drive_prop s remove "width" = Some (Lui_protocol.IntValue 44)
     && drive_prop s remove "height" = Some (Lui_protocol.IntValue 44)
     && drive_prop s remove "text" = None);
  let title = drive_node s (Drive.Model.Prop
      ("text", Lui_protocol.StringValue "A very long report name that must stay inside its card.pdf")) in
  Alcotest.(check bool) "document name keeps its bounded leading-aligned area" true
    (drive_prop s title "max-width" = Some (Lui_protocol.IntValue 96)
     && drive_prop s title "text-alignment" = Some (Lui_protocol.StringValue "start"));
  let strip = drive_node s (Drive.Model.Kind "scroll") in
  Alcotest.(check bool) "attachments stay horizontally scrollable" true
    (drive_prop s strip "orientation" = Some (Lui_protocol.StringValue "horizontal"));
  let surface = match input_row.Drive.Model.parent with
    | Some id -> Option.get (Hashtbl.find_opt (drive_tree s).Drive.Model.nodes id)
    | None -> Alcotest.fail "composer surface missing" in
  let index id = Option.get (List.find_index ((=) id) (Drive.Model.node_children surface)) in
  Alcotest.(check bool) "input precedes attachments and controls" true
    (index input_row.Drive.Model.id < index strip.Drive.Model.id);
  drive_dispose s

let test_composer_editing_with_busy_action_row () =
  List.iter (fun initial ->
    let edits = ref [] and sends = ref 0 and discards = ref 0 and adds = ref 0 in
    let s = drive_mount ~initial:() ~reducer:(fun model _ -> model)
      ~view:(fun _context _model _send ->
        Lui_element_combine.composer ~placeholder:"New thought…"
          ~text:initial
          ~on_input:(fun text -> edits := text :: !edits)
          ~actions:(List.init 5 (fun n -> Lui_elements.button
            ~text:("Action " ^ string_of_int n)
            ~width:44 ~height:44 ~label:("Action " ^ string_of_int n)
            ~on_press:(fun _ -> if n = 0 then incr adds else if n = 4 then incr discards) []))
          ~on_send:(fun _ -> incr sends) ()) () in
    let field = drive_node s (Drive.Model.Kind "textarea") in
    let input_row = match field.Drive.Model.parent with
      | Some id -> Option.get (Hashtbl.find_opt (drive_tree s).Drive.Model.nodes id)
      | None -> Alcotest.fail "input row missing" in
    Alcotest.(check (list string)) "five actions leave input alone" ["textarea"]
      (drive_kind_names s input_row);
    let action_strip = drive_node s (Drive.Model.Prop
      ("accessibility-identifier", Lui_protocol.StringValue "scroll.composer.actions")) in
    Alcotest.(check bool) "narrow screens can scroll actions without moving input or send" true
      (drive_prop s action_strip "orientation" = Some (Lui_protocol.StringValue "horizontal")
       && drive_prop s action_strip "min-width" = Some (Lui_protocol.IntValue 0));
    let edited = initial ^ "\n中文新行" in
    Drive.Session.text_changed s field.Drive.Model.id edited;
    Alcotest.(check (list string)) "multiline Unicode edit reaches owner" [edited] !edits;
    let next_field = drive_node s (Drive.Model.Kind "textarea") in
    Alcotest.(check int) "editing retains native field identity" field.Drive.Model.id next_field.Drive.Model.id;
    drive_press s (Drive.Model.Prop ("accessibility-label", Lui_protocol.StringValue "Action 0"));
    drive_press s (Drive.Model.Prop ("accessibility-label", Lui_protocol.StringValue "Action 4"));
    drive_press s (Drive.Model.Prop ("accessibility-label", Lui_protocol.StringValue "Send"));
    Alcotest.(check (list int)) "attachment, cancel and send still dispatch" [1; 1; 1] [!adds; !discards; !sends];
    drive_dispose s)
    [""; "Single line"; "First\nSecond\nThird"; "中文输入，随宽度自动换行。";
     String.make 800 'x'; String.concat "\n" (List.init 30 (fun n -> string_of_int n))]

let test_picked_files_batch () =
  let decode json = match Lui_picked_files.decode json with
    | Ok result -> result
    | Error message -> Alcotest.fail message in
  let batch = decode {|{"request":7,"failures":1,"files":[
    {"path":"/tmp/z.png","name":"图片.png","content-type":"image/png"},
    {"name":"missing path"},
    {"path":"/tmp/a.txt","name":"A \"note\".txt","content-type":"text/plain"}]}|} in
  Alcotest.(check (list string)) "ordered valid files survive partial failure"
    ["/tmp/z.png"; "/tmp/a.txt"]
    (List.map (fun (file : Lui_picked_files.file) -> file.path) batch.files);
  Alcotest.(check int) "each failed entry is visible" 2 batch.failures;
  Alcotest.(check bool) "numeric token is preserved" true (batch.request = `Int 7);
  let empty = decode {|{"request":"cancelled","files":[]}|} in
  Alcotest.(check int) "empty batch remains empty" 0 (List.length empty.files);
  List.iter (fun source -> Alcotest.(check bool) "invalid envelope rejected" true
    (Result.is_error (Lui_picked_files.decode source)))
    ["{}"; "[]"; "{\"request\":true,\"files\":[]}"; "{\"request\":1,\"files\":[] } trailing"]

let test_gallery_composer_batches () =
  let file n : Lui_picked_files.file =
    { path = Printf.sprintf "/tmp/synthetic-%d.txt" n;
      name = Printf.sprintf "Synthetic %d" n; content_type = "text/plain" } in
  let picked request files : Lui_picked_files.t =
    {request = `Int request; files; failures = 0} in
  let request m = Model.update m (Model.ComposerRequest `files) in
  let paths m = List.map (fun (f : Lui_picked_files.file) -> f.path) m.Model.composer_files in
  let first = request Model.initial in
  let first = Model.update first (Model.ComposerPicked (picked 1 [file 2; file 1])) in
  Alcotest.(check (list string)) "a whole selection arrives in order"
    [(file 2).path; (file 1).path] (paths first);
  let cancelled = Model.update (request first) Model.ComposerCancelled in
  Alcotest.(check (list string)) "cancel preserves attachments" (paths first) (paths cancelled);
  let next = request cancelled in
  let stale = Model.update next (Model.ComposerPicked (picked 1 [file 9])) in
  Alcotest.(check (list string)) "stale result cannot mutate the current request" (paths first) (paths stale);
  let next = Model.update next (Model.ComposerPicked
    (picked next.Model.composer_request [file 1; file 3; file 3; file 4])) in
  Alcotest.(check (list string)) "existing and in-batch duplicate paths are skipped"
    (List.map (fun n -> (file n).path) [2;1;3;4]) (paths next);
  let removed = Model.update next (Model.ComposerRemove (file 1).path) in
  let readded = request removed in
  let readded = Model.update readded (Model.ComposerPicked (picked readded.Model.composer_request [file 1])) in
  Alcotest.(check (list string)) "removed item can be readded at the end"
    (List.map (fun n -> (file n).path) [2;3;4;1]) (paths readded);
  let limited = request readded in
  let limited = Model.update limited (Model.ComposerPicked
    (picked limited.Model.composer_request (List.init 12 (fun n -> file (n + 10))))) in
  Alcotest.(check int) "demo caps pending attachments at eight" 8 (List.length limited.Model.composer_files);
  Alcotest.(check bool) "limit feedback is visible" true (limited.Model.composer_feedback <> "");
  let sent = Model.update limited Model.ComposerSend in
  Alcotest.(check int) "demo send clears owned attachments" 0 (List.length sent.Model.composer_files)



(* Navigation exercises the public component through a real retained runtime,
   including synchronous callback writes and covered signal subscriptions. *)
let test_navigation_path () =
  let module P = Lui_navigation.Path in
  let a = P.push "detail" P.empty in
  let b = P.push "detail" a in
  Alcotest.(check int) "duplicate routes have two entries" 2
    (List.length (P.entries b));
  let ids = List.map (fun (e : string Lui_navigation.entry) -> e.id) (P.entries b) in
  Alcotest.(check bool) "distinct identities" true
    (List.length (List.sort_uniq String.compare ids) = 2);
  Alcotest.(check bool) "pop preserves original path" true (P.entries (P.pop b) = P.entries a);
  Alcotest.(check int) "empty pop" 0 (List.length (P.entries (P.pop P.empty)));
  Alcotest.(check int) "root" 0 (List.length (P.entries (P.pop_to_root b)));
  let fork = P.push "detail" a in
  Alcotest.(check bool) "branch pushes allocate fresh identity" true
    (P.entries fork <> P.entries b);
  (* These two uses also exercise the covariant, polymorphic empty value. *)
  ignore (P.push 1 P.empty);
  ignore (P.push (fun () -> ()) P.empty)

let navigation_fixture ?host_profile ?(apple=true) ?(accept=true) ?(reenter=false) () =
  let root_mounts = ref 0 and destination_mounts = ref 0 in
  let root_disposes = ref 0 and destination_disposes = ref 0 in
  let callback_count = ref 0 and edit = ref None in
  let profile =
    match host_profile with
    | Some p -> p
    | None ->
      if apple then
        Lui_protocol.profile Lui_protocol.IOS Lui_protocol.SwiftUIHost
      else Lui_protocol.generic_profile ()
  in
  let label_slot = Signal.state_slot "navigation-root-label" in
  let view _context source send =
    let root =
      Lui_elements.scoped (fun context ->
        let label = Signal.state_at context.Lui_ui.ui_scheduler
            context.Lui_ui.ui_state_scope label_slot "before" in
        edit := Some (fun value -> Signal.set label value);
        incr root_mounts;
        Signal.on_dispose context.Lui_ui.ui_scope (fun () -> incr root_disposes);
        Lui_elements.list [Lui_elements.list_item
          [Lui_elements.text ~value_signal:(Signal.value label) []]])
    in
    Lui_navigation.navigation_stack ~path_signal:source
      ~on_path_change:(fun path ->
        incr callback_count;
        if accept then ignore (send (if reenter then Lui_navigation.Path.push "replacement" path else path)))
      ~destination:(fun entry ->
        Lui_elements.scoped (fun context ->
          incr destination_mounts;
          Signal.on_dispose context.Lui_ui.ui_scope (fun () -> incr destination_disposes);
          Lui_elements.text ~value:entry.Lui_navigation.route []))
      ~root ()
  in
  let s =
    drive_mount ~registry:(Lui_navigation.registry ()) ~profile
      ~initial:Lui_navigation.Path.empty ~reducer:(fun _ path -> path)
      ~view ()
  in
  (s, root_mounts, destination_mounts, root_disposes, destination_disposes, callback_count, edit)

let navigation_send s path =
  ignore (Lui_app.send (drive_app s) path);
  drive_flush s

let navigation_root s = Lui_app.root_node (drive_app s)

let navigation_prop s name =
  Drive.Model.prop (drive_tree s) (navigation_root s) name

let navigation_revision s =
  match navigation_prop s "revision" with
  | Some (Lui_protocol.IntValue r) -> r
  | _ -> Alcotest.fail "navigation revision is absent"

let navigation_event s revision name length =
  let open Lui_protocol in
  let fields = String_map.(empty |> add "revision" (IntValue revision)
    |> add "length" (IntValue length)) in
  Drive.Session.extension_event s ~node:(navigation_root s)
    ~identifier:"navigation-stack" ~name ~fields

let test_navigation_retains () =
  let s, roots, destinations, root_disposes, destination_disposes, callbacks, edit = navigation_fixture () in
  let push () = navigation_send s (Lui_navigation.Path.push "detail" (Lui_app.model (drive_app s))) in
  push (); push ();
  Alcotest.(check int) "root mounted once" 1 !roots;
  Alcotest.(check int) "each duplicate destination mounted once" 2 !destinations;
  Alcotest.(check int) "covered scope alive" 0 !root_disposes;
  Alcotest.(check int) "covered destination scope alive" 0 !destination_disposes;
  Option.iter (fun edit -> edit "after") !edit; drive_flush s;
  Alcotest.(check bool) "covered root still observes local edits" true
    (Drive.Model.exists (drive_tree s)
       (Drive.Model.Prop ("text", Lui_protocol.StringValue "after")));
  navigation_send s (Lui_navigation.Path.pop_to_root (Lui_app.model (drive_app s)));
  Alcotest.(check int) "programmatic changes do not echo" 0 !callbacks;
  Alcotest.(check int) "outgoing retained before settlement" 0 !destination_disposes;
  navigation_event s (navigation_revision s) "settled" 0;
  Alcotest.(check int) "outgoing released after settlement" 2 !destination_disposes;
  Alcotest.(check int) "root survives return" 1 !roots;
  drive_dispose s;
  Alcotest.(check int) "root disposed once on owner teardown" 1 !root_disposes

let test_navigation_back () =
  List.iter (fun reenter ->
    let s, _, mounts, _, disposes, callbacks, _ = navigation_fixture ~reenter () in
    let path = Lui_navigation.Path.(push "b" (push "a" empty)) in
    navigation_send s path;
    let old = navigation_revision s in
    navigation_event s old "path-changed" 1;
    Alcotest.(check int) "one committed callback" 1 !callbacks;
    Alcotest.(check int) "callback path or reentrant replacement wins" (if reenter then 2 else 1)
      (List.length (Lui_navigation.Path.entries (Lui_app.model (drive_app s))));
    navigation_event s old "path-changed" 0;
    navigation_event s old "settled" 1;
    Alcotest.(check int) "old revision ignored" 1 !callbacks;
    Alcotest.(check int) "old settlement cannot drop outgoing" 0 !disposes;
    navigation_event s (navigation_revision s) "settled" (if reenter then 2 else 1);
    Alcotest.(check int) "removed entry released exactly once" 1 !disposes;
    Alcotest.(check int) "retained entry not rebuilt" (if reenter then 3 else 2) !mounts;
    drive_dispose s) [false; true]

let test_navigation_rejects_invalid () =
  let s, _, _, _, _, callbacks, _ = navigation_fixture ~accept:false () in
  let path = Lui_navigation.Path.push "detail" Lui_navigation.Path.empty in
  navigation_send s path;
  let revision = navigation_revision s in
  List.iter (fun length -> navigation_event s revision "path-changed" length) [-1; 1; 2];
  Alcotest.(check int) "invalid and echo paths ignored" 0 !callbacks;
  navigation_event s revision "path-changed" 0;
  Alcotest.(check int) "proposal delivered" 1 !callbacks;
  Alcotest.(check int) "owner may reject proposal" 1 (List.length (Lui_navigation.Path.entries (Lui_app.model (drive_app s))));
  Alcotest.(check bool) "rejection publishes a fresh revision" true (revision <> navigation_revision s);
  navigation_event s revision "path-changed" 0;
  Alcotest.(check int) "rejected proposal cannot repeat" 1 !callbacks;
  drive_dispose s

let test_navigation_rapid_and_switch () =
  let s, _, mounts, _, disposes, _, _ = navigation_fixture () in
  let first = Lui_navigation.Path.push "first" Lui_navigation.Path.empty in
  navigation_send s first;
  let old = navigation_revision s in
  navigation_send s Lui_navigation.Path.empty;
  navigation_send s first;
  Alcotest.(check int) "repush outgoing identity reuses subtree" 1 !mounts;
  navigation_event s old "settled" 1;
  Alcotest.(check int) "stale completion leaves live entry" 0 !disposes;
  let replacement = Lui_navigation.Path.push "new graph" Lui_navigation.Path.empty in
  navigation_send s replacement;
  navigation_event s old "path-changed" 0;
  Alcotest.(check bool) "old graph callback cannot overwrite new graph" true (Lui_app.model (drive_app s) = replacement);
  navigation_event s (navigation_revision s) "settled" 1;
  Alcotest.(check int) "old graph entry cleaned" 1 !disposes;
  drive_dispose s;
  Alcotest.(check int) "all destination scopes cleaned" 2 !disposes

let test_navigation_fallback () =
  let open Lui_protocol in
  List.iter (fun host_profile ->
  let s, roots, mounts, root_disposes, disposes, callbacks, _ = navigation_fixture ~host_profile ~apple:false () in
  navigation_send s Lui_navigation.Path.(push "b" (push "a" empty));
  Alcotest.(check int) "fallback retains root" 1 !roots;
  Alcotest.(check int) "fallback mounts both entries" 2 !mounts;
  Alcotest.(check int) "covered fallback scope alive" 0 !root_disposes;
  drive_press s (Drive.Model.Kind "button");
  Alcotest.(check int) "fallback Back commits one proposal" 1 !callbacks;
  Alcotest.(check int) "fallback Back returns to covered entry" 1
    (List.length (Lui_navigation.Path.entries (Lui_app.model (drive_app s))));
  Alcotest.(check int) "fallback Back preserves entry mount" 2 !mounts;
  navigation_send s Lui_navigation.Path.empty;
  Alcotest.(check int) "no-animation fallback cleans immediately" 2 !disposes;
  Alcotest.(check int) "fallback programmatic path does not echo" 1 !callbacks;
  drive_dispose s)
    [generic_profile (); profile WebOS WebHost;
     profile LinuxOS GenericHost; profile WindowsOS GenericHost]

let test_navigation_queued_stale () =
  let s, _, _, _, _, callbacks, _ = navigation_fixture () in
  navigation_send s Lui_navigation.Path.(push "old" empty);
  let revision = navigation_revision s in
  let replacement = Lui_navigation.Path.(push ("new" ^ " graph") empty) in
  (* The owner write is staged, but not flushed before the old host event. *)
  ignore (Lui_app.send (drive_app s) replacement);
  navigation_event s revision "path-changed" 0;
  Alcotest.(check int) "queued owner write invalidates old callback" 0 !callbacks;
  Alcotest.(check bool) "queued replacement wins" true (Lui_app.model (drive_app s) = replacement);
  drive_dispose s

let test_navigation_entry_state () =
  let open Lui_navigation in
  let slot = Signal.state_slot "detail-local" in
  let states = Hashtbl.create 4 in
  let s =
    drive_mount ~registry:(registry ())
      ~profile:(Lui_protocol.profile Lui_protocol.IOS Lui_protocol.SwiftUIHost)
      ~initial:Path.empty ~reducer:(fun _ path -> path)
      ~view:(fun _ source send ->
    navigation_stack ~path_signal:source ~on_path_change:(fun path -> ignore (send path))
      ~root:(Lui_elements.box [])
      ~destination:(fun entry ->
        Lui_elements.scoped (fun context ->
          let local = Signal.state_at context.Lui_ui.ui_scheduler context.Lui_ui.ui_state_scope slot 0 in
          Hashtbl.add states entry.id (local, context.Lui_ui.ui_state_scope);
          Lui_elements.text ~value_signal:(Signal.map string_of_int (Signal.value local)) [])) ()) ()
  in
  let a = Path.push (fun () -> "same") Path.empty in
  let b = Path.push (fun () -> "same") a in
  navigation_send s b;
  let entries = Path.entries b in
  let first = (List.hd entries).id and second = (List.hd (List.tl entries)).id in
  let first_state, first_scope = Hashtbl.find states first in
  let second_state, second_scope = Hashtbl.find states second in
  Signal.set first_state 7; Signal.set second_state 9; drive_flush s;
  navigation_send s (Path.pop b);
  Alcotest.(check int) "covered local state preserved" 7 (Signal.get_state first_state);
  Alcotest.(check bool) "covered entry state scope active" true (not (Signal.scope_is_disposed first_scope));
  Alcotest.(check bool) "outgoing state lives during transition" true (not (Signal.scope_is_disposed second_scope));
  navigation_event s (navigation_revision s) "settled" 1;
  Alcotest.(check bool) "only removed entry state disposed" false (not (Signal.scope_is_disposed second_scope));
  Alcotest.(check bool) "remaining entry state still active" true (not (Signal.scope_is_disposed first_scope));
  drive_dispose s;
  Alcotest.(check bool) "owner teardown disposes surviving state" false (not (Signal.scope_is_disposed first_scope))


(* .drive scenarios: the same selector/event DSL the CLI drives over FFI,
   socket and WebSocket attach, replayed here against the in-process driver
   so the scripts run in the unit suite. *)
let run_drive_scenario file s =
  let source =
    read_file
      (Filename.concat (source_root ())
         (Filename.concat "test/scenarios" file))
  in
  (match
     Drive.Scenario.run ~emit:ignore (Drive.Session.driver s) source
   with
   | [] -> ()
   | failures ->
     Alcotest.failf "%s\n%s" file
       (String.concat "\n"
          (List.map
             (fun (f : Drive.Scenario.failure) ->
                Printf.sprintf "line %d: %s" f.line f.message)
             failures)));
  drive_dispose s

let test_drive_scenarios () =
  run_drive_scenario "todo.drive"
    (drive_mount ~initial:[ "write tests" ] ~reducer:todo_reducer
       ~view:todo_drive_view ());
  run_drive_scenario "counter.drive"
    (drive_mount ~initial:0 ~reducer:counter_reducer ~view:counter_view ())

let test_padding_edge_props () =
  let open Lui_protocol in
  List.iter
    (fun name ->
      let property =
        match
          List.find_opt
            (fun p -> Lui_wire_schema.property_name p = name)
            Lui_wire_schema.all_properties
        with
        | Some property -> property
        | None -> Alcotest.fail ("Missing typed property: " ^ name)
      in
      List.iter
        (fun kind ->
          Alcotest.(check bool)
            "padding side supported" true
            (property_supported kind property))
        [ Box; SearchField; Kbd; Toast ];
      List.iter
        (fun kind ->
          Alcotest.(check bool)
            "padding side rejected" false
            (property_supported kind property))
        [ Avatar; Tooltip ];
      List.iter
        (fun n ->
          Alcotest.(check bool)
            "nonnegative padding" true
            (property_value_supported property (IntValue n)))
        [ 0; 28 ];
      Alcotest.(check bool)
        "negative padding rejected" false
        (property_value_supported property (IntValue (-1)));
      Alcotest.(check bool)
        "string padding rejected" false
        (property_value_supported property (StringValue "28")))
    [ "padding-top"; "padding-right"; "padding-bottom"; "padding-left" ]

let test_margin_props () =
  let open Lui_protocol in
  let margins =
    [ MarginValue; MarginHorizontal; MarginVertical; MarginTop;
      MarginRight; MarginBottom; MarginLeft ]
  in
  List.iter
    (fun property ->
       Alcotest.(check bool) "margin on box" true
         (property_supported Box property);
       Alcotest.(check bool) "margin not on avatar" false
         (property_supported Avatar property);
       Alcotest.(check bool) "margin not on tooltip" false
         (property_supported Tooltip property);
       Alcotest.(check bool) "margin on toast" true
         (property_supported Toast property);
       (* margins may be negative — collapsing adjacent space *)
       Alcotest.(check bool) "margin accepts negative" true
         (property_value_supported property (IntValue (-8)));
       Alcotest.(check bool) "margin rejects string" false
         (property_value_supported property (StringValue "8")))
    margins

let test_margin_wire_props () =
  let s =
    drive_mount ~initial:()
      ~reducer:(fun model _action -> model)
      ~view:(fun _context _model_source _send ->
         Lui_elements.column ~margin:4 ~margin_horizontal:8
           ~margin_vertical:12 ~margin_top:1 ~margin_right:2 ~margin_bottom:3
           ~margin_left:(-4)
           [ Lui_elements.text ~value:"x" [] ])
      ()
  in
  let column = drive_node s (Drive.Model.Kind "column") in
  let check name value =
    Alcotest.(check bool) name true (drive_prop s column name = Some value)
  in
  check "margin" (Lui_protocol.IntValue 4);
  check "margin-horizontal" (Lui_protocol.IntValue 8);
  check "margin-vertical" (Lui_protocol.IntValue 12);
  check "margin-top" (Lui_protocol.IntValue 1);
  check "margin-right" (Lui_protocol.IntValue 2);
  check "margin-bottom" (Lui_protocol.IntValue 3);
  check "margin-left" (Lui_protocol.IntValue (-4))

let test_choice_label_opacity () =
  let open Lui_protocol in
  let property = match List.find_opt (fun property ->
      Lui_wire_schema.property_name property = "label-opacity") Lui_wire_schema.all_properties with
    | Some property -> property
    | None -> Alcotest.fail "Choice labels need an independent opacity property" in
  List.iter (fun kind -> Alcotest.(check bool) "choice admits label opacity" true
    (property_supported kind property)) [Checkbox;Radio];
  List.iter (fun kind -> Alcotest.(check bool) "unrelated kinds reject label opacity" false
    (property_supported kind property)) [Text;Button;Column;SwitchControl];
  List.iter (fun value -> Alcotest.(check bool) "finite unit opacity accepted" true
    (property_value_supported property (FloatValue value))) [0.;0.7;1.];
  List.iter (fun value -> Alcotest.(check bool) "invalid opacity rejected" false
    (property_value_supported property value))
    [FloatValue (-0.1);FloatValue 1.1;FloatValue nan;FloatValue infinity;
     FloatValue neg_infinity;IntValue 1;StringValue "0.7"];
  let batches=ref [] in
    let backend={backend_profile=profile MacOS GenericHost;
      apply_batch=(fun batch -> batches:=batch::!batches;true)} in
    let app=Lui_app.create backend () (fun model () -> model)
      (fun _ _ _ ->
        Lui_elements.custom (fun ctx parent ->
          let node=Lui_elements.mount ctx ?parent (Lui_elements.checkbox ~text:"Caption café 中文 😀" []) in
          Lui_ui.float_property ctx node property 0.7;node)) in
    Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app)) (fun () ->
      ignore (Lui_app.start app);
      ignore (Lui_app.flush app);
      Alcotest.(check bool) "public choice constructor publishes caption opacity" true
        (List.exists (fun batch -> List.exists (function
          SetProp (_,p,FloatValue value) -> p=property && value=0.7 | _ -> false)
          batch.ops) !batches))

let test_toast_padding () =
  let open Lui_protocol in
  List.iter (fun property ->
      Alcotest.(check bool) "toast padding" true
        (property_supported Toast property))
    [ PaddingValue; PaddingHorizontal; PaddingVertical ]

let test_wire_encoding_exact_bytes () =
  let open Lui_protocol in
  let cases =
    [ CreateNode (1, Text), {|{"op":"create-node","id":1,"kind":"text"}|}
    ; CreateExtension (2, "app:\"你好", "a\\b"),
      {|{"op":"create-extension","id":2,"identifier":"app:\"你好","fingerprint":"a\\b"}|}
    ; DropNode 3, {|{"op":"drop-node","id":3}|}
    ; DetachSubtree 4, {|{"op":"detach-subtree","id":4}|}
    ; SetProp (5, TextValue, StringValue "\000\b\012\n\r\t\"\\你好🌍"),
      {|{"op":"set-prop","id":5,"property":"text","value":"\u0000\u0008\u000c\n\r\t\"\\你好🌍"}|}
    ; SetProp (5, Enabled, BoolValue false),
      {|{"op":"set-prop","id":5,"property":"enabled","value":false}|}
    ; SetProp (5, Enabled, BoolValue true),
      {|{"op":"set-prop","id":5,"property":"enabled","value":true}|}
    ; SetProp (5, WidthValue, IntValue (-42)),
      {|{"op":"set-prop","id":5,"property":"width","value":-42}|}
    ; SetProp (5, Opacity, FloatValue 1.),
      {|{"op":"set-prop","id":5,"property":"opacity","value":1.0}|}
    ; RemoveProp (6, TextValue), {|{"op":"remove-prop","id":6,"property":"text"}|}
    ; SetExtensionProp (7, "label\n\"", StringValue "value\000"),
      {|{"op":"set-extension-prop","id":7,"property":"label\n\"","value":"value\u0000"}|}
    ; RemoveExtensionProp (8, "x\\y"),
      {|{"op":"remove-extension-prop","id":8,"property":"x\\y"}|}
    ; InsertChild (9, 10, 0), {|{"op":"insert-child","parent":9,"child":10,"index":0}|}
    ; RemoveChild (11, 12), {|{"op":"remove-child","parent":11,"child":12}|}
    ; MoveChild (13, 14, 2), {|{"op":"move-child","parent":13,"child":14,"index":2}|}
    ] in
  List.iter (fun (op, expected) ->
    Alcotest.(check string) "operation bytes" expected (Lui_wire.encode_op op)) cases;
  let ops = List.map fst cases in
  let expected_ops = String.concat "," (List.map snd cases) in
  let batch = {generation=7;ops} in
  let expected = "{\"generation\":7,\"ops\":[" ^ expected_ops ^ "]}" in
  Alcotest.(check string) "operation list bytes" expected_ops (Lui_wire.encode_ops ops);
  Alcotest.(check string) "batch bytes" expected (Lui_wire.encode_batch batch);
  Alcotest.(check bool) "all operation variants decode unchanged" true
    (Lui_wire.decode_batch expected = batch);
  Alcotest.(check string) "empty operation list" "" (Lui_wire.encode_ops []);
  Alcotest.(check string) "empty batch" {|{"generation":0,"ops":[]}|}
    (Lui_wire.encode_batch {generation=0;ops=[]});
  let controls = String.init 32 Char.chr in
  let escaped = {|\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\u0008\t\n\u000b\u000c\r\u000e\u000f\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001a\u001b\u001c\u001d\u001e\u001f|} in
  Alcotest.(check string) "all JSON controls" escaped (Lui_wire.escape_json controls);
  Alcotest.(check string) "quoted controls" ("\"" ^ escaped ^ "\"") (Lui_wire.quoted controls);
  List.iter (fun (value, expected) ->
    Alcotest.(check string) "float representation" expected (Lui_wire.encode_value (FloatValue value)))
    [0.,"0.0"; -0.,"-0.0"; 1. +. epsilon_float,"1.0000000000000002";
     1e20,"1e+20"; Float.next_after 0. 1.,"4.9406564584124654e-324";
     Float.max_float,"1.7976931348623157e+308"];
  List.iter (fun value ->
    Alcotest.(check string) "full-width integer" (string_of_int value)
      (Lui_wire.encode_value (IntValue value))) [min_int;max_int]

let test_wire_nonfinite_all_entrypoints () =
  let open Lui_protocol in
  List.iter (fun value ->
    let op = SetProp (1, Opacity, FloatValue value) in
    List.iter (fun encode ->
      Alcotest.check_raises "non-finite value remains rejected"
        (Invalid_argument "float value is not finite") (fun () -> ignore (encode ())))
      [ (fun () -> Lui_wire.encode_value (FloatValue value))
      ; (fun () -> Lui_wire.encode_op op)
      ; (fun () -> Lui_wire.encode_ops [op])
      ; (fun () -> Lui_wire.encode_batch {generation=1;ops=[op]}) ])
    [nan;infinity;neg_infinity]

let test_wire_large_batch_allocation () =
  let open Lui_protocol in
  let value = StringValue (String.make 64 'x' ^ "\000\n你好") in
  let batch = {generation=1;ops=List.init 20000 (fun i -> SetProp (i+1, TextValue, value))} in
  let before = Gc.allocated_bytes () in
  let encoded = Lui_wire.encode_batch batch in
  let allocated = Gc.allocated_bytes () -. before in
  let output = String.length encoded in
  Printf.printf "wire batch: output=%d allocated=%.0f bytes\n%!" output allocated;
  (* Allow amortized Buffer growth, the returned copy, scalar formatting and
     fixed setup. Per-operation JSON strings and whole-batch intermediate
     strings exceed this output-proportional budget. No timing or GC policy is
     part of the assertion. *)
  Alcotest.(check bool) "large batch encoding has bounded temporary allocation" true
    (allocated <= float (8 * output + 131072));
  Alcotest.(check int) "all operations survive the native wire boundary" 20000
    (List.length (Lui_wire.decode_batch encoded).ops)

module Virtual_rows_acceptance = struct
(* Core acceptance for bounded row generation. Internal ranges are half-open. *)
open Lui_protocol

type row = { identity : int; text : string }
type action = Replace of row list | Edit of int * string

let rows count = List.init count (fun identity ->
  { identity; text = "row-" ^ string_of_int identity })

let reducer model = function
  | Replace next -> next
  | Edit (identity, text) -> List.map (fun row ->
      if row.identity = identity then { row with text } else row) model

let prop runtime node name =
  match Hashtbl.find_opt runtime.Lui_runtime.runtime_properties node with
  | None -> None
  | Some properties ->
    Property_map.bindings properties
    |> List.find_map (fun (property, value) ->
      if Lui_wire_schema.property_name property = name then Some value else None)

let int_prop runtime node name = match prop runtime node name with
  | Some (IntValue value) -> value
  | _ -> failwith ("Missing integer property: " ^ name)

let direct_rows runtime parent = Lui_runtime.children runtime parent

let row_by_text runtime parent text =
  direct_rows runtime parent |> List.find_opt (fun node ->
    prop runtime node "text" = Some (StringValue text))

type fixture = {
  app : (row list, action) Lui_app.reducer_app;
  list : int;
  batches : patch_batch list ref;
  mounts : int ref;
  disposals : int ref;
  fail_row : int option ref;
}

let fixture ?(host = WebHost) ?(count = 100_000) ?height
    ?(overscan = 2) ?(scroll_target = "") ?(resolver = true) ?on_visible_range () =
  let batches = ref [] in
  let mounts = ref 0 and disposals = ref 0 and fail_row = ref None in
  let operating_system = match host with
    | SwiftUIHost -> MacOS
    | KotlinHost -> AndroidOS
    | WebHost | GenericHost -> WebOS in
  let backend = { backend_profile = profile operating_system host;
    apply_batch = (fun batch -> batches := batch :: !batches; true) } in
  let view _context source send =
    Lui_elements.virtual_list ?height ~overscan ~item_extent:20.
      ~scroll_target ?on_visible_range
      [Lui_elements.virtual_rows
         ?scroll_key:(if resolver then Some (fun row -> string_of_int row.identity)
                     else None)
         ~source ~key:(fun row -> row.identity) ~cmp:Int.compare
         ~mount:(fun item_source ->
           Lui_elements.scoped (fun context ->
             let row = Signal.sample item_source in
             if !fail_row = Some row.identity then failwith "row constructor failed";
             incr mounts;
             Signal.on_dispose context.Lui_ui.ui_scope (fun () -> incr disposals);
             let text = Signal.own_signal context.Lui_ui.ui_scope
               (Signal.map (fun row -> row.text) item_source) in
             Lui_elements.text_field ~text_signal:text
               ~on_input:(fun text ->
                 ignore (send (Edit (row.identity, text)))) []))
         ()] in
  let app = Lui_app.create backend (rows count) reducer view in
  ignore (Lui_app.start app);
  ignore (Lui_app.flush app);
  let runtime = Lui_app.runtime app in
  let list = Hashtbl.fold (fun node kind found ->
    if kind = VirtualList then Some node else found) runtime.mounted_nodes None
    |> Option.get in
  { app; list; batches; mounts; disposals; fail_row }

let flush fixture = ignore (Lui_app.flush fixture.app)
let runtime fixture = Lui_app.runtime fixture.app
let dispose fixture = ignore (Lui_app.dispose fixture.app)
let generation fixture = int_prop (runtime fixture) fixture.list "virtual-generation"
let window ?pins ?generation:requested fixture first last =
  let epoch = Option.value requested ~default:(generation fixture) in
  ignore (Lui_app.dispatch_event fixture.app
    (VirtualWindow (fixture.list, epoch, first, last,
                    Option.value pins ~default:[])));
  flush fixture

let test_initial_tree_is_bounded_for_host host () =
    let fixture = fixture ~host ~height:100 () in
    Fun.protect (fun () ->
      let runtime = runtime fixture in
      Alcotest.(check int) "business data remains complete" 100_000
        (List.length (Lui_app.model fixture.app));
      Alcotest.(check bool)
        (Printf.sprintf "only initial viewport plus overscan constructed (%d rows)" !(fixture.mounts))
        true (!(fixture.mounts) <= 9 && !(fixture.mounts) > 0);
      Alcotest.(check bool) "logical UI nodes stay bounded" true
        (Lui_runtime.mounted_count runtime <= 12);
      Alcotest.(check bool) "event handlers stay bounded" true
        (Lui_runtime.handler_count runtime <= 15);
      Alcotest.(check int) "logical count is published" 100_000
        (int_prop runtime fixture.list "virtual-total-count");
      let bytes = List.fold_left (fun total batch ->
        total + String.length (Lui_wire.encode_batch batch)) 0 !(fixture.batches) in
      Alcotest.(check bool) "initial wire excludes offscreen rows" true (bytes < 32_768))
      ~finally:(fun () -> dispose fixture)

let test_initial_tree_is_bounded () =
  List.iter (fun host -> test_initial_tree_is_bounded_for_host host ()) [WebHost]

let test_unmeasured_bootstrap_is_bounded_for_host host () =
  let fixture = fixture ~host () in
  Fun.protect (fun () ->
    Alcotest.(check bool) "unknown viewport never constructs the dataset" true
      (!(fixture.mounts) > 0 && !(fixture.mounts) <= 5);
    window fixture 49_998 50_007;
    Alcotest.(check int) "host window materializes exact requested count" 9
      (List.length (direct_rows (runtime fixture) fixture.list));
    Alcotest.(check bool) "distant row exists" true
      (Option.is_some (row_by_text (runtime fixture) fixture.list "row-50000")))
    ~finally:(fun () -> dispose fixture)

let test_unmeasured_bootstrap_is_bounded () = test_unmeasured_bootstrap_is_bounded_for_host WebHost ()

let test_window_overlap_retains_identity_and_disposes_evictions_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let overlap = Option.get (row_by_text (runtime fixture) fixture.list "row-105") in
    let evicted = Option.get (row_by_text (runtime fixture) fixture.list "row-100") in
    let before = !(fixture.disposals) in
    window fixture 104 113;
    Alcotest.(check (option int)) "overlap preserves node identity" (Some overlap)
      (row_by_text (runtime fixture) fixture.list "row-105");
    Alcotest.(check bool) "evicted nodes leave retained tree" false
      (Lui_runtime.node_live (runtime fixture) evicted);
    Alcotest.(check int) "only evicted row scopes disposed" 4
      (!(fixture.disposals) - before);
    let mounts = !(fixture.mounts) in
    fixture.batches := [];
    window fixture 104 113;
    Alcotest.(check int) "duplicate window constructs nothing" mounts !(fixture.mounts);
    Alcotest.(check bool) "duplicate window emits no structural patches" false
      (List.exists (fun batch -> List.exists (function
        | CreateNode _ | DropNode _ | InsertChild _ | RemoveChild _ | MoveChild _ -> true
        | _ -> false) batch.ops) !(fixture.batches)))
    ~finally:(fun () -> dispose fixture)

let test_window_overlap_retains_identity_and_disposes_evictions () = test_window_overlap_retains_identity_and_disposes_evictions_for_host WebHost ()

let test_pins_follow_mounted_keys_across_source_reorder_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let focused = Option.get (row_by_text (runtime fixture) fixture.list "row-105") in
    window ~pins:[focused; focused] fixture 50_000 50_009;
    Alcotest.(check bool) "focused row survives distant scroll" true
      (Lui_runtime.node_live (runtime fixture) focused);
    let previous_generation = generation fixture in
    let source = Lui_app.model fixture.app in
    ignore (Lui_app.send fixture.app (Replace (List.rev source)));
    flush fixture;
    Alcotest.(check bool) "source increments generation" true
      (generation fixture > previous_generation);
    Alcotest.(check bool) "matched mounted keys survive source handshake" true
      (Lui_runtime.node_live (runtime fixture) focused);
    window ~pins:[focused] fixture 0 9;
    Alcotest.(check (option int)) "node pin follows key, not old source index"
      (Some focused) (row_by_text (runtime fixture) fixture.list "row-105");
    Alcotest.(check bool) "bounded request plus one pin" true
      (List.length (direct_rows (runtime fixture) fixture.list) <= 10);
    window fixture 0 9;
    Alcotest.(check bool) "releasing pin retires old row" false
      (Lui_runtime.node_live (runtime fixture) focused))
    ~finally:(fun () -> dispose fixture)

let test_pins_follow_mounted_keys_across_source_reorder () = test_pins_follow_mounted_keys_across_source_reorder_for_host WebHost ()

let test_stale_generation_and_deleted_pin_are_ignored_for_host host () =
  let fixture = fixture ~host ~count:200 ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let doomed = Option.get (row_by_text (runtime fixture) fixture.list "row-105") in
    let old_generation = generation fixture in
    ignore (Lui_app.send fixture.app (Replace (rows 10)));
    flush fixture;
    let mounts = !(fixture.mounts) in
    window ~generation:old_generation ~pins:[doomed] fixture 100 109;
    Alcotest.(check int) "stale request mounts nothing" mounts !(fixture.mounts);
    window ~pins:[doomed] fixture 0 9;
    Alcotest.(check bool) "deleted key cannot be resurrected by pin" false
      (Lui_runtime.node_live (runtime fixture) doomed);
    Alcotest.(check int) "count shrink is published" 10
      (int_prop (runtime fixture) fixture.list "virtual-total-count"))
    ~finally:(fun () -> dispose fixture)

let test_stale_generation_and_deleted_pin_are_ignored () = test_stale_generation_and_deleted_pin_are_ignored_for_host WebHost ()

let test_controlled_editor_survives_eviction_in_business_model_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let editor = Option.get (row_by_text (runtime fixture) fixture.list "row-105") in
    ignore (Lui_app.dispatch_event fixture.app (TextChanged (editor, "edited")));
    flush fixture;
    window fixture 500 509;
    Alcotest.(check bool) "editor evicted" false (Lui_runtime.node_live (runtime fixture) editor);
    window fixture 100 109;
    let remounted = Option.get (row_by_text (runtime fixture) fixture.list "edited") in
    Alcotest.(check bool) "new incarnation after eviction" true (remounted <> editor);
    Alcotest.(check bool) "retired incarnation cannot send an edit" false
      (Lui_app.dispatch_event fixture.app (TextChanged (editor, "stale")));
    flush fixture;
    Alcotest.(check bool) "model owns saved editor value" true
      (List.exists (fun row -> row.identity = 105 && row.text = "edited")
        (Lui_app.model fixture.app)))
    ~finally:(fun () -> dispose fixture)

let test_controlled_editor_survives_eviction_in_business_model () = test_controlled_editor_survives_eviction_in_business_model_for_host WebHost ()

let test_failed_window_mount_restores_rows_and_metadata_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let before = direct_rows (runtime fixture) fixture.list in
    let old_indices = prop (runtime fixture) fixture.list "virtual-indices" in
    let old_generation = generation fixture in
    fixture.fail_row := Some 503;
    Alcotest.check_raises "candidate mount rejects atomically"
      (Failure "row constructor failed") (fun () -> window fixture 500 509);
    Alcotest.(check (list int)) "previous node identities restored" before
      (direct_rows (runtime fixture) fixture.list);
    Alcotest.(check bool) "sparse indices restored" true
      (old_indices = prop (runtime fixture) fixture.list "virtual-indices");
    Alcotest.(check int) "source generation unchanged" old_generation (generation fixture);
    fixture.fail_row := None;
    window fixture 500 509;
    Alcotest.(check bool) "retry succeeds after failed constructor" true
      (Option.is_some (row_by_text (runtime fixture) fixture.list "row-503")))
    ~finally:(fun () -> dispose fixture)

let test_failed_window_mount_restores_rows_and_metadata () = test_failed_window_mount_restores_rows_and_metadata_for_host WebHost ()

let test_target_resolves_without_intermediate_mounts_for_host host () =
  let fixture = fixture ~host ~height:100 ~scroll_target:"99990" () in
  Fun.protect (fun () ->
    Alcotest.(check int) "business target converted to logical index" 99_990
      (int_prop (runtime fixture) fixture.list "virtual-scroll-index");
    Alcotest.(check bool) "target lookup does not materialize skipped rows" true
      (!(fixture.mounts) <= 18);
    window fixture 99_988 99_997;
    Alcotest.(check bool) "offscreen target constructed on host request" true
      (Option.is_some (row_by_text (runtime fixture) fixture.list "row-99990")))
    ~finally:(fun () -> dispose fixture)

let test_target_resolves_without_intermediate_mounts () = test_target_resolves_without_intermediate_mounts_for_host WebHost ()

let test_empty_clear_and_disposal_release_every_row_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  window fixture 100 109;
  ignore (Lui_app.send fixture.app (Replace [])); flush fixture;
  Alcotest.(check int) "empty source has no UI rows" 0
    (List.length (direct_rows (runtime fixture) fixture.list));
  Alcotest.(check int) "empty logical count" 0
    (int_prop (runtime fixture) fixture.list "virtual-total-count");
  window fixture 0 0;
  let runtime = runtime fixture in
  dispose fixture;
  Alcotest.(check int) "all constructed row scopes disposed" !(fixture.mounts)
    !(fixture.disposals);
  Alcotest.(check int) "all handlers removed" 0 (Lui_runtime.handler_count runtime);
  Alcotest.(check int) "all segments removed" 0 (Lui_runtime.dynamic_segment_count runtime)

let test_empty_clear_and_disposal_release_every_row () = test_empty_clear_and_disposal_release_every_row_for_host WebHost ()

let test_shared_retention_handoff () =
  let owner = Lui_virtual.create_owner () in
  let root_source = Lui_virtual.root_source owner ~key:"root" in
  Alcotest.(check bool) "same root key reuses the source" true
    (Lui_virtual.root_source owner ~key:"root" == root_source);
  (match Lui_virtual.root_source owner ~key:"second" with
   | exception Invalid_argument _ -> ()
   | _ -> Alcotest.fail "one owner must reject a distinct second root");
  let retention = Lui_virtual.retain root_source ~key:"80" in
  let other = Lui_virtual.retain root_source ~key:"80" in
  let absent = Lui_virtual.retain root_source ~key:"absent" in
  let status retained = Option.map Lui_virtual.receipt_status
    (Signal.sample (Lui_virtual.receipt retained)) in
  Alcotest.(check bool) "an unpublished root has no missing verdict" true (status absent = None);
  let backend = {backend_profile = profile MacOS SwiftUIHost; apply_batch = (fun _ -> true)} in
  let view _context source _send =
    let open Lui_elements in
    scroll ~virtual_owner:owner [
      virtual_list ~viewport:root_source ~height:20 ~overscan:0 [
        virtual_rows ~source ~key:(fun row -> row.identity, row.text) ~cmp:Stdlib.compare
          ~scroll_key:(fun row -> string_of_int row.identity)
          ~mount:(fun row -> column [text_field ~text:(Signal.sample row).text []]) ()]] in
  let app = Lui_app.create ~virtual_capabilities:[Lui_virtual.Shared_viewport_retention_v1]
    backend (rows 100) reducer view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app);
    let runtime = Lui_app.runtime app in
    let flush () = ignore (Lui_app.flush app) in
    let bound source = Option.get (Signal.sample (Lui_virtual.binding source)) in
    let owner_node () = int_prop runtime (bound root_source).node "virtual-owner-node" in
    let row source key =
      let node = (bound source).node in
      let keys = match prop runtime node "virtual-row-keys" with
        | Some (StringValue text) -> Yojson.Basic.Util.(to_list (Yojson.Basic.from_string text) |> List.map to_string)
        | _ -> failwith "missing semantic keys" in
      List.assoc_opt key (List.combine keys (direct_rows runtime node)) in
    let window source pins =
      let node = (bound source).node in
      ignore (Lui_app.dispatch_event app
        (VirtualWindow (node, int_prop runtime node "virtual-generation", 0, 1, pins))) in
    let check_retained () =
      Alcotest.(check bool) "cold row remains mounted" true (Option.is_some (row root_source "80")) in
    let envelope status proof =
      let row_json source key =
        let node = (bound source).node in
        Printf.sprintf "{\"source\":%d,\"generation\":%d,\"row\":%d,\"incarnation\":1}"
          node (int_prop runtime node "virtual-generation") (Option.get (row source key)) in
      Printf.sprintf "{\"version\":1,\"status\":\"%s\",\"owner\":%d,\"epoch\":%d,\"ticket\":%d,\"proof\":%d,\"rows\":[%s],\"geometry\":1,\"pins\":1,\"requirements\":[\"attached\",\"focus\"]}"
        status (owner_node ()) (int_prop runtime (owner_node ()) "virtual-viewport-epoch")
        (Lui_virtual.ticket retention) proof (row_json root_source "80") in
    let deliver text =
      ignore (Lui_app.dispatch_event app
        (VirtualRetention (owner_node (), Lui_virtual.ticket retention, text)));
      flush () in
    flush ();
    Alcotest.(check bool) "authoritative snapshot reports initially absent target" true
      (status absent = Some Lui_virtual.Missing_target);
    let late_absent = Lui_virtual.retain root_source ~key:"also absent" in
    Alcotest.(check bool) "retaining after publication reports missing immediately" true
      (status late_absent = Some Lui_virtual.Missing_target);
    let removed = Lui_virtual.retain root_source ~key:"50" in
    let previous_generation = int_prop runtime (bound root_source).node "virtual-generation" in
    let missing_calls = ref 0 in
    let missing_observer = Signal.subscribe ~emit_initial:false (Lui_virtual.receipt removed)
      (function Some receipt when Lui_virtual.receipt_status receipt = Lui_virtual.Missing_target ->
        incr missing_calls; Lui_virtual.cancel_retention removed | _ -> ()) in
    ignore (Lui_app.send app (Replace (List.filter
      (fun row -> row.identity <> 50 && row.identity <> 91) (Lui_app.model app)))); flush ();
    Signal.dispose_subscription missing_observer;
    Alcotest.(check int) "missing observer receives the committed refusal once" 1 !missing_calls;
    Alcotest.(check bool) "missing observer cancels against the committed generation" true
      (status removed = None &&
       int_prop runtime (bound root_source).node "virtual-generation" > previous_generation);
    Alcotest.(check int) "observer cannot restore the previous dataset" 98
      (int_prop runtime (bound root_source).node "virtual-total-count");
    ignore (Lui_app.dispatch_event app (VirtualWindow
      ((bound root_source).node, int_prop runtime (bound root_source).node "virtual-generation", 10, 11, [])));
    flush ();
    Alcotest.(check bool) "current native window still works after observer cancellation" true
      (Option.is_some (row root_source "10") && Option.is_none (row root_source "0"));
    List.iter Lui_virtual.cancel_retention [absent; late_absent; removed];
    check_retained ();
    window root_source []; flush (); check_retained ();
    let pin_retained = Lui_virtual.retain root_source ~key:"60" in
    flush ();
    let native_pin = Option.get (row root_source "60") in
    window root_source [native_pin]; flush ();
    Lui_virtual.cancel_retention pin_retained; flush ();
    Alcotest.(check bool) "native pin alone survives cold cancellation" true
      (row root_source "60" = Some native_pin);
    List.iter (fun key ->
      let temporary = Lui_virtual.retain root_source ~key in
      flush ();
      Alcotest.(check bool) "offscreen cold row mounts without window feedback" true
        (Option.is_some (row root_source key));
      Lui_virtual.cancel_retention temporary;
      flush ();
      Alcotest.(check bool) "cancelled row unmounts without another window" true
        (Option.is_none (row root_source key));
      Alcotest.(check bool) "another ticket and native pin keep their row" true
        (Option.is_some (row root_source "80") && row root_source "60" = Some native_pin))
      ["70"; "71"; "72"];
    let pinned = Lui_virtual.retain root_source ~key:"80" in
    Lui_virtual.cancel_retention pinned; flush (); check_retained ();
    Lui_virtual.cancel_retention other;
    window root_source []; flush (); check_retained ();
    let old_release = envelope "released" 1 in
    let focused = envelope "focused" 1 in
    let fields = Yojson.Basic.Util.to_assoc (Yojson.Basic.from_string focused) in
    let proof_rows = Yojson.Basic.Util.to_list (List.assoc "rows" fields) in
    List.iter (fun rows ->
      let malformed = Yojson.Basic.to_string
        (`Assoc (("rows", `List rows) :: List.remove_assoc "rows" fields)) in
      (match deliver malformed with
       | exception Invalid_argument _ -> ()
       | _ -> Alcotest.fail "a flat receipt must reject zero or multiple row proofs");
      Alcotest.(check bool) "malformed proof cannot acknowledge a cold ticket" true
        (status retention = None);
      check_retained ()) [[]; proof_rows @ proof_rows];
    deliver focused;
    let proof = Option.get (Signal.sample (Lui_virtual.receipt retention)) in
    Alcotest.(check bool) "valid receipt requests transfer" true
      (Lui_virtual.request_release retention proof = Ok ());
    window root_source []; flush (); check_retained ();
    let stale_retained = Lui_virtual.retain root_source ~key:"40" in
    flush ();
    let node = (bound root_source).node in
    let focused = Printf.sprintf
      "{\"version\":1,\"status\":\"focused\",\"owner\":%d,\"epoch\":%d,\"ticket\":%d,\"proof\":1,\"rows\":[{\"source\":%d,\"generation\":%d,\"row\":%d,\"incarnation\":1}],\"geometry\":1,\"pins\":1,\"requirements\":[\"attached\",\"focus\"]}"
      (owner_node ()) (int_prop runtime (owner_node ()) "virtual-viewport-epoch")
      (Lui_virtual.ticket stale_retained) node (int_prop runtime node "virtual-generation")
      (Option.get (row root_source "40")) in
    ignore (Lui_app.dispatch_event app (VirtualRetention
      (owner_node (), Lui_virtual.ticket stale_retained, focused))); flush ();
    Alcotest.(check bool) "observer starts with an accepted native proof" true
      (status stale_retained = Some Lui_virtual.Focused);
    let stale_observer = Signal.subscribe ~emit_initial:false (Lui_virtual.receipt stale_retained)
      (function Some receipt when Lui_virtual.receipt_status receipt = Lui_virtual.Stale ->
        Lui_virtual.cancel_retention stale_retained | _ -> ()) in
    let previous_generation = int_prop runtime node "virtual-generation" in
    ignore (Lui_app.send app (Replace (List.rev (Lui_app.model app)))); flush ();
    Signal.dispose_subscription stale_observer;
    Alcotest.(check bool) "stale observer cannot restore an old source generation" true
      (status stale_retained = None && int_prop runtime node "virtual-generation" > previous_generation);
    ignore (Lui_app.dispatch_event app (VirtualWindow
      (node, int_prop runtime node "virtual-generation", 0, 1, []))); flush ();
    Alcotest.(check bool) "current native window still works after stale cancellation" true
      (Option.is_some (row root_source "99") && Option.is_none (row root_source "0"));
    Alcotest.(check bool) "source publication revokes the observable native proof" true
      (status retention = Some Lui_virtual.Stale);
    Alcotest.(check bool) "source revocation clears pending native release" true
      (prop runtime (owner_node ()) "virtual-retention-releases" = Some (StringValue "[]"));
    deliver old_release; window root_source []; flush (); check_retained ();
    Alcotest.(check bool) "publication invalidates previous proof" true
      (Lui_virtual.request_release retention proof = Error Lui_virtual.Stale_receipt);
    (* A render-key change recreates the retained row. Its old native receipt
       must not release the new incarnation. *)
    ignore (Lui_app.send app (Edit (80, "new incarnation"))); flush ();
    deliver old_release; window root_source []; flush (); check_retained ();
    deliver (envelope "focused" 2);
    let proof = Option.get (Signal.sample (Lui_virtual.receipt retention)) in
    Alcotest.(check bool) "new incarnation obtains fresh proof" true
      (Lui_virtual.request_release retention proof = Ok ());
    let root_pin = Option.get (row root_source "80") in
    window root_source [root_pin];
    deliver (envelope "released" 2); flush ();
    Alcotest.(check bool) "handoff publishes released receipt" true
      (Option.map Lui_virtual.receipt_status (Signal.sample (Lui_virtual.receipt retention))
       = Some Lui_virtual.Released);
    let unrelated = Lui_virtual.retain root_source ~key:"70" in
    Lui_virtual.cancel_retention unrelated; flush ();
    Alcotest.(check bool) "adopted native rows survive unrelated cancellation" true
      (row root_source "80" = Some root_pin);
    window root_source []; flush ();
    Alcotest.(check bool) "physical unpin permits eviction after release" true
      (Option.is_none (row root_source "80")))
    ~finally:(fun () -> ignore (Lui_app.dispose app); Lui_virtual.dispose_owner owner);
  (* Exercise the same lifetime invariant through the switch used by reactive
     branches, including canonical native-id reuse and candidate rollback. *)
  List.iter (fun mode ->
    let owner_a = Lui_virtual.create_owner () in
    let owner_b = if mode = `Distinct then Lui_virtual.create_owner () else owner_a in
    let source_a = Lui_virtual.root_source owner_a ~key:"rows" in
    let source_b = Lui_virtual.root_source owner_b ~key:"rows" in
    let retained_a = Lui_virtual.retain source_a ~key:"80" in
    let retained_b = if mode = `Distinct then Lui_virtual.retain source_b ~key:"80" else retained_a in
    let handles selector = if selector mod 2 = 0 then owner_a, source_a, retained_a
      else owner_b, source_b, retained_b in
    let nested_owner = Lui_virtual.create_owner () in
    let nested_source = Lui_virtual.root_source nested_owner ~key:"nested" in
    let mounted_owner = ref 0 and mounted_source = ref 0 in
    let reject_retirement = ref false in
    let view context selector _send =
      let open Lui_elements in
      let items = Signal.constant context.Lui_ui.ui_scheduler (rows 100) in
      let missing_items = Signal.constant context.Lui_ui.ui_scheduler
        (List.filter (fun row -> row.identity <> 80) (rows 100)) in
      let shared_list selector source = capture_node mounted_source
        (virtual_list ~viewport:source ~height:20 ~overscan:0 [
          virtual_rows ~source:(if selector >= 3 then missing_items else items)
            ~key:(fun row -> row.identity) ~cmp:Int.compare
            ~scroll_key:(fun row -> string_of_int row.identity)
            ~mount:(fun row ->
              column [text_field ~text:(Signal.sample row).text [];
                (if (Signal.sample row).identity = 0 then
                   match selector with
                   | 4 -> virtual_list []
                   | 5 -> scroll ~virtual_owner:nested_owner []
                   | 6 -> scroll ~virtual_owner:nested_owner [
                       virtual_list ~viewport:nested_source []]
                   | _ -> column []
                 else column [])]) ()]) in
      let lists selector source =
        if selector = 7 then column [shared_list selector source; shared_list selector source]
        else if selector = 8 then virtual_list [shared_list selector source]
        else if selector = 9 then column [shared_list selector source;
          scroll ~virtual_owner:nested_owner []]
        else shared_list selector source in
      let branch make = dynamic (fun context parent ->
        Lui_dynamic.switch context parent selector Int.equal (fun context value ->
          if value = 3 then Signal.on_mount context.Lui_ui.ui_scope
            (fun () -> failwith "shared candidate rejected");
          Signal.on_dispose context.Lui_ui.ui_scope (fun () ->
            if value = 0 && !reject_retirement then failwith "shared retirement failed");
          Lui_elements.mount context (make value))) in
      column [if mode = `Source_only then
        capture_node mounted_owner (scroll ~virtual_owner:owner_a [
          branch (fun value -> lists value source_a)])
        else branch (fun value ->
          let owner, source, _ = handles value in
          capture_node mounted_owner (scroll ~virtual_owner:owner [lists value source]))] in
    let app = Lui_app.create ~virtual_capabilities:[Lui_virtual.Shared_viewport_retention_v1]
      backend 0 (fun _ value -> value) view in
    Fun.protect (fun () ->
      ignore (Lui_app.start app);
      let runtime = Lui_app.runtime app in
      let flush () = ignore (Lui_app.flush app) in
      let proof_serial = ref 0 and proof_epoch = ref 0 in
      let check selector =
        let owner, source, retained = handles selector in
        let binding = Option.get (Signal.sample (Lui_virtual.binding source)) in
        let owner_node = int_prop runtime binding.node "virtual-owner-node" in
        Alcotest.(check int) "source binding is the reused native id"
          (Lui_runtime.canonical_node runtime !mounted_source) binding.node;
        Alcotest.(check int) "owner property is the reused native id"
          (Lui_runtime.canonical_node runtime !mounted_owner) owner_node;
        Alcotest.(check bool) "source registry follows canonical ids" true
          (Option.fold ~none:false ~some:(fun current -> current == source)
            (Hashtbl.find_opt runtime.Lui_runtime.runtime_virtual_sources binding.node));
        Alcotest.(check bool) "owner registry follows canonical ids" true
          (Option.fold ~none:false ~some:(fun current -> current == owner)
            (Hashtbl.find_opt runtime.Lui_runtime.runtime_virtual_owners owner_node));
        Alcotest.(check int) "source registry stays bounded" 1
          (Hashtbl.length runtime.Lui_runtime.runtime_virtual_sources);
        let keys = match prop runtime binding.node "virtual-row-keys" with
          | Some (StringValue text) -> Yojson.Basic.Util.(to_list (Yojson.Basic.from_string text) |> List.map to_string)
          | _ -> failwith "missing switched semantic keys" in
        let row = List.assoc "80" (List.combine keys (direct_rows runtime binding.node)) in
        let epoch = int_prop runtime owner_node "virtual-viewport-epoch" in
        if epoch <> !proof_epoch then begin proof_serial := 0; proof_epoch := epoch end;
        incr proof_serial;
        let envelope = Printf.sprintf
          "{\"version\":1,\"status\":\"focused\",\"owner\":%d,\"epoch\":%d,\"ticket\":%d,\"proof\":%d,\"rows\":[{\"source\":%d,\"generation\":%d,\"row\":%d,\"incarnation\":1}],\"geometry\":1,\"pins\":1,\"requirements\":[\"attached\",\"focus\"]}"
          owner_node epoch
          (Lui_virtual.ticket retained) !proof_serial binding.node
          (int_prop runtime binding.node "virtual-generation") row in
        ignore (Lui_app.dispatch_event app (VirtualRetention (owner_node, Lui_virtual.ticket retained, envelope)));
        flush ();
        let proof = Option.get (Signal.sample (Lui_virtual.receipt retained)) in
        Alcotest.(check bool) "native canonical row ids satisfy the proof" true
          (Lui_virtual.request_release retained proof = Ok ());
        binding, proof, envelope in
      ignore (check 0);
      List.iter (fun selector -> ignore (Lui_app.send app selector); flush (); ignore (check selector)) [1; 0; 1; 0];
      let before = Option.get (Signal.sample (Lui_virtual.binding source_a)) in
      let proof = Option.get (Signal.sample (Lui_virtual.receipt retained_a)) in
      let refusals = ref 0 in
      let observers = List.map (fun retained -> Signal.subscribe ~emit_initial:false
        (Lui_virtual.receipt retained) (function
          | Some receipt when List.mem (Lui_virtual.receipt_status receipt)
              [Lui_virtual.Missing_target; Lui_virtual.Stale] -> incr refusals
          | _ -> ())) (if retained_a == retained_b then [retained_a] else [retained_a; retained_b]) in
      List.iter (fun selector ->
      ignore (Lui_app.send app selector);
      (match flush () with
       | exception Failure message when selector = 3 && message = "shared candidate rejected" -> ()
       | exception Invalid_argument _ when selector > 3 -> ()
       | _ -> Alcotest.fail "invalid shared candidate should fail");
      Alcotest.(check int)
        (Printf.sprintf "rejected candidate %d publishes no missing or stale receipts" selector)
        0 !refusals;
      Alcotest.(check bool) "rollback restores the previous source lease" true
        (Signal.sample (Lui_virtual.binding source_a) = Some before);
      Alcotest.(check bool) "rollback preserves the previous pending proof" true
        (Lui_virtual.request_release retained_a proof = Ok ());
      let after_rollback = Lui_virtual.retain source_a ~key:"80" in
      Alcotest.(check bool) "rollback restores the authoritative key snapshot" true
        (Signal.sample (Lui_virtual.receipt after_rollback) = None);
      Lui_virtual.cancel_retention after_rollback;
      Alcotest.(check bool) "rejected nested source leaves no binding" true
        (Signal.sample (Lui_virtual.binding nested_source) = None))
        [3; 4; 5; 6; 7; 8; 9];
      List.iter Signal.dispose_subscription observers;
      reject_retirement := true;
      ignore (Lui_app.send app 2);
      (match flush () with
       | exception Failure message when message = "shared retirement failed" -> ()
       | _ -> Alcotest.fail "retirement should fail after commit");
      Alcotest.(check bool) "committed proof revocation survives retirement failure" true
        (status retained_a = Some Lui_virtual.Stale);
      flush ();
      let binding, _, envelope = check 2 in
      let owner_node = int_prop runtime binding.node "virtual-owner-node" in
      let released = match Yojson.Basic.from_string envelope with
        | `Assoc fields -> Yojson.Basic.to_string (`Assoc
            (List.map (fun (key, value) -> key, if key = "status" then `String "released" else value) fields))
        | _ -> failwith "invalid test receipt" in
      ignore (Lui_app.dispatch_event app
        (VirtualRetention (owner_node, Lui_virtual.ticket retained_a, released)));
      flush ();
      let cold_index () = match prop runtime binding.node "virtual-indices" with
        | Some (StringValue text) -> List.mem 80 (Option.get (virtual_indices_of_string text))
        | _ -> false in
      Alcotest.(check bool) "canonical row pins survive cold-key release" true (cold_index ());
      ignore (Lui_app.dispatch_event app (VirtualWindow
        (binding.node, int_prop runtime binding.node "virtual-generation", 0, 1, [])));
      flush ();
      Alcotest.(check bool) "canonical row unpins after release" false (cold_index ()))
      ~finally:(fun () -> ignore (Lui_app.dispose app);
        Lui_virtual.dispose_owner owner_a; Lui_virtual.dispose_owner owner_b;
        Lui_virtual.dispose_owner nested_owner))
    [`Same; `Source_only; `Distinct]

let tests = [
  "flat cold retention uses proof-backed two-phase handoff", test_shared_retention_handoff;
  "100k rows retain bounded UI tree and wire", test_initial_tree_is_bounded;
  "unknown height bootstraps bounded rows", test_unmeasured_bootstrap_is_bounded;
  "overlap retains identity and evictions dispose", test_window_overlap_retains_identity_and_disposes_evictions;
  "node pins follow keys through source reorder", test_pins_follow_mounted_keys_across_source_reorder;
  "stale requests and deleted pins cannot resurrect rows", test_stale_generation_and_deleted_pin_are_ignored;
  "controlled editing persists in model across eviction", test_controlled_editor_survives_eviction_in_business_model;
  "failed row mount rolls back window and metadata", test_failed_window_mount_restores_rows_and_metadata;
  "offscreen targets resolve without intermediate rows", test_target_resolves_without_intermediate_mounts;
  "clear and disposal release owned resources", test_empty_clear_and_disposal_release_every_row;
]

let invalid label run =
  let raised = try run (); false with Invalid_argument _ -> true in
  Alcotest.(check bool) label true raised

let test_virtual_rows_requires_exclusive_virtual_list_parent () =
  let check children =
    let backend = { backend_profile = profile WebOS WebHost;
                    apply_batch = (fun _ -> true) } in
    let view _context source _send =
      let structural () = Lui_elements.virtual_rows ~source
        ~key:(fun row -> row.identity) ~cmp:Int.compare
        ~mount:(fun source ->
          Lui_elements.text ~value:(Signal.sample source).text []) () in
      children structural in
    invalid "invalid ownership rejects mount" (fun () ->
      let app = Lui_app.create backend (rows 10) reducer view in
      ignore (Lui_app.start app); ignore (Lui_app.dispose app))
  in
  check (fun structural -> Lui_elements.column [structural ()]);
  check (fun structural -> Lui_elements.virtual_list
    [structural (); Lui_elements.text ~value:"sibling" []]);
  check (fun structural -> Lui_elements.virtual_list
    [Lui_elements.text ~value:"sibling" []; structural ()]);
  check (fun structural -> Lui_elements.virtual_list [structural (); structural ()]);
  check (fun structural -> structural ())

let test_duplicate_business_keys_are_checked_offscreen () =
  let fixture = fixture ~resolver:false ~count:20 ~height:100 () in
  Fun.protect (fun () ->
    let old_generation = generation fixture in
    let next = rows 1000 @ [{ identity = 999; text = "duplicate-offscreen" }] in
    ignore (Lui_app.send fixture.app (Replace next)); flush fixture;
    Alcotest.(check bool) "duplicate source advances epoch" true
      (generation fixture > old_generation);
    window fixture 999 1001;
    let mounted = direct_rows (runtime fixture) fixture.list in
    Alcotest.(check int) "both duplicate occurrences mount" 2 (List.length mounted);
    Alcotest.(check bool) "duplicates have distinct nodes" true
      (List.nth mounted 0 <> List.nth mounted 1))
    ~finally:(fun () -> dispose fixture)

let test_invalid_window_is_rejected_without_mutation () =
  let fixture = fixture ~count:20 ~height:100 () in
  Fun.protect (fun () ->
    let before = direct_rows (runtime fixture) fixture.list in
    List.iter (fun (first,last) ->
      invalid "malformed window rejected" (fun () -> window fixture first last);
      Alcotest.(check (list int)) "malformed range cannot replace rows"
        before (direct_rows (runtime fixture) fixture.list))
      [(-1, 5); (9, 2)];
    window fixture 18 30;
    Alcotest.(check int) "valid request clamps at current count" 2
      (List.length (direct_rows (runtime fixture) fixture.list));
    window fixture 100 110;
    Alcotest.(check int) "request after end contains no rows" 0
      (List.length (direct_rows (runtime fixture) fixture.list)))
    ~finally:(fun () -> dispose fixture)

let test_source_handshake_remains_bounded_before_host_acknowledgement_for_host host () =
  let fixture = fixture ~host ~height:100 () in
  Fun.protect (fun () ->
    window fixture 50_000 50_009;
    let retained = Option.get (row_by_text (runtime fixture) fixture.list "row-50004") in
    let source = Lui_app.model fixture.app in
    ignore (Lui_app.send fixture.app (Replace ({ identity = -1; text = "inserted" } :: source)));
    flush fixture;
    Alcotest.(check bool) "old mounted identity retained while host observes source epoch"
      true (Lui_runtime.node_live (runtime fixture) retained);
    Alcotest.(check bool) "old window union bootstrap remains bounded" true
      (List.length (direct_rows (runtime fixture) fixture.list) <= 18);
    window fixture 50_001 50_010;
    Alcotest.(check (option int)) "inserted source index preserves overlapping key"
      (Some retained) (row_by_text (runtime fixture) fixture.list "row-50004");
    Alcotest.(check int) "handshake settles to requested row count" 9
      (List.length (direct_rows (runtime fixture) fixture.list)))
    ~finally:(fun () -> dispose fixture)

let test_source_handshake_remains_bounded_before_host_acknowledgement () = test_source_handshake_remains_bounded_before_host_acknowledgement_for_host WebHost ()

let test_legacy_hosts_keep_eager_compatibility () =
  let fixture = fixture ~host:GenericHost ~count:20 ~height:100 () in
  Fun.protect (fun () ->
    Alcotest.(check int) "legacy host still receives eager children" 20
      (List.length (direct_rows (runtime fixture) fixture.list));
    Alcotest.(check int) "legacy host constructs every supplied row" 20 !(fixture.mounts);
    Alcotest.(check bool) "lazy wire fields never reach unsupported host" true
      (prop (runtime fixture) fixture.list "virtual-total-count" = None))
    ~finally:(fun () -> dispose fixture)

let test_missing_scroll_resolver_is_explicit () =
  invalid "lazy offscreen target requires source resolver" (fun () ->
    let fixture = fixture ~height:100 ~scroll_target:"99990" ~resolver:false () in
    dispose fixture)

let test_comparator_identity_accepts_function_valued_items () =
  let count = ref 0 in
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let key item = fst item in
  let view _context source _send = Lui_elements.virtual_list ~height:100 ~item_extent:20.
    [Lui_elements.virtual_rows ~source ~key ~cmp:(fun left right ->
       String.compare (String.lowercase_ascii left) (String.lowercase_ascii right))
       ~mount:(fun item ->
         incr count;
         Lui_elements.text ~value:(fst (Signal.sample item)) []) ()] in
  let app = Lui_app.create backend ["alpha", (fun () -> 1)] (fun _ next -> next) view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let node = Hashtbl.fold (fun node kind found ->
      if kind = Text then Some node else found) runtime.mounted_nodes None |> Option.get in
    ignore (Lui_app.send app ["ALPHA", (fun () -> 2)]); ignore (Lui_app.flush app);
    Alcotest.(check int) "comparator-equal key does not remount" 1 !count;
    Alcotest.(check bool) "closure-valued item does not use structural equality" true
      (Lui_runtime.node_live runtime node))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let tests = tests @ [
  "virtual_rows requires exclusive virtual-list ownership", test_virtual_rows_requires_exclusive_virtual_list_parent;
  "offscreen duplicate business keys mount deterministically", test_duplicate_business_keys_are_checked_offscreen;
  "malformed ranges reject and valid ranges clamp", test_invalid_window_is_rejected_without_mutation;
  "source handshake remains bounded before host acknowledgement", test_source_handshake_remains_bounded_before_host_acknowledgement;
  "legacy hosts keep eager compatibility", test_legacy_hosts_keep_eager_compatibility;
  "offscreen targets require explicit resolver", test_missing_scroll_resolver_is_explicit;
  "generic comparator keys support function-valued items", test_comparator_identity_accepts_function_valued_items;
]

let test_extension_roots_need_no_wrapper_or_foreign_properties () =
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "virtual-test-row"
       [profile WebOS WebHost] false [] [] []);
  Lui_extension.freeze registry;
  let view _context source _send =
    Lui_elements.virtual_list ~height:100 ~item_extent:20. ~overscan:2
      [Lui_elements.virtual_rows ~source ~key:(fun row -> row.identity)
         ~cmp:Int.compare ~mount:(fun _source ->
           Lui_elements.custom (fun context parent ->
             let node = Lui_ui.extension context "virtual-test-row" in
             Option.iter (fun parent -> Lui_ui.append context parent node) parent;
             node)) ()] in
  let app = Lui_app.create_with_extensions backend registry (rows 100_000) reducer view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let list = Hashtbl.fold (fun node kind found ->
      if kind = VirtualList then Some node else found) runtime.mounted_nodes None
      |> Option.get in
    let epoch = int_prop runtime list "virtual-generation" in
    ignore (Lui_app.dispatch_event app (VirtualWindow (list, epoch, 100, 103, [])));
    ignore (Lui_app.flush app);
    let children = direct_rows runtime list in
    Alcotest.(check int) "extension roots remain direct rows" 3 (List.length children);
    Alcotest.(check bool) "no wrapper changes layout or marker semantics" true
      (List.for_all (Hashtbl.mem runtime.runtime_extension_nodes) children);
    Alcotest.(check bool) "sparse indices parallel the bounded direct row sequence" true
      (prop runtime list "virtual-indices" = Some (StringValue "[100,101,102]")))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let test_foreign_and_dead_pin_nodes_are_not_materialization_requests () =
  let fixture = fixture ~height:100 () in
  Fun.protect (fun () ->
    window fixture 100 109;
    let dead = Option.get (row_by_text (runtime fixture) fixture.list "row-105") in
    window fixture 500 509;
    window ~pins:[fixture.list; dead; 999_999; dead] fixture 700 709;
    Alcotest.(check int) "only live direct row IDs may add pins" 9
      (List.length (direct_rows (runtime fixture) fixture.list));
    Alcotest.(check bool) "dead row key was not resurrected" false
      (Lui_runtime.node_live (runtime fixture) dead))
    ~finally:(fun () -> dispose fixture)

let test_original_eager_constructor_keeps_all_logical_rows () =
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let view _context source _send = Lui_elements.virtual_list ~height:100 ~item_extent:20.
    [Lui_elements.keyed ~source ~key:(fun row -> row.identity) ~cmp:Int.compare
       ~mount:(fun item -> Lui_elements.text ~value:(Signal.sample item).text [])] in
  let app = Lui_app.create backend (rows 100) reducer view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let list = Hashtbl.fold (fun node kind found ->
      if kind = VirtualList then Some node else found) runtime.mounted_nodes None
      |> Option.get in
    Alcotest.(check int) "existing eager keyed mode keeps full logical children" 100
      (List.length (direct_rows runtime list));
    Alcotest.(check bool) "existing eager list is not reclassified as lazy source" true
      (prop runtime list "virtual-total-count" = None))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let test_changed_scroll_target_requires_resolver () =
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let view context source _send =
    let target = Signal.own_signal context.Lui_ui.ui_scope
      (Signal.map (fun enabled -> if enabled then "99" else "") source) in
    let items = Signal.own_signal context.Lui_ui.ui_scope
      (Signal.map (fun _ -> rows 100) source) in
    Lui_elements.virtual_list ~height:100 ~item_extent:20. ~scroll_target_signal:target
      [Lui_elements.virtual_rows ~source:items ~key:(fun row -> row.identity)
         ~cmp:Int.compare ~mount:(fun item ->
           Lui_elements.text ~value:(Signal.sample item).text []) ()] in
  let app = Lui_app.create backend false (fun _ enabled -> enabled) view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    invalid "later scroll target cannot silently become unsupported" (fun () ->
      ignore (Lui_app.send app true); ignore (Lui_app.flush app)))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let tests = tests @ [
  "extension row roots preserve direct-child semantics", test_extension_roots_need_no_wrapper_or_foreign_properties;
  "dead and foreign node pins cannot mount rows", test_foreign_and_dead_pin_nodes_are_not_materialization_requests;
  "original virtual_list keyed constructor remains eager", test_original_eager_constructor_keeps_all_logical_rows;
  "later scroll target requires explicit source resolver", test_changed_scroll_target_requires_resolver;
]

let test_protocol_virtual_metadata_and_internal_event_contract () =
  let properties = [VirtualTotalCount; VirtualGeneration; VirtualIndices; VirtualScrollIndex] in
  List.iter (fun property ->
    Alcotest.(check bool) "virtual list accepts source metadata" true
      (property_supported VirtualList property);
    List.iter (fun kind ->
      Alcotest.(check bool) "source metadata rejected on ordinary components" false
        (property_supported kind property)) [Column; ListContainer; Text; TextField]) properties;
  List.iter (fun (property, value) ->
    Alcotest.(check bool) "valid virtual source scalar accepted" true
      (property_value_supported_for_kind VirtualList property value))
    [VirtualTotalCount, IntValue 0; VirtualTotalCount, IntValue 100_000;
     VirtualGeneration, IntValue 1; VirtualIndices, StringValue "[]";
     VirtualIndices, StringValue "[0,2,99999]";
     VirtualScrollIndex, IntValue (-1); VirtualScrollIndex, IntValue 0];
  List.iter (fun (property, value) ->
    Alcotest.(check bool) "malformed source scalar rejected" false
      (property_value_supported_for_kind VirtualList property value))
    [VirtualTotalCount, IntValue (-1); VirtualTotalCount, FloatValue 1.;
     VirtualGeneration, IntValue 0; VirtualGeneration, IntValue (-1);
     VirtualScrollIndex, IntValue (-2); VirtualIndices, StringValue "[1,1]";
     VirtualIndices, StringValue "[2,1]"; VirtualIndices, StringValue "[-1]";
     VirtualIndices, StringValue "[1.0]"; VirtualIndices, StringValue "[true]";
     VirtualIndices, StringValue "[0, 1]"; VirtualIndices, StringValue "[01]";
     VirtualIndices, StringValue "[0,]"; VirtualIndices, StringValue "{}";
     VirtualIndices, StringValue "[0] trailing"];
  Alcotest.(check bool) "internal window routes on virtual list" true
    (event_supported VirtualList (VirtualWindow (0, 1, 0, 2, [])));
  List.iter (fun kind ->
    Alcotest.(check bool) "internal window rejected on other components" false
      (event_supported kind (VirtualWindow (0, 1, 0, 2, []))))
    [Column; ListContainer; Text; TextField]

let test_protocol_refreshable_list_contract () =
  Alcotest.(check bool) "change routes on refreshable lists" true
    (event_supported ListContainer (Change 0));
  Alcotest.(check bool) "change remains off virtual lists" false
    (event_supported VirtualList (Change 0));
  Alcotest.(check bool) "completion token admitted on lists" true
    (property_supported ListContainer RefreshCompletion);
  Alcotest.(check bool) "completion token rejected off virtual lists" false
    (property_supported VirtualList RefreshCompletion);
  Alcotest.(check bool) "nonnegative completion token accepted" true
    (property_value_supported RefreshCompletion (IntValue 0));
  Alcotest.(check bool) "negative completion token rejected" false
    (property_value_supported RefreshCompletion (IntValue (-1)))

let tests = tests @ [
  "virtual source scalar and internal routing contract", test_protocol_virtual_metadata_and_internal_event_contract;
  "refreshable list protocol contract", test_protocol_refreshable_list_contract;
]

let test_final_sparse_metadata_matches_committed_children () =
  let batches = ref [] and list = ref (-1) in
  let backend = { backend_profile = profile WebOS WebHost;
    apply_batch = (fun batch -> batches := batch :: !batches; true) } in
  let view _context _source _send =
    Lui_elements.custom (fun context parent ->
      let node = Lui_elements.mount context ?parent (Lui_elements.virtual_list
        [Lui_elements.text ~value:"first" []; Lui_elements.text ~value:"second" []]) in
      list := node;
      List.iter (fun (property,value) ->
        Lui_runtime.set_prop context.Lui_ui.ui_application node property value)
        [VirtualTotalCount, IntValue 100; VirtualGeneration, IntValue 1;
         VirtualIndices, StringValue "[0,99]"; VirtualScrollIndex, IntValue (-1)];
      node) in
  let app = Lui_app.create backend () (fun model _ -> model) view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let before = direct_rows runtime !list in
    List.iter (fun (property, malformed, repair) ->
      batches := [];
      Lui_runtime.set_prop runtime !list property malformed;
      invalid "inconsistent complete metadata rejected before delivery" (fun () ->
        ignore (Lui_app.flush app));
      Alcotest.(check int) "invalid candidate never reaches host" 0 (List.length !batches);
      Alcotest.(check (list int)) "retained child identity unchanged" before
        (direct_rows runtime !list);
      Lui_runtime.set_prop runtime !list property repair;
      ignore (Lui_app.flush app))
      [VirtualTotalCount, IntValue 99, IntValue 100;
       VirtualIndices, StringValue "[0]", StringValue "[0,99]";
       VirtualScrollIndex, IntValue 100, IntValue (-1)])
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let tests = tests @ [
  "committed sparse metadata matches child count and logical bounds", test_final_sparse_metadata_matches_committed_children;
]

let test_unchanged_rows_roll_back_a_failed_metadata_commit () =
  let fixture = fixture ~count:10 ~height:100 () in
  Fun.protect (fun () ->
    let runtime = runtime fixture in
    let previous_generation = generation fixture in
    let unrelated = Lui_runtime.create_node runtime Text in
    Lui_runtime.insert_child runtime fixture.list unrelated
      (List.length (direct_rows runtime fixture.list));
    invalid "exclusive ownership rejects an outside static child" (fun () ->
      ignore (Lui_app.send fixture.app
        (Replace (List.map Fun.id (Lui_app.model fixture.app))));
      flush fixture);
    Alcotest.(check int) "unchanged keyed rows still roll back rejected source metadata"
      previous_generation (generation fixture))
    ~finally:(fun () -> dispose fixture)

let tests = tests @ [
  "unchanged rows roll back rejected metadata commit", test_unchanged_rows_roll_back_a_failed_metadata_commit;
]

let test_source_metadata_allows_an_absent_scroll_index () =
  let fixture = fixture ~count:10 ~height:100 () in
  Fun.protect (fun () ->
    Lui_runtime.remove_prop (runtime fixture) fixture.list VirtualScrollIndex;
    flush fixture;
    Alcotest.(check bool) "source metadata is valid without optional target index" true
      (prop (runtime fixture) fixture.list "virtual-scroll-index" = None))
    ~finally:(fun () -> dispose fixture)

let tests = tests @ [
  "source metadata allows optional scroll index to be absent", test_source_metadata_allows_an_absent_scroll_index;
]

let test_reload_aliases_preserve_direct_row_pins () =
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let view _context source _send = Lui_elements.virtual_list
    ~key:"reload-rows" ~height:100 ~item_extent:20. ~overscan:2
    [Lui_elements.virtual_rows ~source ~key:(fun row -> row.identity) ~cmp:Int.compare
       ~mount:(fun source ->
         let row = Signal.sample source in
         Lui_elements.text_field ~key:(string_of_int row.identity) ~text:row.text []) ()] in
  let app = Lui_app.create_reloadable backend "old" "contract" (rows 1000) reducer view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let list = Hashtbl.fold (fun node kind found ->
      if kind = VirtualList then Some node else found) runtime.mounted_nodes None
      |> Option.get in
    let pinned = Option.get (row_by_text runtime list "row-3") in
    let request = Lui_app.request_reload app in
    ignore (Lui_app.reload_view app request "new" "contract" view 0);
    let session = (Option.get app.Lui_app.app_reload_state).reload_session in
    Alcotest.(check string) "real view reload accepted" "new"
      (Lui_hot_reload.source_hash session);
    Alcotest.(check (option int)) "host row identity retained through reload" (Some pinned)
      (row_by_text runtime list "row-3");
    let epoch = int_prop runtime list "virtual-generation" in
    ignore (Lui_app.dispatch_event app (VirtualWindow (list, epoch, 100, 109, [pinned])));
    ignore (Lui_app.flush app);
    Alcotest.(check bool) "host pin recognizes aliased keyed row identity" true
      (Lui_runtime.node_live runtime pinned);
    Alcotest.(check (option int)) "focused row survives distant scroll after reload"
      (Some pinned) (row_by_text runtime list "row-3"))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let tests = tests @ [
  "hot reload aliases preserve host row pins", test_reload_aliases_preserve_direct_row_pins;
]

let test_reload_cannot_reuse_a_retired_source_generation () =
  let backend = { backend_profile = profile WebOS WebHost;
                  apply_batch = (fun _ -> true) } in
  let view _context source _send = Lui_elements.virtual_list
    ~key:"reload-rows" ~height:100 ~item_extent:20. ~overscan:2
    [Lui_elements.virtual_rows ~source ~key:(fun row -> row.identity) ~cmp:Int.compare
       ~mount:(fun source ->
         let row = Signal.sample source in
         Lui_elements.text_field ~key:(string_of_int row.identity) ~text:row.text []) ()] in
  let app = Lui_app.create_reloadable backend "old" "contract" (rows 1000) reducer view in
  Fun.protect (fun () ->
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let runtime = Lui_app.runtime app in
    let list = Hashtbl.fold (fun node kind found ->
      if kind = VirtualList then Some node else found) runtime.mounted_nodes None
      |> Option.get in
    let retired_epoch = int_prop runtime list "virtual-generation" in
    let request = Lui_app.request_reload app in
    ignore (Lui_app.reload_view app request "new" "contract" view 0);
    let before = direct_rows runtime list in
    ignore (Lui_app.dispatch_event app
      (VirtualWindow (list, retired_epoch, 500, 509, [])));
    ignore (Lui_app.flush app);
    Alcotest.(check (list int)) "delayed old owner request cannot replace reloaded rows"
      before (direct_rows runtime list);
    Alcotest.(check bool) "new source owner never reuses retired epoch" true
      (int_prop runtime list "virtual-generation" > retired_epoch))
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let tests = tests @ [
  "hot reload cannot reuse retired source generation", test_reload_cannot_reuse_a_retired_source_generation;
]

let test_rejected_source_restores_generation_allocation_for_host host () =
  let fixture = fixture ~host ~count:1000 ~height:100 () in
  Fun.protect (fun () ->
    let previous = generation fixture in
    let before = direct_rows (runtime fixture) fixture.list in
    let next = List.init 10 (fun offset ->
      {identity = 500 + offset; text = "replacement-" ^ string_of_int offset}) in
    fixture.fail_row := Some 503;
    Alcotest.check_raises "replacement constructor rejects source revision"
      (Failure "row constructor failed") (fun () ->
        ignore (Lui_app.send fixture.app (Replace next)); flush fixture);
    Alcotest.(check int) "rejected source keeps its accepted epoch" previous (generation fixture);
    Alcotest.(check (list int)) "rejected source restores mounted rows" before
      (direct_rows (runtime fixture) fixture.list);
    fixture.fail_row := None;
    ignore (Lui_app.send fixture.app (Replace (List.map Fun.id next))); flush fixture;
    Alcotest.(check int) "retry consumes the next accepted epoch only" (previous + 1)
      (generation fixture))
    ~finally:(fun () -> dispose fixture)

let test_rejected_source_restores_generation_allocation () = test_rejected_source_restores_generation_allocation_for_host WebHost ()

let tests = tests @ [
  "rejected source restores generation allocation", test_rejected_source_restores_generation_allocation;
]

let test_internal_window_does_not_escape_as_public_visible_range_for_host host () =
  let callbacks = ref 0 in
  let fixture = fixture ~host ~count:1000 ~height:100
    ~on_visible_range:(fun _event -> incr callbacks) () in
  Fun.protect (fun () ->
    window fixture 500 509;
    Alcotest.(check bool) "internal request still materializes requested rows" true
      (Option.is_some (row_by_text (runtime fixture) fixture.list "row-505"));
    Alcotest.(check int) "window maintenance never invokes application callback" 0 !callbacks;
    ignore (Lui_app.dispatch_event fixture.app (VisibleRange (fixture.list, 502, 507)));
    flush fixture;
    Alcotest.(check int) "public visible range invokes application callback once" 1 !callbacks)
    ~finally:(fun () -> dispose fixture)

let test_internal_window_does_not_escape_as_public_visible_range () = test_internal_window_does_not_escape_as_public_visible_range_for_host WebHost ()

let tests = tests @ [
  "internal windows stay separate from public visible range", test_internal_window_does_not_escape_as_public_visible_range;
]


let native_host_tests =
  let cases = [
    "100k initial tree and wire are bounded", test_initial_tree_is_bounded_for_host;
    "unmeasured viewport bootstraps bounded rows", test_unmeasured_bootstrap_is_bounded_for_host;
    "overlap retains identity and evictions dispose", test_window_overlap_retains_identity_and_disposes_evictions_for_host;
    "source reorder preserves generation and keyed pins", test_pins_follow_mounted_keys_across_source_reorder_for_host;
    "stale generation and deleted pins cannot resurrect rows", test_stale_generation_and_deleted_pin_are_ignored_for_host;
    "controlled values survive eviction and remount", test_controlled_editor_survives_eviction_in_business_model_for_host;
    "failed row mount restores complete window", test_failed_window_mount_restores_rows_and_metadata_for_host;
    "offscreen target resolves without intermediate nodes", test_target_resolves_without_intermediate_mounts_for_host;
    "clear and scope disposal release every row", test_empty_clear_and_disposal_release_every_row_for_host;
    "source handshake retains bounded matched nodes", test_source_handshake_remains_bounded_before_host_acknowledgement_for_host;
    "rejected source restores generation allocation", test_rejected_source_restores_generation_allocation_for_host;
    "internal windows never invoke public callback", test_internal_window_does_not_escape_as_public_visible_range_for_host;
  ] in
  List.concat_map (fun (name, host) ->
    List.map (fun (behavior, run) -> name ^ ": " ^ behavior, run host) cases)
    ["SwiftUI", SwiftUIHost; "Kotlin", KotlinHost]


type startup_constructor = Startup_plain | Startup_extensions
  | Startup_reloadable | Startup_reloadable_extensions

let startup_view ~with_extension ~observed_profile ~probe _context source _send =
  Lui_elements.scoped (fun context ->
    observed_profile := Some context.Lui_ui.ui_profile;
    let extension =
      Lui_elements.custom (fun context parent ->
        let node = Lui_ui.extension context "startup-host-probe" in
        probe := Some node;
        Option.iter (fun parent -> Lui_ui.append context parent node) parent;
        node) in
    Lui_elements.column
      (Lui_elements.virtual_list ~height:100 ~item_extent:20. ~overscan:2
        [Lui_elements.virtual_rows ~source ~key:(fun row -> row.identity)
           ~cmp:Int.compare ~mount:(fun source ->
             let row = Signal.sample source in
             Lui_elements.text_field ~key:(string_of_int row.identity) ~text:row.text []) ()]
       :: if with_extension then [extension] else []))

let startup_application ?virtual_rows ~backend ~count constructor =
  let observed_profile = ref None and probe = ref None in
  let with_extension = match constructor with
    | Startup_extensions | Startup_reloadable_extensions -> true
    | _ -> false in
  let view = startup_view ~with_extension ~observed_profile ~probe in
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "startup-host-probe" [backend.backend_profile]
       false [] [] []);
  Lui_extension.freeze registry;
  let app = match constructor with
    | Startup_plain -> Lui_app.create ?virtual_rows backend (rows count) reducer view
    | Startup_extensions -> Lui_app.create_with_extensions ?virtual_rows
        backend registry (rows count) reducer view
    | Startup_reloadable -> Lui_app.create_reloadable ?virtual_rows
        backend "startup-old" "startup-contract" (rows count) reducer view
    | Startup_reloadable_extensions -> Lui_app.create_reloadable_with_extensions
        ?virtual_rows backend registry "startup-old" "startup-contract"
        (rows count) reducer view in
  app, view, observed_profile, probe

let startup_list runtime =
  Hashtbl.fold (fun node kind found ->
    if kind = VirtualList then Some node else found) runtime.Lui_runtime.mounted_nodes None
  |> Option.get

let native_startup_codes = [1, 2, 258, SwiftUIHost; 3, 4, 260, KotlinHost]

let test_native_capability_flag_grammar () =
  List.iter (fun (code, expected, supported) ->
    Alcotest.(check bool) "host identity survives supported capability flags" true
      (Lui_native_bridge.host_kind code = expected);
    Alcotest.(check bool) "window feedback capability follows exact handshake" supported
      (Lui_native_bridge.virtual_rows_supported code))
    [0, GenericHost, false; 1, WebHost, true;
     2, SwiftUIHost, false; 258, SwiftUIHost, true;
     4, KotlinHost, false; 260, KotlinHost, true; 5, GenericHost, false;
     3, GenericHost, false; 256, GenericHost, false; 257, GenericHost, false;
     261, GenericHost, false; 514, GenericHost, false; -254, GenericHost, false];
  List.iter (fun (os, plain, flagged, host) ->
    let expected = Lui_native_bridge.profile os plain in
    Alcotest.(check bool) "flagged profile preserves OS and native host" true
      (Lui_native_bridge.profile os flagged = expected
       && expected.profile_host = host)) native_startup_codes

let test_explicit_legacy_native_startup_keeps_complete_eager_tree () =
  List.iter (fun (os, plain, _flagged, host) ->
    let host_profile = Lui_native_bridge.profile os plain in
    let backend = {backend_profile = host_profile; apply_batch = (fun _ -> true)} in
    let app, _view, observed_profile, probe = startup_application ~virtual_rows:false
      ~backend ~count:100_000 Startup_extensions in
    Fun.protect (fun () ->
      ignore (Lui_app.start app); ignore (Lui_app.flush app);
      let runtime = Lui_app.runtime app in
      let list = startup_list runtime in
      Alcotest.(check int) "old native host receives all100k eager rows" 100_000
        (List.length (direct_rows runtime list));
      Alcotest.(check bool) "legacy startup has no sparse metadata" true
        (prop runtime list "virtual-total-count" = None);
      Alcotest.(check bool) "capability override does not change host semantics" true
        (!observed_profile = Some host_profile && host_profile.profile_host = host);
      Alcotest.(check bool) "host-specific extension keeps its identity" true
        (Hashtbl.find_opt runtime.runtime_extension_nodes (Option.get !probe)
           = Some "startup-host-probe"))
      ~finally:(fun () -> ignore (Lui_app.dispose app))) native_startup_codes

let test_constructor_capability_survives_reload_and_extensions () =
  List.iter (fun (os, plain, _flagged, _host) ->
    let profile = Lui_native_bridge.profile os plain in
    let backend = {backend_profile = profile; apply_batch = (fun _ -> true)} in
    List.iter (fun constructor ->
      let app, view, observed_profile, probe = startup_application ~virtual_rows:false
        ~backend ~count:32 constructor in
      Fun.protect (fun () ->
        ignore (Lui_app.start app); ignore (Lui_app.flush app);
        let runtime = Lui_app.runtime app in
        let assert_eager () =
          let list = startup_list runtime in
          Alcotest.(check int) "constructor preserves explicit eager capability" 32
            (List.length (direct_rows runtime list));
          Alcotest.(check bool) "constructor keeps native profile" true
            (!observed_profile = Some profile);
          Alcotest.(check bool) "constructor emits no lazy metadata" true
            (prop runtime list "virtual-total-count" = None);
          Option.iter (fun probe -> Alcotest.(check bool) "extension remains native" true
            (Hashtbl.mem runtime.runtime_extension_nodes
               (Lui_runtime.canonical_node runtime probe))) !probe in
        assert_eager ();
        (match constructor with
         | Startup_reloadable | Startup_reloadable_extensions ->
           let request = Lui_app.request_reload app in
           ignore (Lui_app.reload_view app request "startup-new" "startup-contract" view 0);
           let session = (Option.get app.Lui_app.app_reload_state).reload_session in
           Alcotest.(check string) "real reload accepted" "startup-new"
             (Lui_hot_reload.source_hash session);
           assert_eager ()
         | _ -> ()))
        ~finally:(fun () -> ignore (Lui_app.dispose app)))
      [Startup_plain; Startup_extensions; Startup_reloadable; Startup_reloadable_extensions])
    native_startup_codes

let test_explicit_capability_enables_bounded_generic_app () =
  List.iter (fun constructor ->
    let backend = {backend_profile = generic_profile (); apply_batch = (fun _ -> true)} in
    let app, _view, observed_profile, _probe = startup_application ~virtual_rows:true
      ~backend ~count:100_000 constructor in
    Fun.protect (fun () ->
      ignore (Lui_app.start app); ignore (Lui_app.flush app);
      let runtime = Lui_app.runtime app in
      let list = startup_list runtime in
      Alcotest.(check bool) "explicit capability produces bounded initial rows" true
        (List.length (direct_rows runtime list) <= 9);
      Alcotest.(check int) "logical dataset count remains complete" 100_000
        (int_prop runtime list "virtual-total-count");
      Alcotest.(check bool) "explicit capability does not rewrite GenericHost" true
        (!observed_profile = Some (generic_profile ())))
      ~finally:(fun () -> ignore (Lui_app.dispose app)))
    [Startup_plain; Startup_extensions; Startup_reloadable; Startup_reloadable_extensions]

let test_native_bridge_negotiation_drives_real_source_windows () =
  List.iter (fun (os, _plain, flagged, host) ->
    let bridge = Lui_native_bridge.create "startup-window" in
    let registered = ref [] in
    Lui_native_bridge.register
      ~register_named:
        { register_named = (fun name _ -> registered := name :: !registered) }
      "startup-window" bridge;
    List.iter (fun callback -> Alcotest.(check bool) "callback registration remains complete" true
      (List.mem ("startup-window_" ^ callback) !registered))
      ["virtual_window"; "visible_range"; "text_changed"; "dispose"];
    let profile = Lui_native_bridge.profile os flagged in
    let backend = Lui_native_bridge.backend bridge profile in
    let app, _view, observed_profile, probe = startup_application
      ~virtual_rows:(Lui_native_bridge.virtual_rows_supported flagged)
      ~backend ~count:100_000 Startup_extensions in
    Fun.protect (fun () ->
      let startup = Lui_native_bridge.boot bridge app in
      let runtime = Lui_app.runtime app in
      let list = startup_list runtime in
      Alcotest.(check bool) "new native host receives bounded boot nodes" true
        (List.length (direct_rows runtime list) <= 9);
      Alcotest.(check bool) "native profile is preserved through bridge boot" true
        (!observed_profile = Some profile && profile.profile_host = host);
      Alcotest.(check bool) "native extension survives flagged boot" true
        (Hashtbl.mem runtime.runtime_extension_nodes (Option.get !probe));
      let decode wire = String.split_on_char '\n' wire
        |> List.filter (fun line -> line <> "") |> List.map Lui_wire.decode_batch in
      Alcotest.(check bool) "bridge boot delivers real encoded batches" true (decode startup <> []);
      let epoch = int_prop runtime list "virtual-generation" in
      let delta = Lui_native_bridge.dispatch_event bridge
        (VirtualWindow (list, epoch, 50_000, 50_009, [])) in
      Alcotest.(check bool) "window feedback mounts distant source data" true
        (Option.is_some (row_by_text runtime list "row-50005"));
      Alcotest.(check int) "bridge window stays bounded" 9
        (List.length (direct_rows runtime list));
      Alcotest.(check bool) "host receives row creation patches" true
        (List.exists (fun batch -> List.exists (function CreateNode _ -> true | _ -> false)
          batch.ops) (decode delta));
      let pinned = Option.get (row_by_text runtime list "row-50005") in
      ignore (Lui_native_bridge.dispatch_event bridge
        (VirtualWindow (list, epoch, 0, 9, [pinned])));
      Alcotest.(check bool) "native bridge preserves interaction pin" true
        (Lui_runtime.node_live runtime pinned);
      ignore (Lui_app.send app (Replace (List.rev (Lui_app.model app))));
      ignore (Lui_app.flush app);
      let next_epoch = int_prop runtime list "virtual-generation" in
      Alcotest.(check bool) "source revision advances negotiated generation" true (next_epoch > epoch);
      let before = direct_rows runtime list in
      ignore (Lui_native_bridge.dispatch_event bridge
        (VirtualWindow (list, epoch, 100, 109, [pinned])));
      Alcotest.(check (list int)) "stale host request cannot replace current rows" before
        (direct_rows runtime list);
      ignore (Lui_native_bridge.dispatch_event bridge
        (VirtualWindow (list, next_epoch, 100, 109, [pinned])));
      Alcotest.(check bool) "pin follows key through negotiated source reorder" true
        (Lui_runtime.node_live runtime pinned);
      let restored = Drive.Model.create () in
      let snapshot = (Option.get bridge.Lui_native_bridge.resync) ()
        |> Lui_wire.decode_batch in
      Drive.Model.apply_batch restored snapshot;
      let restored_list = Hashtbl.find restored.Drive.Model.nodes list in
      Alcotest.(check (list int)) "bridge resync restores exact sparse child identities"
        (direct_rows runtime list) (Drive.Model.node_children restored_list))
      ~finally:(fun () -> ignore (Lui_native_bridge.dispose bridge))) native_startup_codes

let test_runtime_constructor_capability_is_immutable_and_owned () =
  List.iter (fun (host_profile, capability, count) ->
    List.iter (fun with_extension ->
      let scheduler = Signal.scheduler () and scope = Signal.scope "startup-runtime" in
      let backend = {backend_profile = host_profile; apply_batch = (fun _ -> true)} in
      let registry = Lui_extension.registry () in
      Lui_extension.register_component registry
        (Lui_extension.component "startup-host-probe" [host_profile] false [] [] []);
      Lui_extension.freeze registry;
      let runtime = if with_extension then
        Lui_runtime.create_with_extensions ~virtual_rows:capability scheduler backend registry
      else Lui_runtime.create ~virtual_rows:capability scheduler backend in
      let context = Lui_ui.context runtime scope in
      let source = Signal.state scheduler (rows count) in
      let observed_profile = ref None and probe = ref None in
      let root = Lui_elements.mount context
        (startup_view ~with_extension ~observed_profile ~probe context
           (Signal.value source) (fun _ -> false)) in
      Fun.protect (fun () ->
        Signal.mount scope; ignore (Lui_runtime.flush runtime);
        let list = startup_list runtime in
        Alcotest.(check bool) "runtime capability preserves host profile" true
          (!observed_profile = Some host_profile);
        if capability then begin
          Alcotest.(check bool) "explicit runtime capability mounts bounded rows" true
            (List.length (direct_rows runtime list) <= 9);
          let epoch = int_prop runtime list "virtual-generation" in
          ignore (Lui_runtime.dispatch runtime (VirtualWindow (list, epoch, 100, 109, [])));
          ignore (Lui_runtime.flush runtime);
          Alcotest.(check bool) "runtime feedback materializes actual source row" true
            (Option.is_some (row_by_text runtime list "row-105"))
        end else begin
          Alcotest.(check int) "explicit legacy runtime keeps complete eager rows" count
            (List.length (direct_rows runtime list));
          Alcotest.(check bool) "legacy runtime sends no sparse metadata" true
            (prop runtime list "virtual-total-count" = None)
        end;
        Signal.set source [];
        ignore (Lui_runtime.flush runtime);
        Alcotest.(check int) "source clear retires all row scopes" 0
          (List.length (direct_rows runtime list)))
        ~finally:(fun () ->
          Signal.dispose_scope scope;
          Lui_runtime.drop_subtree runtime root;
          ignore (Lui_runtime.flush runtime);
          Signal.dispose_signal (Signal.value source));
      Alcotest.(check int) "direct runtime disposal removes all handlers" 0
        (Lui_runtime.handler_count runtime)) [false; true])
    [profile MacOS SwiftUIHost, false, 32;
     profile AndroidOS KotlinHost, false, 32;
     generic_profile (), true, 1000]

let test_native_bridge_reports_refused_calls () =
  let bridge = Lui_native_bridge.create "refusal" in
  let registered = ref [] in
  Lui_native_bridge.register
      ~register_named:
        { register_named = (fun name _ -> registered := name :: !registered) }
    "refusal" bridge;
  Alcotest.(check bool) "last_error is a registered bridge callback" true
    (List.mem "refusal_last_error" !registered);
  let host_profile = Lui_native_bridge.profile 1 2 in
  let app = Lui_app.create (Lui_native_bridge.backend bridge host_profile) 0
    (fun model () -> model)
    (fun _context _model _send ->
       Lui_elements.column
         [ Lui_elements.button ~text:"Boom"
             ~on_press:(fun _ -> invalid_arg "handler exploded") [] ]) in
  Fun.protect ~finally:(fun () -> ignore (Lui_native_bridge.dispose bridge)) (fun () ->
    ignore (Lui_native_bridge.boot bridge app);
    Alcotest.(check (option string)) "a clean boot leaves no diagnostic" None
      (Lui_native_bridge.last_failure bridge);
    let runtime = Lui_app.runtime app in
    let button = Hashtbl.fold (fun id kind found ->
        if kind = Button then Some id else found) runtime.mounted_nodes None
      |> Option.get in
    (match Lui_native_bridge.dispatch_event bridge (Press button) with
     | _ -> Alcotest.fail "a raising handler must refuse the call"
     | exception Invalid_argument message ->
       Alcotest.(check string) "the original exception propagates to the C boundary"
         "handler exploded" message);
    let expected = Printf.sprintf
        "{\"bridge\":\"refusal\",\"phase\":\"dispatch\",\"node\":%d,\"message\":\"handler exploded\",\"recovery\":\"resync\"}"
        button in
    Alcotest.(check (option string)) "the refusal is described for the host" (Some expected)
      (Lui_native_bridge.last_failure bridge);
    Alcotest.(check string) "the host takes the diagnostic once" expected
      (Lui_native_bridge.take_failure bridge);
    Alcotest.(check string) "a taken diagnostic is cleared" ""
      (Lui_native_bridge.take_failure bridge);
    let snapshot = Lui_wire.decode_batch (Lui_native_bridge.resync bridge) in
    Alcotest.(check bool) "resync recovers the complete tree after a refusal" true
      (List.exists (function CreateNode (id, Button) -> id = button | _ -> false) snapshot.ops);
    (match Lui_native_bridge.dispatch_event bridge (Press button) with
     | _ -> Alcotest.fail "the handler still raises"
     | exception Invalid_argument _ -> ());
    ignore (Lui_native_bridge.dispatch_event bridge (Appear button));
    Alcotest.(check (option string)) "an accepted call clears a stale diagnostic" None
      (Lui_native_bridge.last_failure bridge))

let startup_compat_tests = [
  "native bridge reports refused calls", test_native_bridge_reports_refused_calls;
  "native host capability flag grammar", test_native_capability_flag_grammar;
  "old native host keeps100k rows and extension identity", test_explicit_legacy_native_startup_keeps_complete_eager_tree;
  "all constructors preserve capability through reload", test_constructor_capability_survives_reload_and_extensions;
  "explicit capability enables bounded GenericHost", test_explicit_capability_enables_bounded_generic_app;
  "negotiated native bridge drives real windows and pins", test_native_bridge_negotiation_drives_real_source_windows;
  "runtime constructors preserve immutable capability and lifecycle", test_runtime_constructor_capability_is_immutable_and_owned;
]

let with_gallery_virtual_section host run =
  let operating_system = match host with
    | SwiftUIHost -> MacOS
    | KotlinHost -> AndroidOS
    | WebHost | GenericHost -> WebOS in
  let backend = { backend_profile = profile operating_system host;
    apply_batch = (fun _ -> true) } in
  let app = Lui_app.create backend Model.initial Model.update
    (fun _context source send -> View.virtual_list_section source send) in
  ignore (Lui_app.start app);
  ignore (Lui_app.flush app);
  let runtime = Lui_app.runtime app in
  let find kind property value =
    match Hashtbl.fold (fun node node_kind found ->
      if node_kind = kind && prop runtime node property = Some (StringValue value)
      then Some node else found) runtime.mounted_nodes None with
    | Some node -> node
    | None -> Alcotest.failf "Gallery is missing %s %S"
        (Lui_wire_schema.node_kind_name kind) value in
  let button text = find Button "text" text in
  let list = Hashtbl.fold (fun node kind found ->
    if kind = VirtualList then Some node else found) runtime.mounted_nodes None
    |> Option.get in
  let press text =
    Alcotest.(check bool) ("real Gallery button dispatch: " ^ text) true
      (Lui_app.dispatch_event app (Press (button text)));
    ignore (Lui_app.flush app) in
  let window epoch first last =
    ignore (Lui_app.dispatch_event app (VirtualWindow (list, epoch, first, last, [])));
    ignore (Lui_app.flush app) in
  Fun.protect (fun () -> run app runtime list button find press window)
    ~finally:(fun () -> ignore (Lui_app.dispose app))

let test_gallery_virtual_jump_controls_and_row_actions () =
  List.iter (fun host -> with_gallery_virtual_section host
    (fun app runtime list button find press window ->
      List.iter (fun text ->
        Alcotest.(check bool) (text ^ " is disabled while empty") true
          (prop runtime (button text) "enabled" = Some (BoolValue false)))
        ["Jump to last"; "Back to top"];
      press "Load 100k";
      List.iter (fun text ->
        Alcotest.(check bool) (text ^ " is enabled after Load") false
          (prop runtime (button text) "enabled" = Some (BoolValue false)))
        ["Jump to last"; "Back to top"];
      Alcotest.(check int) "actual Gallery loads the full business source" 100_000
        (int_prop runtime list "virtual-total-count");
      Alcotest.(check bool) "actual Gallery initially mounts only its viewport" true
        (Lui_runtime.mounted_count runtime < 200 &&
         List.length (direct_rows runtime list) < 80);
      let before = direct_rows runtime list in
      press "Jump to last";
      Alcotest.(check int) "typed target resolves the last source key" 99_999
        (int_prop runtime list "virtual-scroll-index");
      Alcotest.(check bool) "jump publishes a nonempty public scroll target" true
        (match prop runtime list "scroll-target" with
         | Some (StringValue target) -> target <> "" | _ -> false);
      let token = int_prop runtime list "scroll-token" in
      Alcotest.(check (list int)) "jump does not mount intervening rows" before
        (direct_rows runtime list);
      let epoch = int_prop runtime list "virtual-generation" in
      window epoch 99_986 100_000;
      let last = find ListItem "key" "row-99999" in
      Alcotest.(check bool) "materialized row has a real reducer action" true
        (Lui_app.dispatch_event app (Press last));
      ignore (Lui_app.flush app);
      let summary = Model.virtual_summary (Lui_app.model app) in
      ignore (find Text "text" summary);
      Alcotest.(check bool) "pressed distant row reaches the shared summary" true
        (String.ends_with ~suffix:"row 99999" summary);
      press "Back to top";
      Alcotest.(check int) "back to top resolves the first source key" 0
        (int_prop runtime list "virtual-scroll-index");
      Alcotest.(check bool) "back to top uses a fresh request token" true
        (int_prop runtime list "scroll-token" > token);
      window epoch 0 16;
      ignore (find ListItem "key" "row-0");
      Alcotest.(check bool) "round trip retains a bounded logical tree" true
        (Lui_runtime.mounted_count runtime < 200);
      press "Clear";
      Alcotest.(check int) "clear empties logical source" 0
        (int_prop runtime list "virtual-total-count");
      Alcotest.(check (list int)) "clear retires every mounted row" []
        (direct_rows runtime list);
      List.iter (fun text ->
        Alcotest.(check bool) (text ^ " is disabled after Clear") true
          (prop runtime (button text) "enabled" = Some (BoolValue false)))
        ["Jump to last"; "Back to top"]))
    [SwiftUIHost; KotlinHost; WebHost]

let test_gallery_virtual_jump_repeats_and_count_changes () =
  List.iter (fun host -> with_gallery_virtual_section host
    (fun _app runtime list button find press window ->
      ignore (button "Jump to last");
      press "Load 100k";
      let old_epoch = int_prop runtime list "virtual-generation" in
      let before = direct_rows runtime list in
      press "Jump to last";
      let first_token = int_prop runtime list "scroll-token" in
      press "Jump to last";
      let second_token = int_prop runtime list "scroll-token" in
      Alcotest.(check bool) "repeated identical jump creates a new request" true
        (second_token > first_token);
      Alcotest.(check (list int)) "repeated requests do not eagerly mount targets" before
        (direct_rows runtime list);
      press "10k";
      Alcotest.(check int) "count change reaches the actual source" 10_000
        (int_prop runtime list "virtual-total-count");
      Alcotest.(check bool) "count change cancels the old last-row request" true
        (match prop runtime list "virtual-scroll-index" with
         | None | Some (IntValue (-1)) -> true | _ -> false);
      let after_count_change = direct_rows runtime list in
      window old_epoch 99_986 100_000;
      Alcotest.(check (list int)) "stale old-source feedback cannot mount rows" after_count_change
        (direct_rows runtime list);
      press "Jump to last";
      Alcotest.(check int) "new jump resolves the current last row" 9999
        (int_prop runtime list "virtual-scroll-index");
      Alcotest.(check bool) "new source jump receives a fresh token" true
        (int_prop runtime list "scroll-token" > second_token);
      Alcotest.(check (list int)) "retarget waits for host window feedback" after_count_change
        (direct_rows runtime list);
      window (int_prop runtime list "virtual-generation") 9986 10_000;
      ignore (find ListItem "key" "row-9999");
      Alcotest.(check bool) "only current source indices are materialized" true
        (List.for_all (fun row ->
          match prop runtime row "key" with
          | Some (StringValue key) -> key <> "row-99999"
          | _ -> false) (direct_rows runtime list));
      Alcotest.(check bool) "count-change requests remain bounded" true
        (Lui_runtime.mounted_count runtime < 200)))
    [SwiftUIHost; KotlinHost; WebHost]

let tests = tests @ [
  "Gallery jump controls drive actual source and row actions", test_gallery_virtual_jump_controls_and_row_actions;
  "Gallery repeated jumps and count changes preserve request semantics", test_gallery_virtual_jump_repeats_and_count_changes;
]

end

module Test_agent = struct
(* Lui_agent: one request/reply protocol answered by the shared runtime,
   in process and through the native bridge entry every host calls. *)

let contains text part =
  let n = String.length part in
  let rec at i =
    i + n <= String.length text && (String.sub text i n = part || at (i + 1))
  in
  at 0

let check_contains message text part =
  if not (contains text part) then
    Alcotest.failf "%s: %S does not contain %S" message text part

let gallery_view _context source send =
  Lui_elements.column
    [ View.counter_section source send;
      View.todos_section source send;
      View.checkbox_section source send ]

let with_gallery run =
  let session =
    Drive.Session.mount ~profile:(Lui_protocol.generic_profile ())
      ~initial:Model.initial ~reducer:Model.update ~view:gallery_view ()
  in
  Fun.protect ~finally:(fun () -> Drive.Session.dispose session) (fun () ->
    let target = Lui_agent.app_target ~host:"test" session.Drive.Session.app in
    run session (Lui_agent.handle target))

let request fields =
  let buffer = Buffer.create 64 in
  Buffer.add_char buffer '{';
  List.iteri
    (fun index (name, value) ->
       if index > 0 then Buffer.add_char buffer ',';
       Lui_wire.add_quoted buffer name;
       Buffer.add_char buffer ':';
       Buffer.add_string buffer value)
    fields;
  Buffer.add_char buffer '}';
  Buffer.contents buffer

let op ?(fields = []) name =
  request (("op", Lui_wire.quoted name) :: List.map (fun (k, v) -> (k, Lui_wire.quoted v)) fields)

let ok message reply = check_contains message reply "\"ok\":true"
let refused message reply = check_contains message reply "\"ok\":false"

let test_hello () =
  with_gallery (fun _session agent ->
    let reply = agent (op "hello") in
    ok "hello" reply;
    check_contains "protocol" reply "\"protocol\":\"lui-agent\",\"version\":2";
    check_contains "host" reply "\"host\":\"test\"";
    List.iter
      (fun name -> check_contains "advertised op" reply (Lui_wire.quoted name))
      (List.filter (fun name -> name <> "replay") Lui_agent.operations))

let test_queries () =
  with_gallery (fun _session agent ->
    let found = agent (op "find" ~fields:[ ("selector", "text:count=0") ]) in
    ok "find" found;
    check_contains "find returns node ids" found "\"nodes\":[";
    let dump = agent (op "dump") in
    check_contains "dump uses Drive's line format" dump "#4 text text=\\\"count=0\\\"";
    let tree = agent (op "tree" ~fields:[ ("selector", "kind:checkbox") ]) in
    check_contains "tree nests props" tree "\"kind\":\"checkbox\",\"props\":{";
    check_contains "tree carries wire values" tree "\"text\":\"Enable notifications\"";
    let prop =
      agent (op "prop" ~fields:[ ("selector", "kind:checkbox"); ("name", "checked") ])
    in
    check_contains "prop" prop "\"value\":false")

let test_actions () =
  with_gallery (fun session agent ->
    ok "press" (agent (op "press" ~fields:[ ("selector", "kind:button&text:+") ]));
    ok "press again" (agent (op "press" ~fields:[ ("selector", "kind:button&text:+") ]));
    Alcotest.(check int) "presses reach the reducer" 2
      (Drive.Session.read_model session).Model.count;
    ok "the view followed"
      (agent (op "find" ~fields:[ ("selector", "text:count=3") ]));
    ok "type"
      (agent
         (op "type" ~fields:[ ("selector", "kind:text-field&prop:placeholder=What*"); ("text", "Write tests") ]));
    ok "submit" (agent (op "press" ~fields:[ ("selector", "kind:button&text:Add") ]));
    let found = agent (op "find" ~fields:[ ("selector", "text:Write tests") ]) in
    check_contains "typed todo is listed" found "\"nodes\":[";
    if contains found "\"nodes\":[]" then Alcotest.fail "typed todo is missing";
    ok "toggle"
      (agent
         (request
            [ ("op", "\"toggle\""); ("selector", "\"kind:checkbox\""); ("value", "true") ]));
    check_contains "toggle patched the checkbox"
      (agent (op "prop" ~fields:[ ("selector", "kind:checkbox"); ("name", "checked") ]))
      "\"value\":true")

let test_extension_float_events_accept_whole_numbers () =
  let open Lui_protocol in
  let registry = Lui_extension.registry () in
  Lui_extension.register_component registry
    (Lui_extension.component "float-probe" [generic_profile ()] false [] []
       [ Lui_extension.event "changed"
           [ Lui_extension.event_field "ratio" Lui_extension.FloatScalar true ] ]);
  Lui_extension.freeze registry;
  let received = ref None in
  let view _context _source _send =
    Lui_elements.custom (fun context parent ->
      let extension = Lui_ui.extension context "float-probe" in
      Lui_ui.on_event context extension (function
        | ExtensionEvent (_, _, _, values) ->
          received := String_map.find_opt "ratio" values
        | _ -> ());
      Option.iter (fun parent -> Lui_ui.append context parent extension) parent;
      extension)
  in
  let session =
    Drive.Session.mount ~registry ~profile:(generic_profile ())
      ~initial:() ~reducer:(fun model () -> model) ~view ()
  in
  Fun.protect ~finally:(fun () -> Drive.Session.dispose session) (fun () ->
    let target = Lui_agent.app_target ~host:"test" session.Drive.Session.app in
    let agent = Lui_agent.handle target in
    let reply =
      agent
        (request
           [ "op", "\"ext\"";
             "selector", "\"ext:float-probe\"";
             "identifier", "\"float-probe\"";
             "name", "\"changed\"";
             "fields", Lui_wire.quoted "{\"ratio\":1}" ])
    in
    ok "whole float extension event" reply;
    Alcotest.(check (option (float 0.001))) "agent event is normalized"
      (Some 1.)
      (match !received with Some (FloatValue value) -> Some value | _ -> None))


(* TEST DECISION: KEEP — protects the stable agent-session evidence and replay
   contract across reducer state, retained runtime state, deterministic time,
   provenance and applied-generation receipts. A regression here would make
   agent debugging non-reproducible while still appearing to answer queries. *)
let test_session_evidence_and_replay () =
  let timed_counter_view context model_source send =
    let timer = ref None in
    timer :=
      Some
        (Lui_ui.every context 100. (fun () ->
           ignore (send `Increment);
           if Signal.sample model_source >= 2 then
             Option.iter Lui_clock.cancel !timer));
    counter_view context model_source send
  in
  let session =
    Drive.Session.mount ~profile:(Lui_protocol.generic_profile ())
      ~certify_closed_replay:true ~initial:0 ~reducer:counter_reducer
      ~view:timed_counter_view ()
  in
  Fun.protect ~finally:(fun () -> Drive.Session.dispose session) (fun () ->
    let target = Lui_agent.app_target ~host:"evidence" session.Drive.Session.app in
    let agent = Lui_agent.handle target in
    ignore (Lui_clock.tick (Lui_app.clock session.Drive.Session.app) ~now:10_000.);
    ignore (Lui_clock.tick (Lui_app.clock session.Drive.Session.app) ~now:10_100.);
    ignore (Lui_app.flush session.Drive.Session.app);
    check_contains "certified hello advertises replay"
      (agent (op "hello")) "\"replay\"";
    ok "checkpoint before the first journaled step" (agent (op "checkpoint"));
    ignore (Lui_clock.tick (Lui_app.clock session.Drive.Session.app) ~now:10_200.);
    ignore (Lui_app.flush session.Drive.Session.app);
    ok "pause after checkpoint"
      (agent (op "clock" ~fields:[ ("action", "pause") ]));
    ok "journaled press"
      (agent (op "press" ~fields:[ ("selector", "kind:button&text:Increment") ]));
    let settled =
      agent
        (request
           [ ("op", "\"clock\""); ("action", "\"settle\"") ])
    in
    check_contains "settle publishes progress between deadlines" settled "\"fired\":1";
    Alcotest.(check int) "reducer reached the replayed state" 4
      (Drive.Session.read_model session);
    let journal = agent (op "journal") in
    check_contains "journal records input order" journal "\"sequence\":1";
    check_contains "journal records provenance nodes" journal "\"patchNodes\":[";
    let why = agent (op "why" ~fields:[ ("selector", "text:count=4") ]) in
    check_contains "why names the causing input" why "\"op\":\"press\"";
    check_contains "why names the clock step" why "\"op\":\"clock\"";
    check_contains "why carries generation evidence" why "\"generationAfter\":";
    let evidence = agent (op "evidence") in
    check_contains "evidence keeps the preceding batch status" evidence "\"status\":\"applied\"";
    check_contains "evidence keeps the preceding batch size" evidence "\"operationCount\":1";
    check_contains "evidence still exposes the query flush" evidence "\"flushStatus\":\"no-batch\"";
    check_contains "evidence reports the last applied batch" evidence "\"lastAppliedOperationCount\":";
    check_contains "presentation stays honestly unknown" evidence "\"presentation\":\"unknown\"";
    let replay =
      agent
        (request [ ("op", "\"replay\""); ("id", "1") ])
    in
    check_contains "replay reconstructs the checkpoint" replay "\"checkpointMatches\":true";
    check_contains "replay converges to the same tree" replay "\"matches\":true";
    let live = agent (op "find" ~fields:[ ("selector", "text:count=4") ]) in
    check_contains "the live tree is not mutated by shadow replay" live "\"nodes\":[";
    if contains live "\"nodes\":[]" then Alcotest.fail "live tree was mutated";
    Alcotest.(check int) "shadow replay leaves the live model intact" 4
      (Drive.Session.read_model session);
    ignore (Lui_app.send session.Drive.Session.app `Increment);
    ignore (Lui_app.flush session.Drive.Session.app);
    let divergent_replay =
      agent (request [ ("op", "\"replay\""); ("id", "1") ])
    in
    check_contains "unjournaled input is detected as divergence" divergent_replay
      "\"matches\":false";
    check_contains "the checkpoint itself still reconstructs" divergent_replay
      "\"checkpointMatches\":true")

(* TEST DECISION: KEEP — protects the replay safety admission door. Replay
   re-runs reducer and view code, so an application must explicitly certify
   closed reducer/view behavior before a shadow can be spawned. *)
let test_replay_requires_closed_certification () =
  with_gallery (fun _session agent ->
    ok "checkpoint" (agent (op "checkpoint"));
    let replay = agent (request [ ("op", "\"replay\""); ("id", "1") ]) in
    refused "uncertified apps cannot replay" replay;
    check_contains "the refusal names certification" replay "certified replay";
    let hello = agent (op "hello") in
    if contains hello "\"replay\"" then
      Alcotest.fail "uncertified hello advertises replay";
    let certified = agent (op "checkpoint") in
    ok "checkpoint remains available without replay" certified)

(* TEST DECISION: KEEP — protects provenance for keyed row moves. A moved row
   keeps its identity and properties, so only position-aware fingerprints can
   attribute the reorder to the input that caused it. *)
let test_why_includes_moved_rows () =
  let view _context model_source send =
    Lui_elements.column
      [
        Lui_elements.keyed ~source:model_source
          ~key:(fun (row : string) -> row) ~cmp:String.compare
          ~mount:(fun row_source ->
            Lui_elements.text ~value_signal:row_source []);
        Lui_elements.button ~text:"Swap"
          ~on_press:(Lui_elements.press send `Swap) [];
      ]
  in
  let reducer model `Swap = List.rev model in
  let session =
    Drive.Session.mount ~profile:(Lui_protocol.generic_profile ())
      ~initial:[ "a"; "b" ] ~reducer ~view ()
  in
  Fun.protect ~finally:(fun () -> Drive.Session.dispose session) (fun () ->
    let target = Lui_agent.app_target ~host:"moves" session.Drive.Session.app in
    let agent = Lui_agent.handle target in
    ok "swap rows" (agent (op "press" ~fields:[ ("selector", "text:Swap") ]));
    let why = agent (op "why" ~fields:[ ("selector", "text:a") ]) in
    check_contains "why attributes the move to its input" why "\"op\":\"press\"")

let test_rejections_change_nothing () =
  with_gallery (fun session agent ->
    let before = Model.(session |> Drive.Session.read_model |> fun m -> m.count) in
    let cases =
      [ ("not json", "nope", "bad request");
        ("no op", "{}", "request has no op");
        ("unknown op", op "fly", "unknown op: fly");
        ("bad selector", op "press" ~fields:[ ("selector", "id:x") ], "bad selector: id:x");
        ("no match", op "press" ~fields:[ ("selector", "text:Nowhere") ], "no node matches text:Nowhere");
        ("unsupported event",
         op "type" ~fields:[ ("selector", "kind:button&text:+"); ("text", "x") ],
         "does not handle type");
        ("missing field", op "type" ~fields:[ ("selector", "kind:text-field&prop:placeholder=What*") ], "missing text");
        ("negative clock advance",
         request [ ("op", "\"clock\""); ("action", "\"advance\""); ("ms", "-1") ],
         "ms must be finite and >= 0");
        ("no key surface", op "key" ~fields:[ ("combo", "cmd+k") ], "no key-surface") ]
    in
    List.iter
      (fun (name, input, message) ->
         let reply = agent input in
         refused name reply;
         check_contains name reply message)
      cases;
    Alcotest.(check int) "rejected requests dispatch nothing" before
      (Drive.Session.read_model session).Model.count)

(* The agent and Drive scenarios share one selector grammar. *)
let test_selector_parity () =
  with_gallery (fun session agent ->
    let tree = session.Drive.Session.tree in
    List.iter
      (fun selector ->
         let drive =
           match Drive.Model.selector_of_string selector with
           | Some parsed -> List.map (fun n -> n.Drive.Model.id) (Drive.Model.find tree parsed)
           | None -> Alcotest.failf "Drive rejects %s" selector
         in
         let expected =
           "\"nodes\":[" ^ String.concat "," (List.map string_of_int drive) ^ "]"
         in
         check_contains selector (agent (op "find" ~fields:[ ("selector", selector) ])) expected)
      [ "kind:button"; "text:count"; "kind:button&text:+"; "prop:text=Add";
        "prop:placeholder=What*"; "Add"; "kind:checkbox&text:notifications" ])

let boom_view _context _source _send =
  Lui_elements.column
    [ Lui_elements.button ~text:"Boom" ~on_press:(fun _ -> failwith "handler boom") [];
      Lui_elements.button ~text:"Fine" ~on_press:(fun _ -> ()) [] ]

let test_native_bridge () =
  let bridge = Lui_native_bridge.create "AgentTest" in
  let backend = Lui_native_bridge.backend bridge (Lui_protocol.generic_profile ()) in
  Alcotest.check_raises "no agent before boot"
    (Invalid_argument "AgentTest bridge is not started") (fun () ->
      ignore (Lui_native_bridge.agent bridge (op "hello")));
  let gallery = Lui_app.create backend Model.initial Model.update gallery_view in
  ignore (Lui_native_bridge.boot bridge gallery);
  let hello = Lui_native_bridge.agent bridge (op "hello") in
  Alcotest.(check bool) "a query is one reply line" false (String.contains hello '\n');
  check_contains "the bridge names the host" hello "\"host\":\"AgentTest\"";
  let pressed =
    Lui_native_bridge.agent bridge (op "press" ~fields:[ ("selector", "kind:button&text:+") ])
  in
  (match String.split_on_char '\n' pressed with
  | reply :: patches ->
    ok "press reply" reply;
    Alcotest.(check bool) "the action's patches follow the reply" true (patches <> []);
    List.iter (fun batch -> check_contains "patch batch" batch "\"ops\":") patches
  | [] -> Alcotest.fail "empty agent reply");
  let app = Lui_app.create backend () (fun model _ -> model) boom_view in
  ignore (Lui_native_bridge.boot bridge app);
  ok "a sound handler" (Lui_native_bridge.agent bridge (op "press" ~fields:[ ("selector", "Fine") ]));
  Alcotest.check_raises "a raising handler refuses the agent call"
    (Failure "handler boom") (fun () ->
      ignore (Lui_native_bridge.agent bridge (op "press" ~fields:[ ("selector", "Boom") ])));
  let diagnostic = Lui_native_bridge.take_failure bridge in
  check_contains "the refusal names the agent phase" diagnostic "\"phase\":\"agent\"";
  check_contains "and the handler's message" diagnostic "handler boom";
  ok "the agent answers after a refusal" (Lui_native_bridge.agent bridge (op "dump"));
  ignore (Lui_native_bridge.dispose bridge);
  Alcotest.check_raises "no agent after dispose"
    (Invalid_argument "AgentTest bridge is not started") (fun () ->
      ignore (Lui_native_bridge.agent bridge (op "hello")))

let tests =
  [ Alcotest.test_case "hello advertises the protocol" `Quick test_hello;
    Alcotest.test_case "tree, dump, find and prop" `Quick test_queries;
    Alcotest.test_case "actions dispatch through the runtime" `Quick test_actions;
    Alcotest.test_case "extension whole float events" `Quick
      test_extension_float_events_accept_whole_numbers;
    Alcotest.test_case "session evidence checkpoints and replay" `Quick test_session_evidence_and_replay;
    Alcotest.test_case "replay requires closed certification" `Quick test_replay_requires_closed_certification;
    Alcotest.test_case "why includes moved rows" `Quick test_why_includes_moved_rows;
    Alcotest.test_case "rejected requests change nothing" `Quick test_rejections_change_nothing;
    Alcotest.test_case "selectors match Drive's" `Quick test_selector_parity;
    Alcotest.test_case "native bridge entry" `Quick test_native_bridge ]
end


(* ---- tab strip (ADR 0008) ---- *)

let strip_fixture events =
  let view _context _model_source _send =
    Lui_tab_strip.tab_strip
      ~tabs:
        [ Lui_tab_strip.tab ~id:"a" ~title:"Alpha" ();
          Lui_tab_strip.tab ~id:"b" ~title:"Beta" ();
          Lui_tab_strip.tab ~id:"c" ~title:"Gamma" () ]
      ~selected:"a" ~tab_width:100
      ~on_tab_selected:(fun id -> events := `Selected id :: !events)
      ~on_tab_closed:(fun id -> events := `Closed id :: !events)
      ~on_tab_moved:(fun id index -> events := `Moved (id, index) :: !events)
      ()
  in
  let app =
    Lui_app.create (recording_backend ()) ()
      (fun model _action -> model)
      (fun ctx model send -> view ctx model send)
  in
  ignore (Lui_app.start app);
  flush_app app;
  app

let node_with_identifier identifier =
  List.find_map
    (function
     | Lui_protocol.SetProp (id, Lui_protocol.AccessibilityIdentifier,
                             Lui_protocol.StringValue value)
       when String.equal value identifier -> Some id
     | _ -> None)
    (all_ops ())

let detail x = { Lui_protocol.x; y = 4.; modifiers = 0; button = 0; target_class = "" }

let test_tab_strip_mount () =
  let events = ref [] in
  ignore (strip_fixture events);
  Alcotest.(check bool) "tab a mounted" true (node_with_identifier "tab-a" <> None);
  Alcotest.(check bool) "tab b mounted" true (node_with_identifier "tab-b" <> None);
  Alcotest.(check bool) "tab c mounted" true (node_with_identifier "tab-c" <> None)

let test_tab_strip_select_on_click () =
  let events = ref [] in
  let app = strip_fixture events in
  let node = Option.get (node_with_identifier "tab-b") in
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerDown (node, detail 10.)));
  flush_app app;
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerUp (node, detail 12.)));
  flush_app app;
  Alcotest.(check bool) "click selects" true
    (List.exists (function `Selected "b" -> true | _ -> false) !events)

let test_tab_strip_drag_reorder () =
  let events = ref [] in
  let app = strip_fixture events in
  let node = Option.get (node_with_identifier "tab-a") in
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerDown (node, detail 10.)));
  flush_app app;
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerMove (node, detail 260.)));
  flush_app app;
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerUp (node, detail 260.)));
  flush_app app;
  Alcotest.(check bool) "drag beyond two slots moves the tab" true
    (List.exists (function `Moved ("a", 2) -> true | _ -> false) !events);
  Alcotest.(check bool) "a drag is not a click" false
    (List.exists (function `Selected _ -> true | _ -> false) !events)

let test_tab_strip_drag_cancel () =
  let events = ref [] in
  let app = strip_fixture events in
  let node = Option.get (node_with_identifier "tab-a") in
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerDown (node, detail 10.)));
  flush_app app;
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerMove (node, detail 260.)));
  flush_app app;
  ignore (Lui_app.dispatch_event app (Lui_protocol.PointerCancel (node, detail 260.)));
  flush_app app;
  Alcotest.(check bool) "cancelled drag commits nothing" true (!events = [])

let () =
  Alcotest.run "lui"
    [
      ("clock", List.map (fun (name, test) ->
        Alcotest.test_case name `Quick test) Test_clock.tests);
      ("agent", Test_agent.tests);
      ("virtual row startup", List.map (fun (name, test) ->
        Alcotest.test_case name `Quick test) Virtual_rows_acceptance.startup_compat_tests);
      ("native virtual rows", List.map (fun (name, test) ->
        Alcotest.test_case name `Quick test) Virtual_rows_acceptance.native_host_tests);
      ("virtual rows", List.map (fun (name, test) ->
        Alcotest.test_case name `Quick test) Virtual_rows_acceptance.tests);
      ( "wire encoding",
        [ Alcotest.test_case "exact bytes and all operations" `Quick test_wire_encoding_exact_bytes;
          Alcotest.test_case "nonfinite entrypoints" `Quick test_wire_nonfinite_all_entrypoints;
          Alcotest.test_case "bounded large batch allocation" `Quick test_wire_large_batch_allocation ] );
      ("audit regressions", Test_audit.tests);
      ("multi-window", Test_multi_window.tests);
      ("navigation", [
        Alcotest.test_case "entry local states and function routes" `Quick test_navigation_entry_state;
        Alcotest.test_case "queued owner write versus stale host event" `Quick test_navigation_queued_stale;
        Alcotest.test_case "typed paths and duplicate identity" `Quick test_navigation_path;
        Alcotest.test_case "root, covered scopes and transition lifetime" `Quick test_navigation_retains;
        Alcotest.test_case "native back and synchronous reentry" `Quick test_navigation_back;
        Alcotest.test_case "invalid, echo and rejected proposals" `Quick test_navigation_rejects_invalid;
        Alcotest.test_case "rapid push/pop and graph replacement" `Quick test_navigation_rapid_and_switch;
        Alcotest.test_case "fallback retention and cleanup" `Quick test_navigation_fallback;
      ]);
      ( "app",
        [
          Alcotest.test_case "composer content sizing" `Quick test_composer_content_sizing;
          Alcotest.test_case "button mandatory identity" `Quick test_button_identity;
          Alcotest.test_case "empty label signal keeps fallback" `Quick
            test_button_label_signal_falls_back_when_empty;
          Alcotest.test_case "JSON button mandatory identity" `Quick test_json_view_button_identity;
          Alcotest.test_case "composer attachment preview and removal" `Quick test_composer_attachment_preview_and_remove;
          Alcotest.test_case "composer feedback above actions" `Quick test_composer_feedback_above_actions;
          Alcotest.test_case "composer separate input and square cards" `Quick test_composer_separate_input_and_cards;
          Alcotest.test_case "composer editing with busy action row" `Quick test_composer_editing_with_busy_action_row;
          Alcotest.test_case "ordered picked file batches" `Quick test_picked_files_batch;
          Alcotest.test_case "gallery composer batches" `Quick test_gallery_composer_batches;
          Alcotest.test_case "lifecycle" `Quick test_app_lifecycle;
          Alcotest.test_case "pending model reads" `Quick
            test_model_reads_pending_reductions;
          Alcotest.test_case "backend patches" `Quick
            test_backend_receives_patches;
          Alcotest.test_case "same-batch create+drop renumbers" `Quick
            test_same_batch_create_drop_renumbers;
          Alcotest.test_case "same-batch drop adjusts foreign move" `Quick
            test_same_batch_drop_adjusts_foreign_move;
          Alcotest.test_case "same-batch drop tracks foreign remove" `Quick
            test_same_batch_drop_tracks_foreign_remove;
          Alcotest.test_case "same-batch drop untracked aborts" `Quick
            test_same_batch_drop_untracked_aborts;
          Alcotest.test_case "same-batch drop poisoned parent aborts" `Quick
            test_same_batch_drop_poisoned_parent_aborts;
          Alcotest.test_case "large subtree drop is one detach" `Quick
            test_drop_large_subtree_is_one_detach;
        ] );
      ( "completion door",
        [ Alcotest.test_case "identity ordering cancellation and retirement" `Quick
            test_capability_door ] );
      ( "protocol",
        [
          Alcotest.test_case "choice label opacity" `Quick test_choice_label_opacity;
          Alcotest.test_case "padding edge prop family" `Quick test_padding_edge_props;
          Alcotest.test_case "margin prop family" `Quick test_margin_props;
          Alcotest.test_case "margin wire props" `Quick test_margin_wire_props;
          Alcotest.test_case "toast padding" `Quick test_toast_padding;
          Alcotest.test_case "helpers" `Quick test_protocol_helpers;
          Alcotest.test_case "menu-trigger rules" `Quick
            test_menu_trigger_rules;
          Alcotest.test_case "list suite rules" `Quick
            test_list_suite_rules;
          Alcotest.test_case "list item accessibility value" `Quick
            test_list_item_accessibility_value;
          Alcotest.test_case "file-picker rules" `Quick test_file_picker;
          Alcotest.test_case "vocab batch 2" `Quick test_vocab_batch2;
          Alcotest.test_case "media file rules" `Quick test_media_file_rules;
          Alcotest.test_case "media file mount" `Quick test_media_file_mount;
          Alcotest.test_case "edge/overlay/fit rules" `Quick
            test_edge_overlay_fit_rules;
          Alcotest.test_case "property matrix sync" `Quick
            test_property_matrix_sync;
          Alcotest.test_case "visual appearance props" `Quick
            test_visual_appearance_props;
          Alcotest.test_case "dialog chrome props" `Quick test_dialog_chrome_props;
          Alcotest.test_case "data-attrs protocol" `Quick
            test_data_attrs_protocol;
          Alcotest.test_case "finite float encoding" `Quick
            test_float_encoding_rejects_non_finite;
          Alcotest.test_case "responsive layout" `Quick test_responsive_layout;
          Alcotest.test_case "retained container size" `Quick test_retained_container_size;
          Alcotest.test_case "responsive overrides" `Quick test_responsive_overrides;
          Alcotest.test_case "Tailwind classes" `Quick test_tailwind_classes;
          Alcotest.test_case "Tailwind slots and grids" `Quick test_tailwind_slots_and_grids;
          Alcotest.test_case "Tailwind environment" `Quick test_tailwind_environment;
          Alcotest.test_case "Tailwind runtime" `Quick test_tailwind_runtime;
          Alcotest.test_case "clearing absent properties" `Quick test_clear_absent_properties;
          Alcotest.test_case "responsive properties" `Quick test_responsive_properties;
          Alcotest.test_case "shrink contract" `Quick test_shrink_contract;
          Alcotest.test_case "as protocol" `Quick test_as_protocol;
          Alcotest.test_case "data-attrs + as emit" `Quick
            test_data_attrs_and_as_emit;
        ] );
      ( "dyn",
        [
          Alcotest.test_case "root changed key resets host identity" `Quick
            (test_dynamic_root_key (Some "first") (Some "second") false);
          Alcotest.test_case "root added key resets host identity" `Quick
            (test_dynamic_root_key None (Some "second") false);
          Alcotest.test_case "root removed key resets host identity" `Quick
            (test_dynamic_root_key (Some "first") None false);
          Alcotest.test_case "root stable key retains host identity" `Quick
            (test_dynamic_root_key (Some "same") (Some "same") true);
          Alcotest.test_case "root replacement preserves an explicitly keyed descendant" `Quick
            (test_dynamic_root_key ~keyed_child:true (Some "first") (Some "second") false);
          Alcotest.test_case "root without key retains host identity" `Quick
            (test_dynamic_root_key None None true);
          Alcotest.test_case "equal skips remount" `Quick
            test_dyn_equal_skips_remount;
          Alcotest.test_case "default remounts" `Quick
            test_dyn_default_remounts;
          Alcotest.test_case "bare dyn as dyn branch" `Quick
            test_dyn_nested_bare;
          Alcotest.test_case "extension names allow underscore" `Quick
            test_extension_names_allow_underscore;
          Alcotest.test_case "remount swaps incompatible kind" `Quick
            test_dyn_remount_swaps_incompatible_kind;
          Alcotest.test_case "remount with extension node" `Quick
            test_dyn_remount_with_extension;
          Alcotest.test_case "nested dyn with extension node" `Quick
            test_nested_dyn_extension;
          Alcotest.test_case "aliases preserved across reconciles" `Quick
            test_alias_preserved_across_reconciles;
          Alcotest.test_case "keyed_radio mounts under group" `Quick
            test_keyed_radio_mounts_under_group;
          Alcotest.test_case "default (=) equal" `Quick
            test_dyn_default_equal;
          Alcotest.test_case "if_ test toggles" `Quick
            test_if_test_toggles;
          Alcotest.test_case "placeholder_signal updates in place" `Quick
            test_placeholder_signal_updates;
          Alcotest.test_case "owns derived source" `Quick
            test_dyn_shared_source_survives_remount;
          Alcotest.test_case "keyed source diffs" `Quick
            test_keyed_source;
          Alcotest.test_case "keyed mount failure keeps rows" `Quick
            test_keyed_mount_failure_keeps_previous_rows;
        ] );
      ( "accordion styling",
        [ Alcotest.test_case "public style class mounts" `Quick
            test_styled_accordion_mounts ] );
      ( "dispatch",
        [
          Alcotest.test_case "text navigation callbacks" `Quick test_text_navigation_callbacks;
          Alcotest.test_case "button navigation callback" `Quick test_button_navigation_callback;
          Alcotest.test_case "input blur callback" `Quick test_input_blur_callback;
          Alcotest.test_case "width container" `Quick test_width_container;
          Alcotest.test_case "pointer events" `Quick test_pointer_events;
          Alcotest.test_case "typed event payload decoders" `Quick test_typed_event_decoders;
          Alcotest.test_case "typed callback dispatch and malformed payloads" `Quick test_typed_callback_dispatch;
          Alcotest.test_case "extension whole float events" `Quick
            test_extension_float_events_accept_whole_numbers;
          Alcotest.test_case "pointer dispatch" `Quick test_pointer_dispatch;
          Alcotest.test_case "adaptive grid" `Quick test_adaptive_grid;
          Alcotest.test_case "pixel split echoes" `Quick test_split_pixel_echoes;
          Alcotest.test_case "value echoes dropped" `Quick
            test_dispatch_drops_value_echoes;
          Alcotest.test_case "unset default echoes dropped" `Quick
            test_dispatch_drops_unset_default_echoes;
          Alcotest.test_case "return to default is delivered" `Quick
            test_value_return_to_default_is_delivered;
        ] );
      ( "number stepper + sheet sizing",
        [
          Alcotest.test_case "props + value-changed" `Quick
            test_number_stepper_props;
          Alcotest.test_case "schema surface" `Quick
            test_number_stepper_schema;
          Alcotest.test_case "sheet detents + sizing" `Quick
            test_sheet_presentation_props;
        ] );
      ( "unflushed elision",
        [
          Alcotest.test_case "keyed replace elides" `Quick
            test_keyed_unflushed_replace;
          Alcotest.test_case "keyed replace scaling" `Quick
            test_keyed_unflushed_replace_scaling;
        ] );
      ( "scenarios",
        [
          Alcotest.test_case "drive scripts" `Quick test_drive_scenarios;
        ] );
      ( "theming",
        [
          Alcotest.test_case "mix sRGB" `Quick test_mix_srgb;
          Alcotest.test_case "theme_tokens_json" `Quick
            test_theme_tokens_json;
        ] );
      ( "glass buttons",
        [
          Alcotest.test_case "action callbacks" `Quick test_glass_button_actions;
          Alcotest.test_case "requires an action" `Quick
            test_glass_buttons_require_an_action;
          Alcotest.test_case "optional visible text" `Quick
            test_glass_button_text_is_optional;
          Alcotest.test_case "menu action" `Quick
            test_glass_button_menu_action;
        ] );
      ( "json_view",
        [
          Alcotest.test_case "render + events" `Quick test_json_view_render;
          Alcotest.test_case "removed line-break component" `Quick
            test_json_view_removed_line_break;
          Alcotest.test_case "Link actions" `Quick test_link_action;
          Alcotest.test_case "rich text containers" `Quick test_rich_text_containers;
          Alcotest.test_case "context-only leaf children" `Quick test_context_only_leaf_children;
          Alcotest.test_case "portable editor and virtual tuning" `Quick test_portable_editor_and_virtual_tuning;
          Alcotest.test_case "parse edge cases" `Quick test_json_view_parse;
          Alcotest.test_case "rectangle anchors" `Quick test_json_view_anchor_rect;
          Alcotest.test_case "conflicting modes recover" `Quick test_json_view_conflicting_modes;
        ] );
      ( "extension fingerprints",
        [
          Alcotest.test_case "canonical format" `Quick
            test_fingerprint_format;
          Alcotest.test_case "drift is caught" `Quick test_drift_is_caught;
        ] );
      ( "lui_ai",
        List.concat_map snd Test_lui_ai.tests );
      ( "split",
        [
          Alcotest.test_case "canonical fingerprints" `Quick
            test_split_fingerprints;
          Alcotest.test_case "host literals in sync" `Quick
            test_split_host_literals_in_sync;
          Alcotest.test_case "extension ops" `Quick test_split_extension_ops;
          Alcotest.test_case "event decoders" `Quick test_split_event_decoders;
          Alcotest.test_case "model reduce" `Quick test_split_model;
        ] );
      ( "tab_strip",
        [ Alcotest.test_case "mount renders tab rows" `Quick test_tab_strip_mount;
          Alcotest.test_case "click selects" `Quick test_tab_strip_select_on_click;
          Alcotest.test_case "drag reorders" `Quick test_tab_strip_drag_reorder;
          Alcotest.test_case "cancel commits nothing" `Quick test_tab_strip_drag_cancel ] );
    ]
