open Lui_protocol

let protocol = "lui-agent"
let version = 2

let operations =
  [ "hello"; "tree"; "dump"; "find"; "prop"; "press"; "long-press";
    "double-press"; "submit"; "dismiss"; "appear"; "change"; "type";
    "toggle"; "value"; "key"; "ext"; "clock"; "journal"; "why";
    "evidence"; "checkpoint"; "replay" ]

type clock_action =
  | Clock_pause
  | Clock_resume
  | Clock_advance of float
  | Clock_settle of int

type journal_step =
  | Input_event of event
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
  dispatch : event -> unit;
  flush : unit -> unit;
  clock : Lui_clock.t option;
  release : unit -> unit;
  spawn_shadow : (unit -> target) option;
  journal : journal_entry list ref;
  journal_next_sequence : int ref;
  checkpoints : (int, session_checkpoint) Hashtbl.t;
  next_checkpoint_id : int ref;
}

let shadow_backend runtime =
  {
    Lui_protocol.backend_profile =
      runtime.Lui_runtime.runtime_backend.Lui_protocol.backend_profile;
    apply_batch = (fun _batch -> true);
  }

let rec target_of_app ~host ~release app =
  let runtime = Lui_app.runtime app in
  let spawn_shadow =
    match app.Lui_app.app_spawn with
    | None -> None
    | Some _ ->
      Some
        (fun () ->
           match Lui_app.spawn app (shadow_backend runtime) with
           | None -> invalid_arg "application cannot spawn a replay shadow"
           | Some shadow ->
             ignore (Lui_app.start shadow);
             ignore (Lui_app.flush shadow);
             target_of_app ~host
               ~release:(fun () -> ignore (Lui_app.dispose shadow))
               shadow)
  in
  {
    host;
    runtime;
    dispatch = (fun event -> ignore (Lui_app.dispatch_event app event));
    flush = (fun () -> ignore (Lui_app.flush app));
    clock = Some (Lui_app.clock app);
    release;
    spawn_shadow;
    journal = ref [];
    journal_next_sequence = ref 0;
    checkpoints = Hashtbl.create 8;
    next_checkpoint_id = ref 0;
  }

let app_target ?(host = "app") app = target_of_app ~host ~release:(fun () -> ()) app

exception Rejected of string

let reject message = raise (Rejected message)

(* ---------- retained tree, keyed by wire names ---------- *)

let kind_name runtime node =
  match Hashtbl.find_opt runtime.Lui_runtime.mounted_nodes node with
  | Some kind -> Some (Lui_wire_schema.node_kind_name kind)
  | None ->
    Option.map
      (fun identifier -> "extension:" ^ identifier)
      (Hashtbl.find_opt runtime.Lui_runtime.runtime_extension_nodes node)

let properties runtime node =
  let standard =
    match Hashtbl.find_opt runtime.Lui_runtime.runtime_properties node with
    | Some props ->
      Property_map.fold
        (fun property value acc ->
           (Lui_wire_schema.property_name property, value) :: acc)
        props []
    | None -> []
  in
  let extension =
    match
      Hashtbl.find_opt runtime.Lui_runtime.runtime_extension_properties node
    with
    | Some props -> String_map.bindings props
    | None -> []
  in
  List.sort (fun (a, _) (b, _) -> String.compare a b) (standard @ extension)

let children runtime node =
  match Hashtbl.find_opt runtime.Lui_runtime.runtime_children node with
  | Some children -> Lui_sequence.to_list children
  | None -> []

let parent runtime node =
  Hashtbl.find_opt runtime.Lui_runtime.runtime_parents node

let all_nodes runtime =
  let nodes = Hashtbl.create 64 in
  Hashtbl.iter (fun node _ -> Hashtbl.replace nodes node ())
    runtime.Lui_runtime.mounted_nodes;
  Hashtbl.iter (fun node _ -> Hashtbl.replace nodes node ())
    runtime.Lui_runtime.runtime_extension_nodes;
  List.sort Int.compare (Hashtbl.fold (fun node () acc -> node :: acc) nodes [])

let live runtime node = kind_name runtime node <> None

let roots runtime =
  List.filter
    (fun node ->
       match parent runtime node with
       | Some owner -> not (live runtime owner)
       | None -> true)
    (all_nodes runtime)

(* ---------- selectors ---------- *)

type selector =
  | Id of int
  | Kind of string
  | Ext of string
  | Text of string
  | Prop of string * string
  | Prop_prefix of string * string
  | All of selector list

