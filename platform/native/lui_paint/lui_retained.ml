(* Retained scene fragments: a per-node paint cache sitting between
   the store and {!Lui_scene}.

   A full [Lui_paint.paint] re-plans every mounted node each frame —
   prop lookups, state/style resolution, chrome op construction — even
   when nothing changed. This module caches, per node:

   - its own emitted ops (split around the point children paint),
     self-contained against fragment-local glyph/wide/effect buffers;
   - [kids]: the store children in paint order, popup kinds flagged
     for the overlay drain;
   - [seg]: the subtree's emission as a piece list — own ops inline,
     children as [Sub] references — so a child's content change never
     touches its ancestors' segment lists. Ancestors re-derive only
     when a child's *emit-status* flips (shown ↔ silent) or the child
     set/order changes;
   - [sub_pops]: the popup nodes this subtree promotes to the *next*
     overlay-drain level, in preorder — the same queueing the walk's
     deferred pass produces, so popups nested inside popups surface
     one level at a time.

   Marks come from three channels: the store op journal (replayed at
   a paint-owned cursor), engine rect changes ([~moved]), and host
   interaction hints ([~hints]). A dirty frame processes three
   worklists — kid lists, repaints, then segment rebuilds deepest
   first — and materializes the flat buffers at O(emitted ops).
   Clean frames skip assembly entirely.

   Correctness contract: hooks whose answers change outside those
   channels (a theme swap, a decoded image) must be poked through
   hints or {!invalidate}. *)

open Lui_scene

(* A subtree piece: an op of the owning frag, or a reference to a
   child's memoized segment. References keep a child's content edits
   out of the parent's list — only emit-status flips and membership
   churn rebuild it. *)
type frag_floats = {
  mutable ff_alpha_in : float;
  mutable ff_alpha_out : float;
  mutable ff_paint_dx : float;
  mutable ff_paint_dy : float;
  mutable ff_emit_dx : float;
  mutable ff_emit_dy : float;
}

type piece = Own of op | Sub of frag

and frag = {
  self : int;
  mutable kind : string;
  mutable pre : op list;
  mutable post : op list;
  mutable pre_pieces : piece list;
  mutable post_pieces : piece list;
  mutable glyphs : glyph array;
  mutable emit_source : glyph array;
  mutable emit_valid : bool;
  mutable emit_wbase : int;
  mutable emit_glyphs : glyph array;
  mutable wide : wide_colors array;
  mutable fx : effect_op array;
  (* Store children in paint order as (id, defers-to-overlay). *)
  mutable kids : (int * bool) list;
  (* Memoized subtree emission (inline children only) and the popup
     nodes below it, both rebuilt on [seg_dirty]. [emitted] is
     [seg <> []] at last build — the emit-status the parent folded. *)
  mutable seg : piece list;
  mutable sub_pops : frag list;
  mutable emitted : bool;
  (* Inherited inputs the fragment was painted under, and the results
     children resolve against — containing block, alpha and the clip
     context the shared walk threads down. *)
  ff : frag_floats;
  mutable parent_r : rect;
  mutable child_parent : rect;
  mutable clip_out : rect option;
  mutable show_kids : bool;
  mutable born : bool;
  (* [has_box]/[resolved]: the rect ops were painted under, for
     translation reuse. [was_last]: the store-level last-sibling
     status chrome read at paint time — sibling-set churn can flip it
     without touching the node's own props. [hard]: a mark whose
     effect isn't pure geometry — translation is only legal without
     it. *)
  mutable has_box : bool;
  (* Whether the last exact paint proved this node is ordinary flow:
     no positioned-box resolution and no clip of its own. Geometry-only
     damage can then test translation without repeating those prop scans.
     Any prop that can invalidate this is a hard repaint, which refreshes
     the flag through the exact frame path. *)
  mutable simple_flow : bool;
  mutable simple_contents : bool;
  mutable simple_clips : bool;
  mutable resolved : rect;
  mutable was_last : bool;
  mutable hard : bool;
  mutable repaint : bool;
  mutable rekids : bool;
  mutable seg_dirty : bool;
  (* Whether the piece list itself is stale. Geometry-only damage only
     moves buffer translation metadata; child structure and emit status
     are unchanged, so rebuilding every segment would allocate lists
     without changing them. *)
  mutable pieces_stale : bool;
  (* Buffer bases assigned while materializing the current frame. *)
  mutable gen : int;
  mutable gbase : int;
  mutable wbase : int;
  mutable ebase : int;
}

type surface_easing =
  | Linear
  | Bezier of float * float * float * float
  | Steps of int * [ `Start | `End | `None | `Both ]

type surface_timing = {
  duration : float;
  delay : float;
  easing : surface_easing;
}

type surface_track = {
  from_value : float;
  target_value : float;
  started : float;
  run_duration : float;
  timing : surface_timing;
}

type surface_motion = {
  mutable snapshot : frag;
  mutable bounds : rect;
  mutable opacity : surface_track;
  mutable zoom : surface_track;
  mutable timings : surface_timing * surface_timing;
  mutable declaration : string option;
}

type switch_motion = {
  travel : surface_track;
  from_color : color;
  target_color : color;
}

