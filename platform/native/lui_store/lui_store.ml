(* Retained mirror of LUI patch batches for the native backend.

   The store keeps the node tree the patch stream describes and marks
   nodes dirty as their props or children change, so paint and layout
   can invalidate incrementally. Kinds and props are keyed by their wire
   names (Lui_wire_schema names), matching the convention used elsewhere
   so a prop lookup like [bool_prop t id "enabled"] reads the same key
   every backend sees.

   Children are an intrusive doubly-linked list: a child detaches in
   O(1) through its own sibling links (no parent-wide scan), appends
   stay O(1) through the tail pointer, and index inserts walk from the
   nearer end. A wide parent losing N children one op at a time is
   O(N) total instead of the O(N^2) a compacting array paid. *)

open Lui_protocol

(* ---------- typed dirty masks ----------

   Every applied op tags the nodes it touched with a bitmask naming the
   pipeline stages that must see the change. [drain_dirty] keeps its
   flat id-list contract for existing consumers; masked drains let
   layout and paint pick only the work a change actually needs. *)

type dirty_mask = int

let d_structure = 0x01 (* produced child set/order changed *)
let d_layout = 0x02 (* own flex style or measure inputs changed *)
let d_paint = 0x04 (* scene ops changed *)
let d_semantics = 0x08 (* a11y tree *)
let d_input = 0x10 (* focus/selection/interactive state *)
(* A prop that flows into the styles or order of the node's *children*
   (grid [columns], split [value], edge-inset [edge]): layout must
   re-derive produced children, not just the node's own style. *)
let d_layout_kids = 0x20
let d_all = 0x3f

let mask_has m f = m land f <> 0

(* The props [Lui_layout] reads, directly or through a parent. Keep in
   sync with style_of/adjust/text_of/ordered_child_ids/refine_popups. *)
let layout_prop_names =
  [ "border-width"; "alignment"; "anchor"; "anchor-target"; "anchor-rect"; "accessibility-identifier"; "anchor-alignment"; "anchor-offset"; "anchor-alignment-offset"; "collision-padding"; "x"; "y";
    "columns"; "container-query"; "container-relative-frame"; "container-relative-frame-inset";
    "cross"; "main"; "description"; "edge"; "flex-basis"; "flex-layout"; "flex-wrap"; "gap"; "row-gap";
    "column-gap"; "grid-column-span"; "grid-template-columns"; "grid-template-rows"; "grid-row-span"; "grow";
    "width"; "height"; "min-width"; "min-height"; "max-width";
    "max-height"; "width-viewport"; "height-viewport";
    "min-width-viewport"; "min-height-viewport"; "max-width-viewport";
    "max-height-viewport";
    "icon"; "inset"; "inset-top"; "inset-right"; "inset-bottom";
    "inset-left"; "label"; "margin"; "margin-top"; "margin-right";
    "margin-bottom"; "margin-left"; "margin-horizontal"; "margin-vertical";
    "orientation"; "overflow"; "overscan"; "padding"; "padding-horizontal";
    "padding-vertical"; "padding-top"; "padding-right"; "padding-bottom"; "padding-left"; "placeholder"; "position"; "selected"; "size";
    "text"; "title"; "value"; "first-pane-width"; "item-extent"; "style-class";
    "shrink" ]

let layout_props =
  let t = Hashtbl.create 64 in
  List.iter (fun n -> Hashtbl.replace t n ()) layout_prop_names;
  t

(* Props whose change ripples into produced children. [display] is the
   only prop that rewrites the produced set itself (none/contents lift);
   the three rest restyle or reorder the children a parent produced. *)
let child_prop_names = [ "columns"; "grid-column-span"; "grid-row-span"; "grid-template-columns"; "grid-template-rows"; "container-query"; "value"; "first-pane-width"; "edge" ]
let child_props =
  let t = Hashtbl.create 8 in
  List.iter (fun n -> Hashtbl.replace t n ()) child_prop_names;
  t

(* Pure-paint props: consumed by paint/hit-test, never by style_of or
   the measure text. Only names verified absent from [layout_props] may
   live here — a wrong entry produces a stale layout, so the list is
   kept deliberately narrow; anything unlisted falls through to the
   conservative layout|paint default. *)
let paint_prop_names =
  [ "background"; "foreground"; "opacity"; "icon-opacity"; "shadow"; "corner-radius"; "paint-ops";
    "border-color"; "border-style"; "z-index"; "layer";
    "position-duration"; "position-easing"; "spring-response"; "spring-damping";
    "cursor"; "caret-color"; "tint"; "image"; "name"; "src"; "fit";
    "blend-mode"; "secure"; "variant"; "placement";
    "autofocus"; "submit-on-enter"; "scroll-x"; "scroll-y";
    "key"; "id"; "class" ]

let paint_props =
  let t = Hashtbl.create 64 in
  List.iter (fun n -> Hashtbl.replace t n ()) paint_prop_names;
  t

(* Paint props the a11y tree also mirrors (visibility, control state,
   links): they repaint and re-semantize but never move geometry. *)
let paint_sem_prop_names =
  [ "visible"; "checked"; "indeterminate"; "href"; "target"; "rel";
    "draggable"; "drop-target"; "tooltip" ]

let paint_sem_props =
  let t = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.replace t n ()) paint_sem_prop_names;
  t

