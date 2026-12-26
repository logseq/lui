open Lui_protocol
open Alcotest

let batch ops = { generation = 1; ops }

let test_rejected_runtime_batch_recovers () =
  let host = Lui_store.create () in
  let reject = ref false in
  let backend = { backend_profile = generic_profile ();
    apply_batch = (fun batch ->
      if !reject then false else (Lui_store.apply_batch host batch; true)) } in
  let runtime = Lui_runtime.create (Signal.scheduler ()) backend in
  let root = Lui_runtime.create_node runtime Column in
  let child = Lui_runtime.create_node runtime Text in
  let obsolete = Lui_runtime.create_node runtime Text in
  Lui_runtime.insert_child runtime root child 0;
  Lui_runtime.set_prop runtime child TextValue (StringValue "before");
  ignore (Lui_runtime.flush runtime);
  reject := true;
  Lui_runtime.drop_subtree runtime obsolete;
  Lui_runtime.set_prop runtime child TextValue (StringValue "after");
  check_raises "host rejects delta" (Invalid_argument "backend rejected patch batch")
    (fun () -> ignore (Lui_runtime.flush runtime));
  check bool "host still has old root" true (Lui_store.mem host obsolete);
  reject := false;
  ignore (Lui_runtime.flush runtime);
  let expected = Lui_store.create () in
  Lui_store.apply_batch expected (Lui_runtime.resync_batch runtime);
  check (list int) "host tree matches snapshot" (Lui_store.preorder expected)
    (Lui_store.preorder host);
  check int "no obsolete nodes survive" (Lui_store.node_count expected) (Lui_store.node_count host);
  check (option string) "latest property restored" (Some "after")
    (Lui_store.string_prop host child "text");
  check (list int) "child order restored" [child] (Lui_store.child_ids host root);
  Lui_runtime.set_prop runtime child TextValue (StringValue "later");
  ignore (Lui_runtime.flush runtime);
  check (option string) "later delta applies" (Some "later")
    (Lui_store.string_prop host child "text")

let apply t ops = Lui_store.apply_batch t (batch ops)

let test_create_and_insert () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Root);
      CreateNode (2, Column);
      CreateNode (3, Text);
      InsertChild (1, 2, 0);
      InsertChild (2, 3, 0) ];
  check int "nodes" 3 (Lui_store.node_count t);
  check (list int) "root children" [2] (Lui_store.child_ids t 1);
  check (list int) "col children" [3] (Lui_store.child_ids t 2);
  check (option int) "parent of 3" (Some 2) (Lui_store.parent t 3);
  check (list int) "preorder" [1; 2; 3] (Lui_store.preorder t)

let test_insert_order () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (10, Text); CreateNode (11, Text);
      CreateNode (12, Text);
      InsertChild (1, 10, 0); InsertChild (1, 11, 1); InsertChild (1, 12, 1) ];
  check (list int) "middle insert" [10; 12; 11] (Lui_store.child_ids t 1);
  let visited = ref [] in
  let found = Lui_store.exists_child t 1 (fun id ->
      visited := id :: !visited;
      id = 12)
  in
  check bool "middle child matches" true found;
  check (list int) "stop in sibling order" [10; 12] (List.rev !visited);
  List.iter (fun id ->
      check bool "missing or empty parent" false
        (Lui_store.exists_child t id (fun _ -> failwith "unexpected child")))
    [10; 99]

let test_move_child () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (10, Text); CreateNode (11, Text);
      InsertChild (1, 10, 0); InsertChild (1, 11, 1); MoveChild (1, 10, 1) ];
  check (list int) "moved" [11; 10] (Lui_store.child_ids t 1)

let test_move_across_parents () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); CreateNode (10, Text);
      InsertChild (1, 10, 0); InsertChild (2, 10, 0) ];
  check (list int) "old parent empty" [] (Lui_store.child_ids t 1);
  check (list int) "new parent" [10] (Lui_store.child_ids t 2);
  check (option int) "parent" (Some 2) (Lui_store.parent t 10)

