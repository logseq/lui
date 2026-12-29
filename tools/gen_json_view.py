#!/usr/bin/env python3
"""Generate src/lui_json_view.ml from src/lui_elements.mli.

The generated module renders a language-neutral view-model value
(JSON-shaped) into LUI elements — the generic layer dynamic/plugin
frontends (e.g. meng's JS plugins) target so the full cross-platform
component vocabulary is reachable without hand-mapping each
constructor. Regenerate after changing lui_elements.mli:

    python3 tools/gen_json_view.py
"""
import re
from pathlib import Path
from typing import NamedTuple

MLI = 'src/lui_elements.mli'
OUT = 'src/lui_json_view.ml'

# universal optional args shared by every element constructor; emitted
# through the parsed `sty` record
UNIVERSAL_ARG = {
    'key': 's.s_key', 'gap': 's.s_gap', 'main': 's.s_main',
    'cross': 's.s_cross', 'grow': 's.s_grow', 'columns': 's.s_columns',
    'padding': 's.s_pad', 'padding_horizontal': 's.s_pad_h',
    'padding_vertical': 's.s_pad_v',
    'margin': 's.s_margin', 'margin_horizontal': 's.s_margin_h',
    'margin_vertical': 's.s_margin_v', 'margin_top': 's.s_margin_top',
    'margin_right': 's.s_margin_right',
    'margin_bottom': 's.s_margin_bottom',
    'margin_left': 's.s_margin_left',
    'background': 's.s_bg',
    'foreground': 's.s_fg', 'border_color': 's.s_border_color',
    'border_width': 's.s_border_width', 'corner_radius': 's.s_radius',
    'width': 's.s_width', 'height': 's.s_height',
    'min_width': 's.s_min_width', 'max_width': 's.s_max_width',
    'min_height': 's.s_min_height', 'max_height': 's.s_max_height',
    'container_relative_frame':
        '(frame_axes_opt (v_str props "container-relative-frame"))',
    'container_relative_frame_inset':
        '(v_int props "container-relative-frame-inset")',
    'accessibility_identifier': '(v_str props "accessibility-identifier")',
    'style_class': 's.s_class',
    'on_appear': '(ev "appear" emit props)',
}

EVENT_NAME = {
    'on_press': 'press', 'on_long_press': 'long-press',
    'on_double_press': 'double-press', 'on_toggle': 'toggle',
    'on_input': 'input', 'on_submit': 'submit', 'on_navigate': 'navigate', 'on_change': 'change',
    'on_dismiss': 'dismiss', 'on_resize': 'resize', 'on_appear': 'appear',
}

# Native-only arguments and props without a JSON decoder. Unknown types
# outside this list must fail generation instead of silently dropping props.
SKIP_ARGS = {
    'data_attrs', 'pointer_capture', 'refresh_completion', 'truncate',
    'indeterminate', 'selection_anchor', 'selection_head',
}
SKIP_BY_ELEMENT = {
    'drawer': {'transition', 'accessibility_label'},
    'dialog': {'transition'},
    'sheet': {'transition'},
    # These are decoded by slot_style_text.
    'text': {'font_size', 'font_weight', 'line_height', 'letter_spacing',
             'font_family', 'font_style', 'text_decoration', 'white_space',
             'text_overflow', 'overflow'},
}
SKIP_ARG_TYPES = {
    '(string * Lui_ui.theme_token_value) list',  # tokens: theme pairs
    '(string * string) list',  # data_attrs: DOM-attribute pairs
    'Lui_ui.theme_mode', 'Lui_virtual.owner', 'Lui_virtual.source',
    'text_role', 'row_tag', 'list_container_tag', 'phrasing_tag',
    'heading_tag', 'paragraph_tag', 'label_tag',
    'display', 'element_tag', 'file_picker_source',
    'file_picker_token', 'float * float', 'image_fit',
    'image_loading', 'input_kind', 'link_target', 'list_marker',
    'list_style', 'popover_role',
    'referrer_policy', 'scroll_anchor', 'separator_visibility',
    'swipe_action_el list', 'swipe_edge', 't',
}

# Avoid registering events the protocol cannot emit for a given kind.
DEAD_EVENTS = {
    'tree': {
        'on_press', 'on_change', 'on_toggle', 'on_press_detail',
        'on_pointer_down', 'on_pointer_up', 'on_context_menu',
    },
    'toggle_button': {'on_press'},
    'select': {'on_input', 'on_submit'},
    'dropdown_menu': {'on_press', 'on_input', 'on_submit'},
    'menu_item': {'on_input', 'on_submit', 'on_dismiss'},
    'list_item': {'on_input'},
}

ENUM_DECODER = {
    'flex_wrap': 'flex_wrap_opt',
    'font_style': 'font_style_opt', 'white_space': 'white_space_opt',
    'text_overflow': 'text_overflow_opt', 'overflow': 'overflow_opt',
    'sheet_sizing': 'sheet_sizing_opt', 'toolbar_placement': 'toolbar_placement_opt',
    'cursor': 'cursor_opt', 'user_select': 'user_select_opt',
    'variant': 'variant_opt', 'control_size': 'control_size_opt',
    'cell_size': 'cell_size_opt', 'main_alignment': 'main_opt',
    'cross_alignment': 'cross_opt', 'text_alignment': 'text_align_opt',
    'orientation': 'orientation_opt', 'icon_placement': 'icon_placement_opt',
    'anchor': 'anchor_opt', 'anchor_alignment': 'anchor_align_opt',
    'frame_axes': 'frame_axes_opt', 'resize_easing': 'resize_easing_opt',
    'role': 'role_opt', 'alignment': 'alignment_opt',
}


