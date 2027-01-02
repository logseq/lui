(* Element DSL: typed constructors returning mount closures, e.g.
     row ~gap:4 [ child ] *)

open Lui_protocol

module Tokens = Lui_tokens
module Layout = Lui_layout_spec
module Responsive = Lui_responsive

type text_role = [ `display | `title | `headline | `subheadline | `body | `caption | `footnote | `code ]

type +'kind el = Lui_ui.ui_context -> int option -> int
type general = [ `general ]
type t = general el
type list_slot =
  [ `general | `step | `timeline_item | `bottom_tab | `table_row | `table_cell
  | `radio | `swipe_action | `dropdown_menu_item | `context_menu_item
  | `toolbar_item | `list_section_item | `tree_item ]
type optional_slot = [ list_slot | `input_group_actions ]

type pointer_detail = Lui_protocol.pointer_detail
type toggle_detail = Lui_event_payloads.toggle_detail = { checked : bool; modifiers : int }
type navigation_key = Lui_event_payloads.navigation_key = { key : string; shift : bool }
type scroll_completed = Lui_event_payloads.scroll_completed = { token : int; outcome : string }
type range = Lui_event_payloads.range = { first : int; last : int }
type scroll_edges = Lui_event_payloads.scroll_edges = { at_start : bool; at_end : bool }
type navigation = Lui_event_payloads.navigation = Previous | Next | Key of navigation_key
type selection = Lui_event_payloads.selection = { anchor : int; head : int }
type edit = Lui_event_payloads.edit = { from_ : int; to_ : int; insert : string }
type frame = Lui_event_payloads.frame = { x : float; y : float; width : float; height : float }
type visible_range = Lui_event_payloads.visible_range = Range of range | Edges of scroll_edges

(* Closed vocabularies from the wire schema: fixed-value props are typed as
   polymorphic variants so invalid values fail [dune build] instead of
   erroring inside [emit_patch] at emit time. [icon] also accepts
   [`app of string] for application-registered SF Symbol names. *)

type variant =
  [ `default | `primary | `secondary | `outline | `ghost | `destructive ]

type button_size = [ `default | `sm | `lg ]
type control_size = [ button_size | `icon ]
type text_size = [ `heading | `display ]
type cell_size = [ control_size | text_size ]
type main_alignment = [ `start | `center | `end_ | `space_between ]
type cross_alignment = [ `stretch | `start | `center | `end_ ]
type image_fit = [ `fit | `fill ]
type text_alignment = [ `start | `center | `end_ ]
type orientation = [ `horizontal | `vertical ]
type icon_placement = [ `leading | `trailing | `top ]
type anchor = [ `above | `below | `left | `right ]
type anchor_alignment = [ `start | `center | `end_ | `stretch ]
type edge = [ `top | `bottom | `leading | `trailing ]

type alignment =
  [ `top_leading | `top | `top_trailing
  | `leading | `center | `trailing
  | `bottom_leading | `bottom | `bottom_trailing ]

type frame_axes =
  [ `horizontal | `vertical | `both
  | `min_horizontal | `min_vertical | `min_both ]

type resize_easing = [ `linear | `standard | `emphasized | `spring ]
type role = [ `treeitem | `navigation | `navigation_heading ]
type list_style = [ `plain | `inset | `inset_grouped ]
type scroll_anchor = [ `top | `center | `bottom | `nearest ]
type separator_visibility = [ `visible | `hidden ]

(* Platform vocabulary re-exported from [Lui_protocol] so view code can
   match on [Lui_ui.platform] / [Lui_ui.host] results without opening
   the wire-protocol module. *)
type operating_system = Lui_protocol.operating_system =
  | GenericOS
  | WebOS
  | MacOS
  | IOS
  | AndroidOS
  | LinuxOS
  | WindowsOS

type host_kind = Lui_protocol.host_kind =
  | GenericHost
  | WebHost
  | SwiftUIHost
  | KotlinHost

type image_loading = [ `eager | `lazy_ ]

type referrer_policy =
  [ `no_referrer | `origin | `strict_origin_when_cross_origin | `unsafe_url ]

type link_target = [ `self_ | `blank ]
type cursor = [ `default | `pointer | `text ]
type user_select = [ `none | `text ]

type display =
  [ `contents | `none | `block | `inline | `inline_block | `inline_flex ]

type flex_wrap = [ `nowrap | `wrap ]

type list_marker = [ `none | `disc | `decimal ]
type input_kind = [ `text | `color | `time ]
type popover_role = [ `dialog | `menu ]
type swipe_edge = [ `leading | `trailing ]

type paint_path_command = Lui_paint_ops.path_command
type paint_stroke_cap = Lui_paint_ops.stroke_cap
type paint_stroke_join = Lui_paint_ops.stroke_join
type paint_stroke_path = Lui_paint_ops.stroke_path
type paint_fill_path = Lui_paint_ops.fill_path
type paint_operation = Lui_paint_ops.operation

let stroke_path ~commands ~color ~width ~cap ~join =
  Lui_paint_ops.Stroke_path {
    Lui_paint_ops.stroke_commands = commands;
    stroke_color = color;
    stroke_width = width;
    stroke_cap = cap;
    stroke_join = join;
  }

let fill_path ~commands ~color =
  Lui_paint_ops.Fill_path {
    Lui_paint_ops.fill_commands = commands;
    fill_color = color;
  }

(* Semantic tag families match [Lui_protocol.element_tag_supported]. *)
type heading_level = [ `h1 | `h2 | `h3 | `h4 | `h5 | `h6 ]
type toolbar_placement = [ `automatic | `bottom | `navigation | `principal | `primary_action | `secondary_action | `status | `confirmation_action | `cancellation_action | `destructive_action | `top_bar_leading | `top_bar_trailing ]
type sheet_sizing = [ `form | `fitted | `page ]
type font_style = [ `normal | `italic | `oblique ]
type white_space = [ `normal | `nowrap | `pre_wrap | `pre_line ]
type text_overflow = [ `clip | `ellipsis ]
type overflow = [ `visible | `hidden | `auto ]
type phrasing_tag = [ `Span | `Em | `Strong | `B | `I | `U | `S | `Del | `Mark | `Small | `Code | `Kbd | `Sub | `Sup | `Pre ]
type heading_tag = [ `H1 | `H2 | `H3 | `H4 | `H5 | `H6 ]
type paragraph_tag = [ `P | `Span | `Div | `Pre ]
type label_tag = [ `Label | `Span | `Div ]
type list_container_tag = [ `Div | `Ul | `Ol ]
type row_tag = [ `Div | `Li ]

type anchor_source =
  | Parent
  | Target of string
  | Rect of { x : float; y : float; width : float; height : float }

type popover_target =
  | Cover
  | At of float * float
  | At_target of { x : float; y : float; owner : string }
  | Anchor of {
      side : anchor;
      source : anchor_source;
      align : anchor_alignment;
      offset : float;
      align_offset : float;
    }

type dropdown_target =
  | Menu_default
  | Menu_at of float * float
  | Menu_anchor of {
      side : anchor;
      align : anchor_alignment;
      offset : float;
    }

type split_sizing = Fraction of float | First_width of float

type split_motion = {
  duration_ms : int;
  easing : resize_easing;
  origin : float option;
}


