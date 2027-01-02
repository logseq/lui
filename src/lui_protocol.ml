(* Core protocol types and validation for lui. Mirrors schema/components.json. *)

module String_map = Map.Make (String)
module Int_map = Map.Make (Int)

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

module Property_map =
  Map.Make
    (struct
      type t = property

      let compare = Stdlib.compare
    end)

type wire_value =
  | StringValue of string
  | BoolValue of bool
  | IntValue of int
  | FloatValue of float
  | PaintOpsValue of Lui_paint_ops.operation list

(* Pointer-level event payload shared by PressDetail, PointerDown,
   PointerUp and ContextMenuPress. [modifiers] uses the same bitmask as
   PressModifiers (1=ctrl, 2=shift, 4=meta, 8=secondary button, 16=alt).
   [target_class] carries the deepest hit element's class list on web;
   hosts without a DOM emit an empty string. *)
type pointer_detail = {
  x : float;
  y : float;
  modifiers : int;
  button : int;
  target_class : string;
}

(* New variants must be appended at the end: JS hosts match events by
   constructor ordinal (the melange TAG), so inserting one in the middle
   shifts every later tag and breaks the bridge. [ExtensionEvent] keeps
   its existing ordinal; schema entries marked [afterExtension] are
   appended after it in schema/components.json order. *)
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

let profile operating_system host = { profile_os = operating_system; profile_host = host }

let generic_profile () = profile GenericOS GenericHost

let event_node event =
  match event with
  | Press node
  | PressModifiers (node, _)
  | LongPress node
  | TextChanged (node, _)
  | Submit node
  | FocusWithinChanged (node, _)
  | ToggleChanged (node, _)
  | Change node
  | ValueChanged (node, _)
  | Dismiss node
  | DoublePress node
  | Appear node
  | ScrollCompleted (node, _, _)
  | VisibleRange (node, _, _)
  | Picked (node, _)
  | PressDetail (node, _)
  | PointerDown (node, _)
  | PointerUp (node, _)
  | PointerMove (node, _)
  | PointerCancel (node, _)
  | ToggleChangedDetail (node, _, _)
  | PointerEnter node
  | PointerLeave node
  | ContextMenuPress (node, _)
  | Load node
  | NavigatePrevious node
  | NavigateNext node
  | NavigationKey (node, _, _)
  | ScrollEdges (node, _, _)
  | VirtualWindow (node, _, _, _, _)
  | VirtualRetention (node, _, _)
  | SelectionChanged (node, _, _)
  | TextEdit (node, _, _, _)
  | FrameChanged (node, _, _, _, _)
  | EnvironmentChanged (node, _, _)
  | ScrollPhase (node, _)
  | ExtensionEvent (node, _, _, _) -> node

let modal_surface kind = kind = Dialog || kind = Drawer || kind = Sheet

let tree_row_kind kind =
  kind = Row
  || kind = Column
  || kind = Panel
  || kind = Card
  || kind = Box
  || kind = ListItem

let context_menu_host_kind kind =
  kind = Row
  || kind = Column
  || kind = Box
  || kind = Card
  || kind = Button
  || kind = ToggleButton
  || kind = Toggle
  || kind = Radio
  || kind = Slider
  || kind = NumberStepper
  || kind = TextField
  || kind = SecureField
  || kind = Input
  || kind = SearchField
  || kind = Textarea
  || kind = Checkbox
  || kind = SwitchControl
  || kind = Select
  || kind = Combobox
  || kind = MenuItem
  || kind = ListItem
  || kind = Accordion
  || kind = Text
  || kind = TableCell

let context_menu_leaf_host_kind kind =
  kind = Button
  || kind = ToggleButton
  || kind = Toggle
  || kind = Radio
  || kind = Slider
  || kind = NumberStepper
  || kind = TextField
  || kind = SecureField
  || kind = Input
  || kind = SearchField
  || kind = Textarea
  || kind = Checkbox
  || kind = SwitchControl
  || kind = Select
  || kind = Combobox
  || kind = MenuItem
  || kind = Text
  || kind = TableCell

let event_supported kind event =
  match event with
  | Press _ | PressModifiers _ ->
    (match kind with
    | Button
    | Link
    | Column
    | Row
    | Box
    | Card
    | Radio
    | Select
    | Combobox
    | MenuItem
    | ListItem
    | Text
    | TableCell
    | TimelineItem
    | FileImage
    | BottomTab
    | SwipeAction -> true
    | _ -> false)
  | LongPress _ ->
    (match kind with
    | Button
    | ToggleButton
    | ListItem -> true
    | _ -> false)
  | NavigatePrevious _ | NavigateNext _ ->
    kind = TextField || kind = SecureField || kind = Input
    || kind = SearchField || kind = Textarea
  | NavigationKey (_, key, _) ->
    (kind = Textarea && key = "Enter")
    || (kind = Button || kind = Row || kind = Box)
       && (List.mem key
             ["ArrowLeft";"ArrowRight";"ArrowUp";"ArrowDown";"Home";"End";"PageUp";"PageDown"]
           || (kind = Row || kind = Box) && List.mem key ["Enter";" ";"Escape"])
  | TextChanged _ | SelectionChanged _ | TextEdit _ ->
    (match kind with
    | TextField
    | SecureField
    | Input
    | SearchField
    | Textarea
    | Combobox -> true
    | _ -> false)
  | Submit _ ->
    (match kind with
    | TextField
    | SecureField
    | Input
    | SearchField
    | Textarea
    | Combobox
    | ListItem -> true
    | _ -> false)
  | ToggleChangedDetail _ -> kind = Checkbox
  | ToggleChanged _ ->
    (match kind with
    | ToggleButton
    | Checkbox
    | SwitchControl
    | Toggle
    | Radio
    | Accordion
    | Drawer
    | ListItem -> true
    | _ -> false)
  | Change _ -> kind = Radio || kind = ListContainer
  | ValueChanged _ ->
    (match kind with
    | Slider
    | NumberStepper
    | Split -> true
    | _ -> false)
  | Dismiss _ ->
    (match kind with
    | Select
    | Combobox
    | DropdownMenu
    | Toast
    | Dialog
    | Drawer
    | Sheet
    | FilePreview
    | FilePicker
    | ContextMenu
    | Popover -> true
    | _ -> false)
  | DoublePress _ -> kind = ListItem
  | EnvironmentChanged (_, width, _) -> Float.is_finite width && width >= 0.
  | Appear _ | FrameChanged _ -> kind <> Root
  | ScrollCompleted _ | VisibleRange _ | ScrollEdges _ | ScrollPhase _ ->
      kind = ListContainer || kind = VirtualList
  | VirtualWindow _ -> kind = VirtualList
  | VirtualRetention _ -> kind = Scroll
  | Picked _ -> kind = FilePicker
  | PointerMove _ | PointerCancel _ -> kind = Row || kind = Box
  | PressDetail _ | PointerDown _ | PointerUp _ ->
    (match kind with
    | Button
    | Column
    | Row
    | Box
    | Card
    | Radio
    | Select
    | Combobox
    | MenuItem
    | ListItem
    | Text
    | Link
    | TableCell
    | TimelineItem
    | FileImage
    | BottomTab
    | SwipeAction -> true
    | _ -> false)
  | FocusWithinChanged _ -> List.mem kind [Row; Column; Box]
  | PointerEnter _ | PointerLeave _ -> kind <> Root
  | ContextMenuPress _ -> context_menu_host_kind kind
  | Load _ -> kind = Image

  | ExtensionEvent _ -> false

let true_property properties property =
  match Property_map.find_opt property properties with
  | Some (BoolValue true) -> true
  | _ -> false

let treeitem_properties properties =
  match Property_map.find_opt RoleValue properties with
  | Some (StringValue "treeitem") -> true
  | _ -> false

let event_supported_for_lookup kind lookup event =
  let enabled property =
    match lookup property with Some (BoolValue true) -> true | _ -> false
  in
  match event with
  | FocusWithinChanged _ -> enabled FocusWithinEnabled && event_supported kind event
  | EnvironmentChanged _ -> enabled EnvironmentEnabled && event_supported kind event
  | FrameChanged _ -> enabled FrameEnabled && event_supported kind event
  | SelectionChanged _ -> enabled SelectionEnabled && event_supported kind event
  | TextEdit _ -> enabled EditEnabled && event_supported kind event
  | (Press _ | PressModifiers _) when kind = Link -> enabled PressEnabled
  | NavigatePrevious _ | NavigateNext _ ->
    enabled NavigateEnabled
    && lookup Enabled <> Some (BoolValue false)
    && event_supported kind event
  | NavigationKey _ ->
    (if kind = Textarea then enabled NavigationKeyEnabled
     else enabled NavigateEnabled)
    && lookup Enabled <> Some (BoolValue false)
    && event_supported kind event
  | _ ->
    if
      match event with
      | Appear _ -> enabled AppearEnabled
      | _ -> false
    then true
    else if lookup RoleValue = Some (StringValue "treeitem") then
      match event with
      | Press _ | PressModifiers _ ->
        enabled PressEnabled
      | PressDetail _ | PointerDown _ | PointerUp _ | PointerMove _
      | PointerCancel _ | PointerEnter _
      | PointerLeave _ ->
        enabled PointerEnabled
      | ContextMenuPress _ ->
        enabled ContextMenuEnabled
        && lookup PointerEnabled <> Some (BoolValue false)
      | Change _ -> enabled ChangeEnabled
      | ToggleChanged _ -> enabled ToggleEnabled
      | ToggleChangedDetail _ -> enabled ToggleDetailEnabled
      | _ -> event_supported kind event
    else event_supported kind event

let event_supported_for_properties kind properties event =
  event_supported_for_lookup kind (fun property -> Property_map.find_opt property properties) event

let container_relative_frame_supported value =
  value = "horizontal"
  || value = "vertical"
  || value = "both"
  || value = "min-horizontal"
  || value = "min-vertical"
  || value = "min-both"

let orientation_supported value = value = "horizontal" || value = "vertical"

let placement_supported value =
  List.mem
    value
    [ "automatic"
    ; "bottom"
    ; "navigation"
    ; "principal"
    ; "primary-action"
    ; "secondary-action"
    ; "status"
    ; "confirmation-action"
    ; "cancellation-action"
    ; "destructive-action"
    ; "top-bar-leading"
    ; "top-bar-trailing"
    ]
