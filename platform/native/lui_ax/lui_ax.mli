(** macOS accessibility bridge.

    Mirrors a [Lui_a11y] semantic tree as NSAccessibilityElement objects
    so assistive technology (VoiceOver) sees a self-drawn app: roles,
    names, values, focus and actions. The ObjC side keeps a flat
    node-id -> element table; each [sync] pushes attribute sets for the
    nodes Lui_a11y reports changed and posts AX notifications.

    The host view exposes the elements by delegating its accessibility
    container methods to the C helpers declared in [lui_ax.h]
    ([LuiAxTopElements], [LuiAxHitTest], [LuiAxFocusedElement]).

    Call everything on the host's UI thread. *)

type rect = { x : float; y : float; w : float; h : float }
(** A rect in the host view's coordinate space (points). *)

type native_view = nativeint
(** A raw NSView pointer. *)

type t
(** An attached bridge: one [Lui_a11y] tree on one view. *)

val attach : ?pressable:(Lui_a11y.node_a11y -> bool) ->
  ?show_menu:(Lui_a11y.node_a11y -> bool) ->
  frame_of:(int -> rect option) -> Lui_a11y.t ->
  native_view -> t
(** [attach ~frame_of a11y view] creates the element mirror and posts an
    initial AXLayoutChanged on [view]. [frame_of id] returns the node's
    rect in the view's coordinate space (points); the bridge converts it
    to screen coordinates. When the view is not flipped ([isFlipped]
    false), flip layout rects into its space with {!y_flip}.

    [pressable node] and [show_menu node] can opt an enabled element
    into AXPress and AXShowMenu, respectively. The predicates are evaluated
    when the node's accessibility descriptor is published. They should
    depend on the node snapshot and metadata that is stable for its mounted
    lifetime. Handle [Press] and [Show_menu] in [drain_actions] and check
    that the target is still eligible before acting. *)

val detach : t -> unit
(** Destroys every element (posting AXUIElementDestroyed) and frees the
    bridge. *)

val set_custom_actions : t -> (int * string) list -> unit
(** Replace the named secondary actions on the bridge. Supply one localized
    name per live store node. Newly mounted nodes expose their actions after
    {!sync}. Disabled elements omit the action. It is delivered as
    [Custom_action] by {!drain_actions}, independently of role-derived
    actions such as [Press]. Recheck target eligibility on dispatch. *)

val a11y : t -> Lui_a11y.t
val view : t -> native_view
val bridge_id : t -> int

val sync : ?visibility_changed:int list -> t -> int list
(** [sync t] updates the accessibility tree from the store's dirty set,
    pushes the changed nodes, and posts the selected notifications.
    Pass [visibility_changed] for any nodes whose host-hidden predicate
    changed without a store patch. Returns the changed ids. *)

val refresh_frames : t -> unit
(** Re-pushes every element's frame — call after scroll/resize, which
    moves elements without touching their a11y records. *)

val set_hit_order : t -> int list -> unit
(** Supply all eligible visible element IDs in back-to-front paint order.
    Point hits consider only these IDs. An empty list leaves point hits to
    AppKit. Semantic children and keyboard traversal keep their order. *)

val set_focused : t -> int -> unit
val clear_focused : t -> unit
(** Route focus through {!Lui_a11y} and push the resulting changes. *)

type text_editor = { text : string; anchor : int; caret : int; editable : bool }
type text_bounds = (int * int * rect) list
(** UTF-8 byte spans with clipped rectangles in view points. An empty
    span supplies the caret rectangle for that byte offset and may have zero
    width. *)

val set_text_editor :
  ?line_starts:int list -> ?bounds:text_bounds -> t -> (int * text_editor) option -> unit
(** Project the host's active custom editor onto an existing extension node.
    Offsets in the supplied snapshot are UTF-8 byte offsets into [text].
    Pass [None] when the editor closes. The host supplies the editor's
    on-screen rectangle through [frame_of]. [line_starts] contains sorted
    visual line starts beginning at byte zero, including hard line breaks.
    Omit [line_starts] to use logical lines. [bounds] contains the visible
    shaped text units and optional caret. Omit [bounds] to use the editor
    frame, or pass [~bounds:[]] to report empty range bounds. Use logical
    lines and empty range bounds when the layout does not describe [text].
    Geometry is available for both editable and read-only editors. *)

(** {2 VoiceOver actions} *)

type action =
  | Press
  | Increment
  | Decrement
  | Focus
  | Set_value of string
  | Scroll_to_visible
  | Expand
  | Collapse
  | Set_text_selection of { source : string; location : int; length : int }
  | Replace_text_selection of string
  | Custom_action
  | Show_menu

val drain_actions : t -> (int * action) list
(** Actions VoiceOver performed on the elements since the last call —
    press, increment/decrement on ranged controls, focus, text set on
    fields, text selection on the custom editor, expand/collapse on outline
    rows, and contextual menu requests. Text selection offsets are UTF-16
    units into the reported editor text; replacement applies to the host
    selection current when the action is drained. Poll each event-loop turn. *)

(** {2 Role mapping} *)

val ax_role_table : (Lui_a11y.role * (string * string)) list
(** Every a11y role mapped to [(AX role, AX subrole)]; [""] = no
    subrole. *)

val ax_role_of : Lui_a11y.node_a11y -> string * string
(** Like the table plus the state-dependent subroles (password fields
    become secure text fields). *)

val actions_of : Lui_a11y.node_a11y -> int
(** Role- and state-derived action mask before the host predicates:
    1 press, 2 increment,
    4 decrement, 8 focus, 16 set-value, 32 scroll-to-visible,
    64 disclose. *)

(** {2 Notification selection} *)

type notify_target =
  | On_element  (** post on the node's element *)
  | On_parent   (** post on the a11y parent's element (view if none) *)
  | On_view     (** post on the host view *)

val notifications_of :
  old:Lui_a11y.node_a11y option ->
  cur:Lui_a11y.node_a11y option -> (string * notify_target) list
(** AX notifications a node change warrants: destroyed, value, title,
    focused, selected-rows and expanded changes. *)

val structure_changed :
  old:Lui_a11y.node_a11y option ->
  cur:Lui_a11y.node_a11y option -> bool
(** Whether a node change alters the tree (add/remove/reparent/children
    list/role swap) — these feed the single AXLayoutChanged on the
    view. *)

val notif_destroyed : string
val notif_value : string
val notif_title : string
val notif_focused : string
val notif_selected_rows : string
val notif_expanded : string

(** {2 Pure helpers} *)

val y_flip : container_height:float -> rect -> rect
(** [y_flip ~container_height r] maps [r] between a top-left-origin
    space and a bottom-left-origin space of the same height:
    [y' = container_height - y - h]. *)

val utf16_length : string -> int
(** Length of a UTF-8 string in UTF-16 code units — what
    AXNumberOfCharacters counts. *)

val utf8_offset_of_utf16 : string -> int -> int option
(** Return the byte offset at the given UTF-16 boundary. Returns [None] for an
    out-of-range offset or an offset inside a surrogate pair. *)