(** [~source] of [file_picker]: [`files] presents a document importer,
    [`photos] the photo library, [`camera] live capture (iOS only —
    other platforms answer the request with a cancel event). *)
type file_picker_source = [ `files | `photos | `camera ]

(** [~request] / [~completion] of [file_picker]: an opaque token echoed back
    in [picked] payloads. String tokens cover UUID-style identifiers; int
    tokens cover counters. *)
type file_picker_token = [ `String of string | `Int of int ]

type icon =
  [ `alert | `archive | `arrow_down | `arrow_right | `arrow_up | `check | `check_circle | `chevron_down | `chevron_left | `chevron_right | `chevron_up | `circle_dot | `clock | `copy | `download | `edit | `ellipsis | `external_link | `eye | `file_text | `folder | `folder_open | `git_branch | `git_merge | `git_pull_request | `info | `menu | `mic | `moon | `music | `panel_left | `panel_right | `pause | `play | `plus | `refresh_cw | `repeat | `save | `search | `send | `settings | `shuffle | `skip_back | `skip_forward | `sun | `terminal | `trash | `volume | `wrench | `x | `x_circle
  | `app of string ]

(* Element kinds the schema restricts to specific parents: these types are
   abstract in the .mli so [stepper], [timeline], [bottom_tabs], [table],
   [table_row], [radio_group] and [input_group] can require them and illegal
   nesting fails at compile time. *)

type step_el = [ `step ] el
type timeline_item_el = [ `timeline_item ] el
type bottom_tab_el = [ `bottom_tab ] el
type table_row_el = [ `table_row ] el
type table_cell_el = [ `table_cell ] el
type radio_el = [ `radio ] el
type input_group_actions_el = [ `input_group_actions ] el
type swipe_action_el = [ `swipe_action ] el
type dropdown_menu_item_el = [ `dropdown_menu_item ] el
type context_menu_item_el = [ `context_menu_item ] el
type toolbar_el = [ `toolbar_item ] el
type list_section_item_el = [ `list_section_item ] el
type tree_el = [ `tree_item ] el
type dropdown_menu_el = [ `dropdown_menu ] el

(* Children slot of leaf elements: the only inhabitant is [[]], so any real
   child fails [dune build] instead of being rejected by the schema at emit. *)
type nothing = |

let variant_value : variant -> string = function
  | `default -> "default"
  | `primary -> "primary"
  | `secondary -> "secondary"
  | `outline -> "outline"
  | `ghost -> "ghost"
  | `destructive -> "destructive"

let button_size_value : button_size -> string = function
  | `default -> "default"
  | `sm -> "sm"
  | `lg -> "lg"

let control_size_value : control_size -> string = function
  | #button_size as size -> button_size_value size
  | `icon -> "icon"

let text_size_value : text_size -> string = function
  | `heading -> "heading"
  | `display -> "display"

let image_fit_value : image_fit -> string = function
  | `fit -> "fit"
  | `fill -> "fill"

let cell_size_value : cell_size -> string = function
  | #control_size as size -> control_size_value size
  | #text_size as size -> text_size_value size

let main_alignment_value : main_alignment -> string = function
  | `start -> "start"
  | `center -> "center"
  | `end_ -> "end"
  | `space_between -> "space_between"

let cross_alignment_value : cross_alignment -> string = function
  | `stretch -> "stretch"
  | `start -> "start"
  | `center -> "center"
  | `end_ -> "end"

let text_alignment_value : text_alignment -> string = function
  | `start -> "start"
  | `center -> "center"
  | `end_ -> "end"

let orientation_value : orientation -> string = function
  | `horizontal -> "horizontal"
  | `vertical -> "vertical"

let icon_placement_value : icon_placement -> string = function
  | `leading -> "leading"
  | `trailing -> "trailing"
  | `top -> "top"

let anchor_value : anchor -> string = function
  | `above -> "above"
  | `below -> "below"
  | `left -> "left"
  | `right -> "right"

let anchor_alignment_value : anchor_alignment -> string = function
  | `center -> "center"
  | `start -> "start"
  | `end_ -> "end"
  | `stretch -> "stretch"

let edge_value : edge -> string = function
  | `top -> "top"
  | `bottom -> "bottom"
  | `leading -> "leading"
  | `trailing -> "trailing"

let alignment_value : alignment -> string = function
  | `top_leading -> "top-leading"
  | `top -> "top"
  | `top_trailing -> "top-trailing"
  | `leading -> "leading"
  | `center -> "center"
  | `trailing -> "trailing"
  | `bottom_leading -> "bottom-leading"
  | `bottom -> "bottom"
  | `bottom_trailing -> "bottom-trailing"

let frame_axes_value : frame_axes -> string = function
  | `horizontal -> "horizontal"
  | `vertical -> "vertical"
  | `both -> "both"
  | `min_horizontal -> "min-horizontal"
  | `min_vertical -> "min-vertical"
  | `min_both -> "min-both"

let resize_easing_value : resize_easing -> string = function
  | `linear -> "linear"
  | `standard -> "standard"
  | `emphasized -> "emphasized"
  | `spring -> "spring"

let role_value : role -> string = function
  | `treeitem -> "treeitem"
  | `navigation -> "navigation"
  | `navigation_heading -> "navigation-heading"

let list_style_value : list_style -> string = function
  | `plain -> "plain"
  | `inset -> "inset"
  | `inset_grouped -> "inset-grouped"

let scroll_anchor_value : scroll_anchor -> string = function
  | `top -> "top"
  | `center -> "center"
  | `bottom -> "bottom"
  | `nearest -> "nearest"

let separator_value : separator_visibility -> string = function
  | `visible -> "visible"
  | `hidden -> "hidden"

let image_loading_value : image_loading -> string = function
  | `eager -> "eager"
  | `lazy_ -> "lazy"

let referrer_policy_value : referrer_policy -> string = function
  | `no_referrer -> "no-referrer"
  | `origin -> "origin"
  | `strict_origin_when_cross_origin -> "strict-origin-when-cross-origin"
  | `unsafe_url -> "unsafe-url"

let link_target_value : link_target -> string = function
  | `self_ -> "_self"
  | `blank -> "_blank"

let display_value : display -> string = function
  | `contents -> "contents"
  | `none -> "none"
  | `block -> "block"
  | `inline -> "inline"
  | `inline_block -> "inline-block"
  | `inline_flex -> "inline-flex"

let flex_wrap_value : flex_wrap -> string = function
  | `nowrap -> "nowrap"
  | `wrap -> "wrap"

let list_marker_value : list_marker -> string = function
  | `none -> "none"
  | `disc -> "disc"
  | `decimal -> "decimal"

let input_kind_value : input_kind -> string = function
  | `text -> "text"
  | `color -> "color"
  | `time -> "time"

let popover_role_value : popover_role -> string = function
  | `dialog -> "dialog"
  | `menu -> "menu"

let swipe_edge_value : swipe_edge -> string = function
  | `leading -> "leading"
  | `trailing -> "trailing"

let heading_level_value : heading_level -> int = function
  | `h1 -> 1
  | `h2 -> 2
  | `h3 -> 3
  | `h4 -> 4
  | `h5 -> 5
  | `h6 -> 6

let toolbar_placement_value : toolbar_placement -> string = function
  | `automatic -> "automatic"
  | `bottom -> "bottom"
  | `navigation -> "navigation"
  | `principal -> "principal"
  | `primary_action -> "primary-action"
  | `secondary_action -> "secondary-action"
  | `status -> "status"
  | `confirmation_action -> "confirmation-action"
  | `cancellation_action -> "cancellation-action"
  | `destructive_action -> "destructive-action"
  | `top_bar_leading -> "top-bar-leading"
  | `top_bar_trailing -> "top-bar-trailing"

let sheet_sizing_value : sheet_sizing -> string = function
  | `form -> "form"
  | `fitted -> "fitted"
  | `page -> "page"

let font_style_value : font_style -> string = function
  | `normal -> "normal"
  | `italic -> "italic"
  | `oblique -> "oblique"

let white_space_value : white_space -> string = function
  | `normal -> "normal"
  | `nowrap -> "nowrap"
  | `pre_wrap -> "pre-wrap"
  | `pre_line -> "pre-line"

let text_overflow_value : text_overflow -> string = function
  | `clip -> "clip"
  | `ellipsis -> "ellipsis"

let overflow_value : overflow -> string = function
  | `visible -> "visible"
  | `hidden -> "hidden"
  | `auto -> "auto"

let phrasing_tag_value : phrasing_tag -> string = function
  | `Span -> "span"
  | `Em -> "em"
  | `Strong -> "strong"
  | `B -> "b"
  | `I -> "i"
  | `U -> "u"
  | `S -> "s"
  | `Del -> "del"
  | `Mark -> "mark"
  | `Small -> "small"
  | `Code -> "code"
  | `Kbd -> "kbd"
  | `Sub -> "sub"
  | `Sup -> "sup"
  | `Pre -> "pre"

let heading_tag_value : heading_tag -> string = function
  | `H1 -> "h1"
  | `H2 -> "h2"
  | `H3 -> "h3"
  | `H4 -> "h4"
  | `H5 -> "h5"
  | `H6 -> "h6"

let paragraph_tag_value : paragraph_tag -> string = function
  | `P -> "p"
  | `Span -> "span"
  | `Div -> "div"
  | `Pre -> "pre"

let label_tag_value : label_tag -> string = function
  | `Label -> "label"
  | `Span -> "span"
  | `Div -> "div"

let list_container_tag_value : list_container_tag -> string = function
  | `Div -> "div"
  | `Ul -> "ul"
  | `Ol -> "ol"

let row_tag_value : row_tag -> string = function
  | `Div -> "div"
  | `Li -> "li"

let file_picker_source_value : file_picker_source -> string = function
  | `files -> "files"
  | `photos -> "photos"
  | `camera -> "camera"

let file_picker_token_wire_value
    : file_picker_token -> Lui_protocol.wire_value
  = function
  | `String value -> Lui_protocol.StringValue value
  | `Int value -> Lui_protocol.IntValue value

let icon_value : icon -> string = function
  | `app name -> "app:" ^ name
  | `alert -> "alert"
  | `archive -> "archive"
  | `arrow_down -> "arrow-down"
  | `arrow_right -> "arrow-right"
  | `arrow_up -> "arrow-up"
  | `check -> "check"
  | `check_circle -> "check-circle"
  | `chevron_down -> "chevron-down"
  | `chevron_left -> "chevron-left"
  | `chevron_right -> "chevron-right"
  | `chevron_up -> "chevron-up"
  | `circle_dot -> "circle-dot"
  | `clock -> "clock"
  | `copy -> "copy"
  | `download -> "download"
  | `edit -> "edit"
  | `ellipsis -> "ellipsis"
  | `external_link -> "external-link"
  | `eye -> "eye"
  | `file_text -> "file-text"
  | `folder -> "folder"
  | `folder_open -> "folder-open"
  | `git_branch -> "git-branch"
  | `git_merge -> "git-merge"
  | `git_pull_request -> "git-pull-request"
  | `info -> "info"
  | `menu -> "menu"
  | `mic -> "mic"
  | `moon -> "moon"
  | `music -> "music"
  | `panel_left -> "panel-left"
  | `panel_right -> "panel-right"
  | `pause -> "pause"
  | `play -> "play"
  | `plus -> "plus"
  | `refresh_cw -> "refresh-cw"
  | `repeat -> "repeat"
  | `save -> "save"
  | `search -> "search"
  | `send -> "send"
  | `settings -> "settings"
  | `shuffle -> "shuffle"
  | `skip_back -> "skip-back"
  | `skip_forward -> "skip-forward"
  | `sun -> "sun"
  | `terminal -> "terminal"
  | `trash -> "trash"
  | `volume -> "volume"
  | `wrench -> "wrench"
  | `x -> "x"
  | `x_circle -> "x-circle"

let mount context ?parent element = element context parent

let custom build : t = build

let scoped build : 'kind el = fun context parent -> build context context parent

(* Signal conveniences for view code: `map f src`, `sample src`,
   `src >|= f`, `const` — short spellings for the reactive props. *)

let reactive = Signal.map

let map = Signal.map

let sample = Signal.sample

let ( >|= ) source f = Signal.map f source

let get = Signal.get

let get_state = Signal.get_state

let owned_map context project source =
  Lui_ui.map context project source

let attach context parent node =
  match parent with
  | Some parent -> Lui_ui.append context parent node
  | None -> ()

type error_diagnostic = {
  exception_ : exn;
  message : string;
  state_path : string;
  phase : [ `Mount | `Update ];
}

let error_boundary ~fallback child : t =
 fun context parent ->
  let application = context.Lui_ui.ui_application in
  let anchor = Lui_ui.box context in
  Lui_ui.string_property context anchor DisplayValue "contents";
  attach context parent anchor;
  let content = Lui_ui.child_context context (Lui_ui.owner_name context "error-boundary") in
  let failed = ref false and running = ref false and mounted = ref false in
  let publication_checkpoint = ref None in
  let checkpoint () =
    match !publication_checkpoint with
    | Some saved when Lui_runtime.boundary_savepoint_valid application saved -> saved
    | _ ->
        let saved = Lui_runtime.boundary_savepoint application in
        if !mounted then begin
          publication_checkpoint := Some saved;
          (* Effects run before the next publication, after this observer wave. *)
          Signal.enqueue_effect context.Lui_ui.ui_scheduler (fun () ->
            publication_checkpoint := None)
        end;
        saved
  in
  let protect action =
    context.Lui_ui.ui_protect (fun () ->
      if not !failed then
        if !running then action ()
        else begin
          let saved = checkpoint () in
          running := true;
          Fun.protect ~finally:(fun () -> running := false) (fun () ->
            try action () with exception_ ->
              failed := true;
              Lui_runtime.rollback_boundary application saved;
              let recovery_start = Lui_runtime.boundary_savepoint application in
              (try Signal.dispose_scope content.Lui_ui.ui_scope with _ -> ());
              List.iter (fun node ->
                match Hashtbl.find_opt application.Lui_runtime.event_handlers node with
                | None -> ()
                | Some handlers ->
                    application.Lui_runtime.runtime_handler_count :=
                      !(application.Lui_runtime.runtime_handler_count) - List.length handlers;
                    Lui_runtime.journal_list application Lui_runtime.Handler_member
                      application.Lui_runtime.event_handlers node
                      (fun handler -> handler.Lui_runtime.handler_id) [])
                (Lui_runtime.collect_subtree_nodes application.Lui_runtime.runtime_children
                  (Lui_runtime.canonical_node application anchor));
              List.iter (Lui_runtime.drop_subtree application)
                (Lui_runtime.children application anchor);
              let diagnostic = {
                exception_; message = Printexc.to_string exception_;
                state_path = content.Lui_ui.ui_state_path;
                phase = if !mounted then `Update else `Mount;
              } in
              Printf.eprintf "LUI error boundary: path=%s phase=%s exception=%s\n%!"
                diagnostic.state_path (if !mounted then "update" else "mount") diagnostic.message;
              let recovery = Lui_ui.child_context context
                (Lui_ui.owner_name context "error-fallback") in
              ignore (fallback diagnostic recovery (Some anchor));
              Signal.mount recovery.Lui_ui.ui_scope;
              Lui_runtime.commit_boundary_recovery ~anchor application recovery_start)
        end)
  in
  let content = { content with Lui_ui.ui_protect = protect } in
  Signal.on_dispose context.Lui_ui.ui_scope (fun () ->
    failed := true;
    publication_checkpoint := None);
  protect (fun () ->
    let container = Lui_ui.box content in
    Lui_ui.string_property content container DisplayValue "contents";
    attach content (Some anchor) container;
    ignore (child content (Some container));
    Signal.mount content.Lui_ui.ui_scope);
  mounted := true;
  anchor

let enable context node property =
  if Lui_protocol.property_supported (Lui_ui.node_kind context node) property
  then Lui_ui.bool_property context node property true

let mount_children context node children =
  List.iter (fun child -> ignore (child context (Some node))) children

(* Element adapters for dynamic structure: these mount reactive content
   under their parent node and return the parent as their (unused) node. *)

let dynamic mount : t =
 fun context parent ->
  match parent with
  | Some node ->
    ignore (mount context node);
    node
  | None ->
    (* Root dynamics need an anchor. *)
    let anchor = Lui_ui.box context in
    Lui_ui.string_property context anchor DisplayValue "contents";
    ignore (mount context anchor);
    anchor

let default_subtree_equal left right =
  left == right || (try left = right with Invalid_argument _ -> false)

let dyn ?(equal = default_subtree_equal) f (source : 'a Signal.signal) : 'kind el =
 fun context parent ->
  dynamic
    (fun context node ->
       Lui_dynamic.switch_range context node source equal
         (fun branch_context value -> f value branch_context (Some node)))
    context parent

let if_ ~test (children : 'kind el) : 'kind el =
 fun context parent ->
  dynamic
    (fun context node ->
       Lui_dynamic.conditional_range context node test
         (fun branch_context ->
           children branch_context (Some node)))
    context parent

let keyed ~source ~key ~cmp ~mount : 'kind el =
 fun context parent ->
  dynamic
    (fun context node ->
       Lui_dynamic.keyed_range context node source key cmp
         (fun item_context item_source ->
            mount item_source item_context (Some node)))
    context parent

let virtual_rows ?scroll_key ~source ~key ~cmp ~mount () : t =
 fun context parent ->
  match parent with
  | None -> invalid_arg "virtual_rows requires a virtual-list parent"
  | Some node ->
    let viewport = Hashtbl.find_opt
      context.Lui_ui.ui_application.Lui_runtime.runtime_virtual_sources node in
    ignore (Lui_dynamic.virtual_rows ?viewport ?scroll_key context node source key cmp
      (fun item_context item_source -> mount item_source item_context None));
    node

(* Every *_el is a t underneath, so the same keyed collection mounts
   children directly under the restricted parent; the .mli signatures
   are what pin each variant's item type. *)
let keyed_step = keyed
let keyed_timeline_item = keyed
let keyed_bottom_tab = keyed
let keyed_table_row = keyed
let keyed_table_cell = keyed
let keyed_radio = keyed
let keyed_swipe_action = keyed

let press send action () = ignore (send action)

let on_input send wrap text = ignore (send (wrap text))

let on_event context node predicate handler =
  Lui_ui.on_event context node (fun event ->
      if predicate event then handler event)

let typed_handler name decode handler event =
  match decode event with
  | Some payload -> handler payload
  | None -> Printf.eprintf "LUI event: malformed %s payload; skipping handler\n%!" name

let is_press = function
  | Press _ | PressModifiers _ -> true
  | _ -> false
let is_long_press = function LongPress _ -> true | _ -> false
let is_double_press = function DoublePress _ -> true | _ -> false
let is_change = function Change _ -> true | _ -> false
let is_input = function TextChanged _ -> true | _ -> false
let is_selection_change = function SelectionChanged _ -> true | _ -> false

let is_edit = function TextEdit _ -> true | _ -> false
let is_navigate = function
  | NavigatePrevious _ | NavigateNext _ | NavigationKey _ -> true
  | _ -> false
let is_submit = function Submit _ -> true | _ -> false
let is_toggle = function ToggleChanged _ -> true | _ -> false
let is_toggle_detail = function ToggleChangedDetail _ -> true | _ -> false
let is_dismiss = function Dismiss _ -> true | _ -> false
let is_picked = function Picked _ -> true | _ -> false
let is_load = function Load _ -> true | _ -> false
let is_appear = function Appear _ -> true | _ -> false
let is_resize = function ValueChanged _ -> true | _ -> false
let is_scroll_completed = function ScrollCompleted _ -> true | _ -> false
let is_scroll_phase = function ScrollPhase _ -> true | _ -> false
let is_visible_range = function
  | VisibleRange _ | ScrollEdges _ -> true
  | _ -> false

(* Fail loudly when a handler is registered for an event the node kind can
   never emit. Dispatch rejects such events anyway, so a registration that
   cannot fire is a bug — without this check it fails silently (e.g. a
   Press handler on a kind the backend never wires up). Mirrors
   [Lui_runtime.dispatch]'s admission check, evaluated at mount time once
   the node's initial properties are in place. *)
let pointer_detail_probe =
  { x = 0.; y = 0.; modifiers = 0; button = 0; target_class = "" }

let require_event_supported context node event label =
  let kind = Lui_ui.node_kind context node in
  let properties =
    match
      Hashtbl.find_opt
        context.Lui_ui.ui_application.Lui_runtime.runtime_properties node
    with
    | Some current -> current
    | None -> Property_map.empty
  in
  if
    not (Lui_protocol.event_supported_for_properties kind properties event)
  then
    invalid_arg
      (Printf.sprintf "%s handler is unsupported by node kind %s" label
         (Lui_wire_schema.node_kind_name kind))

let register_press context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (Press node) "press";
  ignore (on_event context node is_press (typed_handler "on_press" Lui_event_payloads.on_press handler))

let register_long_press context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (LongPress node) "long-press";
  ignore (on_event context node is_long_press (typed_handler "on_long_press" Lui_event_payloads.on_long_press handler))

let register_double_press context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (DoublePress node) "double-press";
  ignore (on_event context node is_double_press (typed_handler "on_double_press" Lui_event_payloads.on_double_press handler))

let register_change context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (Change node) "change";
  ignore (on_event context node is_change (typed_handler "on_change" Lui_event_payloads.on_change handler))

let register_input context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (TextChanged (node, "")) "input";
  ignore (on_event context node is_input (typed_handler "on_input" Lui_event_payloads.on_input handler))

let register_selection_change context node handler =
  enable context node SelectionEnabled;
  require_event_supported context node (SelectionChanged (node, 0, 0)) "selection-change";
  ignore (on_event context node is_selection_change (typed_handler "on_selection_change" Lui_event_payloads.on_selection_change handler))

let register_edit context node handler =
  enable context node EditEnabled;
  require_event_supported context node (TextEdit (node, 0, 0, "")) "edit";
  ignore (on_event context node is_edit (typed_handler "on_edit" Lui_event_payloads.on_edit handler))

let register_submit context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (Submit node) "submit";
  ignore (on_event context node is_submit (typed_handler "on_submit" Lui_event_payloads.on_submit handler))

let register_navigate context node handler =
  enable context node NavigateEnabled;
  let event = if List.mem (Lui_ui.node_kind context node) [Button; Row; Box]
    then NavigationKey (node,"ArrowRight",false) else NavigateNext node in
  require_event_supported context node event "navigate";
  on_event context node is_navigate (typed_handler "on_navigate" Lui_event_payloads.on_navigate handler)

let register_navigation_key context node handler =
  let textarea = Lui_ui.node_kind context node = Textarea in
  enable context node (if textarea then NavigationKeyEnabled else NavigateEnabled);
  let probe = if textarea then "Enter" else "ArrowRight" in
  require_event_supported context node
    (NavigationKey (node, probe, false)) "navigation-key";
  ignore (on_event context node
    (function NavigationKey _ -> true | _ -> false)
    (typed_handler "on_navigation_key" Lui_event_payloads.on_navigation_key handler))

let register_toggle context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (ToggleChanged (node, false)) "toggle";
  ignore (on_event context node is_toggle (typed_handler "on_toggle" Lui_event_payloads.on_toggle handler))

let register_toggle_detail context node handler =
  enable context node PointerEnabled;
  enable context node ToggleDetailEnabled;
  require_event_supported context node (ToggleChangedDetail (node, false, 0)) "toggle-detail";
  ignore (on_event context node is_toggle_detail (typed_handler "on_toggle_detail" Lui_event_payloads.on_toggle_detail handler))

let register_dismiss context node handler =
  require_event_supported context node (Dismiss node) "dismiss";
  ignore (on_event context node is_dismiss (typed_handler "on_dismiss" Lui_event_payloads.on_dismiss handler))

let register_picked context node handler =
  require_event_supported context node (Picked (node, "")) "picked";
  ignore (on_event context node is_picked (typed_handler "on_picked" Lui_event_payloads.on_picked handler))

let register_load context node handler =
  require_event_supported context node (Load node) "load";
  ignore (on_event context node is_load (typed_handler "on_load" Lui_event_payloads.on_load handler))

let appear_handler context node handler =
  enable context node AppearEnabled;
  ignore (on_event context node is_appear (typed_handler "on_appear" Lui_event_payloads.on_appear handler))

let is_frame = function FrameChanged _ -> true | _ -> false

let register_frame context node handler =
  enable context node FrameEnabled;
  require_event_supported context node (FrameChanged (node, 0., 0., 0., 0.)) "frame";
  ignore (on_event context node is_frame (typed_handler "on_frame" Lui_event_payloads.on_frame handler))

let register_resize context node handler =
  enable context node ChangeEnabled;
  require_event_supported context node (ValueChanged (node, 0.)) "resize";
  ignore (on_event context node is_resize (typed_handler "on_resize" Lui_event_payloads.on_resize handler))

let register_scroll_completed context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (ScrollCompleted (node, 0, ""))
    "scroll-completed";
  ignore (on_event context node is_scroll_completed (typed_handler "on_scroll_completed" Lui_event_payloads.on_scroll_completed handler))

let register_visible_range context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (VisibleRange (node, 0, 0))
    "visible-range";
  ignore (on_event context node is_visible_range (typed_handler "on_visible_range" Lui_event_payloads.on_visible_range handler))

let register_scroll_phase context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (ScrollPhase (node, "idle"))
    "scroll-phase";
  ignore (on_event context node is_scroll_phase (typed_handler "on_scroll_phase" Lui_event_payloads.on_scroll_phase handler))

let is_press_detail = function PressDetail _ -> true | _ -> false
let is_pointer_down = function PointerDown _ -> true | _ -> false
let is_pointer_up = function PointerUp _ -> true | _ -> false
let is_pointer_move = function PointerMove _ -> true | _ -> false
let is_pointer_cancel = function PointerCancel _ -> true | _ -> false
let is_pointer_enter = function PointerEnter _ -> true | _ -> false
let is_pointer_leave = function PointerLeave _ -> true | _ -> false
let is_context_menu_press = function
  | ContextMenuPress _ -> true
  | _ -> false

let register_press_detail context node handler =
  enable context node PointerEnabled;
  enable context node PressEnabled;
  require_event_supported context node
    (PressDetail (node, pointer_detail_probe))
    "press-detail";
  ignore (on_event context node is_press_detail (typed_handler "on_press_detail" Lui_event_payloads.on_press_detail handler))

let register_pointer_down context node handler =
  enable context node PointerDownEnabled;
  enable context node PointerEnabled;
  require_event_supported context node
    (PointerDown (node, pointer_detail_probe))
    "pointer-down";
  ignore (on_event context node is_pointer_down (typed_handler "on_pointer_down" Lui_event_payloads.on_pointer_down handler))

let register_pointer_up context node handler =
  enable context node PointerEnabled;
  require_event_supported context node
    (PointerUp (node, pointer_detail_probe))
    "pointer-up";
  ignore (on_event context node is_pointer_up (typed_handler "on_pointer_up" Lui_event_payloads.on_pointer_up handler))

let register_pointer_move context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (PointerMove (node, pointer_detail_probe)) "pointer-move";
  ignore (on_event context node is_pointer_move (typed_handler "on_pointer_move" Lui_event_payloads.on_pointer_move handler))

let register_pointer_cancel context node handler =
  enable context node PointerEnabled;
  require_event_supported context node (PointerCancel (node, pointer_detail_probe)) "pointer-cancel";
  ignore (on_event context node is_pointer_cancel (typed_handler "on_pointer_cancel" Lui_event_payloads.on_pointer_cancel handler))

let register_focus_within context node handler =
  Lui_ui.bool_property context node FocusWithinEnabled true;
  Lui_ui.on_event context node (function
    | FocusWithinChanged _ as event ->
      typed_handler "on_focus_within" Lui_event_payloads.on_focus_within handler event
    | _ -> ())

let register_pointer_enter context node handler =
  enable context node PointerEnabled;
  ignore (on_event context node is_pointer_enter (typed_handler "on_pointer_enter" Lui_event_payloads.on_pointer_enter handler))

let register_pointer_leave context node handler =
  enable context node PointerEnabled;
  ignore (on_event context node is_pointer_leave (typed_handler "on_pointer_leave" Lui_event_payloads.on_pointer_leave handler))

let register_context_menu_press context node handler =
  enable context node ContextMenuEnabled;
  enable context node PointerEnabled;
  require_event_supported context node
    (ContextMenuPress (node, pointer_detail_probe))
    "context-menu-press";
  ignore (on_event context node is_context_menu_press (typed_handler "on_context_menu" Lui_event_payloads.on_context_menu handler))

let apply_pointer_events context node ?on_press_detail ?on_pointer_down
    ?on_pointer_up ?on_context_menu () =
  Option.iter (register_press_detail context node) on_press_detail;
  (* Native release is routed to the owner selected on down. An up-only
     listener must claim that sequence ahead of passive hover descendants. *)
  if Option.is_some on_pointer_up && Option.is_none on_pointer_down then
    enable context node PointerDownEnabled;
  Option.iter (register_pointer_down context node) on_pointer_down;
  Option.iter (register_pointer_up context node) on_pointer_up;
  Option.iter (register_context_menu_press context node) on_context_menu
let cursor_value : cursor -> string = function
  | `default -> "default" | `pointer -> "pointer" | `text -> "text"
let user_select_value : user_select -> string = function
  | `none -> "none" | `text -> "text"

module Slot_style = struct
  type +'caps t = (Lui_protocol.property * (Lui_ui.ui_context -> int -> unit)) list
  type base = [ `base ]
  type typography_caps = [ `base | `typography ]
  type text_caps = [ `base | `typography | `text_flow ]
  type surface_caps = [ `base | `typography | `collision ]

  let empty : 'caps t = []

  let make ?overflow ?overflow_signal ?hover_background ?hover_background_signal ?hover_foreground ?hover_foreground_signal ?focus_within_background ?focus_within_background_signal ?focus_within_border ?focus_within_border_signal ?focus_shadow ?focus_shadow_signal ?shadow ?shadow_signal ?cursor ?cursor_signal ?disabled_opacity ?disabled_opacity_signal ?pressed_opacity ?pressed_opacity_signal ?hover_opacity ?hover_opacity_signal ?max_height_viewport ?max_height_viewport_signal () : 'caps t =
    List.filter_map Fun.id [
      (if Option.is_none overflow && Option.is_none overflow_signal then None
       else Some (Overflow, fun context node ->
         Option.iter (Lui_ui.string_property context node Overflow) (Option.map overflow_value overflow);
         Option.iter (fun source -> Lui_ui.string_property_signal context node Overflow (owned_map context overflow_value source)) overflow_signal));
      (if Option.is_none hover_background && Option.is_none hover_background_signal then None
       else Some (HoverBackground, fun context node ->
         Option.iter (Lui_ui.string_property context node HoverBackground) hover_background;
         Option.iter (fun source -> Lui_ui.string_property_signal context node HoverBackground source) hover_background_signal));
      (if Option.is_none hover_foreground && Option.is_none hover_foreground_signal then None
       else Some (HoverForeground, fun context node ->
         Option.iter (Lui_ui.string_property context node HoverForeground) hover_foreground;
         Option.iter (fun source -> Lui_ui.string_property_signal context node HoverForeground source) hover_foreground_signal));
      (if Option.is_none focus_within_background && Option.is_none focus_within_background_signal then None
       else Some (FocusWithinBackground, fun context node ->
         Option.iter (Lui_ui.string_property context node FocusWithinBackground) focus_within_background;
         Option.iter (fun source -> Lui_ui.string_property_signal context node FocusWithinBackground source) focus_within_background_signal));
      (if Option.is_none focus_within_border && Option.is_none focus_within_border_signal then None
       else Some (FocusWithinBorder, fun context node ->
         Option.iter (Lui_ui.string_property context node FocusWithinBorder) focus_within_border;
         Option.iter (fun source -> Lui_ui.string_property_signal context node FocusWithinBorder source) focus_within_border_signal));
      (if Option.is_none focus_shadow && Option.is_none focus_shadow_signal then None
       else Some (FocusShadow, fun context node ->
         Option.iter (Lui_ui.string_property context node FocusShadow) focus_shadow;
         Option.iter (fun source -> Lui_ui.string_property_signal context node FocusShadow source) focus_shadow_signal));
      (if Option.is_none shadow && Option.is_none shadow_signal then None
       else Some (Shadow, fun context node ->
         Option.iter (Lui_ui.string_property context node Shadow) shadow;
         Option.iter (fun source -> Lui_ui.string_property_signal context node Shadow source) shadow_signal));
      (if Option.is_none cursor && Option.is_none cursor_signal then None
       else Some (Cursor, fun context node ->
         Option.iter (Lui_ui.string_property context node Cursor) (Option.map cursor_value cursor);
         Option.iter (fun source -> Lui_ui.string_property_signal context node Cursor (owned_map context cursor_value source)) cursor_signal));
      (if Option.is_none disabled_opacity && Option.is_none disabled_opacity_signal then None
       else Some (DisabledOpacity, fun context node ->
         Option.iter (Lui_ui.float_property context node DisabledOpacity) disabled_opacity;
         Option.iter (fun source -> Lui_ui.float_property_signal context node DisabledOpacity source) disabled_opacity_signal));
      (if Option.is_none pressed_opacity && Option.is_none pressed_opacity_signal then None
       else Some (PressedOpacity, fun context node ->
         Option.iter (Lui_ui.float_property context node PressedOpacity) pressed_opacity;
         Option.iter (fun source -> Lui_ui.float_property_signal context node PressedOpacity source) pressed_opacity_signal));
      (if Option.is_none hover_opacity && Option.is_none hover_opacity_signal then None
       else Some (HoverOpacity, fun context node ->
         Option.iter (Lui_ui.float_property context node HoverOpacity) hover_opacity;
         Option.iter (fun source -> Lui_ui.float_property_signal context node HoverOpacity source) hover_opacity_signal));
      (if Option.is_none max_height_viewport && Option.is_none max_height_viewport_signal then None
       else Some (MaxHeightViewport, fun context node ->
         Option.iter (Lui_ui.float_property context node MaxHeightViewport) max_height_viewport;
         Option.iter (fun source -> Lui_ui.float_property_signal context node MaxHeightViewport source) max_height_viewport_signal))
    ]

  let typography ?font_size ?font_size_signal ?font_weight ?font_weight_signal ?font_family ?font_family_signal ?font_style ?font_style_signal ?line_height ?line_height_signal ?letter_spacing ?letter_spacing_signal ?text_decoration ?text_decoration_signal ?user_select ?user_select_signal () : [> `typography ] t =
    List.filter_map Fun.id [
      (if Option.is_none font_size && Option.is_none font_size_signal then None
       else Some (FontSize, fun context node ->
         Option.iter (Lui_ui.string_property context node FontSize) font_size;
         Option.iter (fun source -> Lui_ui.string_property_signal context node FontSize source) font_size_signal));
      (if Option.is_none font_weight && Option.is_none font_weight_signal then None
       else Some (FontWeight, fun context node ->
         Option.iter (Lui_ui.int_property context node FontWeight) font_weight;
         Option.iter (fun source -> Lui_ui.int_property_signal context node FontWeight source) font_weight_signal));
      (if Option.is_none font_family && Option.is_none font_family_signal then None
       else Some (FontFamily, fun context node ->
         Option.iter (Lui_ui.string_property context node FontFamily) font_family;
         Option.iter (fun source -> Lui_ui.string_property_signal context node FontFamily source) font_family_signal));
      (if Option.is_none font_style && Option.is_none font_style_signal then None
       else Some (FontStyle, fun context node ->
         Option.iter (Lui_ui.string_property context node FontStyle) (Option.map font_style_value font_style);
         Option.iter (fun source -> Lui_ui.string_property_signal context node FontStyle (owned_map context font_style_value source)) font_style_signal));
      (if Option.is_none line_height && Option.is_none line_height_signal then None
       else Some (LineHeight, fun context node ->
         Option.iter (Lui_ui.string_property context node LineHeight) line_height;
         Option.iter (fun source -> Lui_ui.string_property_signal context node LineHeight source) line_height_signal));
      (if Option.is_none letter_spacing && Option.is_none letter_spacing_signal then None
       else Some (LetterSpacing, fun context node ->
         Option.iter (Lui_ui.float_property context node LetterSpacing) letter_spacing;
         Option.iter (fun source -> Lui_ui.float_property_signal context node LetterSpacing source) letter_spacing_signal));
      (if Option.is_none text_decoration && Option.is_none text_decoration_signal then None
       else Some (TextDecoration, fun context node ->
         Option.iter (Lui_ui.string_property context node TextDecoration) text_decoration;
         Option.iter (fun source -> Lui_ui.string_property_signal context node TextDecoration source) text_decoration_signal));
      (if Option.is_none user_select && Option.is_none user_select_signal then None
       else Some (UserSelect, fun context node ->
         Option.iter (Lui_ui.string_property context node UserSelect) (Option.map user_select_value user_select);
         Option.iter (fun source -> Lui_ui.string_property_signal context node UserSelect (owned_map context user_select_value source)) user_select_signal))
    ]

  let text_flow ?white_space ?white_space_signal ?text_overflow ?text_overflow_signal () : [> `text_flow ] t =
    List.filter_map Fun.id [
      (if Option.is_none white_space && Option.is_none white_space_signal then None
       else Some (WhiteSpace, fun context node ->
         Option.iter (Lui_ui.string_property context node WhiteSpace) (Option.map white_space_value white_space);
         Option.iter (fun source -> Lui_ui.string_property_signal context node WhiteSpace (owned_map context white_space_value source)) white_space_signal));
      (if Option.is_none text_overflow && Option.is_none text_overflow_signal then None
       else Some (TextOverflow, fun context node ->
         Option.iter (Lui_ui.string_property context node TextOverflow) (Option.map text_overflow_value text_overflow);
         Option.iter (fun source -> Lui_ui.string_property_signal context node TextOverflow (owned_map context text_overflow_value source)) text_overflow_signal))
    ]

  let collision ?collision_padding ?collision_padding_signal () : [> `collision ] t =
    List.filter_map Fun.id [
      (if Option.is_none collision_padding && Option.is_none collision_padding_signal then None
       else Some (CollisionPadding, fun context node ->
         Option.iter (Lui_ui.float_property context node CollisionPadding) collision_padding;
         Option.iter (fun source -> Lui_ui.float_property_signal context node CollisionPadding source) collision_padding_signal))
    ]

  let scoped property make =
    [property, fun context node ->
      match make context with
      | [actual, apply] when actual = property -> apply context node
      | _ -> invalid_arg "Slot_style.scoped: expected one matching property"]

  let merge base override =
    let replaced = Hashtbl.create (List.length override) in
    List.iter (fun (property, _) -> Hashtbl.replace replaced property ()) override;
    List.filter (fun (property, _) -> not (Hashtbl.mem replaced property)) base @ override

  let apply context node style =
    let kind = Lui_ui.node_kind context node in
    List.iter (fun (property, _) ->
      if not (Lui_protocol.property_supported kind property) then
        invalid_arg "Slot_style: property is unsupported on this kind") style;
    List.iter (fun (_, apply) -> apply context node) style
end

let optional_key context node = function
  | Some value -> Lui_ui.key context node value
  | None -> ()

let optional_int_property context node property = function
  | Some value -> Lui_ui.int_property context node property value
  | None -> ()

let optional_float_property context node property = function
  | Some value -> Lui_ui.float_property context node property value
  | None -> ()

let optional_string_property context node property = function
  | Some value -> Lui_ui.string_property context node property value
  | None -> ()

let optional_string_property_signal context node property = function
  | Some source -> Lui_ui.string_property_signal context node property source
  | None -> ()

let apply_universal ?shrink ?key ?gap ?main ?cross ?grow ?columns ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node =
  optional_key context node key;
  optional_int_property context node Gap gap;
  (match main with
   | Some alignment ->
     Lui_ui.string_property context node MainAlignment
       (main_alignment_value alignment)
   | None -> ());
  (match cross with
   | Some alignment ->
     Lui_ui.string_property context node CrossAlignment
       (cross_alignment_value alignment)
   | None -> ());
  optional_float_property context node GrowValue grow;
  optional_float_property context node ShrinkValue shrink;
  optional_int_property context node GridColumns columns;
  optional_int_property context node PaddingValue padding;
  optional_int_property context node PaddingHorizontal padding_horizontal;
  optional_int_property context node PaddingVertical padding_vertical;
  optional_int_property context node MarginValue margin;
  optional_int_property context node MarginHorizontal margin_horizontal;
  optional_int_property context node MarginVertical margin_vertical;
  optional_int_property context node MarginTop margin_top;
  optional_int_property context node MarginRight margin_right;
  optional_int_property context node MarginBottom margin_bottom;
  optional_int_property context node MarginLeft margin_left;
  optional_string_property context node BackgroundValue background;
  optional_string_property context node ForegroundValue foreground;
  optional_string_property context node BorderColorValue border_color;
  optional_int_property context node BorderWidth border_width;
  optional_int_property context node CornerRadius corner_radius;
  optional_int_property context node WidthValue width;
  optional_int_property context node HeightValue height;
  optional_int_property context node MinWidth min_width;
  optional_int_property context node MaxWidth max_width;
  optional_int_property context node MinHeight min_height;
  optional_int_property context node MaxHeight max_height;
  (match container_relative_frame with
   | Some axes ->
     Lui_ui.string_property context node ContainerRelativeFrameValue
       (frame_axes_value axes)
   | None -> ());
  optional_int_property context node ContainerRelativeFrameInset container_relative_frame_inset;
  optional_string_property context node AccessibilityIdentifier accessibility_identifier;
  optional_string_property_signal context node AccessibilityIdentifier accessibility_identifier_signal;
  optional_string_property_signal context node ForegroundValue foreground_signal;
  optional_string_property_signal context node BackgroundValue background_signal;
  optional_string_property context node StyleClass style_class;
  (match data_attrs with
   | Some pairs ->
     Lui_ui.string_property context node DataAttrs (data_attrs_encode pairs)
   | None -> ());
  (match data_attrs_signal with
   | Some source ->
     Lui_ui.string_property_signal context node DataAttrs
       (owned_map context data_attrs_encode source)
   | None -> ());
  (match on_appear with
   | Some handler -> appear_handler context node handler
   | None -> ());
  (match on_frame with
   | Some handler -> register_frame context node handler
   | None -> ());
  (match on_pointer_enter with
   | Some handler -> register_pointer_enter context node handler
   | None -> ());
  (match on_pointer_leave with
   | Some handler -> register_pointer_leave context node handler
   | None -> ());
  optional_string_property context node Transition transition

let layout_property context node property encode value source =
  Option.iter (fun v -> Lui_ui.string_property context node property (encode v)) value;
  Option.iter (fun signal ->
    Lui_ui.string_property_signal context node property (owned_map context encode signal)) source

let row ?flex_basis ?flex_basis_signal ?flex_layout ?flex_layout_signal ?container_query ?container_query_signal ?as_ ?key ?gap ?main ?cross ?grow ?shrink ?orientation ?orientation_signal ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_focus_within ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?pointer_capture ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_move ?on_pointer_up ?on_pointer_cancel ?on_context_menu ?on_navigation_key ?opacity ?opacity_signal ?display ?flex_wrap ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.row context in
  Option.iter (Lui_ui.int_property context node FlexBasis) flex_basis;
  Option.iter (Lui_ui.int_property_signal context node FlexBasis) flex_basis_signal;
  Option.iter (Lui_ui.bool_property context node FlexLayout) flex_layout;
  Option.iter (Lui_ui.bool_property_signal context node FlexLayout) flex_layout_signal;
  layout_property context node ContainerQuery Layout.encode_query
    container_query container_query_signal;
  Option.iter (fun tag -> Lui_ui.string_property context node As (row_tag_value tag)) as_;
  apply_universal ?shrink ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node DisplayValue) (Option.map display_value display);
  Option.iter (Lui_ui.string_property context node FlexWrap) (Option.map flex_wrap_value flex_wrap);
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  Option.iter (fun source -> Lui_ui.string_property_signal context node OrientationValue (owned_map context orientation_value source)) orientation_signal;
  Option.iter (Lui_ui.bool_property context node PointerCapture) pointer_capture;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (register_pointer_move context node) on_pointer_move;
  Option.iter (register_pointer_cancel context node) on_pointer_cancel;
  Option.iter (register_navigation_key context node) on_navigation_key;
  Option.iter (register_focus_within context node) on_focus_within;
  attach context parent node;
  mount_children context node children;
  node

let column ?flex_basis ?flex_basis_signal ?flex_layout ?flex_layout_signal ?container_query ?container_query_signal ?as_ ?key ?gap ?main ?cross ?grow ?shrink ?grow_signal ?padding ?padding_horizontal ?padding_horizontal_signal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?width_signal ?height ?min_width ?min_width_signal ?max_width ?max_width_signal ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_focus_within ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?opacity ?opacity_signal ?display ?display_signal ?flex_wrap ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.column context in
  Option.iter (Lui_ui.int_property context node FlexBasis) flex_basis;
  Option.iter (Lui_ui.int_property_signal context node FlexBasis) flex_basis_signal;
  Option.iter (Lui_ui.bool_property context node FlexLayout) flex_layout;
  Option.iter (Lui_ui.bool_property_signal context node FlexLayout) flex_layout_signal;
  layout_property context node ContainerQuery Layout.encode_query
    container_query container_query_signal;
  Option.iter (fun tag -> Lui_ui.string_property context node As (list_container_tag_value tag)) as_;
  apply_universal ?shrink ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.int_property_signal context node PaddingHorizontal) padding_horizontal_signal;
  Option.iter (Lui_ui.int_property_signal context node WidthValue) width_signal;
  Option.iter (Lui_ui.float_property_signal context node GrowValue) grow_signal;
  Option.iter (Lui_ui.int_property_signal context node MinWidth) min_width_signal;
  Option.iter (Lui_ui.int_property_signal context node MaxWidth) max_width_signal;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node DisplayValue) (Option.map display_value display);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node DisplayValue (owned_map context display_value signal_)) display_signal;
  Option.iter (Lui_ui.string_property context node FlexWrap) (Option.map flex_wrap_value flex_wrap);
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (register_focus_within context node) on_focus_within;
  attach context parent node;
  mount_children context node children;
  node

let width_container build =
  scoped (fun context ->
      let width = Signal.state context.ui_scheduler 0 in
      let source = Signal.own_signal context.ui_scope (Signal.value width) in
      column ~min_width:0 ~cross:`stretch
        ~on_frame:(fun frame -> Signal.set width (int_of_float frame.width))
        [build source])

let grid ?grid_template_columns ?grid_template_columns_signal ?grid_template_rows ?grid_template_rows_signal ?container_query ?container_query_signal ?key ?gap ?main ?cross ?grow ?columns ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.grid context in
  layout_property context node GridTemplateColumns Layout.encode_columns
    grid_template_columns grid_template_columns_signal;
  layout_property context node GridTemplateRows Layout.encode_tracks
    grid_template_rows grid_template_rows_signal;
  layout_property context node ContainerQuery Layout.encode_query
    container_query container_query_signal;
  apply_universal ?key ?gap ?main ?cross ?grow ?columns ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  attach context parent node;
  mount_children context node children;
  node

let adaptive_grid ?key ?(gap = 0) ?(padding = 0) ?max_columns ~min_column_width children : t =
  let limit = 1_000_000 in
  if min_column_width <= 0 || min_column_width > limit ||
     gap < 0 || gap > limit || padding < 0 ||
     Option.fold ~none:false ~some:(fun cap ->
       cap <= 0 || cap > 1024 || cap > (limit + gap) / (min_column_width + gap)) max_columns
  then invalid_arg "adaptive_grid: invalid track bounds or spacing";
  let container_query = Option.map (fun cap ->
    let threshold = cap * min_column_width + (cap - 1) * gap in
    [Layout.at ~width:threshold (Layout.Columns cap)]) max_columns in
  grid ?key ~gap ~padding ~min_width:0 ~grid_template_columns:(Layout.Adaptive min_column_width)
    ?container_query children

let stack ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.stack context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  attach context parent node;
  mount_children context node children;
  node

let edge_inset ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~edge ?visible ?visible_signal ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.edge_inset context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Lui_ui.string_property context node EdgeValue (edge_value edge);
  Option.iter (Lui_ui.bool_property context node Visible) visible;
  Option.iter (Lui_ui.bool_property_signal context node Visible) visible_signal;
  attach context parent node;
  mount_children context node children;
  node

let overlay ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?alignment ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.overlay context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node AlignmentValue) (Option.map alignment_value alignment);
  attach context parent node;
  mount_children context node children;
  node

let view_that_fits ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?orientation ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.view_that_fits context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  attach context parent node;
  mount_children context node children;
  node

let container ?(name = "") (child : 'kind el) : 'kind el =
 fun context parent ->
  let node = child context parent in
  let measure = Lui_responsive_runtime.container
    context.ui_application.runtime_responsive context.ui_scope node name in
  register_frame context node (fun frame -> measure ~width:frame.width ~height:frame.height);
  node

let responsive rules (child : 'kind el) : 'kind el =
 fun context parent ->
  let node = child context parent in
  Lui_responsive_runtime.target context.ui_application.runtime_responsive
    context.ui_scope node (Lui_ui.node_kind context node) rules;
  node

let grid_span ?columns ?rows (child : t) : t =
 fun context parent ->
  let node = child context parent in
  optional_int_property context node GridColumnSpan columns;
  optional_int_property context node GridRowSpan rows;
  node

(* Sets an [alignment] hint on [child]'s node; honored when [child] is an
   [overlay] child (children past the first), inert elsewhere. *)
let align alignment (child : t) : t =
 fun context parent ->
  let node = child context parent in
  Lui_ui.string_property context node AlignmentValue (alignment_value alignment);
  node

let panel ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?opacity ?opacity_signal ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.panel context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  attach context parent node;
  mount_children context node children;
  node

let card ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?opacity ?opacity_signal ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.card context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let alert ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?variant ?label ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.alert context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let bubble ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?variant ?label ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.bubble context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let box ?flex_basis ?flex_basis_signal ?key ?gap ?main ?cross ?grow ?shrink ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_focus_within ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?pointer_capture ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_move ?on_pointer_up ?on_pointer_cancel ?on_context_menu ?on_navigation_key ?opacity ?opacity_signal ?display ?flex_wrap ?inert ?inert_signal ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.box context in
  Option.iter (Lui_ui.int_property context node FlexBasis) flex_basis;
  Option.iter (Lui_ui.int_property_signal context node FlexBasis) flex_basis_signal;
  apply_universal ?shrink ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node DisplayValue) (Option.map display_value display);
  Option.iter (Lui_ui.string_property context node FlexWrap) (Option.map flex_wrap_value flex_wrap);
  Option.iter (Lui_ui.bool_property context node Inert) inert;
  Option.iter (Lui_ui.bool_property_signal context node Inert) inert_signal;
  Option.iter (Lui_ui.bool_property context node PointerCapture) pointer_capture;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (register_pointer_move context node) on_pointer_move;
  Option.iter (register_pointer_cancel context node) on_pointer_cancel;
  Option.iter (register_navigation_key context node) on_navigation_key;
  Option.iter (register_focus_within context node) on_focus_within;
  attach context parent node;
  mount_children context node children;
  node

let scroll ?virtual_owner ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?orientation ?opacity ?opacity_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.scroll context in
  Option.iter (fun owner ->
    if Option.value orientation ~default:`vertical <> `vertical then
      invalid_arg "shared virtual viewport requires vertical scrolling";
    let application = context.Lui_ui.ui_application in
    if not (List.mem Lui_virtual.Shared_viewport_retention_v1 application.Lui_runtime.runtime_virtual_capabilities) then
      invalid_arg "shared virtual viewport capability was not negotiated";
    let binding = Lui_virtual.Internal.bind_owner
      ~rollback:(Lui_runtime.journal_capture application Lui_runtime.Virtual_state node) owner ~node
      ~schedule_receipts:(fun () ->
        Lui_runtime.journal_replace application Lui_runtime.Virtual_receipts
          application.Lui_runtime.runtime_virtual_receipts node owner)
      ~publish:(fun epoch retentions releases ->
      Lui_runtime.set_prop application node VirtualViewportEpoch (IntValue epoch);
      Lui_runtime.set_prop application node VirtualRetentions (StringValue retentions);
      Lui_runtime.set_prop application node VirtualRetentionReleases (StringValue releases)) in
    Lui_runtime.journal_replace application Lui_runtime.Virtual_owners
      application.Lui_runtime.runtime_virtual_owners node owner;
    Lui_ui.on_event context node (function
      | VirtualRetention (node, ticket, receipt) ->
        Lui_virtual.Internal.accept_receipt owner ~node ~ticket receipt
      | _ -> ());
    Signal.on_dispose context.Lui_ui.ui_scope (fun () ->
      if Lui_virtual.Internal.unbind_owner owner binding then begin
        let node = Lui_runtime.canonical_node application node in
        if Option.fold ~none:false ~some:(fun current -> current == owner)
          (Hashtbl.find_opt application.Lui_runtime.runtime_virtual_owners node) then
          Lui_runtime.journal_remove application Lui_runtime.Virtual_owners
            application.Lui_runtime.runtime_virtual_owners node
      end)) virtual_owner;
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  attach context parent node;
  mount_children context node children;
  node

let list ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?style ?scroll_target ?scroll_anchor ?scroll_anchor_signal ?scroll_token ?scroll_target_signal ?scroll_token_signal ?scroll_animated ?track_visible_range ?scroll_start_threshold ?scroll_end_threshold ?scroll_end_pin ?refresh_completion ?refresh_completion_signal ?on_refresh ?on_scroll_completed ?on_visible_range ?on_scroll_phase ?opacity ?opacity_signal ?list_marker ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.list context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node StyleValue)
    (Option.map list_style_value style);
  Option.iter (Lui_ui.string_property context node ListStyle)
    (Option.map list_marker_value list_marker);
  Option.iter (Lui_ui.string_property context node ScrollTarget) scroll_target;
  Option.iter (Lui_ui.string_property context node ScrollAnchor)
    (Option.map scroll_anchor_value scroll_anchor);
  Option.iter
    (fun source ->
       Lui_ui.string_property_signal context node ScrollAnchor
         (owned_map context scroll_anchor_value source))
    scroll_anchor_signal;
  Option.iter (Lui_ui.int_property context node ScrollToken) scroll_token;
  Option.iter
    (Lui_ui.string_property_signal context node ScrollTarget)
    scroll_target_signal;
  Option.iter
    (Lui_ui.int_property_signal context node ScrollToken)
    scroll_token_signal;
  Option.iter (Lui_ui.bool_property context node ScrollAnimated)
    scroll_animated;
  Option.iter (Lui_ui.bool_property context node TrackVisibleRange)
    track_visible_range;
  Option.iter (Lui_ui.float_property context node ScrollStartThreshold)
    scroll_start_threshold;
  Option.iter (Lui_ui.float_property context node ScrollEndThreshold)
    scroll_end_threshold;
  Option.iter (Lui_ui.bool_property context node ScrollEndPin) scroll_end_pin;
  (match on_refresh, refresh_completion, refresh_completion_signal with
   | Some _, None, None ->
     invalid_arg "list: on_refresh requires refresh_completion"
   | _ -> ());
  Option.iter (Lui_ui.int_property context node RefreshCompletion) refresh_completion;
  Option.iter
    (Lui_ui.int_property_signal context node RefreshCompletion)
    refresh_completion_signal;
  (match on_refresh with
   | Some handler ->
     enable context node ChangeEnabled;
     register_change context node handler
   | None -> ());
  Option.iter (register_scroll_completed context node) on_scroll_completed;
  Option.iter (register_visible_range context node) on_visible_range;
  Option.iter (register_scroll_phase context node) on_scroll_phase;
  attach context parent node;
  mount_children context node children;
  node

let virtual_list ?viewport ?key ?overscan ?item_extent ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?scroll_target ?scroll_anchor ?scroll_anchor_signal ?scroll_token ?scroll_target_signal ?scroll_token_signal ?scroll_animated ?track_visible_range ?scroll_start_threshold ?scroll_end_threshold ?scroll_end_pin ?on_scroll_completed ?on_visible_range ?on_scroll_phase ?opacity ?opacity_signal ?list_marker ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.virtual_list context in
  Option.iter (fun source ->
    let application = context.Lui_ui.ui_application in
    if not (List.mem Lui_virtual.Shared_viewport_retention_v1 application.Lui_runtime.runtime_virtual_capabilities) then
      invalid_arg "shared virtual viewport capability was not negotiated";
    let owner = match Lui_virtual.Internal.owner_binding source with
      | Some bound -> bound
      | None -> invalid_arg "shared virtual source has no bound owner" in
    let bound = Lui_virtual.Internal.bind_source source ~node ~owner_node:owner.node in
    Lui_runtime.journal_replace application Lui_runtime.Virtual_sources
      application.Lui_runtime.runtime_virtual_sources node source;
    Lui_ui.int_property context node VirtualOwnerNode owner.node;
    Lui_ui.int_property context node VirtualOwnerEpoch owner.lease;
    Signal.on_dispose context.Lui_ui.ui_scope (fun () ->
      if Lui_virtual.Internal.unbind_source source bound then begin
        let node = Lui_runtime.canonical_node application node in
        if Option.fold ~none:false ~some:(fun current -> current == source)
          (Hashtbl.find_opt application.Lui_runtime.runtime_virtual_sources node) then
          Lui_runtime.journal_remove application Lui_runtime.Virtual_sources
            application.Lui_runtime.runtime_virtual_sources node
      end)) viewport;
  Option.iter (Lui_ui.int_property context node VirtualOverscan) overscan;
  Option.iter (Lui_ui.float_property context node VirtualItemExtent) item_extent;
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  Option.iter (Lui_ui.string_property context node ListStyle)
    (Option.map list_marker_value list_marker);
  Option.iter (Lui_ui.string_property context node ScrollTarget) scroll_target;
  Option.iter (Lui_ui.string_property context node ScrollAnchor)
    (Option.map scroll_anchor_value scroll_anchor);
  Option.iter
    (fun source ->
       Lui_ui.string_property_signal context node ScrollAnchor
         (owned_map context scroll_anchor_value source))
    scroll_anchor_signal;
  Option.iter (Lui_ui.int_property context node ScrollToken) scroll_token;
  Option.iter
    (Lui_ui.string_property_signal context node ScrollTarget)
    scroll_target_signal;
  Option.iter
    (Lui_ui.int_property_signal context node ScrollToken)
    scroll_token_signal;
  Option.iter (Lui_ui.bool_property context node ScrollAnimated)
    scroll_animated;
  Option.iter (Lui_ui.bool_property context node TrackVisibleRange)
    track_visible_range;
  Option.iter (Lui_ui.float_property context node ScrollStartThreshold)
    scroll_start_threshold;
  Option.iter (Lui_ui.float_property context node ScrollEndThreshold)
    scroll_end_threshold;
  Option.iter (Lui_ui.bool_property context node ScrollEndPin) scroll_end_pin;
  Option.iter (register_scroll_completed context node) on_scroll_completed;
  Option.iter (register_visible_range context node) on_visible_range;
  Option.iter (register_scroll_phase context node) on_scroll_phase;
  attach context parent node;
  mount_children context node children;
  let segments = Option.value
    (Hashtbl.find_opt context.Lui_ui.ui_application.Lui_runtime.dynamic_segments node)
    ~default:[] in
  if List.exists (fun segment -> segment.Lui_runtime.dynamic_segment_exclusive) segments
     && List.length children <> 1 then
    invalid_arg "virtual_rows must be the sole virtual-list child";
  Lui_runtime.validate_virtual_list context.Lui_ui.ui_application node;
  node

let tabs ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?orientation ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.tabs context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  attach context parent node;
  mount_children context node children;
  node

let bottom_tabs ?key ?grow ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~label (children : bottom_tab_el list) : t =
 fun context parent ->
  let node = Lui_ui.bottom_tabs context in
  apply_universal ?key ?grow ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.string_property context node AccessibilityLabel label;
  attach context parent node;
  mount_children context node children;
  node

let bottom_tab ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~title ?icon ?icon_signal ?selected ?selected_signal ?enabled ?enabled_signal ~on_press ?on_press_detail ?on_pointer_down ?on_pointer_up (children : t list) : bottom_tab_el =
 fun context parent ->
  let node = Lui_ui.bottom_tab context in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.string_property context node TitleValue title;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.bool_property context node Enabled) enabled;
  Option.iter (Lui_ui.bool_property_signal context node Enabled) enabled_signal;
  enable context node PressEnabled;
  register_press context node on_press;
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ();
  attach context parent node;
  mount_children context node children;
  node

let button_group ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.button_group context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let toggle_group ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.toggle_group context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let breadcrumb ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.breadcrumb context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let pagination ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.pagination context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let table ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition (children : table_row_el list) : t =
 fun context parent ->
  let node = Lui_ui.table context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  attach context parent node;
  mount_children context node children;
  node

let table_row ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?selected ?selected_signal ?transition (children : table_cell_el list) : table_row_el =
 fun context parent ->
  let node = Lui_ui.table_row context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  attach context parent node;
  mount_children context node children;
  node

let table_cell ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?font_size ?font_weight ?line_height ?size ?text_alignment ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?transition (children : t list) : table_cell_el =
 fun context parent ->
  let node = Lui_ui.table_cell context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node FontSize) font_size;
  Option.iter (Lui_ui.int_property context node FontWeight) font_weight;
  Option.iter (Lui_ui.string_property context node LineHeight) line_height;
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map cell_size_value size);
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let tree ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~label ?transition (children : tree_el list) : t =
 fun context parent ->
  let node = Lui_ui.tree context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.string_property context node AccessibilityLabel label;
  attach context parent node;
  mount_children context node children;
  node

