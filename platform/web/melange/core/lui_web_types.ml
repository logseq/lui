(* Shared types for the LUI web (DOM) backend. *)

open Lui_protocol

type web_node = Dom.element

(** JS-side adapter for extension components. [web_extension_create node_id
    document emit] builds the host element; [emit name payload] forwards an
    extension event back into the LUI runtime. *)
type web_extension_adapter = {
  web_extension_create :
    int -> Dom.document -> (string -> wire_value String_map.t -> unit) -> web_node;
  web_extension_set_property : web_node -> string -> wire_value -> unit;
  web_extension_remove_property : web_node -> string -> unit;
  web_extension_cleanup : web_node -> unit;
}

type web_image_resource = {
  web_image_url : string;
  web_image_width : float;
  web_image_height : float;
}

type pointer_binding = {
  pointer_enabled : bool;
  pointer_captured : bool;
  pointer_context_menu : bool;
}

type web_split_state = {
  web_split_pixels : bool;
  web_split_source : float;
  web_split_current : float;
}

type root_section = {
  root_section_node : int;
  root_section_title : string;
}

type web_simulator_form_factor =
  | SimulatorPhone
  | SimulatorTablet

type web_simulator_orientation =
  | SimulatorPortrait
  | SimulatorLandscape

type web_simulator_pointer =
  | SimulatorTouch
  | SimulatorHybrid

type web_simulator_device = {
  simulator_device_platform : operating_system;
  simulator_device_form_factor : web_simulator_form_factor;
  simulator_device_orientation : web_simulator_orientation;
  simulator_device_pointer : web_simulator_pointer;
  simulator_device_width : int;
  simulator_device_height : int;
  simulator_device_scale : float;
  simulator_device_safe_top : int;
  simulator_device_safe_right : int;
  simulator_device_safe_bottom : int;
  simulator_device_safe_left : int;
  simulator_device_keyboard_height : int;
}

(** What a retained node semantically is: either a standard LUI element or an
    extension node carrying its identifier and the schema fingerprint it was
    created with. *)
type semantic_kind =
  | StandardSemantic of node_kind
  | ExtensionSemantic of string * string

(** Backend-side mirror of a runtime node. Properties live in the runtime's
    own persistent maps so updates stay cheap and snapshot-friendly. *)
type 'platform retained_node = {
  platform_node : 'platform Lazy.t;
  semantic_kind : semantic_kind;
  mutable retained_parent : int option;
  mutable retained_properties : wire_value Property_map.t;
  mutable retained_extension_properties : wire_value String_map.t;
  retained_children : int Lui_sequence.t;
}

(* Renderer IDs are integers. Hash them directly instead of traversing
   them with the generic Melange structural hash for every patch. *)
module Node_table = struct
  type 'a t
  external create : unit -> 'a t = "Map" [@@mel.new]
  external copy : 'a t -> 'a t = "Map" [@@mel.new]
  external mem : 'a t -> int -> bool = "has" [@@mel.send]
  external get : 'a t -> int -> 'a = "get" [@@mel.send]
  external replace : 'a t -> int -> 'a -> unit = "set" [@@mel.send]
  external remove : 'a t -> int -> unit = "delete" [@@mel.send]
  external length : 'a t -> int = "size" [@@mel.get]
  external for_each : 'a t -> (('a -> int -> unit) [@mel.uncurry]) -> unit
    = "forEach" [@@mel.send]

  (* An explicit None in the rollback journal means the node was created
     in this batch. It must remain distinct from an absent entry. *)
  let find_opt table id = if mem table id then Some (get table id) else None
  let iter f table = for_each table (fun value key -> f key value)
  let fold f table init =
    let acc = ref init in
    iter (fun key value -> acc := f key value !acc) table;
    !acc
end

(** Mirror of the runtime tree plus the history needed for generation checks
    and query APIs. Node records are updated functionally (the table entry is
    replaced); the table itself is mutable. *)
type 'platform retained_store = {
  retained_nodes : 'platform retained_node Node_table.t;
  (* Before-images of nodes this batch mutated. Absent keys are unchanged,
     so callers fall back to [retained_nodes] instead of copying the store. *)
  mutable retained_prior : 'platform retained_node option Node_table.t;
  mutable retained_generation : int;
}