;;

let control_size_supported value =
  value = "default" || value = "sm" || value = "lg" || value = "icon"

let button_variant_supported value =
  value = "default"
  || value = "primary"
  || value = "secondary"
  || value = "outline"
  || value = "ghost"
  || value = "destructive"

let icon_placement_supported value =
  value = "leading" || value = "trailing" || value = "top"

let built_in_icon_name_supported value =
  match value with
  | "alert"
  | "archive"
  | "arrow-down"
  | "arrow-right"
  | "arrow-up"
  | "check"
  | "check-circle"
  | "chevron-down"
  | "chevron-left"
  | "chevron-right"
  | "chevron-up"
  | "circle-dot"
  | "clock"
  | "copy"
  | "download"
  | "edit"
  | "ellipsis"
  | "external-link"
  | "eye"
  | "file-text"
  | "folder"
  | "folder-open"
  | "git-branch"
  | "git-merge"
  | "git-pull-request"
  | "info"
  | "menu"
  | "mic"
  | "moon"
  | "music"
  | "panel-left"
  | "panel-right"
  | "pause"
  | "play"
  | "plus"
  | "refresh-cw"
  | "repeat"
  | "save"
  | "search"
  | "send"
  | "settings"
  | "shuffle"
  | "skip-back"
  | "skip-forward"
  | "sun"
  | "terminal"
  | "trash"
  | "volume"
  | "wrench"
  | "x"
  | "x-circle" -> true
  | _ -> false

(* matches [a-z0-9]+(-[a-z0-9]+)* *)
let is_slug_char c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

let slug_segment value =
  let n = String.length value in
  n > 0
  && is_slug_char value.[0]
  && is_slug_char value.[n - 1]
  &&
  let rec loop index =
    if index = n then true
    else if is_slug_char value.[index] then loop (index + 1)
    else
      (* a '-' must be followed by a slug char; the final char is known to
         be one, so index + 1 < n here *)
      value.[index] = '-' && is_slug_char value.[index + 1]
      && loop (index + 1)
  in
  loop 0

let custom_icon_name_supported value =
  let prefix = "app:" in
  let plen = String.length prefix in
  String.length value > plen
  && String.sub value 0 plen = prefix
  && slug_segment (String.sub value plen (String.length value - plen))

let icon_name_supported value =
  built_in_icon_name_supported value || custom_icon_name_supported value

let theme_mode_supported value =
  value = "system" || value = "light" || value = "dark"

let picker_source_supported value =
  value = "files" || value = "photos" || value = "camera"

let sizing_supported value =
  value = "form" || value = "fitted" || value = "page"

let main_alignment_supported value =
  value = "start" || value = "center" || value = "end" || value = "space_between"

let cross_alignment_supported value =
  value = "stretch" || value = "start" || value = "center" || value = "end"

let horizontal_container kind =
  kind = Tabs || kind = ButtonGroup || kind = ToggleGroup || kind = Breadcrumb
  || kind = Pagination

let alignment_supported value =
  value = "top-leading" || value = "top" || value = "top-trailing"
  || value = "leading" || value = "center" || value = "trailing"
  || value = "bottom-leading" || value = "bottom"
  || value = "bottom-trailing"

(* [data-attrs] carries (name, value) attribute pairs on the wire as
   [name\x1fvalue] records joined by \x1e. The allowed names are the DOM
   attribute surface delegated handlers, CSS attribute selectors and e2e
   locators contract on — [data-*], [aria-*], [role], [tabindex],
   [draggable] and [style] ([id] stays on [accessibility-identifier]).
   [style] is the documented last-resort channel for inline declarations
   no typed prop covers (e.g. CSS custom properties, overflow-anchor);
   it lands via setAttribute on web and rides the attrs record on
   native hosts. It is a web DOM contract: native hosts parse-ignore
   the rest. *)
let rec data_attr_value_matches text start value i =
  i = String.length value
  || (text.[start + i] = value.[i]
      && data_attr_value_matches text start value (i + 1))

let data_attr_value_exact text start length value =
  length = String.length value && data_attr_value_matches text start value 0

let data_attr_value_prefix text start length value =
  length > String.length value && data_attr_value_matches text start value 0

let data_attr_name_range_ok text start stop =
  let length = stop - start in
  data_attr_value_exact text start length "role"
  || data_attr_value_exact text start length "tabindex"
  || data_attr_value_exact text start length "draggable"
  || data_attr_value_exact text start length "style"
  || data_attr_value_prefix text start length "data-"
  || data_attr_value_prefix text start length "aria-"

let data_attr_name_ok name =
  data_attr_name_range_ok name 0 (String.length name)

(* String.contains compiles to try/index/with — every miss allocates
   and unwinds an exception, and data-attrs validation runs it 4x per
   pair on every element mount. A plain byte scan keeps misses
   allocation-free *)
let rec scan_ctrl_char s len i =
  if i >= len then false
  else
    let c = String.unsafe_get s i in
    c = '\x1e' || c = '\x1f' || scan_ctrl_char s len (i + 1)

let has_ctrl_char s = scan_ctrl_char s (String.length s) 0

let rec data_attrs_encode_emit b first = function
  | [] -> ()
  | (name, value) :: rest ->
      if not first then Buffer.add_char b '\x1e';
      Buffer.add_string b name;
      Buffer.add_char b '\x1f';
      Buffer.add_string b value;
      data_attrs_encode_emit b false rest

let data_attrs_encode pairs =
  List.iter
    (fun (name, value) ->
       if not (data_attr_name_ok name) then
         invalid_arg ("data-attrs: unsupported attribute name: " ^ name);
       if has_ctrl_char name || has_ctrl_char value then
         invalid_arg "data-attrs: control character in name or value")
    pairs;
  let pair_bytes =
    List.fold_left
      (fun total (name, value) ->
         total + String.length name + String.length value + 1)
      0 pairs
  in
  let size = pair_bytes + max 0 (List.length pairs - 1) in
  let b = Buffer.create size in
  data_attrs_encode_emit b true pairs;
  Buffer.contents b

let rec data_attrs_find_unit_sep payload i stop sep =
  if i = stop then sep
  else if String.unsafe_get payload i = '\x1f' then begin
    if sep >= 0 then invalid_arg "data-attrs: malformed payload"
    else data_attrs_find_unit_sep payload (i + 1) stop i
  end
  else data_attrs_find_unit_sep payload (i + 1) stop sep

let data_attrs_parse_record payload start stop =
  let sep = data_attrs_find_unit_sep payload start stop (-1) in
  if sep < 0 then invalid_arg "data-attrs: malformed payload";
  ( String.sub payload start (sep - start),
    String.sub payload (sep + 1) (stop - sep - 1) )

let rec data_attrs_scan payload len record_start acc i =
  if i = len then
    List.rev (data_attrs_parse_record payload record_start len :: acc)
  else if String.unsafe_get payload i = '\x1e' then
    data_attrs_scan payload len (i + 1)
      (data_attrs_parse_record payload record_start i :: acc) (i + 1)
  else data_attrs_scan payload len record_start acc (i + 1)

let data_attrs_decode payload =
  if payload = "" then []
  else data_attrs_scan payload (String.length payload) 0 [] 0

(* Validation runs before both reconciliation and DOM application. Check
   the wire format without materializing the attribute pairs each time. *)
let data_attrs_value_ok payload =
  let rec scan payload start in_value i =
    if i = String.length payload then in_value
    else
      match payload.[i] with
      | '\x1e' -> in_value && scan payload (i + 1) false (i + 1)
      | '\x1f' ->
          not in_value && data_attr_name_range_ok payload start i
          && scan payload start true (i + 1)
      | _ -> scan payload start in_value (i + 1)
  in
  payload = "" || scan payload 0 false 0