let unquote value =
  let length = String.length value in
  if length >= 2 && value.[0] = '"' && value.[length - 1] = '"' then
    String.sub value 1 (length - 2)
  else value

let selector_one text =
  match String.index_opt text ':' with
  | None -> (
    match int_of_string_opt text with
    | Some node -> Some (Id node)
    | None -> Some (Text text))
  | Some colon -> (
    let head = String.sub text 0 colon in
    let rest = String.sub text (colon + 1) (String.length text - colon - 1) in
    match head with
    | "id" -> Option.map (fun node -> Id node) (int_of_string_opt rest)
    | "kind" -> Some (Kind rest)
    | "ext" -> Some (Ext rest)
    | "text" -> Some (Text (unquote rest))
    | "prop" -> (
      match String.index_opt rest '=' with
      | Some equals ->
        let name = String.sub rest 0 equals in
        let value =
          unquote
            (String.sub rest (equals + 1) (String.length rest - equals - 1))
        in
        let length = String.length value in
        if length > 0 && value.[length - 1] = '*' then
          Some (Prop_prefix (name, String.sub value 0 (length - 1)))
        else Some (Prop (name, value))
      | None -> None)
    | _ -> None)

let selector_of_string text =
  match String.split_on_char '&' text with
  | [ one ] -> selector_one one
  | parts ->
    let selectors = List.filter_map selector_one parts in
    if List.length selectors = List.length parts then Some (All selectors)
    else None

let contains ~needle text =
  let needle = String.lowercase_ascii needle
  and text = String.lowercase_ascii text in
  let needle_length = String.length needle
  and text_length = String.length text in
  let rec at index =
    index + needle_length <= text_length
    && (String.sub text index needle_length = needle || at (index + 1))
  in
  at 0

let value_text = function
  | StringValue text -> text
  | value -> Lui_wire.encode_value value

let rec matches runtime node = function
  | Id id -> node = id
  | Kind name -> kind_name runtime node = Some name
  | Ext identifier -> kind_name runtime node = Some ("extension:" ^ identifier)
  | Text needle ->
    List.exists
      (function _, StringValue text -> contains ~needle text | _ -> false)
      (properties runtime node)
  | Prop (name, expected) -> (
    match List.assoc_opt name (properties runtime node) with
    | Some value -> value_text value = expected
    | None -> false)
  | Prop_prefix (name, prefix) -> (
    match List.assoc_opt name (properties runtime node) with
    | Some (StringValue text) ->
      String.length prefix <= String.length text
      && String.sub text 0 (String.length prefix) = prefix
    | _ -> false)
  | All selectors -> List.for_all (matches runtime node) selectors

let find runtime selector =
  List.filter (fun node -> matches runtime node selector) (all_nodes runtime)

(* ---------- request fields ---------- *)

let field fields name = List.assoc_opt name fields

let string_field fields name =
  match field fields name with
  | Some (Lui_json.String text) -> text
  | Some _ -> reject (name ^ " must be a string")
  | None -> reject ("missing " ^ name)

let selector_field fields =
  let text = string_field fields "selector" in
  match selector_of_string text with
  | Some selector -> (text, selector)
  | None -> reject ("bad selector: " ^ text)

let resolve runtime fields =
  let text, selector = selector_field fields in
  match find runtime selector with
  | node :: _ -> node
  | [] -> reject ("no node matches " ^ text)

(* ---------- replies ---------- *)

let add_key buffer name =
  Lui_wire.add_quoted buffer name;
  Buffer.add_char buffer ':'

let add_list buffer add items =
  Buffer.add_char buffer '[';
  List.iteri
    (fun index item ->
       if index > 0 then Buffer.add_char buffer ',';
       add item)
    items;
  Buffer.add_char buffer ']'

let add_int buffer number = Buffer.add_string buffer (string_of_int number)

let add_bool buffer value =
  Buffer.add_string buffer (if value then "true" else "false")

let add_float buffer value =
  Buffer.add_string buffer (Lui_wire.encode_value (FloatValue value))

let add_nullable_float buffer = function
  | Some value -> add_float buffer value
  | None -> Buffer.add_string buffer "null"

let add_string_option buffer = function
  | Some value -> Lui_wire.add_quoted buffer value
  | None -> Buffer.add_string buffer "null"

let clock_action_name = function
  | Clock_pause -> "pause"
  | Clock_resume -> "resume"
  | Clock_advance _ -> "advance"
  | Clock_settle _ -> "settle"

