(* Responsive grid, flex, and container-query layout for retained web nodes.
   CSS performs track sizing and flex line layout; ResizeObserver supplies the
   container content box for adaptive tracks and query evaluation. *)

open Lui_protocol
open Lui_web_types

module W = Webapi.Dom
module Store = Lui_web_store

type resize_observer
type resize_entry
type resize_rect

external resize_observer_make : (resize_entry array -> unit) -> resize_observer
  = "ResizeObserver" [@@mel.new]
external resize_observe : resize_observer -> W.Element.t -> unit = "observe"
  [@@mel.send]
external resize_disconnect : resize_observer -> unit = "disconnect" [@@mel.send]
external resize_entry_rect : resize_entry -> resize_rect = "contentRect"
  [@@mel.get]
external resize_rect_width : resize_rect -> float = "width" [@@mel.get]
external resize_rect_height : resize_rect -> float = "height" [@@mel.get]
external parse_float : string -> float = "parseFloat" [@@mel]

type axis = Width_axis | Height_axis

type grid_policy =
  | Legacy_columns of int option
  | Explicit_columns of Lui_layout_spec.track list
  | Adaptive_columns of int
  | Query_columns of int

let set_style dom_node name value =
  let scope = W.HtmlElement.style (W.Element.unsafeAsHtmlElement dom_node) in
  if W.CssStyleDeclaration.getPropertyValue name scope <> value then
    W.CssStyleDeclaration.setProperty name value "" scope

let computed_value document element name =
  match W.HtmlDocument.defaultView (W.Document.unsafeAsHtmlDocument document) with
  | None -> ""
  | Some window ->
      W.CssStyleDeclaration.getPropertyValue name
        (W.Window.getComputedStyle element window)

let computed_pixels document element name =
  let value = parse_float (computed_value document element name) in
  if Float.is_finite value then value else 0.

(* clientWidth rounds fractional tracks. A property-only refresh may not
   trigger ResizeObserver again, so use the resolved CSS content size. *)
let measured_content_size dom_node =
  let document = W.Element.ownerDocument dom_node in
  let px = computed_pixels document dom_node in
  let border_box = computed_value document dom_node "box-sizing" = "border-box" in
  let inset side = px ("padding-" ^ side) +. px ("border-" ^ side ^ "-width") in
  let content axis first last =
    if border_box then max 0. (px axis -. inset first -. inset last)
    else px axis
  in
  content "width" "left" "right", content "height" "top" "bottom"

let property renderer node property =
  Store.property renderer.web_store node property

let frame_axes_definite value axis =
  match axis with
  | Width_axis -> value = "horizontal" || value = "both"
  | Height_axis -> value = "vertical" || value = "both"

let explicit_axis_size renderer node axis =
  let sized =
    match axis with
    | Width_axis ->
        (match property renderer node WidthValue with
         | Some (IntValue _) -> true
         | _ -> false)
        || (match property renderer node WidthViewport with
            | Some (FloatValue _) -> true
            | _ -> false)
    | Height_axis ->
        (match property renderer node HeightValue with
         | Some (IntValue _) -> true
         | _ -> false)
        || (match property renderer node HeightViewport with
            | Some (FloatValue _) -> true
            | _ -> false)
  in
  sized
  ||
  (match property renderer node ContainerRelativeFrameValue with
   | Some (StringValue axes) -> frame_axes_definite axes axis
   | _ -> false)

let has_grow renderer node =
  match property renderer node GrowValue with
  | Some (FloatValue grow) -> grow > 0.
  | _ -> false

let normal_or_stretch value = value = "" || value = "normal" || value = "stretch"

let item_stretches document parent child axis ~grid =
  let self_name, parent_name =
    if grid && axis = Width_axis then ("justify-self", "justify-items")
    else ("align-self", "align-items")
  in
  let self = computed_value document child self_name in
  if self = "stretch" then true
  else if self = "" || self = "auto" || self = "normal" then
    normal_or_stretch (computed_value document parent parent_name)
  else false

