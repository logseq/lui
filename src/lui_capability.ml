type owner =
  | Node_owner of int
  | Resource_owner of string
  | Service_owner of string

type capability_class =
  | Read_completion
  | Write_completion
  | Effect_completion
  | Timer_completion
  | Retention_completion

type ordering =
  | Unordered
  | Ordered

type capability = {
  capability_session : int;
  capability_generation : int;
  capability_owner : owner;
  capability_class : capability_class;
  capability_ordering : ordering;
  capability_sequence : int;
  capability_ticket : int;
}

type refusal =
  | Invalid_identity
  | Owner_retired
  | Door_suspended
  | Wrong_class
  | Wrong_sequence

type owner_state = {
  mutable owner_retired : bool;
}

type outstanding = {
  outstanding_owner : owner;
  outstanding_class : capability_class;
  outstanding_ordering : ordering;
  outstanding_sequence : int;
}

type door = {
  door_session : int;
  mutable door_generation : int;
  mutable door_suspended : bool;
  mutable door_next_ticket : int;
  door_owners : (owner, owner_state) Hashtbl.t;
  door_outstanding : (int, outstanding) Hashtbl.t;
  door_issue_sequences : (owner * capability_class, int) Hashtbl.t;
  door_admitted_sequences : (owner * capability_class, int) Hashtbl.t;
  door_skipped_sequences : (owner * capability_class * int, unit) Hashtbl.t;
}

let create_door ~session:door_session () = {
  door_session;
  door_generation = 1;
  door_suspended = false;
  door_next_ticket = 0;
  door_owners = Hashtbl.create 16;
  door_outstanding = Hashtbl.create 16;
  door_issue_sequences = Hashtbl.create 16;
  door_admitted_sequences = Hashtbl.create 16;
  door_skipped_sequences = Hashtbl.create 16;
}

let session door = door.door_session
let generation door = door.door_generation
let advance_skipped_sequences door owner capability_class =
  let key = (owner, capability_class) in
  let rec advance () =
    let admitted = Option.value (Hashtbl.find_opt door.door_admitted_sequences key) ~default:0 in
    let skipped_key = (owner, capability_class, admitted + 1) in
    if Hashtbl.mem door.door_skipped_sequences skipped_key then begin
      Hashtbl.remove door.door_skipped_sequences skipped_key;
      Hashtbl.replace door.door_admitted_sequences key (admitted + 1);
      advance ()
    end
  in
  advance ()

let skip_ordered_sequence door outstanding =
  match outstanding.outstanding_ordering with
  | Unordered -> ()
  | Ordered ->
    Hashtbl.replace door.door_skipped_sequences
      (outstanding.outstanding_owner, outstanding.outstanding_class,
       outstanding.outstanding_sequence)
      ();
    advance_skipped_sequences door outstanding.outstanding_owner
      outstanding.outstanding_class

let invalidate_all_outstanding door =
  Hashtbl.iter
    (fun _ticket outstanding -> skip_ordered_sequence door outstanding)
    door.door_outstanding;
  Hashtbl.reset door.door_outstanding

let advance_generation door =
  door.door_generation <- door.door_generation + 1;
  invalidate_all_outstanding door;
  door.door_generation

let suspend door =
  door.door_suspended <- true;
  invalidate_all_outstanding door
let resume door = door.door_suspended <- false
let suspended door = door.door_suspended

let owner_entry door owner =
  match Hashtbl.find_opt door.door_owners owner with
  | Some state -> state
  | None ->
    let state = { owner_retired = false } in
    Hashtbl.replace door.door_owners owner state;
    state

let register_owner door owner = ignore (owner_entry door owner)

let retire_owner door owner =
  let state = owner_entry door owner in
  state.owner_retired <- true;
  let stale =
    Hashtbl.fold
      (fun ticket outstanding tickets ->
         if outstanding.outstanding_owner = owner then ticket :: tickets
         else tickets)
      door.door_outstanding []
  in
  List.iter
    (fun ticket ->
       match Hashtbl.find_opt door.door_outstanding ticket with
       | Some outstanding ->
         skip_ordered_sequence door outstanding;
         Hashtbl.remove door.door_outstanding ticket
       | None -> ())
    stale

let owner_active door owner =
  match Hashtbl.find_opt door.door_owners owner with
  | Some state -> not state.owner_retired
  | None -> false