def parse_signature(body):
    """Split only top-level arrows, keeping callback and variant types intact."""
    parts = []
    brackets = []
    start = index = 0
    while index < len(body):
        char = body[index]
        if char in '([{':
            brackets.append(char)
        elif char in ')]}':
            if not brackets or brackets.pop() != dict(zip(')]}', '([{'))[char]:
                raise ValueError('unbalanced argument type')
        elif not brackets and body.startswith('->', index):
            parts.append(body[start:index])
            index += 2
            start = index
            continue
        index += 1
    if brackets:
        raise ValueError('unbalanced argument type')
    parts.append(body[start:])
    *params, result = [' '.join(part.split()) for part in parts]
    labels, positional = [], []
    for param in params:
        match = re.fullmatch(r'(\??)(\w+)\s*:\s*(.+)', param)
        if match:
            optional, name, typ = match.groups()
            labels.append((name, typ, bool(optional)))
        else:
            positional.append(param)
    return labels, positional, result


def base_name(name):
    # Restricted variants share their public kind and argument semantics.
    aliases = {
        'dropdown_menu_item': 'menu_item', 'dropdown_menu_trigger': 'menu_trigger',
        'dropdown_menu_submenu': 'submenu', 'dropdown_menu_separator': 'separator',
        'dropdown_menu_divider': 'divider', 'list_section_item': 'list_item',
    }
    return aliases.get(name, re.sub(r'^(toolbar|tree)_', '', name))


def kind_of(name):
    n = name[:-1] if name.endswith('_') else name
    return n.replace('_', '-')


def decode_arg(name, typ, element):
    """An OCaml option expression, or None for a non-wire argument."""
    if (name in DEAD_EVENTS.get(element, ()) or name in SKIP_BY_ELEMENT.get(element, ())
            or name in SKIP_ARGS or typ in SKIP_ARG_TYPES or 'Signal.signal' in typ):
        return None
    if name in UNIVERSAL_ARG:
        return UNIVERSAL_ARG[name]
    j = name.replace('_', '-')
    if name == 'title' and element in ('sheet', 'accordion'):
        j = 'text'
    if typ == 'heading_level':
        return '(heading_level_opt (v_int props "level"))'
    if typ in ('split_sizing', 'split_motion'):
        return f'({typ}_prop props)'
    if typ == 'dropdown_target':
        return '(dropdown_target_prop props)'
    if name == 'anchor_rect':
        return '(anchor_rect_prop props)'
    layout_decoder = {'Layout.columns': 'parse_columns', 'Layout.track list': 'parse_tracks',
                      'Layout.rule list': 'parse_query'}.get(typ)
    if layout_decoder:
        return f'(layout_prop props "{j}" Lui_layout_spec.{layout_decoder})'
    if typ == 'string':
        return f'(v_str props "{j}")'
    if typ == 'int':
        return f'(v_int props "{j}")'
    if typ == 'float':
        return f'(v_float props "{j}")'
    if typ == 'bool':
        return f'(v_bool props "{j}")'
    if typ == 'icon':
        return f'(icon_prop props "{j}")'
    if typ in ENUM_DECODER:
        return f'({ENUM_DECODER[typ]} (v_str props "{j}"))'
    if name.startswith('on_') and typ.endswith('-> unit)'):
        ev = EVENT_NAME.get(name)
        decoder = {
            'on_input': 'ev_input', 'on_toggle': 'ev_toggle',
            'on_navigate': 'ev_navigate', 'on_resize': 'ev_value',
        }.get(name, 'ev')
        if name == 'on_change' and element == 'slider':
            decoder = 'ev_value'
        return f'({decoder} "{ev}" emit props)' if ev else None
    if typ == 'input_group_actions_el':
        return '(actions_of ~emit child_nodes)'
    raise SystemExit(f'unhandled arg type: {element}.{name} : {typ}')


def extra_arg(name, typ, element=None, optional=True):
    """Apply the decoder using the constructor's labeled argument convention."""
    if element == 'button' and name in ('style', 'text', 'icon', 'size', 'label'):
        # The button overload below handles both required text and icon-only buttons.
        return None
    if typ == 'popover_target':
        return '~target:(popover_target_prop props)'
    if typ == 'Slot_style.base Slot_style.t':
        return '~style:(slot_style_base props)'
    if typ == 'Slot_style.typography_caps Slot_style.t':
        return '~style:(slot_style_typography props)'
    if typ == 'Slot_style.text_caps Slot_style.t':
        return '~style:(slot_style_text props)'
    if typ == 'Slot_style.surface_caps Slot_style.t':
        return '~style:(slot_style_surface props)'
    expr = decode_arg(name, typ, element)
    if optional:
        return f'?{name}:{expr}' if expr else None
    if not expr:
        raise ValueError(f'no required decoder for {element}.{name}: {typ}')
    return f'~{name}:(required "{element}.{name}" {expr})'


BUTTON = '''let make = match v_str props "text" with
        | Some text ->
            E.{prefix}button ~text ?text_signal:None
              ?icon:(icon_prop props "icon") ?label:(v_str props "label")
              ?size:(button_size_opt (v_str props "size"))
        | None ->
            E.{prefix}icon_button ~icon:(required "icon_button.icon" (icon_prop props "icon"))
              ~label:(required "icon_button.label" (v_str props "label"))
              ?size:(control_size_opt (v_str props "size")) in
      make ~style:(slot_style_text props)'''


