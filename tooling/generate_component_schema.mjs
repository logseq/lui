import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  parseElementTypes,
  parseSlotStyle,
  parseSlotStyleBucket,
  resolveElementResult,
  typedViewFunctions,
  typedViewSchema,
  typedViewSignature,
} from './typed_view_schema.mjs';
import { renderEventPayloads, validateCallbackEvents } from './event_payload_schema.mjs';

const repository = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const defaultManifest = resolve(repository, 'schema/components.json');

function argumentValue(name) {
  const index = process.argv.indexOf(name);
  return index === -1 ? undefined : process.argv[index + 1];
}

function fail(message) {
  process.stderr.write(`${message}\n`);
  process.exit(1);
}

function unique(entries, field, label) {
  const seen = new Set();
  for (const entry of entries) {
    const value = entry[field];
    if (typeof value !== 'string' || value.length === 0) {
      fail(`${label} must be non-empty`);
    }
    if (seen.has(value)) fail(`duplicate ${label}: ${value}`);
    seen.add(value);
  }
}


const semanticRoleNames = [
  'group', 'text', 'heading', 'button', 'switch', 'checkbox', 'radio',
  'radio-group', 'slider', 'spin-button', 'text-input', 'search-input',
  'progress', 'separator', 'list', 'list-item', 'combobox', 'tab-group',
  'tab', 'menu', 'menu-item', 'image', 'table', 'table-row', 'table-cell',
  'tree', 'dialog', 'alert', 'tooltip', 'status', 'toolbar', 'navigation',
  'link', 'custom',
];
const semanticFields = [
  'role', 'interactive', 'focusable', 'textInput', 'scrollContainer',
  'requiresAccessibleName', 'layoutOnly',
];

function semanticRoleOcaml(role) {
  return `Semantic${role.split('-').map((part) => part[0].toUpperCase() + part.slice(1)).join('')}`;
}

function semanticRoleCamel(role) {
  const parts = role.split('-');
  return parts[0] + parts.slice(1).map((part) => part[0].toUpperCase() + part.slice(1)).join('');
}


function semanticRoleSwift(role) {
  return role === 'switch' ? 'switchControl' : semanticRoleCamel(role);
}

function semanticValue(kind, field) {
  const value = kind.semantics[field];
  return typeof value === 'boolean' ? (value ? 'true' : 'false') : value;
}

function validateSemantics(kind) {
  const semantics = kind.semantics;
  if (!semantics || typeof semantics !== 'object' || Array.isArray(semantics)) {
    fail(`node kind ${kind.wire} requires a semantics object`);
  }
  for (const field of semanticFields) {
    if (!(field in semantics)) fail(`node kind ${kind.wire} is missing semantics.${field}`);
  }
  for (const field of Object.keys(semantics)) {
    if (!semanticFields.includes(field)) fail(`node kind ${kind.wire} has unknown semantics field ${field}`);
  }
  if (!semanticRoleNames.includes(semantics.role)) {
    fail(`node kind ${kind.wire} has unknown semantic role ${semantics.role}`);
  }
  for (const field of semanticFields.slice(1)) {
    if (typeof semantics[field] !== 'boolean') {
      fail(`node kind ${kind.wire} semantics.${field} must be boolean`);
    }
  }
  if (semantics.layoutOnly && (semantics.interactive || semantics.focusable || semantics.textInput
      || semantics.scrollContainer || semantics.requiresAccessibleName)) {
    fail(`layout-only node kind ${kind.wire} cannot own intrinsic interaction, input, scrolling, or naming semantics`);
  }
  if (semantics.textInput && (!semantics.interactive || !semantics.focusable)) {
    fail(`text-input node kind ${kind.wire} must be interactive and focusable`);
  }
}

