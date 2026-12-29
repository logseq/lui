import assert from "node:assert/strict"
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { spawnSync } from "node:child_process"
import test from "node:test"
import { fileURLToPath } from "node:url"

const root = fileURLToPath(new URL("../../", import.meta.url))

test("PPX nesting diagnostics reject static illegal edges without guessing opaque values", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-nesting-"))
  const run = args => spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
  const success = args => {
    const result = run(args)
    assert.equal(result.status, 0, result.stdout + result.stderr)
  }
  try {
    success(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    success(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    const cases = [
      ['context_menu [icon_button ~icon:`plus ~label:"Add" []]', 'context-menu', 'button'],
      ['toolbar ~label:"Actions" [toolbar_icon_button ~icon:`plus ~label:"Add" []]'],
      ["context_menu [button ~text:{|Action|} []]", "context-menu", "button"],
      ["dropdown_menu [column []]", "dropdown-menu", "column"],
      ["toolbar [column []]", "toolbar", "column"],
      ['tree [text ~value:"bad" []]', "tree", "text"],
      ["menu_trigger [menu_item []]", "menu-trigger", "menu-item"],
      ["input_group (text_field [])", "input-group", "text-field"],
      ["input [button ~text:{|Action|} []]", "input", "button"],
      ["context_menu [if_ ~test:source (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [reactive (fun _ -> button ~text:{|Action|} []) source]", "context-menu", "button"],
      ["context_menu [keyed ~source:items ~key:Fun.id ~cmp:compare ~mount:(fun _ -> button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [container (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [tw {|p-2|} (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [responsive [] (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [grid_span ~columns:2 (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [align `center (button ~text:{|Action|} [])]", "context-menu", "button"],
      ["context_menu [scoped (fun _ -> button ~text:{|Action|} [])]", "context-menu", "button"],
      ['context_menu [error_boundary ~fallback:(fun _ -> text ~value:"error" []) (menu_item [])]', "context-menu", "box"],
      ['column [error_boundary ~fallback:(fun _ -> text ~value:"error" []) (reactive (fun _ -> text ~value:"ok" []) source)]'],
      ["context_menu (List.map (fun _ -> button ~text:{|Action|} []) [1])", "context-menu", "button"],
      ["context_menu ([menu_item []] @ [button ~text:{|Action|} []])", "context-menu", "button"],
      ["context_menu [if true then menu_item [] else button ~text:{|Action|} []]", "context-menu", "button"],
      ["context_menu [match true with true -> menu_item [] | false -> button ~text:{|Action|} []]", "context-menu", "button"],
      ["Lui_elements.context_menu [Lui_elements.button ~text:{|Action|} []]", "context-menu", "button"],
      ["Lui_elements.(context_menu [button ~text:{|Action|} []])", "context-menu", "button"],
      ["let child = button ~text:{|Action|} [] in context_menu [child]", "context-menu", "button"],
      ["let build child = context_menu [child] in build (button ~text:{|Action|} [])", "context-menu", "button"],
      ["let build = context_menu ~disabled:false in build [button ~text:{|Action|} []]", "context-menu", "button"],
      ["context_menu [if_context_menu_item ~test:source (if_context_menu_item ~test:source (context_menu_item ~on_press:(fun () -> ()) ()))]"],
      ["context_menu [virtual_rows ~source:items ~key:Fun.id ~cmp:compare ~mount:(fun _ -> row []) ()]", "context-menu", "virtual-rows"],
      ["context_menu [context_menu_item ~on_press:(fun () -> ()) (); context_menu_separator ()]"],
      ["dropdown_menu [dropdown_menu_trigger (dropdown_menu [dropdown_menu_item []])]"],
      ['toolbar ~label:"Actions" [toolbar_button ~text:{|Action|} []; toolbar_text ~value:"ok" []; toolbar_spacer []]'],
      ['tree ~label:"Files" [tree_row [text ~value:"ok" []]; tree_virtual_list []]'],
      ["input [context_menu [context_menu_item ~on_press:(fun () -> ()) ()]]"],
      ["context_menu [reactive_context_menu_item (fun _ -> context_menu_item ~on_press:(fun () -> ()) ()) source]"],
      ['list [list_section ~header:(text ~value:"Title" []) [list_section_item []]]'],
      ['Lui.Ui.form_field ~label:"Name" ~error:(reactive (fun invalid -> if invalid then Some "Required" else None) source) (text_field [])'],
      ['Lui.Ui.form_sheet ~title:"Edit" ~confirm_disabled:true [Lui.Ui.form_section ~title:"Identity" [Lui.Ui.form_row (text_field [])]]'],
      ['Lui.Ui.form_sheet ~title:"Edit" ~confirm_disabled:(reactive source) [Lui.Ui.form_section ~title:"Identity" [Lui_elements.list_item [text_field []]]]'],
      ["Lui.Elements.context_menu [Lui.Elements.button ~text:{|Action|} []]", "context-menu", "button"],
      ["Lui.Elements.(context_menu [button ~text:{|Action|} []])", "context-menu", "button"],
      ["Lui.(Elements.context_menu [Elements.button ~text:{|Action|} []])", "context-menu", "button"],
      ["let module E = Lui.Elements in E.context_menu [E.button ~text:{|Action|} []]", "context-menu", "button"],
      ["let module E = Lui.Elements in E.context_menu [E.context_menu_item ~on_press:(fun () -> ()) ()]"],
      ["let button _ = context_menu_item ~on_press:(fun () -> ()) () in context_menu [button []]"],
      ["(fun button -> context_menu [button []]) (fun _ -> context_menu_item ~on_press:(fun () -> ()) ())"],
      ["let module Other = struct let button _ = context_menu_item ~on_press:(fun () -> ()) () end in context_menu [Other.button []]"],
      ["(fun opaque -> context_menu [opaque ()]) (fun () -> context_menu_item ~on_press:(fun () -> ()) ())"],
      ["let child = context_menu_item ~on_press:(fun () -> ()) () in context_menu [child]"],
      ["virtual_list [virtual_rows ~source:items ~key:Fun.id ~cmp:compare ~mount:(fun _ -> row []) ()]"],
      ["let module E = Lui_elements in E.context_menu [E.context_menu_item ~on_press:(fun () -> ()) ()]"],
    ]
    for (const [expression, parent, child] of cases) {
      writeFileSync(join(dir, "probe.ml"), `open Lui_elements
let probe (source : bool Signal.signal)
    (items : int list Signal.signal) =
  let _ = ${expression} in ()
`)
      const result = run(["ocamlfind", "ocamlc", "-package", "ocaml-signal", "-c",
        "-ppx", `${join(dir, "driver")} --as-ppx`,
        "-I", "_build/default/src/.lui.objs/byte", join(dir, "probe.ml")])
      if (parent) {
        assert.notEqual(result.status, 0, `${expression} unexpectedly compiled`)
        assert.match(result.stderr, /LUI nesting:/, result.stderr)
        assert.ok(result.stderr.includes(`parent=${parent} child=${child}`), result.stderr)
        assert.match(result.stderr, /probe.ml.*line 4/s, result.stderr)
      } else {
        assert.equal(result.status, 0, `${expression}\n${result.stdout}${result.stderr}`)
      }
    }
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("phantom slots reject opaque wrong-kind children without the PPX", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-capabilities-"))
  const run = args => spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
  try {
    const build = run(["dune", "build", "src/lui.cmxa"])
    assert.equal(build.status, 0, build.stdout + build.stderr)
    const cases = [
      ['toolbar ~label:"Actions" [child]', 'toolbar_el'],
      ['dropdown_menu [child]', 'dropdown_menu_item_el'],
      ['context_menu [child]', 'context_menu_item_el'],
      ['tree ~label:"Files" [child]', 'tree_el'],
      ['list_section [child]', 'list_section_item_el'],
      ['menu_trigger ~text:"More" child', 'dropdown_menu_el'],
    ]
    for (const [expression, type] of cases) {
      writeFileSync(join(dir, "probe.ml"), `open Lui_elements\nlet bad (child : t) = ${expression}\n`)
      const result = run(["ocamlfind", "ocamlc", "-package", "ocaml-signal", "-c",
        "-I", "_build/default/src/.lui.objs/byte", join(dir, "probe.ml")])
      assert.notEqual(result.status, 0, expression)
      assert.ok(result.stderr.includes(type), result.stderr)
    }
    for (const [expression, type] of [
      ['context_menu_item ~text:"Bad" ()', 'context_menu_item_el'],
      ['context_menu_item ~padding:4 ~on_press:(fun () -> ()) ()', 'context_menu_item_el'],
      ['context_menu_item ~on_press:(fun () -> ()) []', 'context_menu_item_el'],
      ['menu_trigger ~text:"More" []', 't'],
      ['input_group ~actions:(keyed_input_group_actions ~source:(Signal.constant (Signal.scheduler ()) [1; 2]) ~key:Fun.id ~cmp:Int.compare ~mount:(fun _ -> input_group_actions [])) (textarea [])', 't'],
    ]) {
      writeFileSync(join(dir, "probe.ml"), `open Lui_elements\nlet bad : ${type} = ${expression}\n`)
      const result = run(["ocamlfind", "ocamlc", "-package", "ocaml-signal", "-c",
        "-I", "_build/default/src/.lui.objs/byte", join(dir, "probe.ml")])
      assert.notEqual(result.status, 0, expression)
    }
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("nesting properties exhaust constructor pairs and generate static syntax and scopes", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-nesting-properties-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  const schema = JSON.parse(readFileSync(join(root, "schema/components.json"), "utf8"))
  const constructors = schema.nodeKinds.filter(({wire}) => ![
    "root", "list-section-header", "list-section-footer",
  ].includes(wire)).map(({wire, lg}) => {
    const name = wire === "switch" ? "switch_" : wire.replaceAll("-", "_")
    const arity = ["input_group", "menu_trigger"].includes(name) ? 1 : ["drawer", "split"].includes(name) ? 2 : 0
    return `(${JSON.stringify(name)}, Lui_protocol.${lg}, Lui_protocol.${lg}, ${arity})`
  })
  constructors.push('( "separator", Lui_protocol.Divider, Lui_protocol.Divider, 0)',
    '("menu", Lui_protocol.MenuTrigger, Lui_protocol.DropdownMenu, 0)',
    '("submenu", Lui_protocol.MenuTrigger, Lui_protocol.DropdownMenu, 0)')
  try {
    run(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "properties.ml"), `
open Ppxlib
let constructors = [${constructors.join(";\n")}]
let checks = ref 0 and failures = ref 0
let contains text part =
  let n = String.length part in
  let rec loop i = i + n <= String.length text &&
    (String.sub text i n = part || loop (i + 1)) in
  loop 0
let admitted source =
  let input = Lexing.from_string source in
  Location.init input "property.ml";
  try ignore (Driver.map_structure (Parse.implementation input)); true with exn ->
    match Location.Error.of_exn exn with
    | Some error when contains (Location.Error.message error) "LUI nesting:" -> false
    | _ -> raise exn
let check expected source =
  incr checks;
  if admitted source <> expected then begin
    incr failures;
    if !failures <= 16 then Printf.eprintf "expected %s: %s\\n"
      (if expected then "admitted" else "rejected") source
  end
let element (name, _, _, arity) =
  match arity with
  | 0 -> name ^ " []"
  | 1 when name = "menu_trigger" -> name ^ " (dropdown_menu [])"
  | 1 -> name ^ " (textarea [])"
  | _ -> name ^ " (column []) (column [])"
let parent (name, _, _, arity) child list =
  match arity with
  | 0 -> name ^ " (" ^ list ^ ")"
  | 1 -> name ^ " (" ^ child ^ ")"
  | _ -> name ^ " (" ^ child ^ ") (" ^ child ^ ")"
type shape = Node of Lui_protocol.node_kind | Dynamic of shape
let allowed parent child = Lui_protocol.can_contain_children parent &&
  Lui_protocol.child_kind_supported parent child
let rec mounted detached = function
  | Node kind -> kind, true
  | Dynamic child ->
    let kind, valid = mounted false child in
    if detached then Lui_protocol.Box, (valid && allowed Lui_protocol.Box kind)
    else kind, valid
let expected parent shape =
  let kind, valid = mounted false shape in valid && allowed parent kind
let static wrap = wrap, Fun.id
let dynamic wrap = wrap, (fun child -> Dynamic child)
let wrappers = [|
  static (fun e -> e);
  static (fun e -> "if flag then (" ^ e ^ ") else (" ^ e ^ ")");
  static (fun e -> "match flag with true -> (" ^ e ^ ") | false -> (" ^ e ^ ")");
  static (fun e -> "let child = (" ^ e ^ ") in child");
  static (fun e -> "let build () = (" ^ e ^ ") in build ()");
  static (fun e -> "(fun () -> (" ^ e ^ ")) ()");
  dynamic (fun e -> "reactive (fun _ -> (" ^ e ^ ")) source");
  dynamic (fun e -> "if_ ~test:source (" ^ e ^ ")");
  static (fun e -> "align \\x60center (" ^ e ^ ")");
  static (fun e -> "scoped (fun _ -> (" ^ e ^ "))");
  static (fun e -> "themed (" ^ e ^ ")");
  static (fun e -> "try (" ^ e ^ ") with Not_found -> (" ^ e ^ ")");
  dynamic (fun e -> "keyed ~source ~key:Fun.id ~cmp:compare ~mount:(fun _ -> (" ^ e ^ "))");
  static (fun e -> "let make = fun () -> (" ^ e ^ ") in make ()");
  static (fun e -> "((" ^ e ^ ") : Lui_elements.t)");
  static (fun e -> "let identity child = child in identity (" ^ e ^ ")");
  static (fun e -> "let child = (" ^ e ^ ") in Lui_elements.(child)");
  static (fun e -> "match (" ^ e ^ ") with child -> child");
  static (fun e -> "let a, child = (), (" ^ e ^ ") in child");
  static (fun e -> "(if flag then (fun () -> (" ^ e ^ ")) else (fun () -> (" ^ e ^ "))) ()");
  static (fun e -> "(match flag with true -> (fun () -> (" ^ e ^ ")) | false -> (fun () -> (" ^ e ^ "))) ()");
|]
let lists = [|
  (fun e -> "[" ^ e ^ "]");
  (fun e -> "let children = [" ^ e ^ "] in children");
  (fun e -> "List.map (fun _ -> (" ^ e ^ ")) [1]");
  (fun e -> "[" ^ e ^ "] @ []");
  (fun e -> "List.append [] [" ^ e ^ "]");
  (fun e -> "if flag then [" ^ e ^ "] else []");
  (fun e -> "match flag with true -> [] | false -> [" ^ e ^ "]");
  (fun e -> "try [" ^ e ^ "] with Not_found -> []");
  (fun e -> "List.map (fun child -> child) [" ^ e ^ "]");
  (fun e -> "List.concat_map (fun child -> [child]) [" ^ e ^ "]");
|]
let () =
  List.iter (fun p -> List.iter (fun c ->
    let _, _, parent_kind, _ = p and _, child_kind, _, _ = c in
    Array.iter (fun (wrap, model) ->
      let e = wrap (element c) in
      check (expected parent_kind (model (Node child_kind)))
        ("open Lui_elements let _ = " ^ parent p e ("[" ^ e ^ "]"))) wrappers;
    Array.iter (fun children ->
      let e = element c in
      check (allowed parent_kind child_kind) ("open Lui_elements let _ = " ^ parent p e (children e))) lists
  ) constructors) constructors;
  let seed = 0x51a71c in
  let random = Random.State.make [|seed|] in
  for _ = 1 to 2000 do
    let p = List.nth constructors (Random.State.int random (List.length constructors)) in
    let c = List.nth constructors (Random.State.int random (List.length constructors)) in
    let _, _, pk, _ = p and _, ck, _, _ = c in
    let e = ref (element c) and shape = ref (Node ck) in
    for _ = 1 to 1 + Random.State.int random 4 do
      let wrap, model = wrappers.(Random.State.int random (Array.length wrappers)) in
      e := wrap !e; shape := model !shape
    done;
    let children = lists.(Random.State.int random (Array.length lists)) !e in
    check (expected pk !shape)
      ("open Lui_elements let _ = " ^ parent p !e children)
  done;
  List.iter (fun (name, _, _, _) ->
    check true ("open Lui_elements let " ^ name ^ " _ = menu_item [] let _ = context_menu [" ^ name ^ " []]");
    check true ("open Lui_elements let rec " ^ name ^ " _ = context_menu [" ^ name ^ " []] let _ = ()");
    check true ("open Lui_elements let _ = let module Lui_elements = struct let " ^ name ^ " _ = menu_item [] end in context_menu [Lui_elements." ^ name ^ " []]")
    ; check true ("open Lui_elements module type S = sig val " ^ name ^ " : unit -> t end let f (module Lui_elements : S) = context_menu [Lui_elements." ^ name ^ " ()]")
    ; check true ("open Lui_elements let _ = object val " ^ name ^ " = fun _ -> menu_item [] method view = context_menu [" ^ name ^ " []] end")
    ; check true ("open Lui_elements type element = t module rec Lui_elements : sig val " ^ name ^ " : unit -> element end = struct let " ^ name ^ " () = menu_item [] end let _ = context_menu [Lui_elements." ^ name ^ " ()]")
  ) constructors;
  check false ("open Lui_elements let _ = context_menu [" ^
    String.concat ";" (List.init 200 (fun _ -> "menu_item []")) ^ ";button ~text:{|Action|} []]");
  check false "open Lui_elements let _ = let child = button ~text:{|Action|} [] in Lui_elements.(context_menu [child])";
  check false "module E = Lui_elements let _ = E.context_menu [E.button ~text:{|Action|} []]";
  check false "let _ = Lui.Elements.context_menu [Lui.Elements.button ~text:{|Action|} []]";
  check false "open Lui let _ = Elements.context_menu [Elements.button ~text:{|Action|} []]";
  check false "let _ = let module E = Lui.Elements in E.context_menu [E.button ~text:{|Action|} []]";
  check false "open Lui_elements let wrap child = context_menu [child] let _ = wrap (button ~text:{|Action|} [])";
  check false "open Lui_elements let make = context_menu ~disabled:false let _ = make [button ~text:{|Action|} []]";
  check true "open Lui_elements module List = struct let map _ _ = [menu_item []] end let _ = context_menu (List.map (fun _ -> button ~text:{|Action|} []) [1])";
  let rows = "virtual_rows ~source ~key:Fun.id ~cmp:compare ~mount:(fun _ -> row []) ()" in
  List.iter (fun (name, _, _, _) ->
    let p = List.find (fun (candidate, _, _, _) -> candidate = name) constructors in
    check (name = "virtual_list") ("open Lui_elements let _ = " ^ parent p rows ("[" ^ rows ^ "]"))
  ) constructors;
  check false ("open Lui_elements let _ = virtual_list [row []; " ^ rows ^ "]");
  check false ("open Lui_elements let _ = virtual_list (List.map (fun _ -> " ^ rows ^ ") [1;2])");
  check true ("open Lui_elements let _ = virtual_list (if flag then [" ^ rows ^ "] else [row []; row []])");
  check false ("open Lui_elements let _ = virtual_list [if_ ~test:source (" ^ rows ^ ")]");
  check true "open Lui_elements let _ = context_menu [if_ ~test:source (if_ ~test:source (menu_item []))]";
  check true "open Lui_elements let _ = column [if_ ~test:source (if_ ~test:source (menu_item []))]";
  check true "open Lui_elements let f flag = let child = if flag then dropdown_menu [] else context_menu [] in if flag then menu_trigger [child] else button ~text:{|Action|} [child]";
  check true "open Lui_elements let f context = let child = if Lui_ui.host context = KotlinHost then dropdown_menu [] else context_menu [] in if Lui_ui.host context = KotlinHost then menu_trigger [child] else button ~text:{|Action|} [child]";
  check true "open Lui let f context = let child = if Raw.host context = KotlinHost then Elements.dropdown_menu [] else Elements.context_menu [] in if Raw.host context = KotlinHost then Elements.menu_trigger [child] else Elements.button ~text:{|Action|} [child]";
  check false "open Lui let f context = let child = if Raw.host context = KotlinHost then Elements.context_menu [] else Elements.dropdown_menu [] in if Raw.host context = KotlinHost then Elements.menu_trigger [child] else Elements.button ~text:{|Action|} [child]";
  check true "let f context = let child = if Lui.Raw.host context = KotlinHost then Lui.Elements.dropdown_menu [] else Lui.Elements.context_menu [] in if Lui.Raw.host context = KotlinHost then Lui.Elements.menu_trigger [child] else Lui.Elements.button ~text:{|Action|} [child]";
  check true "let f context = let module R = Lui.Raw in let module E = Lui.Elements in let child = if R.host context = KotlinHost then E.dropdown_menu [] else E.context_menu [] in if R.host context = KotlinHost then E.menu_trigger [child] else E.button ~text:{|Action|} [child]";
  check false "let f context = let module R = Lui.Raw in let module E = Lui.Elements in let child = if R.host context = KotlinHost then E.context_menu [] else E.dropdown_menu [] in if R.host context = KotlinHost then E.menu_trigger [child] else E.button ~text:{|Action|} [child]";
  check true "open Lui_elements let f flag = let child = if flag then dropdown_menu [] else context_menu [] in let same = flag in if not same then button ~text:{|Action|} [child] else menu_trigger [child]";
  check true "open Lui_elements let f flag = let child = if flag then dropdown_menu [] else context_menu [] in match flag with true -> menu_trigger [child] | false -> button ~text:{|Action|} [child]";
  check false "open Lui_elements let f flag other = let child = if flag then dropdown_menu [] else context_menu [] in let flag = other in if flag then menu_trigger [child] else button ~text:{|Action|} [child]";
  check false "open Lui_elements let f () = let child = if Random.bool () then dropdown_menu [] else context_menu [] in if Random.bool () then menu_trigger [child] else button ~text:{|Action|} [child]";
  check false "open Lui_elements let f flag = let child = if flag then context_menu [] else dropdown_menu [] in if flag then menu_trigger [child] else button ~text:{|Action|} [child]";
  for _ = 1 to 2000 do
    let pick () = List.nth constructors (Random.State.int random (List.length constructors)) in
    let p1 = pick () and p2 = pick () and c1 = pick () and c2 = pick () in
    let _, _, pk1, _ = p1 and _, _, pk2, _ = p2 in
    let _, ck1, _, _ = c1 and _, ck2, _, _ = c2 in
    let source = "open Lui_elements let f flag = let child = if flag then (" ^ element c1 ^
      ") else (" ^ element c2 ^ ") in if flag then (" ^ parent p1 "child" "[child]" ^
      ") else (" ^ parent p2 "child" "[child]" ^ ")" in
    check (allowed pk1 ck1 && allowed pk2 ck2) source
  done;
  Printf.printf "%d property checks; seed=%d; failures=%d\\n" !checks seed !failures;
  if !failures <> 0 then exit 1
`)
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib,ocaml-signal,yojson", "-linkpkg", "-linkall",
      "-I", "_build/default/src/.lui.objs/byte", "-I", "_build/default/src/.lui.objs/native",
      "_build/default/src/lui.cmxa", "_build/default/ppx/lui_ppx.cmxa",
      join(dir, "properties.ml"), "-o", join(dir, "properties")])
    const result = run([join(dir, "properties")])
    assert.match(result, /failures=0/)
    console.log(result.trim())
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("reactive expansion preserves closure variables and source expressions", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-ppx-test-"))
  const run = (args) => {
    const result = spawnSync("opam", ["exec", "--", ...args], { cwd: root, encoding: "utf8" })
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "--root", root, "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "probe.ml"), `
let consume ~test = test
let () =
  let scheduler = Signal.scheduler () in
  let source n = Signal.value (Signal.state scheduler n) in
  let v1 = 100 and v2 = 200 and v3 = 300 in
  let result = consume ~test:(reactive (fun a b c -> v1 + v2 + v3 + a + b + c)
    (source 1) (source 2) (source 3)) in
  assert (Signal.sample result = v1 + v2 + v3 + 6);
  print_endline "ok"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, join(dir, "probe.ml"), "-o", join(dir, "probe")])
    assert.equal(run([join(dir, "probe")]).trim(), "ok")
    writeFileSync(join(dir, "ownership.ml"), `
let () =
  let observed = ref None in
  let conversions = ref 0 in
  let render_value value = incr conversions; string_of_int value in
  let backend = { Lui_protocol.backend_profile = Lui_protocol.generic_profile ();
    apply_batch = (fun _ -> true) } in
  let view _context model_source _send =
    observed := Some model_source;
    Lui_elements.column [
      Lui_elements.custom (fun context parent ->
        Lui_elements.mount context ?parent
          (Lui_elements.text ~value:(reactive render_value model_source) []));
      reactive (fun _ ->
        Lui_elements.text ~value:(reactive render_value model_source) []) model_source
    ] in
  let app = Lui_app.create backend 0 (fun _ next -> next) view in
  ignore (Lui_app.start app); ignore (Lui_app.flush app);
  let source = Option.get !observed in
  let baseline = ref None in
  for version = 1 to 20 do
    let before = !conversions in
    ignore (Lui_app.send app version); ignore (Lui_app.flush app);
    let work = !conversions - before in
    (match !baseline with
    | None -> baseline := Some work
    | Some initial when work <> initial ->
      failwith (Printf.sprintf "PPX branch derivations leak: %d -> %d" initial work)
    | Some _ -> ())
  done;
  if Signal.get source <> 20 then failwith "source stopped propagating";
  ignore (Lui_app.dispose app);
  print_endline "owned"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "ownership.ml"), "-o", join(dir, "ownership")])
    assert.equal(run([join(dir, "ownership")]).trim(), "owned")

    writeFileSync(join(dir, "boundary.ml"), `
open Lui_elements
let () =
  List.iter (fun property ->
    let errors = ref 0 in
    let backend = { Lui_protocol.backend_profile = Lui_protocol.generic_profile ();
      apply_batch = (fun _ -> true) } in
    let render value = if value = 1 then failwith "view failed" else string_of_int value in
    let view _ source _ =
      error_boundary ~fallback:(fun diagnostic ->
        incr errors;
        assert (diagnostic.phase = \x60Update);
        text ~value:"fallback" [])
        (if property then text ~value:(reactive render source) []
         else reactive (fun value -> text ~value:(render value) []) source) in
    let app = Lui_app.create backend 0 (fun _ next -> next) view in
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    ignore (Lui_app.send app 1); ignore (Lui_app.flush app);
    assert (!errors = 1);
    ignore (Lui_app.send app 2); ignore (Lui_app.flush app);
    assert (!errors = 1);
    ignore (Lui_app.dispose app)
  ) [false; true];
  print_endline "isolated"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "boundary.ml"), "-o", join(dir, "boundary")])
    assert.equal(run([join(dir, "boundary")]).trim(), "isolated")

  } finally { rmSync(dir, { recursive: true, force: true }) }
})