def constructor(name, args, kids):
    element = base_name(name)
    call = (BUTTON.format(prefix=name[:-len('button')])
            if element == 'button' else f'E.{name}')
    layout, parts = [], []
    for key, typ, optional in args:
        if (element, key) == ('edge_inset', 'edge'):
            continue  # This required label has a wire default below.
        frag = extra_arg(key, typ, element, optional)
        if frag:
            if key in ('flex_basis', 'flex_layout', 'container_query', 'shrink',
                       'flex_wrap', 'grid_template_columns', 'grid_template_rows'):
                layout.append(frag)
            else:
                parts.append(frag)
    if element == 'edge_inset':
        parts.append('~edge:(match edge_opt (v_str props "edge")'
                     ' with Some e -> e | None -> `top)')
    if parts:
        layout.append(' '.join(parts))
    return '\n      '.join([call, *layout]) + ' ' + kids


def children(name, positional):
    # Only component child slots can be built from JSON. Combinators such as
    # virtual_rows take OCaml callbacks and unit, even though they return t.
    if positional == ['nothing list']:
        return '[]'
    if positional == ['t list']:
        return '(List.map (element ~emit) child_nodes)'
    if len(positional) == 1 and re.fullmatch(r'\w+_el list', positional[0]):
        return f'(list_{positional[0].split()[0]} ~emit child_nodes)'
    if positional == ['t', 't'] and name in ('split', 'drawer'):
        return '(child_at ~emit child_nodes 0) (child_at ~emit child_nodes 1)'
    if positional == ['t'] and name in ('input_group', 'themed'):
        return '(body_child ~emit child_nodes)'
    if positional == ['dropdown_menu_el'] and base_name(name) == 'menu_trigger':
        return '(single_dropdown_menu ~emit child_nodes)'
    return None


class Builder(NamedTuple):
    name: str
    kind: str
    call: str
    param: str


def main():
    mli = re.sub(r'\(\*.*?\*\)', '', Path(MLI).read_text(), flags=re.S)
    blocks = re.findall(r'^val (\w+)\s*:\s*(.*?)(?=^(?:val |type |module |exception )|\Z)',
                        mli, re.S | re.M)
    normal, restricted = {}, {}
    for name, body in blocks:
        # Buttons select their overload from "text". Paint operations and
        # toast close actions have no view-model representation.
        if name in ('icon_button', 'toolbar_icon_button', 'paint', 'toast_content'):
            continue
        args, positional, result = parse_signature(body)
        # The polymorphic decorator preserves the type of its body child.
        if name == 'themed' and positional == [result] and result == "'kind el":
            positional, result = ['t'], 't'
        kids = children(name, positional)
        if kids is None:
            continue
        kind = kind_of(base_name(name))
        if name == 'dropdown_menu':
            normal[kind] = 'E.dropdown_menu_view (build_dropdown_menu ~emit props child_nodes)'
            result = 'dropdown_menu_el'
        if result == 't' or re.fullmatch(r'\[<\s*`general(?:\s*\|\s*`\w+)*\s*\] el', result):
            normal[kind] = constructor(name, args, kids)
        elif re.fullmatch(r'\w+_el', result):
            param = '_child_nodes' if kids == '[]' else 'child_nodes'
            builder = Builder(name, kind, constructor(name, args, kids), param)
            restricted.setdefault(result, []).append(builder)

    out = [HEADER, CORE, STYLE, RESPONSIVE]
    out.append(
        'let rec element ~emit (node : value) : E.t =\n'
        '  match node with\n'
        '  | Obj fields -> (\n'
        '    let props = props_of fields in\n'
        '    let child_nodes =\n'
        '      match List.assoc_opt "children" fields with\n'
        '      | Some (Arr l) -> l\n'
        '      | _ -> []\n'
        '    in\n'
        '    let s = sty_of props in\n'
        '    let span = match v_int props "grid-column-span", v_int props "grid-row-span" with\n'
        '      | None, None -> Fun.id\n'
        '      | columns, rows -> E.grid_span ?columns ?rows in\n'
        '    responsive_props props @@ span (match kind_of_node fields with\n')

    for kind, call in normal.items():
        out.append(f'    | "{kind}" ->\n      {call}\n')
    # Dedicated child kinds have no top-level equivalent. Shared kinds
    # (e.g. "button" inside a toolbar) dispatch according to their parent.
    dedicated, shared = {}, {}
    for result, variants in restricted.items():
        if len(variants) == 1 and variants[0].kind not in normal:
            dedicated[result] = variants
        else:
            shared[result] = variants
        for builder in variants:
            kind = builder.kind
            if kind not in normal:
                out.append(f'    | "{kind}" ->\n'
                           f'      placeholder "{kind} only inside its parent container"\n')
    out.append('''    | other -> placeholder ("unsupported component: " ^ other)))
  | _ -> placeholder "view-model node must be an object"

(* first/second child for split & drawer (t -> t -> t) *)
and child_at ~emit nodes i =
  match List.nth_opt nodes i with
  | Some c -> element ~emit c
  | None -> placeholder "missing child"

(* input-group body: first child that isn't the actions group *)
and body_child ~emit nodes =
  match
    List.find_opt
      (fun c ->
         match c with
         | Obj f -> kind_of_node f <> "input-group-actions"
         | _ -> true)
      nodes
  with
  | Some c -> element ~emit c
  | None -> placeholder "input-group needs a child"

and actions_of ~emit nodes : E.input_group_actions_el option =
  match
    List.find_opt
      (fun c ->
         match c with
         | Obj f -> kind_of_node f = "input-group-actions"
         | _ -> false)
      nodes
  with
  | Some (Obj f) ->
    let kids =
      match List.assoc_opt "children" f with Some (Arr l) -> l | _ -> []
    in
    Some (build_input_group_actions ~emit (props_of f) kids)
  | _ -> None

''')

    for el_type, variants in dedicated.items():
        child = variants[0]
        out.append(f'''and list_{el_type} ~emit (nodes : value list) : E.{el_type} list =
  List.filter_map
    (fun c ->
       match c with
       | Obj f when kind_of_node f = "{child.kind}" ->
         Some
           (build_{child.name} ~emit (props_of f)
              (match List.assoc_opt "children" f with
               | Some (Arr l) -> l
               | _ -> []))
       | _ -> None)
    nodes

''')

    for result, variants in [*dedicated.items(), *shared.items()]:
        for name, _, call, param in variants:
            out.append(f'and build_{name} ~emit props {param} : E.{result} =\n'
                       '  let s = sty_of props in\n')
            # Dropdown menus can be standalone or nested. Each caller decorates once.
            if name != 'dropdown_menu':
                out.append('  responsive_props props @@\n')
            out.append(f'  {call}\n' if result in dedicated else f'{call}\n\n')

    for result, variants in shared.items():
        if result == 'dropdown_menu_el':
            continue  # A trigger takes one menu, never a list.
        out.append(f"""and list_{result} ~emit nodes : E.{result} list =
  List.filter_map (function
    | Obj fields ->
      let props = props_of fields in
      let child_nodes = match get fields "children" with Some (Arr nodes) -> nodes | _ -> [] in
      (match kind_of_node fields with
""")
        for child in variants:
            out.append(f'      | "{child.kind}" -> Some (build_{child.name} ~emit props child_nodes)\n')
        out.append('      | _ -> None)\n    | _ -> None) nodes\n\n')

    out.append(TRAILER)
    Path(OUT).write_text(''.join(out))
    print(f'wrote {OUT}: {len(normal)} top-level kinds, '
          f'{sum(map(len, restricted.values()))} restricted kinds')