let resizable ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?resizable_width ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.resizable context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.int_property context node WidthValue) resizable_width;
  attach context parent node;
  mount_children context node children;
  node

let bind_properties context node apply source =
  ignore (Signal.own context.Lui_ui.ui_scope
    (Signal.observe source (fun value ->
      context.Lui_ui.ui_protect (fun () ->
        if Lui_runtime.node_live context.Lui_ui.ui_application node then apply value))))

let remove_properties context node properties =
  List.iter (Lui_runtime.remove_prop context.Lui_ui.ui_application node) properties

let overlay_child ?x ?x_signal ?y ?y_signal ?layer ?layer_signal
    ?clamp_to_overlay ?clamp_to_overlay_signal ?motion ?motion_signal (child : t) : t =
 fun context parent ->
  let node = child context parent in
  let standard id = Lui_runtime.extension_identifier context.ui_application id = None in
  if Option.fold ~none:false ~some:(fun id -> standard id && Lui_ui.node_kind context id = Overlay) parent
     && standard node then begin
    let timing = function
      | Some (m : Lui_motion.motion) when List.exists
          (function Lui_motion.Position | Frame -> true | _ -> false) m.channels ->
          Lui_ui.int_property context node PositionDuration (max 0 m.duration_ms);
          (match m.spring with
           | Some s ->
               Lui_ui.string_property context node PositionEasing "spring";
               Lui_ui.float_property context node SpringResponse s.response;
               Lui_ui.float_property context node SpringDamping s.damping
           | None ->
               Lui_ui.string_property context node PositionEasing (Lui_motion.string_of_easing m.easing);
               remove_properties context node [SpringResponse; SpringDamping])
      | _ -> remove_properties context node [PositionDuration; PositionEasing; SpringResponse; SpringDamping]
    in
    (match motion_signal with
     | Some source -> bind_properties context node timing source
     | None -> Option.iter (fun m -> timing (Some m)) motion);
    let axis prop static signal =
      match signal with
      | Some source -> Lui_ui.float_property_signal context node prop source
      | None -> Option.iter (Lui_ui.float_property context node prop) static in
    (match Lui_ui.node_kind context node with
     | Popover | DropdownMenu -> () (* these kinds own their point anchor *)
     | _ -> axis PopupX x x_signal; axis PopupY y y_signal);
    Option.iter (Lui_ui.int_property context node Layer) layer;
    Option.iter (Lui_ui.int_property_signal context node Layer) layer_signal;
    Option.iter (Lui_ui.bool_property context node ClampToOverlay) clamp_to_overlay;
    Option.iter (Lui_ui.bool_property_signal context node ClampToOverlay) clamp_to_overlay_signal
  end;
  node

