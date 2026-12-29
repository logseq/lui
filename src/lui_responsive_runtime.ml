(* Responsive values are a projection of authored properties. Neither signal
   updates nor keyed reconciliation ever see the projected values. *)
open Lui_protocol

module Nodes = Map.Make (Int)
module Ids = Set.Make (Int)

type container = { name : string; mutable size : (float * float) option }

type t = {
  containers : (int, container) Hashtbl.t;
  targets : (int, Lui_responsive.rule list) Hashtbl.t;
  mutable measurements : (float * float) Nodes.t;
  mutable environments : (float * bool) Nodes.t;
  mutable masks : wire_value option Property_map.t Nodes.t;
  mutable ordered : int list Nodes.t;
  mutable dirty : bool;
}

let create () =
  { containers = Hashtbl.create 4; targets = Hashtbl.create 4;
    measurements = Nodes.empty; environments = Nodes.empty; masks = Nodes.empty; ordered = Nodes.empty; dirty = false }

let register t scope table node value =
  if Hashtbl.mem table node then invalid_arg "duplicate responsive binding";
  Hashtbl.add table node value;
  t.dirty <- true;
  Signal.on_dispose scope (fun () ->
    Hashtbl.remove table node;
    t.dirty <- true)

let container t scope node name =
  let source = { name; size = None } in
  register t scope t.containers node source;
  fun ~width ~height ->
    let size = Some (width, height) in
    if size <> source.size then begin
      source.size <- size;
      t.dirty <- true
    end

let target t scope node kind rules =
  let previous = Hashtbl.find_opt t.targets node in
  let combined = Lui_responsive.cascade (List.rev_append
    (List.rev (Option.value ~default:[] previous)) rules) in
  Lui_responsive.validate kind combined;
  match previous with
  | None -> register t scope t.targets node combined
  | Some _ ->
      Hashtbl.replace t.targets node combined;
      t.dirty <- true

let normalized_mask base mask =
  if not (List.exists (fun key -> Property_map.mem key mask) size_properties) then mask
  else
    let effective = Property_map.fold (fun key value props ->
      Property_map.update key (fun _ -> value) props) mask base
      |> normalize_size_properties in
    (* A class limit can clamp an authored dimension, too. Project that
       dimension until the limit is removed, without mutating the source. *)
    List.fold_left (fun mask key ->
      let value = Property_map.find_opt key effective in
      if Property_map.mem key mask || value <> Property_map.find_opt key base
      then Property_map.add key value mask else mask) mask size_properties

let masked masks id key =
  match Nodes.find_opt id masks with
  | Some values -> Property_map.mem key values
  | None -> false

let forward masks = function
  | SetProp (id, key, _) | RemoveProp (id, key) -> not (masked masks id key)
  | _ -> true

let content_size authored mask (width, height) =
  let read key fallback =
    let value = match mask with
      | Some values when Property_map.mem key values -> Property_map.find key values
      | _ -> Property_map.find_opt key authored in
    match value with Some (IntValue n) -> float_of_int n | _ -> fallback
  in
  let inset = 2. *. read BorderWidth 0. and padding = read PaddingValue 0. in
  let axis size axis first last =
    let base = read axis padding in
    max 0. (size -. inset -. read first base -. read last base)
  in
  axis width PaddingHorizontal PaddingLeft PaddingRight,
  axis height PaddingVertical PaddingTop PaddingBottom

let environment t root width dark =
  if not (masked t.masks root EnvironmentEnabled && Float.is_finite width && width >= 0.) then false
  else begin
    let value = width, dark in
    if Nodes.find_opt root t.environments <> Some value then begin
      t.environments <- Nodes.add root value t.environments;
      t.dirty <- true
    end;
    true
  end