HEADER = '''(* GENERATED by tools/gen_json_view.py — regenerate, don't edit.
   Renders a language-neutral view-model (JSON-shaped [value]) into LUI
   elements: the generic layer plugin/remote frontends target so the
   full cross-platform component vocabulary is reachable without
   hand-mapping each constructor.

   View-model node shape:
     { "kind": "card", ...props, "children": [ ...nodes ] }
   Kind names are the constructor names with [-] for [_]
   ([switch_] is ["switch"]). *)

module E = Lui_elements
module P = Lui_protocol

type value =
  | Null
  | Bool of bool
  | Num of float
  | Str of string
  | Arr of value list
  | Obj of (string * value) list

type node = value

type event_sink =
  id:string -> kind:string -> fields:(string * value) list -> unit
'''

CORE = r'''
(* ---------- value accessors ---------- *)

let get props n = List.assoc_opt n props
let v_str p n = match get p n with Some (Str s) -> Some s | _ -> None
let v_int p n =
  match get p n with
  | Some (Num f) -> Some (int_of_float (Float.round f))
  | _ -> None
let v_float p n = match get p n with Some (Num f) -> Some f | _ -> None
let v_bool p n = match get p n with Some (Bool b) -> Some b | _ -> None

let anchor_rect_prop props =
  match get props "anchor-rect" with
  | None -> None
  | Some (Str value) ->
      (match P.anchor_rect_of_string value with
       | Some rect -> Some rect
       | None -> invalid_arg "Invalid popover anchor rectangle")
  | Some _ -> invalid_arg "Invalid popover anchor rectangle"

let kind_of_node fields =
  match List.assoc_opt "kind" fields with Some (Str k) -> k | _ -> ""

let props_of fields =
  List.filter (fun (n, _) -> n <> "kind" && n <> "children") fields

(* ---------- enum decoders (unknown -> None, never raise) ---------- *)

let diagnostic message = Printf.eprintf "LUI JSON view: %s\n%!" message

let unknown_enum property value =
  diagnostic
    (Printf.sprintf "property=%s reason=unknown-enum value=%S fallback=none"
       property value);
  None

let layout_prop props name parse =
  match v_str props name with
  | None -> None
  | Some value ->
    match parse value with
    | Some _ as spec -> spec
    | None -> unknown_enum name value

let flex_wrap_opt = function
  | Some "wrap" -> Some `wrap | Some "nowrap" -> Some `nowrap
  | None -> None
  | Some value -> unknown_enum "flex-wrap" value

let cursor_opt = function
  | Some "default" -> Some `default | Some "pointer" -> Some `pointer
  | Some "text" -> Some `text | None -> None
  | Some value -> unknown_enum "cursor" value

let user_select_opt = function
  | Some "none" -> Some `none | Some "text" -> Some `text | None -> None
  | Some value -> unknown_enum "user-select" value

let variant_opt = function
  | Some "primary" -> Some `primary
  | Some "secondary" -> Some `secondary
  | Some "outline" -> Some `outline
  | Some "ghost" -> Some `ghost
  | Some "destructive" -> Some `destructive
  | Some "default" -> Some `default
  | None -> None
  | Some value -> unknown_enum "variant" value

let button_size_opt = function
  | Some "sm" -> Some `sm
  | Some "lg" -> Some `lg
  | Some "default" -> Some `default
  | None -> None
  | Some value -> unknown_enum "size" value

let control_size_opt = function
  | Some "sm" -> Some `sm
  | Some "lg" -> Some `lg
  | Some "icon" -> Some `icon
  | Some "default" -> Some `default
  | None -> None
  | Some value -> unknown_enum "size" value

let cell_size_opt = function
  | Some "heading" -> Some `heading
  | Some "display" -> Some `display
  | other -> (control_size_opt other :> E.cell_size option)

let main_opt = function
  | Some "center" -> Some `center
  | Some ("end" | "end_") -> Some `end_
  | Some ("space-between" | "space_between") -> Some `space_between
  | Some "start" -> Some `start
  | None -> None
  | Some value -> unknown_enum "main" value

let cross_opt = function
  | Some "stretch" -> Some `stretch
  | Some "start" -> Some `start
  | Some "center" -> Some `center
  | Some ("end" | "end_") -> Some `end_
  | None -> None
  | Some value -> unknown_enum "cross" value

let text_align_opt = function
  | Some "center" -> Some `center
  | Some ("end" | "end_") -> Some `end_
  | Some "start" -> Some `start
  | None -> None
  | Some value -> unknown_enum "text-alignment" value

let orientation_opt = function
  | Some "vertical" -> Some `vertical
  | Some "horizontal" -> Some `horizontal
  | None -> None
  | Some value -> unknown_enum "orientation" value

let icon_placement_opt = function
  | Some "trailing" -> Some `trailing
  | Some "top" -> Some `top
  | Some "leading" -> Some `leading
  | None -> None
  | Some value -> unknown_enum "icon-placement" value

let anchor_opt = function
  | Some "above" -> Some `above
  | Some "below" -> Some `below
  | Some "left" -> Some `left
  | Some "right" -> Some `right
  | None -> None
  | Some value -> unknown_enum "anchor" value

let anchor_align_opt = function
  | Some "start" -> Some `start
  | Some "center" -> Some `center
  | Some ("end" | "end_") -> Some `end_
  | Some "stretch" -> Some `stretch
  | None -> None
  | Some value -> unknown_enum "anchor-alignment" value

let frame_axes_opt = function
  | Some "horizontal" -> Some `horizontal
  | Some "vertical" -> Some `vertical
  | Some "both" -> Some `both
  | Some "min-horizontal" -> Some `min_horizontal
  | Some "min-vertical" -> Some `min_vertical
  | Some "min-both" -> Some `min_both
  | None -> None
  | Some value -> unknown_enum "container-relative-frame" value

let resize_easing_opt = function
  | Some "linear" -> Some `linear
  | Some "standard" -> Some `standard
  | Some "emphasized" -> Some `emphasized
  | Some "spring" -> Some `spring
  | None -> None
  | Some value -> unknown_enum "resize-easing" value

let role_opt = function
  | Some "treeitem" -> Some `treeitem
  | Some "navigation" -> Some `navigation
  | Some "navigation-heading" -> Some `navigation_heading
  | None -> None
  | Some value -> unknown_enum "role" value

let edge_opt = function
  | Some "top" -> Some `top
  | Some "bottom" -> Some `bottom
  | Some "leading" -> Some `leading
  | Some "trailing" -> Some `trailing
  | None -> None
  | Some value -> unknown_enum "edge" value

let alignment_opt = function
  | Some "top-leading" -> Some `top_leading
  | Some "top" -> Some `top
  | Some "top-trailing" -> Some `top_trailing
  | Some "leading" -> Some `leading
  | Some "center" -> Some `center
  | Some "trailing" -> Some `trailing
  | Some "bottom-leading" -> Some `bottom_leading
  | Some "bottom" -> Some `bottom
  | Some "bottom-trailing" -> Some `bottom_trailing
  | None -> None
  | Some value -> unknown_enum "alignment" value

(* schema icon names; unknown -> `app (host-registered icon) *)
let icon_of_string = function
  | "alert" -> Some `alert
  | "archive" -> Some `archive
  | "arrow-down" -> Some `arrow_down
  | "arrow-right" -> Some `arrow_right
  | "arrow-up" -> Some `arrow_up
  | "check" -> Some `check
  | "check-circle" -> Some `check_circle
  | "chevron-down" -> Some `chevron_down
  | "chevron-left" -> Some `chevron_left
  | "chevron-right" -> Some `chevron_right
  | "chevron-up" -> Some `chevron_up
  | "circle-dot" -> Some `circle_dot
  | "clock" -> Some `clock
  | "copy" -> Some `copy
  | "download" -> Some `download
  | "edit" -> Some `edit
  | "ellipsis" -> Some `ellipsis
  | "external-link" -> Some `external_link
  | "eye" -> Some `eye
  | "file-text" -> Some `file_text
  | "folder" -> Some `folder
  | "folder-open" -> Some `folder_open
  | "git-branch" -> Some `git_branch
  | "git-merge" -> Some `git_merge
  | "git-pull-request" -> Some `git_pull_request
  | "info" -> Some `info
  | "menu" -> Some `menu
  | "mic" -> Some `mic
  | "moon" -> Some `moon
  | "music" -> Some `music
  | "panel-left" -> Some `panel_left
  | "panel-right" -> Some `panel_right
  | "pause" -> Some `pause
  | "play" -> Some `play
  | "plus" -> Some `plus
  | "refresh-cw" -> Some `refresh_cw
  | "repeat" -> Some `repeat
  | "save" -> Some `save
  | "search" -> Some `search
  | "send" -> Some `send
  | "settings" -> Some `settings
  | "shuffle" -> Some `shuffle
  | "skip-back" -> Some `skip_back
  | "skip-forward" -> Some `skip_forward
  | "sun" -> Some `sun
  | "terminal" -> Some `terminal
  | "trash" -> Some `trash
  | "volume" -> Some `volume
  | "wrench" -> Some `wrench
  | "x" -> Some `x
  | "x-circle" -> Some `x_circle
  | _ -> None

let icon_prop props name : E.icon option =
  match v_str props name with
  | Some n ->
    if String.length n > 4 && String.sub n 0 4 = "app:" then
      (* already host-namespaced on the wire *)
      Some (`app (String.sub n 4 (String.length n - 4)))
    else
      (match icon_of_string n with
       | Some _ as i -> i
       | None -> Some (`app n))
  | None -> None

(* ---------- universal style props ---------- *)

type sty = {
  s_key : string option;
  s_gap : int option;
  s_main : E.main_alignment option;
  s_cross : E.cross_alignment option;
  s_grow : float option;
  s_columns : int option;
  s_pad : int option;
  s_pad_h : int option;
  s_pad_v : int option;
  s_margin : int option;
  s_margin_h : int option;
  s_margin_v : int option;
  s_margin_top : int option;
  s_margin_right : int option;
  s_margin_bottom : int option;
  s_margin_left : int option;
  s_bg : string option;
  s_fg : string option;
  s_border_color : string option;
  s_border_width : int option;
  s_radius : int option;
  s_width : int option;
  s_height : int option;
  s_min_width : int option;
  s_max_width : int option;
  s_min_height : int option;
  s_max_height : int option;
  s_class : string option;
}

let sty_of p =
  {
    s_key = v_str p "key";
    s_gap = v_int p "gap";
    s_main = main_opt (v_str p "main");
    s_cross = cross_opt (v_str p "cross");
    s_grow = v_float p "grow";
    s_columns = v_int p "columns";
    s_pad = v_int p "padding";
    s_pad_h = v_int p "padding-horizontal";
    s_pad_v = v_int p "padding-vertical";
    s_margin = v_int p "margin";
    s_margin_h = v_int p "margin-horizontal";
    s_margin_v = v_int p "margin-vertical";
    s_margin_top = v_int p "margin-top";
    s_margin_right = v_int p "margin-right";
    s_margin_bottom = v_int p "margin-bottom";
    s_margin_left = v_int p "margin-left";
    s_bg = v_str p "background";
    s_fg = v_str p "foreground";
    s_border_color = v_str p "border-color";
    s_border_width = v_int p "border-width";
    s_radius = v_int p "corner-radius";
    s_width = v_int p "width";
    s_height = v_int p "height";
    s_min_width = v_int p "min-width";
    s_max_width = v_int p "max-width";
    s_min_height = v_int p "min-height";
    s_max_height = v_int p "max-height";
    s_class = v_str p "style-class";
  }

(* ---------- events ---------- *)

(* every interaction routes through the node's "id" prop to the event
   sink; the runtime event's payload is decoded into fields *)
let ev_payload fields name (emit : event_sink) props =
  match v_str props "id" with
  | Some id ->
    Some (fun payload -> emit ~id ~kind:name ~fields:(fields payload))
  | None -> None

let ev name emit props = ev_payload (fun () -> []) name emit props
let ev_input name emit props =
  ev_payload (fun text -> [ ("text", Str text) ]) name emit props
let ev_toggle name emit props =
  ev_payload (fun checked -> [ ("checked", Bool checked) ]) name emit props
let ev_value name emit props =
  ev_payload (fun value -> [ ("value", Num value) ]) name emit props
let ev_navigate name emit props =
  ev_payload (function
    | E.Previous -> [ ("direction", Str "previous") ]
    | E.Next -> [ ("direction", Str "next") ]
    | E.Key { key; shift } -> [ ("key", Str key); ("shift", Bool shift) ])
    name emit props

let font_style_opt = function
  | Some "normal" -> Some `normal
  | Some "italic" -> Some `italic
  | Some "oblique" -> Some `oblique
  | None -> None
  | Some value -> unknown_enum "font-style" value

let white_space_opt = function
  | Some "normal" -> Some `normal
  | Some "nowrap" -> Some `nowrap
  | Some "pre-wrap" -> Some `pre_wrap
  | Some "pre-line" -> Some `pre_line
  | None -> None
  | Some value -> unknown_enum "white-space" value

let text_overflow_opt = function
  | Some "clip" -> Some `clip
  | Some "ellipsis" -> Some `ellipsis
  | None -> None
  | Some value -> unknown_enum "text-overflow" value

let overflow_opt = function
  | Some "visible" -> Some `visible
  | Some "hidden" -> Some `hidden
  | Some "auto" -> Some `auto
  | None -> None
  | Some value -> unknown_enum "overflow" value

let sheet_sizing_opt = function
  | Some "form" -> Some `form
  | Some "fitted" -> Some `fitted
  | Some "page" -> Some `page
  | None -> None
  | Some value -> unknown_enum "sizing" value

let toolbar_placement_opt = function
  | Some "automatic" -> Some `automatic
  | Some "bottom" -> Some `bottom
  | Some "navigation" -> Some `navigation
  | Some "principal" -> Some `principal
  | Some "primary-action" -> Some `primary_action
  | Some "secondary-action" -> Some `secondary_action
  | Some "status" -> Some `status
  | Some "confirmation-action" -> Some `confirmation_action
  | Some "cancellation-action" -> Some `cancellation_action
  | Some "destructive-action" -> Some `destructive_action
  | Some "top-bar-leading" -> Some `top_bar_leading
  | Some "top-bar-trailing" -> Some `top_bar_trailing
  | None -> None
  | Some value -> unknown_enum "placement" value

let heading_level_opt = function
  | Some 1 -> Some `h1 | Some 2 -> Some `h2 | Some 3 -> Some `h3
  | Some 4 -> Some `h4 | Some 5 -> Some `h5 | Some 6 -> Some `h6
  | None -> None
  | Some value -> unknown_enum "level" (string_of_int value)

let popover_target_prop props =
  let target = v_str props "anchor-target" in
  let has_rect = get props "anchor-rect" <> None in
  let x = v_float props "x" and y = v_float props "y" in
  match anchor_opt (v_str props "anchor") with
  | Some side ->
      if x <> None || y <> None then diagnostic "anchor wins over point positioning";
      let source = match target with
        | Some name ->
            if has_rect then diagnostic "anchor-target wins over anchor-rect";
            E.Target name
        | None ->
            match anchor_rect_prop props with
            | None -> E.Parent
            | Some (x, y, width, height) -> E.Rect {x; y; width; height} in
      E.Anchor {side; source;
        align = Option.value (anchor_align_opt (v_str props "anchor-alignment")) ~default:`start;
        offset = Option.value (v_float props "anchor-offset") ~default:0.;
        align_offset = Option.value (v_float props "anchor-alignment-offset") ~default:0.}
  | None ->
      if target <> None || has_rect then diagnostic "ignoring anchor source without an anchor side";
      match x, y with
      | Some x, Some y -> E.At (x, y)
      | None, None -> E.Cover
      | _ -> diagnostic "incomplete point positioning falls back to Cover"; E.Cover

let dropdown_target_prop props =
  let x = v_float props "x" and y = v_float props "y" in
  match anchor_opt (v_str props "anchor") with
  | Some side ->
      if x <> None || y <> None then diagnostic "anchor wins over point positioning";
      Some (E.Menu_anchor {
        side;
        align = Option.value (anchor_align_opt (v_str props "anchor-alignment")) ~default:`start;
        offset = Option.value (v_float props "anchor-offset") ~default:0. })
  | None ->
      match x, y with
      | Some x, Some y -> Some (E.Menu_at (x, y))
      | None, None -> None
      | _ -> diagnostic "incomplete point positioning falls back to Menu_default"; None

let split_sizing_prop props =
  match v_float props "first-width", v_float props "value" with
  | Some width, value ->
      if value <> None then diagnostic "first-width wins over fractional split value";
      Some (E.First_width width)
  | None, Some value -> Some (E.Fraction value)
  | None, None -> None

let split_motion_prop props =
  match v_int props "resize-duration", resize_easing_opt (v_str props "resize-easing"),
    v_float props "resize-origin" with
  | None, None, None -> None
  | duration, easing, origin -> Some E.{
      duration_ms = Option.value duration ~default:0;
      easing = Option.value easing ~default:`standard; origin }

(* visible fallback for bad kinds — never blank *)
let placeholder msg = E.text ~value:("(" ^ msg ^ ")") []
let required name = function
  | Some value -> value
  | None -> invalid_arg ("Lui_json_view: missing " ^ name)
(* ---------- element dispatch ---------- *)

'''