let test_drop_subtree () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Row); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0) ];
  apply t [ DropNode 2 ];
  check int "nodes" 1 (Lui_store.node_count t);
  check (list int) "children" [] (Lui_store.child_ids t 1);
  check bool "gone" false (Lui_store.mem t 3);
  let dirty = Lui_store.drain_dirty t in
  check bool "drop marks removed id" true (List.mem 2 dirty);
  check bool "drop marks old parent" true (List.mem 1 dirty)

let test_props () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Button);
      SetProp (1, TextValue, StringValue "hi") ] ;
  (match Lui_store.string_prop t 1 "text" with
   | Some "hi" -> ()
   | _ -> fail "expected text prop");
  apply t [ RemoveProp (1, TextValue) ];
  check bool "prop removed" true (Lui_store.prop t 1 "text" = None)

let test_extension () =
  let t = Lui_store.create () in
  apply t [ CreateExtension (5, "chart", "fp1"); SetExtensionProp (5, "data", StringValue "x") ];
  check string "kind" "extension:chart" (Lui_store.kind t 5);
  check (option string) "ext id" (Some "chart") (Lui_store.ext_id t 5);
  (match Lui_store.string_prop t 5 "data" with
   | Some "x" -> ()
   | _ -> fail "expected ext prop");
  apply t [ RemoveExtensionProp (5, "data") ];
  check bool "ext prop removed" true (Lui_store.prop t 5 "data" = None)

let test_dirty () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); CreateNode (2, Text); InsertChild (1, 2, 0) ];
  let d1 = Lui_store.drain_dirty t |> List.sort compare in
  check (list int) "dirty set" [1; 2] d1;
  check (list int) "drained empty" [] (Lui_store.drain_dirty t);
  apply t [ SetProp (2, TextValue, StringValue "v") ];
  check (list int) "only touched" [2] (Lui_store.drain_dirty t)

(* Typed dirty masks: a paint-only prop reports only the paint bit, a
   layout prop reports layout|paint, and structure ops report
   structure. Consumers drain the same ids they always did — the mask
   rides along. *)
let test_dirty_masks () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); CreateNode (2, Text); InsertChild (1, 2, 0) ];
  ignore (Lui_store.drain_dirty_masked t);
  apply t [ SetProp (2, BackgroundValue, StringValue "#fff") ];
  (match Lui_store.drain_dirty_masked t with
   | [ (2, m) ] ->
     check bool "paint bit" true (Lui_store.mask_has m Lui_store.d_paint);
     check bool "no layout bit" false (Lui_store.mask_has m Lui_store.d_layout);
     check bool "no structure bit" false (Lui_store.mask_has m Lui_store.d_structure)
   | _ -> fail "expected one masked entry");
  apply t [ SetProp (2, WidthValue, IntValue 30) ];
  (match Lui_store.drain_dirty_masked t with
   | [ (2, m) ] ->
     check bool "layout bit" true (Lui_store.mask_has m Lui_store.d_layout);
     check bool "paint bit" true (Lui_store.mask_has m Lui_store.d_paint)
   | _ -> fail "expected one masked entry");
  apply t [ SetProp (2, DisplayValue, StringValue "none") ];
  (match Lui_store.drain_dirty_masked t with
   | [ (2, m) ] ->
     check bool "display is structure" true (Lui_store.mask_has m Lui_store.d_structure)
   | _ -> fail "expected one masked entry");
  (* masks accumulate across ops on one id *)
  apply t
    [ SetProp (2, BackgroundValue, StringValue "#000");
      SetProp (2, HeightValue, IntValue 10) ];
  (match Lui_store.drain_dirty_masked t with
   | [ (2, m) ] ->
     check bool "merged paint" true (Lui_store.mask_has m Lui_store.d_paint);
     check bool "merged layout" true (Lui_store.mask_has m Lui_store.d_layout)
   | _ -> fail "expected merged entry")

(* The layout revision moves only on geometry-relevant ops: paint churn
   leaves it (and therefore the layout memo) untouched. *)