(* [as] overrides the element tag a kind emits on web. The vocabulary is
   checked per kind — a phrasing kind may only emit phrasing-adjacent
   tags, so [text ~as_:`Div] fails validation instead of silently
   breaking inline layout. Native hosts parse-ignore the prop. *)
let element_tag_supported kind tag =
  match kind with
  | Text ->
      List.mem tag
        [ "span"; "em"; "strong"; "b"; "i"; "u"; "s"; "del"; "mark"
        ; "small"; "code"; "kbd"; "sub"; "sup"; "pre" ]
  | Heading -> List.mem tag [ "h1"; "h2"; "h3"; "h4"; "h5"; "h6" ]
  | Paragraph -> List.mem tag [ "p"; "span"; "div"; "pre" ]
  | Label -> List.mem tag [ "label"; "span"; "div" ]
  | Column -> List.mem tag [ "div"; "ul"; "ol" ]
  | Row -> List.mem tag [ "div"; "li" ]
  | _ -> false

let element_tag_known tag =
  element_tag_supported Text tag
  || element_tag_supported Heading tag
  || element_tag_supported Paragraph tag
  || element_tag_supported Label tag
  || element_tag_supported Column tag
  || element_tag_supported Row tag

let regular_child_container kind =
  if horizontal_container kind then true
  else
    match kind with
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
    | Box
    | Scroll
    | ListContainer
    | VirtualList
    | RadioGroup
    | Button
    | DropdownMenu
    | ContextMenu
    | MenuTrigger
    | MenuItem
    | ListItem
    (* Option children feed the host picker's item list; they are not
       rendered as subtrees. *)
    | Select
    | Combobox
    | Dialog
    | Drawer
    | Sheet
    | Accordion
    | Table
    | TableRow
    | TableCell
    | Tree
    | Resizable
    | Split
    | Stepper
    | Timeline
    | InputGroup
    | InputGroupActions
    | Toast
    | Toolbar
    | Alert
    | Bubble
    | Text
    | Heading
    | Paragraph
    | Label
    | BottomTabs
    | BottomTab
    | Link
    | FilePicker
    | ListSection
    | ListSectionHeader
    | ListSectionFooter
    | SwipeActions
    | Popover -> true
    | _ -> false

let can_contain_children kind =
  context_menu_leaf_host_kind kind || regular_child_container kind

let common_property_supported kind property =
  match property with
  | PaintOps -> kind = Paint
  | VirtualViewportEpoch | VirtualRetentions | VirtualRetentionReleases -> kind = Scroll
  | VirtualOwnerNode | VirtualOwnerEpoch | VirtualRowKeys -> kind = VirtualList
  | ReadOnly ->
    (match kind with
    | TextField | SecureField | Input | SearchField | Textarea | Combobox -> true
    | _ -> false)
  | VirtualOverscan | VirtualItemExtent | VirtualTotalCount | VirtualGeneration
  | VirtualIndices | VirtualScrollIndex -> kind = VirtualList
  | MainAlignment | CrossAlignment ->
    kind = Row
    || kind = Column
    || kind = Grid
    || kind = ListContainer
    || kind = VirtualList
    || kind = Card
    || kind = Panel
    || kind = Box
    || kind = Button
    || kind = Checkbox
    || kind = Radio
    || kind = MenuItem
    || kind = ListItem
    || kind = Popover
    || kind = Link
    || horizontal_container kind
  | GrowValue ->
    kind <> Avatar && (not (modal_surface kind)) && kind <> Tooltip
  | FlexBasis | ShrinkValue -> kind = Row || kind = Column || kind = Box
  | FlexLayout -> kind = Row || kind = Column
  | ContainerQuery -> kind = Row || kind = Column || kind = Grid
  | GridTemplateColumns | GridTemplateRows | GridColumns -> kind = Grid
  | GridRowSpan | GridColumnSpan -> kind <> Root && not (modal_surface kind) && kind <> Tooltip
  | PaddingValue | PaddingHorizontal | PaddingVertical
  | PaddingTop | PaddingRight | PaddingBottom | PaddingLeft ->
    kind <> Avatar && kind <> Tooltip
  | MarginValue | MarginHorizontal | MarginVertical | MarginTop
  | MarginRight | MarginBottom | MarginLeft ->
    kind <> Avatar && kind <> Tooltip
  | BackgroundValue | BorderColorValue | BorderWidth | CornerRadius ->
    (not (modal_surface kind)) && kind <> Tooltip
  | ForegroundValue ->
    (match kind with
    | Row | Column | Grid | Box | Panel | Card | Stack | Scroll | Avatar
    | EdgeInset | Overlay | ViewThatFits
    | Text | Heading | Paragraph | Label | Button | ToggleButton | TextField
    | SecureField | Input | SearchField | Textarea | Checkbox | SwitchControl | Toggle | Radio
    | Slider | NumberStepper | Spinner | Icon | Select | Combobox | DropdownMenu | MenuItem
    | Popover
    | ListItem | TableCell | Resizable | Split | Alert | Bubble | StatusBar
    | Link | FileImage -> true
    | _ -> false)
  | FontSize | FontWeight | FontStyle | LineHeight | LetterSpacing
  | FontFamily | TextDecoration | UserSelect ->
    (* Text styling inherits; admitted on the same kinds that accept a
       foreground color minus purely graphical kinds whose [size] governs
       their metrics (icon, spinner, file-image). *)
    (match kind with
    | Row | Column | Grid | Box | Panel | Card | Stack | Scroll | Avatar
    | EdgeInset | Overlay | ViewThatFits
    | Text | Heading | Paragraph | Label | Button | ToggleButton | TextField
    | SecureField | Input | SearchField | Textarea | Checkbox | Toggle | Radio
    | Slider | NumberStepper | Select | Combobox | DropdownMenu | MenuItem
    | Popover
    | ListItem | TableCell | Resizable | Split | Alert | Bubble | StatusBar
    | Link -> true
    | _ -> false)
  | WidthValue | HeightValue -> kind <> Tooltip
  | MinWidth | MaxWidth | MinHeight | MaxHeight ->
    (* Dialogs carry pixel clamps alongside viewport fractions. *)
    kind = Dialog || ((not (modal_surface kind)) && kind <> Tooltip)
  | ContainerRelativeFrameValue | ContainerRelativeFrameInset ->
    kind <> Root && not (modal_surface kind)
  (* Position hint honored on [overlay] children and on [overlay] itself;
     inert elsewhere. [property_supported] also admits it ahead of the
     restrictive arms so aligned children of restrictive kinds validate. *)
  | AlignmentValue | Layer | ClampToOverlay | PositionDuration | PositionEasing
  | SpringResponse | SpringDamping | PointerDownEnabled -> kind <> Root
  | StyleClass | DataAttrs -> kind <> Tooltip
  | As ->
      kind = Text || kind = Heading || kind = Paragraph || kind = Label
      || kind = Column || kind = Row
  | AccessibilityHint ->
    kind = Button || kind = ToggleButton || kind = ListItem
  | AccessibilityLabel ->
    kind = Button
    || kind = MenuItem
    || kind = ToggleButton
    || kind = Select
    || kind = TextField
    || kind = SecureField
    || kind = Input
    || kind = SearchField
    || kind = Textarea
    || kind = Checkbox
    || kind = SwitchControl
    || kind = Toggle
    || kind = RadioGroup
    || kind = Radio
    || kind = Slider
    || kind = NumberStepper
    || kind = Spinner
    || horizontal_container kind
    || kind = Avatar
    || kind = Image
    || kind = MediaSurface
    || kind = Tree
    || kind = Resizable
    || kind = Split
    || kind = Drawer
    || kind = Alert
    || kind = Bubble
    || kind = ListItem
    || kind = Link
    || kind = FileImage
    || tree_row_kind kind
  | AccessibilityValue -> kind = ListItem
  | AccessibilityIdentifier -> true
  | PlaceholderValue ->
    kind = TextField
    || kind = SecureField
    || kind = Input
    || kind = SearchField
    || kind = Textarea
    || kind = Select
    || kind = Combobox
  | HeadingLevel -> kind = Heading
  | Indeterminate | ToggleDetailEnabled -> kind = Checkbox
  | PointerCapture -> kind = Row || kind = Box
  | Checked ->
    kind = Checkbox || kind = SwitchControl || kind = Toggle || kind = Radio
  | ProgressValue ->
    kind = Progress || kind = Slider || kind = NumberStepper || kind = Split
  | OrientationValue ->
    kind = Row ||
    kind = Divider || kind = Tabs || kind = Scroll || kind = ViewThatFits
  | PlacementValue -> kind = Toolbar
  | SizeValue ->
    kind = Button || kind = ToggleButton || kind = Spinner || kind = Icon
    || kind = TableCell || kind = MenuItem
  | IconName -> kind = Icon
  | VariantValue ->
    kind = Button || kind = ToggleButton || kind = MenuItem || kind = Alert
    || kind = Bubble
  | InlineIconName ->
    kind = Button
    || kind = ToggleButton
    || kind = MenuItem
    || kind = ListItem
    || kind = BottomTab
    || kind = Link
  | IconPlacementValue ->
    kind = Button || kind = ToggleButton || kind = ListItem || kind = Link
  | SelectionPlacementValue -> kind = MenuItem
  | Selected ->
    kind = Button
    || kind = ToggleButton
    || kind = MenuItem
    || kind = ListItem
    || kind = TableRow
    || kind = Drawer
    || kind = BottomTab
    || kind = VirtualList
    || tree_row_kind kind
  | Autofocus ->
    kind = Button
    || kind = ToggleButton
    || kind = TextField
    || kind = SecureField
    || kind = Input
    || kind = SearchField
    || kind = Textarea
  | SubmitOnBlur ->
    kind = TextField || kind = SecureField || kind = Input || kind = SearchField || kind = Textarea
  | SubmitOnEnter -> kind = Textarea
  | LongPressEnabled -> kind = Button || kind = ToggleButton || kind = ListItem
  | ChangeEnabled -> event_supported kind (Change 0) || event_supported kind (TextChanged (0, "")) || event_supported kind (ValueChanged (0, 0.)) || tree_row_kind kind
  | SelectionEnabled -> event_supported kind (SelectionChanged (0, 0, 0))
  | SelectionAnchor | SelectionHead -> kind = Textarea
  | EditEnabled -> event_supported kind (TextEdit (0, 0, 0, ""))
  | ToggleEnabled -> event_supported kind (ToggleChanged (0, false)) || tree_row_kind kind
  | PressEnabled ->
    kind = Button
    || kind = Link
    || kind = ToggleButton
    || kind = Text
    || kind = Row
    || kind = Column
    || kind = Box
    || kind = Card
    || kind = Radio
    || kind = Select
    || kind = Combobox
    || kind = MenuItem
    || kind = ListItem
    || kind = TableCell
    || kind = BottomTab
    || kind = FileImage
    || tree_row_kind kind
  | ContextMenuEnabled -> context_menu_host_kind kind || tree_row_kind kind
  | NavigateEnabled ->
    kind = Button || kind = Row || kind = Box
    || kind = TextField || kind = SecureField || kind = Input
    || kind = SearchField || kind = Textarea
  | NavigationKeyEnabled -> kind = Textarea
  | SubmitEnabled -> event_supported kind (Submit 0)
  | DoublePressEnabled -> kind = ListItem
  | EnvironmentEnabled -> true
  | AppearEnabled | FrameEnabled -> kind <> Root
  | FocusWithinEnabled -> (match kind with Row | Column | Box -> true | _ -> false)
  | PointerEnabled -> kind <> Root
  | ImageIdValue | SourceX | SourceY | SourceWidth | SourceHeight ->
    kind = Avatar || kind = Image
  | SurfaceIdValue -> kind = MediaSurface
  | AnchorTarget | AnchorRect -> kind = Popover
  | AnchorAlignmentOffset -> kind = Popover
  | AnchorValue | AnchorAlignmentValue | AnchorOffset ->
    kind = DropdownMenu || kind = Tooltip || kind = Popover
  | PopupX | PopupY -> kind <> Root
  | AvailableHeight -> kind = Popover
  | CollisionPadding -> kind = Popover || kind = DropdownMenu || kind = Tooltip
  | TooltipDelay -> kind = Tooltip
  | DurationValue -> false
  | TextAlignment ->
    kind = Text
    || kind = Heading
    || kind = Paragraph
    || kind = Button
    || kind = ToggleButton
    || kind = TableCell
    || kind = Bubble
    || kind = StatusBar
  | RoleValue ->
    tree_row_kind kind || kind = ListItem || kind = Popover
  | TreeLevel | Expanded -> tree_row_kind kind
  | KeyValue | SeparatorValue -> kind = ListItem || kind = ListSection
  | StyleValue
  | ScrollTarget
  | ScrollAnchor
  | ScrollToken
  | ScrollAnimated
  | TrackVisibleRange
  | ScrollStartThreshold
  | ScrollEndThreshold
  | ScrollEndPin -> kind = ListContainer || kind = VirtualList
  | RefreshCompletion -> kind = ListContainer
  | EdgeValue -> kind = SwipeAction || kind = EdgeInset
  | ResizeDuration | ResizeEasing | ResizeOrigin -> kind = Split
  | FirstPaneWidth | ResizeHandleWidth | ResizeHandleOffset -> kind = Split
  | MinValue | MaxValue | StepValue -> kind = NumberStepper || kind = Slider
  | Detents | Sizing | InteractiveDismissDisabled -> kind = Sheet
  | ThemeValue | ThemeMode -> can_contain_children kind
  | TextValue ->
    (match kind with
    | Text
    | Heading
    | Paragraph
    | Label
    | Button
    | ToggleButton
    | TextField
    | SecureField
    | Input
    | SearchField
    | Textarea
    | Checkbox
    | SwitchControl
    | Toggle
    | Radio
    | Select
    | Combobox
    | MenuItem
    | ListItem
    | Avatar
    | Dialog
    | Drawer
    | Sheet
    | Tooltip
    | TableCell
    | Alert
    | Bubble
    | NumberStepper
    | StatusBar
    | Kbd
    | Link -> true
    | _ -> false)
  | Enabled ->
    (match kind with
    | Button
    | ToggleButton
    | TextField
    | SecureField
    | Input
    | SearchField
    | Textarea
    | Checkbox
    | SwitchControl
    | Toggle
    | Radio
    | Slider
    | NumberStepper
    | Select
    | Combobox
    | MenuItem
    | ListItem
    | Drawer
    | BottomTab
    | Link -> true
    | _ -> false)
  | PathValue -> kind = FileImage || kind = FilePreview
  | UrlValue -> kind = Link || kind = Image
  | TargetValue -> kind = Link
  | Opacity ->
    can_contain_children kind || kind = Checkbox || kind = Radio || kind = Icon
  | IconOpacity | HoverIconOpacity | PressedIconOpacity -> false
  | IndicatorBorderColor | CheckedIndicatorBorderColor -> kind = Checkbox
  | LabelOpacity -> kind = Checkbox || kind = Radio
  | DisplayValue ->
    kind = Box || kind = Column || kind = Row || kind = ListItem
    || kind = Text || kind = Paragraph || kind = Stack
  | FlexWrap -> kind = Box || kind = Column || kind = Row
  | ListStyle ->
    kind = ListContainer || kind = VirtualList || kind = ListItem
  | TooltipText | TooltipKeys -> kind = Button || kind = Icon || kind = MenuItem
  | InputType -> kind = Input
  | AltValue | LoadingValue | ReferrerPolicy -> kind = Image
  | MaxPixelSize -> kind = FileImage
  | ImageFitValue -> kind = FileImage || kind = Image
  | ActiveIndex | DescriptionValue | MetaValue | IndicatorValue | Connector
  | PickerRequest | PickerTypes | PickerMultiple | PickerSource
  | PickerCompletion | PickerAccept | PickerDirectory -> false
  | TitleValue -> kind = BottomTab
  | Gap ->
    kind = Checkbox
    || kind = Radio
    || kind = Row
    || kind = Button
    || kind = Select
    || kind = Combobox
    || kind = Column
    || kind = Grid
    || kind = ListContainer
    || kind = VirtualList
    || kind = MenuItem
    || kind = DropdownMenu
    || kind = Popover
    || kind = TableRow
    || kind = Tree
    || kind = Scroll
    || kind = Card
    || kind = Panel
    || kind = Box
    || kind = Split
    || kind = EdgeInset
    || horizontal_container kind
  | Visible -> kind = EdgeInset
  | LineClamp ->
    (match kind with Text | Heading | Paragraph | Label -> true | _ -> false)
  | WhiteSpace | TextOverflow ->
    (* Kinds that render their own inline text; containers clip via
       [overflow] instead. *)
    (match kind with
    | Text | Heading | Paragraph | Label | Button | ToggleButton | MenuItem
    | ListItem | TableCell | Alert | Bubble | StatusBar | Link -> true
    | _ -> false)
  | Overflow ->
    (* Scrolling containers own their overflow behavior. *)
    can_contain_children kind
    && kind <> Scroll && kind <> ListContainer && kind <> VirtualList
    && kind <> Tooltip
  | Position | Inset | InsetTop | InsetRight | InsetBottom | InsetLeft
  | ZIndex ->
    (* Modal surfaces and tooltips are positioned by the host. *)
    kind <> Root && kind <> Tooltip && not (modal_surface kind)
  | Cursor -> kind <> Root
  | Shadow -> (not (modal_surface kind)) && kind <> Tooltip
  | HoverBackground | HoverOpacity | HoverShadow | HoverForeground
  | HoverBorder | PressedBackground
  | PressedOpacity | PressedShadow | FocusShadow | FocusWithinBackground | FocusWithinBorder | SelectedBackground
  | SelectedShadow | SelectedHoverShadow | DisabledOpacity ->
    (* Interactive-state appearance channels; no-op on hosts that do not
       resolve interaction states. *)
    kind <> Root && kind <> Tooltip && not (modal_surface kind)
  | Inert -> kind = Box
  | Transition ->
    (* CSS transition shorthand; web-only visual sugar — other hosts
       apply state changes instantly. Modal hosts animate their own
       presentation surface. *)
    kind <> Root && kind <> Tooltip
  | WidthViewport | HeightViewport | MinWidthViewport | MaxWidthViewport
  | MinHeightViewport | MaxHeightViewport -> kind <> Tooltip

let property_supported kind property =
  match property with
  | VirtualViewportEpoch | VirtualRetentions | VirtualRetentionReleases -> kind = Scroll
  | VirtualOwnerNode | VirtualOwnerEpoch | VirtualRowKeys -> kind = VirtualList
  | ReadOnly ->
    (match kind with
    | TextField | SecureField | Input | SearchField | Textarea | Combobox -> true
    | _ -> false)
  | VirtualOverscan | VirtualItemExtent | VirtualTotalCount
  | VirtualGeneration | VirtualIndices | VirtualScrollIndex -> kind = VirtualList
  | AccessibilityIdentifier -> true
  (* Position hint honored on [overlay] children and on [overlay] itself;
     admitted before the restrictive arms so e.g. an aligned [menu_trigger]
     child still carries it. Inert elsewhere, like [container-relative-frame]. *)
  | AlignmentValue | PopupX | PopupY | Layer | ClampToOverlay
  | PositionDuration | PositionEasing | SpringResponse | SpringDamping
  | PointerDownEnabled -> kind <> Root
  (* Frame reporting is admitted for every non-root kind, mirroring the
     FrameChanged event admission; restrictive kinds otherwise reject the
     enable flag at mount even though their frames are reportable. *)
  | EnvironmentEnabled -> true
  | FrameEnabled -> kind <> Root
  | _ ->
    (* The restrictive arms below mirror schema/components.json
       kindProperties; test/property_matrix asserts the two stay in sync. *)
    match kind with
    | Root -> property = ThemeValue || property = ThemeMode
    | ContextMenu -> false
    | Toast ->
      property = DurationValue || property = AccessibilityLabel
      || property = StyleClass || property = PointerEnabled
      || property = DataAttrs
      || property = PaddingValue || property = PaddingHorizontal
      || property = PaddingVertical || property = PaddingTop
      || property = PaddingRight || property = PaddingBottom || property = PaddingLeft
      || property = MarginValue || property = MarginHorizontal
      || property = MarginVertical || property = MarginTop
      || property = MarginRight || property = MarginBottom
      || property = MarginLeft
    | Toolbar ->
      property = OrientationValue || property = AccessibilityLabel
      || property = Gap || property = StyleClass || property = PlacementValue
      || property = PointerEnabled || property = DataAttrs
      || property = HeightValue || property = PaddingValue
      || property = BackgroundValue || property = BorderWidth || property = CornerRadius
    | BottomTabs ->
      property = AccessibilityLabel || property = StyleClass
      || property = GrowValue || property = WidthValue || property = HeightValue
      || property = MinWidth || property = MaxWidth || property = MinHeight
      || property = MaxHeight || property = PointerEnabled
      || property = DataAttrs
    | BottomTab ->
      property = TitleValue || property = InlineIconName
      || property = Selected || property = Enabled || property = PressEnabled
      || property = PointerEnabled
    | MenuTrigger ->
      property = TextValue || property = InlineIconName
      || property = IconOpacity || property = HoverIconOpacity
      || property = PressedIconOpacity
      || property = TextAlignment
      || property = AccessibilityLabel || property = Enabled
      || property = BackgroundValue || property = ForegroundValue || property = StyleClass
      || property = PointerEnabled || property = DataAttrs
    | FilePicker ->
      property = PickerRequest || property = PickerTypes
      || property = PickerMultiple || property = PickerSource
      || property = PickerCompletion || property = PickerAccept
      || property = PickerDirectory || property = Enabled
      || property = AppearEnabled || property = PointerEnabled
    | Accordion ->
      property = TextValue || property = Selected
      || property = ToggleEnabled || property = HeightValue
      || property = PointerEnabled || property = ContextMenuEnabled
      || property = StyleClass
    | Stepper ->
      property = ActiveIndex || property = AccessibilityLabel
      || property = PointerEnabled
    | Step -> property = TextValue || property = PointerEnabled
    | Timeline ->
      property = Gap || property = GrowValue || property = AccessibilityLabel
      || property = PointerEnabled
    | TimelineItem ->
      property = TitleValue || property = DescriptionValue
      || property = MetaValue || property = IndicatorValue
      || property = InlineIconName || property = VariantValue
      || property = Connector || property = Selected || property = PressEnabled
      || property = PointerEnabled
    | InputGroup ->
      property = AccessibilityLabel || property = WidthValue
      || property = HeightValue || property = MinWidth || property = GrowValue
      || property = PointerEnabled
    | InputGroupActions -> property = Gap || property = PointerEnabled
    | ListSection ->
      property = KeyValue || property = SeparatorValue
      || property = PointerEnabled
    | SwipeActions -> false
    | Kbd ->
      property = TextValue || property = StyleClass
      || property = PointerEnabled || property = DataAttrs
      || property = BackgroundValue || property = BorderColorValue
      || property = BorderWidth || property = CornerRadius
      || property = ForegroundValue || property = GrowValue
      || property = PaddingValue || property = PaddingHorizontal
      || property = PaddingVertical || property = PaddingTop
      || property = PaddingRight || property = PaddingBottom || property = PaddingLeft
      || property = WidthValue || property = HeightValue
      || property = MinWidth || property = MaxWidth
      || property = MinHeight || property = MaxHeight || property = Opacity
      || property = FontSize || property = FontWeight || property = FontStyle
      || property = LineHeight
      || property = LetterSpacing || property = FontFamily
      || property = TextDecoration || property = WhiteSpace
      || property = TextOverflow || property = UserSelect || property = Cursor
      || property = Shadow || property = HoverBackground
      || property = HoverOpacity || property = HoverShadow
      || property = PressedBackground || property = PressedOpacity
      || property = PressedShadow || property = FocusShadow
      || property = FocusWithinBackground || property = FocusWithinBorder
      || property = SelectedBackground || property = SelectedShadow
      || property = SelectedHoverShadow || property = DisabledOpacity
      || property = Transition
    | SwipeAction ->
      (match property with
      | TextValue
      | InlineIconName
      | VariantValue
      | EdgeValue
      | Enabled
      | BackgroundValue
      | PressEnabled
      | PointerEnabled -> true
      | _ -> false)
    | Dialog ->
      (match property with
      | AccessibilityLabel | DescriptionValue | BackgroundValue | ForegroundValue
      | BorderColorValue | BorderWidth | CornerRadius | Gap -> true
      | _ -> common_property_supported kind property)
    | FilePreview ->
      property = PathValue || property = PointerEnabled
    | _ -> common_property_supported kind property

let is_finite value =
  value = value && value <> infinity && value <> neg_infinity

(* CSS identifier shape: [-_a-zA-Z][-_a-zA-Z0-9]*, where a leading '-'
   must be followed by another '-', a letter or '_' (covers custom
   properties like --foo and the `all`/`none` keywords). *)
let css_ident_supported value =
  let len = String.length value in
  if len = 0 then false
  else
    let alpha c =
      (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_'
    in
    let head_ok =
      alpha value.[0]
      || (value.[0] = '-' && len > 1 && (alpha value.[1] || value.[1] = '-'))
    in
    head_ok
    &&
    let rec tail i =
      i = len
      ||
      (let c = value.[i] in
       (alpha c || (c >= '0' && c <= '9') || c = '-')
       && tail (i + 1))
    in
    tail 1

(* CSS <time> requires an `s`/`ms` unit even when its value is zero. *)
let css_time_supported token =
  let len = String.length token in
  let cut =
    if len > 2 && String.sub token (len - 2) 2 = "ms" then 2
    else if len > 1 && token.[len - 1] = 's' then 1
    else 0
  in
  cut <> 0
  &&
  match float_of_string_opt (String.sub token 0 (len - cut)) with
  | Some number -> number >= 0.0 && is_finite number
  | None -> false

(* Whitespace-separated tokens of a transition segment; parentheses keep
   functional easing argument lists (e.g. cubic-bezier(0.4, 0, 0.2, 1))
   inside a single token. *)
let css_tokens value =
  let len = String.length value in
  let is_ws c = c = ' ' || c = '\t' || c = '\n' || c = '\r' in
  let rec take i depth acc =
    if i = len then List.rev acc
    else if is_ws value.[i] && depth = 0 then take (i + 1) depth acc
    else
      let j = ref i in
      let d = ref depth in
      while
        !j < len
        && not (is_ws value.[!j] && !d = 0)
      do
        if value.[!j] = '(' then incr d
        else if value.[!j] = ')' && !d > 0 then decr d;
        incr j
      done;
      take !j !d (String.sub value i (!j - i) :: acc)
  in
  take 0 0 []

(* [transition] accepts a comma-separated list of
   "<property> <duration> [<easing>] [<delay>]" segments — literally the
   CSS shorthand, which the web backend emits verbatim. Validated
   minimally: every segment needs a property identifier plus at least
   one <time>; extra tokens must be easing-shaped (identifier or
   identifier(args)). Commas inside easing parens do not split segments. *)
let transition_segments value =
  let rec split_segments start depth acc i =
    if i = String.length value then
      List.rev (String.sub value start (i - start) :: acc)
    else
      let c = value.[i] in
      if c = '(' then split_segments start (depth + 1) acc (i + 1)
      else if c = ')' then split_segments start (max 0 (depth - 1)) acc (i + 1)
      else if c = ',' && depth = 0 then
        split_segments (i + 1) depth
          (String.sub value start (i - start) :: acc)
          (i + 1)
      else split_segments start depth acc (i + 1)
  in
  List.map css_tokens (split_segments 0 0 [] 0)

let transition_supported_uncached value =
  let segment_supported tokens =
    match tokens with
    | property :: rest when rest <> [] ->
        css_ident_supported property
        &&
        let times = List.filter (fun token -> css_time_supported token) rest in
        List.length times >= 1
        && List.length times <= 2
        && List.for_all
             (fun token ->
               css_time_supported token
               ||
               match String.index_opt token '(' with
               | Some open_paren ->
                   (* functional easing: ident(arg-list) ending in ')' *)
                   let len = String.length token in
                   open_paren > 0
                   && len > open_paren + 2
                   && token.[len - 1] = ')'
                   && css_ident_supported (String.sub token 0 open_paren)
                   && String.sub token (open_paren + 1) (len - open_paren - 2)
                      <> ""
               | None -> css_ident_supported token)
             rest
    | _ -> false
  in
  String.trim value <> ""
  && List.for_all segment_supported (transition_segments value)

(* Transition shorthands repeat across many rows. Melange allocates an
   Error even on a successful float conversion. Bound both slot count and
   key length, and compare the full key before reusing a verdict. *)
let transition_supported =
  let slots = Array.init 16 (fun _ -> Atomic.make None) in
  fun value ->
    if String.length value > 256 then transition_supported_uncached value
    else
      let slot = slots.(Hashtbl.hash value land (Array.length slots - 1)) in
      match Atomic.get slot with
      | Some (key, verdict) when String.equal key value -> verdict
      | _ ->
          let verdict = transition_supported_uncached value in
          Atomic.set slot (Some (value, verdict));
          verdict

(* [text-decoration] accepts "none" alone, or a space-separated
   combination of underline/overline/line-through. *)
let text_decoration_supported value =
  let tokens =
    String.split_on_char ' ' value
    |> List.filter (fun token -> String.trim token <> "")
  in
  match tokens with
  | [ "none" ] -> true
  | _ ->
    tokens <> []
    && (not (List.mem "none" tokens))
    && List.for_all
         (fun token -> List.mem token [ "underline"; "line-through"; "overline" ])
         tokens

let anchor_rect_of_string value =
  match String.split_on_char ' ' value with
  | [x; y; width; height] ->
      (match float_of_string_opt x, float_of_string_opt y,
             float_of_string_opt width, float_of_string_opt height with
       | Some x, Some y, Some width, Some height
         when List.for_all is_finite [x; y; width; height]
              && width >= 0. && height >= 0. -> Some (x, y, width, height)
       | _ -> None)
  | _ -> None

let virtual_indices_of_string value =
  let length = String.length value in
  if value = "[]" then Some []
  else if length < 3 || value.[0] <> '[' || value.[length - 1] <> ']'
  then None
  else
    let rec parse previous accumulated = function
      | [] -> Some (List.rev accumulated)
      | part :: rest ->
        (match int_of_string_opt part with
         | Some index when index > previous && string_of_int index = part ->
           parse index (index :: accumulated) rest
         | _ -> None)
    in
    parse (-1) []
      (String.split_on_char ',' (String.sub value 1 (length - 2)))

let virtual_indices_to_string indices =
  "[" ^ String.concat "," (List.map string_of_int indices) ^ "]"

(* Numeric equality conflates +0 and -0; compare the reciprocal sign too
   because normalization canonicalizes zero through [max]. *)
let same_normalized_float normalized number =
  normalized = number
  && (normalized <> 0. || 1. /. normalized = 1. /. number)

let normalize_property_value property value =
  match property, value with
  | (WidthValue | HeightValue | MinWidth | MaxWidth | MinHeight | MaxHeight
    | Gap | PaddingValue | PaddingHorizontal | PaddingVertical | PaddingTop
    | PaddingRight | PaddingBottom | PaddingLeft | BorderWidth | CornerRadius
    | TooltipDelay | DurationValue | ResizeDuration), IntValue number ->
      let normalized = max 0 number in
      if normalized = number then value else IntValue normalized
  | TreeLevel, IntValue number ->
      let normalized = max 1 number in
      if normalized = number then value else IntValue normalized
  | (Opacity | LabelOpacity | HoverOpacity | PressedOpacity | DisabledOpacity
    | IconOpacity | HoverIconOpacity | PressedIconOpacity), FloatValue number ->
      let unclamped = if is_finite number then number else begin
        let name = match property with
          | Opacity -> "opacity" | LabelOpacity -> "label-opacity"
          | HoverOpacity -> "hover-opacity" | PressedOpacity -> "pressed-opacity"
          | IconOpacity -> "icon-opacity" | HoverIconOpacity -> "hover-icon-opacity"
          | PressedIconOpacity -> "pressed-icon-opacity"
          | _ -> "disabled-opacity" in
        Printf.eprintf "LUI numeric normalization: property=%s reason=non-finite fallback=1\n%!" name;
        1.
      end in
      let normalized = max 0. (min 1. unclamped) in
      if same_normalized_float normalized number then value else FloatValue normalized
  | (CollisionPadding | FirstPaneWidth | AvailableHeight | GrowValue | ShrinkValue), FloatValue number ->
      let unclamped = if is_finite number then number else begin
        let name = match property with
          | CollisionPadding -> "collision-padding"
          | FirstPaneWidth -> "first-pane-width"
          | AvailableHeight -> "available-height"
          | GrowValue -> "grow"
          | _ -> "shrink" in
        Printf.eprintf "LUI numeric normalization: property=%s reason=non-finite fallback=0\n%!" name;
        0.
      end in
      let normalized = max 0. unclamped in
      if same_normalized_float normalized number then value else FloatValue normalized
  | _ -> value

let size_properties = [WidthValue; HeightValue; MinWidth; MaxWidth; MinHeight; MaxHeight]

let normalize_size_properties properties =
  let axis properties fixed minimum maximum =
    let lower = match Property_map.find_opt minimum properties with
      | Some (IntValue value) -> max 0 value | _ -> 0 in
    let upper = match Property_map.find_opt maximum properties with
      | Some (IntValue value) -> max lower value | _ -> max_int in
    let normalize property input =
      if property = maximum then
        match input with
        | IntValue current -> if current = upper then input else IntValue upper
        | _ -> normalize_property_value property input
      else if property = fixed then
        match input with
        | IntValue current ->
          let normalized = max lower (min upper current) in
          if normalized = current then input else IntValue normalized
        | _ -> normalize_property_value property input
      else normalize_property_value property input in
    let update property properties =
      match Property_map.find_opt property properties with
      | None -> properties
      | Some value ->
        let normalized = normalize property value in
        (* Wire values are immutable, so keeping the input object preserves
           the resulting map while avoiding a spine copy for already valid
           dimensions. *)
        if normalized == value then properties
        else Property_map.add property normalized properties in
    properties |> update minimum |> update maximum |> update fixed in
  axis (axis properties WidthValue MinWidth MaxWidth) HeightValue MinHeight MaxHeight

let property_value_supported property value =
  match (property, value) with
  | (VirtualViewportEpoch | VirtualOwnerEpoch | VirtualOwnerNode), IntValue n -> n > 0
  | (VirtualRowKeys | VirtualRetentions | VirtualRetentionReleases), StringValue _ -> true
  | ReadOnly, BoolValue _ -> true
  | VirtualOverscan, IntValue n -> n >= 0
  | VirtualItemExtent, FloatValue f -> is_finite f && f > 0.
  | VirtualTotalCount, IntValue n -> n >= 0
  | VirtualGeneration, IntValue n -> n > 0
  | VirtualIndices, StringValue indices ->
    Option.is_some (virtual_indices_of_string indices)
  | VirtualScrollIndex, IntValue n -> n >= -1
  | TextValue, StringValue _ -> true
  | Enabled, BoolValue _ -> true
  | Gap, IntValue value -> value >= 0
  | MainAlignment, StringValue value -> main_alignment_supported value
  | CrossAlignment, StringValue value -> cross_alignment_supported value
  | (GrowValue | ShrinkValue), FloatValue value -> is_finite value && value >= 0.0
  | GridTemplateColumns, StringValue s -> Option.is_some (Lui_layout_spec.parse_columns s)
  | GridTemplateRows, StringValue s -> Option.is_some (Lui_layout_spec.parse_tracks s)
  | ContainerQuery, StringValue s -> Option.is_some (Lui_layout_spec.parse_query s)
  | GridRowSpan, IntValue n -> n >= 1 && n <= 1024
  | FlexBasis, IntValue n -> n >= 0
  | FlexLayout, BoolValue _ -> true
  | GridColumns, IntValue value -> value >= 0
  | GridColumnSpan, IntValue value -> value > 0
  | PaddingValue, IntValue _ -> true
  | PaddingHorizontal, IntValue value -> value >= 0
  | (PaddingVertical | PaddingTop | PaddingRight | PaddingBottom | PaddingLeft), IntValue value -> value >= 0
  (* Margins may be negative — collapsing adjacent space is a legitimate
     use, unlike padding which is clamped inside the box. *)
  | ( MarginValue | MarginHorizontal | MarginVertical | MarginTop
    | MarginRight | MarginBottom | MarginLeft ), IntValue _ ->
    true
  | BackgroundValue, StringValue _ -> true
  | ForegroundValue, StringValue _ -> true
  | (BorderColorValue | IndicatorBorderColor | CheckedIndicatorBorderColor), StringValue _ -> true
  | BorderWidth, IntValue value -> value >= 0
  | CornerRadius, IntValue value -> value >= 0
  | WidthValue, StringValue "100%" -> true
  | WidthValue, IntValue value -> value >= 0
  | HeightValue, IntValue value -> value >= 0
  | (WidthValue | HeightValue), StringValue "auto" -> true
  | MinWidth, IntValue value -> value >= 0
  | MaxWidth, IntValue value -> value >= 0
  | MinHeight, IntValue value -> value >= 0
  | MaxHeight, IntValue value -> value >= 0
  | ContainerRelativeFrameValue, StringValue value ->
    container_relative_frame_supported value
  | ContainerRelativeFrameInset, IntValue value -> value >= 0
  | PlaceholderValue, StringValue _ -> true
  | AccessibilityLabel, StringValue _ -> true
  | AccessibilityHint, StringValue _ -> true
  | AccessibilityValue, StringValue _ -> true
  | AccessibilityIdentifier, StringValue _ -> true
  | StyleClass, StringValue _ -> true
  | HeadingLevel, IntValue value -> value >= 1 && value <= 6
  | Checked, BoolValue _ -> true
  | PointerCapture, BoolValue _ -> true
  | Indeterminate, BoolValue _ -> true
  | ToggleDetailEnabled, BoolValue _ -> true
  | ProgressValue, FloatValue value -> is_finite value
  | PaintOps, PaintOpsValue operations -> Lui_paint_ops.valid_operations operations
  | OrientationValue, StringValue value -> orientation_supported value
  | PlacementValue, StringValue value -> placement_supported value
  | SizeValue, StringValue value -> control_size_supported value
  | IconName, StringValue value -> icon_name_supported value
  | VariantValue, StringValue value -> button_variant_supported value
  | InlineIconName, StringValue value -> icon_name_supported value
  | IconPlacementValue, StringValue value
  | SelectionPlacementValue, StringValue value -> icon_placement_supported value
  | Selected, BoolValue _ -> true
  | Autofocus, BoolValue _ -> true
  | SubmitOnEnter, BoolValue _ | SubmitOnBlur, BoolValue _ -> true
  | LongPressEnabled, BoolValue _ -> true
  | ChangeEnabled, BoolValue _ -> true
  | SelectionEnabled, BoolValue _ -> true
  | (SelectionAnchor | SelectionHead), IntValue value -> value >= 0
  | EditEnabled, BoolValue _ -> true
  | ToggleEnabled, BoolValue _ -> true
  | PressEnabled, BoolValue _ -> true
  | NavigateEnabled, BoolValue _
  | NavigationKeyEnabled, BoolValue _
  | SubmitEnabled, BoolValue _ -> true
  | DoublePressEnabled, BoolValue _ -> true
  | AppearEnabled, BoolValue _ -> true
  | (FrameEnabled | EnvironmentEnabled), BoolValue _ -> true
  | FocusWithinEnabled, BoolValue _ -> true
  | (PointerEnabled | ClampToOverlay | PointerDownEnabled | ContextMenuEnabled), BoolValue _ -> true
  | Layer, IntValue _ -> true
  | (SpringResponse | SpringDamping), FloatValue f -> is_finite f && f > 0.
  | ImageIdValue, IntValue value -> value >= 0
  | SurfaceIdValue, IntValue value -> value >= 0
  | ActiveIndex, IntValue value -> value >= 0
  | TitleValue, StringValue _ -> true
  | DescriptionValue, StringValue _ -> true
  | MetaValue, StringValue _ -> true
  | IndicatorValue, StringValue _ -> true
  | Connector, BoolValue _ -> true
  | SourceX, FloatValue value
  | SourceY, FloatValue value
  | SourceWidth, FloatValue value
  | SourceHeight, FloatValue value -> is_finite value
  | AnchorValue, StringValue value ->
    value = "above" || value = "below" || value = "left" || value = "right"
  | AnchorTarget, StringValue value -> String.trim value <> ""
  | AnchorRect, StringValue value -> Option.is_some (anchor_rect_of_string value)
  | AnchorAlignmentValue, StringValue value ->
    value = "start" || value = "center" || value = "end" || value = "stretch"
  | AnchorOffset, FloatValue value | AnchorAlignmentOffset, FloatValue value -> is_finite value
  | TooltipDelay, IntValue value | DurationValue, IntValue value ->
    value >= 0 && value <= 2147483647
  | TextAlignment, StringValue value ->
    value = "start" || value = "center" || value = "end"
  | RoleValue, StringValue value ->
    value = "treeitem" || value = "navigation"
    || value = "navigation-heading"
  | TreeLevel, IntValue value -> value > 0
  | Expanded, BoolValue _ -> true
  | (ResizeDuration | PositionDuration), IntValue value -> value >= 0
  | (ResizeEasing | PositionEasing), StringValue value ->
    value = "linear" || value = "standard" || value = "emphasized"
    || value = "spring"
  | ResizeOrigin, FloatValue value -> is_finite value
  | FirstPaneWidth, FloatValue value -> is_finite value && value >= 0.
  | ResizeHandleWidth, IntValue value -> value >= 0
  | ResizeHandleOffset, FloatValue value -> is_finite value
  | ThemeValue, StringValue _ -> true
  | ThemeMode, StringValue value -> theme_mode_supported value
  | KeyValue, StringValue _ -> true
  | SeparatorValue, StringValue value ->
    value = "visible" || value = "hidden"
  | StyleValue, StringValue value ->
    value = "plain" || value = "inset" || value = "inset-grouped"
  | ScrollTarget, StringValue _ -> true
  | ScrollAnchor, StringValue value ->
    value = "top" || value = "center" || value = "bottom" || value = "nearest"
  | ScrollToken, IntValue value -> value >= 0
  | ScrollAnimated, BoolValue _ -> true
  | TrackVisibleRange, BoolValue _ -> true
  | ScrollStartThreshold, FloatValue value
  | ScrollEndThreshold, FloatValue value -> is_finite value && value >= 0.0
  | ScrollEndPin, BoolValue _ -> true
  | RefreshCompletion, IntValue value -> value >= 0
  | EdgeValue, StringValue value ->
    value = "top" || value = "bottom" || value = "leading"
    || value = "trailing"
  | PickerRequest, (StringValue _ | IntValue _)
  | PickerCompletion, (StringValue _ | IntValue _) -> true
  | PickerTypes, StringValue _ -> true
  | PickerMultiple, BoolValue _ -> true
  | PickerSource, StringValue value -> picker_source_supported value
  | MinValue, FloatValue value | MaxValue, FloatValue value ->
    is_finite value
  | StepValue, FloatValue value -> is_finite value && value > 0.0
  | Detents, StringValue _ -> true
  | Sizing, StringValue value -> sizing_supported value
  | InteractiveDismissDisabled, BoolValue _ -> true
  | PathValue, StringValue _ | UrlValue, StringValue _ -> true
  | AltValue, StringValue _ -> true
  | LoadingValue, StringValue value -> value = "eager" || value = "lazy"
  | ReferrerPolicy, StringValue value ->
    value = "no-referrer" || value = "origin"
    || value = "strict-origin-when-cross-origin"
    || value = "unsafe-url"
  | TargetValue, StringValue value -> value = "_self" || value = "_blank"
  | (Opacity | LabelOpacity | IconOpacity | HoverIconOpacity
    | PressedIconOpacity), FloatValue value ->
    is_finite value && value >= 0.0 && value <= 1.0
  | DisplayValue, StringValue value ->
    List.mem value
      [ "contents"; "none"; "inline-flex"; "block"; "inline"; "inline-block" ]
  | TooltipText, StringValue _ | TooltipKeys, StringValue _ -> true
  | InputType, StringValue value -> value = "text" || value = "color" || value = "time"
  | PickerAccept, StringValue _ -> true
  | PickerDirectory, BoolValue _ -> true
  | PopupX, FloatValue value | PopupY, FloatValue value -> is_finite value
  | (AvailableHeight | CollisionPadding), FloatValue value -> is_finite value && value >= 0.0
  | ImageFitValue, StringValue value -> value = "fit" || value = "fill"
  | MaxPixelSize, IntValue value -> value > 0
  | Visible, BoolValue _ -> true
  | AlignmentValue, StringValue value ->
    alignment_supported value
  | DataAttrs, StringValue payload -> data_attrs_value_ok payload
  | As, StringValue tag -> element_tag_known tag
  | FontSize, StringValue value | LineHeight, StringValue value ->
    (* Length in px or rem, or a unitless multiplier for line-height. *)
    String.trim value <> ""
  | FontWeight, IntValue value -> value >= 1 && value <= 1000
  | LetterSpacing, FloatValue value | Inset, FloatValue value
  | InsetTop, FloatValue value | InsetRight, FloatValue value
  | InsetBottom, FloatValue value | InsetLeft, FloatValue value ->
    is_finite value
  | Position, StringValue value ->
    List.mem value [ "static"; "relative"; "absolute"; "fixed"; "sticky" ]
  | FontFamily, StringValue value -> String.trim value <> ""
  | FontStyle, StringValue value ->
    List.mem value [ "normal"; "italic"; "oblique" ]
  | TextDecoration, StringValue value -> text_decoration_supported value
  | ListStyle, StringValue value ->
    List.mem value [ "none"; "disc"; "decimal" ]
  | FlexWrap, StringValue value -> List.mem value [ "nowrap"; "wrap" ]
  | HoverForeground, StringValue value | HoverBorder, StringValue value
  | FocusWithinBackground, StringValue value | FocusWithinBorder, StringValue value ->
    String.trim value <> ""
  | Inert, BoolValue _ -> true
  | Transition, StringValue value -> transition_supported value
  | ZIndex, IntValue _ -> true
  | WhiteSpace, StringValue value ->
      List.mem value [ "normal"; "nowrap"; "pre-wrap"; "pre-line" ]
  | LineClamp, IntValue value -> value > 0
  | TextOverflow, StringValue value -> List.mem value [ "clip"; "ellipsis" ]
  | Overflow, StringValue value -> List.mem value [ "visible"; "hidden"; "auto" ]
  | UserSelect, StringValue value -> List.mem value [ "none"; "text" ]
  | Cursor, StringValue value -> List.mem value [ "default"; "pointer"; "text" ]
  | Shadow, StringValue value | HoverShadow, StringValue value
  | PressedShadow, StringValue value | FocusShadow, StringValue value
  | SelectedShadow, StringValue value | SelectedHoverShadow, StringValue value
  | HoverBackground, StringValue value | PressedBackground, StringValue value
  | SelectedBackground, StringValue value -> String.trim value <> ""
  | HoverOpacity, FloatValue value | PressedOpacity, FloatValue value
  | DisabledOpacity, FloatValue value -> value >= 0.0 && value <= 1.0
  | WidthViewport, FloatValue value | HeightViewport, FloatValue value
  | MinWidthViewport, FloatValue value | MaxWidthViewport, FloatValue value
  | MinHeightViewport, FloatValue value | MaxHeightViewport, FloatValue value ->
    value > 0.0 && value <= 1.0
  | _ -> false

let property_value_supported_for_kind kind property value =
  if property = ContainerQuery then
    match value with
    | StringValue s ->
      let compatible (rule : Lui_layout_spec.rule) =
        match rule.target with
        | Columns _ -> kind = Grid
        | Row | Column -> kind = Row || kind = Column
      in
      Option.fold ~none:false ~some:(List.for_all compatible) (Lui_layout_spec.parse_query s)
    | _ -> false
  else if property = RoleValue && kind = Popover then
    value = StringValue "menu" || value = StringValue "dialog"
  else if property = SizeValue then
    match value with
    | StringValue size ->
      if kind = TableCell then
        control_size_supported size || size = "heading" || size = "display"
      else control_size_supported size
    | _ -> false
  else if property = As then
    match value with
    | StringValue tag -> element_tag_supported kind tag
    | _ -> false
  else property_value_supported property value

let int_property properties property fallback =
  match Property_map.find_opt property properties with
  | Some (IntValue number) -> number
  | _ -> fallback

let float_property properties property fallback =
  match Property_map.find_opt property properties with
  | Some (FloatValue number) -> number
  | _ -> fallback

let size_axis_supported properties fixed_property min_property max_property =
  let minimum = int_property properties min_property 0 in
  let fixed = int_property properties fixed_property minimum in
  fixed >= minimum
  &&
  match Property_map.find_opt max_property properties with
  | Some (IntValue maximum) -> minimum <= maximum && fixed <= maximum
  | Some _ -> false
  | None -> true

let surface_size_supported properties =
  size_axis_supported properties WidthValue MinWidth MaxWidth
  && size_axis_supported properties HeightValue MinHeight MaxHeight

let viewport_axis_supported properties min_property max_property =
  match
    ( Property_map.find_opt min_property properties,
      Property_map.find_opt max_property properties )
  with
  | Some (FloatValue minimum), Some (FloatValue maximum) -> minimum <= maximum
  | Some _, Some _ -> false
  | _ -> true

let viewport_size_supported properties =
  viewport_axis_supported properties MinWidthViewport MaxWidthViewport
  && viewport_axis_supported properties MinHeightViewport MaxHeightViewport

let string_property_or properties property fallback =
  match Property_map.find_opt property properties with
  | Some (StringValue value) -> value
  | _ -> fallback

let string_property_nonempty properties property =
  match Property_map.find_opt property properties with
  | Some (StringValue value) -> value <> ""
  | _ -> false

let float_property_of properties property fallback =
  match Property_map.find_opt property properties with
  | Some (FloatValue number) -> number
  | _ -> fallback

let node_property_presence_supported kind ~definite ~possible =
  let require_any properties = List.exists possible properties in
  let paired first second =
    (not (definite first) || possible second)
    && (not (definite second) || possible first)
  in
  let exclusive first second = not (definite first && definite second) in
  let required = match kind with
    | Icon -> [[IconName]]
    | Button | ToggleButton | Toggle | Radio ->
      [[TextValue; AccessibilityLabel]]
    | NumberStepper -> [[TextValue; AccessibilityLabel]; [ProgressValue]]
    | RadioGroup | Tree | Toolbar -> [[AccessibilityLabel]]
    | Slider -> [[AccessibilityLabel]; [ProgressValue]]
    | Progress -> [[ProgressValue]]
    | Paint -> [[PaintOps]]
    | Select | Combobox -> [[TextValue; PlaceholderValue]]
    | MenuItem -> [[TextValue; AccessibilityLabel]]
    | Accordion | Drawer | Sheet -> [[TextValue]]
    | SwipeAction | MenuTrigger -> [[TextValue; InlineIconName]]
    | Tooltip -> [[TextValue]]
    | Avatar -> [[TextValue]]
    | Image -> [[ImageIdValue; UrlValue]]
    | FileImage | FilePreview -> [[PathValue]]
    | MediaSurface -> [[SurfaceIdValue]]
    | EdgeInset -> [[EdgeValue]]
    | Stepper -> [[ActiveIndex]]
    | Step -> [[TextValue]]
    | TimelineItem -> [[TitleValue]]
    | BottomTabs -> [[AccessibilityLabel]]
    | BottomTab -> [[TitleValue]; [PressEnabled]]
    | _ -> []
  in
  List.for_all require_any required
  && (if kind = Tooltip then
        not (definite TooltipDelay) || possible AnchorValue
      else true)
  && (if kind = Tooltip || kind = DropdownMenu || kind = Popover then
        (not (List.exists definite
           [AnchorAlignmentValue; AnchorOffset; AnchorAlignmentOffset]))
        || possible AnchorValue
      else true)
  && (if kind = Popover then
        ((not (definite AnchorRect)) || possible AnchorValue)
        && ((not (definite AnchorTarget)) || possible AnchorValue
            || (possible PopupX && possible PopupY))
        && exclusive AnchorTarget AnchorRect
      else true)
  && (if kind = Popover || kind = DropdownMenu then
        paired PopupX PopupY
        && not (definite AnchorValue && (definite PopupX || definite PopupY))
      else true)
  && (if kind = Avatar || kind = Image then
        let source = [SourceX; SourceY; SourceWidth; SourceHeight] in
        (not (List.exists definite source)
         || List.for_all possible source)
        && (not (List.exists definite source)
            || require_any [ImageIdValue; UrlValue])
      else true)
  && (if kind = Split then exclusive FirstPaneWidth ProgressValue else true)
  && (if tree_row_kind kind then
        ((not (definite TreeLevel || definite ChangeEnabled)) || possible RoleValue)
        && ((not (definite Expanded)) || possible ToggleEnabled)
      else true)

let node_properties_supported kind properties =
  node_property_presence_supported kind
    ~definite:(fun property -> Property_map.mem property properties)
    ~possible:(fun property -> Property_map.mem property properties)
  && surface_size_supported properties
  && viewport_size_supported properties
  && (if kind = Icon then
        match Property_map.find_opt IconName properties with
        | Some name -> property_value_supported IconName name
        | None -> false
      else true)
  && (if kind = Button || kind = ToggleButton || kind = Toggle || kind = Radio
      then
        let text = string_property_or properties TextValue "" in
        let label = string_property_or properties AccessibilityLabel "" in
        let icon = string_property_or properties InlineIconName "" in
        (text <> "" || label <> "")
        && (if text = "" && icon <> "" then label <> "" else true)
      else true)
  && (if kind = RadioGroup || kind = Slider then
        string_property_nonempty properties AccessibilityLabel
      else true)
  && (if kind = Select || kind = Combobox then
        let text = string_property_or properties TextValue "" in
        let placeholder = string_property_or properties PlaceholderValue "" in
        text <> "" || placeholder <> ""
      else true)
  && (if kind = MenuItem then
        string_property_nonempty properties TextValue
        || string_property_nonempty properties AccessibilityLabel
      else true)
  && (if kind = Accordion then
        string_property_nonempty properties TextValue
      else true)
  && (if kind = SwipeAction then
        string_property_nonempty properties TextValue
        || string_property_nonempty properties InlineIconName
      else true)
  && (if kind = MenuTrigger then
        let text = string_property_or properties TextValue "" in
        let icon = string_property_or properties InlineIconName "" in
        let label = string_property_or properties AccessibilityLabel "" in
        (text <> "" || icon <> "")
        && (if text = "" then label <> "" else true)
      else true)
  && (if kind = Drawer || kind = Sheet then string_property_nonempty properties TextValue
      else true)
  && (if kind = Tooltip then
        string_property_nonempty properties TextValue
        && (if Property_map.mem TooltipDelay properties then
              Property_map.mem AnchorValue properties
            else true)
      else true)
  && (if kind = DropdownMenu || kind = Tooltip || kind = Popover then
        if Property_map.mem AnchorAlignmentValue properties
           || Property_map.mem AnchorOffset properties
           || Property_map.mem AnchorAlignmentOffset properties
        then Property_map.mem AnchorValue properties
        else true
      else true)
  && (if kind = Popover then
        (if Property_map.mem AnchorRect properties then
           Property_map.mem AnchorValue properties
         else true)
        && (if Property_map.mem AnchorTarget properties then
            Property_map.mem AnchorValue properties
            || (Property_map.mem PopupX properties && Property_map.mem PopupY properties)
          else true)
        && not (Property_map.mem AnchorTarget properties && Property_map.mem AnchorRect properties)
      else true)
  && (if kind = Popover || kind = DropdownMenu then
        let has_x = Property_map.mem PopupX properties in
        let has_y = Property_map.mem PopupY properties in
        has_x = has_y
        && (not has_x || not (Property_map.mem AnchorValue properties))
      else true)
  && (if kind = Avatar || kind = Image then
        let has_image = Property_map.mem ImageIdValue properties in
        let has_url = string_property_nonempty properties UrlValue in
        let has_source_x = Property_map.mem SourceX properties in
        let has_source_y = Property_map.mem SourceY properties in
        let has_source_width = Property_map.mem SourceWidth properties in
        let has_source_height = Property_map.mem SourceHeight properties in
        let source_count =
          (if has_source_x then 1 else 0)
          + (if has_source_y then 1 else 0)
          + (if has_source_width then 1 else 0)
          + (if has_source_height then 1 else 0)
        in
        let source_x = float_property_of properties SourceX 0.0 in
        let source_y = float_property_of properties SourceY 0.0 in
        let source_width = float_property_of properties SourceWidth 0.0 in
        let source_height = float_property_of properties SourceHeight 0.0 in
        (if kind = Avatar then string_property_nonempty properties TextValue
         else has_image || has_url)
        && (source_count = 0 || source_count = 4)
        && (source_count = 0 || has_image || has_url)
        && (source_count = 0
           || (source_x >= 0.0 && source_y >= 0.0 && source_width > 0.0
              && source_height > 0.0))
      else true)
  && (if kind = FileImage || kind = FilePreview then
        string_property_nonempty properties PathValue
      else true)
  (* no url requirement on Link: apps emit in-app navigation anchors
     without an href (the apple store's validator doesn't require one
     either) *)
  && (if kind = MediaSurface then Property_map.mem SurfaceIdValue properties
      else true)
  && (if kind = EdgeInset then Property_map.mem EdgeValue properties else true)
  && (if kind = Stepper then Property_map.mem ActiveIndex properties else true)
  && (if kind = Step || kind = TimelineItem || kind = BottomTabs then
        let property =
          if kind = Step then TextValue
          else if kind = TimelineItem then TitleValue
          else AccessibilityLabel
        in
        string_property_nonempty properties property
      else true)
  && (if kind = BottomTab then
        string_property_nonempty properties TitleValue
        && true_property properties PressEnabled
      else true)
  && (if kind = Slider || kind = Progress then
        match Property_map.find_opt ProgressValue properties with
        | Some (FloatValue _) -> true
        | _ -> false
      else true)
  && (if kind = NumberStepper then
        (let text = string_property_or properties TextValue "" in
         let label = string_property_or properties AccessibilityLabel "" in
         text <> "" || label <> "")
        &&
        (match Property_map.find_opt ProgressValue properties with
        | Some (FloatValue value) -> is_finite value
        | _ -> false)
        &&
        (* min defaults to 0.0 and max is unbounded; compare endpoints after
           those defaults so a lone negative max still fails. *)
        let minimum = float_property properties MinValue 0.0 in
        let maximum = float_property properties MaxValue Float.max_float in
        minimum <= maximum
      else true)
  && (if kind = Tree || kind = Toolbar then
        string_property_nonempty properties AccessibilityLabel
      else true)
  && (if kind = Split then
        let duration = int_property properties ResizeDuration 0 in
        not (Property_map.mem FirstPaneWidth properties && Property_map.mem ProgressValue properties)
        && (if Property_map.mem ResizeEasing properties then duration > 0 else true)
        && (if Property_map.mem ResizeOrigin properties then duration > 0 else true)
      else true)
  &&
  if tree_row_kind kind then
    let treeitem = treeitem_properties properties in
    let has_tree_metadata =
      Property_map.mem TreeLevel properties
      || Property_map.mem Expanded properties
      || Property_map.mem ChangeEnabled properties
      || Property_map.mem ToggleEnabled properties
    in
    (* A plain list item may carry expansion state for disclosure rows
       without the treeitem role; tree level / change events stay tree-only. *)
    let disclosure_list_item =
      kind = ListItem
      && (not treeitem)
      && (not (Property_map.mem TreeLevel properties))
      && (not (Property_map.mem ChangeEnabled properties))
      && (Property_map.mem Expanded properties
          || Property_map.mem ToggleEnabled properties)
    in
    ((not has_tree_metadata) || treeitem || disclosure_list_item)
    && (if Property_map.mem Expanded properties then
          true_property properties ToggleEnabled
        else true)
  else true

let child_kind_supported parent_kind child_kind =
  if child_kind = Root then false
  else if parent_kind = Root then true
  else if parent_kind = MenuTrigger then child_kind = DropdownMenu
  else if context_menu_leaf_host_kind parent_kind
  then
    (* Leaf hosts take a context-menu child only; a leaf host that is also
       a container (button) keeps its regular children alongside. *)
    child_kind = ContextMenu || regular_child_container parent_kind
  else if child_kind = ListSection then parent_kind = ListContainer
  else if child_kind = ListSectionHeader || child_kind = ListSectionFooter
  then parent_kind = ListSection
  else if child_kind = SwipeActions then parent_kind = ListItem
  else if child_kind = SwipeAction then parent_kind = SwipeActions
  else
    match parent_kind with
    | ListSection -> child_kind = ListItem
    | SwipeActions -> child_kind = SwipeAction
    | Table -> child_kind = TableRow
    | TableRow -> child_kind = TableCell
    | BottomTabs -> child_kind = BottomTab
    | BottomTab -> child_kind <> BottomTab
    | Tree -> tree_row_kind child_kind || child_kind = VirtualList
    | Stepper -> child_kind = Step
    | Timeline -> child_kind = TimelineItem
    | InputGroup -> child_kind = Textarea || child_kind = InputGroupActions
    | Toolbar ->
      (match child_kind with
      | Button
      | ToggleButton
      | ButtonGroup
      | ToggleGroup
      | Checkbox
      | SwitchControl
      | Toggle
      | RadioGroup
      | Select
      | Combobox
      | TextField
      | SecureField
      | Input
      | SearchField
      | MenuItem
      | MenuTrigger
      | Spacer
      | Divider
      | Text -> true
      | _ -> false)
    | DropdownMenu ->
      child_kind = MenuItem || child_kind = MenuTrigger
      || child_kind = Divider
    | ContextMenu -> child_kind = MenuItem || child_kind = Divider
    | _ -> true

let create_node_op node kind = CreateNode (node, kind)

let create_extension_op node identifier fingerprint =
  CreateExtension (node, identifier, fingerprint)

let drop_node_op node = DropNode node

let detach_subtree_op node = DetachSubtree node

let set_prop_op node property value = SetProp (node, property, value)

let remove_prop_op node property = RemoveProp (node, property)

let set_extension_prop_op node property value =
  SetExtensionProp (node, property, value)

let remove_extension_prop_op node property = RemoveExtensionProp (node, property)

let insert_child_op parent child index = InsertChild (parent, child, index)

let remove_child_op parent child = RemoveChild (parent, child)

let move_child_op parent child index = MoveChild (parent, child, index)
