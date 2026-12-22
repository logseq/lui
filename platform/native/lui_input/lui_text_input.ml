(* Editable text-input state — see lui_text_input.mli for the
   contract. Owns the shadow text buffer (what the app last saw),
   caret/selection anchor, the host-side undo chain and the embedded
   {!Lui_ime} composition machine. Pure transitions: edits return
   [`Dispatch (TextChanged ...)], [`Mirror_text ...] (write the
   shadow into the store prop) and [`Repaint] actions the driver
   performs. *)

open Lui_protocol

type state = {
  node : int;           (* node this session is attached to *)
  controlled : bool;
  session : int;
      (* session id — bumps on every attach, so model responses
         cannot be mistaken across session boundaries *)
  text : string;
      (* latest text value as the app sees it: the store prop lags
         one frame behind dispatched edits, so caret math runs on
         this shadow *)
  local_rev : int;
      (* host-side edit counter — every TextEdit bumps it *)
  model_rev : int;
      (* count of model-side texts adopted — every Correction and
         Reset bumps it *)
  model : string;
      (* the store prop as last observed — the baseline that tells
         an Ack (model echoing our mirror) from a genuine
         model-side change *)
  dirty_since_model : bool;
      (* local edits exist that the model has not echoed yet *)
  response : [ `None | `Ack | `Correction | `Reset ];
      (* the last model response classification — see
         {!sync_model}; observability for the revision protocol *)
  caret : int;          (* byte offset into [text] *)
  anchor : int;         (* selection anchor; selection is
                           [min anchor caret .. max anchor caret) *)
  kill : string;        (* last Cocoa ctrl+k kill, for ctrl+y yank *)
  undo : (string * int * int) list;
      (* (text, caret, anchor) snapshots; reset on focus change *)
  redo : (string * int * int) list;
  ime : Lui_ime.state;
      (* composition state machine; marked text rides here, never
         dispatched, until commit lands through the normal path *)
}

let initial =
  { node = 0; controlled = false; session = 0; text = ""; local_rev = 0; model_rev = 0;
    model = ""; dirty_since_model = false; response = `None;
    caret = 0; anchor = 0; kill = "";
    undo = []; redo = []; ime = Lui_ime.initial }

let node st = st.node
let session_id st = st.session
let text st = st.text
let caret st = st.caret
let anchor st = st.anchor
let local_revision st = st.local_rev
let model_revision st = st.model_rev
let model_response st = st.response
let ime st = st.ime
let marked st = st.ime.Lui_ime.marked_text
let composing st = Lui_ime.composing st.ime
let sel_lo st = min st.anchor st.caret
let sel_hi st = max st.anchor st.caret

let with_selection store before after actions =
  if (before.controlled || Lui_store.bool_prop store before.node "selection-enabled")
     && before.node <> 0
     && (before.caret <> after.caret || before.anchor <> after.anchor)
  then
    actions
    @ [ `Dispatch (SelectionChanged (after.node, after.anchor, after.caret)) ]
  else actions

(* Whether the node is a text field that admits TextChanged — focus,
   selection and copy still apply when [read-only] is set. *)
let editable store node =
  node <> 0 && Lui_query.event_supported store node (TextChanged (node, ""))

(* User edits (insert, delete, paste, IME commit, undo) require an
   editable field that is not marked read-only. *)
let accepts_edits store node =
  editable store node && not (Lui_store.bool_prop store node "read-only")

(* Session ids — every attach starts a new session so model
   responses to one session cannot leak into the next. *)
let session_seq = ref 0

(* Re-attach the session to a node on focus change: the composition
   machine hears the focus transition (a live composition cancels
   silently — its actions are dropped here because the driver marks
   the frame anyway), the shadow takes the node's text and the
   caret lands at its end. Selection, undo and the revision
   counters reset — the model baseline is the attached prop. *)
let attach st ~node ~text =
  incr session_seq;
  let ime, _ = Lui_ime.feed_event st.ime (`Focus false) in
  let ime, _ = Lui_ime.feed_event ime (`Focus (node <> 0)) in
  let caret = if node = 0 then 0 else String.length text in
  { node; controlled = false; session = !session_seq; text; local_rev = 0; model_rev = 0;
    model = text; dirty_since_model = false; response = `None;
    caret; anchor = caret; kill = ""; undo = []; redo = []; ime }

let adopt_controlled st ~text ~anchor ~head =
  let anchor = Lui_query.clamp_boundary text anchor
  and caret = Lui_query.clamp_boundary text head in
  let ime =
    if st.ime.active && (st.text <> text || st.anchor <> anchor || st.caret <> caret)
    then
      let ime, _ = Lui_ime.feed_event st.ime (`Focus false) in
      fst (Lui_ime.feed_event ime (`Focus true))
    else st.ime
  in
  { st with controlled = true; text; model = text; anchor; caret; ime;
            dirty_since_model = false; undo = []; redo = [] }