let block_level_child display =
  match display with
  | "" | "block" | "flow-root" | "flex" | "grid" | "table" -> true
  | _ -> not (String.starts_with ~prefix:"inline" display)

(* Positive query thresholds must not be driven by a dimension that the
   element sized to its own content. Walk the retained formatting context and
   accept only dimensions backed by a definite size, a stretched cross axis, or
   a growing flex main axis. Browser layout remains authoritative for the
   measurement itself. *)
let rec axis_bounded renderer node axis depth =
  if depth > 512 then false
  else if explicit_axis_size renderer node axis then true
  else
    match Store.node renderer.web_store node with
    | None -> false
    | Some current ->
        (match current.retained_parent with
         | None -> axis = Width_axis
         | Some parent_id ->
             (match Store.node renderer.web_store parent_id with
              | None -> false
              | Some parent ->
                  if Store.standard_kind_is parent Root then
                    axis_bounded renderer parent_id axis (depth + 1)
                  else if not (axis_bounded renderer parent_id axis (depth + 1)) then false
                  else
                    let document = renderer.web_document in
                    let parent_element = Lazy.force parent.platform_node
                    and child_element = Lazy.force current.platform_node in
                    let position = computed_value document child_element "position" in
                    if position = "absolute" || position = "fixed" then false
                    else if axis = Width_axis &&
                            property renderer node WidthValue = Some (StringValue "100%")
                    then true
                    else
                      let display = computed_value document parent_element "display" in
                      if display = "flex" || display = "inline-flex" then
                        let direction =
                          computed_value document parent_element "flex-direction"
                        in
                        let horizontal = direction <> "column" && direction <> "column-reverse" in
                        let main_axis =
                          (horizontal && axis = Width_axis)
                          || ((not horizontal) && axis = Height_axis)
                        in
                        if main_axis then has_grow renderer node
                        else item_stretches document parent_element child_element axis ~grid:false
                      else if display = "grid" || display = "inline-grid" then
                        (match Store.standard_kind parent with
                         | Some Scroll -> false
                         | _ -> item_stretches document parent_element child_element axis ~grid:true)
                      else
                        axis = Width_axis
                        && block_level_child (computed_value document child_element "display")))

let query_target renderer node width height =
  match property renderer node ContainerQuery with
  | Some (StringValue query) ->
      let bounded_width = if axis_bounded renderer node Width_axis 0 then width else 0.
      and bounded_height = if axis_bounded renderer node Height_axis 0 then height else 0. in
      Lui_layout_spec.resolve_query ~width:bounded_width ~height:bounded_height query
  | _ -> None

let track_css = function
  | Lui_layout_spec.Auto -> "auto"
  | Lui_layout_spec.Px width -> string_of_int width ^ "px"
  | Lui_layout_spec.Fr weight ->
      "minmax(0, " ^ string_of_int weight ^ "fr)"

let tracks_css tracks = String.concat " " (List.map track_css tracks)

let equal_columns count =
  "repeat(" ^ string_of_int count ^ ", minmax(0, 1fr))"

let apply_equal_columns dom_node count =
  set_style dom_node "grid-auto-flow" "row";
  set_style dom_node "grid-auto-columns" "auto";
  set_style dom_node "grid-template-columns" (equal_columns count)

let apply_legacy_columns dom_node = function
  | None ->
      set_style dom_node "grid-auto-flow" "";
      set_style dom_node "grid-auto-columns" "";
      set_style dom_node "grid-template-columns" ""
  | Some 0 ->
      set_style dom_node "grid-auto-flow" "column";
      set_style dom_node "grid-auto-columns" "minmax(0, 1fr)";
      set_style dom_node "grid-template-columns" "none"
  | Some count -> apply_equal_columns dom_node count

let adaptive_count minimum width gap =
  let pitch = float_of_int (minimum + gap) in
  if pitch <= 0. then 1
  else max 1 (int_of_float (floor ((width +. float_of_int gap) /. pitch)))

let adaptive_count_for renderer node minimum width gap =
  if axis_bounded renderer node Width_axis 0 then adaptive_count minimum width gap
  else 1