let requires_resolution t = function
  | SetProp (_, ThemeMode, _) | RemoveProp (_, ThemeMode) -> true
  | SetProp (id, key, _) | RemoveProp (id, key) ->
      ((Hashtbl.mem t.targets id || Nodes.mem id t.masks) &&
       (match key with TextValue | Checked | Enabled | Selected -> false | _ -> true)) ||
      (Hashtbl.length t.containers > 0 && (match key with
        | BorderWidth | PaddingValue | PaddingHorizontal | PaddingVertical
        | PaddingLeft | PaddingRight | PaddingTop | PaddingBottom -> true
        | _ -> false))
  | InsertChild _ | RemoveChild _ | MoveChild _ | DropNode _ | DetachSubtree _ -> true
  | _ -> false

let project t ~canonical ~kinds ~parents ~children ~properties ~place_children ~recovering ops =
  if not t.dirty && Hashtbl.length t.targets = 0 then ops
  else if not (t.dirty || recovering || List.exists (requires_resolution t) ops)
  then List.filter (forward t.masks) ops
  else begin
    let sources = Hashtbl.create (Hashtbl.length t.containers) in
    (* Reconciliation may replace a binding while the host keeps its node.
       Unchanged frames are not reported again. Keep only live sources. *)
    t.measurements <- Hashtbl.fold (fun node c sizes ->
      let id = canonical node in
      Hashtbl.replace sources id c;
      if c.size = None then c.size <- Nodes.find_opt id t.measurements;
      match c.size with None -> sizes | Some size -> Nodes.add id size sizes)
      t.containers Nodes.empty;
    (* Resolve an ancestor before subtracting its responsive padding. Each
       target is evaluated at most once, even for nested named containers. *)
    let targets = Hashtbl.create (Hashtbl.length t.targets) in
    Hashtbl.iter (fun raw rules -> Hashtbl.replace targets (canonical raw) rules) t.targets;
    let masks = ref Nodes.empty and orders = Hashtbl.create 4 in
    let sort_parents = ref Ids.empty and resolved = Hashtbl.create 8 in
    (* Subscribe once per presentation root. Explicit theme scopes take
       precedence over the system appearance reported by that root. *)
    let roots = ref Ids.empty in
    let rec environment_for node mode =
      let mode = match mode with
        | Some _ -> mode
        | None -> Property_map.find_opt ThemeMode (properties node) in
      match Hashtbl.find_opt parents node with
      | Some parent when Hashtbl.mem kinds parent -> environment_for parent mode
      | _ ->
          roots := Ids.add node !roots;
          let env = Nodes.find_opt node t.environments in
          let dark = match mode with
            | Some (StringValue "dark") -> true
            | Some (StringValue "light") -> false
            | _ -> Option.fold ~none:false ~some:snd env in
          Option.map fst env, dark
    in
    let rec lookup content node name =
      match Hashtbl.find_opt parents node with
      | None -> None
      | Some parent ->
          match Hashtbl.find_opt sources parent with
          | Some c when name = None || name = Some c.name ->
              if not content then c.size
              else Option.map (fun size ->
                resolve parent;
                content_size (properties parent) (Nodes.find_opt parent !masks) size) c.size
          | _ -> lookup content parent name
    and resolve node =
      if not (Hashtbl.mem resolved node) then begin
        Hashtbl.add resolved node ();
        match Hashtbl.find_opt targets node, Hashtbl.find_opt kinds node with
        | Some rules, Some kind ->
            let authored = properties node in
            let viewport_width, dark =
              if List.exists Lui_responsive.needs_environment rules then environment_for node None
              else None, false in
            let result = Lui_responsive.resolve_cascade ?viewport_width ~dark ~kind ~authored
              ~lookup:(lookup false node) ~content_lookup:(lookup true node) rules in
            if not (Property_map.is_empty result.props) then
              masks := Nodes.add node (normalized_mask authored result.props) !masks;
            if result.order <> 0 then begin
              match Hashtbl.find_opt parents node with
              | Some parent when List.mem (Hashtbl.find_opt kinds parent)
                  [Some Row; Some Column; Some Grid; Some Box] ->
                  Hashtbl.replace orders node result.order;
                  sort_parents := Ids.add parent !sort_parents
              | _ -> ()
            end
        | _ -> ()
      end
    in
    Hashtbl.iter (fun node _ -> resolve node) targets;
    (* Keep responsive grids on one layout path even before their first
       matching breakpoint. An explicit auto row is the implicit default. *)
    let use_grid id =
      if Hashtbl.find_opt kinds id = Some Grid &&
         not (Property_map.mem GridTemplateRows (properties id)) then
        let props = Option.value ~default:Property_map.empty (Nodes.find_opt id !masks) in
        if not (Property_map.mem GridTemplateRows props) then
          masks := Nodes.add id
            (Property_map.add GridTemplateRows (Some (StringValue "auto")) props) !masks
    in
    Hashtbl.iter (fun node rules ->
      if List.exists Lui_responsive.affects_grid rules then use_grid node;
      if List.exists Lui_responsive.affects_span rules then
        Option.iter use_grid (Hashtbl.find_opt parents node)) targets;
    Ids.iter (fun root ->
      let props = Option.value ~default:Property_map.empty (Nodes.find_opt root !masks) in
      masks := Nodes.add root (Property_map.add EnvironmentEnabled (Some (BoolValue true)) props) !masks)
      !roots;
    t.environments <- Nodes.filter (fun id _ -> Ids.mem id !roots) t.environments;
    let previous = if recovering then Nodes.empty else t.masks in
    let mask table id = Option.value ~default:Property_map.empty (Nodes.find_opt id table) in
    let changed_parents = ref Ids.empty in
    let forwarded = List.filter (function
      | InsertChild (parent, _, _) | RemoveChild (parent, _) | MoveChild (parent, _, _) ->
          changed_parents := Ids.add parent !changed_parents; true
      | (SetProp (id, key, _) | RemoveProp (id, key)) as op ->
          (* On entry into a clearing mask keep authored operations in
             order. Android requires that a removed property exists. *)
          not (masked previous id key) &&
          (forward !masks op || Property_map.find_opt key (mask !masks id) = Some None)
      | _ -> true) ops in
    let extra = ref [] in
    let emit op = extra := op :: !extra in
    let write id key = function
      | None -> emit (RemoveProp (id, key))
      | Some value -> emit (SetProp (id, key, value))
    in
    Nodes.iter (fun id before ->
      if Hashtbl.mem kinds id then
        Property_map.iter (fun key old ->
          if not (Property_map.mem key (mask !masks id)) then
            let authored = Property_map.find_opt key (properties id) in
            if old <> authored then write id key authored) before) previous;
    Nodes.iter (fun id after ->
      Property_map.iter (fun key value ->
        match Property_map.find_opt key (mask previous id) with
        | None when value = None && not (Property_map.mem key (properties id)) -> ()
        | Some old when old = value -> ()
        | _ -> write id key value) after) !masks;
    (* Children keep their logical order in the runtime. Reapply the visual
       permutation after structural edits, including insertion into a sorted row. *)
    let old = if recovering then Nodes.empty else t.ordered in
    let rank id = Option.value ~default:0 (Hashtbl.find_opt orders id) in
    let sorted = ref Nodes.empty in
    let visit = Nodes.fold (fun parent _ acc -> Ids.add parent acc) old !sort_parents in
    Ids.iter (fun parent ->
      match Hashtbl.find_opt children parent with
      | None -> ()
      | Some ids ->
          let original = Lui_sequence.to_list ids in
          let desired = List.stable_sort (fun a b -> Int.compare (rank a) (rank b)) original in
          if desired <> original then sorted := Nodes.add parent desired !sorted;
          let prior = Nodes.find_opt parent old in
          if Option.is_some prior && Ids.mem parent !changed_parents then
            List.iteri (fun i child -> emit (MoveChild (parent, child, i))) desired
          else
            let before = Option.value ~default:original prior in
            if desired <> before then place_children emit parent before desired)
      visit;
    t.masks <- !masks;
    t.ordered <- !sorted;
    t.dirty <- false;
    List.rev_append (List.rev forwarded) (List.rev !extra)
  end