function validate(schema) {
  if (schema.schemaVersion !== 1) fail('unsupported component schema version');
  if (!schema.reference || typeof schema.reference.revision !== 'string') {
    fail('component schema requires a pinned reference revision');
  }
  for (const field of ['publicElements', 'nodeKinds', 'properties', 'events']) {
    if (!Array.isArray(schema[field])) fail(`${field} must be an array`);
  }
  unique(schema.publicElements, 'name', 'public element name');
  unique(schema.nodeKinds, 'lg', 'node-kind LG name');
  unique(schema.nodeKinds, 'wire', 'node-kind wire name');
  unique(schema.nodeKinds, 'swift', 'node-kind Swift name');
  for (const kind of schema.nodeKinds) validateSemantics(kind);
  unique(schema.properties, 'lg', 'property LG name');
  unique(schema.properties, 'wire', 'property wire name');
  unique(schema.properties, 'swift', 'property Swift name');
  unique(schema.events, 'lg', 'event LG name');
  try {
    validateCallbackEvents(schema);
  } catch (error) {
    fail(error.message);
  }
  for (const category of ['colors', 'spaces', 'radii', 'textRoles', 'textModifiers']) {
    const tokens = schema.designTokens?.[category];
    if (!Array.isArray(tokens) || tokens.length === 0) fail(`missing design token vocabulary: ${category}`);
    unique(tokens.map(name => ({ name })), 'name', `${category} token`);
  }
  for (const property of schema.properties) {
    if (property.webOnly !== undefined && typeof property.webOnly !== 'boolean') {
      fail(`invalid webOnly annotation: ${property.wire}`);
    }
  }

  const kindWires = new Set(schema.nodeKinds.map(({ wire }) => wire));
  const propertyWires = new Set(schema.properties.map(({ wire }) => wire));
  for (const [tableName, table] of [
    ['kindProperties', schema.kindProperties ?? {}],
    ['kindExtraProperties', schema.kindExtraProperties ?? {}],
  ]) {
    for (const [kindWire, propWires] of Object.entries(table)) {
      if (!kindWires.has(kindWire)) {
        fail(`${tableName}: unknown node kind ${kindWire}`);
      }
      if (!Array.isArray(propWires)) {
        fail(`${tableName}.${kindWire} must be an array of property wire names`);
      }
      for (const propWire of propWires) {
        if (!propertyWires.has(propWire)) {
          fail(`${tableName}.${kindWire}: unknown property ${propWire}`);
        }
      }
    }
  }

  const statuses = new Set(['supported', 'partial', 'pending']);
  for (const element of schema.publicElements) {
    if (!statuses.has(element.status)) {
      fail(`invalid public element status for ${element.name}: ${element.status}`);
    }
  }
}

function generatedHeader(prefix) {
  return `${prefix} Generated from schema/components.json. Do not edit by hand.\n`;
}

function chunks(values, size) {
  const result = [];
  for (let index = 0; index < values.length; index += size) {
    result.push(values.slice(index, index + size));
  }
  return result;
}

function mungeType(name) {
  return name.split('/').pop().replace(/-/g, '_');
}

function mungeValue(name) {
  return name.replace(/-/g, '_').replace(/!/g, '_bang').replace(/\?/g, '_');
}

function ocamlFieldType(source) {
  return mungeType(source.replace(/^:/, ''));
}