let make_split_sizing_applier context node =
  let previous = ref None in
  fun sizing ->
    (match !previous, sizing with
     | Some (First_width _), Fraction _ ->
       remove_properties context node [FirstPaneWidth]
     | Some (Fraction _), First_width _ ->
       remove_properties context node [ProgressValue]
     | _ -> ());
    (match sizing with
     | Fraction value ->
       Lui_ui.float_property context node ProgressValue value
     | First_width value ->
       Lui_ui.float_property context node FirstPaneWidth value);
    previous := Some sizing

let make_popover_target_applier context node =
  let previous = ref None in
  fun target ->
    (match !previous, target with
     | Some (At _), (Cover | Anchor _) ->
       remove_properties context node [PopupX; PopupY]
     | Some (At_target _), (Cover | Anchor _) ->
       remove_properties context node [PopupX; PopupY; AnchorTarget]
     | Some (At_target _), At _ ->
       remove_properties context node [AnchorTarget]
     | Some (Anchor {source; _}), (Cover | At _) ->
       remove_properties context node
         ([AnchorValue; AnchorAlignmentValue; AnchorOffset; AnchorAlignmentOffset]
          @ match source with
            | Parent -> []
            | Target _ -> [AnchorTarget]
            | Rect _ -> [AnchorRect])
     | Some (Anchor {source = Target _; _}), Anchor {source = (Parent | Rect _); _} ->
       remove_properties context node [AnchorTarget]
     | Some (Anchor {source = Rect _; _}), Anchor {source = (Parent | Target _); _} ->
       remove_properties context node [AnchorRect]
     | _ -> ());
    (match target with
     | Cover -> ()
     | At (x, y) ->
       Lui_ui.float_property context node PopupX x;
       Lui_ui.float_property context node PopupY y
     | At_target { x; y; owner } ->
       Lui_ui.float_property context node PopupX x;
       Lui_ui.float_property context node PopupY y;
       Lui_ui.string_property context node AnchorTarget owner
     | Anchor {side; source; align; offset; align_offset} ->
       Lui_ui.string_property context node AnchorValue (anchor_value side);
       (match source with
        | Parent -> ()
        | Target value -> Lui_ui.string_property context node AnchorTarget value
        | Rect {x; y; width; height} ->
          Lui_ui.string_property context node AnchorRect
            (String.concat " " (List.map string_of_float [x; y; width; height])));
       Lui_ui.string_property context node AnchorAlignmentValue (anchor_alignment_value align);
       Lui_ui.float_property context node AnchorOffset offset;
       Lui_ui.float_property context node AnchorAlignmentOffset align_offset);
    previous := Some target