test("reactive column layout updates retain children and mount-owned derivations", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-layout-signal-test-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "--root", root, "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "layout.ml"), `
let () =
  let batches = ref [] in
  let conversions = ref 0 in
  let display visible = incr conversions; if visible then \`inline_flex else \`none in
  let backend = { Lui_protocol.backend_profile = Lui_protocol.generic_profile ();
    apply_batch = (fun batch -> batches := batch :: !batches; true) } in
  let view _context source _send =
    Lui_elements.column
      ~grow:(reactive (fun visible -> if visible then 1. else 0.) source)
      ~display:(reactive display source)
      ~container_query:(reactive (fun visible ->
        [Lui_layout_spec.at ~width:(if visible then 600 else 400) Row]) source)
      [Lui_elements.grid
         ~grid_template_columns:(reactive (fun visible ->
           if visible then Lui_layout_spec.Adaptive 200 else Tracks [Fr 1; Px 120]) source)
         [Lui_elements.grid_span ~rows:2 (Lui_elements.input ~text:"Retained draft" [])]] in
  let app = Lui_app.create backend true (fun _ next -> next) view in
  ignore (Lui_app.start app); ignore (Lui_app.flush app);
  let initial_conversions = !conversions in
  List.iteri (fun index visible ->
    batches := [];
    ignore (Lui_app.send app visible); ignore (Lui_app.flush app);
    let ops = List.concat_map (fun (b : Lui_protocol.patch_batch) -> b.ops) !batches in
    let shown = if visible then "inline-flex" else "none" in
    let growth = if visible then 1. else 0. in
    let has_string property expected =
      List.exists (function
        | Lui_protocol.SetProp (_, p, Lui_protocol.StringValue value) -> p = property && value = expected
        | _ -> false) ops
    in
    assert (has_string Lui_protocol.GridTemplateColumns
      (if visible then "adaptive(200)" else "1fr 120px"));
    assert (has_string Lui_protocol.ContainerQuery
      (if visible then "600:0:row" else "400:0:row"));
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.DisplayValue, Lui_protocol.StringValue value) -> value = shown
      | _ -> false) ops);
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.GrowValue, Lui_protocol.FloatValue value) -> value = growth
      | _ -> false) ops);
    assert (not (List.exists (function
      | Lui_protocol.CreateNode _ | Lui_protocol.DropNode _ -> true
      | _ -> false) ops));
    assert (!conversions = initial_conversions + index + 1)
  ) [false; true; false; true];
  ignore (Lui_app.dispose app);
  print_endline "retained"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "layout.ml"), "-o", join(dir, "layout")])
    assert.equal(run([join(dir, "layout")]).trim(), "retained")
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("mandatory reactive values provide one owned signal and its current value", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-mandatory-signal-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "mandatory.ml"), `
let () =
  let batches = ref [] and conversions = ref 0 and evaluations = ref 0 in
  let backend = { Lui_protocol.backend_profile = Lui_protocol.generic_profile ();
    apply_batch = (fun batch -> batches := batch :: !batches; true) } in
  let project value = incr conversions; value *. 2. in
  let source value = incr evaluations; value in
  let view _context model _send =
    Lui_elements.column [
      Lui_elements.progress ~value:(reactive project (source model)) [];
      Lui_elements.button ~text:(reactive string_of_float model) [];
      Lui_elements.toolbar ~label:"Actions"
        [Lui_elements.toolbar_button ~text:(reactive (fun value -> "slot " ^ string_of_float value) model) []];
      Lui_elements.icon_button ~icon:(reactive (fun value -> if value < 0.3 then \`plus else \`check) model)
        ~label:"Status" []
    ] in
  let app = Lui_app.create backend 0.25 (fun _ next -> next) view in
  let check expected =
    let ops = List.concat_map (fun (batch : Lui_protocol.patch_batch) -> batch.ops) !batches in
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.ProgressValue, Lui_protocol.FloatValue value) -> value = expected
      | _ -> false) ops);
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.TextValue, Lui_protocol.StringValue text) ->
          text = string_of_float (expected /. 2.)
      | _ -> false) ops);
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.TextValue, Lui_protocol.StringValue text) ->
          text = "slot " ^ string_of_float (expected /. 2.)
      | _ -> false) ops);
    assert (List.exists (function
      | Lui_protocol.SetProp (_, Lui_protocol.InlineIconName, Lui_protocol.StringValue icon) ->
          icon = (if expected < 0.6 then "plus" else "check")
      | _ -> false) ops) in
  ignore (Lui_app.start app); ignore (Lui_app.flush app);
  check 0.5;
  assert (!evaluations = 1 && !conversions = 1);
  batches := [];
  ignore (Lui_app.send app 0.375); ignore (Lui_app.flush app);
  check 0.75;
  assert (!evaluations = 1 && !conversions = 2);
  ignore (Lui_app.dispose app);
  print_endline "mandatory"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "mandatory.ml"), "-o", join(dir, "mandatory")])
    assert.equal(run([join(dir, "mandatory")]).trim(), "mandatory")
    for (const expression of [
      'button []',
      'button ~text:"Save" ~size:`icon []',
      'icon_button ~icon:`plus []',
      'icon_button ~label:"Add" []',
    ]) {
      writeFileSync(join(dir, "missing.ml"), `open Lui_elements\nlet _ : t = ${expression}\n`)
      const result = spawnSync("opam", ["exec", "--", "ocamlfind", "ocamlc", "-package", "ocaml-signal",
        "-c", "-I", "_build/default/src/.lui.objs/byte", join(dir, "missing.ml")],
        {cwd: root, encoding: "utf8"})
      assert.notEqual(result.status, 0, `${expression} unexpectedly compiled`)
      assert.match(result.stderr, /Error:/)
    }
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("exclusive popover and split modes encode and clear their wire properties", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-exclusive-modes-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "modes.ml"), `
open Lui_protocol
open Lui_elements
let () =
  let kinds = Hashtbl.create 8 and props = Hashtbl.create 8 in
  let operations = ref 0 in
  let properties id = Option.value (Hashtbl.find_opt props id) ~default:Property_map.empty in
  let backend = { backend_profile = generic_profile (); apply_batch = (fun batch ->
    operations := !operations + List.length batch.ops;
    List.iter (function
      | CreateNode (id, kind) -> Hashtbl.replace kinds id kind
      | SetProp (id, key, value) -> Hashtbl.replace props id (Property_map.add key value (properties id))
      | RemoveProp (id, key) -> Hashtbl.replace props id (Property_map.remove key (properties id))
      | _ -> ()) batch.ops;
    Hashtbl.iter (fun id kind -> match kind with
      | Popover | Split -> assert (node_properties_supported kind (properties id))
      | _ -> ()) kinds; true) } in
  let view _context model _send = column [
    popover ~accessibility_identifier:"popup" ~target:(reactive fst model) [];
    split ~accessibility_identifier:"split" ~sizing:(reactive snd model)
      ~motion:{duration_ms = 180; easing = \`spring; origin = Some 0.2}
      (column []) (column []);
    split ~accessibility_identifier:"default"
      ~motion:{duration_ms = 0; easing = \`linear; origin = Some 0.8}
      (column []) (column []);
    split ~accessibility_identifier:"no-motion" (column []) (column []) ] in
  let app = Lui_app.create backend (Cover, Fraction 0.25) (fun _ next -> next) view in
  let check name key expected =
    let found = Hashtbl.fold (fun _ values result ->
      if Property_map.find_opt AccessibilityIdentifier values = Some (StringValue name)
      then Some values else result) props None in
    assert (Property_map.find_opt key (Option.get found) = expected) in
  let send target sizing = ignore (Lui_app.send app (target, sizing)); ignore (Lui_app.flush app) in
  ignore (Lui_app.start app); ignore (Lui_app.flush app);
  check "popup" AnchorValue None; check "popup" PopupX None;
  check "split" ProgressValue (Some (FloatValue 0.25));
  check "split" ResizeDuration (Some (IntValue 180));
  check "split" ResizeEasing (Some (StringValue "spring"));
  check "split" ResizeOrigin (Some (FloatValue 0.2));
  check "default" ProgressValue (Some (FloatValue 0.5));
  check "default" FirstPaneWidth None; check "default" ResizeDuration (Some (IntValue 0));
  check "default" ResizeEasing None; check "default" ResizeOrigin None;
  check "no-motion" ProgressValue (Some (FloatValue 0.5));
  List.iter (fun key -> check "no-motion" key None) [ResizeDuration; ResizeEasing; ResizeOrigin];
  let unchanged sizing =
    send Cover sizing;
    let before = !operations in
    send Cover sizing;
    assert (!operations = before) in
  unchanged (Fraction 0.25);
  unchanged (First_width 246.);
  send (At (10., 20.)) (First_width 246.);
  check "popup" PopupX (Some (FloatValue 10.)); check "popup" PopupY (Some (FloatValue 20.));
  check "split" FirstPaneWidth (Some (FloatValue 246.)); check "split" ProgressValue None;
  let anchored source = Anchor {side = \`below; source; align = \`end_; offset = 8.; align_offset = 3.} in
  send (anchored Parent) (Fraction 0.6);
  check "popup" PopupX None; check "popup" PopupY None;
  check "popup" AnchorValue (Some (StringValue "below"));
  check "popup" AnchorAlignmentValue (Some (StringValue "end"));
  check "popup" AnchorOffset (Some (FloatValue 8.));
  check "popup" AnchorAlignmentOffset (Some (FloatValue 3.));
  check "popup" AnchorTarget None; check "popup" AnchorRect None;
  check "split" ProgressValue (Some (FloatValue 0.6)); check "split" FirstPaneWidth None;
  send (anchored (Target "trigger")) (Fraction 0.6);
  check "popup" AnchorTarget (Some (StringValue "trigger"));
  send (anchored (Rect {x = 1.; y = 2.; width = 30.; height = 40.})) (Fraction 0.6);
  check "popup" AnchorTarget None;
  check "popup" AnchorRect (Some (StringValue "1. 2. 30. 40."));
  send Cover (Fraction 0.6);
  List.iter (fun key -> check "popup" key None)
    [PopupX; PopupY; AnchorValue; AnchorTarget; AnchorRect; AnchorAlignmentValue;
     AnchorOffset; AnchorAlignmentOffset];
  ignore (Lui_app.dispose app);
  print_endline "exclusive"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "modes.ml"), "-o", join(dir, "modes")])
    assert.equal(run([join(dir, "modes")]).trim(), "exclusive")
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("virtual_rows owns reactive sources for each mount and borrows caller signals", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-virtual-source-test-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "--root", root, "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "virtual_source.ml"), `
let observed_sources : string list Signal.signal list ref = ref []
module Actual_elements = Lui_elements
module Lui_elements = struct
  include Actual_elements
  let virtual_rows ?scroll_key ~source ~key ~cmp ~mount () =
    observed_sources := source :: !observed_sources;
    Actual_elements.virtual_rows ?scroll_key ~source ~key ~cmp ~mount ()
end
open Lui_elements
let () =
  List.iter (fun fully_applied ->
    observed_sources := [];
    let conversions = ref 0 and borrowed = ref None in
    let project rows = incr conversions; rows in
    let backend = { Lui_protocol.backend_profile =
      Lui_protocol.profile Lui_protocol.WebOS Lui_protocol.WebHost;
      apply_batch = (fun _ -> true) } in
    let view context shown _send =
      let rows = Signal.state context.Lui_ui.ui_scheduler ["initial"] in
      borrowed := Some rows;
      let child =
        if fully_applied then
          Lui_elements.custom (fun context parent ->
            Lui_elements.mount context ?parent
              (Lui_elements.virtual_rows ~source:(reactive project (Signal.value rows))
                ~key:(fun row -> row) ~cmp:String.compare
                ~mount:(fun source -> text ~value:(reactive source) []) ()))
        else
          virtual_rows ~source:(reactive project (Signal.value rows))
            ~key:(fun row -> row) ~cmp:String.compare
            ~mount:(fun source -> text ~value:(reactive source) []) () in
      column [if_ ~test:shown (virtual_list ~height:100 ~item_extent:20. [child])] in
    let app = Lui_app.create backend true (fun _ shown -> shown) view in
    ignore (Lui_app.start app); ignore (Lui_app.flush app);
    let rows = Option.get !borrowed in
    for cycle = 1 to 20 do
      ignore (Lui_app.send app false); ignore (Lui_app.flush app);
      if not (List.for_all Signal.signal_is_disposed !observed_sources) then
        failwith "unmounted virtual_rows did not dispose its derived source";
      let before = !conversions in
      Signal.set rows ["hidden-" ^ string_of_int cycle];
      ignore (Lui_app.flush app);
      if !conversions <> before then failwith "unmounted virtual source is retained";
      ignore (Lui_app.send app true); ignore (Lui_app.flush app);
      let before = !conversions in
      Signal.set rows ["visible-" ^ string_of_int cycle];
      ignore (Lui_app.flush app);
      if !conversions - before <> 1 then failwith "virtual source derivations accumulate"
    done;
    ignore (Lui_app.dispose app);
    Signal.set rows ["borrowed survives"];
    Signal.stabilize app.Lui_app.app_scheduler;
    if Signal.sample (Signal.value rows) <> ["borrowed survives"] then
      failwith "virtual_rows disposed borrowed signal";
    Signal.dispose_signal (Signal.value rows)
  ) [false; true];
  print_endline "owned"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "virtual_source.ml"), "-o", join(dir, "virtual_source")])
    assert.equal(run([join(dir, "virtual_source")]).trim(), "owned")
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("public Lui.* facade preserves PPX reactive rewriting and Slot_style scoping", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-facade-ppx-"))
  const run = args => {
    const result = spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
    assert.equal(result.status, 0, result.stdout + result.stderr)
    return result.stdout
  }
  try {
    run(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    run(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    writeFileSync(join(dir, "facade.ml"), `
module Opened = struct
  open Lui
  let view source =
    Elements.text ~accessibility_identifier:"opened-text"
      ~value:(reactive (fun active -> if active then "open-on" else "open-off") source) []
end

module Aliased = struct
  module E = Lui.Elements
  let view source =
    E.text ~accessibility_identifier:"aliased-text"
      ~value:(reactive (fun active -> if active then "alias-on" else "alias-off") source) []
end

let () =
  let batches = ref [] in
  let backend = { Lui.Protocol.backend_profile = Lui.Protocol.generic_profile ();
    apply_batch = (fun batch -> batches := batch :: !batches; true) } in
  let ops () = List.concat_map (fun (batch : Lui.Protocol.patch_batch) -> batch.ops) (List.rev !batches) in
  let node label = List.fold_left (fun result -> function
    | Lui.Protocol.SetProp (id, Lui.Protocol.AccessibilityIdentifier, Lui.Protocol.StringValue value)
      when value = label -> id
    | _ -> result) (-1) (ops ()) in
  let property id prop = List.fold_left (fun result -> function
    | Lui.Protocol.SetProp (target, key, value) when target = id && key = prop -> Some value
    | _ -> result) None (ops ()) in
  let view _context source _send =
    Lui.Elements.column [
      Lui.Elements.text ~accessibility_identifier:"qualified-text"
        ~value:(reactive (fun active -> if active then "qual-on" else "qual-off") source) [];
      Opened.view source;
      Aliased.view source;
      Lui.Elements.button ~accessibility_identifier:"styled-btn" ~text:"Action"
        ~style:(Lui.Elements.Slot_style.merge
          (Lui.Elements.Slot_style.merge
            (Lui.Elements.Slot_style.make
              ~shadow:(reactive (fun active -> if active then "0 2px 4px black" else "none") source) ())
            (Lui.Elements.Slot_style.typography
              ~font_size:(reactive (fun active -> if active then "16px" else "12px") source) ()))
          (Lui.Elements.Slot_style.text_flow
            ~white_space:(reactive (fun active -> if active then \`nowrap else \`normal) source) ())) [];
      Lui.Elements.popover ~accessibility_identifier:"styled-popover"
        ~target:Lui.Elements.Cover
        ~style:(Lui.Elements.Slot_style.collision
          ~collision_padding:(reactive (fun active -> if active then 12. else 4.) source) ()) [];
      Lui.Ui.form_sheet ~title:"Edit" ~confirm_disabled:true
        [Lui.Ui.form_section ~title:"Identity"
          [Lui.Ui.form_row (Lui.Elements.text_field [])]];
      Lui.Ui.form_sheet ~title:"Edit" ~confirm_disabled:(reactive source)
        [Lui.Ui.form_section ~title:"Identity"
          [Lui.Elements.list_item [Lui.Elements.text_field []]]];
    ] in
  let app = Lui.App.create backend false (fun _ next -> next) view in
  assert (Lui.App.start app);
  ignore (Lui.App.flush app);
  let verify active =
    assert (property (node "qualified-text") Lui.Protocol.TextValue =
      Some (Lui.Protocol.StringValue (if active then "qual-on" else "qual-off")));
    assert (property (node "opened-text") Lui.Protocol.TextValue =
      Some (Lui.Protocol.StringValue (if active then "open-on" else "open-off")));
    assert (property (node "aliased-text") Lui.Protocol.TextValue =
      Some (Lui.Protocol.StringValue (if active then "alias-on" else "alias-off")));
    let btn = node "styled-btn" in
    assert (property btn Lui.Protocol.Shadow =
      Some (Lui.Protocol.StringValue (if active then "0 2px 4px black" else "none")));
    assert (property btn Lui.Protocol.FontSize =
      Some (Lui.Protocol.StringValue (if active then "16px" else "12px")));
    assert (property btn Lui.Protocol.WhiteSpace =
      Some (Lui.Protocol.StringValue (if active then "nowrap" else "normal")));
    assert (property (node "styled-popover") Lui.Protocol.CollisionPadding =
      Some (Lui.Protocol.FloatValue (if active then 12. else 4.)))
  in
  verify false;
  assert (Lui.App.send app true);
  ignore (Lui.App.flush app);
  verify true;
  assert (Lui.App.dispose app);
  print_endline "facade"
`)
    run(["ocamlfind", "ocamlopt", "-package", "ocaml-signal", "-linkpkg", "-ppx",
      `${join(dir, "driver")} --as-ppx`, "-I", "_build/default/src/.lui.objs/byte",
      "-I", "_build/default/src/.lui.objs/native", "_build/default/src/lui.cmxa",
      join(dir, "facade.ml"), "-o", join(dir, "facade")])
    assert.equal(run([join(dir, "facade")]).trim(), "facade")
  } finally { rmSync(dir, {recursive: true, force: true}) }
})

test("polymorphic el uniform dynamic combinators accept matching slots and reject mismatches", () => {
  const dir = mkdtempSync(join(tmpdir(), "lui-polymorphic-el-"))
  const run = args => spawnSync("opam", ["exec", "--", ...args], {cwd: root, encoding: "utf8"})
  const success = args => {
    const result = run(args)
    assert.equal(result.status, 0, result.stdout + result.stderr)
  }
  try {
    success(["dune", "build", "ppx/lui_ppx.cmxa", "src/lui.cmxa"])
    writeFileSync(join(dir, "driver.ml"), "let () = Ppxlib.Driver.standalone ()\n")
    success(["ocamlfind", "ocamlopt", "-package", "ppxlib", "-linkpkg", "-linkall",
      "_build/default/ppx/lui_ppx.cmxa", join(dir, "driver.ml"), "-o", join(dir, "driver")])
    const compileWithPpx = ["ocamlfind", "ocamlc", "-package", "ocaml-signal", "-c",
      "-ppx", `${join(dir, "driver")} --as-ppx`,
      "-I", "_build/default/src/.lui.objs/byte"]
    const compileRaw = ["ocamlfind", "ocamlc", "-package", "ocaml-signal", "-c",
      "-I", "_build/default/src/.lui.objs/byte"]

    writeFileSync(join(dir, "valid.ml"), `open Lui_elements
let probe (flag : bool Signal.signal)
    (items : string list Signal.signal)
    (label_sig : string Signal.signal) =
  let _ = toolbar ~label:"Actions" [
    button ~text:"A" [];
    if_ ~test:flag (button ~text:"B" []);
    keyed ~source:items ~key:Fun.id ~cmp:String.compare
      ~mount:(fun s -> button ~text:(reactive s) []);
    reactive (fun s -> button ~text:s []) label_sig;
  ] in
  let _ = dropdown_menu [
    menu_item ~text:"Open" [];
    if_ ~test:flag (divider []);
    keyed ~source:items ~key:Fun.id ~cmp:String.compare
      ~mount:(fun s -> menu_item ~text:(reactive s) []);
  ] in
  ()
`)
    success([...compileWithPpx, join(dir, "valid.ml")])

    for (const expression of [
      'toolbar ~label:"Bad" [column []]',
      'menu_trigger (if_ ~test:flag (dropdown_menu []))',
    ]) {
      writeFileSync(join(dir, "invalid.ml"), `open Lui_elements
let bad (flag : bool Signal.signal) = ${expression}
`)
      for (const cmd of [compileRaw, compileWithPpx]) {
        const result = run([...cmd, join(dir, "invalid.ml")])
        assert.notEqual(result.status, 0, expression)
        assert.match(result.stderr, /Error:/)
      }
    }
  } finally { rmSync(dir, {recursive: true, force: true}) }
})
