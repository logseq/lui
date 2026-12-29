(* Run the same authored containers as the SwiftUI, Compose and DOM tests. *)
open Lui_protocol
open Yojson.Basic.Util

let frames fixture =
  let ops = ref [] in
  let push op = ops := op :: !ops in
  let add id kind props =
    push (CreateNode (id, kind));
    List.iter (fun (key, value) ->
      let p = Lui_wire.property_of_name key in
      let v = match value with
        | `Int n when p = GrowValue || p = ShrinkValue -> FloatValue (float n)
        | `Int n -> IntValue n
        | `Bool b -> BoolValue b
        | `String s -> StringValue s
        | _ -> invalid_arg key
      in
      push (SetProp (id, p, v))) (to_assoc props);
    if id > 1 then push (InsertChild (1, id, id - 2))
  in
  push (CreateNode (0, Root));
  add 1 (Lui_wire.kind_of_name (fixture |> member "kind" |> to_string)) (member "props" fixture);
  push (InsertChild (0, 1, 0));
  List.iteri (fun index -> add (index + 2) Box) (fixture |> member "items" |> to_list);
  let store = Lui_store.create () and layout = Lui_layout.create () in
  Lui_store.apply_batch store { generation = 1; ops = List.rev !ops };
  Lui_layout.sync ~width:400. ~height:300. layout store;
  let rect id = Option.get (Lui_layout.rect layout id) in
  let parent = rect 1 in
  List.mapi (fun index _ ->
    let r = rect (index + 2) in
    [r.x -. parent.x; r.y -. parent.y; r.w; r.h])
    (fixture |> member "items" |> to_list)

let () =
  let failed = ref false in
  Yojson.Basic.from_file Sys.argv.(1) |> to_list |> List.iter (fun fixture ->
    let name = fixture |> member "name" |> to_string in
    let expected = fixture |> member "frames" |> to_list in
    List.iter2 (fun values target ->
      let row = List.map to_number (to_list target) in
      if not (List.for_all2 (fun a b -> abs_float (a -. b) <= 1.) values row) then (
        failed := true;
        Printf.eprintf "%s expected %s, got [%s]\n" name (Yojson.Basic.to_string target)
          (String.concat ", " (List.map string_of_float values))))
      (frames fixture) expected);
  if !failed then exit 1