TRAILER = '''and list_context_menu_item_el ~emit nodes : E.context_menu_item_el list =
  List.filter_map (function
    | Obj fields when kind_of_node fields = "menu-item" ->
      let props = props_of fields in
      Some (responsive_props props @@ E.context_menu_item ?text:(v_str props "text") ?icon:(icon_prop props "icon")
        ?foreground:(v_str props "foreground") ?variant:(variant_opt (v_str props "variant"))
        ?selected:(v_bool props "selected") ?checked:(v_bool props "checked")
        ?disabled:(v_bool props "disabled") ?accessibility_identifier:(v_str props "accessibility-identifier")
        ~on_press:(required "context-menu-item.on_press" (ev "press" emit props)) ())
    | Obj fields when List.mem (kind_of_node fields) ["divider"; "separator"] ->
      Some (responsive_props (props_of fields) (E.context_menu_separator ()))
    | _ -> None) nodes

and single_dropdown_menu ~emit = function
  | [Obj fields] when kind_of_node fields = "dropdown-menu" ->
    let props = props_of fields in
    responsive_props props @@ build_dropdown_menu ~emit props
      (match get fields "children" with Some (Arr nodes) -> nodes | _ -> [])
  | _ -> invalid_arg "menu-trigger requires one dropdown-menu child"

(* ---------- public API ---------- *)

let render ~(on_event : event_sink) (node : value) : E.t =
  element ~emit:on_event node
'''