type web_virtual_list = {
  refresh_virtual : unit -> unit;
  resize_virtual_row : int -> unit;
  dispose_virtual : unit -> unit;
  virtual_row_live : int -> bool;
  virtual_live_rows : unit -> int list;
}

type web_svg_tag = Svg_path | Svg_rect | Svg_circle | Svg_ellipse | Svg_line | Svg_polyline | Svg_polygon

type web_svg_attribute =
  | Svg_d | Svg_points | Svg_x | Svg_y | Svg_x1 | Svg_y1 | Svg_x2 | Svg_y2
  | Svg_cx | Svg_cy | Svg_r | Svg_rx | Svg_ry | Svg_width | Svg_height
  | Svg_fill | Svg_stroke | Svg_stroke_width | Svg_stroke_linecap
  | Svg_stroke_linejoin | Svg_stroke_miterlimit | Svg_fill_rule | Svg_clip_rule
  | Svg_opacity | Svg_fill_opacity | Svg_stroke_opacity | Svg_transform
  | Svg_stroke_dasharray | Svg_stroke_dashoffset

type web_svg_icon = {
  svg_view_box : string;
  svg_filled : bool;
  svg_shapes : (web_svg_tag * (web_svg_attribute * string) list) list;
}

type web_app_icon = Icon_url of string | Icon_svg of web_svg_icon

type web_renderer = {
  web_store : web_node retained_store;
  web_document : Dom.document;
  web_host : web_node;
  web_portal_root : web_node;
  web_portal_nodes : (int, web_node) Hashtbl.t;
  web_simulator_platform : operating_system option ref;
  web_simulator_device : web_simulator_device option ref;
  web_simulator_keyboard_visible : bool ref;
  web_toast_viewport : web_node;
  web_event_handler : (event -> bool) ref;
  web_app_icons : string String_map.t;
  web_resolve_app_icon : string -> web_app_icon option;
  web_inline_icons : (int, web_node * web_node) Hashtbl.t;
  web_images : (int, web_image_resource) Hashtbl.t;
  web_media_surfaces : (int, web_image_resource) Hashtbl.t;
  web_cleanups : (int, unit -> unit) Hashtbl.t;
  web_menu_trigger_activation_cleanups : (int, (unit -> unit) ref) Hashtbl.t;
  web_virtual_lists : (int, web_virtual_list) Hashtbl.t;
  web_lists : (int, bool -> unit) Hashtbl.t;
  web_mounted_roots : (int, web_node) Hashtbl.t;
  web_pointer_cleanups : (int, pointer_binding * (unit -> unit)) Hashtbl.t;
  web_focus_within_observers : (int, (unit -> unit) * (unit -> unit)) Hashtbl.t;
  web_layers : Lui_web_layers.t;
  web_modal_return_focus : web_node option ref;
  web_modal_focus_returns : (int, web_node) Hashtbl.t;
  web_open_tooltip : int option ref;
  web_tooltip_warm : bool ref;
  web_open_context_menu : int option ref;
  web_splits : (int, web_split_state) Hashtbl.t;
  (* detach functions for the context-menu host listener bundle, keyed by
     host node id — only nodes that actually have a ContextMenu child pay
     for the wiring *)
  web_context_hosts : (int, unit -> unit) Hashtbl.t;
  (* container ids with a pending initial-highlight timer — each timer
     runs a full querySelectorAll scan, so multi-item mounts share one *)
  web_menu_highlights : (int, unit) Hashtbl.t;
  web_appear_pending : (int, unit) Hashtbl.t;
  web_appear_seen : (int, unit) Hashtbl.t;
  web_appear_timer : Js.Global.timeoutId option ref;
  web_environment_observers : (int, unit -> unit) Hashtbl.t;
  web_frame_observers : (int, unit -> unit) Hashtbl.t;
  web_frame_last : (int, float * float * float * float) Hashtbl.t;
  web_frame_timer : Js.Global.timeoutId option ref;
  web_layout_cleanups : (int, unit -> unit) Hashtbl.t;
  web_extension_registry : Lui_extension.extension_registry;
  web_extension_adapters : (string, web_extension_adapter) Hashtbl.t;
}