function renderProtocolSignature(schema) {
  const variant = (name, ctors) =>
    `type ${name} =\n${ctors.map((c) => `  | ${c}`).join('\n')}`;
  const nodeKinds = schema.nodeKinds.map(({ lg }) => lg);
  const properties = schema.properties.map(({ lg }) => lg);
  const renderEvent = ({ lg, fields }) =>
    fields.length === 0 ? lg : `${lg} of ${fields.map(ocamlFieldType).join(' * ')}`;
  const events = schema.events.filter(event => !event.afterExtension)
    .map(renderEvent)
    .join('\n  | ');
  // Preserve the raw OCaml tag of the existing ExtensionEvent constructor.
  const appendedEvents = schema.events.filter(event => event.afterExtension)
    .map(event => `\n  | ${renderEvent(event)}`).join('');
  return `${'(* Generated from schema/components.json. Do not edit by hand. *)\n'}

type node_kind =
${nodeKinds.map((k) => `  | ${k}`).join('\n')}

type operating_system =
  | GenericOS
  | WebOS
  | MacOS
  | IOS
  | AndroidOS
  | LinuxOS
  | WindowsOS

type host_kind =
  | GenericHost
  | WebHost
  | SwiftUIHost
  | KotlinHost

type platform_profile = {
  profile_os : operating_system;
  profile_host : host_kind;
}

type property =
${properties.map((p) => `  | ${p}`).join('\n')}

module Property_map : Map.S with type key = property

module String_map : Map.S with type key = string
module Int_map : Map.S with type key = int

type wire_value =
  | StringValue of string
  | BoolValue of bool
  | IntValue of int
  | FloatValue of float
  | PaintOpsValue of Lui_paint_ops.operation list

(* Pointer-level event payload shared by PressDetail, PointerDown,
   PointerUp and ContextMenuPress. [modifiers] uses the same bitmask as
   PressModifiers (1=ctrl, 2=shift, 4=meta, 8=secondary button).
   [target_class] carries the deepest hit element's class list on web;
   hosts without a DOM emit an empty string. *)
type pointer_detail = {
  x : float;
  y : float;
  modifiers : int;
  button : int;
  target_class : string;
}

type event =
  | ${events}
  | ExtensionEvent of int * string * string * wire_value String_map.t${appendedEvents}

type patch_op =
  | CreateNode of int * node_kind
  | CreateExtension of int * string * string
  | DropNode of int
  | DetachSubtree of int
  | SetProp of int * property * wire_value
  | RemoveProp of int * property
  | SetExtensionProp of int * string * wire_value
  | RemoveExtensionProp of int * string
  | InsertChild of int * int * int
  | RemoveChild of int * int
  | MoveChild of int * int * int

type patch_batch = {
  generation : int;
  ops : patch_op list;
}

type backend = {
  backend_profile : platform_profile;
  apply_batch : patch_batch -> bool;
}

val profile : operating_system -> host_kind -> platform_profile
val generic_profile : unit -> platform_profile
val event_node : event -> int
val modal_surface : node_kind -> bool
val tree_row_kind : node_kind -> bool
val context_menu_host_kind : node_kind -> bool
val context_menu_leaf_host_kind : node_kind -> bool
val event_supported : node_kind -> event -> bool
val true_property : wire_value Property_map.t -> property -> bool
val treeitem_properties : wire_value Property_map.t -> bool
val event_supported_for_lookup : node_kind -> (property -> wire_value option) -> event -> bool
val event_supported_for_properties : node_kind -> wire_value Property_map.t -> event -> bool
val container_relative_frame_supported : string -> bool
val orientation_supported : string -> bool
val control_size_supported : string -> bool
val button_variant_supported : string -> bool
val icon_placement_supported : string -> bool
val built_in_icon_name_supported : string -> bool
val is_slug_char : char -> bool
val slug_segment : string -> bool
val custom_icon_name_supported : string -> bool
val icon_name_supported : string -> bool
val main_alignment_supported : string -> bool
val cross_alignment_supported : string -> bool
val data_attr_name_ok : string -> bool
val data_attrs_encode : (string * string) list -> string
val data_attrs_decode : string -> (string * string) list
val data_attrs_value_ok : string -> bool
val element_tag_supported : node_kind -> string -> bool
val element_tag_known : string -> bool
val horizontal_container : node_kind -> bool
val common_property_supported : node_kind -> property -> bool
val property_supported : node_kind -> property -> bool
val is_finite : float -> bool
val transition_segments : string -> string list list
(** Tokenize CSS transition declarations, preserving functional easing arguments. *)

val anchor_rect_of_string : string -> (float * float * float * float) option
val virtual_indices_of_string : string -> int list option
val virtual_indices_to_string : int list -> string
val normalize_property_value : property -> wire_value -> wire_value
val size_properties : property list
val normalize_size_properties : wire_value Property_map.t -> wire_value Property_map.t
val property_value_supported : property -> wire_value -> bool
val property_value_supported_for_kind : node_kind -> property -> wire_value -> bool
val int_property : wire_value Property_map.t -> property -> int -> int
val float_property : wire_value Property_map.t -> property -> float -> float
val size_axis_supported : wire_value Property_map.t -> property -> property -> property -> bool
val surface_size_supported : wire_value Property_map.t -> bool
val viewport_size_supported : wire_value Property_map.t -> bool
val string_property_or : wire_value Property_map.t -> property -> string -> string
val string_property_nonempty : wire_value Property_map.t -> property -> bool
val float_property_of : wire_value Property_map.t -> property -> float -> float
val node_property_presence_supported : node_kind -> definite:(property -> bool) -> possible:(property -> bool) -> bool
val node_properties_supported : node_kind -> wire_value Property_map.t -> bool
val can_contain_children : node_kind -> bool
val child_kind_supported : node_kind -> node_kind -> bool
val create_node_op : int -> node_kind -> patch_op
val create_extension_op : int -> string -> string -> patch_op
val drop_node_op : int -> patch_op
val detach_subtree_op : int -> patch_op
val set_prop_op : int -> property -> wire_value -> patch_op
val remove_prop_op : int -> property -> patch_op
val set_extension_prop_op : int -> string -> wire_value -> patch_op
val remove_extension_prop_op : int -> string -> patch_op
val insert_child_op : int -> int -> int -> patch_op
val remove_child_op : int -> int -> patch_op
val move_child_op : int -> int -> int -> patch_op
`;
}