STYLE = r'''let slot_style_base props : E.Slot_style.base E.Slot_style.t =
  E.Slot_style.make
    ?overflow:(overflow_opt (v_str props "overflow"))
    ?hover_background:(v_str props "hover-background")
    ?hover_foreground:(v_str props "hover-foreground")
    ?focus_within_background:(v_str props "focus-within-background")
    ?focus_within_border:(v_str props "focus-within-border")
    ?focus_shadow:(v_str props "focus-shadow")
    ?shadow:(v_str props "shadow")
    ?cursor:(cursor_opt (v_str props "cursor"))
    ?disabled_opacity:(v_float props "disabled-opacity")
    ?pressed_opacity:(v_float props "pressed-opacity")
    ?hover_opacity:(v_float props "hover-opacity")
    ?max_height_viewport:(v_float props "max-height-viewport")
    ()

let slot_style_typography props : E.Slot_style.typography_caps E.Slot_style.t =
  E.Slot_style.merge
    (slot_style_base props :> E.Slot_style.typography_caps E.Slot_style.t)
    (E.Slot_style.typography
       ?font_size:(v_str props "font-size")
       ?font_weight:(v_int props "font-weight")
       ?font_family:(v_str props "font-family")
       ?font_style:(font_style_opt (v_str props "font-style"))
       ?line_height:(v_str props "line-height")
       ?letter_spacing:(v_float props "letter-spacing")
       ?text_decoration:(v_str props "text-decoration")
       ?user_select:(user_select_opt (v_str props "user-select"))
       ())

let slot_style_text props : E.Slot_style.text_caps E.Slot_style.t =
  E.Slot_style.merge
    (slot_style_typography props :> E.Slot_style.text_caps E.Slot_style.t)
    (E.Slot_style.text_flow
       ?white_space:(white_space_opt (v_str props "white-space"))
       ?text_overflow:(text_overflow_opt (v_str props "text-overflow"))
       ())

let slot_style_surface props : E.Slot_style.surface_caps E.Slot_style.t =
  E.Slot_style.merge
    (slot_style_typography props :> E.Slot_style.surface_caps E.Slot_style.t)
    (E.Slot_style.collision
       ?collision_padding:(v_float props "collision-padding")
       ())

'''