let release_control st = { st with controlled = false }

(* Resume an editor after an owning overlay without reusing its old session id. *)
let restore_edit st saved =
  if st.node <> saved.node then invalid_arg "restoring a different text control";
  let caret = Lui_query.clamp_boundary st.text saved.caret
  and anchor = Lui_query.clamp_boundary st.text saved.anchor in
  if st.text = saved.text then
    { st with caret; anchor; undo = saved.undo; redo = saved.redo }
  else { st with caret; anchor }

let set_caret st ~off ~extend =
  if st.caret = off && (extend || st.anchor = off) then st
  else
    { st with caret = off;
              anchor = (if extend then st.anchor else off) }

(* Splice [ins] over the current selection, pushing undo and
   emitting the resulting TextChanged. *)
let splice_at ?store st ~lo ~hi ins =
  let cur = st.text in
  let next =
    String.sub cur 0 lo ^ ins
    ^ String.sub cur hi (String.length cur - hi)
  in
  let caret' = lo + String.length ins in
  if next = cur && (not st.controlled || (lo = hi && ins = "")) then
    ({ st with caret = caret'; anchor = caret' }, [])
  else begin
    let undo =
      match st.controlled, st.undo with
      | true, _ -> []
      | false, (s, _, _) :: _ when s = cur -> st.undo
      | _ ->
        let u = (cur, st.caret, st.anchor) :: st.undo in
        (* bound the chain *)
        if List.length u > 64 then
          List.rev (List.tl (List.rev u))
        else u
    in
    let edit = `Dispatch (TextEdit (st.node, lo, hi, ins)) in
    let actions =
      if st.controlled then [ `Controlled_edit (lo, hi, ins); `Repaint ]
      else
        let changed =
          [ `Dispatch (TextChanged (st.node, next)); `Mirror_text (st.node, next); `Repaint ]
        in
        if Option.exists (fun store -> Lui_store.bool_prop store st.node "edit-enabled") store
        then edit :: changed else changed
    in
    { st with text = next; caret = caret'; anchor = caret';
              local_rev = st.local_rev + 1;
              dirty_since_model = true;
              undo; redo = [] },
    actions
  end

let splice ?store st ins =
  let n = String.length st.text in
  splice_at ?store st ~lo:(min (sel_lo st) n) ~hi:(min (sel_hi st) n) ins

let delete_between ?store st lo hi =
  splice ?store { st with anchor = lo; caret = hi } ""

let replace_committed store st (range : Lui_ime.range) text =
  if not (Lui_ime.valid_range st.text range) then st, []
  else
    let before = st in
    let ime, _ = Lui_ime.feed_event st.ime (`Commit "") in
    let st, actions = splice_at ~store { st with ime } ~lo:range.start ~hi:range.stop text in
    if actions = [] && (before.ime.active || before.caret <> st.caret || before.anchor <> st.anchor)
    then st, with_selection store before st [`Repaint]
    else st, with_selection store before st actions

let insert store st s =
  let before = st in
  let st, actions = splice ~store st s in
  (st, with_selection store before st actions)


let continuation text pos =
  pos < String.length text && (int_of_char text.[pos] land 0xc0) = 0x80

let diff_edit current next =
  let current_len = String.length current and next_len = String.length next in
  let shared = min current_len next_len in
  let rec prefix i =
    if i < shared && current.[i] = next.[i] then prefix (i + 1) else i
  in
  let from = ref (prefix 0) in
  while !from > 0 && continuation current !from do decr from done;
  let rec suffix count =
    if count < shared - !from
       && current.[current_len - 1 - count] = next.[next_len - 1 - count]
    then suffix (count + 1)
    else count
  in
  let suffix = ref (suffix 0) in
  while !suffix > 0 && continuation current (current_len - !suffix) do decr suffix done;
  while !suffix > 0 && continuation next (next_len - !suffix) do decr suffix done;
  let to_ = current_len - !suffix in
  let insert_len = next_len - !from - !suffix in
  (!from, to_, String.sub next !from insert_len)