(* Interactive-state channels. Hover/pressed/selected/disabled state
   variants are paint-only (the bare "selected" stays layout: a drawer's
   selected prop moves it in and out of popup flow). *)
let state_prefixes = [ "hover-"; "pressed-"; "selected-"; "disabled-"; "focus-" ]

let rec prefix_chars_equal s prefix i len =
  i = len || (s.[i] = prefix.[i] && prefix_chars_equal s prefix (i + 1) len)

let has_prefix s prefix =
  let len = String.length prefix in
  String.length s >= len && prefix_chars_equal s prefix 0 len

(* Semantics-only props: the a11y tree cares, paint and layout do not. *)
let semantics_prop_names =
  [ "accessibility-label"; "accessibility-value"; "accessibility-identifier"; "expanded";
    "level"; "sort" ]

let semantics_props =
  let t = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.replace t n ()) semantics_prop_names;
  t

(* Focus/selection/input-channel props. *)
let input_prop_names =
  [ "enabled"; "disabled"; "focus"; "focused"; "selection";
    "selection-start"; "selection-end"; "input-mode"; "read-only";
    "pointer-capture"; "pointer-down-enabled"; "context-menu-enabled";
    "toggle-detail-enabled"; "focus-within-enabled" ]

let input_props =
  let t = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.replace t n ()) input_prop_names;
  t

(* Wire prop name -> dirty mask. Unknown and extension props land on
   the conservative default: a missed layout bit is a stale frame, a
   superfluous one only costs a style recompute. *)
let mask_of_prop name : dirty_mask =
  if name = "inert" then d_input lor d_semantics
  else if name = "display" || name = "anchor-target" || name = "anchor-rect" then d_structure lor d_layout lor d_paint
  (* Menu semantics change surface bounds, clipping, and child shrink. *)
  else if name = "role" then d_layout_kids lor d_layout lor d_paint lor d_semantics
  else if Hashtbl.mem child_props name then d_layout_kids lor d_layout lor d_paint
  else if Hashtbl.mem layout_props name then d_layout lor d_paint
  else if name = "alt" then d_layout lor d_paint lor d_semantics
  else if Hashtbl.mem semantics_props name then d_semantics
  else if Hashtbl.mem input_props name then d_input lor d_paint lor d_semantics
  else if List.exists (has_prefix name) state_prefixes then d_paint lor d_semantics
  else if Hashtbl.mem paint_sem_props name then d_paint lor d_semantics
  else if Hashtbl.mem paint_props name then d_paint
  else d_layout lor d_paint

(* ---------- store ---------- *)

type node = {
  id : int;
  kind : string; (* node_kind_name, or "extension:<identifier>" *)
  mutable ext_id : string option;
  props : (string, wire_value) Hashtbl.t;
  mutable parent : int option;
  (* Intrusive child list: [first_child]/[last_child] own the endpoints,
     [prev_sib]/[next_sib] let a child unlink itself in O(1). *)
  mutable first_child : node option;
  mutable last_child : node option;
  mutable child_count : int;
  mutable prev_sib : node option;
  mutable next_sib : node option;
  mutable revision : int; (* last store revision that touched this node *)
}

type t = {
  nodes : (int, node) Hashtbl.t;
  identifiers : (string, int) Hashtbl.t;
  anchor_targets : (int, string) Hashtbl.t;
  tooltips : (int, unit) Hashtbl.t;
  toasts : (int, unit) Hashtbl.t;
  roots : (int, unit) Hashtbl.t;
    (* Ids whose node is stored with no live parent — kept
       incrementally so [root_ids] does not fold the whole table on
       every paint. *)
  dirty : (int, dirty_mask) Hashtbl.t;
  extension_masks : (string * string, dirty_mask) Hashtbl.t;
  mutable generation : int;
  mutable revision : int;
  (* Bumped only by ops that can move geometry (structure, layout and
     layout-kids bits). The layout memo keys on it so pure paint churn
     leaves the flex mirror untouched. *)
  mutable layout_rev : int;
  journal_revs : int array;
  journal_ops : patch_op array;
  mutable journal_start : int;
  mutable journal_len : int;
  (* Journal completeness: every op whose [crev] exceeds
     [journal_base] is queued. When the cap drops entries the base moves
     to the oldest surviving revision, so [changes_since] for an older
     cursor reports [None] and the consumer rebuilds. *)
  mutable journal_base : int;
}

let journal_cap = 8192