function renderOCamlWire(schema) {
  const admission = JSON.parse(readFileSync(resolve(repository, 'schema/apple-property-admission.json'), 'utf8'));
  const kindCases = schema.nodeKinds
    .map(({ lg, wire }) => `  | ${lg} -> "${wire}"`)
    .join('\n');
  const propertyCases = schema.properties
    .map(({ lg, wire }) => `  | ${lg} -> "${wire}"`)
    .join('\n');
  const kindLg = new Map(schema.nodeKinds.map(({ wire, lg }) => [wire, lg]));
  const propLg = new Map(schema.properties.map(({ wire, lg }) => [wire, lg]));
  const matrixCases = Object.entries(schema.kindProperties ?? {})
    .map(([kindWire, propWires]) =>
      `  | ${kindLg.get(kindWire)} -> Some [ ${propWires.map((w) => propLg.get(w)).join('; ')} ]`)
    .join('\n');
  const extraCases = Object.entries(schema.kindExtraProperties ?? {})
    .map(([kindWire, propWires]) =>
      `  | ${kindLg.get(kindWire)} -> [ ${propWires.map((w) => propLg.get(w)).join('; ')} ]`)
    .join('\n');
  return `${'(* Generated from schema/components.json. Do not edit by hand. *)\n'}

open Lui_protocol

let node_kind_name kind =
  match kind with
${kindCases}

let standard_node_name name =
  match name with
${schema.nodeKinds.map(({ wire }) => `  | "${wire}" -> true`).join('\n')}
  | _ -> false

let property_name property =
  match property with
${propertyCases}

let kind_property_matrix kind =
  match kind with
${matrixCases}
  | _ -> None

let kind_extra_properties kind =
  match kind with
${extraCases}
  | _ -> []

let all_node_kinds = [ ${schema.nodeKinds.map(({ lg }) => lg).join('; ')} ]

let all_properties = [ ${schema.properties.map(({ lg }) => lg).join('; ')} ]

let property_web_only property = List.mem property [ ${schema.properties.filter(p => p.webOnly).map(p => p.lg).join('; ')} ]

type semantic_role =
${semanticRoleNames.map((role) => `  | ${semanticRoleOcaml(role)}`).join('\n')}

type node_semantics = {
  semantic_role : semantic_role;
  semantic_interactive : bool;
  semantic_focusable : bool;
  semantic_text_input : bool;
  semantic_scroll_container : bool;
  semantic_requires_accessible_name : bool;
  semantic_layout_only : bool;
}

let node_semantics kind =
  match kind with
${schema.nodeKinds.map((kind) => `  | ${kind.lg} -> { semantic_role = ${semanticRoleOcaml(kind.semantics.role)}; semantic_interactive = ${semanticValue(kind, 'interactive')}; semantic_focusable = ${semanticValue(kind, 'focusable')}; semantic_text_input = ${semanticValue(kind, 'textInput')}; semantic_scroll_container = ${semanticValue(kind, 'scrollContainer')}; semantic_requires_accessible_name = ${semanticValue(kind, 'requiresAccessibleName')}; semantic_layout_only = ${semanticValue(kind, 'layoutOnly')} }`).join('\n')}

${typedViewSchema(schema,
  readFileSync(resolve(repository, 'src/lui_elements.mli'), 'utf8'),
  readFileSync(resolve(repository, 'src/lui_elements.ml'), 'utf8'), {admission}).trimEnd()}

${typedViewSchema({properties: [], nodeKinds: ['split-view', 'split-branch', 'split-pane', 'split-tab'].map(wire => ({wire, lg: JSON.stringify(wire)}))},
  readFileSync(resolve(repository, 'src/lui_split.mli'), 'utf8'),
  readFileSync(resolve(repository, 'src/lui_split.ml'), 'utf8'), {extension: true}).trimEnd()}
`;
}

function renderOCamlWireSignature() {
  return `${'(* Generated from schema/components.json. Do not edit by hand. *)\n'}

open Lui_protocol

val node_kind_name : node_kind -> string
val standard_node_name : string -> bool
val property_name : property -> string
val kind_property_matrix : node_kind -> property list option
val kind_extra_properties : node_kind -> property list
val all_node_kinds : node_kind list
val all_properties : property list
val property_web_only : property -> bool

type semantic_role =
${semanticRoleNames.map((role) => `  | ${semanticRoleOcaml(role)}`).join('\n')}

type node_semantics = {
  semantic_role : semantic_role;
  semantic_interactive : bool;
  semantic_focusable : bool;
  semantic_text_input : bool;
  semantic_scroll_container : bool;
  semantic_requires_accessible_name : bool;
  semantic_layout_only : bool;
}

val node_semantics : node_kind -> node_semantics

${typedViewSignature}
val view_contract : node_kind -> property view_contract option
val view_slot_accepts : string -> node_kind -> bool
val extension_view_contract : string -> string view_contract option
`;
}