let add_journal_entry buffer entry =
  Buffer.add_char buffer '{';
  add_key buffer "sequence";
  add_int buffer entry.entry_sequence;
  Buffer.add_char buffer ',';
  add_key buffer "op";
  Lui_wire.add_quoted buffer entry.entry_op;
  Buffer.add_char buffer ',';
  add_key buffer "selector";
  add_string_option buffer entry.entry_selector;
  Buffer.add_char buffer ',';
  add_key buffer "node";
  (match entry.entry_node with
   | Some node -> add_int buffer node
   | None -> Buffer.add_string buffer "null");
  Buffer.add_char buffer ',';
  add_key buffer "step";
  Lui_wire.add_quoted buffer
    (match entry.entry_step with
     | Input_event _ -> "input"
     | Clock_step action -> "clock:" ^ clock_action_name action);
  Buffer.add_char buffer ',';
  add_key buffer "generationBefore";
  add_int buffer entry.entry_generation_before;
  Buffer.add_char buffer ',';
  add_key buffer "generationAfter";
  add_int buffer entry.entry_generation_after;
  Buffer.add_char buffer ',';
  add_key buffer "clockBefore";
  add_nullable_float buffer entry.entry_clock_before;
  Buffer.add_char buffer ',';
  add_key buffer "clockAfter";
  add_nullable_float buffer entry.entry_clock_after;
  Buffer.add_char buffer ',';
  add_key buffer "timersFired";
  add_int buffer entry.entry_timers_fired;
  Buffer.add_char buffer ',';
  add_key buffer "patchNodes";
  add_list buffer (add_int buffer) entry.entry_patch_nodes;
  Buffer.add_char buffer '}'

let reply op extra =
  let buffer = Buffer.create 256 in
  Buffer.add_string buffer "{\"ok\":true,\"op\":";
  Lui_wire.add_quoted buffer op;
  extra buffer;
  Buffer.add_char buffer '}';
  Buffer.contents buffer

let failure op message =
  let buffer = Buffer.create 128 in
  Buffer.add_string buffer "{\"ok\":false";
  (match op with
  | Some op ->
    Buffer.add_string buffer ",\"op\":";
    Lui_wire.add_quoted buffer op
  | None -> ());
  Buffer.add_string buffer ",\"error\":";
  Lui_wire.add_quoted buffer message;
  Buffer.add_char buffer '}';
  Buffer.contents buffer

let add_props buffer props =
  Buffer.add_char buffer '{';
  List.iteri
    (fun index (name, value) ->
       if index > 0 then Buffer.add_char buffer ',';
       add_key buffer name;
       Lui_wire.add_value buffer value)
    props;
  Buffer.add_char buffer '}'

let rec add_node runtime buffer node =
  Buffer.add_string buffer "{\"id\":";
  add_int buffer node;
  Buffer.add_string buffer ",\"kind\":";
  Lui_wire.add_quoted buffer (Option.value (kind_name runtime node) ~default:"");
  Buffer.add_string buffer ",\"props\":";
  add_props buffer (properties runtime node);
  Buffer.add_string buffer ",\"children\":";
  add_list buffer (add_node runtime buffer)
    (List.filter (live runtime) (children runtime node));
  Buffer.add_char buffer '}'

let tree_evidence runtime =
  let buffer = Buffer.create 1024 in
  add_list buffer (add_node runtime buffer) (roots runtime);
  Buffer.contents buffer

