type change =
  | Direction of [ `row | `column ]
  | Grid_layout | Full_width | Auto_width | Auto_height
  | Columns of int
  | Template of Lui_layout_spec.columns
  | Rows of Lui_layout_spec.track list
  | Gap of int | Padding of int
  | Main of [ `start | `center | `end_ | `space_between ]
  | Cross of [ `start | `center | `end_ | `stretch ]
  | Wrap of bool | Show of bool
  | Width of int | Height of int | Basis of int | Auto_basis
  | Column_span of int | Row_span of int | Order of int
  | Font_size of string | Line_height of string
  | Foreground of string | Background of string
  | Border_color of string | Border_width of int | Radius of int
  | Shadow of string
  | Padding_x of int | Padding_y of int
  | Padding_top of int | Padding_right of int | Padding_bottom of int | Padding_left of int
  | Margin of int | Margin_x of int | Margin_y of int
  | Margin_top of int | Margin_right of int | Margin_bottom of int | Margin_left of int
  | Min_width of int | Max_width of int | Min_height of int | Max_height of int
  | Grow of float | Shrink of float | Flex_layout of bool
  | Weight of int | Italic of bool | Decoration of string | Text_align of string
  | White_space of string | Text_overflow of string | Overflow of string
  | Opacity of float | Hover_opacity of float | Pressed_opacity of float | Disabled_opacity of float
  | Hover_background of string | Hover_foreground of string | Hover_border of string
  | Pressed_background of string | Focus_background of string | Focus_border of string
  | Hover_shadow of string | Pressed_shadow of string | Focus_shadow of string

module Bounds = Lui_responsive_bounds
module P = Lui_protocol

type layer = Utility | Explicit | Important
type rule = {
  layer : layer;
  container : string option;
  bounds : Bounds.t option;
  viewport : Bounds.t option;
  dark : bool;
  changes : change list;
}

let utility ?viewport ?(dark = false) ~important ~container ~bounds changes =
  { layer = (if important then Important else Utility); container; bounds; viewport; dark; changes }

let affects_grid rule =
  List.exists (function Grid_layout | Columns _ | Template _ | Rows _ -> true | _ -> false)
    rule.changes

let affects_span rule =
  List.exists (function Column_span _ | Row_span _ -> true | _ -> false) rule.changes

let needs_environment rule = rule.dark || Option.is_some rule.viewport

let cascade rules =
  List.stable_sort (fun a b -> compare a.layer b.layer) rules

let at ?container ?min_width ?max_width ?min_height ?max_height ?min_ratio
    ?max_ratio changes =
  let bounds = Bounds.make ?min_width ?max_width ?min_height ?max_height
    ?min_ratio ?max_ratio () in
  if changes = [] then invalid_arg "responsive rule needs at least one change";
  { layer = Explicit; container; bounds = Some bounds; viewport = None; dark = false; changes }

(* None masks an authored property for the duration of a match. *)
type result = {
  props : P.wire_value option P.Property_map.t;
  order : int;
}

let empty = { props = P.Property_map.empty; order = 0 }