function renderSwift(schema) {
  const admission = JSON.parse(readFileSync(resolve(repository, 'schema/apple-property-admission.json'), 'utf8'));
  for (const [path, expected] of Object.entries(admission.sourceHashes)) {
    const source = readFileSync(resolve(repository, path), 'utf8').replaceAll('\r\n', '\n');
    if (createHash('sha256').update(source).digest('hex') !== expected) {
      fail('Apple admission is stale; run python3 tooling/generate_apple_admission.py --export');
    }
  }
  const nodeKinds = schema.nodeKinds
    .map(({ swift, wire }) => `    case ${swift} = "${wire}"`)
    .join('\n');
  const properties = schema.properties
    .map(({ swift, wire }) => `    case ${swift} = "${wire}"`)
    .join('\n');
  const kindSwift = new Map(schema.nodeKinds.map(({ wire, swift }) => [wire, swift]));
  const propSwift = new Map(schema.properties.map(({ wire, swift }) => [wire, swift]));
  const matrixEntries = Object.entries(schema.kindProperties ?? {})
    .map(([kindWire, propWires]) =>
      `        .${kindSwift.get(kindWire)}: [${propWires.map((w) => `.${propSwift.get(w)}`).join(', ')}],`)
    .join('\n');
  const extraEntries = Object.entries(schema.kindExtraProperties ?? {})
    .map(([kindWire, propWires]) =>
      `        .${kindSwift.get(kindWire)}: [${propWires.map((w) => `.${propSwift.get(w)}`).join(', ')}],`)
    .join('\n');
  const admissionEntries = Object.entries(admission.kinds)
    .map(([kind, props]) => `        .${kindSwift.get(kind)}: [${props.map(p => `.${propSwift.get(p)}`).join(', ')}],`)
    .join('\n');
  return `${generatedHeader('//')}import Foundation

enum LUINodeKind: String, Decodable, Equatable {
${nodeKinds}
}

enum LUISemanticRole: String, Decodable, Equatable {
${semanticRoleNames.map((role) => `    case ${semanticRoleSwift(role)} = "${role}"`).join('\n')}
}

struct LUINodeSemantics: Equatable {
    let role: LUISemanticRole
    let interactive: Bool
    let focusable: Bool
    let textInput: Bool
    let scrollContainer: Bool
    let requiresAccessibleName: Bool
    let layoutOnly: Bool
}

extension LUINodeKind {
    var semantics: LUINodeSemantics {
        switch self {
${schema.nodeKinds.map((kind) => `        case .${kind.swift}: return LUINodeSemantics(role: .${semanticRoleSwift(kind.semantics.role)}, interactive: ${semanticValue(kind, 'interactive')}, focusable: ${semanticValue(kind, 'focusable')}, textInput: ${semanticValue(kind, 'textInput')}, scrollContainer: ${semanticValue(kind, 'scrollContainer')}, requiresAccessibleName: ${semanticValue(kind, 'requiresAccessibleName')}, layoutOnly: ${semanticValue(kind, 'layoutOnly')})`).join('\n')}
        }
    }
}

enum LUIProperty: String, Decodable, Hashable {
${properties}
}

enum LUISchemaMatrix {
    static let webOnly: Set<LUIProperty> = [${schema.properties.filter(p => p.webOnly).map(p => `.${p.swift}`).join(', ')}]
    // Evaluated from Lui_protocol.property_supported, independent of rendering.
    static let admitted: [LUINodeKind: Set<LUIProperty>] = [
${admissionEntries}
    ]

    static let restrictive: [LUINodeKind: Set<LUIProperty>] = [
${matrixEntries}
    ]

    static let extra: [LUINodeKind: Set<LUIProperty>] = [
${extraEntries}
    ]
}
`;
}

