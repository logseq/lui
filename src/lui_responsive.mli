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

type rule

val at :
  ?container:string -> ?min_width:int -> ?max_width:int ->
  ?min_height:int -> ?max_height:int -> ?min_ratio:float -> ?max_ratio:float ->
  change list -> rule
(** Match inclusive bounds on the nearest marked ancestor, optionally by name.
    Ratios are width divided by height. Later changes win per property. *)

type result = {
  props : Lui_protocol.wire_value option Lui_protocol.Property_map.t;
  order : int;
}

val validate : Lui_protocol.node_kind -> rule list -> unit
val resolve :
  ?viewport_width:float -> ?dark:bool ->
  kind:Lui_protocol.node_kind -> lookup:(string option -> (float * float) option) ->
  rule list -> result

(** Class utilities and typed rules share the same property admission and
    projection. Class maxima are exclusive. Typed ranges remain inclusive. *)
val utility :
  ?viewport:Lui_responsive_bounds.t -> ?dark:bool ->
  important:bool -> container:string option -> bounds:Lui_responsive_bounds.t option ->
  change list -> rule
val affects_grid : rule -> bool
val affects_span : rule -> bool
val needs_environment : rule -> bool
val cascade : rule list -> rule list
val resolve_cascade :
  ?viewport_width:float -> ?dark:bool ->
  kind:Lui_protocol.node_kind -> authored:Lui_protocol.wire_value Lui_protocol.Property_map.t ->
  lookup:(string option -> (float * float) option) ->
  content_lookup:(string option -> (float * float) option) ->
  rule list -> result