let test_layout_rev () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); CreateNode (2, Text); InsertChild (1, 2, 0) ];
  let r0 = Lui_store.layout_rev t in
  check bool "mount bumps" true (r0 > 0);
  apply t [ SetProp (2, BackgroundValue, StringValue "#fff") ];
  check int "paint only" r0 (Lui_store.layout_rev t);
  apply t [ SetProp (2, ZIndex, IntValue 2) ];
  check int "z-index paint only" r0 (Lui_store.layout_rev t);
  apply t [ SetProp (1, IconOpacity, FloatValue 0.4) ];
  check int "icon opacity paint only" r0 (Lui_store.layout_rev t);
  apply t [ SetProp (2, AccessibilityLabel, StringValue "x") ];
  check int "a11y prop not layout" r0 (Lui_store.layout_rev t);
  apply t [ SetProp (2, WidthValue, IntValue 10) ];
  check bool "width bumps" true (Lui_store.layout_rev t > r0)

(* changes_since replays ops in order for a consumer cursor; an unknown
   revision still yields everything reachable. *)
let test_changes_since () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); CreateNode (2, Text); InsertChild (1, 2, 0) ];
  let rev = Lui_store.revision t in
  (match Lui_store.changes_since t rev with
   | Some [] -> ()
   | _ -> fail "expected no ops since head");
  apply t [ SetProp (2, TextValue, StringValue "a"); SetProp (2, WidthValue, IntValue 5) ];
  (match Lui_store.changes_since t rev with
   | Some [ SetProp (2, TextValue, StringValue "a"); SetProp (2, WidthValue, IntValue 5) ] -> ()
   | _ -> fail "expected the two SetProps in order");
  (match Lui_store.changes_since t 0 with
   | Some ops -> check bool "from scratch" true (List.length ops >= 5)
   | None -> fail "fresh journal covers rev 0")

(* O(N) wide removals: the intrusive child list detaches each child in
   O(1), so dropping 20k siblings one op at a time — or dropping their
   parent — stays linear. The old compacting array re-scanned the
   siblings per removal and took seconds here. *)
let test_wide_removal_complexity () =
  let n = 20_000 in
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column) ];
  apply t
    (List.concat_map
       (fun i -> [ CreateNode (10 + i, Text); InsertChild (1, 10 + i, i) ])
       (List.init n Fun.id));
  let t0 = Sys.time () in
  apply t (List.init n (fun i -> RemoveChild (1, 10 + i)));
  let remove_ms = (Sys.time () -. t0) *. 1000. in
  check (list int) "all detached" [] (Lui_store.child_ids t 1);
  (* Repopulate, then drop the whole subtree at once. *)
  apply t
    (List.concat_map
       (fun i -> [ CreateNode (10 + i, Text); InsertChild (1, 10 + i, i) ])
       (List.init n Fun.id));
  let t1 = Sys.time () in
  apply t [ DropNode 1 ];
  let drop_ms = (Sys.time () -. t1) *. 1000. in
  check int "dropped" 0 (Lui_store.node_count t);
  (* ~2ms at linear; the quadratic version needed ~seconds. *)
  check bool "remove under 500ms" true (remove_ms < 500.);
  check bool "drop under 500ms" true (drop_ms < 500.)

let test_root_ids () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); CreateNode (9, Text);
      InsertChild (1, 9, 0) ];
  check (list int) "roots" [1; 2] (Lui_store.root_ids t)

(* Bound preorder so a cycle cannot hang the suite. *)
let bounded_preorder t =
  let ids = ref [] in
  let n = ref 0 in
  (try
     Lui_store.iter_preorder t (fun id ->
       incr n;
       if !n > 32 then failwith "preorder loop";
       ids := id :: !ids)
   with Failure _ -> ());
  List.rev !ids

let test_ops_on_missing_are_ignored () =
  let t = Lui_store.create () in
  apply t [ SetProp (99, TextValue, StringValue "x"); RemoveProp (99, TextValue) ];
  check int "still empty" 0 (Lui_store.node_count t)

(* Gallery (and the runtime overlay) emit InsertChild(-1, root, 0). The
   parent is not a node; apply_op already no-ops, and apply_batch must
   too instead of aborting the mount. *)
