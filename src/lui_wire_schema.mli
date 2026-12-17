(* Generated from schema/components.json. Do not edit by hand. *)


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
  | SemanticGroup
  | SemanticText
  | SemanticHeading
  | SemanticButton
  | SemanticSwitch
  | SemanticCheckbox
  | SemanticRadio
  | SemanticRadioGroup
  | SemanticSlider
  | SemanticSpinButton
  | SemanticTextInput
  | SemanticSearchInput
  | SemanticProgress
  | SemanticSeparator
  | SemanticList
  | SemanticListItem
  | SemanticCombobox
  | SemanticTabGroup
  | SemanticTab
  | SemanticMenu
  | SemanticMenuItem
  | SemanticImage
  | SemanticTable
  | SemanticTableRow
  | SemanticTableCell
  | SemanticTree
  | SemanticDialog
  | SemanticAlert
  | SemanticTooltip
  | SemanticStatus
  | SemanticToolbar
  | SemanticNavigation
  | SemanticLink
  | SemanticCustom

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


type view_value =
  | ViewString | ViewBool | ViewInt | ViewFloat
  | ViewEnum of string list
  | ViewIcon of string list
  | ViewToken | ViewAttributes | ViewFloatTuple of int | ViewPaintOps

type view_children = ViewList of string | ViewArguments of string list

type 'property view_contract = {
  view_result : string;
  view_children : view_children;
  view_properties : ('property * view_value * bool) list;
  view_events : string list;
  view_slots : (string * string * bool) list;
}

val view_contract : node_kind -> property view_contract option
val view_slot_accepts : string -> node_kind -> bool
val extension_view_contract : string -> string view_contract option