let make_dropdown_target_applier context node =
  let previous = ref None in
  fun target ->
    (match !previous, target with
     | Some (Menu_at _), (Menu_default | Menu_anchor _) ->
       remove_properties context node [PopupX; PopupY]
     | Some (Menu_anchor _), (Menu_default | Menu_at _) ->
       remove_properties context node [AnchorValue; AnchorAlignmentValue; AnchorOffset]
     | _ -> ());
    (match target with
     | Menu_default -> ()
     | Menu_at (x, y) ->
       Lui_ui.float_property context node PopupX x;
       Lui_ui.float_property context node PopupY y
     | Menu_anchor {side; align; offset} ->
       Lui_ui.string_property context node AnchorValue (anchor_value side);
       Lui_ui.string_property context node AnchorAlignmentValue (anchor_alignment_value align);
       Lui_ui.float_property context node AnchorOffset offset);
    previous := Some target

let split ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?sizing ?sizing_signal ?resize_handle_width ?resize_handle_width_signal ?resize_handle_offset ?resize_handle_offset_signal ?motion ?label ?on_resize ?transition (first : t) (second : t) : t =
 fun context parent ->
  let node = Lui_ui.create context Split in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  let apply_sizing = make_split_sizing_applier context node in
  (match sizing_signal with
   | Some source -> bind_properties context node apply_sizing source
   | None -> apply_sizing (Option.value ~default:(Fraction 0.5) sizing));
  Option.iter (Lui_ui.int_property context node ResizeHandleWidth) resize_handle_width;
  Option.iter (Lui_ui.int_property_signal context node ResizeHandleWidth) resize_handle_width_signal;
  Option.iter (Lui_ui.float_property context node ResizeHandleOffset) resize_handle_offset;
  Option.iter (Lui_ui.float_property_signal context node ResizeHandleOffset) resize_handle_offset_signal;
  Option.iter (fun {duration_ms; easing; origin} ->
    Lui_ui.int_property context node ResizeDuration (max 0 duration_ms);
    if duration_ms > 0 then begin
      Lui_ui.string_property context node ResizeEasing (resize_easing_value easing);
      Option.iter (Lui_ui.float_property context node ResizeOrigin) origin
    end) motion;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  (match on_resize with
   | Some handler -> register_resize context node handler
   | None -> ());
  attach context parent node;
  ignore (first context (Some node));
  ignore (second context (Some node));
  node