let test_insert_under_missing_parent_is_noop () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); InsertChild (-1, 1, 0) ];
  check (list int) "stays a root" [1] (Lui_store.root_ids t);
  check (option int) "no parent" None (Lui_store.parent t 1);
  check (list int) "preorder" [1] (bounded_preorder t)

let test_structural_ops_on_missing_fail_atomically () =
  let t = Lui_store.create () in
  apply t [ CreateNode (1, Column); CreateNode (2, Text) ];
  check_raises "unknown child"
    (Invalid_argument
       "patch op 0 (InsertChild parent=1 child=99 index=0): unknown child")
    (fun () -> apply t [ InsertChild (1, 99, 0); SetProp (2, TextValue, StringValue "x") ]);
  check (option string) "later SetProp not applied" None
    (Lui_store.string_prop t 2 "text");
  check (list int) "tree unchanged" [1; 2] (bounded_preorder t);
  check_raises "unknown parent"
    (Invalid_argument
       "patch op 0 (RemoveChild parent=99 child=2): unknown parent")
    (fun () -> apply t [ RemoveChild (99, 2) ]);
  check_raises "unknown drop"
    (Invalid_argument "patch op 0 (DropNode 99): unknown node")
    (fun () -> apply t [ DropNode 99; SetProp (2, TextValue, StringValue "y") ]);
  check (option string) "drop batch did not apply props" None
    (Lui_store.string_prop t 2 "text")

let test_stale_remove_child_batch_rejected () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); CreateNode (3, Text);
      InsertChild (1, 3, 0) ];
  check_raises "wrong parent"
    (Invalid_argument
       "patch op 0 (RemoveChild parent=2 child=3): child is not attached to parent")
    (fun () ->
      apply t [ RemoveChild (2, 3); SetProp (3, TextValue, StringValue "x") ]);
  check (option int) "parent of 3 stays 1" (Some 1) (Lui_store.parent t 3);
  check (list int) "roots" [1; 2] (Lui_store.root_ids t);
  check (list int) "preorder" [1; 3; 2] (bounded_preorder t);
  check (option string) "text not applied" None (Lui_store.string_prop t 3 "text")

let test_drop_after_reparenting_in_batch () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); CreateNode (3, Text);
      CreateNode (4, Column); CreateNode (5, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0) ];
  let replace =
    [ MoveChild (4, 3, 0); InsertChild (2, 5, 0); CreateNode (1, Row) ]
  in
  check_raises "replacement drops newly attached descendants"
    (Invalid_argument "patch op 3 (DropNode 5): unknown node")
    (fun () -> apply t (replace @ [ DropNode 5 ]));
  check (list int) "rejected batch leaves the original tree" [1; 2; 3; 4; 5]
    (bounded_preorder t);
  apply t (replace @ [ CreateNode (5, Text); InsertChild (1, 5, 0) ]);
  check (list int) "replacement drops old descendants and preserves moved ones"
    [1; 5; 4; 3] (bounded_preorder t);
  check (option int) "moved node parent" (Some 4) (Lui_store.parent t 3)

let test_cyclic_insert_rejected () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); InsertChild (1, 2, 0) ];
  check_raises "cycle"
    (Invalid_argument
       "patch op 0 (InsertChild parent=2 child=1 index=0): child insertion would create a cycle")
    (fun () -> apply t [ InsertChild (2, 1, 0) ]);
  check (option int) "1 remains a root" None (Lui_store.parent t 1);
  check (list int) "preorder" [1; 2] (bounded_preorder t);
  check_raises "self insert"
    (Invalid_argument
       "patch op 0 (InsertChild parent=1 child=1 index=0): child insertion would create a cycle")
    (fun () -> apply t [ InsertChild (1, 1, 0) ])

(* H2: RemoveChild(parent, child) when child is not in that parent's
   list must not add the child to the root set. Doing so duplicates it
   in preorder (parent(3)=1 still, but 3 is also a root). *)