type alignment = [ `start | `center | `end_ | `space_between | `stretch ]

let covered_keys = function
  | P.PaddingValue -> P.[PaddingHorizontal; PaddingVertical; PaddingLeft; PaddingRight; PaddingTop; PaddingBottom]
  | P.PaddingHorizontal -> P.[PaddingLeft; PaddingRight]
  | P.PaddingVertical -> P.[PaddingTop; PaddingBottom]
  | P.MarginValue -> P.[MarginHorizontal; MarginVertical; MarginLeft; MarginRight; MarginTop; MarginBottom]
  | P.MarginHorizontal -> P.[MarginLeft; MarginRight]
  | P.MarginVertical -> P.[MarginTop; MarginBottom]
  | _ -> []

let apply ?(authored = P.Property_map.empty) kind result change =
  let set prop value result =
    if not (P.property_supported kind prop) ||
       not (Option.fold ~none:true ~some:(P.property_value_supported_for_kind kind prop) value)
    then invalid_arg (Printf.sprintf "invalid responsive %s on %s"
      (Lui_wire_schema.property_name prop) (Lui_wire_schema.node_kind_name kind));
    let props = List.fold_left (fun props key ->
      if P.Property_map.mem key authored then P.Property_map.add key None props
      else P.Property_map.remove key props) result.props (covered_keys prop) in
    { result with props = P.Property_map.add prop value props }
  in
  let str key s = set key (Some (P.StringValue s)) in
  let float key n = set key (Some (P.FloatValue n)) in
  let int key x =
    if x < -1_000_000 || x > 1_000_000 then invalid_arg "invalid responsive length";
    set key (Some (P.IntValue x))
  in
  let alignment = function
    | `start -> "start" | `center -> "center" | `end_ -> "end"
    | `space_between -> "space_between" | `stretch -> "stretch"
  in
  match change with
  | Direction dir ->
      str P.ContainerQuery (if dir = `row then "0:0:row" else "0:0:column") result
  | Grid_layout ->
      if kind <> P.Grid then invalid_arg "grid utility requires a grid node";
      result
  | Full_width -> str P.WidthValue "100%" result
  | Auto_width -> str P.WidthValue "auto" result
  | Auto_height -> str P.HeightValue "auto" result
  | Columns n ->
      if n < 1 || n > 1024 then invalid_arg "invalid responsive column count";
      result |> set P.ContainerQuery None |> set P.GridTemplateColumns None |> int P.GridColumns n
  | Template tracks ->
      result |> set P.ContainerQuery None
        |> str P.GridTemplateColumns (Lui_layout_spec.encode_columns tracks)
  | Rows tracks -> str P.GridTemplateRows (Lui_layout_spec.encode_tracks tracks) result
  | Gap n -> int P.Gap n result
  | Padding n -> int P.PaddingValue n result
  | Main value -> str P.MainAlignment (alignment (value :> alignment)) result
  | Cross value -> str P.CrossAlignment (alignment (value :> alignment)) result
  | Wrap wrap -> str P.FlexWrap (if wrap then "wrap" else "nowrap") result
  | Show true -> set P.DisplayValue None result
  | Show false -> str P.DisplayValue "none" result
  | Width n -> int P.WidthValue n result
  | Height n -> int P.HeightValue n result
  | Basis n -> int P.FlexBasis n result
  | Auto_basis -> set P.FlexBasis None result
  | Column_span n -> int P.GridColumnSpan n result
  | Row_span n -> int P.GridRowSpan n result
  | Order order -> { result with order }
  | Font_size s -> str P.FontSize s result
  | Line_height s -> str P.LineHeight s result
  | Foreground s -> str P.ForegroundValue s result
  | Background s -> str P.BackgroundValue s result
  | Border_color s -> str P.BorderColorValue s result
  | Border_width n -> int P.BorderWidth n result
  | Radius n -> int P.CornerRadius n result
  | Shadow s -> str P.Shadow s result
  | Padding_x n -> int P.PaddingHorizontal n result
  | Padding_y n -> int P.PaddingVertical n result
  | Padding_top n -> int P.PaddingTop n result
  | Padding_right n -> int P.PaddingRight n result
  | Padding_bottom n -> int P.PaddingBottom n result
  | Padding_left n -> int P.PaddingLeft n result
  | Margin n -> int P.MarginValue n result
  | Margin_x n -> int P.MarginHorizontal n result
  | Margin_y n -> int P.MarginVertical n result
  | Margin_top n -> int P.MarginTop n result
  | Margin_right n -> int P.MarginRight n result
  | Margin_bottom n -> int P.MarginBottom n result
  | Margin_left n -> int P.MarginLeft n result
  | Min_width n -> int P.MinWidth n result
  | Max_width n -> int P.MaxWidth n result
  | Min_height n -> int P.MinHeight n result
  | Max_height n -> int P.MaxHeight n result
  | Grow n -> float P.GrowValue n result
  | Shrink n -> float P.ShrinkValue n result
  | Flex_layout enabled -> set P.FlexLayout (Some (P.BoolValue enabled)) result
  | Weight n -> int P.FontWeight n result
  | Italic yes -> str P.FontStyle (if yes then "italic" else "normal") result
  | Decoration s -> str P.TextDecoration s result
  | Text_align s -> str P.TextAlignment s result
  | White_space s -> str P.WhiteSpace s result
  | Text_overflow s -> str P.TextOverflow s result
  | Overflow s -> str P.Overflow s result
  | Opacity n -> float P.Opacity n result
  | Hover_opacity n -> float P.HoverOpacity n result
  | Pressed_opacity n -> float P.PressedOpacity n result
  | Disabled_opacity n -> float P.DisabledOpacity n result
  | Hover_background s -> str P.HoverBackground s result
  | Hover_foreground s -> str P.HoverForeground s result
  | Hover_border s -> str P.HoverBorder s result
  | Pressed_background s -> str P.PressedBackground s result
  | Focus_background s -> str P.FocusWithinBackground s result
  | Focus_border s -> str P.FocusWithinBorder s result
  | Hover_shadow s -> str P.HoverShadow s result
  | Pressed_shadow s -> str P.PressedShadow s result
  | Focus_shadow s -> str P.FocusShadow s result

let validate kind rules =
  if List.length rules > 1024 then invalid_arg "too many responsive rules";
  List.iter (fun rule -> ignore (List.fold_left (apply kind) empty rule.changes)) rules

let resolve_cascade ?viewport_width ?(dark = false) ~kind ~authored ~lookup ~content_lookup rules =
  let apply_rule result rule =
    let active =
      (not rule.dark || dark) &&
      (match rule.viewport, viewport_width with
       | None, _ -> true
       | Some bounds, Some width -> Bounds.matches ~exclusive_max:true bounds ~width ~height:0.
       | Some _, None -> false) &&
      match rule.bounds with
      | None -> true
      | Some bounds ->
          let source = if rule.layer = Explicit then lookup else content_lookup in
          match source rule.container with
          | Some (width, height) ->
              Bounds.matches ~exclusive_max:(rule.layer <> Explicit) bounds ~width ~height
          | None -> false
    in
    if not active then result else
      let base = if rule.layer = Utility then P.Property_map.empty else authored in
      List.fold_left (fun result change ->
        match change with
        | (Columns _ | Template _) when rule.layer = Utility &&
            (P.Property_map.mem P.GridColumns authored ||
             P.Property_map.mem P.GridTemplateColumns authored ||
             P.Property_map.mem P.ContainerQuery authored) -> result
        | _ -> apply ~authored:base kind result change) result rule.changes
  in
  let rec defaults result = function
    | { layer = Utility; _ } as rule :: rest -> defaults (apply_rule result rule) rest
    | rest ->
        let props = if P.Property_map.is_empty result.props then result.props else
          P.Property_map.fold (fun key _ props ->
          List.fold_left (fun acc k -> P.Property_map.remove k acc)
            (P.Property_map.remove key props) (covered_keys key)) authored result.props in
        List.fold_left apply_rule { result with props } rest
  in
  defaults empty rules

let resolve ?viewport_width ?dark ~kind ~lookup rules =
  resolve_cascade ?viewport_width ?dark ~kind ~authored:P.Property_map.empty ~lookup ~content_lookup:lookup rules