let fallback_columns renderer node =
  match property renderer node GridColumns with
  | Some (IntValue count) when count > 0 -> Legacy_columns (Some count)
  | count ->
      match property renderer node GridTemplateRows, Store.node renderer.web_store node with
      | rows, Some grid when rows <> None ||
          Lui_sequence.exists (fun id -> Store.int_property renderer id GridRowSpan 1 > 1)
            grid.retained_children ->
          (* Auto-flow by column would fill explicit or spanned rows first. *)
          let visible = Lui_sequence.fold_left (fun n id ->
            if property renderer id DisplayValue = Some (StringValue "none") then n else n + 1)
            0 grid.retained_children in
          Legacy_columns (Some (max 1 visible))
      | _ -> Legacy_columns (if count = None then None else Some 0)

let grid_policy renderer node width height =
  match query_target renderer node width height with
  | Some (Lui_layout_spec.Columns count) -> Query_columns count
  | _ ->
      (match property renderer node GridTemplateColumns with
       | Some (StringValue value) ->
           (match Lui_layout_spec.parse_columns value with
            | Some (Lui_layout_spec.Adaptive minimum) -> Adaptive_columns minimum
            | Some (Lui_layout_spec.Tracks tracks) -> Explicit_columns tracks
            | None -> fallback_columns renderer node)
       | _ -> fallback_columns renderer node)

let policy_column_count renderer node width = function
  | Query_columns count -> Some count
  | Explicit_columns tracks -> Some (List.length tracks)
  | Adaptive_columns minimum ->
      let gap = Store.int_property renderer node Gap 0 in
      Some (adaptive_count_for renderer node minimum width gap)
  | Legacy_columns (Some count) when count > 0 -> Some count
  | Legacy_columns _ -> None

let apply_grid_policy renderer node dom_node width policy =
  match policy with
  | Query_columns count -> apply_equal_columns dom_node count
  | Explicit_columns tracks ->
      set_style dom_node "grid-auto-flow" "row";
      set_style dom_node "grid-auto-columns" "auto";
      set_style dom_node "grid-template-columns" (tracks_css tracks)
  | Adaptive_columns minimum ->
      let gap = Store.int_property renderer node Gap 0 in
      apply_equal_columns dom_node (adaptive_count_for renderer node minimum width gap)
  | Legacy_columns columns -> apply_legacy_columns dom_node columns

let span_style span = "span " ^ string_of_int span ^ " / span " ^ string_of_int span

let apply_column_span element count span =
  let clamped = match count with
    | Some count -> max 1 (min span count)
    | None -> span
  in
  set_style element "grid-column" (span_style clamped)

let sync_child_spans renderer column_count child =
  match Store.node renderer.web_store child with
  | Some current ->
      (match Property_map.find_opt GridColumnSpan current.retained_properties with
       | Some (IntValue span) ->
           apply_column_span (Lazy.force current.platform_node) column_count span
       | _ -> ())
  | None -> ()

let sync_grid_children renderer column_count grid =
  match Store.node renderer.web_store grid with
  | Some current ->
      Lui_sequence.iter (sync_child_spans renderer column_count) current.retained_children
  | None -> ()

let refresh_grid_rows renderer node dom_node =
  match property renderer node GridTemplateRows with
  | Some (StringValue value) ->
      (match Lui_layout_spec.parse_tracks value with
       | Some tracks -> set_style dom_node "grid-template-rows" (tracks_css tracks)
       | None -> set_style dom_node "grid-template-rows" "")
  | _ -> set_style dom_node "grid-template-rows" ""

let refresh_grid renderer node dom_node width height =
  let policy = grid_policy renderer node width height in
  apply_grid_policy renderer node dom_node width policy;
  refresh_grid_rows renderer node dom_node;
  sync_grid_children renderer (policy_column_count renderer node width policy) node

let authored_direction renderer node kind =
  match (kind, property renderer node OrientationValue) with
  | Row, Some (StringValue "vertical") -> Some false
  | Row, Some (StringValue _) -> Some true
  | _ -> None