let test_stale_remove_child_keeps_real_parent () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Column); CreateNode (3, Text);
      InsertChild (1, 3, 0) ];
  Lui_store.apply_op t (RemoveChild (2, 3));
  check (option int) "parent of 3 stays 1" (Some 1) (Lui_store.parent t 3);
  check (list int) "child stays under 1" [3] (Lui_store.child_ids t 1);
  check (list int) "roots do not gain 3" [1; 2] (Lui_store.root_ids t);
  check (list int) "preorder visits 3 once" [1; 3; 2] (bounded_preorder t)

(* Recreate must drop the previous subtree: otherwise children of the
   old node stay in the table with parent=Some id while the replacement
   starts empty. *)
let test_create_replaces_drops_subtree () =
  let t = Lui_store.create () in
  apply t
    [ CreateNode (1, Column); CreateNode (2, Row); CreateNode (3, Text);
      InsertChild (1, 2, 0); InsertChild (2, 3, 0) ];
  check int "before" 3 (Lui_store.node_count t);
  apply t [ CreateNode (1, Stack) ];
  check int "after recreate" 1 (Lui_store.node_count t);
  check bool "old child gone" false (Lui_store.mem t 2);
  check bool "old grandchild gone" false (Lui_store.mem t 3);
  check string "kind replaced" "stack" (Lui_store.kind t 1);
  check (list int) "no children" [] (Lui_store.child_ids t 1);
  (* same for CreateExtension *)
  apply t
    [ CreateNode (10, Column); CreateNode (11, Text); InsertChild (10, 11, 0) ];
  apply t [ CreateExtension (10, "chart", "fp") ];
  check bool "ext child gone" false (Lui_store.mem t 11);
  check string "ext kind" "extension:chart" (Lui_store.kind t 10)

let test_extension_input_mask () =
  let t = Lui_store.create () in
  Lui_store.set_extension_prop_mask t ~identifier:"editor" ~property:"caret"
    (Lui_store.d_input lor Lui_store.d_paint);
  apply t [CreateExtension (1, "editor", "editor-fingerprint")];
  ignore (Lui_store.drain_dirty_masked t);
  let revision = Lui_store.layout_rev t in
  apply t [SetExtensionProp (1, "caret", IntValue 2)];
  check int "caret does not change layout" revision (Lui_store.layout_rev t);
  let dirty = List.assoc 1 (Lui_store.drain_dirty_masked t) in
  check bool "caret repaints" true (Lui_store.mask_has dirty Lui_store.d_paint);
  check bool "caret updates input" true (Lui_store.mask_has dirty Lui_store.d_input);
  apply t [RemoveExtensionProp (1, "caret")];
  check int "caret removal does not change layout" revision (Lui_store.layout_rev t);
  apply t [SetExtensionProp (1, "width", IntValue 40)];
  check bool "unknown extension props remain conservative" true
    (Lui_store.layout_rev t > revision);
  let other = Lui_store.create () in
  apply other [CreateExtension (1, "editor", "editor-fingerprint")];
  let before = Lui_store.layout_rev other in
  apply other [SetExtensionProp (1, "caret", IntValue 2)];
  check bool "classification belongs to the host store" true
    (Lui_store.layout_rev other > before)

let test_preorder_allocation () =
  let t = Lui_store.create () in
  for id = 1 to 6000 do
    Lui_store.apply_op t (CreateNode (id, Column));
    if id > 1 then Lui_store.apply_op t (InsertChild (id-1, id, 0))
  done;
  let before = Gc.allocated_bytes () in
  let ids = Lui_store.preorder t in
  let allocated = Gc.allocated_bytes () -. before in
  check (list int) "deep preorder stays ordered" (List.init 6000 (fun i -> i+1)) ids;
  check bool (Printf.sprintf "preorder allocation %.0f bytes" allocated) true (allocated < 512000.);
  let count = ref 0 in
  let visit _ = incr count in
  let before = Gc.allocated_bytes () in
  for _ = 1 to 20 do Lui_store.iter_preorder t visit done;
  let allocated = Gc.allocated_bytes () -. before in
  check int "every node visited once per pass" 120000 !count;
  check bool (Printf.sprintf "streamed traversal allocation %.0f bytes" allocated)
    true (allocated < 32768.)