function renderKotlin(schema) {
  const admission = JSON.parse(readFileSync(resolve(repository, 'schema/apple-property-admission.json'), 'utf8'));
  // Kotlin enum entry names reuse the `swift` schema field: the camelCase
  // names are legal Kotlin identifiers, so no separate `kotlin` name set
  // is needed. The only exception is `name`, which collides with
  // Enum.name; it is emitted as `propName`.
  const kotlinEnumName = (swift) =>
    swift === 'name' ? 'propName' : swift;
  const kindSwift = new Map(schema.nodeKinds.map(({ wire, swift }) => [wire, kotlinEnumName(swift)]));
  const propSwift = new Map(schema.properties.map(({ wire, swift }) => [wire, kotlinEnumName(swift)]));
  const nodeKinds = schema.nodeKinds
    .map(({ swift, wire, container }) => `    ${kotlinEnumName(swift)}("${wire}", ${container ? 'true' : 'false'}),`)
    .join('\n');
  const properties = schema.properties
    .map(({ swift, wire }) => `    ${kotlinEnumName(swift)}("${wire}"),`)
    .join('\n');
  const matrixEntries = Object.entries(schema.kindProperties ?? {})
    .map(([kindWire, propWires]) =>
      `        LuiNodeKind.${kindSwift.get(kindWire)} to setOf(${propWires.map((w) => `LuiProperty.${propSwift.get(w)}`).join(', ')}),`)
    .join('\n');
  const extraEntries = Object.entries(schema.kindExtraProperties ?? {})
    .map(([kindWire, propWires]) =>
      `        LuiNodeKind.${kindSwift.get(kindWire)} to setOf(${propWires.map((w) => `LuiProperty.${propSwift.get(w)}`).join(', ')}),`)
    .join('\n');
  return `${generatedHeader('//')}package dev.lui

enum class LuiNodeKind(val wireName: String, val isContainer: Boolean) {
${nodeKinds}
    ;

    companion object {
        private val byWire: Map<String, LuiNodeKind> = entries.associateBy { it.wireName }

        fun fromWire(wire: String): LuiNodeKind? = byWire[wire]
    }
}

enum class LuiSemanticRole(val wireName: String) {
${semanticRoleNames.map((role) => `    ${semanticRoleCamel(role)}("${role}"),`).join('\n')}
    ;
}

data class LuiNodeSemantics(
    val role: LuiSemanticRole,
    val interactive: Boolean,
    val focusable: Boolean,
    val textInput: Boolean,
    val scrollContainer: Boolean,
    val requiresAccessibleName: Boolean,
    val layoutOnly: Boolean,
)

val LuiNodeKind.semantics: LuiNodeSemantics
    get() = when (this) {
${schema.nodeKinds.map((kind) => `        LuiNodeKind.${kind.swift} -> LuiNodeSemantics(LuiSemanticRole.${semanticRoleCamel(kind.semantics.role)}, ${semanticValue(kind, 'interactive')}, ${semanticValue(kind, 'focusable')}, ${semanticValue(kind, 'textInput')}, ${semanticValue(kind, 'scrollContainer')}, ${semanticValue(kind, 'requiresAccessibleName')}, ${semanticValue(kind, 'layoutOnly')})`).join('\n')}
    }

enum class LuiProperty(val wireName: String) {
${properties}
    ;

    companion object {
        private val byWire: Map<String, LuiProperty> = entries.associateBy { it.wireName }

        fun fromWire(wire: String): LuiProperty? = byWire[wire]
    }
}

/**
 * Mirrors schema/components.json kindProperties: kinds listed here admit
 * ONLY the given kind-specific props (plus the shared/common set), instead of
 * the default "common set" behaviour for unlisted kinds. Absence means the
 * kind follows the common-property rules in the backend.
 */
object LuiSchemaMatrix {
    val webOnly: Set<String> = setOf(${schema.properties.filter(p => p.webOnly).map(p => JSON.stringify(p.wire)).join(', ')})
    val mainCrossKinds: Set<LuiNodeKind> = setOf(${Object.entries(admission.kinds).filter(([, props]) => props.includes('main')).map(([kind]) => `LuiNodeKind.${kindSwift.get(kind)}`).join(', ')})
    val modalSurfaceKinds: Set<LuiNodeKind> = setOf(${admission.modalKinds.map(kind => `LuiNodeKind.${kindSwift.get(kind)}`).join(', ')})
    val restrictive: Map<LuiNodeKind, Set<LuiProperty>> = mapOf(
${matrixEntries}
    )

    val extra: Map<LuiNodeKind, Set<LuiProperty>> = mapOf(
${extraEntries}
    )
}
`;
}

const uiConstructors = [
  ['form_section', 'ListSection', 'ListSection', 'Children_list'],
  ['form_sheet', 'Sheet', 'ListContainer', 'Children_list'],
  ['form_row', 'ListItem', 'Column', 'Child_arguments 1'],
  ['data_row', 'ListItem', 'Column', 'Child_arguments 1'],
  ['data_list', 'ListContainer', 'ListSection', 'Children_list'],
  ['hstack', 'Row', 'Row', 'Children_list'],
  ['vstack', 'Column', 'Column', 'Children_list'],
  ['page', 'Column', 'Column', 'Children_list'],
  ['section', 'Column', 'Column', 'Children_list'],
];