let refresh_direction renderer node kind dom_node width height =
  let queried =
    match query_target renderer node width height with
    | Some Lui_layout_spec.Row -> Some true
    | Some Lui_layout_spec.Column -> Some false
    | _ -> None
  in
  match (queried, authored_direction renderer node kind) with
  | Some horizontal, _ ->
      set_style dom_node "flex-direction" (if horizontal then "row" else "column")
  | None, Some horizontal ->
      set_style dom_node "flex-direction" (if horizontal then "row" else "column")
  | None, None -> set_style dom_node "flex-direction" ""

let refresh_with_size renderer node kind dom_node width height =
  match kind with
  | Grid -> refresh_grid renderer node dom_node width height
  | Row | Column -> refresh_direction renderer node kind dom_node width height
  | _ -> ()

let template_is_adaptive renderer node =
  match property renderer node GridTemplateColumns with
  | Some (StringValue value) ->
      (match Lui_layout_spec.parse_columns value with
       | Some (Lui_layout_spec.Adaptive _) -> true
       | _ -> false)
  | _ -> false

let observer_needed renderer node kind =
  match (kind, property renderer node ContainerQuery) with
  | (Row | Column | Grid), Some (StringValue _) -> true
  | Grid, _ -> template_is_adaptive renderer node
  | _ -> false

let cleanup renderer node =
  match Hashtbl.find_opt renderer.web_layout_cleanups node with
  | Some release ->
      Hashtbl.remove renderer.web_layout_cleanups node;
      release ()
  | None -> ()

let sync_observer renderer node kind dom_node needed =
  if needed then begin
    if not (Hashtbl.mem renderer.web_layout_cleanups node) then begin
      let disposed = ref false in
      let observer =
        resize_observer_make (fun entries ->
            if not !disposed && Array.length entries > 0 then begin
              let rect = resize_entry_rect entries.(0) in
              refresh_with_size renderer node kind dom_node
                (resize_rect_width rect) (resize_rect_height rect)
            end)
      in
      resize_observe observer dom_node;
      Hashtbl.replace renderer.web_layout_cleanups node (fun () ->
          disposed := true;
          resize_disconnect observer)
    end
  end
  else cleanup renderer node

(* Most size and grow updates belong to ordinary stacks. Avoid forcing a
   browser layout for them, or for each item inserted into a large grid. *)
let sync renderer node kind dom_node =
  let needed = observer_needed renderer node kind in
  let width, height = if needed then measured_content_size dom_node else (0., 0.) in
  refresh_with_size renderer node kind dom_node width height;
  sync_observer renderer node kind dom_node needed

let size_changed renderer node kind dom_node =
  match kind with
  | (Row | Column | Grid) when observer_needed renderer node kind ->
      let width, height = measured_content_size dom_node in
      refresh_with_size renderer node kind dom_node width height
  | _ -> ()

let sync_grid_child renderer parent child =
  match Store.node renderer.web_store parent with
  | Some grid when Store.standard_kind_is grid Grid ->
      (match property renderer child GridColumnSpan with
       | Some (IntValue _) ->
           let width, height =
             if observer_needed renderer parent Grid then
               measured_content_size (Lazy.force grid.platform_node)
             else (0., 0.)
           in
           let policy = grid_policy renderer parent width height in
           sync_child_spans renderer (policy_column_count renderer parent width policy) child
       | _ -> ())
  | _ -> ()

(* CSS leaves space unused when a line's grow weights total less than one.
   Scaling by the smallest positive weight works for wrapped lines too. *)
let sync_grow_weights renderer current =
  let children = current.retained_children in
  let unit_weight =
    if Store.bool_property_true current.retained_properties FlexLayout then
      Lui_sequence.fold_left (fun minimum child ->
        let grow = Store.float_property renderer child GrowValue 0. in
        if grow > 0. then min minimum grow else minimum) 1. children
    else 1.
  in
  Lui_sequence.iter (fun child ->
    match Store.node renderer.web_store child, property renderer child GrowValue with
    | Some item, Some (FloatValue grow) ->
        set_style (Lazy.force item.platform_node) "flex-grow" (Js.Float.toString (grow /. unit_weight))
    | _ -> ()) children