let test_iter_preorder_order () =
  let t = Lui_store.create () in
  apply t [CreateNode (20, Column); CreateNode (1, Column); CreateNode (3, Text);
    CreateNode (2, Column); CreateNode (4, Text); InsertChild (1,2,0);
    InsertChild (1,3,1); InsertChild (2,4,0)];
  let collect ?root () =
    let ids = ref [] in
    Lui_store.iter_preorder ?root t (fun id -> ids := id :: !ids);
    List.rev !ids in
  check (list int) "forest root order and sibling order" [1;2;4;3;20] (collect ());
  check (list int) "rooted traversal excludes siblings" [2;4] (collect ~root:2 ());
  check (list int) "missing root visits nothing" [] (collect ~root:99 ());
  apply t [MoveChild (1,3,0)];
  check (list int) "updated sibling order" [1;3;2;4;20] (collect ())

let test_kind_lookup_allocation () =
  let t = Lui_store.create () in
  apply t [CreateNode (1, Column); CreateExtension (2, "editor", "editor-fingerprint")];
  check string "missing node kind" "" (Lui_store.kind t 99);
  check string "extension node kind" "extension:editor" (Lui_store.kind t 2);
  let correct = ref true in
  let before = Gc.allocated_bytes () in
  for _ = 1 to 10000 do
    if Lui_store.kind t 1 <> "column" then correct := false
  done;
  let allocated = Gc.allocated_bytes () -. before in
  check bool "ordinary node kind" true !correct;
  check bool (Printf.sprintf "kind lookup allocation %.0f bytes" allocated)
    true (allocated <= 1024.);
  apply t [DropNode 1];
  check string "dropped node kind" "" (Lui_store.kind t 1)

let read_store () =
  let t = Lui_store.create () in
  apply t [CreateNode (1, Column); CreateExtension (2, "editor", "fingerprint");
    InsertChild (1,2,0); SetExtensionProp (2,"flag",BoolValue true);
    SetExtensionProp (2,"label",StringValue "hello");
    SetExtensionProp (2,"amount",FloatValue 12.5);
    SetExtensionProp (2,"count",IntValue 7)];
  t

let test_read_lookup_allocation () =
  let t = read_store () in
  let correct = ref true in
  let before = Gc.allocated_bytes () in
  for _=1 to 10000 do
    if not (Lui_store.bool_prop t 2 "flag") || Lui_store.child_count t 1 <> 1
       || Lui_store.parent t 2 <> Some 1 || Lui_store.ext_id t 2 <> Some "editor"
    then correct := false
  done;
  let allocated = Gc.allocated_bytes () -. before in
  check bool "readers return the stored values" true !correct;
  check bool (Printf.sprintf "scalar and stored-option reads allocated %.0f bytes" allocated)
    true (allocated <= 1024.)

let test_property_lookup_allocation () =
  let t = read_store () in
  let correct = ref true in
  let before = Gc.allocated_bytes () in
  for _=1 to 10000 do
    if Lui_store.string_prop t 2 "label" <> Some "hello"
       || Lui_store.float_prop t 2 "amount" <> Some 12.5
       || Lui_store.int_prop t 2 "count" <> Some 7
       || Lui_store.prop t 2 "flag" <> Some (BoolValue true)
    then correct := false
  done;
  let allocated = Gc.allocated_bytes () -. before in
  check bool "typed and raw property values" true !correct;
  check bool (Printf.sprintf "property reads allocated %.0f bytes" allocated)
    true (allocated <= 800000.)