function validateElementsCompleteness(schema) {
  const elementsMli = readFileSync(resolve(repository, 'src/lui_elements.mli'), 'utf8');
  const uiMli = readFileSync(resolve(repository, 'src/lui_ui_composites.mli'), 'utf8');
  const admission = JSON.parse(readFileSync(resolve(repository, 'schema/apple-property-admission.json'), 'utf8'));
  const functions = typedViewFunctions(elementsMli);
  const slotStyle = parseSlotStyle(elementsMli);
  if (!slotStyle) fail('missing Slot_style module signature in src/lui_elements.mli');
  const elementTypes = parseElementTypes(elementsMli);

  for (const [name, args] of functions) {
    for (const arg of args.slice(0, -1)) {
      const match = /^\??style:(.*)$/.exec(arg);
      if (!match) continue;
      const type = match[1];
      if (name === 'list' && type === 'list_style') continue;
      const bucket = parseSlotStyleBucket(type);
      if (!bucket || !slotStyle.bucketProperties.has(bucket)) {
        fail(`constructor ${name} exposes unsupported ?style type: ${type}`);
      }
      const canonical = schema.slotConstructors?.[name]?.constructor ?? name;
      const aliased = schema.constructorAliases?.[canonical] ?? canonical;
      const wire = { separator: 'divider', menu: 'dropdown-menu', submenu: 'dropdown-menu' }[aliased]
        ?? (aliased === 'switch_' ? 'switch' : aliased.replaceAll('_', '-'));
      const admitted = admission.kinds[wire];
      if (!admitted) fail(`missing admission entry for styled constructor ${name} (${wire})`);
      for (const property of slotStyle.bucketProperties.get(bucket)) {
        if (!admitted.includes(property)) {
          fail(`${name}.style (Slot_style.${bucket}) admits ${property}, unsupported on ${wire}`);
        }
      }
      const expectedCaps = [...slotStyle.builders.entries()]
        .filter(([, { properties }]) => properties.every((prop) => admitted.includes(prop)))
        .map(([cap]) => cap);
      const actualCaps = slotStyle.buckets.get(bucket);
      if (expectedCaps.length !== actualCaps.length || expectedCaps.some((cap) => !actualCaps.includes(cap))) {
        fail(`${name}.style bucket Slot_style.${bucket} (${actualCaps.join(', ')}) does not match admitted capabilities for ${wire} (${expectedCaps.join(', ')})`);
      }
    }
  }

  const expectedSlots = new Map();
  for (const { constructor, result } of Object.values(schema.slotConstructors ?? {})) {
    if (result === 'context_menu_item_el') continue;
    if (!expectedSlots.has(constructor)) expectedSlots.set(constructor, new Set());
    expectedSlots.get(constructor).add(result);
  }
  if (schema.dynamicAdapters?.dropdown_menu) {
    expectedSlots.set('dropdown_menu', new Set(['dropdown_menu_el']));
  }

  const actualSlots = new Map();
  for (const [name, args] of functions) {
    const result = args.at(-1);
    if (!result.startsWith('[<')) continue;
    const resolved = resolveElementResult(result, elementTypes);
    if (!resolved) fail(`cannot resolve polymorphic result type on ${name}: ${result}`);
    if (resolved.primary !== 't') {
      fail(`polymorphic constructor ${name} must include \`general capability: ${result}`);
    }
    actualSlots.set(name, new Set(resolved.slots));
  }

  for (const [constructor, expected] of expectedSlots) {
    const actual = actualSlots.get(constructor);
    if (!actual) {
      fail(`missing polymorphic slot capabilities on ${constructor}; expected ${[...expected].sort().join(', ')}`);
    }
    const expectedList = [...expected].sort().join(', ');
    const actualList = [...actual].sort().join(', ');
    if (expectedList !== actualList) {
      fail(`polymorphic slot capabilities on ${constructor} (${actualList}) do not match schema/components.json (${expectedList})`);
    }
  }
  for (const [constructor, actual] of actualSlots) {
    if (!expectedSlots.has(constructor)) {
      fail(`unexpected polymorphic constructor ${constructor} (${[...actual].sort().join(', ')}) not declared in schema/components.json`);
    }
  }

  const uiFunctions = typedViewFunctions(uiMli);
  for (const [name] of uiConstructors) {
    if (!uiFunctions.has(name)) {
      fail(`Lui_nesting_schema ui_constructor ${name} missing from src/lui_ui_composites.mli`);
    }
  }
}