RESPONSIVE = r'''let responsive_error key =
  invalid_arg ("Lui_json_view: invalid responsive field " ^ key)

let responsive_int key = function
  | Num x when Float.is_finite x && Float.is_integer x && abs_float x <= 1_000_000. ->
      int_of_float x
  | _ -> responsive_error key

let responsive_change (key, value) =
  let open E.Responsive in
  let int () = responsive_int key value in
  let parse decoder s =
    match decoder s with Some v -> v | None -> responsive_error key in
  match key, value with
  | "direction", Str "row" -> Direction `row
  | "direction", Str "column" -> Direction `column
  | "columns", _ -> Columns (int ())
  | "grid-template-columns", Str s -> Template (parse E.Layout.parse_columns s)
  | "grid-template-rows", Str s -> Rows (parse E.Layout.parse_tracks s)
  | "gap", _ -> Gap (int ())
  | "padding", _ -> Padding (int ())
  | "main", Str s -> Main (parse main_opt (Some s))
  | "cross", Str s -> Cross (parse cross_opt (Some s))
  | "flex-wrap", Str "wrap" -> Wrap true
  | "flex-wrap", Str "nowrap" -> Wrap false
  | "show", Bool visible -> Show visible
  | "width", _ -> Width (int ())
  | "height", _ -> Height (int ())
  | "flex-basis", _ -> Basis (int ())
  | "grid-column-span", _ -> Column_span (int ())
  | "grid-row-span", _ -> Row_span (int ())
  | "order", _ -> Order (int ())
  | "font-size", Str s -> Font_size s
  | "line-height", Str s -> Line_height s
  | "foreground", Str s -> Foreground s
  | "background", Str s -> Background s
  | "border-color", Str s -> Border_color s
  | "border-width", _ -> Border_width (int ())
  | "corner-radius", _ -> Radius (int ())
  | "shadow", Str s -> Shadow s
  | _ -> responsive_error key

let responsive_rule = function
  | Obj fields ->
      let int key = Option.map (responsive_int key) (get fields key) in
      let ratio key = match get fields key with
        | Some (Num n) -> Some n | None -> None | _ -> responsive_error key in
      List.iter (function
        | ("min-width" | "max-width" | "min-height" | "max-height"
          | "min-ratio" | "max-ratio" | "set"), _ | "container", Str _ -> ()
        | key, _ -> responsive_error key) fields;
      let changes = match get fields "set" with
        | Some (Obj changes) -> List.map responsive_change changes
        | _ -> responsive_error "set" in
      E.Responsive.at ?container:(v_str fields "container")
        ?min_width:(int "min-width") ?max_width:(int "max-width")
        ?min_height:(int "min-height") ?max_height:(int "max-height")
        ?min_ratio:(ratio "min-ratio") ?max_ratio:(ratio "max-ratio") changes
  | _ -> responsive_error "rule"

let responsive_props props child =
  let child = match get props "theme-mode" with
    | None -> child
    | Some (Str "dark") -> E.themed ~mode:`dark child
    | Some (Str "light") -> E.themed ~mode:`light child
    | Some (Str "system") -> E.themed ~mode:`system child
    | _ -> responsive_error "theme-mode" in
  let child = match get props "class", get props "classList" with
    | None, None -> child
    | classes, toggles ->
        let classes = match classes with
          | None -> "" | Some (Str s) -> s
          | _ -> responsive_error "class" in
        let class_list = match toggles with
          | None -> []
          | Some (Obj entries) -> List.map (function
              | name, Bool enabled -> name, enabled
              | _ -> responsive_error "classList") entries
          | _ -> responsive_error "classList" in
        E.tw ~class_list classes child in
  let child = match get props "container-name" with
    | None -> child
    | Some (Str name) -> E.container ~name child
    | _ -> responsive_error "container-name" in
  match get props "responsive" with
  | None | Some (Arr []) -> child
  | Some (Arr rules) when List.length rules <= 1024 ->
      E.responsive (List.map responsive_rule rules) child
  | _ -> responsive_error "responsive"

'''

if __name__ == '__main__':
    main()