let precise_edit store node current next =
  if current <> next && Lui_store.bool_prop store node "edit-enabled" then
    let from_, to_, insert = diff_edit current next in
    [ `Dispatch (TextEdit (node, from_, to_, insert)) ]
  else []

(* Host-side undo/redo of shadow edits — each replay is a local
   edit in revision terms. *)
let undo store st ~shift =
  let before = st in
  match shift, st.undo, st.redo with
  | false, (s, c, a) :: tl, _ ->
    let st =
      { st with redo = (st.text, st.caret, st.anchor) :: st.redo;
                undo = tl; text = s; caret = c; anchor = a;
                local_rev = st.local_rev + 1;
                dirty_since_model = true }
    in
    (st,
     with_selection store before st
       (precise_edit store st.node before.text s
        @ [ `Dispatch (TextChanged (st.node, s));
            `Mirror_text (st.node, s);
            `Repaint ]))
  | true, _, (s, c, a) :: tl ->
    let st =
      { st with undo = (st.text, st.caret, st.anchor) :: st.undo;
                redo = tl; text = s; caret = c; anchor = a;
                local_rev = st.local_rev + 1;
                dirty_since_model = true }
    in
    (st,
     with_selection store before st
       (precise_edit store st.node before.text s
        @ [ `Dispatch (TextChanged (st.node, s));
            `Mirror_text (st.node, s);
            `Repaint ]))
  | _ -> (st, [])

let clamp_grapheme_boundary text offset =
  let offset = Lui_query.clamp_boundary text offset in
  let bounds = Lui_paint.grapheme_bounds text in
  let lo = ref 0 and hi = ref (Array.length bounds - 1) in
  while !lo < !hi do
    let mid = (!lo + !hi + 1) / 2 in
    if bounds.(mid) <= offset then lo := mid else hi := mid - 1
  done;
  bounds.(!lo)

let force_selection ?(clamp = clamp_grapheme_boundary) st ~anchor ~caret =
  { st with
    caret = clamp st.text caret;
    anchor = clamp st.text anchor }

let select_all store st =
  let before = st in
  let st = { st with anchor = 0; caret = String.length st.text } in
  (st, with_selection store before st [ `Repaint ])

(* Click on the editable: click sets the caret, shift-click extends,
   double/triple click selects word/paragraph. *)
let press hooks store rects st ~x ~y ~clicks ~shift =
  let off =
    Lui_query.offset_at_point hooks store rects st.node ~x ~y st.text
  in
  let before = st in
  let st =
    if shift then { st with caret = off }
    else if clicks >= 3 then
      let a, b = Lui_query.line_bounds st.text off in
      { st with anchor = a; caret = b }
    else if clicks = 2 then
      let a, b = Lui_query.word_bounds st.text off in
      { st with anchor = a; caret = b }
    else { st with caret = off; anchor = off }
  in
  (st, with_selection store before st [])

(* Drag-extend the editable selection: the caret follows the
   pointer. *)
let point_move hooks store rects st ~x ~y =
  let before = st in
  let st =
    { st with
      caret =
        Lui_query.offset_at_point hooks store rects st.node ~x ~y
          st.text }
  in
  (st, with_selection store before st [ `Repaint ])

(* Editing keys: submit, deletion, caret motion (prim = Cmd/Ctrl for
   line-bound jumps, Alt for word jumps, Shift to extend). When the
   driver wired a [caret_ops] hook the moves run on the same laid-out
   text the painter resolves — grapheme clusters horizontally,
   visual (soft-wrapped) lines vertically; the codepoint/paragraph
   fallbacks keep tests text-engine free. *)
let cocoa_key_name (k : Lui_input.key) =
  match k with
  | Lui_input.Return -> Some "enter"
  | Lui_input.Backspace -> Some "backspace"
  | Lui_input.Arrow_left -> Some "arrowleft"
  | Lui_input.Arrow_right -> Some "arrowright"
  | Lui_input.Arrow_up -> Some "arrowup"
  | Lui_input.Arrow_down -> Some "arrowdown"
  | Lui_input.Other n ->
    Option.map (fun c -> String.make 1 c) (Lui_input.char_of_scancode n)
  | _ -> None

let edit_key hooks store rects st ~(k : Lui_input.key)
    ~(mods : Lui_input.mods) ~prim ~cocoa =
  let n = st.node in
  let ops =
    match hooks.Lui_query.caret_ops with
    | Some f ->
      let r = Lui_query.Rects.get rects n in
      Some (f store n st.text ~lw:r.Lui_scene.w ~lh:r.Lui_scene.h)
    | None -> None
  in
  let cur = st.text in
  let caret = min st.caret (String.length cur) in
  let prev i =
    match ops with
    | Some o -> o.Lui_query.c_before i
    | None -> Lui_query.utf8_prev cur i
  and next i =
    match ops with
    | Some o -> o.Lui_query.c_after i
    | None -> Lui_query.utf8_next cur i
  in
  let vmove_from dir pos =
    match ops with
    | Some o -> if dir < 0 then o.Lui_query.c_up pos else o.Lui_query.c_down pos
    | None -> Lui_query.move_caret_line hooks store n cur pos dir
  in
  let vmove dir = vmove_from dir caret in
  let visual_line_boundary dir =
    match ops with
    | None ->
      let line_lo, line_hi = Lui_query.line_bounds cur caret in
      if dir < 0 then line_lo else line_hi
    | Some o ->
      let y_at i =
        let _, y, _ = o.Lui_query.c_rect i in
        y
      in
      let y0 = y_at caret in
      let len = String.length cur in
      if dir > 0 then begin
        if y_at len -. y0 <= 0.5 then len
        else
          let rec search lo hi =
            if lo = hi then lo
            else
              let mid = (lo + hi) / 2 in
              if y_at mid -. y0 > 0.5 then search lo mid
              else search (mid + 1) hi
          in
          let boundary = search caret len in
          (* A soft-wrapped line end shares its offset with the next line's
             start; a hard line end stays before the newline. *)
          if boundary > 0 && cur.[boundary - 1] = '\n' then boundary - 1
          else boundary
      end
      else if y0 -. y_at 0 <= 0.5 then 0
      else
        let rec search lo hi =
          if lo = hi then lo
          else
            let mid = (lo + hi) / 2 in
            if y0 -. y_at mid > 0.5 then search (mid + 1) hi
            else search lo mid
        in
        search 0 caret
  in
  let page_move dir =
    let r = Lui_query.Rects.get rects n in
    let line_height = Float.max 1. (snd (hooks.Lui_query.measure store n "Ag")) in
    let steps = max 1 (int_of_float (r.Lui_scene.h /. line_height)) in
    let rec loop i pos =
      if i <= 0 then pos else loop (i - 1) (vmove_from dir pos)
    in
    loop steps caret
  in
  let kill_between lo hi =
    if hi <= lo then (st, [])
    else
      let killed = String.sub cur lo (hi - lo) in
      let st', actions = delete_between ~store st lo hi in
      ({ st' with kill = killed }, actions)
  in
  let apply_cocoa command =
    let move dest = (set_caret st ~off:dest ~extend:mods.shift, [ `Repaint ]) in
    match command with
    | Lui_text_editing.Move movement ->
      let line_lo, line_hi = Lui_query.line_bounds cur caret in
      let dest =
        match movement with
        | Lui_text_editing.Paragraph_start -> line_lo
        | Lui_text_editing.Paragraph_end -> line_hi
        | Lui_text_editing.Backward ->
          if (not mods.shift) && sel_hi st > sel_lo st then sel_lo st else prev caret
        | Lui_text_editing.Forward ->
          if (not mods.shift) && sel_hi st > sel_lo st then sel_hi st else next caret
        | Lui_text_editing.Up -> vmove (-1)
        | Lui_text_editing.Down -> vmove 1
        | Lui_text_editing.Line_start -> visual_line_boundary (-1)
        | Lui_text_editing.Line_end -> visual_line_boundary 1
        | Lui_text_editing.Word_backward -> Lui_query.word_left cur caret
        | Lui_text_editing.Word_forward -> Lui_query.word_right cur caret
        | Lui_text_editing.Page_down -> page_move 1
        | Lui_text_editing.Page_up -> page_move (-1)
      in
      move dest
    | Lui_text_editing.Delete deletion ->
      if not (accepts_edits store n) then (st, [])
      else if sel_hi st > sel_lo st then
        if deletion = Lui_text_editing.Delete_to_paragraph_end then
          kill_between (sel_lo st) (sel_hi st)
        else splice ~store st ""
      else
        (match deletion with
         | Lui_text_editing.Delete_backward ->
           if caret > 0 then delete_between ~store st (prev caret) caret else (st, [])
         | Lui_text_editing.Delete_backward_decomposing ->
           if caret > 0 then delete_between ~store st (Lui_query.utf8_prev cur caret) caret
           else (st, [])
         | Lui_text_editing.Delete_forward ->
           if caret < String.length cur then delete_between ~store st caret (next caret)
           else (st, [])
         | Lui_text_editing.Delete_word_backward ->
           let lo = Lui_query.word_left cur caret in
           if lo < caret then delete_between ~store st lo caret else (st, [])
         | Lui_text_editing.Delete_to_paragraph_end ->
           (match Lui_text_editing.delete_to_paragraph_end_range cur caret with
            | Some (lo, hi) -> kill_between lo hi
            | None -> (st, [])))
    | Lui_text_editing.Transpose ->
      if not (accepts_edits store n) || sel_hi st > sel_lo st then (st, [])
      else
        (match Lui_text_editing.transpose_edit cur ~caret ~prev ~next with
         | Some (lo, hi, replacement) ->
           splice_at ~store st ~lo ~hi replacement
         | None -> (st, []))
    | Lui_text_editing.Insert_line_break ->
      if not (accepts_edits store n) then (st, [])
      else if Lui_query.kind_name store n = "textarea" then splice ~store st "\n"
      else (st, Lui_query.submit store n)
    | Lui_text_editing.Insert_newline_after_caret ->
      if not (accepts_edits store n)
         || Lui_query.kind_name store n <> "textarea"
      then (st, [])
      else
        let st', actions = splice ~store st "\n" in
        (set_caret st' ~off:(max 0 (st'.caret - 1)) ~extend:false, actions)
    | Lui_text_editing.Yank ->
      if accepts_edits store n && st.kill <> "" then splice ~store st st.kill
      else (st, [])
    | Lui_text_editing.Center_selection -> (st, [ `Center_selection ])
  in
  let standard_key () =
  match k with
  | Lui_input.Return ->
    (match Lui_query.kind_name store n with
     | "textarea" ->
       if (Lui_store.bool_prop store n "submit-on-enter" && not mods.shift)
          || mods.ctrl || mods.meta
       then (st, Lui_query.submit store n)
       else if accepts_edits store n then splice ~store st "\n"
       else (st, [])
     | _ -> (st, Lui_query.submit store n))
  | Lui_input.Backspace ->
    if not (accepts_edits store n) then (st, [])
    else if sel_hi st > sel_lo st then splice ~store st ""
    else if caret > 0 then delete_between ~store st (prev caret) caret
    else (st, [])
  | Lui_input.Delete ->
    if not (accepts_edits store n) then (st, [])
    else if sel_hi st > sel_lo st then splice ~store st ""
    else if caret < String.length cur then
      delete_between ~store st caret (next caret)
    else (st, [])
  | Lui_input.Arrow_left ->
    let dest =
      if prim then fst (Lui_query.line_bounds cur caret)
      else if mods.alt then Lui_query.word_left cur caret
      else if not mods.shift && sel_hi st > sel_lo st then sel_lo st
      else prev caret
    in
    (set_caret st ~off:dest ~extend:mods.shift, [ `Repaint ])
  | Lui_input.Arrow_right ->
    let dest =
      if prim then snd (Lui_query.line_bounds cur caret)
      else if mods.alt then Lui_query.word_right cur caret
      else if not mods.shift && sel_hi st > sel_lo st then sel_hi st
      else next caret
    in
    (set_caret st ~off:dest ~extend:mods.shift, [ `Repaint ])
  | Lui_input.Arrow_up ->
    (set_caret st ~off:(vmove (-1)) ~extend:mods.shift, [ `Repaint ])
  | Lui_input.Arrow_down ->
    (set_caret st ~off:(vmove 1) ~extend:mods.shift, [ `Repaint ])
  | Lui_input.Home ->
    (set_caret st ~off:0 ~extend:mods.shift, [ `Repaint ])
  | Lui_input.End ->
    ( set_caret st ~off:(String.length st.text) ~extend:mods.shift,
      [ `Repaint ] )
  | _ -> (st, [])
  in
  let cocoa_command =
    if not cocoa then None
    else
      Option.bind (cocoa_key_name k) (fun key ->
        Lui_text_editing.cocoa_command ~shift:mods.shift ~key
          ~ctrl:mods.ctrl ~alt:mods.alt ~meta:mods.meta)
  in
  match cocoa_command with
  | Some command -> apply_cocoa command
  | None -> standard_key ()

(* Opt-in list navigation keeps input focus, text and selection intact. *)
let key hooks store rects st ~(k : Lui_input.key)
    ~(mods : Lui_input.mods) ~prim ~cocoa =
  if composing st || not (Lui_query.node_enabled store st.node) then (st, [])
  else
    let navigation =
      if mods.ctrl || mods.meta || mods.alt then None
      else
        match k with
        | Lui_input.Return when mods.shift ->
          Some (NavigationKey (st.node, "Enter", true))
        | _ when mods.shift -> None
        | Lui_input.Arrow_up -> Some (NavigatePrevious st.node)
        | Lui_input.Arrow_down -> Some (NavigateNext st.node)
        | _ -> None
    in
    (match navigation with
     | Some event when Lui_query.event_supported store st.node event ->
       (st, [`Dispatch event])
     | _ ->
       let before = st in
       let st, actions = edit_key hooks store rects st ~k ~mods ~prim ~cocoa in
       (st, with_selection store before st actions))