function renderNestingSchema(schema) {
  const protocol = readFileSync(resolve(repository, 'src/lui_protocol.ml'), 'utf8');
  const functions = typedViewFunctions(readFileSync(resolve(repository, 'src/lui_elements.mli'), 'utf8'));
  const rules = ['horizontal_container', 'tree_row_kind', 'context_menu_leaf_host_kind',
    'regular_child_container', 'can_contain_children', 'child_kind_supported'].map(name => {
    const match = protocol.match(new RegExp(`^let ${name}\\b[\\s\\S]*?(?=^let |$(?![\\s\\S]))`, 'm'));
    if (!match) throw new Error(`missing nesting rule: ${name}`);
    return match[0].trim();
  });
  const constructors = schema.nodeKinds.flatMap(({ wire, lg }) => {
    const name = wire === 'switch' ? 'switch_' : wire.replace(/-/g, '_');
    return [name, ...Object.entries(schema.constructorAliases ?? {})
      .filter(([, kind]) => kind === wire).map(([alias]) => alias)].flatMap(name => {
      const args = functions.get(name);
      if (!args) return [];
      const children = args.slice(0, -1).filter(arg => !/^\??\w+:/.test(arg));
      const shape = children.length === 1 && children[0].endsWith(' list')
        ? 'Children_list' : `Child_arguments ${children.length}`;
      return [`  | "${name}" -> Some (${lg}, ${lg}, ${shape})`];
    });
  });
  for (const [name, {constructor}] of Object.entries(schema.slotConstructors ?? {})) {
    const base = constructors.find(line => line.startsWith(`  | "${constructor}" ->`));
    const special = constructor === 'separator' ? 'Some (Divider, Divider, Children_list)'
      : ['menu', 'submenu'].includes(constructor) ? 'Some (MenuTrigger, DropdownMenu, Children_list)' : null;
    if (!base && !special) throw new Error(`unknown slot constructor ${constructor}`);
    const shape = functions.get(name).slice(0, -1).filter(arg => !/^\??\w+:/.test(arg));
    const contract = (special ?? base.split(' -> ')[1]).replace(/(?:Children_list|Child_arguments \d+)\)/,
      `${shape.length === 1 && shape[0].endsWith(' list') ? 'Children_list' : `Child_arguments ${shape.length}`})`);
    constructors.push(`  | "${name}" -> ${contract}`);
  }
  constructors.push('  | "separator" -> Some (Divider, Divider, Children_list)',
    '  | "menu" | "submenu" -> Some (MenuTrigger, DropdownMenu, Children_list)');
  return `(* Generated from schema/components.json, Lui_elements and Lui_protocol. Do not edit by hand. *)

type node_kind =
${schema.nodeKinds.map(({ lg }) => `  | ${lg}`).join('\n')}
  | VirtualRows

let name = function
${schema.nodeKinds.map(({ lg, wire }) => `  | ${lg} -> "${wire}"`).join('\n')}
  | VirtualRows -> "virtual-rows"

${rules.join('\n\n')}

type children = Children_list | Child_arguments of int

let constructor = function
${constructors.join('\n')}
  | _ -> None

let mandatory_labels = function
${Object.entries({...schema.mandatoryParameters,
  ...Object.fromEntries(Object.entries(schema.slotConstructors ?? {})
    .map(([name, {constructor}]) => [name, schema.mandatoryParameters?.[constructor] ?? []]))})
  .filter(([, labels]) => labels.length)
  .map(([name, labels]) => `  | ${JSON.stringify(name)} -> [${labels.map(JSON.stringify).join('; ')}]`).join('\n')}
  | _ -> []

let scoped_adapter = function
${[...functions].filter(([, args]) => /^\w+_el$/.test(args.at(-1))).map(([name, args]) => `  | ${JSON.stringify(name)} -> "scoped_${args.at(-1).slice(0, -3)}"`).join('\n')}
  | _ -> "scoped"

let dynamic_adapter = function
  | ${Object.keys(schema.dynamicAdapters ?? {}).flatMap(name => ['keyed_', 'if_', 'reactive_']
    .map(prefix => prefix + name)).filter(name => functions.has(name)).map(JSON.stringify).join(' | ')} -> true
  | _ -> false

let exports = function
  | ${[...functions.keys()].map(JSON.stringify).join(' | ')} -> true
  | _ -> false

let ui_constructor = function
${uiConstructors.map(([name, root, parent, shape]) => `  | ${JSON.stringify(name)} -> Some (${root}, ${parent}, ${shape})`).join('\n')}
  | _ -> None
`;
}

function artifacts(schema) {
  const payloads = renderEventPayloads(schema);
  return new Map([
    ['src/lui_event_payloads.ml', payloads.implementation],
    ['src/lui_event_payloads.mli', payloads.signature],
    ['ppx/lui_nesting_schema.ml', renderNestingSchema(schema)],
    ['src/lui_protocol.mli', renderProtocolSignature(schema)],
    ['src/lui_wire_schema.ml', renderOCamlWire(schema)],
    ['src/lui_wire_schema.mli', renderOCamlWireSignature()],
    ['platform/apple/Sources/LUIAppleBackend/LUIWireSchema.swift', renderSwift(schema)],
    ['platform/android/lui/src/main/kotlin/dev/lui/LuiWireSchema.kt', renderKotlin(schema)],
  ]);
}

const manifestPath = resolve(argumentValue('--manifest') ?? defaultManifest);
let schema;
try {
  schema = JSON.parse(readFileSync(manifestPath, 'utf8'));
} catch (error) {
  fail(`cannot read component schema: ${error.message}`);
}
validate(schema);

if (process.argv.includes('--validate')) {
  if (!argumentValue('--manifest')) validateElementsCompleteness(schema);
  process.exit(0);
}

if (process.argv.includes('--summary')) {
  const byStatus = (status) => schema.publicElements
    .filter((element) => element.status === status)
    .map((element) => element.name);
  process.stdout.write(`${JSON.stringify({
    referenceRevision: schema.reference.revision,
    excluded: schema.reference.excluded,
    supported: byStatus('supported'),
    partial: byStatus('partial'),
    pending: byStatus('pending'),
  })}\n`);
  process.exit(0);
}

validateElementsCompleteness(schema);
const generated = artifacts(schema);
if (process.argv.includes('--check')) {
  const stale = [];
  for (const [relativePath, expected] of generated) {
    try {
      if (readFileSync(resolve(repository, relativePath), 'utf8') !== expected) {
        stale.push(relativePath);
      }
    } catch {
      stale.push(relativePath);
    }
  }
  if (stale.length > 0) fail(`stale generated component schema: ${stale.join(', ')}`);
  process.exit(0);
}

for (const [relativePath, contents] of generated) {
  writeFileSync(resolve(repository, relativePath), contents);
}