let test_read_lookup_missing () =
  let t = read_store () in
  List.iter (fun id ->
    List.iter (fun name ->
      check bool "missing or mistyped boolean" false (Lui_store.bool_prop t id name);
      check (option string) "missing or mistyped string" None (Lui_store.string_prop t id name);
      check (option (float 0.)) "missing or mistyped float" None (Lui_store.float_prop t id name);
      check (option int) "missing or mistyped integer" None (Lui_store.int_prop t id name)
    ) ["missing"]
  ) [2;99];
  check bool "string is not a boolean" false (Lui_store.bool_prop t 2 "label");
  check (option string) "boolean is not a string" None (Lui_store.string_prop t 2 "flag");
  check (option (float 0.)) "integer is not a float" None (Lui_store.float_prop t 2 "count");
  check (option int) "float is not an integer" None (Lui_store.int_prop t 2 "amount");
  apply t [DropNode 2];
  check (option int) "removed parent" None (Lui_store.parent t 2);
  check (option string) "removed extension" None (Lui_store.ext_id t 2);
  check int "removed child count" 0 (Lui_store.child_count t 2);
  check bool "removed property" true (Lui_store.prop t 2 "flag" = None)

let test_child_ids_allocation () =
  let store = Lui_store.create () in
  Lui_store.apply_op store (CreateNode (1,Column));
  for id = 2 to 10001 do
    Lui_store.apply_op store (CreateNode (id,Text));
    Lui_store.apply_op store (InsertChild (1,id,id-2))
  done;
  let parent = Option.get (Lui_store.find_opt store 1) in
  let expected = List.init 10000 (fun i -> i+2) in
  let within_budget = ref true in
  List.iter (fun (label,read) ->
    let before = Gc.allocated_bytes () in
    let ids = read () in
    let allocated = Gc.allocated_bytes () -. before in
    Printf.printf "%s for 10000 children allocated %.0f bytes\n%!" label allocated;
    check (list int) label expected ids;
    if allocated > 524288. then within_budget := false
  ) ["node children",(fun () -> Lui_store.node_children parent);
     "child IDs",(fun () -> Lui_store.child_ids store 1)];
  check bool "child IDs avoid an intermediate node list" true !within_budget

let () =
  run "lui_store"
    [ ("tree",
       [ test_case "create+insert" `Quick test_create_and_insert;
         test_case "runtime rejection resync replaces mirror" `Quick test_rejected_runtime_batch_recovers;
         test_case "insert order" `Quick test_insert_order;
         test_case "move" `Quick test_move_child;
         test_case "move across parents" `Quick test_move_across_parents;
         test_case "drop subtree" `Quick test_drop_subtree;
         test_case "recreate drops subtree" `Quick
           test_create_replaces_drops_subtree;
         test_case "roots" `Quick test_root_ids;
         test_case "stale RemoveChild keeps real parent" `Quick
           test_stale_remove_child_keeps_real_parent;
         test_case "stale RemoveChild batch rejected" `Quick
           test_stale_remove_child_batch_rejected;
         test_case "drop after reparenting in batch" `Quick
           test_drop_after_reparenting_in_batch;
         test_case "cyclic insert rejected" `Quick test_cyclic_insert_rejected;
         test_case "structural ops on missing fail atomically" `Quick
           test_structural_ops_on_missing_fail_atomically;
         test_case "insert under missing parent is a no-op" `Quick
           test_insert_under_missing_parent_is_noop;
         test_case "preorder allocation" `Quick test_preorder_allocation;
         test_case "streamed preorder order" `Quick test_iter_preorder_order;
         test_case "kind lookup allocation" `Quick test_kind_lookup_allocation;
         test_case "child ID allocation" `Quick test_child_ids_allocation ]);
      ("props",
       [ test_case "set/remove" `Quick test_props;
         test_case "extension" `Quick test_extension;
         test_case "scalar lookup allocation" `Quick test_read_lookup_allocation;
         test_case "property lookup allocation" `Quick test_property_lookup_allocation;
         test_case "missing lookups" `Quick test_read_lookup_missing ]);
      ("dirty",
       [ test_case "drain" `Quick test_dirty;
         test_case "typed masks" `Quick test_dirty_masks;
         test_case "extension input mask" `Quick test_extension_input_mask;
         test_case "layout rev" `Quick test_layout_rev;
         test_case "changes since" `Quick test_changes_since;
         test_case "wide removal complexity" `Quick test_wide_removal_complexity;
         test_case "missing ids ignored" `Quick test_ops_on_missing_are_ignored ]) ]