(* Translate one lui_ime action into domain actions plus the state
   updates they imply. [`Commit_text] splices through the exact path
   raw text input used before composition existed. *)
let apply_ime store st actions =
  let st = ref st in
  let out =
    List.concat_map
      (fun a ->
         match a with
         | `Move_candidate r -> [ `Ime_rect r ]
         | `Commit_text s ->
           (* a commit marks the frame even when it splices to
              nothing or finds no editable target *)
           (match !st.node with
            | 0 -> [ `Repaint ]
            | n when Lui_query.node_enabled store n && accepts_edits store n ->
              let st', acts = splice ~store !st s in
              st := st';
              `Repaint :: acts
            | _ -> [ `Repaint ])
         | `Begin_composition | `Update_composition _ | `Cancel ->
           [ `Repaint ])
      actions
  in
  (!st, out)

(* Feed one IME event into the embedded state machine and apply what
   it asks for. Read-only fields keep caret tracking but reject
   composition and commit so the shadow never changes. *)
let feed_ime store st ev =
  let reject_edit =
    match ev with
    | `Editing _ | `Commit _ ->
      st.node <> 0 && not (accepts_edits store st.node)
    | `Focus _ | `Caret _ -> false
  in
  if reject_edit then (st, [])
  else
    let before = st in
    let ime, actions = Lui_ime.feed_event st.ime ev in
    let st, acts = apply_ime store { st with ime } actions in
    (st, with_selection store before st acts)

(* Model-side text sync — the revision protocol. The host's own
   edits mirror into the store prop immediately, so a prop equal to
   the shadow is the model's Ack of a local edit (or simply no
   change): the dirty flag clears and nothing else moves — local
   typing never waits on the model round trip. A prop equal to the
   last observed baseline is a no-op re-read. Anything else is a
   genuine model-side change: a Correction when local edits were in
   flight, a Reset when clean. Either way the model is canonical:
   adopt it, clamp caret/anchor onto UTF-8 boundaries, drop the
   undo chain, and cancel any live composition — marked text was
   never dispatched, so rolling it back is the only stable answer
   to a changed base. *)
let sync_model store st ~model_text =
  if model_text = st.text then
    ({ st with model = model_text; dirty_since_model = false;
               response = `Ack }, [])
  else if model_text = st.model then (st, [])
  else
    let response =
      if st.dirty_since_model then `Correction else `Reset
    in
    let ime, _ = Lui_ime.feed_event st.ime (`Focus false) in
    let ime, _ = Lui_ime.feed_event ime (`Focus (st.node <> 0)) in
    let before = st in
    let st =
      { st with
        text = model_text; model = model_text;
        caret = Lui_query.clamp_boundary model_text st.caret;
        anchor = Lui_query.clamp_boundary model_text st.anchor;
        model_rev = st.model_rev + 1;
        dirty_since_model = false;
        response;
        undo = []; redo = []; ime }
    in
    (st, with_selection store before st [ `Repaint ])