let mint ?(ordering = Unordered) door owner capability_class =
  if not (owner_active door owner) then
    invalid_arg "cannot mint a capability for a retired owner";
  door.door_next_ticket <- door.door_next_ticket + 1;
  let ticket = door.door_next_ticket in
  let key = (owner, capability_class) in
  let sequence =
    match ordering with
    | Unordered -> 0
    | Ordered ->
      let next = 1 + Option.value (Hashtbl.find_opt door.door_issue_sequences key) ~default:0 in
      Hashtbl.replace door.door_issue_sequences key next;
      next
  in
  Hashtbl.replace door.door_outstanding ticket {
    outstanding_owner = owner;
    outstanding_class = capability_class;
    outstanding_ordering = ordering;
    outstanding_sequence = sequence;
  };
  {
    capability_session = door.door_session;
    capability_generation = door.door_generation;
    capability_owner = owner;
    capability_class;
    capability_ordering = ordering;
    capability_sequence = sequence;
    capability_ticket = ticket;
  }

let identity_matches door capability outstanding =
  capability.capability_session = door.door_session
  && capability.capability_generation = door.door_generation
  && capability.capability_owner = outstanding.outstanding_owner
  && capability.capability_class = outstanding.outstanding_class
  && capability.capability_ordering = outstanding.outstanding_ordering
  && capability.capability_sequence = outstanding.outstanding_sequence

let cancel door capability =
  match Hashtbl.find_opt door.door_outstanding capability.capability_ticket with
  | Some outstanding when identity_matches door capability outstanding ->
    skip_ordered_sequence door outstanding;
    Hashtbl.remove door.door_outstanding capability.capability_ticket
  | Some _ | None -> ()

let consume door capability =
  Hashtbl.remove door.door_outstanding capability.capability_ticket

let consume_refused door capability outstanding =
  skip_ordered_sequence door outstanding;
  consume door capability

let invalidate_ordered_after door owner capability_class sequence =
  let stale =
    Hashtbl.fold
      (fun ticket outstanding tickets ->
         if outstanding.outstanding_owner = owner
            && outstanding.outstanding_class = capability_class
            && outstanding.outstanding_ordering = Ordered
            && outstanding.outstanding_sequence > sequence
         then ticket :: tickets
         else tickets)
      door.door_outstanding []
  in
  List.iter
    (fun ticket ->
       match Hashtbl.find_opt door.door_outstanding ticket with
       | Some outstanding ->
         skip_ordered_sequence door outstanding;
         Hashtbl.remove door.door_outstanding ticket
       | None -> ())
    stale

let admit_sequence door outstanding =
  match outstanding.outstanding_ordering with
  | Unordered -> ()
  | Ordered ->
    let key = (outstanding.outstanding_owner, outstanding.outstanding_class) in
    Hashtbl.replace door.door_admitted_sequences key outstanding.outstanding_sequence;
    advance_skipped_sequences door outstanding.outstanding_owner
      outstanding.outstanding_class

let deliver door capability expected_class =
  match Hashtbl.find_opt door.door_outstanding capability.capability_ticket with
  | None -> Error Invalid_identity
  | Some outstanding ->
    let valid_identity = identity_matches door capability outstanding in
    if not valid_identity then Error Invalid_identity
    else if door.door_suspended then begin
      consume_refused door capability outstanding;
      Error Door_suspended
    end
    else if not (owner_active door capability.capability_owner) then begin
      consume_refused door capability outstanding;
      Error Owner_retired
    end
    else if capability.capability_class <> expected_class then begin
      consume_refused door capability outstanding;
      Error Wrong_class
    end
    else begin
      let wrong_sequence =
        match outstanding.outstanding_ordering with
        | Unordered -> false
        | Ordered ->
          let key = (outstanding.outstanding_owner, outstanding.outstanding_class) in
          outstanding.outstanding_sequence
          <> 1 + Option.value (Hashtbl.find_opt door.door_admitted_sequences key) ~default:0
      in
      if wrong_sequence then begin
        consume_refused door capability outstanding;
        invalidate_ordered_after door outstanding.outstanding_owner outstanding.outstanding_class
          outstanding.outstanding_sequence;
        Error Wrong_sequence
      end
      else begin
        consume door capability;
        admit_sequence door outstanding;
        Ok ()
      end
    end

let owner_name = function
  | Node_owner node -> Printf.sprintf "node:%d" node
  | Resource_owner key -> "resource:" ^ key
  | Service_owner name -> "service:" ^ name

let class_name = function
  | Read_completion -> "read"
  | Write_completion -> "write"
  | Effect_completion -> "effect"
  | Timer_completion -> "timer"
  | Retention_completion -> "retention"

let refusal_message = function
  | Invalid_identity -> "completion identity is stale, cancelled, or unknown"
  | Owner_retired -> "completion owner is retired"
  | Door_suspended -> "completion arrived while the session was suspended"
  | Wrong_class -> "completion arrived through the wrong class endpoint"
  | Wrong_sequence -> "ordered completion arrived out of sequence"