(* Same line format as Drive's [Model.dump], so failures read alike. *)
let describe runtime node =
  let texts =
    List.filter_map
      (function
        | (("text" | "label" | "value" | "placeholder") as name),
          StringValue text ->
          Some (name ^ "=" ^ Printf.sprintf "%S" text)
        | _ -> None)
      (properties runtime node)
  in
  let count = List.length (List.filter (live runtime) (children runtime node)) in
  Printf.sprintf "#%d %s%s%s" node
    (Option.value (kind_name runtime node) ~default:"")
    (if texts = [] then "" else " " ^ String.concat " " texts)
    (if count = 0 then "" else Printf.sprintf " (%d children)" count)

let dump runtime start =
  let buffer = Buffer.create 1024 in
  let rec walk depth node =
    Buffer.add_string buffer (String.make (2 * depth) ' ');
    Buffer.add_string buffer (describe runtime node);
    Buffer.add_char buffer '\n';
    List.iter (walk (depth + 1)) (List.filter (live runtime) (children runtime node))
  in
  List.iter (walk 0) start;
  Buffer.contents buffer


(* ---------- session evidence ---------- *)

let placement_table runtime =
  let placements = Hashtbl.create 64 in
  List.iter
    (fun owner ->
       List.iteri
         (fun index child -> Hashtbl.replace placements child (owner, index))
         (children runtime owner))
    (all_nodes runtime);
  placements

let node_fingerprint runtime placements node =
  let buffer = Buffer.create 128 in
  (match Hashtbl.find_opt placements node with
   | Some (owner, index) ->
     Buffer.add_string buffer "parent:";
     Buffer.add_string buffer (string_of_int owner);
     Buffer.add_string buffer "/index:";
     Buffer.add_string buffer (string_of_int index);
     Buffer.add_char buffer '|'
   | None -> Buffer.add_string buffer "root|");
  Buffer.add_string buffer (Option.value (kind_name runtime node) ~default:"");
  List.iter
    (fun (name, value) ->
       Buffer.add_char buffer '|';
       Buffer.add_string buffer name;
       Buffer.add_char buffer '=';
       Buffer.add_string buffer (Lui_wire.encode_value value))
    (properties runtime node);
  Buffer.add_string buffer "|children:";
  List.iter
    (fun child ->
       Buffer.add_string buffer (string_of_int child);
       Buffer.add_char buffer ',')
    (children runtime node);
  Buffer.contents buffer

let fingerprint_tree runtime =
  let placements = placement_table runtime in
  let fingerprints = Hashtbl.create 64 in
  List.iter
    (fun node ->
       Hashtbl.replace fingerprints node
         (node_fingerprint runtime placements node))
    (all_nodes runtime);
  fingerprints

let diff_fingerprints before after =
  let changed = Hashtbl.create 16 in
  Hashtbl.iter
    (fun node fingerprint ->
       if Hashtbl.find_opt after node <> Some fingerprint then
         Hashtbl.replace changed node ())
    before;
  Hashtbl.iter
    (fun node fingerprint ->
       if Hashtbl.find_opt before node <> Some fingerprint then
         Hashtbl.replace changed node ())
    after;
  List.sort Int.compare (Hashtbl.fold (fun node () nodes -> node :: nodes) changed [])

let clock_now target = Option.map Lui_clock.now target.clock

let complete_step target ~op ~selector ~node ~step ~generation_before
    ~clock_before ~tree_before ~timers_fired =
  target.flush ();
  let tree_after = fingerprint_tree target.runtime in
  let patch_nodes = diff_fingerprints tree_before tree_after in
  let generation_after = Lui_runtime.generation target.runtime in
  let clock_after = clock_now target in
  incr target.journal_next_sequence;
  target.journal :=
    {
      entry_sequence = !(target.journal_next_sequence);
      entry_op = op;
      entry_selector = selector;
      entry_node = node;
      entry_step = step;
      entry_generation_before = generation_before;
      entry_generation_after = generation_after;
      entry_clock_before = clock_before;
      entry_clock_after = clock_after;
      entry_timers_fired = timers_fired;
      entry_patch_nodes = patch_nodes;
    }
    :: !(target.journal);
  generation_after

let selector_text fields =
  match field fields "selector" with
  | Some (Lui_json.String selector) -> Some selector
  | _ -> None

let run_input target op fields node event =
  let generation_before = Lui_runtime.generation target.runtime in
  let clock_before = clock_now target in
  let tree_before = fingerprint_tree target.runtime in
  target.dispatch event;
  let generation_after =
    complete_step target ~op ~selector:(selector_text fields) ~node:(Some node)
      ~step:(Input_event event) ~generation_before ~clock_before ~tree_before
      ~timers_fired:0
  in
  reply op (fun buffer ->
    Buffer.add_string buffer ",\"node\":";
    add_int buffer node;
    Buffer.add_string buffer ",\"generation\":";
    add_int buffer generation_after)

(* ---------- actions ---------- *)

let supports runtime node event =
  match Hashtbl.find_opt runtime.Lui_runtime.mounted_nodes node with
  | Some kind ->
    let props =
      Option.value
        (Hashtbl.find_opt runtime.Lui_runtime.runtime_properties node)
        ~default:Property_map.empty
    in
    event_supported_for_properties kind props event
  | None -> false

(* A gesture lands on the nearest ancestor that handles it, as a host
   hit test would: [press text:Save] presses the button around the label. *)
let rec handler_for runtime make node =
  if supports runtime node (make node) then Some node
  else
    match parent runtime node with
    | Some owner when live runtime owner -> handler_for runtime make owner
    | _ -> None

let gesture target op make fields =
  let node = resolve target.runtime fields in
  match handler_for target.runtime make node with
  | Some handler -> (handler, make handler)
  | None ->
    reject
      (Printf.sprintf "#%d %s and its ancestors do not handle %s" node
         (Option.value (kind_name target.runtime node) ~default:"") op)

let direct target op event fields =
  let node = resolve target.runtime fields in
  let event = event node in
  if supports target.runtime node event then (node, event)
  else
    reject
      (Printf.sprintf "#%d %s does not handle %s" node
         (Option.value (kind_name target.runtime node) ~default:"") op)

let bool_field fields name =
  match field fields name with
  | Some (Lui_json.Bool value) -> value
  | Some (Lui_json.String ("true" | "1")) | Some (Lui_json.Int 1) -> true
  | Some (Lui_json.String ("false" | "0")) | Some (Lui_json.Int 0) -> false
  | Some _ -> reject (name ^ " must be a boolean")
  | None -> reject ("missing " ^ name)

let number_field fields name =
  match field fields name with
  | Some (Lui_json.Float value) -> value
  | Some (Lui_json.Int value) -> float_of_int value
  | Some (Lui_json.String text) -> (
    match float_of_string_opt text with
    | Some value -> value
    | None -> reject (name ^ " must be a number"))
  | Some _ -> reject (name ^ " must be a number")
  | None -> reject ("missing " ^ name)

let extension_event target node identifier name values =
  let schema =
    try Lui_runtime.require_extension_schema target.runtime node
    with Invalid_argument _ -> reject (Printf.sprintf "#%d is not an extension" node)
  in
  if schema.Lui_extension.extension_identifier <> identifier then
    reject
      (Printf.sprintf "#%d is %s, not %s" node
         schema.Lui_extension.extension_identifier identifier);
  let values = Lui_extension.normalize_event_payload schema name values in
  if not (Lui_extension.event_payload_supported schema name values) then
    reject (Printf.sprintf "%s does not accept event %s with these fields" identifier name);
  (node, ExtensionEvent (node, identifier, name, values))

let key_event target fields =
  let combo = string_field fields "combo" in
  let node =
    match find target.runtime (Ext "key-surface") with
    | node :: _ -> node
    | [] -> reject "no key-surface extension is mounted"
  in
  let modifiers, key =
    match List.rev (String.split_on_char '+' combo) with
    | key :: modifiers -> (String.concat "," (List.rev modifiers), key)
    | [] -> ("", combo)
  in
  let values =
    String_map.empty
    |> String_map.add "key" (StringValue key)
    |> String_map.add "mods" (StringValue modifiers)
  in
  extension_event target node "key-surface" "key" values

let action target op fields =
  match op with
  | "press" -> gesture target op (fun node -> Press node) fields
  | "long-press" -> gesture target op (fun node -> LongPress node) fields
  | "double-press" -> gesture target op (fun node -> DoublePress node) fields
  | "submit" -> direct target op (fun node -> Submit node) fields
  | "dismiss" -> direct target op (fun node -> Dismiss node) fields
  | "appear" -> direct target op (fun node -> Appear node) fields
  | "change" -> direct target op (fun node -> Change node) fields
  | "type" ->
    let text = string_field fields "text" in
    direct target op (fun node -> TextChanged (node, text)) fields
  | "toggle" ->
    let checked = bool_field fields "value" in
    direct target op (fun node -> ToggleChanged (node, checked)) fields
  | "value" ->
    let number = number_field fields "value" in
    direct target op (fun node -> ValueChanged (node, number)) fields
  | "key" -> key_event target fields
  | "ext" ->
    let node = resolve target.runtime fields in
    let identifier = string_field fields "identifier" in
    let name = string_field fields "name" in
    let values =
      match field fields "fields" with
      | Some (Lui_json.String json) -> (
        try Lui_json.parse_values json
        with Lui_json.Parse_error message -> reject ("bad fields: " ^ message))
      | Some _ -> reject "fields must be a JSON object string"
      | None -> String_map.empty
    in
    extension_event target node identifier name values
  | op -> reject ("unknown op: " ^ op)


(* ---------- deterministic session operations ---------- *)

let int_field fields name =
  match field fields name with
  | Some (Lui_json.Int value) -> value
  | Some (Lui_json.String text) -> (
    match int_of_string_opt text with
    | Some value -> value
    | None -> reject (name ^ " must be an integer"))
  | Some _ -> reject (name ^ " must be an integer")
  | None -> reject ("missing " ^ name)

let optional_int_field fields name default =
  match field fields name with
  | None -> default
  | Some _ -> int_field fields name

let require_clock target =
  match target.clock with
  | Some clock -> clock
  | None -> reject "this target has no application clock"

let execute_clock target = function
  | Clock_pause ->
    Lui_clock.pause (require_clock target);
    0
  | Clock_resume ->
    Lui_clock.resume (require_clock target);
    0
  | Clock_advance ms -> Lui_clock.advance (require_clock target) ms
  | Clock_settle limit ->
    Lui_clock.settle_with_step ~limit ~step:target.flush (require_clock target)

let add_clock_state target buffer =
  let clock = require_clock target in
  Buffer.add_string buffer ",\"now\":";
  add_float buffer (Lui_clock.now clock);
  Buffer.add_string buffer ",\"paused\":";
  add_bool buffer (Lui_clock.paused clock);
  Buffer.add_string buffer ",\"pending\":";
  add_int buffer (Lui_clock.pending clock);
  Buffer.add_string buffer ",\"nextDelay\":";
  add_nullable_float buffer (Lui_clock.next_delay clock)

let clock_action fields =
  match string_field fields "action" with
  | "pause" -> Clock_pause
  | "resume" -> Clock_resume
  | "advance" ->
    let ms = number_field fields "ms" in
    if not (Float.is_finite ms && ms >= 0.) then
      reject "ms must be finite and >= 0";
    Clock_advance ms
  | "settle" -> Clock_settle (optional_int_field fields "limit" 10_000)
  | action -> reject ("unknown clock action: " ^ action)

let run_clock target fields =
  let action = clock_action fields in
  let generation_before = Lui_runtime.generation target.runtime in
  let clock_before = clock_now target in
  let tree_before = fingerprint_tree target.runtime in
  let fired = execute_clock target action in
  let generation_after =
    complete_step target ~op:"clock" ~selector:None ~node:None
      ~step:(Clock_step action) ~generation_before ~clock_before ~tree_before
      ~timers_fired:fired
  in
  reply "clock" (fun buffer ->
    add_clock_state target buffer;
    Buffer.add_string buffer ",\"fired\":";
    add_int buffer fired;
    Buffer.add_string buffer ",\"generation\":";
    add_int buffer generation_after)

let make_checkpoint target =
  incr target.next_checkpoint_id;
  let id = !(target.next_checkpoint_id) in
  let checkpoint =
    {
      checkpoint_id = id;
      checkpoint_generation = Lui_runtime.generation target.runtime;
      checkpoint_journal_length = List.length !(target.journal);
      checkpoint_clock = clock_now target;
      checkpoint_tree = tree_evidence target.runtime;
    }
  in
  Hashtbl.replace target.checkpoints id checkpoint;
  checkpoint

let require_checkpoint target fields =
  let id = int_field fields "id" in
  match Hashtbl.find_opt target.checkpoints id with
  | Some checkpoint -> checkpoint
  | None -> reject ("unknown checkpoint: " ^ string_of_int id)

let take count values =
  let rec loop count acc = function
    | values when count = 0 -> List.rev acc, values
    | [] -> List.rev acc, []
    | value :: rest -> loop (count - 1) (value :: acc) rest
  in
  loop count [] values

let replay_step target step =
  (match step with
   | Input_event event -> target.dispatch event
   | Clock_step action -> ignore (execute_clock target action));
  target.flush ()

let synchronize_clock target clock_time =
  match (clock_time, target.clock) with
  | Some clock_time, Some clock ->
    let catch_up = clock_time -. Lui_clock.now clock in
    if catch_up > 0. then begin
      ignore (Lui_clock.advance clock catch_up);
      target.flush ()
    end
  | Some _, None | None, _ -> ()

let replay_entry target entry =
  synchronize_clock target entry.entry_clock_before;
  replay_step target entry.entry_step

let run_replay target fields =
  let checkpoint = require_checkpoint target fields in
  let spawn =
    match target.spawn_shadow with
    | Some spawn -> spawn
    | None ->
      reject
        "this target does not expose a certified replay shadow; create the app with Lui_app.create_replayable"
  in
  let expected = tree_evidence target.runtime in
  let prefix, suffix =
    take checkpoint.checkpoint_journal_length (List.rev !(target.journal))
  in
  let shadow = spawn () in
  Fun.protect ~finally:shadow.release (fun () ->
    List.iter (fun entry -> replay_entry shadow entry) prefix;
    synchronize_clock shadow checkpoint.checkpoint_clock;
    let checkpoint_actual = tree_evidence shadow.runtime in
    List.iter (fun entry -> replay_entry shadow entry) suffix;
    let final_actual = tree_evidence shadow.runtime in
    reply "replay" (fun buffer ->
      Buffer.add_string buffer ",\"id\":";
      add_int buffer checkpoint.checkpoint_id;
      Buffer.add_string buffer ",\"steps\":";
      add_int buffer (List.length prefix + List.length suffix);
      Buffer.add_string buffer ",\"checkpointMatches\":";
      add_bool buffer (checkpoint_actual = checkpoint.checkpoint_tree);
      Buffer.add_string buffer ",\"matches\":";
      add_bool buffer
        (checkpoint_actual = checkpoint.checkpoint_tree && final_actual = expected);
      Buffer.add_string buffer ",\"generation\":";
      add_int buffer (Lui_runtime.generation shadow.runtime)))

let flush_status_name = function
  | Lui_runtime.NotFlushed -> "not-flushed"
  | Lui_runtime.NoBatch -> "no-batch"
  | Lui_runtime.Applied -> "applied"
  | Lui_runtime.Rejected -> "rejected"

let evidence_reply target =
  let diagnostics = Lui_runtime.diagnostics target.runtime in
  let batch_status =
    if diagnostics.Lui_runtime.flush_last_batch_status = Lui_runtime.NotFlushed then
      diagnostics.Lui_runtime.flush_status
    else diagnostics.flush_last_batch_status
  in
  reply "evidence" (fun buffer ->
    Buffer.add_string buffer ",\"status\":";
    Lui_wire.add_quoted buffer (flush_status_name batch_status);
    Buffer.add_string buffer ",\"generation\":";
    add_int buffer (Lui_runtime.generation target.runtime);
    Buffer.add_string buffer ",\"flushStatus\":";
    Lui_wire.add_quoted buffer (flush_status_name diagnostics.Lui_runtime.flush_status);
    Buffer.add_string buffer ",\"flushGeneration\":";
    add_int buffer diagnostics.flush_generation;
    Buffer.add_string buffer ",\"operationCount\":";
    add_int buffer diagnostics.flush_last_batch_operation_count;
    Buffer.add_string buffer ",\"batchGeneration\":";
    add_int buffer diagnostics.flush_last_batch_generation;
    Buffer.add_string buffer ",\"flushOperationCount\":";
    add_int buffer diagnostics.flush_operation_count;
    Buffer.add_string buffer ",\"pendingOperationCount\":";
    add_int buffer diagnostics.flush_pending_operation_count;
    Buffer.add_string buffer ",\"lastAppliedGeneration\":";
    add_int buffer diagnostics.flush_last_applied_generation;
    Buffer.add_string buffer ",\"lastAppliedOperationCount\":";
    add_int buffer diagnostics.flush_last_applied_operation_count;
    Buffer.add_string buffer ",\"mountedNodeCount\":";
    add_int buffer diagnostics.flush_mounted_node_count;
    Buffer.add_string buffer ",\"handlerCount\":";
    add_int buffer diagnostics.flush_handler_count;
    Buffer.add_string buffer ",\"dynamicSegmentCount\":";
    add_int buffer diagnostics.flush_dynamic_segment_count;
    Buffer.add_string buffer ",\"signalGeneration\":";
    add_int buffer diagnostics.flush_signal_generation;
    Buffer.add_string buffer ",\"signalRoundCount\":";
    add_int buffer diagnostics.flush_signal_round_count;
    Buffer.add_string buffer ",\"signalEffectCount\":";
    add_int buffer diagnostics.flush_signal_effect_count;
    Buffer.add_string buffer ",\"signalDirtyTaskCount\":";
    add_int buffer diagnostics.flush_signal_dirty_task_count;
    Buffer.add_string buffer ",\"presentation\":\"unknown\"")

let journal_reply target =
  reply "journal" (fun buffer ->
    Buffer.add_string buffer ",\"entries\":";
    add_list buffer (add_journal_entry buffer) (List.rev !(target.journal)))

let add_parent_chain runtime buffer node =
  let rec chain node acc =
    match parent runtime node with
    | Some owner when live runtime owner -> chain owner (owner :: acc)
    | _ -> acc
  in
  add_list buffer (add_int buffer) (chain node [])

let why_reply target fields =
  let node = resolve target.runtime fields in
  let entries =
    !(target.journal)
    |> List.filter (fun entry ->
         entry.entry_node = Some node || List.mem node entry.entry_patch_nodes)
    |> List.rev
  in
  reply "why" (fun buffer ->
    Buffer.add_string buffer ",\"node\":";
    add_int buffer node;
    Buffer.add_string buffer ",\"kind\":";
    Lui_wire.add_quoted buffer (Option.value (kind_name target.runtime node) ~default:"");
    Buffer.add_string buffer ",\"props\":";
    add_props buffer (properties target.runtime node);
    Buffer.add_string buffer ",\"parents\":";
    add_parent_chain target.runtime buffer node;
    Buffer.add_string buffer ",\"entries\":";
    add_list buffer (add_journal_entry buffer) entries)

(* ---------- dispatch ---------- *)

let target_operations target =
  match target.spawn_shadow with
  | Some _ -> operations
  | None -> List.filter (fun name -> name <> "replay") operations

let hello target buffer =
  Buffer.add_string buffer ",\"protocol\":";
  Lui_wire.add_quoted buffer protocol;
  Buffer.add_string buffer ",\"version\":";
  add_int buffer version;
  Buffer.add_string buffer ",\"host\":";
  Lui_wire.add_quoted buffer target.host;
  Buffer.add_string buffer ",\"generation\":";
  add_int buffer !(target.runtime.Lui_runtime.runtime_generation);
  Buffer.add_string buffer ",\"ops\":";
  add_list buffer (Lui_wire.add_quoted buffer) (target_operations target)

let start_nodes runtime fields =
  match field fields "selector" with
  | None -> roots runtime
  | Some _ -> [ resolve runtime fields ]

let answer target op fields =
  let runtime = target.runtime in
  match op with
  | "hello" -> reply op (hello target)
  | "tree" ->
    let start = start_nodes runtime fields in
    reply op (fun buffer ->
      Buffer.add_string buffer ",\"generation\":";
      add_int buffer !(runtime.Lui_runtime.runtime_generation);
      Buffer.add_string buffer ",\"nodes\":";
      add_list buffer (add_node runtime buffer) start)
  | "dump" ->
    let text = dump runtime (start_nodes runtime fields) in
    reply op (fun buffer ->
      Buffer.add_string buffer ",\"text\":";
      Lui_wire.add_quoted buffer text)
  | "find" ->
    let _, selector = selector_field fields in
    let nodes = find runtime selector in
    reply op (fun buffer ->
      Buffer.add_string buffer ",\"nodes\":";
      add_list buffer (add_int buffer) nodes)
  | "prop" -> (
    let node = resolve runtime fields in
    let name = string_field fields "name" in
    match List.assoc_opt name (properties runtime node) with
    | Some value ->
      reply op (fun buffer ->
        Buffer.add_string buffer ",\"node\":";
        add_int buffer node;
        Buffer.add_string buffer ",\"value\":";
        Lui_wire.add_value buffer value)
    | None -> reject (Printf.sprintf "no prop %s on #%d" name node))
  | "clock" -> (
    match field fields "action" with
    | None ->
      ignore (require_clock target);
      reply op (fun buffer -> add_clock_state target buffer)
    | Some _ -> run_clock target fields)
  | "journal" -> journal_reply target
  | "why" -> why_reply target fields
  | "evidence" -> evidence_reply target
  | "checkpoint" ->
    let checkpoint = make_checkpoint target in
    reply op (fun buffer ->
      Buffer.add_string buffer ",\"id\":";
      add_int buffer checkpoint.checkpoint_id;
      Buffer.add_string buffer ",\"generation\":";
      add_int buffer checkpoint.checkpoint_generation;
      Buffer.add_string buffer ",\"journalLength\":";
      add_int buffer checkpoint.checkpoint_journal_length;
      (match checkpoint.checkpoint_clock with
       | Some clock_now ->
         Buffer.add_string buffer ",\"clockNow\":";
         add_float buffer clock_now
       | None -> ()))
  | "replay" -> run_replay target fields
  | op ->
    let node, event = action target op fields in
    run_input target op fields node event


let handle target request =
  match Lui_json.parse_object request with
  | exception Lui_json.Parse_error message -> failure None ("bad request: " ^ message)
  | fields -> (
    match List.assoc_opt "op" fields with
    | Some (Lui_json.String op) -> (
      target.flush ();
      try answer target op fields with Rejected message -> failure (Some op) message)
    | _ -> failure None "request has no op")