let drawer ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?width ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?selected ?selected_signal ?disabled ?disabled_signal ?label ?accessibility_label ?accessibility_label_signal ?on_toggle ?transition ?footer (first : t) (second : t) : t =
 fun context parent ->
  let node = Lui_ui.drawer context in
  apply_universal ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?width ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter (Lui_ui.string_property context node TextValue) label;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) accessibility_label;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityLabel) accessibility_label_signal;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  attach context parent node;
  ignore (first context (Some node));
  ignore (second context (Some node));
  (match footer with
   | Some footer when Lui_ui.platform context = IOS ->
     ignore (footer context (Some node))
   | _ -> ());
  node

let status_bar ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?text_alignment ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.status_bar context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  attach context parent node;
  
  node

let spacer ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition (_children : nothing list) : _ el =
 fun context parent ->
  let node = Lui_ui.spacer context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  attach context parent node;
  
  node

let spinner ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?size ?label ?label_signal ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.spinner context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map control_size_value size);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityLabel) label_signal;
  attach context parent node;
  
  node

let icon ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~name ?name_signal ?size ?point_size ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Icon in
  let width = match width with Some _ -> width | None -> point_size in
  let height = match height with Some _ -> height | None -> point_size in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.string_property context node IconName (icon_value name);
  Option.iter (fun signal -> Lui_ui.string_property_signal context node IconName (owned_map context icon_value signal)) name_signal;
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map control_size_value size);
  Option.iter (Lui_ui.string_property context node TooltipText) tooltip;
  Option.iter (Lui_ui.string_property_signal context node TooltipText) tooltip_signal;
  Option.iter (Lui_ui.string_property context node TooltipKeys) shortcut_hint;
  Option.iter (Lui_ui.string_property_signal context node TooltipKeys) shortcut_hint_signal;
  attach context parent node;
  
  node

let apply_text_recipe context node role truncate style_class =
  if role <> None || truncate then begin
    let classes =
      (match role with None -> [] | Some role -> [Lui_tokens.text_role_value role])
      @ (if truncate then ["single-line"] else [])
      @ (match style_class with None -> [] | Some classes -> [classes])
    in
    Lui_ui.style_class context node (String.concat " " classes)
  end;
  if truncate then begin
    Lui_ui.white_space context node "nowrap";
    Lui_ui.text_overflow context node "ellipsis";
    Lui_ui.overflow context node "hidden";
    Lui_ui.line_clamp context node 1;
    Lui_ui.min_width context node 0
  end

let apply_text_style context node ~font_size ~font_weight ~font_style
    ~line_height ~letter_spacing ~font_family ~text_decoration ~white_space
    ~text_overflow ~overflow =
  Option.iter (Lui_ui.font_size context node) font_size;
  Option.iter (Lui_ui.font_weight context node) font_weight;
  Option.iter (fun value -> Lui_ui.font_style context node (font_style_value value)) font_style;
  Option.iter (Lui_ui.line_height context node) line_height;
  Option.iter (Lui_ui.letter_spacing context node) letter_spacing;
  Option.iter (Lui_ui.font_family context node) font_family;
  Option.iter (Lui_ui.text_decoration context node) text_decoration;
  Option.iter (fun value -> Lui_ui.white_space context node (white_space_value value)) white_space;
  Option.iter (fun value -> Lui_ui.text_overflow context node (text_overflow_value value)) text_overflow;
  Option.iter (fun value -> Lui_ui.overflow context node (overflow_value value)) overflow

let text ?role ?(truncate = false) ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?as_ ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?text_alignment ?font_size ?font_weight ?line_height ?letter_spacing ?font_family ?font_style ?text_decoration ?white_space ?line_clamp ?text_overflow ?overflow ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.create context Text in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  apply_text_style context node ~font_size ~font_weight ~font_style
    ~line_height ~letter_spacing ~font_family ~text_decoration ~white_space
    ~text_overflow ~overflow;
  Option.iter (Lui_ui.line_clamp context node) line_clamp;
  Option.iter (Slot_style.apply context node) style;
  apply_text_recipe context node role truncate style_class;
  Option.iter
    (fun tag -> Lui_ui.string_property context node As (phrasing_tag_value tag))
    as_;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let heading ?role ?(truncate = false) ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?as_ ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?level ?value ?value_signal ?text_alignment ?font_size ?font_weight ?line_height ?letter_spacing ?font_family ?font_style ?text_decoration ?white_space ?line_clamp ?text_overflow ?overflow ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context Heading in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  apply_text_style context node ~font_size ~font_weight ~font_style
    ~line_height ~letter_spacing ~font_family ~text_decoration ~white_space
    ~text_overflow ~overflow;
  Option.iter (Lui_ui.line_clamp context node) line_clamp;
  apply_text_recipe context node role truncate style_class;
  Option.iter
    (fun tag -> Lui_ui.string_property context node As (heading_tag_value tag))
    as_;
  Option.iter (fun value -> Lui_ui.int_property context node HeadingLevel (heading_level_value value)) level;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  attach context parent node;
  mount_children context node children;
  node

let paragraph ?role ?(truncate = false) ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?as_ ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?text_alignment ?font_size ?font_weight ?line_height ?letter_spacing ?font_family ?font_style ?text_decoration ?white_space ?line_clamp ?text_overflow ?overflow ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context Paragraph in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  apply_text_style context node ~font_size ~font_weight ~font_style
    ~line_height ~letter_spacing ~font_family ~text_decoration ~white_space
    ~text_overflow ~overflow;
  Option.iter (Lui_ui.line_clamp context node) line_clamp;
  apply_text_recipe context node role truncate style_class;
  Option.iter
    (fun tag -> Lui_ui.string_property context node As (paragraph_tag_value tag))
    as_;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  attach context parent node;
  mount_children context node children;
  node

let label ?role ?(truncate = false) ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?as_ ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?font_size ?font_weight ?line_height ?letter_spacing ?font_family ?font_style ?text_decoration ?white_space ?line_clamp ?text_overflow ?overflow ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context Label in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  apply_text_style context node ~font_size ~font_weight ~font_style
    ~line_height ~letter_spacing ~font_family ~text_decoration ~white_space
    ~text_overflow ~overflow;
  Option.iter (Lui_ui.line_clamp context node) line_clamp;
  apply_text_recipe context node role truncate style_class;
  Option.iter
    (fun tag -> Lui_ui.string_property context node As (label_tag_value tag))
    as_;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  attach context parent node;
  mount_children context node children;
  node

let kbd ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Kbd in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) value;
  Option.iter (Lui_ui.string_property_signal context node TextValue) value_signal;
  attach context parent node;

  node

let nonempty_label_or fallback value =
  match fallback, value with
  | Some fallback, "" -> fallback
  | _, value -> value

let button_impl ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?variant ?size ?icon ?icon_signal ?icon_placement ?label ?label_signal ?accessibility_hint ?text_alignment ?selected ?selected_signal ?autofocus ?disabled ?disabled_signal ?on_navigate ?on_press ?on_long_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.button context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map control_size_value size);
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node IconPlacementValue) (Option.map icon_placement_value icon_placement);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter
    (fun signal_ ->
      Lui_ui.string_property_signal context node AccessibilityLabel
        (owned_map context (nonempty_label_or label) signal_))
    label_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityHint) accessibility_hint;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter (register_navigate context node) on_navigate;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  (match on_long_press with
   | Some handler ->
     enable context node LongPressEnabled;
     register_long_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (Lui_ui.string_property context node TooltipText) tooltip;
  Option.iter (Lui_ui.string_property_signal context node TooltipText) tooltip_signal;
  Option.iter (Lui_ui.string_property context node TooltipKeys) shortcut_hint;
  Option.iter (Lui_ui.string_property_signal context node TooltipKeys) shortcut_hint_signal;
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let button ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~text ?text_signal ?variant ?size ?icon ?icon_signal ?icon_placement ?label ?label_signal ?accessibility_hint ?text_alignment ?selected ?selected_signal ?autofocus ?disabled ?disabled_signal ?on_navigate ?on_press ?on_long_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition (children : t list) : _ el =
button_impl ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~text ?text_signal ?variant ?size:(Option.map (fun (size : button_size) -> (size :> control_size)) size) ?icon ?icon_signal ?icon_placement ?label ?label_signal ?accessibility_hint ?text_alignment ?selected ?selected_signal ?autofocus ?disabled ?disabled_signal ?on_navigate ?on_press ?on_long_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition children

let icon_button ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?variant ?size ~icon ?icon_signal ?icon_placement ~label ?label_signal ?accessibility_hint ?text_alignment ?selected ?selected_signal ?autofocus ?disabled ?disabled_signal ?on_navigate ?on_press ?on_long_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition (children : t list) : _ el =
button_impl ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?variant ?size ~icon ?icon_signal ?icon_placement ~label ?label_signal ?accessibility_hint ?text_alignment ?selected ?selected_signal ?autofocus ?disabled ?disabled_signal ?on_navigate ?on_press ?on_long_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition children

let toggle_button ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?variant ?size ?icon ?icon_signal ?icon_placement ?label ?label_signal ?accessibility_hint ?text_alignment ?selected ?checked ?checked_signal ?autofocus ?disabled ?disabled_signal ?on_toggle ?on_long_press ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.toggle_button context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map control_size_value size);
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node IconPlacementValue) (Option.map icon_placement_value icon_placement);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter
    (fun signal_ ->
      Lui_ui.string_property_signal context node AccessibilityLabel
        (owned_map context (nonempty_label_or label) signal_))
    label_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityHint) accessibility_hint;
  Option.iter (Lui_ui.string_property context node TextAlignment) (Option.map text_alignment_value text_alignment);
  let selected = match selected with Some _ -> selected | None -> checked in
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) checked_signal;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  (match on_long_press with
   | Some handler ->
     enable context node LongPressEnabled;
     register_long_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let checkbox ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?checked ?checked_signal ?indeterminate ?indeterminate_signal ?label ?disabled ?disabled_signal ?on_toggle ?on_toggle_detail ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.checkbox context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.bool_property context node Checked) checked;
  Option.iter (Lui_ui.bool_property_signal context node Checked) checked_signal;
  Option.iter (Lui_ui.bool_property context node Indeterminate) indeterminate;
  Option.iter (Lui_ui.bool_property_signal context node Indeterminate) indeterminate_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  Option.iter (register_toggle_detail context node) on_toggle_detail;
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let switch_ ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?checked ?checked_signal ?label ?disabled ?disabled_signal ?on_toggle ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.switch_control context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.bool_property context node Checked) checked;
  Option.iter (Lui_ui.bool_property_signal context node Checked) checked_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let toggle ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?checked ?checked_signal ?label ?disabled ?disabled_signal ?on_toggle ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.toggle context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.bool_property context node Checked) checked;
  Option.iter (Lui_ui.bool_property_signal context node Checked) checked_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let radio_group ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~label ?transition (children : radio_el list) : _ el =
 fun context parent ->
  let node = Lui_ui.radio_group context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.string_property context node AccessibilityLabel label;
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let radio ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?checked ?checked_signal ?selected ?label ?disabled ?disabled_signal ?on_change ?on_toggle ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?transition (children : t list) : radio_el =
 fun context parent ->
  let node = Lui_ui.radio context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.bool_property context node Checked) checked;
  Option.iter (Lui_ui.bool_property_signal context node Checked) checked_signal;
  Option.iter (Lui_ui.bool_property context node Checked) selected;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_change with
   | Some handler ->
     enable context node ChangeEnabled;
     register_change context node handler
   | None -> ());
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  let press_handler =
    match on_press with
    | Some _ -> on_press
    | None -> Option.map (fun handler () -> handler true) on_toggle
  in
  (match press_handler with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let slider ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~value ?value_signal ?min ?max ?step ~label ?disabled ?disabled_signal ?on_change ?on_context_menu ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context Slider in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node MinValue) min;
  Option.iter (Lui_ui.float_property context node MaxValue) max;
  Option.iter (Lui_ui.float_property context node StepValue) step;
  Lui_ui.float_property context node ProgressValue value;
  Option.iter (Lui_ui.float_property_signal context node ProgressValue) value_signal;
  Lui_ui.string_property context node AccessibilityLabel label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_change with
   | Some handler -> register_resize context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let number_stepper ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?value ?value_signal ?min ?max ?step ?text ?text_signal ?label ?enabled ?enabled_signal ?on_value_changed ?on_context_menu ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context NumberStepper in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.float_property context node ProgressValue) value;
  Option.iter (Lui_ui.float_property_signal context node ProgressValue) value_signal;
  Option.iter (Lui_ui.float_property context node MinValue) min;
  Option.iter (Lui_ui.float_property context node MaxValue) max;
  Option.iter (Lui_ui.float_property context node StepValue) step;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Enabled) enabled;
  Option.iter (Lui_ui.bool_property_signal context node Enabled) enabled_signal;
  (match on_value_changed with
   | Some handler -> register_resize context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let paint ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~ops ?ops_signal ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Paint in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.value_property context node PaintOps (PaintOpsValue ops);
  Option.iter
    (fun source ->
       Lui_ui.value_property_signal context node PaintOps
         (owned_map context (fun operations -> PaintOpsValue operations) source))
    ops_signal;
  attach context parent node;

  node

let progress ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~value ?value_signal ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Progress in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.float_property context node ProgressValue value;
  Option.iter (Lui_ui.float_property_signal context node ProgressValue) value_signal;
  attach context parent node;
  
  node

let divider ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?orientation ?transition (_children : nothing list) : _ el =
 fun context parent ->
  let node = Lui_ui.create context Divider in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  attach context parent node;
  
  node

let separator ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?orientation ?transition (_children : nothing list) : _ el =
 fun context parent ->
  let node = Lui_ui.create context Divider in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  attach context parent node;

  node

let text_field ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?label ?autofocus ?submit_on_blur ?read_only ?read_only_signal ?disabled ?disabled_signal ?on_input ?on_submit ?on_navigate ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.text_field context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.bool_property context node SubmitOnBlur) submit_on_blur;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  Option.iter (register_navigate context node) on_navigate;
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let secure_field ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?label ?autofocus ?submit_on_blur ?read_only ?read_only_signal ?disabled ?disabled_signal ?on_input ?on_submit ?on_navigate ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.secure_field context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.bool_property context node SubmitOnBlur) submit_on_blur;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  Option.iter (register_navigate context node) on_navigate;
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let input ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?label ?autofocus ?submit_on_blur ?read_only ?read_only_signal ?disabled ?disabled_signal ?on_input ?on_submit ?on_navigate ?on_context_menu ?kind ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.input context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.bool_property context node SubmitOnBlur) submit_on_blur;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter (Lui_ui.string_property context node InputType) (Option.map input_kind_value kind);
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  Option.iter (register_navigate context node) on_navigate;
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let search_field ?style ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?label ?autofocus ?submit_on_blur ?read_only ?read_only_signal ?disabled ?disabled_signal ?on_input ?on_submit ?on_navigate ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.search_field context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.bool_property context node SubmitOnBlur) submit_on_blur;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  Option.iter (register_navigate context node) on_navigate;
  apply_pointer_events context node ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let textarea ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?label ?autofocus ?submit_on_enter ?submit_on_blur ?read_only ?read_only_signal ?disabled ?disabled_signal ?selection_anchor ?selection_anchor_signal ?selection_head ?selection_head_signal ?on_input ?on_selection_change ?on_edit ?on_submit ?on_navigate ?on_navigation_key ?on_context_menu ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.textarea context in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.bool_property context node Autofocus) autofocus;
  Option.iter (Lui_ui.bool_property context node SubmitOnEnter) submit_on_enter;
  Option.iter (Lui_ui.bool_property context node SubmitOnBlur) submit_on_blur;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter (Lui_ui.int_property context node SelectionAnchor) selection_anchor;
  Option.iter (Lui_ui.int_property_signal context node SelectionAnchor) selection_anchor_signal;
  Option.iter (Lui_ui.int_property context node SelectionHead) selection_head;
  Option.iter (Lui_ui.int_property_signal context node SelectionHead) selection_head_signal;
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  Option.iter (register_selection_change context node) on_selection_change;
  Option.iter (register_edit context node) on_edit;
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  Option.iter (register_navigate context node) on_navigate;
  Option.iter (register_navigation_key context node) on_navigation_key;
  apply_pointer_events context node ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let input_group ?key ?grow ?width ?height ?min_width ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?actions (field : t) : t =
 fun context parent ->
  let node = Lui_ui.input_group context in
  apply_universal ?key ?grow ?width ?height ?min_width ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  ignore (field context (Some node));
  Option.iter (fun actions -> ignore (actions context (Some node))) actions;
  node