type retained = {
  switches : (int, switch_motion) Hashtbl.t;
  frags : (int, frag) Hashtbl.t;
  surfaces : (int, surface_motion) Hashtbl.t;
  mutable surface_order : int list;
  mutable now : float option;
  mutable reduced_motion : bool;
  mutable motion_dirty : bool;
  (* The parent whose kids list last contained the id — lets drop/move
     ops re-derive the right child list when the op only names the
     child. *)
  fparent : (int, int) Hashtbl.t;
  (* Open work the next materialize must process: child lists run
     first so parent links are current, then segments — every mark
     lands there since a repaint always perturbs its segment. *)
  pend_kids : (int, unit) Hashtbl.t;
  pend_segs : (int, unit) Hashtbl.t;
  (* Store revision the journal has been replayed through. *)
  mutable rev : int;
  mutable vp : rect;
  mutable scale : float;
  (* Any mark since the last materialize. *)
  mutable dirty : bool;
  mutable resync : bool;
  (* Materialize generation — fragments record which frame last
     pushed their buffers. *)
  mutable mgen : int;
  (* Instrumentation for tests/benchmarks. *)
  mutable stat_repaints : int;
  mutable stat_visits : int;
  mutable stat_fast : int;
  (* Virtualized containers: the mounted window each kids list was
     last built from, and the hook answering the current one. A slid
     window re-derives that container's kids. *)
  vwin : (int, int list) Hashtbl.t;
  mutable mounted : int -> int list option;
  (* Previous frame's concatenated glyph display list and the fragment
     arrays it came from. Glyph arrays are fragment-owned append snapshots:
     paint may mutate glyph coordinates in place, but never replaces or
     permutes array elements, so array identity proves the list cells can
     be reused. *)
  mutable glyph_cache_sources : glyph array list;
  mutable glyph_cache_list : glyph list;
  (* Per-source suffix checkpoints in emission order (the reverse of
     [glyph_cache_sources]). They share the same list cells as
     [glyph_cache_list], so retaining them costs only one small list cell per
     fragment while allowing partial reuse. *)
  mutable glyph_cache_parts : glyph list list;
}

let create () =
  { switches = Hashtbl.create 4; surfaces = Hashtbl.create 4; surface_order = []; now = None;
    reduced_motion = false; motion_dirty = false;
    frags = Hashtbl.create 256; fparent = Hashtbl.create 256;
    pend_kids = Hashtbl.create 16; pend_segs = Hashtbl.create 64;
    rev = -1; vp = rect 0. 0. 0. 0.; scale = 1.;
    dirty = false; resync = false; mgen = 0; stat_repaints = 0; stat_visits = 0;
    stat_fast = 0;
    vwin = Hashtbl.create 4; mounted = (fun _ -> None);
    glyph_cache_sources = []; glyph_cache_list = []; glyph_cache_parts = [] }

let surface_easing value =
  let invalid () = invalid_arg ("Invalid native transition easing: " ^ value) in
  let arguments prefix =
    let start = String.length prefix in
    String.sub value start (String.length value - start - 1)
    |> String.split_on_char ',' |> List.map String.trim
  in
  match value with
  | "linear" -> Linear
  | "ease" -> Bezier (0.25, 0.1, 0.25, 1.)
  | "ease-in" -> Bezier (0.42, 0., 1., 1.)
  | "ease-out" -> Bezier (0., 0., 0.58, 1.)
  | "ease-in-out" -> Bezier (0.42, 0., 0.58, 1.)
  | "step-start" -> Steps (1, `Start)
  | "step-end" -> Steps (1, `End)
  | _ when String.starts_with ~prefix:"cubic-bezier(" value -> (
      match arguments "cubic-bezier(" |> List.map float_of_string_opt with
      | [ Some x1; Some y1; Some x2; Some y2 ]
        when List.for_all Float.is_finite [ x1; y1; x2; y2 ]
             && x1 >= 0. && x1 <= 1. && x2 >= 0. && x2 <= 1. ->
          Bezier (x1, y1, x2, y2)
      | _ -> invalid ())
  | _ when String.starts_with ~prefix:"steps(" value -> (
      let parts = arguments "steps(" in
      match parts with
      | [ count ] | [ count; "end" ] | [ count; "jump-end" ] -> (
          match int_of_string_opt count with
          | Some n when n > 0 -> Steps (n, `End)
          | _ -> invalid ())
      | [ count; mode ] -> (
          match (int_of_string_opt count, mode) with
          | Some n, ("start" | "jump-start") when n > 0 -> Steps (n, `Start)
          | Some n, "jump-none" when n > 1 -> Steps (n, `None)
          | Some n, "jump-both" when n > 0 -> Steps (n, `Both)
          | _ -> invalid ())
      | _ -> invalid ())
  | _ -> invalid ()

let surface_timings declaration kind =
  match declaration with
  | None ->
      let duration =
        match kind with
        | "dialog" | "alert" | "sheet" | "drawer" -> 0.2
        | _ -> 0.15
      in
      let easing =
        match kind with
        | "dialog" | "alert" | "sheet" | "drawer" -> Bezier (0., 0., 0.58, 1.)
        | _ -> Bezier (0.25, 0.1, 0.25, 1.)
      in
      let timing = { duration; delay = 0.; easing } in
      (timing, timing)
  | Some declaration ->
      let immediate = { duration = 0.; delay = 0.; easing = Linear } in
      List.fold_left
        (fun (opacity, transform) -> function
          | (("opacity" | "transform" | "all") as property) :: tokens ->
              let is_time token = String.ends_with ~suffix:"s" token in
              let times, easings = List.partition is_time tokens in
              let seconds token =
                let millis = String.ends_with ~suffix:"ms" token in
                let suffix = if millis then 2 else 1 in
                float_of_string
                  (String.sub token 0 (String.length token - suffix))
                /. if millis then 1000. else 1.
              in
              let duration, delay =
                match times with
                | [ duration ] -> (seconds duration, 0.)
                | [ duration; delay ] -> (seconds duration, seconds delay)
                | _ -> invalid_arg "Invalid native transition times"
              in
              let easing =
                match easings with
                | [] -> surface_easing "ease"
                | [ value ] -> surface_easing value
                | _ -> invalid_arg "Invalid native transition easing list"
              in
              let timing = { duration; delay; easing } in
              ( (if property = "transform" then opacity else timing),
                if property = "opacity" then transform else timing )
          | _ -> (opacity, transform))
        (immediate, immediate)
        (Lui_protocol.transition_segments declaration)

let easing_value easing progress =
  match easing with
  | Linear -> progress
  | Steps (count, mode) ->
      let step = Float.floor (progress *. float count) in
      let step =
        step +. match mode with `Start | `Both -> 1. | `End | `None -> 0.
      in
      let jumps =
        count + match mode with `None -> -1 | `Both -> 1 | `Start | `End -> 0
      in
      Float.max 0. (Float.min 1. (step /. float jumps))
  | Bezier (x1, y1, x2, y2) ->
      if progress <= 0. then 0.
      else if progress >= 1. then 1.
      else
        let coordinate t a b =
          let other = 1. -. t in
          (3. *. other *. other *. t *. a)
          +. (3. *. other *. t *. t *. b)
          +. (t *. t *. t)
        in
        let rec solve low high remaining =
          let t = (low +. high) /. 2. in
          if remaining = 0 then coordinate t y1 y2
          else if coordinate t x1 x2 < progress then solve t high (remaining - 1)
          else solve low t (remaining - 1)
        in
        solve 0. 1. 20

let surface_track ~now ~from_value ~target_value timing =
  {
    from_value;
    target_value;
    started = now;
    timing;
    (* CSS reversal shortens the run by its remaining endpoint distance. *)
    run_duration =
      timing.duration *. Float.min 1. (Float.abs (target_value -. from_value));
  }

let track_value now track =
  let elapsed = now -. track.started -. track.timing.delay in
  if elapsed < 0. then track.from_value
  else if track.run_duration = 0. || elapsed >= track.run_duration then
    track.target_value
  else
    let eased =
      easing_value track.timing.easing (elapsed /. track.run_duration)
    in
    track.from_value +. ((track.target_value -. track.from_value) *. eased)

let track_active now track =
  track.from_value <> track.target_value
  && now < track.started +. track.timing.delay +. track.run_duration

let surface_alpha now motion =
  Float.max 0. (Float.min 1. (track_value now motion.opacity))

(* A switch keeps its semantic value in the store. Only its two paint
   values follow the presentation clock, including on reversal. *)
let switch_sample now motion =
  let travel = motion.travel in
  if not (track_active now travel) then travel.target_value, motion.target_color
  else
    let position = Float.max 0. (Float.min 1. (track_value now travel)) in
    let t = (position -. travel.from_value) /. (travel.target_value -. travel.from_value) in
    let mix a b = Float.round (float a +. t *. float (b - a)) |> int_of_float in
    let a = motion.from_color and b = motion.target_color in
    position, color (mix a.r b.r) (mix a.g b.g) (mix a.b b.b) (mix a.a b.a)

let switch_face rt ctx store id =
  let target, ink = Lui_paint.switch_face ctx store id in
  match rt.now with
  | None -> target, ink
  | Some now ->
      let start position from_color =
        let _, timing = surface_timings (Lui_store.string_prop store id "transition") "switch" in
        let travel = surface_track ~now ~from_value:position ~target_value:target timing in
        let motion = { travel; from_color; target_color = ink } in
        Hashtbl.replace rt.switches id motion;
        switch_sample now motion
      in
      match Hashtbl.find_opt rt.switches id with
      | Some motion when not rt.reduced_motion && motion.travel.target_value <> target ->
          let position, current = switch_sample now motion in
          start position current
      | Some motion when not rt.reduced_motion && track_active now motion.travel ->
          let position, current = switch_sample now motion in
          (* An explicit background-color transition already supplies
             intermediate colors. Keep the thumb on its original clock. *)
          position, (if motion.target_color = ink then current else ink)
      | Some motion when motion.travel.from_value = target && motion.travel.target_value = target
                         && motion.target_color = ink -> target, ink
      | _ -> start target ink

let animating rt =
  match rt.now with
  | None -> false
  | Some now ->
      Hashtbl.fold
        (fun _ motion active ->
          active || track_active now motion.opacity || track_active now motion.zoom)
        rt.surfaces false
      || Hashtbl.fold (fun _ motion active -> active || track_active now motion.travel)
           rt.switches false

let tick rt ~now =
  let was_animating = animating rt in
  rt.now <- Some now;
  if was_animating then rt.motion_dirty <- true;
  was_animating

let set_reduced_motion rt enabled =
  if rt.reduced_motion <> enabled then begin
    rt.reduced_motion <- enabled;
    if enabled && Hashtbl.length rt.switches > 0 then rt.motion_dirty <- true;
    if enabled && Hashtbl.length rt.surfaces > 0 then begin
      Hashtbl.clear rt.surfaces;
      rt.surface_order <- [];
      rt.motion_dirty <- true
    end
  end

let invalidate (rt : retained) =
  Hashtbl.reset rt.switches;
  Hashtbl.reset rt.frags;
  Hashtbl.reset rt.fparent;
  Hashtbl.reset rt.pend_kids;
  Hashtbl.reset rt.pend_segs;
  Hashtbl.reset rt.vwin;
  (* Fresh fragments start with no kid list and nothing marks them:
     the next paint must re-derive every node's children, or the tree
     paints as childless roots (an empty frame). *)
  rt.resync <- true;
  rt.dirty <- true

let stat_repaints (rt : retained) = rt.stat_repaints
let stat_visits (rt : retained) = rt.stat_visits

(* Zero-length arrays cannot be mutated, so fresh fragments can share
   these placeholders until real paint buffers replace the fields. *)
let empty_glyphs : glyph array = [||]
let empty_wide : wide_colors array = [||]
let empty_fx : effect_op array = [||]

let fresh_frag id =
  { self = id; kind = ""; pre = []; post = [];
    pre_pieces = []; post_pieces = [];
    glyphs = empty_glyphs; emit_source = empty_glyphs; emit_valid = false; emit_wbase = 0; emit_glyphs = empty_glyphs;
    wide = empty_wide; fx = empty_fx;
    kids = []; seg = []; sub_pops = []; emitted = false;
    ff = { ff_alpha_in = 0.; ff_alpha_out = 0.; ff_paint_dx = 0.; ff_paint_dy = 0.;
      ff_emit_dx = 0.; ff_emit_dy = 0. };
    parent_r = rect 0. 0. 0. 0.;
    child_parent = rect 0. 0. 0. 0.;
    clip_out = None; show_kids = false; born = false;
    has_box = false; simple_flow = false; simple_contents = false; simple_clips = false;
    resolved = rect 0. 0. 0. 0.;
    was_last = false; hard = true;
    repaint = false; rekids = false; seg_dirty = true; pieces_stale = true;
    gen = -1; gbase = 0; wbase = 0; ebase = 0 }

let frag_of (rt : retained) id =
  try Hashtbl.find rt.frags id with Not_found ->
    let f = fresh_frag id in
    Hashtbl.replace rt.frags id f;
    f

(* The paint-parent of [id] — whoever last listed it as a child — or
   the live store parent when paint never saw it. *)
let paint_parent_id rt store id =
  match Hashtbl.find rt.fparent id with
  | p when p <> 0 -> p
  | _ -> Lui_store.parent_id store id
  | exception Not_found -> Lui_store.parent_id store id

(* [seg_dirty] and [pend_segs] diverge on purpose: the flag persists
   for branches under a culled ancestor until they surface, while the
   worklist is drained and reset every materialize. A lingering flag
   must never keep a fresh mark off the worklist — a dirty-but-
   unlisted fragment whose parent does not rebuild this frame would
   emit its stale pieces through the parent's memoized [Sub]. *)
let mark_seg ?(pieces = true) rt id =
  let f = frag_of rt id in
  f.seg_dirty <- true;
  if pieces then f.pieces_stale <- true;
  if not (Hashtbl.mem rt.pend_segs id) then Hashtbl.replace rt.pend_segs id ()

let mark_repaint rt id =
  let f = frag_of rt id in
  f.repaint <- true;
  f.hard <- true;
  mark_seg rt id;
  rt.dirty <- true

(* Geometry-only mark: rects moved under unchanged props/state — a
   pure translation may re-derive the fragment without re-planning. *)
let mark_geom rt id =
  let f = frag_of rt id in
  f.repaint <- true;
  mark_seg ~pieces:false rt id;
  rt.dirty <- true

(* A parent's child set is about to be re-derived: the store-level
   last-sibling flag chrome reads ([default_chrome]'s divider) can
   flip for a node whose own props never moved. Repaint the current
   last child plus every stale kid that held the flag last paint. *)
let mark_last_flip rt store id =
  (match Lui_store.last_child_id store id with
   | Some l -> mark_repaint rt l
   | None -> ());
  match Hashtbl.find_opt rt.frags id with
  | Some f ->
    List.iter
      (fun (k, _) ->
        match Hashtbl.find_opt rt.frags k with
        | Some kf when kf.was_last -> mark_repaint rt k
        | _ -> ())
      f.kids
  | None -> ()

let mark_rekids rt store id =
  mark_last_flip rt store id;
  let f = frag_of rt id in
  if not f.rekids then begin
    f.rekids <- true;
    if not (Hashtbl.mem rt.pend_kids id) then Hashtbl.replace rt.pend_kids id ()
  end;
  mark_seg rt id;
  rt.dirty <- true

let mark_parent_rekids rt store id =
  let p = paint_parent_id rt store id in
  if p <> 0 then mark_rekids rt store p

(* A composed surface paints its descendants in its own fragment. Child
   mutations must invalidate that owner even when its outer rect stays put. *)
let mark_composed_ancestor rt store id =
  let mark owner =
    match Hashtbl.find rt.frags owner with
    | owner when owner.born && owner.has_box && not owner.show_kids ->
      mark_repaint rt owner.self
    | _ -> ()
    | exception Not_found -> ()
  in
  let rec above parent =
    if parent <> 0 && parent <> id then begin
      mark parent;
      above (Lui_store.parent_id store parent)
    end
  in
  mark id;
  above (paint_parent_id rt store id)

(* [f]'s emit-status moved — its slot in the parent's piece list is
   stale. Culled parents carry no child slots to update: when they
   surface, their own rebuild enumerates children fresh. *)
let flip_to_parent rt store f =
  let p = paint_parent_id rt store f.self in
  if p <> 0 then begin
    let pf = frag_of rt p in
    if pf.show_kids then mark_seg rt p
  end

(* Props whose value a *different* node's paint reads: "foreground"
   inherits down the ancestor chain, a tooltip/alert/bubble parent's
   own "background" flips its direct text children's ink, and an
   extension renderer's contract is unknown. Their journal marks must
   reach every reader, not just the node they landed on. *)
let mark_inherited rt store id name =
  if name = "foreground" then
    Lui_store.iter_preorder ~root:id store (mark_repaint rt)
  else if
    name = "background"
    &&
    (match Lui_store.kind store id with
     | "tooltip" | "alert" | "bubble" -> true
     | _ -> false)
  then List.iter (mark_repaint rt) (Lui_store.child_ids store id)

(* Cached child lists describe the last painted window, not the complete
   disposal topology. A coalesced teardown or a virtual-window change can
   leave retired descendants outside those lists. Prune at structural
   journal boundaries against the authoritative final store. *)
let prune_retired rt store =
  let prune table = Hashtbl.filter_map_inplace (fun id item ->
    if Lui_store.mem store id then Some item else None) table in
  prune rt.switches;
  prune rt.frags;
  prune rt.pend_kids;
  prune rt.pend_segs;
  prune rt.vwin;
  Hashtbl.filter_map_inplace (fun id parent ->
    if Lui_store.mem store id && (parent=0 || Lui_store.mem store parent)
    then Some parent else None) rt.fparent


(* Replay the store ops since [rt.rev], translating them into fragment
   marks. Mirrors the layout engine's incremental contract: the
   journal is the single source of truth for what the store saw. *)
let advance rt store =
  match Lui_store.changes_since store rt.rev with
  | None ->
    (* Journal truncated past our cursor — resync wholesale. *)
    invalidate rt;
    rt.rev <- Lui_store.revision store
  | Some ops ->
    let retired = ref false in
    List.iter
      (fun (op : Lui_protocol.patch_op) ->
        (match op with
         | SetProp (id,_,_) | RemoveProp (id,_) | SetExtensionProp (id,_,_)
         | RemoveExtensionProp (id,_) | CreateNode (id,_) | CreateExtension (id,_,_)
         | DropNode id | DetachSubtree id -> mark_composed_ancestor rt store id
         | InsertChild (parent,child,_) | MoveChild (parent,child,_)
         | RemoveChild (parent,child) ->
           mark_composed_ancestor rt store child;
           mark_composed_ancestor rt store parent);
        match op with
        | SetProp (id, p, _) | RemoveProp (id, p) -> (
          let name = Lui_wire_schema.property_name p in
          let m = Lui_store.mask_of_prop name in
          if m land Lui_store.d_paint <> 0 then mark_repaint rt id;
          mark_inherited rt store id name;
          (* Structure-classified props (display) change the node's
             deferral in the parent's child list; a z-index change
             reorders it. Both re-derive the parent's kids. *)
          if
            m land Lui_store.d_structure <> 0 || name = "z-index" || name = "layer"
          then mark_parent_rekids rt store id)
        | SetExtensionProp (id, _, _) | RemoveExtensionProp (id, _) ->
          (* Unknown semantics: repaint the whole subtree — a
             renderer's prop contract can reach its descendants — and
             re-derive the node's slot under the parent. *)
          Lui_store.iter_preorder ~root:id store (mark_repaint rt);
          mark_parent_rekids rt store id
        | CreateNode (id, _) | CreateExtension (id, _, _) ->
          (* A reused id can retire descendants without an explicit drop. *)
          retired := true;
          Hashtbl.remove rt.switches id;
          Hashtbl.remove rt.surfaces id;
          mark_repaint rt id
        | DropNode id | DetachSubtree id ->
          retired := true;
          rt.dirty <- true;
          mark_parent_rekids rt store id;
          (* Cached children may already belong to another live owner.
             Retire this node only; prune_retired removes descendants
             against the final store without discarding moved branches. *)
          Hashtbl.remove rt.frags id
        | InsertChild (p, c, _) ->
          mark_rekids rt store p;
          (* The context [c] resolves against may differ under the new
             parent even when its layout rect happens to coincide, and
             inherited props (foreground, the inverse-surface
             background rule) flow through the whole ancestor chain —
             every descendant can change too. *)
          Lui_store.iter_preorder ~root:c store (mark_repaint rt);
          (* The store silently unlinks [c] from its old parent — the
             journal names only the new one, so the recorded
             paint-parent must rebuild its kid list too. *)
          mark_parent_rekids rt store c
        | RemoveChild (p, c) ->
          mark_rekids rt store p;
          (* An orphaned child becomes a forest root: re-derive it
             under root context (viewport block, alpha 1, no clip) —
             and repaint its subtree, which loses the inherited props
             that used to flow down through it. *)
          Lui_store.iter_preorder ~root:c store (mark_repaint rt)
        | MoveChild (p, c, _) ->
          mark_rekids rt store p;
          mark_repaint rt c;
          mark_parent_rekids rt store c)
      ops;
    if !retired then prune_retired rt store;
    (* [rt.dirty] only follows real marks — a semantics-only op leaves
       the frame alone. *)
    rt.rev <- Lui_store.revision store

(* Re-derive the child list from the store: z-ordered like the full
   pass, popup kinds (except display:contents) flagged for the overlay
   drain. *)
let build_kids rt store (f : frag) id =
  let old = f.kids in
  f.kids <-
    List.map
      (fun (c : Lui_store.node) ->
        let cid = Lui_store.node_id c in
        ( cid,
          Lui_paint.popup_kind (Lui_store.node_kind c)
          && not (Lui_paint.unboxed store cid) ))
      (match rt.mounted id with
       | Some ids ->
         Hashtbl.replace rt.vwin id ids;
         Lui_paint.z_ordered store
           (List.filter_map (Lui_store.find_opt store) ids)
       | None ->
         Hashtbl.remove rt.vwin id;
         Lui_paint.ordered_children store id);
  (* Re-point parent links: entries this list dropped keep whatever
     parent claimed them since (a reparent op already marked it). *)
  List.iter
    (fun (k, _) ->
      match Hashtbl.find_opt rt.fparent k with
      | Some p when p = id -> Hashtbl.remove rt.fparent k
      | _ -> ())
    old;
  List.iter (fun (k, _) -> Hashtbl.replace rt.fparent k id) f.kids;
  f.rekids <- false

(* Uniform-translation re-derivation shifts device-space coordinates.
   Stripe parameters, radii, borders and shadow offsets are relative,
   and [isrc] is texture-space. The opaque shader params in the [fx]
   buffer disable the fast path. *)
let shift r dx dy = { r with x = r.x +. dx; y = r.y +. dy }

let translate_op dx dy (op : op) : op =
  match op with
  | Fill fl ->
    let fgradient =
      match fl.fpaint with
      | Solid | Stripes -> fl.fgradient
      | Linear | Oklab ->
        let x0, y0, x1, y1 = fl.fgradient in
        (x0 +. dx, y0 +. dy, x1 +. dx, y1 +. dy)
    in
    Fill { fl with frect = shift fl.frect dx dy; fgradient }
  | Shadow s ->
    Shadow
      { s with srect = shift s.srect dx dy;
               scast = shift s.scast dx dy }
  | Image i -> Image { i with irect2 = shift i.irect2 dx dy }
  | Push_clip c -> Push_clip { c with crect = shift c.crect dx dy }
  | Effect e -> Effect { e with edrect = shift e.edrect dx dy }
  | Hole h -> Hole { h with hrect = shift h.hrect dx dy }
  | Vector v ->
    Vector
      { v with vbounds = shift v.vbounds dx dy;
               vspans = Array.map (fun span -> { span with vsrect = shift span.vsrect dx dy }) v.vspans }
  | Glyphs _ | Pop_clip -> op

(* Emptiness of two nested rectangle intersections, without allocating
   the intermediate rects. Keeps the same comparison order as
   [rect_intersect] so edge/Nan behavior stays aligned with the shared
   paint path. *)
let rect_overlaps3 a b c =
  let x0_ab = if a.x >= b.x then a.x else b.x in
  let y0_ab = if a.y >= b.y then a.y else b.y in
  let ax1 = a.x +. a.w and bx1 = b.x +. b.w in
  let ay1 = a.y +. a.h and by1 = b.y +. b.h in
  let x1_ab = if ax1 <= bx1 then ax1 else bx1 in
  let y1_ab = if ay1 <= by1 then ay1 else by1 in
  let x0 = if x0_ab >= c.x then x0_ab else c.x in
  let y0 = if y0_ab >= c.y then y0_ab else c.y in
  let cx1 = c.x +. c.w and cy1 = c.y +. c.h in
  let x1 = if x1_ab <= cx1 then x1_ab else cx1 in
  let y1 = if y1_ab <= cy1 then y1_ab else cy1 in
  not (x1 <= x0 || y1 <= y0)

let rec pieces_of_ops ops =
  match ops with [] -> [] | op :: rest -> Own op :: pieces_of_ops rest

(* Concatenate immutable piece lists while sharing either side when it is
   empty. Segment tails are immutable, so sharing is safe and avoids copying
   the common empty-post/empty-child cases. *)
let append_pieces xs ys =
  match xs, ys with
  | [], ys -> ys
  | xs, [] -> xs
  | _ -> xs @ ys

(* The node's own emission, captured into [f]: the same decisions the
   shared stacking walk makes for one node — shown, popup promotion,
   dead-clip ghosting, state/alpha, chrome, clip brackets — minus the
   child walk, which the segment build drives through [f.kids].
   Geometry comes from {!Lui_paint.frame_of} and the chrome from
   {!Lui_paint.paint_enter}/{!Lui_paint.paint_leave}, so a fragment
   can never disagree with a full [Lui_paint.paint] about where a
   node sits or what it emits. Ops land in the scene's swapped-in
   fresh buffers so every buffer index they carry is fragment-local.
   Afterwards, children whose inherited context actually moved get
   re-marked (the alpha, containing-block and clip cascades). *)
let clear_frag_ops f =
  f.pre <- [];
  f.post <- [];
  f.pre_pieces <- [];
  f.post_pieces <- [];
  f.glyphs <- [||];
  f.wide <- [||];
  f.fx <- [||];
  f.has_box <- false;
  f.ff.ff_paint_dx <- 0.;
  f.ff.ff_paint_dy <- 0.

let translate_glyphs dx dy glyphs =
  for i = 0 to Array.length glyphs - 1 do
    let g = glyphs.(i) in
    g.gbox.gx <- g.gbox.gx +. dx;
    g.gbox.gy <- g.gbox.gy +. dy
  done

let rec mark_repaint_kids rt = function
  | [] -> ()
  | (k, _) :: rest ->
      mark_repaint rt k;
      mark_repaint_kids rt rest

let rec mark_geom_kids rt = function
  | [] -> ()
  | (k, _) :: rest ->
      mark_geom rt k;
      mark_geom_kids rt rest

let repaint_frag rt ctx store scene (f : frag) id kind ~parent_r
    ~alpha_in ~clip_in =
  (* Geometry-only repaints invalidate pieces conservatively. Preserve an
     existing stale flag, though: a child-order rebuild may coincide with
     the parent's pure translation, and translation must not erase that
     structural invalidation. *)
  let pieces_were_stale = f.pieces_stale in
  f.pieces_stale <- true;
  let old_alpha = f.ff.ff_alpha_out and old_cp = f.child_parent
  and old_clip = f.clip_out in
  f.ff.ff_alpha_in <- alpha_in;
  f.parent_r <- parent_r;
  f.kind <- kind;
  (* Store-level sibling position only matters when chrome is replanned.
     Geometry-only reuse can keep the old value: [mark_last_flip] hard-repaints
     the old and new last siblings whenever child order changes. *)
  let vp = ctx.Lui_paint.viewport in
  if ctx.Lui_paint.hooks.hidden id || not (Lui_paint.node_shown store id) then begin
    (* Hidden: the walk never reaches the node — no chrome, no
       children, no popup search. *)
    clear_frag_ops f;
    f.show_kids <- false;
    f.resolved <- rect 0. 0. 0. 0.;
    f.child_parent <- parent_r;
    f.clip_out <- clip_in;
    f.ff.ff_alpha_out <- alpha_in;
    f.born <- true;
    f.repaint <- false;
    f.hard <- false
  end
  else begin
    let popup = Lui_paint.popup_kind kind in
    let contents =
      if f.born && f.simple_flow && not popup && not f.hard
      then f.simple_contents
      else Lui_paint.unboxed store id
    in
    (* A promoted popup escapes the inherited clip entirely: the walk
       re-enters it under a fresh clip context in the overlay drain. *)
    let clip_in =
      if popup && not contents then None
      else clip_in
    in
    let p = ctx.Lui_paint.hooks.layout id in
    (* Most flow nodes have no positioned-box resolution and do not clip
       their children. Their fast geometry check needs only the snapped
       layout rect; allocating the full frame and clipped rect for every
       shifted row dominates retained translation cost. Positioned and
       clipping nodes keep the shared exact path. *)
    let simple_flow = f.born && f.simple_flow && not f.hard in
    let exact_frame, fr_rect, fr_parent_r, fr_contents, child_clip, node_visible =
      if simple_flow then begin
        let r =
          Lui_scene.rect_snap
            (match p.Lui_paint.p_override with
             | Some r -> r
             | None -> p.Lui_paint.p_rect)
        in
        let visible =
          match clip_in with
          | Some cr -> rect_overlaps3 r cr vp
          | None -> rect_overlaps r vp
        in
        let child_clip =
          if f.simple_clips then
            Some
              (match clip_in with
               | Some cr -> Lui_scene.rect_intersect r cr
               | None -> r)
          else clip_in
        in
        (None, r, (if contents then parent_r else r), contents, child_clip, visible)
      end
      else begin
        let fr, child_clip =
          Lui_paint.frame_of ~scale:ctx.Lui_paint.scale ~viewport:vp store
            id kind p parent_r clip_in
        in
        (Some fr, fr.Lui_paint.f_rect, fr.Lui_paint.f_parent_r, fr.Lui_paint.f_contents,
         child_clip, rect_overlaps fr.Lui_paint.f_clipped vp)
      end
    in
    if Lui_paint.clip_dead ~viewport:vp clip_in then begin
      (* Ghosted by a dead ancestor clip: no chrome, but the subtree
         still walks — a promoted popup inside can escape, and the
         ghost context keeps threading the accumulated alpha down to
         it. *)
      clear_frag_ops f;
      f.resolved <- fr_rect;
      f.child_parent <- fr_parent_r;
      f.clip_out <- child_clip;
      f.ff.ff_alpha_out <-
        Lui_paint.paint_ghost_enter ctx store alpha_in id contents;
      f.show_kids <- true;
      f.born <- true;
      f.repaint <- false;
      f.hard <- false
    end
    else begin
      (* Node-not-drawn vs subtree-invisible: only the node's own
         chrome is skipped when its painted area misses the frame;
         the subtree still walks. A pure translation shifts every
         absolute coordinate in the cached ops — no re-plan. *)
      let node_drawn =
        (not fr_contents)
        && (rect_empty fr_rect
            || node_visible)
      in
      let dx = fr_rect.x -. f.resolved.x in
      let dy = fr_rect.y -. f.resolved.y in
      if
        f.born && node_drawn = f.has_box
        && (not f.hard)
        && Array.length f.fx = 0
        && fr_rect.w = f.resolved.w
        && fr_rect.h = f.resolved.h
        && not (Lui_paint.viewport_anchored kind)
      then begin
        if dx <> 0. || dy <> 0. then begin
          translate_glyphs dx dy f.glyphs;
          f.emit_source <- [||];
          f.emit_valid <- false
        end;
        f.ff.ff_paint_dx <- f.ff.ff_paint_dx +. dx;
        f.ff.ff_paint_dy <- f.ff.ff_paint_dy +. dy;
        f.resolved <- fr_rect;
        f.child_parent <- fr_parent_r;
        f.clip_out <- child_clip;
        (* [alpha_out], [show_kids] and the piece list stand: the cached
           ops were painted under them and a geom-only mark cannot have
           moved the alpha channel. *)
        f.pieces_stale <- pieces_were_stale;
        f.repaint <- false;
        f.hard <- false;
        rt.stat_fast <- rt.stat_fast + 1
      end
      else begin
        (* Mirrors [default_chrome]'s [last_sibling] read exactly. This is
           refreshed only when chrome is replanned; child-order churn hard-
           repaints the affected last siblings through [mark_last_flip]. *)
        f.was_last <-
          (match Lui_store.parent store id with
           | Some pid -> (
             match Lui_store.last_child_id store pid with
             | Some last -> last = id
             | None -> true)
           | None -> true);
        let saved_ops = scene.ops
        and saved_glyphs = scene.glyphs
        and saved_wide = scene.wide
        and saved_fx = scene.effects in
        scene.ops <- [];
        scene.glyphs <- [];
        scene.wide <- [];
        scene.effects <- [];
        let fr =
          match exact_frame with
          | Some fr -> fr
          | None ->
              fst
                (Lui_paint.frame_of ~scale:ctx.Lui_paint.scale ~viewport:vp store
                   id kind p parent_r clip_in)
        in
        f.simple_flow <-
          (p.Lui_paint.p_override <> None || Lui_paint.position_is_simple store id)
          && not popup;
        f.simple_contents <- fr.Lui_paint.f_contents;
        f.simple_clips <- fr.Lui_paint.f_clips;
        let switch_face_override =
          if kind = "switch" then Some (switch_face rt ctx store id) else None in
        let br = Lui_paint.paint_enter ?switch_face_override ctx store scene alpha_in fr in
        f.pre <- List.rev scene.ops;
        scene.ops <- [];
        if br.Lui_paint.b_emit then
          Lui_paint.paint_leave ctx store scene br.Lui_paint.b_ctx fr;
        f.post <- List.rev scene.ops;
        f.pre_pieces <- pieces_of_ops f.pre;
        f.post_pieces <- pieces_of_ops f.post;
        f.glyphs <- Array.of_list (List.rev scene.glyphs);
        f.wide <- Array.of_list (List.rev scene.wide);
        f.fx <- Array.of_list scene.effects;
        scene.ops <- saved_ops;
        scene.glyphs <- saved_glyphs;
        scene.wide <- saved_wide;
        scene.effects <- saved_fx;
        f.has_box <- br.Lui_paint.b_emit;
        f.ff.ff_paint_dx <- 0.;
        f.ff.ff_paint_dy <- 0.;
        f.show_kids <- br.Lui_paint.b_down;
        f.ff.ff_alpha_out <- br.Lui_paint.b_ctx;
        f.resolved <- fr_rect;
        f.child_parent <- fr_parent_r;
        f.clip_out <- child_clip;
        f.born <- true;
        f.repaint <- false;
        f.hard <- false;
        rt.stat_repaints <- rt.stat_repaints + 1
      end
    end
  end;
  (* Inherited-context cascade: children painted under the old values
     must re-derive when any moved — alpha moves re-plan, a pure
     containing-block or clip-context shift may only need
     re-positioning. *)
  if f.ff.ff_alpha_out <> old_alpha then mark_repaint_kids rt f.kids
  else if f.child_parent <> old_cp || f.clip_out <> old_clip then
    mark_geom_kids rt f.kids

(* Parent context for a pending repaint, painting the parent first so
   the inherited alpha/containing-block/clip are current. [None]
   while the parent's subtree is culled — the child keeps its marks
   for when the branch surfaces. *)
let rec parent_ctx rt store ctx scene vp id =
  let p = paint_parent_id rt store id in
  if p <> 0 then begin
    let pf = frag_of rt p in
    ignore (ensure_painted rt store ctx scene vp pf);
    if pf.show_kids then Some (pf.child_parent, pf.ff.ff_alpha_out, pf.clip_out)
    else None
  end
  else Some (vp, 1., None)

(* Paint [f] if it is marked or unborn — parent context first so the
   inherited values are current. Returns whether [f] holds fresh ops
   afterwards (false only while an ancestor culls it). *)
and ensure_painted rt store ctx scene vp (f : frag) : bool =
  if f.repaint || not f.born then begin
    if not (Lui_store.mem store f.self) then begin
      (* Marked after the node died — drop the fragment. *)
      Hashtbl.remove rt.frags f.self;
      false
    end
    else
      match parent_ctx rt store ctx scene vp f.self with
      | None -> false
      | Some (parent_r, alpha_in, clip_in) ->
        repaint_frag rt ctx store scene f f.self
          (Lui_store.kind store f.self) ~parent_r ~alpha_in ~clip_in;
        true
  end
  else f.born

let rec same_glyph_sources xs ys =
  match xs, ys with
  | [], [] -> true
  | x :: xs', y :: ys' -> x == y && same_glyph_sources xs' ys'
  | _ -> false

let rec drop_list n xs =
  if n <= 0 then xs
  else match xs with
    | [] -> []
    | _ :: rest -> drop_list (n - 1) rest

(* [sources] are in reverse emission order. A matching prefix therefore
   covers the later-painted glyphs that form the reusable tail of the final
   display list. Immutable list cells can only be shared as a tail, so a
   changed last-painted fragment still requires rebuilding the preceding
   display prefix. *)
let rec common_glyph_prefix_length current previous =
  match current, previous with
  | x :: current_rest, y :: previous_rest when x == y ->
      1 + common_glyph_prefix_length current_rest previous_rest
  | _ -> 0

let rec prepend_glyph_array source i acc =
  if i < 0 then acc
  else prepend_glyph_array source (i - 1) (source.(i) :: acc)

let rec concat_glyph_sources remaining sources glyphs parts_rev =
  if remaining = 0 then glyphs, parts_rev
  else
    match sources with
    | source :: rest ->
        let glyphs =
          prepend_glyph_array source (Array.length source - 1) glyphs
        in
        concat_glyph_sources (remaining - 1) rest glyphs (glyphs :: parts_rev)
    | [] -> invalid_arg "glyph cache source list changed while rebuilding"

(* Materialize-threaded state: running buffer bases plus the frame
   generation that makes each fragment's buffers append once. *)
type mat = {
  m_ctx : Lui_paint.ctx;
  m_gen : int;
  mutable gcount : int;
  mutable wcount : int;
  mutable ecount : int;
  mutable fx_rev : effect_op list;
  (* Glyph arrays in reverse emission order. The final display list is
     consed once from these arrays instead of consing every glyph into a
     reversed list and then allocating a second list when reversing it. *)
  mutable glyph_sources : glyph array list;
  m_collect_glyphs : bool;
}

(* Physical identity on frag lists — [sub_pops] change detection. *)
let rec same_frags xs ys =
  match (xs, ys) with
  | [], [] -> true
  | x :: xs', y :: ys' -> x == y && same_frags xs' ys'
  | _ -> false

(* Bring one child current — repaint under this parent's resolved
   context, rebuild its own segment — then let the fold read its
   emit-status. Culled parents skip this entirely: the marks persist
   and surface when the branch does. *)
let rec ensure_kid rt store scene m (f : frag) (k, _d) =
  let kf = frag_of rt k in
  if kf.rekids then build_kids rt store kf k;
  if kf.repaint || not kf.born then begin
    if Lui_store.mem store k then
      repaint_frag rt m.m_ctx store scene kf k
        (Lui_store.kind store k)
        ~parent_r:f.child_parent ~alpha_in:f.ff.ff_alpha_out
        ~clip_in:f.clip_out
  end;
  if kf.born && kf.seg_dirty then
    if kf.pieces_stale then rebuild_seg rt store scene m kf
    else kf.seg_dirty <- false

(* Rebuild [f.seg]/[f.sub_pops] from the current pieces, descending
   into dirty children first so every kid's emit-status is fresh when
   the fold reads it. Clean kids contribute their memoized pieces for
   free; culled kids are not enumerated at all. *)
and rebuild_seg rt store scene m (f : frag) =
  rt.stat_visits <- rt.stat_visits + 1;
  f.seg_dirty <- false;
  f.pieces_stale <- false;
  let old_pops = f.sub_pops in
  if f.show_kids then begin
    List.iter (ensure_kid rt store scene m f) f.kids;
    let rec kid_pieces kids =
      match kids with
      | [] -> []
      | (k, deferred) :: rest ->
        let tail = kid_pieces rest in
        let kf = frag_of rt k in
        if deferred || not kf.emitted then tail else Sub kf :: tail
    in
    f.seg <-
      append_pieces f.pre_pieces
        (append_pieces (kid_pieces f.kids) f.post_pieces);
    (* Only the next drain level: a deferred kid contributes itself;
       the popups *it* promotes wait behind it in the drain queue,
       exactly like the walk's deferred thunk enqueuing during the
       drain. *)
    let rec collect_sub_pops = function
      | [] -> []
      | (k, deferred) :: rest ->
        let tail = collect_sub_pops rest in
        let kf = frag_of rt k in
        if deferred then kf :: tail
        else
          let rec append_front xs tail =
            match xs with
            | [] -> tail
            | x :: xs -> x :: append_front xs tail
          in
          append_front kf.sub_pops tail
    in
    f.sub_pops <- collect_sub_pops f.kids
  end
  else begin
    f.seg <- append_pieces f.pre_pieces f.post_pieces;
    f.sub_pops <- []
  end;
  (* Emit-status and next-level promotion flips both re-derive the
     parent's piece/promotion lists. *)
  let e = f.seg <> [] in
  if e <> f.emitted || not (same_frags old_pops f.sub_pops) then begin
    f.emitted <- e;
    flip_to_parent rt store f
  end

(* Append a fragment's local buffers to the frame's, recording the
   bases its ops need. Glyph records carry their own [gwide] link into
   [scene.wide] — re-based here. *)
let push_buffers (scene : Lui_scene.t) m (f : frag) =
  let wbase = m.wcount in
  Array.iter (fun w -> scene.wide <- w :: scene.wide) f.wide;
  m.wcount <- wbase + Array.length f.wide;
  let ebase = m.ecount in
  Array.iter (fun e -> m.fx_rev <- e :: m.fx_rev) f.fx;
  m.ecount <- ebase + Array.length f.fx;
  let gbase = m.gcount in
  let glyphs =
    if f.emit_source == f.glyphs && f.emit_valid
       && f.ff.ff_emit_dx = f.ff.ff_paint_dx
       && f.ff.ff_emit_dy = f.ff.ff_paint_dy
       && f.emit_wbase = wbase
    then f.emit_glyphs
    else begin
      let needs_wide_rebase =
        let rec loop i = i < Array.length f.glyphs && (f.glyphs.(i).gwide > 0 || loop (i + 1)) in
        loop 0
      in
      let glyphs =
        if not needs_wide_rebase then f.glyphs
        else
          Array.map
            (fun g ->
              if g.gwide > 0 then { (Lui_scene.copy_glyph g) with gwide = g.gwide + wbase } else g)
            f.glyphs
      in
      f.emit_source <- f.glyphs;
      f.emit_valid <- true;
      f.ff.ff_emit_dx <- f.ff.ff_paint_dx;
      f.ff.ff_emit_dy <- f.ff.ff_paint_dy;
      f.emit_wbase <- wbase;
      f.emit_glyphs <- glyphs;
      glyphs
    end
  in
  if m.m_collect_glyphs then m.glyph_sources <- glyphs :: m.glyph_sources
  else Array.iter (fun g -> scene.glyphs <- g :: scene.glyphs) glyphs;
  m.gcount <- gbase + Array.length f.glyphs;
  f.gbase <- gbase;
  f.wbase <- wbase;
  f.ebase <- ebase;
  f.gen <- m.m_gen

(* Re-base a fragment-local op onto the frame buffers. Ops without
   buffer links are shared unchanged. *)
let rebase (f : frag) (op : op) : op =
  let op =
    if f.ff.ff_paint_dx <> 0. || f.ff.ff_paint_dy <> 0. then translate_op f.ff.ff_paint_dx f.ff.ff_paint_dy op
    else op
  in
  match op with
  | Glyphs g ->
    Glyphs
      { g with
        gstart = g.gstart + f.gbase;
        gend = g.gend + f.gbase;
        gwide2 = (if g.gwide2 > 0 then g.gwide2 + f.wbase else 0) }
  | Fill fl when fl.fwide > 0 ->
    Fill { fl with fwide = fl.fwide + f.wbase }
  | Shadow s when s.swide > 0 ->
    Shadow { s with swide = s.swide + f.wbase }
  | Effect e -> Effect { e with edindex = e.edindex + f.ebase }
  | op -> op

(* Emit a segment: each [Sub] reference descends into the child's own
     memoized pieces — only emitting nodes are ever visited. *)
let rec emit_seg (scene : Lui_scene.t) m (f : frag) =
  emit_pieces scene m f f.seg

and emit_pieces scene m f pieces =
  match pieces with
  | [] -> ()
  | piece :: rest ->
    (match piece with
     | Own op ->
       if f.gen <> m.m_gen then push_buffers scene m f;
       scene.ops <- rebase f op :: scene.ops
     | Sub g -> emit_seg scene m g);
    emit_pieces scene m f rest

(* Snapshot only one promoted surface's display list, sharing atlas pixels.
   An exiting snapshot has no store nodes, handlers, or hit-test presence. *)
let capture_surface rt scene m surface =
  let capture =
    Lui_scene.create ~mask_atlas:scene.mask_atlas ~color_atlas:scene.color_atlas
  in
  rt.mgen <- rt.mgen + 1;
  let local =
    { m with m_gen = rt.mgen; gcount = 0; wcount = 0; ecount = 0; fx_rev = [];
             glyph_sources = []; m_collect_glyphs = true }
  in
  emit_seg capture local surface;
  let snapshot = fresh_frag surface.self in
  snapshot.pre <- List.rev capture.ops;
  (* Live snapshots share glyph records with their source fragments.
     Geometry-only updates therefore keep the overlay positioned
     correctly without copying every glyph whenever the surface is
     refreshed. [freeze_motion_snapshot] copies them once when the
     surface starts exiting, after which the ghost must not follow any
     remaining live-node mutation. Capture concatenates fragment arrays
     directly instead of paying for a temporary scene glyph list. *)
  snapshot.glyphs <- Array.concat (List.rev local.glyph_sources);
  snapshot.wide <- Array.of_list (List.rev capture.wide);
  snapshot.fx <- Array.of_list (List.rev local.fx_rev);
  snapshot

let freeze_motion_snapshot motion =
  let snapshot = motion.snapshot in
  snapshot.glyphs <- Array.map Lui_scene.copy_glyph snapshot.glyphs

let popup_scene rt parent material surface =
  let part = capture_surface rt parent material surface in
  let r = surface.resolved in
  let dx = -.r.x and dy = -.r.y in
  let scene = Lui_scene.create ~mask_atlas:parent.mask_atlas
      ~color_atlas:parent.color_atlas in
  Lui_scene.reset scene ~width:(int_of_float r.w) ~height:(int_of_float r.h)
    ~scale:parent.scale ~clear:(color 0 0 0 0);
  scene.text <- parent.text;
  scene.ops <- List.map (translate_op dx dy) part.pre;
  scene.glyphs <- Array.to_list (Array.map
    (fun g ->
       let copy = Lui_scene.copy_glyph g in
       copy.gbox.gx <- copy.gbox.gx +. dx;
       copy.gbox.gy <- copy.gbox.gy +. dy;
       copy)
    part.glyphs);
  scene.wide <- Array.to_list part.wide;
  scene.effects <- Array.to_list part.fx;
  scene

let emit_surface scene m viewport motion alpha zoom_progress =
  (* Scene chrome uses zero as its legacy default opacity. A fully transparent
     animation frame must therefore emit no operations, including its scrim. *)
  if alpha <= 0. then () else
  let zoom = 0.95 +. (0.05 *. zoom_progress) in
  let cx = motion.bounds.x +. (motion.bounds.w /. 2.)
  and cy = motion.bounds.y +. (motion.bounds.h /. 2.) in
  let point_x x = cx +. ((x -. cx) *. zoom)
  and point_y y = cy +. ((y -. cy) *. zoom) in
  let box r =
    { x = point_x r.x; y = point_y r.y; w = r.w *. zoom; h = r.h *. zoom }
  in
  let radii (a, b, c, d) = (a *. zoom, b *. zoom, c *. zoom, d *. zoom) in
  let transform = function
    | Fill f ->
        Fill
          {
            f with
            frect = (if f.frect = viewport then f.frect else box f.frect);
            fradii = radii f.fradii;
            fborder = radii f.fborder;
            fopacity = f.fopacity *. alpha;
          }
    | Shadow s ->
        Shadow
          {
            s with
            srect = box s.srect;
            scast = box s.scast;
            sradii = radii s.sradii;
            scast_radii = radii s.scast_radii;
            sblur = s.sblur *. zoom;
            sopacity = s.sopacity *. alpha;
          }
    | Image i ->
        Image
          {
            i with
            irect2 = box i.irect2;
            iradii = radii i.iradii;
            iopacity = i.iopacity *. alpha;
          }
    | Glyphs g -> Glyphs { g with gopacity = g.gopacity *. alpha }
    | Push_clip c ->
        Push_clip { c with crect = box c.crect; cradii = radii c.cradii }
    | Effect e ->
        Effect
          {
            e with
            edrect = box e.edrect;
            edradii = radii e.edradii;
            edopacity = e.edopacity *. alpha;
          }
    | Hole h ->
        Hole
          {
            h with
            hrect = box h.hrect;
            hradii = radii h.hradii;
            hopacity = h.hopacity *. alpha;
          }
    | Vector v ->
        Vector
          {
            v with
            vbounds = box v.vbounds;
            vspans =
              Array.map
                (fun span -> { span with vsrect = box span.vsrect })
                v.vspans;
            vopacity = v.vopacity *. alpha;
          }
    | Pop_clip -> Pop_clip
  in
  let snapshot = motion.snapshot in
  let visual =
    if zoom_progress = 1. then snapshot
    else
      {
        snapshot with
        glyphs =
          Array.map
            (fun g ->
              let copy = Lui_scene.copy_glyph g in
              { copy with
                gbox = {
                  gx = point_x g.gbox.gx;
                  gy = point_y g.gbox.gy;
                  gw = g.gbox.gw *. zoom;
                  gh = g.gbox.gh *. zoom;
                } })
            snapshot.glyphs;
      }
  in
  push_buffers scene m visual;
  List.iter
    (fun op ->
      let op = if alpha = 1. && zoom_progress = 1. then op else transform op in
      scene.ops <- rebase visual op :: scene.ops)
    snapshot.pre

let present_surfaces rt scene m viewport store ~refresh live =
  let now = Option.get rt.now in
  let seen = Hashtbl.create (List.length live) in
  List.iter
    (fun (surface : frag) ->
      Hashtbl.add seen surface.self ();
      match Hashtbl.find_opt rt.surfaces surface.self with
      | None ->
          let snapshot = capture_surface rt scene m surface in
          let declaration =
            Lui_store.string_prop store surface.self "transition"
          in
          let opacity_timing, zoom_timing =
            surface_timings declaration surface.kind
          in
          Hashtbl.add rt.surfaces surface.self
            {
              snapshot;
              bounds = surface.resolved;
              opacity =
                surface_track ~now ~from_value:0. ~target_value:1.
                  opacity_timing;
              zoom =
                surface_track ~now ~from_value:0. ~target_value:1. zoom_timing;
              timings = (opacity_timing, zoom_timing);
              declaration;
            }
      | Some motion ->
          if refresh then begin
            motion.snapshot <- capture_surface rt scene m surface;
            let declaration =
              Lui_store.string_prop store surface.self "transition"
            in
            if declaration <> motion.declaration then begin
              motion.timings <- surface_timings declaration surface.kind;
              motion.declaration <- declaration
            end
          end;
          motion.bounds <- surface.resolved;
          if motion.opacity.target_value <> 1. then begin
            let opacity_timing, zoom_timing = motion.timings in
            motion.opacity <-
              surface_track ~now ~from_value:(surface_alpha now motion)
                ~target_value:1. opacity_timing;
            motion.zoom <-
              surface_track ~now
                ~from_value:(track_value now motion.zoom)
                ~target_value:1. zoom_timing
          end)
    live;
  Hashtbl.filter_map_inplace
    (fun id motion ->
      if (not (Hashtbl.mem seen id)) && motion.opacity.target_value <> 0. then begin
        (* A removed surface cannot receive further live geometry updates, so
           its shared glyph snapshot is already frozen. Hidden surfaces still
           need a copy because their nodes may continue to move or repaint. *)
        if Lui_store.mem store id then freeze_motion_snapshot motion;
        let opacity_timing, zoom_timing = motion.timings in
        motion.opacity <-
          surface_track ~now ~from_value:(surface_alpha now motion)
            ~target_value:0. opacity_timing;
        motion.zoom <-
          surface_track ~now
            ~from_value:(track_value now motion.zoom)
            ~target_value:0. zoom_timing
      end;
      if
        motion.opacity.target_value = 0.
        && (not (track_active now motion.opacity))
        && not (track_active now motion.zoom)
      then None
      else Some motion)
    rt.surfaces;
  (* Exiting shells remain behind the current live overlay stack. *)
  let closing =
    List.filter
      (fun id -> (not (Hashtbl.mem seen id)) && Hashtbl.mem rt.surfaces id)
      rt.surface_order
  in
  rt.surface_order <-
    closing @ List.map (fun (surface : frag) -> surface.self) live;
  List.iter
    (fun id ->
      let motion = Hashtbl.find rt.surfaces id in
      emit_surface scene m viewport motion (surface_alpha now motion)
        (track_value now motion.zoom))
    rt.surface_order

let paint_retained rt hooks store (scene : Lui_scene.t) ?moved ?hints ?vlists
    ?present_popup
    ~width ~height ~scale ~clear () =
  let vp = rect 0. 0. (float width) (float height) in
  if vp <> rt.vp || scale <> rt.scale then begin
    (* Culling and fixed-position resolution key on the frame. *)
    invalidate rt;
    rt.vp <- vp;
    rt.scale <- scale
  end;
  if Lui_store.revision store <> rt.rev then advance rt store;
  rt.mounted <- hooks.Lui_paint.mounted_children;
  if rt.resync then begin
    rt.resync <- false;
    List.iter
      (fun root ->
        Lui_store.iter_preorder ~root store (fun id ->
          mark_rekids rt store id))
      (Lui_store.root_ids store)
  end;
  (* A virtual list whose mounted window slid (scroll, resize) has a
     stale kids list even though no store op named it. *)
  (match vlists with
   | Some ids ->
     List.iter
       (fun id ->
         let now = rt.mounted id in
         let before = Hashtbl.find_opt rt.vwin id in
         if now <> before then mark_rekids rt store id)
       ids
   | None -> ());
  (match moved with
   | Some mv -> Hashtbl.iter (fun id () ->
       if Lui_store.mem store id then mark_geom rt id) mv
   | None -> ());
  (match hints with
   | Some h -> Hashtbl.iter (fun id () ->
       if Lui_store.mem store id then begin
         mark_repaint rt id;
         mark_composed_ancestor rt store id
       end) h
   | None -> ());
  if rt.motion_dirty then
    Hashtbl.iter (fun id motion ->
      if motion.travel.from_value <> motion.travel.target_value then begin
        mark_repaint rt id;
        mark_composed_ancestor rt store id
      end) rt.switches;
  if rt.dirty || rt.motion_dirty then begin
    let refresh_surfaces = rt.dirty in
    rt.motion_dirty <- false;
    let m =
      { m_ctx =
          { Lui_paint.hooks; scale; viewport = vp;
            deferred = Queue.create () };
        m_gen =
          (rt.mgen <- rt.mgen + 1; rt.mgen);
        gcount = 0; wcount = 0; ecount = 0; fx_rev = []; glyph_sources = [];
        m_collect_glyphs = present_popup = None }
    in
    Lui_scene.reset scene ~width ~height ~scale ~clear;
    (* Kid lists first: parent links must be current before repaints
       resolve their context. *)
    Hashtbl.iter
      (fun id () ->
        match Hashtbl.find_opt rt.frags id with
        | Some f when f.rekids -> build_kids rt store f id
        | _ -> ())
      rt.pend_kids;
    (* Roots anchor the paint tree — link them. Dirty subtrees
       rebuild through the worklist; emit-status flips re-mark
       parents into it. Marks under a culled branch are skipped —
       their flags persist and the ancestor's own rebuild descends
       into them when the branch surfaces. *)
    let roots = Lui_store.root_ids store in
    List.iter (fun id -> Hashtbl.replace rt.fparent id 0) roots;
    while Hashtbl.length rt.pend_segs > 0 do
      let ids =
        Hashtbl.fold (fun id () acc -> id :: acc) rt.pend_segs []
      in
      Hashtbl.reset rt.pend_segs;
      List.iter
        (fun id ->
          match Hashtbl.find rt.frags id with
          | f when f.seg_dirty ->
            let p = paint_parent_id rt store id in
            if p <> 0 then begin
              let pf = frag_of rt p in
              if (not pf.born) || pf.show_kids then
                if ensure_painted rt store m.m_ctx scene vp f then
                  if f.pieces_stale then rebuild_seg rt store scene m f
                  else f.seg_dirty <- false
            end
            else if ensure_painted rt store m.m_ctx scene vp f then
              if f.pieces_stale then rebuild_seg rt store scene m f
              else f.seg_dirty <- false
          | _ -> ()
          | exception Not_found -> ())
        ids
    done;
    (* Clean roots need no rebuild — their piece lists hold [Sub]
       references that already point at the fresh child segments. *)
    List.iter
      (fun id ->
        let f = frag_of rt id in
        if f.seg_dirty || f.repaint || not f.born then
          if ensure_painted rt store m.m_ctx scene vp f then
            if f.pieces_stale then rebuild_seg rt store scene m f
            else f.seg_dirty <- false)
      roots;
    let root_frags = List.map (frag_of rt) roots in
    (* A root that is itself a popup kind promotes like any other
       node — the walk defers it to the overlay pass too. *)
    let promotes (f : frag) =
      Lui_paint.popup_kind (Lui_store.kind store f.self)
      && not (Lui_paint.unboxed store f.self)
    in
    List.iter
      (fun f -> if not (promotes f) then emit_seg scene m f)
      root_frags;
    (* Overlay drain: the walk's deferred queue — each subtree's
       next-level promotions in forest order, emitting a memoized
       segment apiece and seeding the level behind them. *)
    let drain = Queue.create () in
    List.iter
      (fun f ->
        if promotes f then Queue.add f drain
        else List.iter (fun g -> Queue.add g drain) f.sub_pops)
      root_frags;
    let live = ref [] in
    let motion_enabled = rt.now <> None && not rt.reduced_motion in
    while not (Queue.is_empty drain) do
      let g = Queue.pop drain in
      let presented =
        g.emitted && not (rect_empty g.resolved)
        && (match g.kind, present_popup with
            | ("dropdown-menu" | "context-menu" | "popover" | "tooltip"), Some (present, _) ->
              present g.self g.kind g.resolved
                (fun () -> popup_scene rt scene m g)
            | _ -> false) in
      if not presented then begin
        if motion_enabled then (if g.emitted then live := g :: !live)
        else emit_seg scene m g
      end;
      List.iter (fun h -> Queue.add h drain) g.sub_pops
    done;
    if motion_enabled then present_surfaces rt scene m vp store ~refresh:refresh_surfaces (List.rev !live);
    Option.iter (fun (_, finish) -> finish ()) present_popup;
    while not (Queue.is_empty m.m_ctx.Lui_paint.deferred) do
      (Queue.pop m.m_ctx.Lui_paint.deferred) ()
    done;
    if m.m_collect_glyphs then begin
      if same_glyph_sources m.glyph_sources rt.glyph_cache_sources then
        scene.glyphs <- rt.glyph_cache_list
      else begin
        let matching_prefix =
          common_glyph_prefix_length m.glyph_sources rt.glyph_cache_sources
        in
        let current_length = List.length m.glyph_sources in
        let previous_length = List.length rt.glyph_cache_sources in
        let reused_parts_rev =
          if matching_prefix = 0 then []
          else drop_list (previous_length - matching_prefix) rt.glyph_cache_parts
        in
        let initial =
          match reused_parts_rev with
          | checkpoint :: _ -> checkpoint
          | [] -> []
        in
        let remaining = current_length - matching_prefix in
        let new_sources = drop_list matching_prefix m.glyph_sources in
        let glyphs, parts_rev =
          concat_glyph_sources remaining new_sources initial []
        in
        scene.glyphs <- glyphs;
        rt.glyph_cache_sources <- m.glyph_sources;
        rt.glyph_cache_list <- glyphs;
        rt.glyph_cache_parts <- parts_rev @ reused_parts_rev
      end
    end else begin
      scene.glyphs <- List.rev scene.glyphs;
      rt.glyph_cache_sources <- [];
      rt.glyph_cache_list <- [];
      rt.glyph_cache_parts <- []
    end;
    scene.ops <- List.rev scene.ops;
    scene.wide <- List.rev scene.wide;
    scene.effects <- List.rev m.fx_rev;
    (* Marks raised while materializing were consumed through the
       same frame's worklists — nothing may leak a phantom dirty into
       the next frame. Fragment flags persist independently for
       culled branches. *)
    Hashtbl.reset rt.pend_kids;
    Hashtbl.reset rt.pend_segs;
    rt.dirty <- false;
  end
  else begin
    (* Nothing the fragments depend on moved — the buffers stand.
       Frame identity still tracks the caller's size/clear so later
       consumers read current dimensions. *)
    scene.width <- width;
    scene.height <- height;
    scene.scale <- scale;
    scene.clear <- clear
  end