let create () =
  { nodes = Hashtbl.create 64; identifiers = Hashtbl.create 16; anchor_targets = Hashtbl.create 4; tooltips = Hashtbl.create 4; roots = Hashtbl.create 8;
    toasts = Hashtbl.create 4;
    dirty = Hashtbl.create 64; extension_masks = Hashtbl.create 16;
    generation = 0; revision = 0; layout_rev = 0;
    journal_revs = Array.make journal_cap 0;
    journal_ops = Array.make journal_cap (DropNode (-1));
    journal_start = 0; journal_len = 0; journal_base = -1 }

let set_extension_prop_mask t ~identifier ~property mask =
  Hashtbl.replace t.extension_masks (identifier, property) mask

let extension_prop_mask t (node : node) name =
  match node.ext_id with
  | Some identifier ->
    (match Hashtbl.find_opt t.extension_masks (identifier, name) with
     | Some mask -> mask
     | None -> d_all)
  | None -> d_all

let node_count t = Hashtbl.length t.nodes
let generation t = t.generation
let revision t = t.revision
let layout_rev t = t.layout_rev
let find_opt t id = Hashtbl.find_opt t.nodes id
let mem t id = Hashtbl.mem t.nodes id

(* Ops newer than [rev], oldest first. [None] when the journal no
   longer reaches back to [rev] — the caller must resync wholesale.
   Passing the store's current revision yields [Some []]. *)
let changes_since t rev : patch_op list option =
  if rev < t.journal_base then None
  else begin
    let ops = ref [] in
    for offset = t.journal_len - 1 downto 0 do
      let index = (t.journal_start + offset) mod journal_cap in
      if t.journal_revs.(index) > rev then
        ops := t.journal_ops.(index) :: !ops
    done;
    Some !ops
  end

(* Every store mutation ends here: revision bumps once per mark so a
   batch of marks keeps a strictly increasing clock. *)
let note_dirty t id m =
  t.revision <- t.revision + 1;
  if m land (d_structure lor d_layout lor d_layout_kids) <> 0 then
    t.layout_rev <- t.layout_rev + 1;
  let merged =
    match Hashtbl.find t.dirty id with
    | old -> old lor m
    | exception Not_found -> m
  in
  Hashtbl.replace t.dirty id merged

let mark_dirty_node_mask t (n : node) m =
  note_dirty t n.id m;
  n.revision <- t.revision

let mark_dirty_mask t id m =
  note_dirty t id m;
  match Hashtbl.find_opt t.nodes id with
  | Some (n : node) -> n.revision <- t.revision
  | None -> ()

(* Ids touched since the last drain, in application order (unstable). *)
let drain_dirty t =
  let ids = Hashtbl.fold (fun id _ acc -> id :: acc) t.dirty [] in
  Hashtbl.reset t.dirty;
  List.sort compare ids

(* Same drain, with the accumulated mask per id. *)
let drain_dirty_masked t =
  let ids = Hashtbl.fold (fun id m acc -> (id, m) :: acc) t.dirty [] in
  Hashtbl.reset t.dirty;
  List.sort (fun a b -> compare (fst a) (fst b)) ids

let peek_dirty t id = Hashtbl.mem t.dirty id
let peek_dirty_mask t id = Option.value ~default:0 (Hashtbl.find_opt t.dirty id)

let new_node id kind =
  { id; kind; ext_id = None; props = Hashtbl.create 8; parent = None;
    first_child = None; last_child = None; child_count = 0;
    prev_sib = None; next_sib = None; revision = 0 }

(* ---------- intrusive child list ---------- *)

let map_children f n =
  (* Iterative walk + one reverse: a 100k-wide sibling list must not
     recurse per element. *)
  let acc = ref [] in
  let cur = ref n.first_child in
  while !cur <> None do
    let c = Option.get !cur in
    acc := f c :: !acc;
    cur := c.next_sib
  done;
  List.rev !acc

let node_children_list n = map_children Fun.id n

(* Detach [c] from its recorded parent's list. O(1): the sibling links
   carry the position. Callers fix [c.parent] themselves — this only
   cuts the links. *)
let unlink (p : node) (c : node) =
  (match c.prev_sib with
   | Some s -> s.next_sib <- c.next_sib
   | None -> p.first_child <- c.next_sib);
  (match c.next_sib with
   | Some s -> s.prev_sib <- c.prev_sib
   | None -> p.last_child <- c.prev_sib);
  p.child_count <- p.child_count - 1;
  c.prev_sib <- None;
  c.next_sib <- None

let push_back (p : node) (c : node) =
  c.prev_sib <- p.last_child;
  c.next_sib <- None;
  (match p.last_child with
   | Some l -> l.next_sib <- Some c
   | None -> p.first_child <- Some c);
  p.last_child <- Some c;
  p.child_count <- p.child_count + 1

let push_front (p : node) (c : node) =
  c.next_sib <- p.first_child;
  c.prev_sib <- None;
  (match p.first_child with
   | Some f -> f.prev_sib <- Some c
   | None -> p.last_child <- Some c);
  p.first_child <- Some c;
  p.child_count <- p.child_count + 1

(* Insert before the element at [index], clamped like list insert_at:
   i <= 0 prepends, i >= count appends. Walks from the nearer end. *)
let insert_at (p : node) (c : node) index =
  if index <= 0 then push_front p c
  else if index >= p.child_count then push_back p c
  else begin
    let rec nth_front i n =
      match (i, n) with
      | 0, cur -> cur
      | i, Some cur -> nth_front (i - 1) cur.next_sib
      | _, None -> None
    in
    let rec nth_back i n =
      match (i, n) with
      | 0, cur -> cur
      | i, Some cur -> nth_back (i + 1) cur.prev_sib
      | _, None -> None
    in
    (* Walk to the node currently at [index]. *)
    let target =
      if index <= p.child_count / 2 then nth_front index p.first_child
      else nth_back (index - p.child_count + 1) p.last_child
    in
    match target with
    | Some at ->
      c.prev_sib <- at.prev_sib;
      c.next_sib <- Some at;
      (match at.prev_sib with
       | Some s -> s.next_sib <- Some c
       | None -> p.first_child <- Some c);
      at.prev_sib <- Some c;
      p.child_count <- p.child_count + 1
    | None -> push_back p c
  end

let find_identifier t identifier = Hashtbl.find_opt t.identifiers identifier
let iter_anchor_targets t f = Hashtbl.iter (fun id _ -> f id) t.anchor_targets
let iter_tooltips t f = Hashtbl.iter (fun id _ -> f id) t.tooltips
let iter_toasts t f = Hashtbl.iter (fun id _ -> f id) t.toasts
let has_toasts t = Hashtbl.length t.toasts > 0

let forget_identifier t node =
  match Hashtbl.find_opt node.props "accessibility-identifier" with
  | Some (StringValue identifier) ->
      if Hashtbl.find_opt t.identifiers identifier = Some node.id then
        Hashtbl.remove t.identifiers identifier
  | _ -> ()

let record_identifier t node =
  match Hashtbl.find_opt node.props "accessibility-identifier" with
  | Some (StringValue identifier) ->
      Hashtbl.replace t.identifiers identifier node.id
  | _ -> ()

(* Drop a subtree: remove every descendant from the table and unlink the
   node from its parent. Marks the parent's children changed and every
   removed id dirty so repaint can forget it. Children are detached
   from the doomed parent in O(1) each by clearing their parent link
   before the recursive drop — the parent's list is discarded wholesale
   rather than unlinked child by child. *)
let rec drop t id =
  match Hashtbl.find_opt t.nodes id with
  | None -> ()
  | Some node ->
    List.iter
      (fun (c : node) ->
        c.parent <- None;
        drop t c.id)
      (node_children_list node);
    node.first_child <- None;
    node.last_child <- None;
    node.child_count <- 0;
    (match node.parent with
     | Some pid -> (
       match Hashtbl.find_opt t.nodes pid with
       | Some p ->
         unlink p node;
         mark_dirty_node_mask t p (d_structure lor d_layout lor d_paint)
       | None -> ())
     | None -> ());
    Hashtbl.remove t.anchor_targets id;
    Hashtbl.remove t.tooltips id;
    Hashtbl.remove t.toasts id;
    forget_identifier t node;
    Hashtbl.remove t.nodes id;
    Hashtbl.remove t.roots id;
    mark_dirty_mask t id (d_structure lor d_paint)

(* Walk [id]'s parent chain looking for [ancestor]. Used to reject
   InsertChild/MoveChild ops that would close a cycle and hang
   [iter_preorder]. *)
let rec is_ancestor t ancestor id =
  match Hashtbl.find_opt t.nodes id with
  | Some n -> (
    match n.parent with
    | Some p when p = ancestor -> true
    | Some p -> is_ancestor t ancestor p
    | None -> false)
  | None -> false

(* Insert child at index within parent, detaching it from its previous
   parent first so a move never leaves the id listed twice.

   The detach consults the child's recorded parent instead of scanning
   the target's children: [c.parent = None] means the id sits in no
   child list, so the common first-attach path skips any walk. *)
let insert_child t parent child index =
  if parent = child then invalid_arg "child insertion would create a cycle";
  match (Hashtbl.find_opt t.nodes parent, Hashtbl.find_opt t.nodes child) with
  | Some p, Some c ->
    (* A leaf cannot already contain [parent], so the common leaf insertion
       does not need to walk [parent]'s ancestor chain. *)
    if c.child_count > 0 && is_ancestor t child parent then
      invalid_arg "child insertion would create a cycle";
    (match c.parent with
     | Some pid -> (
       match Hashtbl.find_opt t.nodes pid with
       | Some op ->
         unlink op c;
         if pid <> parent then
           mark_dirty_node_mask t op (d_structure lor d_layout lor d_paint)
       | None -> ())
     | None -> ());
    insert_at p c index;
    c.parent <- Some parent;
    Hashtbl.remove t.roots child;
    mark_dirty_node_mask t p (d_structure lor d_layout lor d_paint);
    mark_dirty_node_mask t c (d_structure lor d_paint)
  | _ -> ()

let journal_push t op =
  (* Fixed-capacity ring: overwriting the oldest slot avoids allocating a
     journal record and queue cell for every patch op. [journal_base]
     still advances to the overwritten entry's revision, preserving the
     same completeness contract as the queue implementation. *)
  if t.journal_len = journal_cap then begin
    t.journal_base <- t.journal_revs.(t.journal_start);
    t.journal_revs.(t.journal_start) <- t.revision;
    t.journal_ops.(t.journal_start) <- op;
    t.journal_start <- (t.journal_start + 1) mod journal_cap
  end else begin
    let index = (t.journal_start + t.journal_len) mod journal_cap in
    t.journal_revs.(index) <- t.revision;
    t.journal_ops.(index) <- op;
    t.journal_len <- t.journal_len + 1
  end

let apply_op t = function
  | CreateNode (id, k) as op ->
    (* Recreate must drop the previous subtree first: a bare
       Hashtbl.replace leaves former children with parent=Some id while
       the new node starts with an empty child list — orphans. *)
    if Hashtbl.mem t.nodes id then drop t id;
    let kind_name = Lui_wire_schema.node_kind_name k in
    let n = new_node id kind_name in
    Hashtbl.replace t.nodes id n;
    if kind_name = "tooltip" then Hashtbl.replace t.tooltips id ();
    if kind_name = "toast" then Hashtbl.replace t.toasts id ();
    Hashtbl.replace t.roots id ();
    mark_dirty_node_mask t n d_all;
    journal_push t op
  | CreateExtension (id, identifier, _fp) as op ->
    if Hashtbl.mem t.nodes id then drop t id;
    let n = new_node id ("extension:" ^ identifier) in
    n.ext_id <- Some identifier;
    Hashtbl.replace t.nodes id n;
    Hashtbl.replace t.roots id ();
    mark_dirty_node_mask t n d_all;
    journal_push t op
  | (DropNode id | DetachSubtree id) as op ->
    drop t id;
    journal_push t op
  | SetProp (id, p, v) as op -> (
    let name = Lui_wire_schema.property_name p in
    match Hashtbl.find_opt t.nodes id with
    | Some n ->
      if p = AccessibilityIdentifier then forget_identifier t n;
      Hashtbl.replace n.props name v;
      if p = AccessibilityIdentifier then record_identifier t n;
      (match p, v with
       | AnchorTarget, StringValue identifier ->
           Hashtbl.replace t.anchor_targets id identifier
       | _ -> ());
      let base_mask = mask_of_prop name in
      let mask = if (p = Inert || p = Visible) && Hashtbl.length t.anchor_targets > 0
        then base_mask lor d_layout else base_mask in
      mark_dirty_node_mask t n mask
    | None -> ());
    journal_push t op
  | RemoveProp (id, p) as op -> (
    let name = Lui_wire_schema.property_name p in
    match Hashtbl.find_opt t.nodes id with
    | Some n ->
      if p = AccessibilityIdentifier then forget_identifier t n;
      if p = AnchorTarget then Hashtbl.remove t.anchor_targets id;
      Hashtbl.remove n.props name;
      let base_mask = mask_of_prop name in
      let mask = if (p = Inert || p = Visible) && Hashtbl.length t.anchor_targets > 0
        then base_mask lor d_layout else base_mask in
      mark_dirty_node_mask t n mask
    | None -> ());
    journal_push t op
  | SetExtensionProp (id, name, v) as op -> (
    match Hashtbl.find_opt t.nodes id with
    | Some n ->
      Hashtbl.replace n.props name v;
      mark_dirty_node_mask t n (extension_prop_mask t n name)
    | None -> ());
    journal_push t op
  | RemoveExtensionProp (id, name) as op -> (
    match Hashtbl.find_opt t.nodes id with
    | Some n ->
      Hashtbl.remove n.props name;
      mark_dirty_node_mask t n (extension_prop_mask t n name)
    | None -> ());
    journal_push t op
  | (InsertChild (parent, child, index) | MoveChild (parent, child, index)) as op ->
    insert_child t parent child index;
    journal_push t op
  | RemoveChild (parent, child) as op -> (
    match (Hashtbl.find_opt t.nodes parent, Hashtbl.find_opt t.nodes child) with
    | Some p, Some c ->
      let unlinked =
        if c.parent = Some parent then (
          unlink p c;
          c.parent <- None;
          true)
        else begin
          (* Defensive scan: the child claims a different parent but the
             op names this one — walk the list and cut any matching link
             so a stale record cannot leave the id listed twice. Only
             clear the parent link when a link was actually cut: when the
             child is not in this list at all it still sits in its real
             parent's list, and dropping [c.parent] would leave it
             reachable both there and as a root. *)
          let cut = ref false in
          let rec scan prev cur =
            match cur with
            | None -> ()
            | Some c' ->
              if c'.id = child then (
                let next = c'.next_sib in
                (match prev with
                 | Some s -> s.next_sib <- next
                 | None -> p.first_child <- next);
                (match next with
                 | Some s -> s.prev_sib <- prev
                 | None -> p.last_child <- prev);
                p.child_count <- p.child_count - 1;
                c'.prev_sib <- None;
                c'.next_sib <- None;
                c'.parent <- None;
                cut := true)
              else scan cur c'.next_sib
          in
          scan None p.first_child;
          !cut
        end
      in
      (* H2: a stale RemoveChild that unlinked nothing must not promote
         the child to the forest roots — that duplicates it in preorder
         while parent(child) still names the real parent. *)
      if unlinked then begin
        Hashtbl.replace t.roots child ();
        mark_dirty_node_mask t p (d_structure lor d_layout lor d_paint);
        mark_dirty_node_mask t c (d_structure lor d_paint)
      end
    | _ -> ());
    journal_push t op

let describe_op = function
  | CreateNode (node, _) -> Printf.sprintf "CreateNode %d" node
  | CreateExtension (node, identifier, _) ->
    Printf.sprintf "CreateExtension %d %s" node identifier
  | DropNode node -> Printf.sprintf "DropNode %d" node
  | DetachSubtree node -> Printf.sprintf "DetachSubtree node=%d" node
  | SetProp (node, _, _) -> Printf.sprintf "SetProp %d" node
  | RemoveProp (node, _) -> Printf.sprintf "RemoveProp %d" node
  | SetExtensionProp (node, property, _) ->
    Printf.sprintf "SetExtensionProp %d %s" node property
  | RemoveExtensionProp (node, property) ->
    Printf.sprintf "RemoveExtensionProp %d %s" node property
  | InsertChild (parent, child, index) ->
    Printf.sprintf "InsertChild parent=%d child=%d index=%d" parent child index
  | RemoveChild (parent, child) ->
    Printf.sprintf "RemoveChild parent=%d child=%d" parent child
  | MoveChild (parent, child, index) ->
    Printf.sprintf "MoveChild parent=%d child=%d index=%d" parent child index

(* Validate against the live tree plus this batch's structural changes.
   We only need to enumerate children when dropping a subtree. Parent
   overrides filter out children that moved away, and added_children
   supplies attachments that the live child list does not yet contain. *)
type shadow_node =
  | Dropped
  | Present of { parent_id : int option; inherits_children : bool }

type shadow = {
  source : t;
  overrides : (int, shadow_node) Hashtbl.t;
  added_children : (int, (int, unit) Hashtbl.t) Hashtbl.t;
}

let shadow_of source =
  { source; overrides = Hashtbl.create 4; added_children = Hashtbl.create 4 }

let shadow_exists sh id =
  match Hashtbl.find sh.overrides id with
  | Dropped -> false
  | Present _ -> true
  | exception Not_found -> Hashtbl.mem sh.source.nodes id

let shadow_parent sh id =
  match Hashtbl.find sh.overrides id with
  | Dropped -> None
  | Present node -> node.parent_id
  | exception Not_found ->
    (match Hashtbl.find sh.source.nodes id with
     | node -> node.parent
     | exception Not_found -> None)

let shadow_inherits_children sh id =
  match Hashtbl.find sh.overrides id with
  | Dropped -> false
  | Present node -> node.inherits_children
  | exception Not_found -> true

let shadow_has_child sh parent child =
  match shadow_parent sh child with
  | Some id -> id = parent
  | None -> false

let rec shadow_is_ancestor sh ancestor id =
  match shadow_parent sh id with
  | Some p -> p = ancestor || shadow_is_ancestor sh ancestor p
  | None -> false

let forget_added_child sh parent child =
  match Hashtbl.find sh.added_children parent with
  | children -> Hashtbl.remove children child
  | exception Not_found -> ()

let rec drop_shadow sh id =
  let inherits_children = shadow_inherits_children sh id in
  Option.iter (fun parent -> forget_added_child sh parent id) (shadow_parent sh id);
  Hashtbl.replace sh.overrides id Dropped;
  let added = Hashtbl.find_opt sh.added_children id in
  Hashtbl.remove sh.added_children id;
  if inherits_children then begin
    let rec drop_children = function
      | None -> ()
      | Some child ->
        if shadow_has_child sh id child.id then drop_shadow sh child.id;
        drop_children child.next_sib
    in
    drop_children (Hashtbl.find sh.source.nodes id).first_child
  end;
  match added with
  | None -> ()
  | Some children ->
    Hashtbl.iter (fun child () ->
      if shadow_has_child sh id child then drop_shadow sh child) children

let reparent_shadow sh child parent_id =
  let old_parent = shadow_parent sh child in
  if old_parent <> parent_id then begin
    Option.iter (fun parent -> forget_added_child sh parent child) old_parent;
    (match parent_id with
     | None -> ()
     | Some parent ->
       let children =
         match Hashtbl.find sh.added_children parent with
         | children -> children
         | exception Not_found ->
           let children = Hashtbl.create 4 in
           Hashtbl.add sh.added_children parent children;
           children
       in
       Hashtbl.replace children child ());
    let inherits_children = shadow_inherits_children sh child in
    Hashtbl.replace sh.overrides child (Present { parent_id; inherits_children })
  end

let fail_op index op msg =
  invalid_arg
    (Printf.sprintf "patch op %d (%s): %s" index (describe_op op) msg)

let validate_batch t (batch : patch_batch) =
  let shadow = lazy (shadow_of t) in
  List.iteri
    (fun op_index op ->
      match op with
      | CreateNode (id, _) | CreateExtension (id, _, _) ->
        let sh = Lazy.force shadow in
        if shadow_exists sh id then drop_shadow sh id;
        Hashtbl.replace sh.overrides id (Present { parent_id = None; inherits_children = false })
      | DropNode id | DetachSubtree id ->
        let sh = Lazy.force shadow in
        if not (shadow_exists sh id) then fail_op op_index op "unknown node";
        drop_shadow sh id
      | SetProp _ | RemoveProp _ | SetExtensionProp _ | RemoveExtensionProp _ ->
        (* Missing-node property writes are moot; dropping them keeps
           one stale write from aborting the rest of the batch. *)
        ()
      | InsertChild (parent, child, _) | MoveChild (parent, child, _) ->
        let sh = Lazy.force shadow in
        if not (shadow_exists sh child) then
          fail_op op_index op "unknown child";
        (* Missing parent is a no-op, matching apply_op: CreateNode
           leaves the id in the root set (gallery uses parent=-1). *)
        if shadow_exists sh parent then begin
          if parent = child || shadow_is_ancestor sh child parent then
            fail_op op_index op "child insertion would create a cycle";
          reparent_shadow sh child (Some parent)
        end
      | RemoveChild (parent, child) ->
        let sh = Lazy.force shadow in
        if not (shadow_exists sh parent) then
          fail_op op_index op "unknown parent";
        if not (shadow_exists sh child) then
          fail_op op_index op "unknown child";
        if not (shadow_has_child sh parent child) then
          fail_op op_index op "child is not attached to parent";
        reparent_shadow sh child None)
    batch.ops

let apply_batch t (batch : patch_batch) =
  validate_batch t batch;
  t.generation <- batch.generation;
  List.iter (apply_op t) batch.ops

(* ---------- queries ---------- *)

let node_id n = n.id
let node_kind n = n.kind
let node_ext_id n = n.ext_id
let node_parent n = n.parent
let node_children n = map_children node_id n
let node_prop n name = Hashtbl.find_opt n.props name
let node_revision (n : node) = n.revision
let node_child_count n = n.child_count

let kind t id =
  match Hashtbl.find t.nodes id with
  | n -> n.kind
  | exception Not_found -> ""
let is_editable_text_kind = function
  | "text-field" | "secure-field" | "input" | "search-field"
  | "textarea" -> true
  | _ -> false

let ext_id t id =
  match Hashtbl.find t.nodes id with
  | n -> n.ext_id
  | exception Not_found -> None
let parent t id =
  match Hashtbl.find t.nodes id with
  | n -> n.parent
  | exception Not_found -> None

(* Parent lookup without an option allocation for callers that already
   treat the root as no parent. Node ids are positive; zero is the
   paint-parent sentinel. *)
let parent_id t id =
  match Hashtbl.find t.nodes id with
  | n -> (match n.parent with Some p -> p | None -> 0)
  | exception Not_found -> 0

let children t id =
  match Hashtbl.find t.nodes id with
  | n -> node_children_list n
  | exception Not_found -> []

let child_ids t id =
  match Hashtbl.find t.nodes id with
  | n -> node_children n
  | exception Not_found -> []

let exists_child t id f =
  match Hashtbl.find t.nodes id with
  | exception Not_found -> false
  | n ->
      let found = ref false in
      let current = ref n.first_child in
      while (not !found) && !current <> None do
        let child = Option.get !current in
        if f child.id then found := true
        else current := child.next_sib
      done;
      !found

(* Indexed access for virtualized containers: walks the intrusive
   list from the nearer end — O(min(i, count-i)). Meant for one-shot
   lookups (scroll-target); per-frame window slices come from the
   layout engine's own mounted-window snapshot. *)
let child_id_at t id i =
  match find_opt t id with
  | Some n when i >= 0 && i < n.child_count -> (
    let rec fwd k cur =
      match cur with
      | Some c when k = 0 -> c.id
      | Some c -> fwd (k - 1) c.next_sib
      | None -> -1
    in
    let rec bwd k cur =
      match cur with
      | Some c when k = 0 -> c.id
      | Some c -> bwd (k + 1) c.prev_sib
      | None -> -1
    in
    if i <= n.child_count / 2 then fwd i n.first_child
    else bwd (i - n.child_count + 1) n.last_child)
  | _ -> -1

let last_child_id t id =
  match find_opt t id with
  | Some n -> Option.map node_id n.last_child
  | None -> None
let child_count t id =
  match Hashtbl.find t.nodes id with
  | n -> n.child_count
  | exception Not_found -> 0

(* Typed readers inspect the stored value before constructing their public
   optional result. Intermediate node/value options are unnecessary here. *)
let[@inline always] find_prop t id name =
  Hashtbl.find (Hashtbl.find t.nodes id).props name

let prop t id name =
  match find_prop t id name with
  | value -> Some value
  | exception Not_found -> None

let mem_prop t id name =
  match Hashtbl.find t.nodes id with
  | node -> Hashtbl.mem node.props name
  | exception Not_found -> false

let string_prop_equal t id name expected =
  match Hashtbl.find t.nodes id with
  | node -> (
    match Hashtbl.find node.props name with
    | StringValue actual -> actual = expected
    | BoolValue _ | FloatValue _ | IntValue _ | PaintOpsValue _ -> false
    | exception Not_found -> false)
  | exception Not_found -> false

let bool_prop t id name =
  match find_prop t id name with
  | BoolValue b -> b
  | StringValue _ | FloatValue _ | IntValue _ | PaintOpsValue _ -> false
  | exception Not_found -> false
let rec inert_in_chain t id =
  bool_prop t id "inert"
  || match parent t id with
     | Some parent_id -> inert_in_chain t parent_id
     | None -> false

let string_prop t id name =
  match find_prop t id name with
  | StringValue s -> Some s
  | BoolValue _ | FloatValue _ | IntValue _ | PaintOpsValue _ -> None
  | exception Not_found -> None
let anchor_available t id =
  if kind t id <> "popover" then true
  else match string_prop t id "anchor-target" with
    | None -> true
    | Some identifier ->
        (match find_identifier t identifier with
         | None -> false
         | Some target ->
             let rec visible current =
               not (bool_prop t current "inert")
               && prop t current "visible" <> Some (BoolValue false)
               && string_prop t current "display" <> Some "none"
               && match parent t current with
                  | None -> true | Some ancestor -> visible ancestor in
             visible target)

let float_prop t id name =
  match find_prop t id name with
  | FloatValue f -> Some f
  | StringValue _ | BoolValue _ | IntValue _ | PaintOpsValue _ -> None
  | exception Not_found -> None
let int_prop t id name =
  match find_prop t id name with
  | IntValue i -> Some i
  | StringValue _ | FloatValue _ | BoolValue _ | PaintOpsValue _ -> None
  | exception Not_found -> None

let rec depth t id =
  match find_opt t id with
  | Some { parent = Some p; _ } -> 1 + depth t p
  | _ -> 0

(* Ids whose parent chain reaches no stored node: the forest roots.
   The set is maintained by the mutation paths above, so this stays
   O(#roots) instead of folding the whole table — a paint that asks
   for roots of a 100k-row virtual list must not scan all of them. *)
let root_ids t =
  Hashtbl.fold (fun id () acc -> id :: acc) t.roots []
  |> List.sort compare

(* Follow intrusive child/sibling links directly. Climbing parent links
   avoids a recursive stack and temporary child lists, even for deep trees. *)
let iter_preorder ?root ?(descend = fun _ -> true) t f =
  let visit root =
    let current = ref root and ancestor = ref root in
    let finished = ref false and found = ref false in
    while not !finished do
      f (!current).id;
      match (!current).first_child with
      | Some child when descend (!current).id -> current := child
      | Some _ | None ->
        ancestor := !current;
        found := false;
        while not !found && not !finished do
          if !ancestor == root then finished := true
          else match (!ancestor).next_sib with
            | Some sibling -> current := sibling; found := true
            | None -> ancestor := Hashtbl.find t.nodes (Option.get (!ancestor).parent)
        done
    done in
  match root with
  | Some id -> Option.iter visit (find_opt t id)
  | None -> List.iter (fun id -> visit (Hashtbl.find t.nodes id)) (root_ids t)

(* Preorder ids under [root] (or the whole forest when None). *)
let preorder ?root t =
  let ids = ref [] in
  iter_preorder ?root t (fun id -> ids := id :: !ids);
  List.rev !ids

let all_nodes t =
  Hashtbl.fold (fun _ n acc -> n :: acc) t.nodes []
  |> List.sort (fun a b -> compare a.id b.id)