let input_group_actions ?key ?gap ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave (children : t list) : input_group_actions_el =
 fun context parent ->
  let node = Lui_ui.input_group_actions context in
  apply_universal ?key ?gap ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  attach context parent node;
  mount_children context node children;
  node

let select ?style ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label ?text ?text_signal ?placeholder ?placeholder_signal ?disabled ?disabled_signal ?on_press ?on_dismiss ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.select context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let combobox ?style ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?placeholder ?placeholder_signal ?read_only ?read_only_signal ?disabled ?disabled_signal ?on_press ?on_input ?on_submit ?on_dismiss ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.combobox context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node PlaceholderValue) placeholder;
  Option.iter (Lui_ui.string_property_signal context node PlaceholderValue) placeholder_signal;
  Option.iter (Lui_ui.bool_property context node ReadOnly) read_only;
  Option.iter (Lui_ui.bool_property_signal context node ReadOnly) read_only_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  (match on_input with
   | Some handler ->
     enable context node ChangeEnabled;
     register_input context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let dropdown_menu ?style ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?target ?target_signal ?on_dismiss ?transition (children : dropdown_menu_item_el list) : _ el =
 fun context parent ->
  let node = Lui_ui.dropdown_menu context in
  apply_universal ?key ?gap ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  let apply_target = make_dropdown_target_applier context node in
  (match target_signal with
   | Some source -> bind_properties context node apply_target source
   | None -> Option.iter apply_target target);
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let popover ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?max_width_signal ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?opacity ?opacity_signal ?(target = Cover) ?target_signal ?available_height ?available_height_signal ?role ?on_dismiss ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.popover context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.int_property_signal context node MaxWidth) max_width_signal;
  Option.iter (Lui_ui.float_property context node Opacity) opacity;
  Option.iter (Lui_ui.float_property_signal context node Opacity) opacity_signal;
  let apply_target = make_popover_target_applier context node in
  (match target_signal with
   | Some source -> bind_properties context node apply_target source
   | None -> apply_target target);
  Option.iter (Lui_ui.float_property context node AvailableHeight) available_height;
  Option.iter (Lui_ui.float_property_signal context node AvailableHeight) available_height_signal;
  Option.iter (Lui_ui.string_property context node RoleValue) (Option.map popover_role_value role);
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let context_menu ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?on_dismiss (children : context_menu_item_el list) : t =
 fun context parent ->
  let node = Lui_ui.context_menu context in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  attach context parent node;
  mount_children context node children;
  node

let dialog ?key ?gap ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?description ?description_signal ?on_dismiss ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.dialog context in
  apply_universal ?key ?gap ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node DescriptionValue) description;
  Option.iter (Lui_ui.string_property_signal context node DescriptionValue) description_signal;
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  attach context parent node;
  mount_children context node children;
  node

let sheet ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?width ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~title ?title_signal ?detents ?detents_signal ?sizing ?sizing_signal ?interactive_dismiss_disabled ?interactive_dismiss_disabled_signal ?on_dismiss ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.sheet context in
  apply_universal ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?width ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Lui_ui.string_property context node TextValue title;
  Option.iter (Lui_ui.string_property_signal context node TextValue) title_signal;
  Option.iter (Lui_ui.string_property context node Detents) detents;
  Option.iter (Lui_ui.string_property_signal context node Detents) detents_signal;
  Option.iter (fun value -> Lui_ui.string_property context node Sizing (sheet_sizing_value value)) sizing;
  Option.iter (fun signal -> Lui_ui.string_property_signal context node Sizing (owned_map context sheet_sizing_value signal)) sizing_signal;
  Option.iter (Lui_ui.bool_property context node InteractiveDismissDisabled) interactive_dismiss_disabled;
  Option.iter (Lui_ui.bool_property_signal context node InteractiveDismissDisabled) interactive_dismiss_disabled_signal;
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  attach context parent node;
  mount_children context node children;
  node

let tooltip ?key ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?anchor ?anchor_alignment ?anchor_offset ?tooltip_delay (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.tooltip context in
  apply_universal ?key ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node AnchorValue) (Option.map anchor_value anchor);
  Option.iter (Lui_ui.string_property context node AnchorAlignmentValue) (Option.map anchor_alignment_value anchor_alignment);
  Option.iter (Lui_ui.float_property context node AnchorOffset) anchor_offset;
  Option.iter (Lui_ui.int_property context node TooltipDelay) tooltip_delay;
  attach context parent node;
  
  node

let toast ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?duration ?label ?toast_class ?on_dismiss (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.toast context in
  apply_universal ?key ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.int_property context node DurationValue) duration;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.string_property context node StyleClass) toast_class;
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  attach context parent node;
  mount_children context node children;
  node

let toast_content ?status ~close ?(max_height = 320) ?body_action children context parent =
  let fixed child = column ~shrink:0. [child] in
  let body =
    scroll ~max_height ~style_class:"lui-toast-body"
      ~data_attrs:["data-lui-swipe-ignore", ""]
      [column ~min_width:0 children] in
  let body_children =
    match body_action with
    | None -> [body]
    | Some (`Before action) -> [fixed action; body]
    | Some (`After action) -> [body; fixed action] in
  (* Web places the row inside a flex row. Native toasts already stretch
     their children, and SwiftUI frames resolve against the enclosing window. *)
  let frame = if Lui_ui.host context = WebHost then Some `horizontal else None in
  row ?container_relative_frame:frame ~min_width:0 ~cross:`start ~gap:8
    (Option.to_list (Option.map fixed status)
     @ [ column ~grow:1. ~min_width:0 ~gap:12 body_children
       ; fixed close ]) context parent

let file_picker ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?source ?request ?request_signal ?types ?types_signal ?multiple ?multiple_signal ?disabled ?disabled_signal ?completion ?completion_signal ?on_picked ?on_dismiss ?accept ?accept_signal ?directory ?directory_signal (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.file_picker context in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.string_property context node PickerSource) (Option.map file_picker_source_value source);
  Option.iter
    (fun token ->
      Lui_ui.value_property context node PickerRequest
        (file_picker_token_wire_value token))
    request;
  Option.iter
    (fun source ->
      Lui_ui.value_property_signal context node PickerRequest
        (owned_map context
           (fun token -> file_picker_token_wire_value token)
           source))
    request_signal;
  Option.iter (Lui_ui.string_property context node PickerTypes) types;
  Option.iter (Lui_ui.string_property_signal context node PickerTypes) types_signal;
  Option.iter (Lui_ui.bool_property context node PickerMultiple) multiple;
  Option.iter (Lui_ui.bool_property_signal context node PickerMultiple) multiple_signal;
  Option.iter (Lui_ui.string_property context node PickerAccept) accept;
  Option.iter (Lui_ui.string_property_signal context node PickerAccept) accept_signal;
  Option.iter (Lui_ui.bool_property context node PickerDirectory) directory;
  Option.iter (Lui_ui.bool_property_signal context node PickerDirectory) directory_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter
    (fun token ->
      Lui_ui.value_property context node PickerCompletion
        (file_picker_token_wire_value token))
    completion;
  Option.iter
    (fun source ->
      Lui_ui.value_property_signal context node PickerCompletion
        (owned_map context
           (fun token -> file_picker_token_wire_value token)
           source))
    completion_signal;
  Option.iter (register_picked context node) on_picked;
  Option.iter (register_dismiss context node) on_dismiss;
  attach context parent node;
  mount_children context node children;
  node

let toolbar ?key ?gap ?padding ?background ?border_width ?corner_radius ?height ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?orientation ~label ?toolbar_gap ?toolbar_class ?placement (children : toolbar_el list) : t =
 fun context parent ->
  let node = Lui_ui.toolbar context in
  apply_universal ?key ?gap ?padding ?background ?border_width ?corner_radius ?height ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.string_property context node OrientationValue) (Option.map orientation_value orientation);
  Lui_ui.string_property context node AccessibilityLabel label;
  Option.iter (Lui_ui.int_property context node Gap) toolbar_gap;
  Option.iter (Lui_ui.string_property context node StyleClass) toolbar_class;
  Option.iter (fun value -> Lui_ui.string_property context node PlacementValue (toolbar_placement_value value)) placement;
  attach context parent node;
  mount_children context node children;
  node

let accordion ?key ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~title ?title_signal ?selected ?selected_signal ?accordion_height ?on_toggle ?on_context_menu (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.accordion context in
  apply_universal ?key ?height ?accessibility_identifier ?accessibility_identifier_signal ?style_class ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.string_property context node TextValue title;
  Option.iter (Lui_ui.string_property_signal context node TextValue) title_signal;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.int_property context node HeightValue) accordion_height;
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  apply_pointer_events context node ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  node

let menu_item ?style ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?icon ?icon_signal ?selection_placement ?variant ?size ?selected ?checked ?selected_signal ?checked_signal ?disabled ?disabled_signal ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?tooltip ?tooltip_signal ?shortcut_hint ?shortcut_hint_signal ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.menu_item context in
  apply_universal ?key ?gap ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node SelectionPlacementValue)
    (Option.map icon_placement_value selection_placement);
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node SizeValue) (Option.map control_size_value size);
  let selected = match selected with Some _ -> selected | None -> checked in
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  let selected_signal =
    match selected_signal with
    | Some _ -> selected_signal
    | None -> checked_signal
  in
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  Option.iter (Lui_ui.string_property context node TooltipText) tooltip;
  Option.iter (Lui_ui.string_property_signal context node TooltipText) tooltip_signal;
  Option.iter (Lui_ui.string_property context node TooltipKeys) shortcut_hint;
  Option.iter (Lui_ui.string_property_signal context node TooltipKeys) shortcut_hint_signal;
  Option.iter (Slot_style.apply context node) style;
  attach context parent node;
  mount_children context node children;
  node

let menu_trigger ?key ?accessibility_identifier ?accessibility_identifier_signal ?foreground ?foreground_signal ?style_class ?data_attrs ?data_attrs_signal ?text ?text_signal ?icon ?icon_signal ?label ?disabled ?disabled_signal (child : dropdown_menu_el) : _ el =
 fun context parent ->
  let node = Lui_ui.menu_trigger context in
  Option.iter (Lui_ui.key context node) key;
  Option.iter (Lui_ui.string_property context node AccessibilityIdentifier) accessibility_identifier;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityIdentifier) accessibility_identifier_signal;
  Option.iter (Lui_ui.string_property context node ForegroundValue) foreground;
  Option.iter (Lui_ui.string_property_signal context node ForegroundValue) foreground_signal;
  Option.iter (Lui_ui.string_property context node StyleClass) style_class;
  Option.iter
    (fun pairs ->
       Lui_ui.string_property context node DataAttrs
         (data_attrs_encode pairs))
    data_attrs;
  Option.iter
    (fun source ->
       Lui_ui.string_property_signal context node DataAttrs
         (owned_map context data_attrs_encode source))
    data_attrs_signal;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  attach context parent node;
  ignore (child context (Some node));
  node

let menu ?style ?key ?accessibility_identifier ?foreground ?style_class ?data_attrs ?data_attrs_signal ?text
    ?text_signal ?icon ?icon_signal ?label ?disabled ?disabled_signal
    ?on_dismiss entries : _ el =
 fun context parent ->
  menu_trigger ?key ?accessibility_identifier ?foreground ?style_class ?data_attrs ?data_attrs_signal
      ?text ?text_signal ?icon ?icon_signal ?label ?disabled
      ?disabled_signal (dropdown_menu ?style ?on_dismiss entries) context parent

let submenu ?style ?key ?text ?icon ?label ?disabled ?disabled_signal ?on_dismiss entries : _ el =
  menu ?style ?key ?text ?icon ?label ?disabled ?disabled_signal ?on_dismiss entries

