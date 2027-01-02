(* Generated from schema/components.json. Do not edit by hand. *)


type node_kind =
  | Root
  | Row
  | Column
  | Grid
  | Stack
  | EdgeInset
  | Overlay
  | ViewThatFits
  | Panel
  | Card
  | Alert
  | Bubble
  | Box
  | Text
  | Heading
  | Paragraph
  | Label
  | Button
  | ToggleButton
  | Toggle
  | RadioGroup
  | Radio
  | Slider
  | NumberStepper
  | TextField
  | SecureField
  | Input
  | SearchField
  | Textarea
  | Checkbox
  | SwitchControl
  | Progress
  | Paint
  | Divider
  | Scroll
  | ListContainer
  | VirtualList
  | Tabs
  | BottomTabs
  | BottomTab
  | ButtonGroup
  | ToggleGroup
  | Spacer
  | Spinner
  | Icon
  | Select
  | Combobox
  | DropdownMenu
  | ContextMenu
  | MenuItem
  | MenuTrigger
  | ListItem
  | Avatar
  | Image
  | MediaSurface
  | Stepper
  | Step
  | Timeline
  | TimelineItem
  | InputGroup
  | InputGroupActions
  | Breadcrumb
  | Pagination
  | Accordion
  | Table
  | TableRow
  | TableCell
  | Tree
  | Resizable
  | Split
  | Dialog
  | Drawer
  | Sheet
  | Tooltip
  | Toast
  | Toolbar
  | StatusBar
  | ListSection
  | ListSectionHeader
  | ListSectionFooter
  | SwipeActions
  | SwipeAction
  | FilePicker
  | Kbd
  | Link
  | FileImage
  | FilePreview
  | Popover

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
  | TextValue
  | Enabled
  | Gap
  | MainAlignment
  | CrossAlignment
  | GrowValue
  | GridColumns
  | PaddingValue
  | PaddingHorizontal
  | PaddingVertical
  | PaddingTop
  | PaddingRight
  | PaddingBottom
  | PaddingLeft
  | MarginValue
  | MarginHorizontal
  | MarginVertical
  | MarginTop
  | MarginRight
  | MarginBottom
  | MarginLeft
  | BackgroundValue
  | ForegroundValue
  | BorderColorValue
  | BorderWidth
  | CornerRadius
  | WidthValue
  | HeightValue
  | MinWidth
  | MaxWidth
  | MinHeight
  | MaxHeight
  | ContainerRelativeFrameValue
  | ContainerRelativeFrameInset
  | PlaceholderValue
  | AccessibilityLabel
  | AccessibilityHint
  | AccessibilityValue
  | AccessibilityIdentifier
  | StyleClass
  | HeadingLevel
  | Checked
  | ProgressValue
  | PaintOps
  | OrientationValue
  | PlacementValue
  | SizeValue
  | IconName
  | VariantValue
  | InlineIconName
  | IconPlacementValue
  | SelectionPlacementValue
  | Selected
  | Autofocus
  | SubmitOnEnter
  | LongPressEnabled
  | ChangeEnabled
  | ToggleEnabled
  | PressEnabled
  | SubmitEnabled
  | DoublePressEnabled
  | AppearEnabled
  | ImageIdValue
  | SurfaceIdValue
  | ActiveIndex
  | TitleValue
  | DescriptionValue
  | MetaValue
  | IndicatorValue
  | Connector
  | SourceX
  | SourceY
  | SourceWidth
  | SourceHeight
  | AnchorValue
  | AnchorTarget
  | AnchorAlignmentValue
  | AnchorOffset
  | TooltipDelay
  | DurationValue
  | TextAlignment
  | RoleValue
  | TreeLevel
  | Expanded
  | ResizeDuration
  | ResizeEasing
  | ResizeOrigin
  | ThemeValue
  | ThemeMode
  | KeyValue
  | SeparatorValue
  | StyleValue
  | ScrollTarget
  | ScrollAnchor
  | ScrollToken
  | ScrollAnimated
  | TrackVisibleRange
  | EdgeValue
  | PickerRequest
  | PickerTypes
  | PickerMultiple
  | PickerSource
  | PickerCompletion
  | MinValue
  | MaxValue
  | StepValue
  | Detents
  | Sizing
  | InteractiveDismissDisabled
  | PathValue
  | UrlValue
  | MaxPixelSize
  | ImageFitValue
  | Visible
  | AlignmentValue
  | PointerEnabled
  | DataAttrs
  | As
  | AltValue
  | LoadingValue
  | ReferrerPolicy
  | TargetValue
  | Opacity
  | DisplayValue
  | TooltipText
  | TooltipKeys
  | InputType
  | PickerAccept
  | PickerDirectory
  | PopupX
  | PopupY
  | AvailableHeight
  | FontSize
  | FontWeight
  | FontStyle
  | LineHeight
  | LetterSpacing
  | Position
  | Inset
  | InsetTop
  | InsetRight
  | InsetBottom
  | InsetLeft
  | ZIndex
  | WhiteSpace
  | TextOverflow
  | Overflow
  | UserSelect
  | Cursor
  | Shadow
  | HoverBackground
  | HoverOpacity
  | HoverShadow
  | PressedBackground
  | PressedOpacity
  | PressedShadow
  | FocusShadow
  | FocusWithinBackground
  | FocusWithinBorder
  | SelectedBackground
  | SelectedShadow
  | SelectedHoverShadow
  | DisabledOpacity
  | WidthViewport
  | HeightViewport
  | MinWidthViewport
  | MaxWidthViewport
  | MinHeightViewport
  | MaxHeightViewport
  | FontFamily
  | TextDecoration
  | ListStyle
  | FlexWrap
  | HoverForeground
  | HoverBorder
  | Transition
  | Inert
  | NavigateEnabled
  | NavigationKeyEnabled
  | FirstPaneWidth
  | GridColumnSpan
  | LabelOpacity
  | SubmitOnBlur
  | AnchorAlignmentOffset
  | AnchorRect
  | ResizeHandleWidth
  | ResizeHandleOffset
  | IndicatorBorderColor
  | CheckedIndicatorBorderColor
  | CollisionPadding
  | LineClamp
  | ReadOnly
  | VirtualOverscan
  | VirtualItemExtent
  | VirtualTotalCount
  | VirtualGeneration
  | VirtualIndices
  | VirtualScrollIndex
  | PointerCapture
  | Indeterminate
  | ToggleDetailEnabled
  | FocusWithinEnabled
  | ShrinkValue
  | VirtualViewportEpoch
  | VirtualOwnerNode
  | VirtualOwnerEpoch
  | VirtualRowKeys
  | VirtualRetentions
  | VirtualRetentionReleases
  | SelectionEnabled
  | SelectionAnchor
  | SelectionHead
  | EditEnabled
  | IconOpacity
  | HoverIconOpacity
  | PressedIconOpacity
  | Layer
  | ClampToOverlay
  | PositionDuration
  | PositionEasing
  | SpringResponse
  | SpringDamping
  | PointerDownEnabled
  | ScrollStartThreshold
  | ScrollEndThreshold
  | ScrollEndPin
  | FrameEnabled
  | RefreshCompletion
  | GridTemplateColumns
  | GridTemplateRows
  | GridRowSpan
  | FlexBasis
  | FlexLayout
  | ContainerQuery
  | EnvironmentEnabled
  | ContextMenuEnabled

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
  | Press of int
  | LongPress of int
  | TextChanged of int * string
  | Submit of int
  | ToggleChanged of int * bool
  | Change of int
  | ValueChanged of int * float
  | Dismiss of int
  | DoublePress of int
  | Appear of int
  | ScrollCompleted of int * int * string
  | VisibleRange of int * int * int
  | Picked of int * string
  | PressModifiers of int * int
  | PressDetail of int * pointer_detail
  | PointerDown of int * pointer_detail
  | PointerUp of int * pointer_detail
  | PointerEnter of int
  | PointerLeave of int
  | ContextMenuPress of int * pointer_detail
  | Load of int
  | NavigatePrevious of int
  | NavigateNext of int
  | NavigationKey of int * string * bool
  | ScrollEdges of int * bool * bool
  | VirtualWindow of int * int * int * int * int list
  | PointerMove of int * pointer_detail
  | PointerCancel of int * pointer_detail
  | ToggleChangedDetail of int * bool * int
  | FocusWithinChanged of int * bool
  | ExtensionEvent of int * string * string * wire_value String_map.t
  | VirtualRetention of int * int * string
  | SelectionChanged of int * int * int
  | TextEdit of int * int * int * string
  | FrameChanged of int * float * float * float * float
  | ScrollPhase of int * string
  | EnvironmentChanged of int * float * bool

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