let list_item ?key ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?icon ?icon_signal ?icon_placement ?accessibility_hint ?label ?label_signal ?accessibility_value ?accessibility_value_signal ?role ?tree_level ?expanded ?expanded_signal ?selected ?selected_signal ?disabled ?disabled_signal ?on_press ?on_long_press ?on_double_press ?on_submit ?on_toggle ?separator ?swipe_actions ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ?list_marker ?transition (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.list_item context in
  apply_universal ?key ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node KeyValue) key;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal)) icon_signal;
  Option.iter (Lui_ui.string_property context node IconPlacementValue) (Option.map icon_placement_value icon_placement);
  Option.iter (Lui_ui.string_property context node AccessibilityHint) accessibility_hint;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityLabel) label_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityValue) accessibility_value;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityValue) accessibility_value_signal;
  Option.iter (Lui_ui.string_property context node RoleValue) (Option.map role_value role);
  Option.iter (Lui_ui.int_property context node TreeLevel) tree_level;
  Option.iter (Lui_ui.bool_property context node Expanded) expanded;
  Option.iter (Lui_ui.bool_property_signal context node Expanded) expanded_signal;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  Option.iter (Lui_ui.bool_property_signal context node Selected) selected_signal;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  Option.iter (Lui_ui.string_property context node SeparatorValue)
    (Option.map separator_value separator);
  Option.iter (Lui_ui.string_property context node ListStyle)
    (Option.map list_marker_value list_marker);
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  (match on_long_press with
   | Some handler ->
     enable context node LongPressEnabled;
     register_long_press context node handler
   | None -> ());
  (match on_double_press with
   | Some handler ->
     enable context node DoublePressEnabled;
     register_double_press context node handler
   | None -> ());
  (match on_submit with
   | Some handler ->
     enable context node SubmitEnabled;
     register_submit context node handler
   | None -> ());
  (match on_toggle with
   | Some handler ->
     enable context node ToggleEnabled;
     register_toggle context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ?on_context_menu ();
  attach context parent node;
  mount_children context node children;
  Option.iter
    (fun actions ->
       let container = Lui_ui.swipe_actions context in
       attach context (Some node) container;
       mount_children context container actions)
    swipe_actions;
  node

let list_section ?key ?accessibility_identifier ?separator ?header ?footer
    (children : t list) : _ el =
 fun context parent ->
  let node = Lui_ui.list_section context in
  Option.iter (Lui_ui.key context node) key;
  Option.iter (Lui_ui.string_property context node KeyValue) key;
  Option.iter
    (Lui_ui.string_property context node AccessibilityIdentifier)
    accessibility_identifier;
  Option.iter (Lui_ui.string_property context node SeparatorValue)
    (Option.map separator_value separator);
  attach context parent node;
  Option.iter
    (fun content ->
       let slot = Lui_ui.list_section_header context in
       attach context (Some node) slot;
       ignore (content context (Some slot)))
    header;
  mount_children context node children;
  Option.iter
    (fun content ->
       let slot = Lui_ui.list_section_footer context in
       attach context (Some node) slot;
       ignore (content context (Some slot)))
    footer;
  node

let swipe_actions ?key ?accessibility_identifier
    (children : swipe_action_el list) : _ el =
 fun context parent ->
  let node = Lui_ui.swipe_actions context in
  Option.iter (Lui_ui.key context node) key;
  Option.iter
    (Lui_ui.string_property context node AccessibilityIdentifier)
    accessibility_identifier;
  attach context parent node;
  mount_children context node children;
  node

let swipe_action ?key ?accessibility_identifier ?text ?text_signal ?icon
    ?icon_signal ?variant ?edge ?background ?disabled ?on_press
    ?on_press_detail ?on_pointer_down ?on_pointer_up (_children : nothing list) : swipe_action_el =
 fun context parent ->
  let node = Lui_ui.swipe_action context in
  Option.iter (Lui_ui.key context node) key;
  Option.iter
    (Lui_ui.string_property context node AccessibilityIdentifier)
    accessibility_identifier;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue)
    text_signal;
  Option.iter (Lui_ui.string_property context node InlineIconName)
    (Option.map icon_value icon);
  Option.iter
    (fun signal ->
       Lui_ui.string_property_signal context node InlineIconName
         (owned_map context icon_value signal))
    icon_signal;
  Option.iter (Lui_ui.string_property context node VariantValue)
    (Option.map variant_value variant);
  Option.iter (Lui_ui.string_property context node EdgeValue)
    (Option.map swipe_edge_value edge);
  Option.iter (Lui_ui.string_property context node BackgroundValue) background;
  Option.iter (Lui_ui.disabled context node) disabled;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ();
  attach context parent node;
  node

let avatar ?key ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?text ?text_signal ?image ?image_signal ?source_x ?source_y ?source_width ?source_height ?label ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Avatar in
  apply_universal ?key ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.int_property context node ImageIdValue) image;
  Option.iter (Lui_ui.int_property_signal context node ImageIdValue) image_signal;
  Option.iter (Lui_ui.float_property context node SourceX) source_x;
  Option.iter (Lui_ui.float_property context node SourceY) source_y;
  Option.iter (Lui_ui.float_property context node SourceWidth) source_width;
  Option.iter (Lui_ui.float_property context node SourceHeight) source_height;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  
  node

let image ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?image ?image_signal ?url ?url_signal ?alt ?loading ?referrer_policy ?on_load ?source_x ?source_y ?source_width ?source_height ?label ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context Image in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.int_property context node ImageIdValue) image;
  Option.iter (Lui_ui.int_property_signal context node ImageIdValue) image_signal;
  Option.iter (Lui_ui.string_property context node UrlValue) url;
  Option.iter (Lui_ui.string_property_signal context node UrlValue) url_signal;
  Option.iter (Lui_ui.string_property context node AltValue) alt;
  Option.iter (Lui_ui.string_property context node LoadingValue) (Option.map image_loading_value loading);
  Option.iter (Lui_ui.string_property context node ReferrerPolicy) (Option.map referrer_policy_value referrer_policy);
  Option.iter (register_load context node) on_load;
  Option.iter (Lui_ui.float_property context node SourceX) source_x;
  Option.iter (Lui_ui.float_property context node SourceY) source_y;
  Option.iter (Lui_ui.float_property context node SourceWidth) source_width;
  Option.iter (Lui_ui.float_property context node SourceHeight) source_height;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;

  node

let media_surface ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?surface ?surface_signal ?label ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context MediaSurface in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.int_property context node SurfaceIdValue) surface;
  Option.iter (Lui_ui.int_property_signal context node SurfaceIdValue) surface_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  
  node

let link ?key ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?url ?url_signal ?target ?text ?text_signal ?icon ?icon_signal ?icon_placement ?label ?disabled ?disabled_signal ?on_press ?on_press_detail ?transition (children : t list) : t =
 fun context parent ->
  let node = Lui_ui.create context Link in
  apply_universal ?key ?main ?cross ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node UrlValue) url;
  Option.iter (Lui_ui.string_property_signal context node UrlValue) url_signal;
  Option.iter (Lui_ui.string_property context node TargetValue) (Option.map link_target_value target);
  Option.iter (Lui_ui.string_property context node TextValue) text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node IconPlacementValue) (Option.map icon_placement_value icon_placement);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  Option.iter (Lui_ui.disabled context node) disabled;
  Option.iter (Lui_ui.disabled_signal context node) disabled_signal;
  (match on_press with
   | Some handler -> enable context node PressEnabled;register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ();
  attach context parent node;
  mount_children context node children;
  node

let file_image ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?path ?path_signal ?max_pixel_size ?fit ?label ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up ?transition (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context FileImage in
  apply_universal ?key ?grow ?padding ?padding_horizontal ?padding_vertical ?margin ?margin_horizontal ?margin_vertical ?margin_top ?margin_right ?margin_bottom ?margin_left ?background ?foreground ?border_color ?border_width ?corner_radius ?width ?height ?min_width ?max_width ?min_height ?max_height ?container_relative_frame ?container_relative_frame_inset ?accessibility_identifier ?accessibility_identifier_signal ?foreground_signal ?background_signal ?style_class ?data_attrs ?data_attrs_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?transition context node;
  Option.iter (Lui_ui.string_property context node PathValue) path;
  Option.iter (Lui_ui.string_property_signal context node PathValue) path_signal;
  Option.iter (Lui_ui.int_property context node MaxPixelSize) max_pixel_size;
  Option.iter (Lui_ui.string_property context node ImageFitValue)
    (Option.map image_fit_value fit);
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ();
  attach context parent node;
  
  node

let file_preview ?key ?path ?path_signal ?accessibility_identifier ?accessibility_identifier_signal ?on_dismiss (_children : nothing list) : t =
 fun context parent ->
  let node = Lui_ui.create context FilePreview in
  Option.iter (Lui_ui.key context node) key;
  Option.iter (Lui_ui.string_property context node PathValue) path;
  Option.iter (Lui_ui.string_property_signal context node PathValue) path_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityIdentifier) accessibility_identifier;
  Option.iter (Lui_ui.string_property_signal context node AccessibilityIdentifier) accessibility_identifier_signal;
  (match on_dismiss with
   | Some handler -> register_dismiss context node handler
   | None -> ());
  attach context parent node;
  
  node

let stepper ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~active ?active_signal ?label (children : step_el list) : t =
 fun context parent ->
  let node = Lui_ui.create context Stepper in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.int_property context node ActiveIndex active;
  Option.iter (Lui_ui.int_property_signal context node ActiveIndex) active_signal;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let step ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~text ?text_signal (_children : nothing list) : step_el =
 fun context parent ->
  let node = Lui_ui.step context in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.string_property context node TextValue text;
  Option.iter (Lui_ui.string_property_signal context node TextValue) text_signal;
  attach context parent node;
  
  node

let timeline ?key ?gap ?grow ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ?label (children : timeline_item_el list) : t =
 fun context parent ->
  let node = Lui_ui.timeline context in
  apply_universal ?key ?gap ?grow ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Option.iter (Lui_ui.string_property context node AccessibilityLabel) label;
  attach context parent node;
  mount_children context node children;
  node

let timeline_item ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave ~title ?title_signal ?description ?meta ?indicator ?icon ?icon_signal ?variant ?connector ?selected ?on_press ?on_press_detail ?on_pointer_down ?on_pointer_up (_children : nothing list) : timeline_item_el =
 fun context parent ->
  let node = Lui_ui.timeline_item context in
  apply_universal ?key ?accessibility_identifier ?accessibility_identifier_signal ?on_appear ?on_frame ?on_pointer_enter ?on_pointer_leave context node;
  Lui_ui.string_property context node TitleValue title;
  Option.iter (Lui_ui.string_property_signal context node TitleValue) title_signal;
  Option.iter (Lui_ui.string_property context node DescriptionValue) description;
  Option.iter (Lui_ui.string_property context node MetaValue) meta;
  Option.iter (Lui_ui.string_property context node IndicatorValue) indicator;
  Option.iter (Lui_ui.string_property context node InlineIconName) (Option.map icon_value icon);
  Option.iter (fun signal_ -> Lui_ui.string_property_signal context node InlineIconName (owned_map context icon_value signal_)) icon_signal;
  Option.iter (Lui_ui.string_property context node VariantValue) (Option.map variant_value variant);
  Option.iter (Lui_ui.bool_property context node Connector) connector;
  Option.iter (Lui_ui.bool_property context node Selected) selected;
  (match on_press with
   | Some handler ->
     enable context node PressEnabled;
     register_press context node handler
   | None -> ());
  apply_pointer_events context node ?on_press_detail ?on_pointer_down ?on_pointer_up ();
  attach context parent node;
  
  node

let themed ?tokens ?tokens_signal ?mode ?mode_signal (element : 'kind el) : 'kind el =
 fun context parent ->
  let node = element context parent in
  Option.iter (Lui_ui.theme context node) tokens;
  Option.iter (Lui_ui.theme_signal context node) tokens_signal;
  Option.iter (Lui_ui.theme_mode context node) mode;
  Option.iter (Lui_ui.theme_mode_signal context node) mode_signal;
  node

let toolbar_button = button
let toolbar_icon_button = icon_button
let toolbar_toggle_button = toggle_button
let toolbar_button_group = button_group
let toolbar_toggle_group = toggle_group
let toolbar_checkbox = checkbox
let toolbar_switch = switch_
let toolbar_toggle = toggle
let toolbar_radio_group = radio_group
let toolbar_select = select
let toolbar_combobox = combobox
let toolbar_text_field = text_field
let toolbar_secure_field = secure_field
let toolbar_input = input
let toolbar_search_field = search_field
let toolbar_menu_item = menu_item
let toolbar_menu_trigger = menu_trigger
let toolbar_spacer = spacer
let toolbar_divider = divider
let toolbar_text = text
let toolbar_menu = menu
let toolbar_separator = separator
let dropdown_menu_item = menu_item
let dropdown_menu_trigger = menu_trigger
let dropdown_menu_submenu = submenu
let dropdown_menu_separator = separator
let dropdown_menu_divider = divider
let list_section_item = list_item
let tree_row = row
let tree_column = column ?padding_horizontal_signal:None ?width_signal:None
let tree_panel = panel
let tree_card = card
let tree_box = box
let tree_list_item = list_item
let tree_virtual_list = virtual_list

let context_menu_item ?text ?text_signal ?icon ?icon_signal ?foreground
    ?foreground_signal ?variant ?selected ?selected_signal ?checked ?checked_signal
    ?disabled ?disabled_signal ?accessibility_identifier
    ?accessibility_identifier_signal ~on_press () : context_menu_item_el =
  menu_item ?text ?text_signal ?icon ?icon_signal ?foreground ?foreground_signal
    ?variant ?selected ?selected_signal ?checked ?checked_signal ?disabled
    ?disabled_signal ?accessibility_identifier ?accessibility_identifier_signal
    ~on_press []

let context_menu_separator () : context_menu_item_el = separator []
let dropdown_menu_view (element : dropdown_menu_el) : t = element

let if_step = if_
let reactive_step = dyn
let if_timeline_item = if_
let reactive_timeline_item = dyn
let if_bottom_tab = if_
let reactive_bottom_tab = dyn
let if_table_row = if_
let reactive_table_row = dyn
let if_table_cell = if_
let reactive_table_cell = dyn
let if_radio = if_
let reactive_radio = dyn
let if_swipe_action = if_
let reactive_swipe_action = dyn
let if_input_group_actions = if_
let reactive_input_group_actions = dyn
let keyed_dropdown_menu_item = keyed
let if_dropdown_menu_item = if_
let reactive_dropdown_menu_item = dyn
let keyed_context_menu_item = keyed
let if_context_menu_item = if_
let reactive_context_menu_item = dyn
let keyed_toolbar = keyed
let if_toolbar = if_
let reactive_toolbar = dyn
let keyed_list_section_item = keyed
let if_list_section_item = if_
let reactive_list_section_item = dyn
let keyed_tree = keyed
let if_tree = if_
let reactive_tree = dyn
let reactive_dropdown_menu = dyn

let scoped_step = scoped
let scoped_timeline_item = scoped
let scoped_bottom_tab = scoped
let scoped_table_row = scoped
let scoped_table_cell = scoped
let scoped_radio = scoped
let scoped_input_group_actions = scoped
let scoped_swipe_action = scoped
let scoped_dropdown_menu_item = scoped
let scoped_context_menu_item = scoped
let scoped_toolbar = scoped
let scoped_list_section_item = scoped
let scoped_tree = scoped
let scoped_dropdown_menu = scoped
