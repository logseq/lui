# LUI API migration guide

## Direct touch in SDL hosts

Finger events remain `Event.Other` but now carry their SDL window ID
instead of zero. Existing hosts keep SDL mouse emulation. Linux and Windows
hosts can opt into gestures without changing SDL hints or the wire protocol:

```ocaml
module Touch = Lui_sdl3.Touch
let touch = Touch.create () (* one per window *)
let route ~width ~height event =
  match Touch.handle touch ~width ~height event with
  | None -> dispatch_as_before event
  | Some actions -> List.iter dispatch_gesture actions
let frame () =
  Touch.tick touch ~now_ns:(Lui_sdl3.get_ticks_ns ()) |> List.iter dispatch_gesture
```

Route original events before pointer mapping. Use logical viewport dimensions.
Do not also dispatch emulated mouse events when the result is `Some []`.
For `Touch.Mouse e`, call `dispatch_as_before (Lui_sdl3.Event.of_event e)`.
SDL sends mouse motion and press before identifying the finger device;
these actions replay them only for indirect devices such as X11 touchpads.
`Event.of_event` and `Event.map_pointer` now populate the raw SDL motion
and button fields for synchronous native consumers such as webviews.
Device ID and motion button state are not in the snapshot and default to zero.
For resize grips or scrollbar thumbs pass `~drag_at:(fun ~x ~y -> hit_grip x y)`
to `Touch.handle`. A first contact on a matching control immediately emits
`Drag` instead of tap/scroll. Send pointer down, move and up for its begin,
update and end phases respectively, including end on cancel or pinch takeover.
Send a single click for `Tap` on release. At 8 logical pixels, motion
becomes `Scroll`: hit-test the origin and move content by the signed delta
without wheel acceleration. Schedule frames while `Touch.active touch`.
On a second finger, stop scrolling and route `Pinch` to the viewer at
the midpoint, multiplying its zoom by each update's incremental scale.
On focus loss, dispatch `Touch.cancel touch` and still process the window
event. Native trackpad handling stays separate.

## Host-defined placement for retained columns

Existing applications need no changes. There are no new wire properties,
node kinds or events. Applications using the OCaml retained renderer can
opt an existing column into [ADR 0016](adr/0016-plugin-defined-layout.md)
with `Lui_layout.set_custom_layout_provider`. The shared planner is available
as `Lui.Custom_layout`. Other backends continue to use the authored layout.
This API accepts trusted synchronous OCaml functions. It does not activate
a JavaScript provider or change the Logseq plugin SDK.

On a frame-only resize, if the host declines text shaping at the new width,
`Lui_layout.compute` retries with ordinary measurement and preserves current
virtual-list windows. Existing resize callers can keep calling
`Lui_layout.compute layout ~width ~height` without handling a shaping exception.

For example, keep the original column as a fallback and give two children
equal widths and the taller child's height. Use the actual column's store
id, scoped to this layout instance.

```ocaml
module C = Lui.Custom_layout

let equal_pair : C.algorithm =
  let widths ~width ~ideal:_ = [|width /. 2.; width /. 2.|] in
  let layout ~width:_ ~(sizes : C.size array) =
    let height = max sizes.(0).height sizes.(1).height in
    let frames = Array.mapi (fun i (s : C.size) ->
      { C.x = float_of_int i *. s.width; y = 0.; width = s.width; height })
      sizes in
    { C.height; frames }
  in
  { C.widths; layout }

let enable engine column_id =
  let provider id =
    if id <> column_id then None
    else Some { Lui_layout.sizing = (fun _ -> C.Constrained);
                algorithm = (fun _ids -> equal_pair) }
  in
  Lui_layout.set_custom_layout_provider engine (Some provider)

let disable engine =
  Lui_layout.set_custom_layout_provider engine None
```

The next sync applies the change. The planner checks child counts before
measuring heights, so a different number of visible children in this example
falls back to ordinary column layout. Empty columns keep their normal layout.
Use `~on_error` for diagnostics. Use `Lui_layout.invalidate engine` after
changing captured state that the store cannot observe. A provider can be
asked for multiple proposals. It must not mutate the store or reenter layout.

The lower-level `Lui_flex.set_custom_layout` hook works in device pixels.
Its optional plan returns content height, child margin boxes and an index callback for incompatible frames. Direct
users must validate their callbacks. Passing `None` restores normal layout.
The retained adapter translates logical dimensions to and from device
pixels and uses the planner for validation. Unbounded width, absolute
children or incompatible child bounds retain the authored layout.

## Web split divider input

The Web divider accepts mouse, pen and touch through Pointer Events. It tracks
one pointer until release or cancellation. Tests dispatching synthetic mouse
events should send `pointerdown`, `pointermove` and `pointerup` with the same
`pointerId`. The resize callback, keyboard controls and controlled collapse
behavior are unchanged.

## Host environment and full-width sizing

Widths accept the additional wire value `"100%"`. The runtime sets
`environment-enabled` on the presentation root while needed. A host must
report `EnvironmentChanged (root, width, dark)` after mounting and when
either value changes, then flush. Ignore stale reports after unsubscribe.
The new property and event are appended to preserve earlier indices.
Existing container-only views still use `FrameChanged`. Custom event
switches should forward both events. Swift callback code 27 carries
`{"width":768,"dark":true}` and the C entry point is
`lui_ocaml_environment_changed(node, width, dark)`. Android uses the
corresponding JNI bridge. Older hosts may reject the new properties.
Standalone calls to `Lui_responsive.resolve` can pass `~viewport_width`
and `~dark` to evaluate these variants without a host.

## Responsive grid identity

Grids with responsive columns, templates or direct child spans now receive
`grid-template-rows: auto` when no rows are specified. This makes the default
row explicit across breakpoints and keeps the same native layout and editors.
For example, a grid switching between one and two columns can keep a child
with a two-column span. The host clamps it at the narrower width.
Static count-only grids retain their existing behavior. The rule predicates
`Lui_responsive.affects_grid` and `affects_span` identify these cases.

## Responsive properties for plugins

Existing `container-query` strings and `Layout.at` rules keep their local
layout behavior. To resize a toolbar and hide its labels according to a
surrounding pane, mark the pane and wrap the targets in `responsive`.
Use an independently constrained width on the pane.

```ocaml
open Lui_elements

let toolbar =
  container ~name:"pane" (column [
    responsive Responsive.[
      at ~container:"pane" ~min_width:480
        [Direction `row; Gap 16; Padding 8; Wrap true]]
      (column ~gap:4 [
        responsive Responsive.[at ~max_width:479 [Show false]]
          (text ~value:"Save" []);
        input []])])
```

The same plugin view in JSON is

```json
{
  "kind": "column", "container-name": "pane",
  "children": [{
    "kind": "column", "gap": 4,
    "responsive": [
      {"container": "pane", "min-width": 480,
       "set": {"direction": "row", "gap": 16, "padding": 8, "flex-wrap": "wrap"}}
    ],
    "children": [
      {"kind": "text", "value": "Save",
       "responsive": [{"max-width": 479, "set": {"show": false}}]},
      {"kind": "input"}
    ]
  }]
}
```

The source uses the existing frame event. Hosts must dispatch it and flush
the runtime. Existing `on_frame` handlers continue to receive events.
Rules are interpreted by the updated OCaml runtime. Raw patch consumers
receive only existing properties and child moves. Older JSON renderers
ignore the new fields. The [ADR](adr/0015-responsive-native-layout.md#responsive-properties-on-descendants)
lists supported targets, range conditions and precedence.

## Responsive grids, flex sizing and container queries

[ADR 0015](adr/0015-responsive-native-layout.md) defines the layout rules.
Keep existing `grid ~columns:3` for three equal columns. To fit cards in the
space left beside a sidebar, replace viewport breakpoints with an adaptive
column template.

```ocaml
open Lui_elements
open Lui_elements.Layout

let cards children =
  grid ~gap:12 ~grid_template_columns:(Adaptive 280) children

let dashboard title summary detail =
  grid ~gap:8 ~grid_template_columns:(Tracks [Auto; Fr 2; Px 120])
    ~grid_template_rows:[Px 48; Auto]
    [grid_span ~columns:2 title; grid_span ~rows:2 summary; detail]
```

`grid_span` modifies the child directly. The grid places children in source
order, skips occupied cells and clamps column spans to the current column
count in responsive grids. The OCaml native renderer still rejects an
oversized span on legacy count-only grids. A missing span is one. Extra rows
size to content. A column template overrides `columns`. Removing it restores
the authored count.

For proportional distribution of the full row, give each child a zero
basis. To wrap at the authored sizes, set a nonzero basis and
``~flex_wrap:`wrap``. Leave the basis out for intrinsic sizing.

```ocaml
let panes left right =
  row ~flex_layout:true ~gap:8
    [column ~flex_basis:0 ~grow:1. [left];
     column ~flex_basis:0 ~grow:2. [right]]

let tools children =
  column ~container_query:[at ~width:480 Row; at ~width:720 ~height:300 Column]
    children

let results children =
  grid ~columns:1 ~container_query:[at ~width:480 (Columns 2);
                                    at ~width:800 (Columns 3)] children
```

Local queries use the container's content size in logical units. Both minima must
match, including equality. The last matching rule wins. No match restores
the original axis or grid policy. A positive threshold needs a constrained
dimension. Layout changes keep the same children. No new event, application
callback or frame subscription is required.

### Host and JSON changes

Update the host and app together before sending new properties. Older hosts
can reject a batch containing unknown properties. Existing property numbers
stay stable. JSON uses the wire names shown below.

| Property | Owner | Example |
| --- | --- | --- |
| `grid-template-columns` | grid | `"adaptive(280)"` or `"auto 2fr 120px"` |
| `grid-template-rows` | grid | `"48px auto"` |
| `grid-column-span`, `grid-row-span` | grid child | `2` |
| `flex-layout` | row, column | `true` |
| `flex-basis` | row, column, box as flex children | `0` |
| `container-query` | row, column | `"480:0:row,720:300:column"` |
| `container-query` | grid | `"480:0:2,800:0:3"` |

For example, this plugin view puts the filters above the results in a narrow
pane and beside them once the pane has 480 logical units of content width.

```json
{
  "kind": "column",
  "gap": 12,
  "container-query": "480:0:row",
  "children": [
    {"kind": "box", "width": 144, "shrink": 0, "children": [
      {"kind": "text", "value": "Filters"}
    ]},
    {"kind": "column", "grow": 1, "children": [
      {"kind": "text", "value": "Results"}
    ]}
  ]
}
```

The existing `shrink` float now reaches SwiftUI and Compose. Remove an
explicit `~shrink:0.` if it was a Web hint and native children should still
compress. The default shrink factor in flex layouts is one. `flex-layout`
opts into proportional growth without explicit basis, shrink, or wrapping.
Existing ordinary stacks retain their defaults. The JSON view also forwards
`flex-wrap` and `shrink`. Drop these fields if they were previously unused
metadata. Removal reverts each property to its omitted behavior.

### Native Escape focus fallback

Native hosts can call `Lui_window.Ui.set_escape_blurs_focus ui false`
after creating a `Ui` to keep the focused control when no interaction or
layer handles Escape. Escape still dismisses the top active layer as
before. The default is `true`, which preserves the existing focus-clearing
behavior. No call-site or wire migration is required.

### Nested popup horizontal collision

Popovers, dropdown menus, and context menus anchored to `left` or `right`
inside another popup surface now measure their side-constrained width before
collision fallback chooses a perpendicular side. When a positive horizontal
lane exists, a nested popup shrinks into that lane and remains beside its
parent instead of covering it. If the consumer's minimum width is wider than
the lane, the popup deliberately stays on the horizontal side as the
least-bad tiny-viewport placement; only a lane that cannot produce a
positive-width popup uses perpendicular fallback. Popovers anchored outside
popup surfaces, tooltips, select and combobox dropdowns keep the existing
perpendicular fallback behavior.

No call-site or wire migration is required for the placement change. Hosts
that intentionally relied on nested pickers falling below or above their
parent should review narrow viewport layouts and provide a consumer minimum
width when one is required. For example, a picker with `width: 380` and
`min-width: 128` may render at the positive side lane width down to its
128px minimum; below that minimum the horizontal placement remains
least-bad even though the consumer-imposed overflow can be wider than the
lane, but it will not switch sides merely because its unconstrained height
fits below the anchor. Web collision resolution retains perpendicular
fallback for a lane that cannot produce a positive-width popup. The native
backend has no perpendicular popup fallback; at an impossible zero-width
lane it deliberately keeps the horizontal side as the least-bad placement
rather than hiding the popup.

The same change completes the native popup overflow contract. Native
`popover`, `dropdown-menu`, and `context-menu` surfaces now default to the
Web stylesheet's `overflow: auto` behavior. A side-shrunk native popover
clips fixed-width content inside its own bounds instead of letting that
content paint back over the parent menu. Set the surface's `overflow` prop
explicitly to `visible` to opt out when a consumer intentionally needs
overflowing ink:

```ocaml
popover ~target:(Anchor { side = `right; source = Parent; align = `start;
                          offset = 4.; align_offset = 0. })
  ~style:(Lui_elements.Slot_style.make ~overflow:`visible ())
  [ content ]
```

(When patching the store directly, the same opt-out is
`SetProp (id, Overflow, StringValue "visible")`.) Nested popup surfaces are
promoted out of ancestor clip contexts, so the parent's `overflow: auto`
does not crop the child surface itself; the child surface's own overflow
clips only its content. Promoted popup surfaces are overlay content for
scroll accounting: neither their boxes nor their descendants enlarge an
ancestor's scrollable content extent, while ordinary in-flow overflow still
does. The native paint regression test covers that split clip behavior,
window tests cover the scroll-extent split, and layout tests cover the
positive-width side lane at scale 1 and scale 2.

### Adaptive grids

Existing `grid ~columns:n` calls keep their fixed count. Use
`adaptive_grid ~min_column_width:240 ~gap:6 cards` to fit as many equal tracks
as the grid's own inner width permits. Optional `max_columns` caps the count.
Use a bounded parent width. An unbounded or narrow grid uses one shrinking
track. The final row keeps the same track widths as earlier rows.

The helper generates `grid-template-columns: adaptive(240)` in this example.
Adding `~max_columns:3` emits a local `container-query` of `732:0:3`.
The host applies both during layout without a frame callback. A change of
minimum, gap or cap can reuse the same key. Keep existing fixed grids for
older hosts that do not recognize these properties.

Minimum width is 1 to 1,000,000, gap is 0 to 1,000,000 and padding is
nonnegative. A cap is 1 to 1024 and its threshold including gaps must fit
within 1,000,000 logical units. Invalid configurations raise `Invalid_argument`.

### Explicit native webview focus

After submitting a web address, transfer focus once the view is visible.
For a native overlay, clear the field only when the backend accepts the
request. For a composited Wayland view, the host owns input routing.

```ocaml
if Lui_webview.is_composited view then begin
  clear_address_focus ();
  set_keyboard_target (Some view);
  Lui_webview.set_focus view true
end else if Lui_webview.move_focus view `Page then
  clear_address_focus ()
```

Use ``Lui_webview.move_focus view `Host`` to leave a native overlay.
For composited views, `move_focus` returns false. Forward key events to
the selected target with `Lui_webview.dispatch_sdl_event`. On blur, clear
the target and call `Lui_webview.set_focus view false`. Existing callers of
`set_focus` keep their behavior. No wire or navigation events change.

### Native submenu rows

A labeled menu trigger directly inside a dropdown menu, context menu,
or popover with the menu role now uses menu item spacing, a leading icon
if supplied, and a trailing chevron. Its background highlights on hover,
keyboard focus or while its submenu is open. Top-level and icon-only triggers keep their button
appearance. Existing calls compile unchanged. For example, an Align
submenu can keep its `~text:"Align"` and omit any manually drawn arrow.
No event or wire changes are required.

### Container width and reactive column properties

```ocaml
open Lui_elements

let day contents =
  width_container (fun width ->
    let item child =
      column ~padding_horizontal:(reactive (fun w -> if w <= 160 then 5 else 10) width)
        [child]
    in
    column (List.map item contents))
```

The parent must supply a bounded width independent of the child's preferred
size. Each mount owns its width signal. It starts at zero and only updates
on hosts reporting `FrameChanged`, in whole logical pixels.
Use reactive `width` on a child column for a bounded proportional rail,
for example `~width:(reactive (fun w -> Int.max 172 (Int.min 232 (w * 16 / 100))) width)`.
Do not bind the measuring container's own width to its measurement.

### Native layout audit

Native tests can call `Lui_layout.audit` after `sync`. Existing callers need
no changes. Only the explicit call walks the layout. Pass the visible frame
in device pixels, even when `content_extent` has grown to fit the children.

```ocaml
let check_layout store measure =
  let layout = Lui_layout.create () in
  let width = 800. and height = 600. in
  Lui_layout.sync ~width ~height ~measure layout store;
  Lui_layout.audit ~width ~height layout store
  |> List.iter (function
    | Lui_layout.Trapped_scroller { path; axis; content_extent; _ } ->
      let ids = String.concat "/" (List.map string_of_int path) in
      let direction = match axis with X -> "horizontal" | Y -> "vertical" in
      failwith (Printf.sprintf "%s has %.0f px of trapped %s content"
        ids content_extent direction)
    | Lui_layout.Crowded_text { container; _ } ->
      failwith (Printf.sprintf "Check text padding in node %d" container))
```

When a scroll viewport grows to the full size of its content, its scroll
range drops to zero. Inspect `constraint_by` and `clip` to find the frame or
ancestor that cuts off the content. Bound the viewport along the reported
axis. `Crowded_text` flags a text content box that crosses a rounded corner.
The check uses layout geometry and cannot determine which glyph pixels paint.

### Terminal backend (opt-in)

Add `lui.tui` to the host executable's libraries. No view, schema, wire
or existing backend changes are required. For the same model and view:

```ocaml
let terminal = Lui_tui.create ~cols:80 ~rows:24 () in
let app = Lui_app.create (Lui_tui.backend terminal) model update view in
Fun.protect ~finally:(fun () -> ignore (Lui_app.dispose app))
  (fun () -> Lui_tui.run terminal app)
```

Run `dune exec platform/native/lui_tui/demo/todos.exe` in a UTF-8 POSIX
terminal to try the existing Todos example. The generic profile receives
standard patch batches. Rows flow inline, columns stack, and text wraps
by grapheme in terminal cells. Other containers fall back to document
order. This is not a pixel layout: no graphics, pointer input, native
extensions, overlay positioning or virtual row requests.

The first enabled control (or autofocus target) receives focus. Tab,
Shift+Tab and Up/Down traverse controls, Escape releases focus, Page Up/Down
scroll, Enter/Space press or toggle. Editors consume text and bracketed
paste, dispatch TextChanged, and submit on Enter (textarea inserts a
newline unless configured otherwise). Textarea tabs are preserved in the
model and displayed as one space. Left/Right, Home/End and deletion
use grapheme boundaries, not byte-sized steps. Ctrl+C exits. Pass
`~on_key:(function Lui_tui.Ctrl 's' -> save (); true | _ -> false)` to
override defaults. Return false to let the host process the key.
In editable comboboxes Down opens the picker if wired; Enter submits
or falls back to pressing the picker.
Enter or Space dispatches Change on radios with an on_change handler.
Tree rows toggle Expanded; accordions and drawers toggle Selected.
Collapsed accordion contents are skipped during traversal. An accordion
without either selected or on_toggle displays its contents as static text.
For headless use, start and flush the app, then use `Lui_tui.handle`,
`Lui_tui.resize` and `Lui_tui.snapshot` instead of `run`.
Use `Lui_tui.clip ~cols:3 "A中B"` to keep a label on one line. It returns
`"A中"` without splitting a grapheme or adding an ellipsis.

### Opaque sRGB mixing

`Lui_tokens.mix_srgb ~first:0.13 0x2563eb 0xffffff` mixes two resolved
opaque sRGB colors. Derive it from local palette state when the palette
changes. Token lookup stays with the application or renderer.
On Melange, positive `hex` tokens now retain their RGB value instead of
being clamped to black by an overflowing unsigned upper bound.

### Native minimum natural line height

`Lui_text.with_minimum_natural_line_height`,
`Lui_text_pango.with_minimum_natural_line_height`, and
`Lui_text_dwrite.with_minimum_natural_line_height` restack an existing
layout after symmetrically raising short lines to a minimum natural
height. Horizontal shaping and caret units are preserved, so hosts can
adjust title/editor line metrics without rebuilding caret units. Existing
callers compile unchanged; no migration is required unless a host wants
to replace a manual line-metrics adjustment with this helper.

### Native paint-only text caret units

`Lui_text.layout`, `Lui_text_pango.layout`, and
`Lui_text_dwrite.layout` — together with their `layout_spans`,
`layout_of_lines`, cache builder variants, and `Cache.measure` — now
accept optional `~caret_units:false` for static paint/measurement
layouts. The default `true` preserves the existing editing behavior.
Opting out keeps empty caret-unit arrays and no grapheme table,
reducing long-layout allocation and retained memory by more than half
in the Pango regression. Width, height, lines, glyph runs, and paint
behavior are unchanged.

Use the flag only when the host never calls caret, hit-testing,
selection, or caret-movement operations for that layout. Those operations
fail fast with `Invalid_argument` for a paint-only layout, so callers
cannot silently use approximate positions. Pass `~caret_units:true` (or
omit the option) for editable and selectable text. It is a programmer
error to combine explicit `~breaks` with `~caret_units:false`. Cache keys
include the flag, so a node that becomes editable shapes a separate
editing-capable entry instead of reusing the paint-only one.

### Native text layout cache memory budget

`Lui_text.Cache.create`, `Lui_text_pango.Cache.create`, and
`Lui_text_dwrite.Cache.create` now accept optional `~max_total_bytes`.
The cache remains entry-count bounded, and live entries are also bounded
to 64 KiB of source-text bytes by default. `~max_bytes` still excludes
individual oversized paragraphs. Hosts that need a larger shaped-text
working set can pass an explicit aggregate budget, for example
`Cache.create ~max_total_bytes:(256 * 1024) 384`. Set a small positive
budget only when rare layouts are acceptable, because every miss shapes
again. Existing callers compile unchanged but cold large-caption caches
are evicted sooner; no wire or persistence migration is required.

### Native text layout cache reachable-memory budget

`Lui_text.Cache.create`, `Lui_text_pango.Cache.create`, and
`Lui_text_dwrite.Cache.create` now accept optional
`~max_total_layout_bytes`. When present, this supersedes
`~max_total_bytes` and evicts by the measured reachable byte cost of each
retained layout and cache key instead of using source-text length as the
aggregate proxy. In that mode `~max_bytes` no longer excludes individual
oversized source strings, because a large layout can be retained safely
when its measured cost fits the aggregate memory budget. Callers that use
only the legacy source-length budgets keep the previous `~max_bytes`
admission behavior. Existing callers compile unchanged. Hosts retaining long or hostile text
should pass an explicit layout-memory budget, for example
`Cache.create ~max_total_layout_bytes:(64 * 1024 * 1024) 512`, accepting
more cache misses once that memory budget is full.

### Native scrollbar thickness

`Lui_paint.hooks.scrollbar_width` selects thumb thickness in logical pixels
by scroll node ID. Hosts using `default_hooks` still paint 6 px thumbs.
For complete hook records, add `scrollbar_width = (fun _ -> 6.)`.
For hover expansion, use e.g. `(fun id -> if Some id = !hover then 12. else 6.)`
and invalidate paint on the old and new nodes. The outer margin and scroll
travel do not change. Hosts still own visibility and pointer hit testing.

### DirectWrite glyph blending

`Lui_text_dwrite.rendering_params ()` exposes system gamma and grayscale
and ClearType contrast before font registration. Pass gamma through
`Lui_scene.gamma_ratios` and copy the two contrast fields into scene text
parameters. Keep the host's existing policy on `None`. No change is needed
for direct coverage. Hosts using gamma correction now get the full color
coefficients and corrected gamma 2.0 row, so non-black ink may change.

### Native horizontal scrollbars

Native `scroll_of` metrics now follow the scroll container's orientation.
For ``scroll ~orientation:`horizontal``, custom hosts should return the X
offset divided by the X range and the viewport width divided by the content
width. Return `None` for zero range. The thumb paints along the bottom.
Vertical and unspecified orientations still use Y metrics and the right edge.

### Native Cocoa Control text-editing keys

`Lui_window.Ui.set_cocoa_text_keys` opts a native window host into macOS
Cocoa text editing. When enabled, editable text interprets Control chords
through the shared `Lui_text_editing` command mapping — Ctrl+A/E move to
paragraph boundaries, Ctrl+B/F/N/P move the caret, Ctrl+H/D delete,
Ctrl+K kills to the paragraph end, Ctrl+Y yanks, Ctrl+T transposes, and
the other standard Cocoa control editing forms have editing rather than
accelerator behavior. Command is then the only primary accelerator
modifier. Hosts on Linux and Windows should keep the default `false`;
macOS hosts that create a `Ui` directly should enable it.

`Lui_text_input.key` and its internal `edit_key` now take the required
`~cocoa` argument so the state machine knows which interpretation to use.
Hosts normally do not call these functions directly; if one does, pass
the same value given to `set_cocoa_text_keys` (or `false` to preserve the
previous non-Cocoa behavior). `Lui_text_editing.cocoa_command` now requires
`~shift`; pass the chord's Shift state. Shifted movement extends
the selection, while shifted non-movement chords are not Cocoa bindings
and remain available to application shortcuts.

Web text controls are DOM controls, so the browser already supplies their
Cocoa Control editing behavior. The web backend now uses Command rather
than Control as the submit accelerator on macOS; this keeps Ctrl+Return in
a `textarea` on the platform line-break path instead of submitting.
Command+Return still submits, and single-line fields retain their existing
Ctrl+Return submit behavior, matching the native Cocoa-mode state machine.

Ctrl+K/Ctrl+Y use a per-field kill buffer rather than the system-wide
Cocoa kill ring. Ctrl+Backspace currently removes the previous Unicode
scalar as a whole; canonical decomposition of a precomposed character is
not yet implemented. Ctrl+L centers the caret in the nearest scrollable
ancestor when one is present. Page-wise movement is approximate when a
custom control does not expose viewport geometry to the text engine.
Ctrl+O and Ctrl+Return insert line breaks only in `textarea` controls;
in single-line fields Ctrl+O is inert and Ctrl+Return keeps the field's
submit behavior. Word movement and word deletion treat Unicode space
separators such as U+00A0 as separators rather than word bytes. Hosts
opting into Cocoa mode must translate Control and Command letter chords
through the active keyboard layout before constructing input events.
With SDL, use the modifier-aware keycode for Command chords and the
unmodified layout keycode for Control chords; positional scancodes alone
cannot represent Dvorak or AZERTY letters. Modifier-aware translation is
required for Dvorak-QWERTY Command, while Control chords must not let
Option replace the letter Cocoa needs.

### JSON escape handling across runtimes

The bridge and paint decoders now read "\u4e2d\ud83d\ude00" as "中😀"
on both native and Web. Send ordinary JSON and remove any client-side
UTF-8 repair step for escaped text on Web. Both decoders reject isolated
low surrogate escapes. Send a complete pair such as "\ud83d\ude00"
for an emoji.


### Frame reporting corrections across backends

Five frame-reporting defects are fixed together; no client code changes,
but two behavior corrections are observable:

- `frame-enabled` is now admitted on restrictive kinds (`toolbar`, `kbd`,
  `menu-trigger`, …), matching the `FrameChanged` event admission —
  mounting `on_frame` there no longer raises. Applications that
  defensively avoided those kinds can now use them.
- Apple `frameChanged` events serialize with event code **26** instead of
  22, which collided with `focusWithinChanged`. Hosts decoding the C
  bridge numerically must read 26 for frames; anything decoded as a focus
  update on 22 was never a frame.

Backend corrections with no contract impact: native re-emits nodes when
their layout animation completes (pixels now match hit targets), Android
modal surfaces report frames, and web re-measures after FLIP animations
settle and re-establishes reporting across `as` retagging.

### Web re-captures pointers whose capture breaks mid-gesture on reorders

A move patch disconnects and reinserts DOM nodes inside one synchronous
batch, and browsers drop pointer capture on the disconnection even though
the pointer never lifted. `PointerCapture` elements now re-capture the
still-active pointer one microtask after the loss instead of emitting
`PointerCancel`, so drags survive their target element being reordered
mid-gesture. `PointerCancel` still fires when the pointer itself is gone
or the element stays disconnected. Applications that relied on cancel to
end a reorder-drag should instead treat cancel as strictly user-facing
interruption.

### Web honors the `layout` transition segment with FLIP playback

The web backend now implements the ADR 0008 layout animation contract the
native host already honored: an element whose `transition` prop names the
`layout` segment (`~transition:"layout 180ms ease-out"`) animates layout
translations — position changes with unchanged size — instead of snapping.
When a patch batch inserts, removes, moves or detaches children, eligible
elements are measured before and after the ops land, and position deltas
play back to zero through the Web Animations API with the declared duration
and easing. DOM transforms compose down the tree, so each element animates
only the delta not already carried by its nearest animated ancestor.

Applications that already declared the segment for native need no changes —
the same declaration now animates on web. Web-only applications can adopt it
by adding the segment to any element's `transition`; browsers ignore the
segment as a CSS property either way. Translations only: insert/remove
enter-exit and size interpolation remain unanimated on both backends.


### Pointer modifier bitmask gains bit 16 for alt

`pointer_detail.modifiers` (and the `PressModifiers` /
`ToggleChangedDetail` payloads) now carry the alt/option key as bit 16
(1=ctrl, 2=shift, 4=meta, 8=secondary button, 16=alt). The SDL/native
input layer already tracked alt internally; it was simply never encoded
onto the wire. Readers that masked the modifier bits are unaffected —
bit 16 was always zero before, so existing bit tests keep their meaning.
Applications wanting alt-click gestures can now test `modifiers land 16`.
The Apple, Android and web backends emit their platform alt state through
the same bit when they populate modifier details.

### Native switch motion

The retained native renderer now moves a switch thumb and blends its track
over 150 ms when a mounted switch changes checked state. Input events and
the stored boolean remain immediate. Initial mount and reduced motion
show the final state immediately. Reversing a switch continues from its
current position.

Existing switches need no changes. To customize the timing, set
`~transition:"transform 180ms ease-out"` on `Lui_elements.switch_`.
Use `~transition:"transform 0ms"` for the previous instant behavior.
An explicit background-color transition controls track color independently.

||||||| 609e19b0
### Reactive button accessibility labels

`Lui_elements.button`, `icon_button`, and `toggle_button` now accept optional
`~label_signal` arguments. The signal updates the existing `accessibility-label`
wire property after mount, matching localized or state-dependent assistive labels.
The static `~label` argument remains the initial/fallback value and is still
required for `icon_button`; an empty signal value falls back to that static label
so an icon-only control cannot lose its accessible name. No wire or host migration
is required.

### Drawer dismissal accessibility

`Lui_elements.drawer` now accepts optional `~accessibility_label` and
`~accessibility_label_signal` in addition to its visible/title `~label`. Apple
overlay drawers use that label, plus the drawer's existing
`accessibility-identifier`, for their built-in dismissal affordance; when they
are absent the host keeps the previous "Close sidebar" label and
`button.sidebar.dismiss` identifier. The existing `accessibility-label` wire
property is therefore now written by the public drawer constructor. This is
additive: existing drawers need no migration.

Stationary Apple drawers also match their reference interaction accessibility
more closely: covered main content is hidden from accessibility, the panel and
footer become accessible only once the opening transition is effectively
complete, Escape invokes dismissal, and open/close haptics use selection
feedback. These host behavior corrections require no source or wire migration.

### Spinner accessibility labels

`Lui_elements.spinner` accepts optional `~label` and `~label_signal` values.
They map to the existing `accessibility-label` wire property, which is now
admitted for spinner nodes. Apple and Android expose the label as the native
progress indicator's accessible name; Web already forwards admitted
accessibility labels through its generic attribute pipeline.

This is additive: existing spinners need no migration. Use a label when the
spinner represents a distinct operation whose visible state does not already
provide an accessible name.

### Accessibility hints for buttons and list rows

`button`, `icon_button`, `toggle_button`, `list_item`, and their toolbar,
list-section, tree, and JSON-view forms accept an optional static
`accessibility_hint`. The hint is carried by the new `accessibility-hint` wire
property. Apple exposes it through the native control's accessibility hint,
including navigation-form toolbar actions, and Web renders it as
`aria-description`. Android retains the hint but currently has no exact
Compose accessibility-hint channel.

On Apple, a pressable list row without nested interactive controls now combines
its child accessibility content into one row-level accessibility element. This
keeps the row label, hint, identifier, and activation together instead of
exposing each text or icon child as an independent control. Rows containing
nested interactive controls retain those controls as separate accessibility
elements.

Extension components are interactive by default, preserving the existing
conservative hit-testing behavior. A purely presentational extension can opt
out with `Lui_extension.component_with_interactive ~interactive:false` and
`isInteractive: false` in its Apple registration; it is then treated as
ordinary row content for this calculation. The default does not change
extension fingerprints. Noninteractive fingerprints carry an explicit marker,
so update the runtime schema and host registration together.

This is additive: existing controls need no migration. Use hints only for
action results that are not already clear from the control's accessible name.

### Plain text input hit width

Plain Apple text inputs now expand horizontally to the width allocated by the
LUI layout instead of hit-testing only their intrinsic text width. On macOS,
plain inputs inside native form rows use a borderless AppKit field so clicks
across the exposed input frame focus the control and place the caret at the
same end-of-text position as native form-row editing. The wire contract and
source API are unchanged; no migration is required.

### macOS headerless grouped-section spacing

On macOS, explicit headerless ``list_section`` groups in an inset-grouped list
now reserve the same 27-point inter-group separation as macCatalyst grouped
lists instead of drawing adjacent cards with no gap. A headerless first group
also reserves the platform's 19-point top separation through the scroll safe
area rather than a spacer row, because macOS clamps spacer rows to its minimum
row height and would push the first card several points too far down. This is
a visual default correction; no source or wire migration is required.

### Native list-row switch width

Direct `switch` children of Apple native list rows now stretch across the
row's allocated width, matching a SwiftUI `Toggle` used as row content: the
label remains leading and the native switch control moves to the trailing
edge. macOS grouped section headers also use the macCatalyst 31.57 pt row
height without an extra leading or vertical offset. These are rendering
corrections; the wire contract and source API are unchanged.

### macOS navigation-form back-action metrics

On macOS, navigation-form actions marked with the existing
`navigation-back-action` style class now use the circular 33.88-point capsule,
native leading placement, and a heavier chevron matching macCatalyst navigation
back controls. The circular capsule also preserves the semantic `surface`
color behind the liquid glass so the control remains anchored to the sheet's
visual surface instead of turning into an untinted disk. Textual capsule
actions are unchanged. This is a rendering correction; the wire contract and
source API are unchanged.

### Explicit Apple accessibility identifiers

On Apple platforms, `accessibility-identifier` is now the only source of the
native accessibility identifier. `accessibility-label` remains the assistive
technology label, but it is no longer copied into the identifier of buttons or
other accessible containers. Native accessibility structure and labels are
unchanged.

Applications that locate controls through the former label-as-identifier
fallback should set an explicit stable identifier instead:

```ocaml
button ~label:"Refresh" ~accessibility_identifier:"button.refresh" ...
```

### Apple navigation entry titles

`Lui.Navigation.navigation_stack` accepts optional `~root_title` and
`~destination_title` callbacks, plus signal variants for reactive updates. On
iOS these values become inline native navigation titles for the corresponding
entries. Inside a macOS
navigation-form sheet, the sheet header owns the active destination title and
the extension switches pages directly without a second inner navigation bar;
outside that presentation macOS keeps the existing navigation-stack chrome.
The macOS automatic back action also uses the semantic accent color and keeps
the semantic `surface` color behind its circular liquid-glass capsule, matching
the themed native navigation control. Both title callbacks are optional and the
wire schema gains an optional `title` property on `navigation-page`; existing
navigation stacks need no migration.

### Borderless Apple menu triggers

Apple `menu`/`menu-trigger` nodes recognize the `borderless` style-class
token. Simple single-level menus with a selected item on macOS use a borderless
`NSPopUpButton`, matching compact form pickers whose trailing value and up/down
indicator sit directly in the row rather than inside a filled capsule. Menus
without a selected item keep the original trigger text instead of inventing a
selection. Other platforms and
menus containing disabled, nested, empty, or non-item children use the
platform borderless-button menu chrome. Native menu actions are unchanged;
applications need no migration unless they opt into the new token.

### List row accessibility values

`Lui_elements.list_item` now exposes `~label` for the existing accessibility-label
contract and adds `~accessibility_value` (wire property `accessibility-value`).
Both are strings and may be static or reactive. The value is valid only on `list-item` rows.

Apple applies the label, value and explicit identifier to the row's primary
action when the row is a single pressable row, so assistive technologies see one
action element instead of an outer group plus a nested button. Rows containing
interactive children retain their composite accessibility structure. Android maps
the value to `stateDescription`; the Web backend exposes it as `aria-description`;
the native semantic model exposes it as the row's text value.

Applications that depended on descendants of a single-action row being separately
discoverable should make those rows composite by using real interactive children,
or move the required accessibility metadata onto the row itself.

```ocaml
list_item ~label:"Reduo account" ~accessibility_value:"artifacttest"
  ~on_press:open_account [ account_row_content ]
```

### Explicit Apple accessibility identifiers

On Apple platforms, `accessibility-identifier` is now the only source of the
native accessibility identifier. `accessibility-label` remains the assistive
technology label, but it is no longer copied into the identifier of buttons or
other accessible containers. Native accessibility structure and labels are
unchanged.

Applications that locate controls through the former label-as-identifier
fallback should set an explicit stable identifier instead:

```ocaml
button ~label:"Refresh" ~accessibility_identifier:"button.refresh" ...
```

### Transcript layout spacing

`Lui_ai.Transcript.transcript` now accepts optional `~row_gap`,
`~row_padding_vertical`, and `~content_padding_vertical` values. Their defaults
remain `12`, `4`, and `0`, so existing transcripts keep the current layout.
Applications matching a platform transcript can now supply its exact row pitch
and scroll-container padding without replacing the keyed transcript implementation:

```ocaml
Lui_ai.Transcript.transcript
  ~row_gap:5 ~row_padding_vertical:0 ~content_padding_vertical:14
  ~messages ()
```

The values are layout-only integers, apply to both `list` and `virtual-list`
viewports, and do not change item keys, grouping, scrolling, or wire events.

On Apple, end-pinned `list` surfaces now consume their padding inside the
scrollable content instead of insetting the scroll viewport, matching SwiftUI
`ScrollView`/`LazyVStack` content-padding semantics. The initial layout is
unchanged; the difference is visible only while scrolling: rows can now travel
through the padding region instead of being clipped at the inset viewport edge.
Non-end-pinned and grouped `list` surfaces keep the viewport behavior because
SwiftUI `List` cannot consume padding inside its scroll content.

### Apple auxiliary children leave flow layout

Apple flow containers now consistently exclude auxiliary children such as
`context-menu`, `swipe-actions`, section header/footer slots, and tooltips from
layout spacing. These children still attach their behavior to the host, but they
no longer create a zero-sized flow slot that contributes row or column gaps.
Applications that accidentally depended on that extra spacing should express it
with an explicit spacer instead.

### macOS inset-grouped list geometry

On macOS, ``list ~style:`inset_grouped`` now reproduces the macCatalyst grouped-list
surface instead of using the platform's full-width inset rows: sections are inset
16 points, rows form one continuous card with continuous outer corners, default row
content uses 16-point horizontal and 12-point vertical insets, and row separators
are inset from the text edge. Native list rows use the ``list_item`` renderer even
when the child has no entry in the parent's layout metadata, so explicit item sizing
and press behavior are not routed through the generic container surface. Primary-action
rows also fill their allocated row bounds before installing their hit shape, so taps in
the row's vertical padding activate the row instead of only its text-height content.
Primary-action rows additionally route the horizontal row chrome through a transient
native selection, so taps in the leading and trailing system insets activate the row
without exposing persistent selection state. Section headers are rendered as regular
scrolling rows rather than macOS pinned section chrome, matching the macCatalyst
behavior. Explicit row padding and explicit row background colors still take precedence.
This is a visual and hit-target correction; no source or wire migration is required.

### macOS navigation-form sheet chrome

On macOS, fixed-size ``navigation-form navigation-inline-title`` sheets now use an
inline header inside the sheet instead of relying on macOS toolbar placements.
Cancellation and confirmation actions remain native rounded capsule buttons at the
leading and trailing edges, while the navigation title stays centered. Their events,
schema, and wire contract are unchanged; this is a visual and hit-target correction.
No source or wire migration is required.

### Native switch motion

The retained native renderer now moves a switch thumb and blends its track
over 150 ms when a mounted switch changes checked state. Input events and
the stored boolean remain immediate. Initial mount and reduced motion
show the final state immediately. Reversing a switch continues from its
current position.

Existing switches need no changes. To customize the timing, set
`~transition:"transform 180ms ease-out"` on `Lui_elements.switch_`.
Use `~transition:"transform 0ms"` for the previous instant behavior.
An explicit background-color transition controls track color independently.

### Refreshable lists

`Lui_elements.list` accepts optional `~on_refresh:(unit -> unit)` together
with `~refresh_completion` or `~refresh_completion_signal`. On Apple platforms
this attaches SwiftUI's native pull-to-refresh control to scrollable lists.
Pulling emits the list's existing `Change` event, and the control remains
visible until the nonnegative integer completion token changes. Increment the
token only after refresh work finishes, whether it succeeded or failed.

This is additive: existing lists need no migration. The new wire property is
`refresh-completion`; `change-enabled` is now admitted on ordinary `list`
nodes for this interaction. Web, Android, and virtual-list hosts currently do
not implement the gesture and do not emit the event, so applications must
treat pull-to-refresh as a progressive enhancement rather than the only way
to reload content.

### Scroll phase edge ordering

On Apple platforms, a scroll-phase transition now emits the geometric
`scrollEdges` state measured from that transition's `ScrollGeometry` immediately
before the `scrollPhase` event. Consumers that restore tail following on `idle`
therefore observe edge state belonging to the same scroll position instead of a
stale measurement from earlier in the gesture. The event names and payload
shapes are unchanged; backends without scroll geometry support are unchanged.

### Apple cyan color token

The Apple backend resolves the color token `cyan` to SwiftUI's native
`Color.cyan`. Applications that already use the token now render the native
dynamic cyan color instead of a transparent unresolved color. Applications
that need a fixed RGB value can continue to supply an explicit hex color; no
source migration is required.

### Agent session evidence and replay

`Lui_agent` protocol version 2 is additive for existing requests. It adds
`clock`, `journal`, `why`, `evidence`, `checkpoint`, and `replay` operations
for deterministic session control, input provenance, batch evidence, and
shadow replay verification. `hello`'s `ops` are target capabilities: targets
without a certified replay shadow omit `replay`. `evidence` names the latest
batch through `status`, `batchGeneration` and `operationCount`, while `flushStatus`,
`flushGeneration` and `flushOperationCount` describe the latest flush attempt.
Existing version-1 clients need no migration; clients using the new operations
should check `hello`'s `version` and `ops`. Clock `advance` rejects a negative
or non-finite `ms` as a protocol error instead of raising out of the request
handler.

`Lui_app.create_replayable` and `Lui_app.create_replayable_with_extensions`
are new additive constructors. Use them only when the initial model, reducer
and view closure can be re-run without mutating or depending on external
mutable state, hidden process state, wall-clock time, or host navigation.
`Lui_app.spawn` is a new additive API that creates a fresh independent copy of
such a certified non-reloadable reducer application against a supplied backend.
Uncertified and reloadable applications return `None`.
`Lui_agent.target` also gained session-state fields; construct targets with
`Lui_agent.app_target` rather than filling the record directly.
`Lui_clock.settle_with_step` is a new additive function for callers that
publish timer effects between deadlines. `Lui_clock.settle` keeps its existing
calling convention; existing callers are unchanged.

### Semantic node-kind contract

`schema/components.json` now requires a `semantics` object for every standard
node kind and the generated wire schema exposes additive semantic tables:
`Lui_wire_schema.node_semantics` in OCaml, `LUINodeKind.semantics` in Swift,
and `LuiNodeKind.semantics` in Kotlin. Existing applications need no migration.
Backend and tooling authors should use these tables for new accessibility,
focus, text-input, scrolling, and layout-only decisions instead of maintaining
a second hand-written node classification. Host rendering behavior is
unchanged in this first slice.

### Typed asynchronous completion door

`Lui_capability` is a new additive core module for subsystems that start work
which completes asynchronously. The door mints capabilities carrying session,
generation, owner, class, ordering, sequence and ticket identity; completions
must be admitted through `Lui_capability.deliver` before touching application
state. Existing applications need no migration. Subsystems adopting the door
should mint before starting work, cancel on owner disposal, retire owners when
their incarnation ends, and treat every refusal as terminal for that
completion.

### Idle tiled renderer staging

A host that keeps its own copies of presented tiles can call
`Lui_raster.Tile_renderer.trim renderer` after input and rendering settle.
The renderer releases background workers and their scratch images while
preserving damage history. Resume with the same renderer and `render`
call. Continue to use `release` when discarding the renderer.

Tiles now use 32 framebuffer rows. Size presentation buffers using
`Lui_raster.Tile_renderer.band_height` and the rectangle passed to `emit`.

## Discard an idle native layout mirror

An idle native host can call `Lui_layout.discard_mirror layout` before a
heap collection. The host can keep presenting and hit-testing the resolved
layout until its next `Lui_layout.sync` rebuilds the flex tree. Existing
layout integrations continue to use the same synchronization contract.

### Scroll phase events

`Lui_elements.list` and `Lui_elements.virtual_list` accept optional
`~on_scroll_phase:(string -> unit)`. On Apple platforms running iOS 18 or
macOS 15 and later, the host reports SwiftUI scroll phases as `idle`,
`tracking`, `interacting`, `decelerating`, or `animating`. Earlier Apple OS
versions and backends that do not yet expose phase transitions simply do not
emit the event, so applications must keep geometric edge handling as the
baseline behavior.

`Lui_ai.Transcript` uses these events to match native chat tail following:
`interacting` and `decelerating` unpin immediately, while returning to the
bottom during a gesture does not restore following until the scroll becomes
`idle`. Sending a message or pressing Jump to latest can still explicitly
re-pin during a gesture. Applications using the transcript need no source
migration; applications with their own tail-follow logic can register the new
callback on list containers.

The legacy Apple bridge event-callback numbering is also corrected:
`scrollEdges` now uses event kind 24 instead of colliding with
`selectionChanged` on kind 23, and `scrollPhase` uses kind 25. Hosts that
call the dedicated exported functions are unaffected. Hosts that consume the
legacy numeric callback must dispatch kind 24 by its `atStart`/`atEnd` payload
and kind 25 as a phase string.

### Configurable scroll edge thresholds

`Lui_elements.list` and `Lui_elements.virtual_list` accept optional
`~scroll_start_threshold` and `~scroll_end_threshold` floating-point logical
pixel arguments. When `~track_visible_range:true` is enabled, Apple geometric
edge tracking uses these distances to decide the `ScrollEdges` event:
`at_start` is true while the visible content start is within the start
threshold, and `at_end` is true while the visible content end is within the
end threshold. Apple `ScrollGeometry.visibleRect` includes bottom content
insets created by pinned safe-area chrome, so the end distance subtracts that
bottom inset before comparing against the threshold; this matches SwiftUI chat
transcripts whose composer overlays the scroll view. Omitting both properties
preserves the previous one-point
edge behavior. Supplying a start threshold also makes transcript history
paging use that geometric start edge instead of the legacy first-visible-row
approximation; omitting it preserves that fallback for backends without edge
tracking. Other backends parse-accept the properties while their edge tracking
implementations catch up.

`Lui_ai.Transcript.transcript` forwards the same optional arguments. This
lets a transcript use a larger top threshold for history paging without
changing bottom-follow distance semantics:

```ocaml
Lui_ai.Transcript.transcript
  ~viewport:Lui_ai.Transcript.Anchored_list
  ~scroll_start_threshold:200.0
  ~scroll_end_threshold:16.0
  ~messages:items
  ~on_reach_top:load_older
  ()
```

Applications that omit the new arguments need no migration; exact-edge
reporting and row visible-range events are unchanged.

### End-pinned transcript scrolling

`Lui_elements.list` and `Lui_elements.virtual_list` accept optional
`~scroll_end_pin:bool`. End pinning is the persistent tail-follow surface
contract, distinct from `~scroll_anchor`, which describes where one scroll
request places its target. On Apple, an end-pinned list keeps the scrolling
`LazyVStack` chat surface even while a history restoration request temporarily
uses a top target anchor. Existing lists that only use
`scroll-anchor="bottom"` keep the previous compatibility behavior, but new
tail-follow surfaces should prefer the explicit pin:

```ocaml
list
  ~track_visible_range:true
  ~scroll_end_pin:true
  ~scroll_target_signal:target
  ~scroll_anchor_signal:anchor
  ~scroll_token_signal:token
  rows
```

`Lui_ai.Transcript` now sets this contract for anchored transcripts. A
newly appended user item also re-pins the transcript and follows the tail, even when an assistant placeholder is appended behind it,
matching the local-send behavior of chat applications; assistant/appended
stream rows still do not move an unpinned viewport. On Apple platforms running
iOS 18 or macOS 15 and later, end-pinned tail requests use native
`ScrollPosition` alignment so the tail remains above safe-area composer
chrome; older Apple versions keep the previous `ScrollViewProxy` path.
Applications need no source migration.

Apple visible-range reporting for tracked lists now uses geometric row/frame
intersection with the viewport rather than treating realized lazily buffered
rows as visible. `VisibleRange` therefore more accurately names the rows a
user can see, especially while `LazyVStack` keeps offscreen rows realized.
Applications need no migration.

### Controlled Apple textarea selections

`Lui_elements.textarea` accepts optional `~selection_anchor` and
`~selection_head` integer arguments, with matching reactive signals. The
values use the same UTF-8 byte offsets reported by `on_selection_change`.
Both properties must be present to control the native selection; equal values
place the caret, while different values select that document-order range.
SwiftUI does not expose selection direction, so the visual range cannot
preserve which end was the user's active end. Offsets that do not fall on a
native text boundary are ignored rather than clamped into a different
position.

On Apple platforms this control is implemented for `textarea` on macOS 15 and
iOS 18 or later. Use it when replacing text around a caret or mention so the
host does not keep the pre-replacement insertion point:

```ocaml
textarea
  ~text_signal:draft
  ~selection_anchor_signal:caret
  ~selection_head_signal:caret
  ~on_selection_change:(fun selection -> dispatch (Caret selection))
  []
```

Applications that do not pass the new properties need no migration; selection
reporting and ordinary user editing are unchanged.

### Apple button accessibility ownership

Apple `button` and `toggle-button` nodes now apply `accessibility-label`,
`accessibility-hint`, and `accessibility-identifier` directly to the native
control instead of to an outer accessibility container. Navigation-form sheet
actions extracted into the native toolbar follow the same ownership rule.
Visual label children are hidden as separate accessibility elements, so
assistive technologies and UI automation see one pressable button with the
declared identifier and label. Applications need no migration; identifiers
that previously resolved to a non-pressable container now resolve to the
button control itself.

### Whole-number extension float event values

Extension event fields declared with `FloatScalar` now accept wire integer
values that represent whole numbers. Native JSON decoders commonly decode a
whole numeric value such as `1` as an integer even when the schema declares a
float; the runtime normalizes those values to `FloatValue` before validating
or dispatching the event. For example, a wire payload `{"ratio":1}` for a
required `FloatScalar` field is delivered as `FloatValue 1.0`; fractional and
non-numeric payload validation is unchanged, so applications and extensions
need no migration.

### Apple menu trigger label styling

Apple `menu`/`menu-trigger` labels now honor the existing `caption` and
`semibold` style-class tokens and the trigger's explicit `foreground` color,
matching the typography and color behavior already used by buttons. Native
menu chrome, including the macOS pull-down button background and chevron,
remains platform-controlled. Applications need no migration; triggers that
already carried those style tokens now render with the documented label
styling instead of ignoring them.

### Apple switch control appearance

`switch-control` nodes now use SwiftUI's native capsule switch style on macOS
instead of the platform default checkbox style. This aligns the control with
the documented switch semantics; `checkbox` nodes continue to render as
checkboxes. Applications need no migration unless they depended on the
previous incorrect macOS checkbox presentation.

### Apple button context-menu-only opt-in

Apple buttons normally consume a `context-menu` child as their primary native
`Menu`. Adding the existing `context-menu-only` style class now keeps the
button's primary `press` action intact and attaches the menu only to the
platform context-menu gesture (right-click or Control-click on macOS, and the
standard context-menu interaction on iOS). Use this for rows whose primary
click selects an item but whose secondary click exposes additional actions:

```ocaml
button ~style_class:"context-menu-only" ~on_press:select
  [ context_menu [ context_menu_item ~text:"Use skill" ~on_press:use_skill () ]
  ; row [ text ~value:title [] ]
  ]
```

Buttons without the style class keep the previous primary-menu behavior and
need no migration.

### Apple navigation sheet sizing

Apple navigation-style sheets now honor the existing `width` and `height`
properties consistently with plain sheets. Applications that already pass
explicit dimensions no longer receive an intrinsic-height collapsed sheet on
macOS; omitting the properties preserves the previous platform-sized behavior.

### Native text caret and composer placeholder colors

Apple text controls now use the theme `ring` color (falling back to `primary`
and then the system accent color) for the insertion caret. Textareas with the
`composer-input` style class render an empty-value placeholder through the
theme `muted-foreground` token instead of the platform placeholder color. The
placeholder remains accessibility-hidden because the control label already
exposes it. Applications need no migration; themes that do not define these
tokens keep the previous system-colored fallback behavior.

### Reactive AI composer focus and preface slots

`Lui_ai.Composer.composer` accepts optional `~autofocus_signal` and
`~preface`; the full `Lui_ai.view` composition accepts optional
`~composer_autofocus_signal` and `~composer_preface`. The focus signal uses
the textarea's existing edge-triggered autofocus property, so applications
can request composer focus after an interaction such as choosing “reply”
without remounting the composer. The preface renders inside the capsule above the input for
reply or other prompt context:

```ocaml
Lui_ai.view
  ~composer_autofocus_signal:(Signal.value reply_focus_request)
  ~messages ~draft ~attachments ~generating
  ~on_input ~on_send ()
```

The shared send control now uses the theme `primary` /
`primary-foreground` tokens instead of hard-coded black and white, and its
circular visual target is 34pt rather than 36pt. Applications that depended on
the previous monochrome treatment can supply a theme override for those tokens.
Existing applications need no migration for the optional slots; omitting them
preserves the previous composer layout and static autofocus behavior.

### Menu control keyboard ownership

When focus is inside custom menu content that is not a `menu-item` or
`menu-trigger`, the native window host no longer treats arrow, activation,
or typeahead keys as menu-wide navigation. Those keys now reach the focused
control through the same keyboard ownership path used outside menus. Focused
menu items and submenu triggers keep the existing menu navigation behavior.
Return and Space activate the focused custom list row rather than a stale
list highlight. Applications need no migration; custom menu content that relied on arrows
moving the menu highlight instead of adjusting the focused control should
move focus back to a menu item first.

### Linux clipboard target availability

`Lui_shell_linux.clipboard_read_format` now honors its documented contract:
it returns `None` unless the clipboard owner advertises the requested target.
Previously a non-compliant X11 owner could answer an unadvertised target with
plain-text bytes, causing callers to misclassify plain text as HTML or another
rich format. Applications should already treat `None` as “format unavailable”;
no migration is needed.

### Point popovers with explicit owners

Wire validation now accepts the documented `Lui_elements.At_target` popover
shape: paired `PopupX`/`PopupY` coordinates plus `AnchorTarget` as ownership
metadata, without `AnchorValue`. Anchored popovers still require `AnchorValue`
when `AnchorTarget` or `AnchorRect` identifies their anchor, and point
coordinates remain mutually exclusive with `AnchorValue`. Applications using
`At_target` no longer need a workaround; other popover wire shapes are
unchanged.

### Slider minimum, maximum, and step values

`Lui_elements.slider` accepts optional `~min`, `~max`, and `~step` float
arguments. The values use the same units as `~value` and default to the
previous normalized range of `0.0` to `1.0` with a keyboard step of `0.05`:

```ocaml
slider ~label:"Width" ~value:160. ~min:100. ~max:1024. ~step:1.
  ~on_change:(fun width -> set_width width) []
```

Native keyboard and pointer input, native painting, web, Apple and Android
renderers, and JSON view construction all honor these properties. Existing
normalized sliders need no migration.

### Mutable glyph positions

`Lui_scene.glyph` geometry now lives in its `gbox` field, a
`Lui_scene.glyph_box` record with mutable `gx` and `gy` fields. Retained
paint uses that ownership to move already-shaped glyphs without boxing
every coordinate write. Constructors must populate `gbox` and the glyph's
`gid` identity with `Lui_scene.new_glyph_id ()`; GPU compilation uses the
identity to track the same logical glyph across movement. Code that copies
a glyph as an independent visual instance must copy the box as well;
`Lui_scene.copy_glyph` does this while preserving `gid`. Use a fresh `gid`
only when the copy represents a different logical glyph.

### GPU instance rectangles

`Lui_gpu.instance.rect` is now a mutable all-float record of type
`Lui_gpu.mf4` instead of a tuple. Renderers that only pack instances need
no migration because `Lui_gpu.pack_instance` and `frame` already handle
the representation. Renderers that inspect rectangles should read `m0`,
`m1`, `m2`, and `m3` for x, y, width, and height, or use
`Lui_gpu.instance_rect` where allocating a tuple is acceptable. For
example, replace `let x, y, w, h = instance.rect` with
`let x = instance.rect.m0 and y = instance.rect.m1
and w = instance.rect.m2 and h = instance.rect.m3`.

### Direct native property probes

`Lui_store` adds `mem_prop` and `string_prop_equal` for hot-path
existence and string-equality checks that do not allocate an option
for the property value. Existing `prop` and `string_prop` readers are
unchanged; use the new probes only when the caller does not need the
value itself. `parent_id` similarly returns zero at the root or for a
missing node, avoiding an option allocation in frame-hot paint paths;
use `parent` when the caller needs to distinguish those cases.

### Toast presence probe

`Lui_store.has_toasts` reports whether any retained toast node exists.
It lets window hosts skip toast hover/focus maintenance on frames with
no toasts; `iter_toasts` behavior is unchanged.

### Wheel scroll target locking

The native window input handler memoizes the wheel hit-test result across
a continuous scroll burst: while the pointer position and store revision
are unchanged, consecutive `Wheel`/`Wheel_mods` events reuse the first
event's hit path instead of re-walking the tree, expiring 300 ms after
the last event. This matches native scroll-gesture target locking. Most
applications need no migration; code that depends on mid-burst
re-targeting under a stationary pointer (e.g. nested scrollports that
scroll themselves out from under the pointer) now re-targets only after
the burst pauses, the pointer moves, or the store changes.

### Metal window presentation

Native hosts that do not read pixels from their window can pass
`~readback:false` to `Lui_metal.init_window`. This lets Metal use
display-optimized drawables when no backdrop effect samples the frame.
Window readback remains enabled by default and offscreen rendering is
unchanged. Call `Lui_metal.render_and_present` after checking `ready` to
queue a window render and its presentation in one command buffer. Existing
callers can continue to use `render` with `present` or `present_async`.

### macOS contextual menu action

Pass `~show_menu:(fun node -> …)` to `Lui_ax.attach` for enabled elements
that provide contextual menus. For example, use the predicate to select
list rows that already have a context menu. Handle `Show_menu` in
`Lui_ax.drain_actions` by checking that the target is still eligible and
opening its existing menu. The predicate defaults to false. Update
exhaustive matches on `Lui_ax.action` to handle `Show_menu`.

## Unreleased: Modal scope for native popovers

A presented popover can opt into native modal input with
`~data_attrs:[ "data-overlay-modal", "true" ]`. Use this for a custom
confirmation that opens above another dialog. It owns Tab and Escape,
blocks outside presses and restores focus after dismissal while keeping
its existing popover layout. Ordinary popovers and permanent overlay
layer hosts keep their existing behavior.

Native overlay input follows popup paint order, including promotion
through boxed overlay hosts and sibling z-index. Hosts can use
`Lui_window.Ui.modal_scope ui store` to apply the same scope when
publishing accessibility. Use the painted overlay order when arranging
controls that should receive input.

### Element fullscreen for macOS webviews

`Lui_webview.create` accepts `~element_fullscreen:true` to allow content
such as a video to enter WebKit-managed fullscreen on macOS 12.3 and later.
Existing calls retain their behavior. The option has no effect on other
backends or older macOS releases.

```ocaml
let video_view =
  Lui_webview.create ~element_fullscreen:true host frame
    (Lui_webview.opts (Lui_webview.Url video_url))
```

Continue passing the inline placement to `Lui_webview.layout_webview_clipped`
while fullscreen is active. WebKit owns the presentation frame until the
content returns to the inline view.

### Idle tiled renderer staging

A host that keeps its own copies of presented tiles can call
`Lui_raster.Tile_renderer.trim renderer` after input and rendering settle.
The renderer releases background workers and their scratch images while
preserving damage history. Resume with the same renderer and `render`
call. Continue to use `release` when discarding the renderer.

Tiles now use 32 framebuffer rows. Size presentation buffers using
`Lui_raster.Tile_renderer.band_height` and the rectangle passed to `emit`.

## Unreleased: Native menu-item icons use the Web glyph size

The retained Native host now paints a `menu-item` `icon` in an 18px box,
matching Web, where the icon span carries both `.lui-menu-item-icon` and the
later `.lui-icon` rule. The label moves 2px right to keep the authored gap
after the icon, and an intrinsically sized menu row grows by 2px. Selection
checks stay 16px. No view or wire changes are required. For example,

```ocaml
menu_item ~icon:`settings ~text:"Settings" ~gap:4 ~padding_horizontal:8 []
```

now starts its label 30px from the row edge, as on Web.

### Application zoom shortcuts in WebView2

Register a host callback if Ctrl+Plus/Equals, Ctrl+Minus and Ctrl+0 should
change application zoom while a Windows WebView2 has focus:

```ocaml
let registered = Lui_webview.set_on_zoom_shortcut view (Some apply_zoom)
```

`apply_zoom` receives one of the `In`, `Out`, or `Reset` variants when the host
drains the view. WebView2 reserves these keys for the host while registered
and retains keyboard focus. Other keys continue through the normal input
path. Registration is opt-in. Pass `None` to restore default behavior.
Check the registration result if the feature is required. Other backends
return `false` and their input routing is unaffected.
### Typed vector paint node

`Lui_elements.paint` adds a leaf node for retained vector paint operations.
The mandatory `~ops` argument is a typed `paint_operation list`; optional
`~ops_signal` updates it reactively. Operations are flat and self-contained:
`Stroke_path` carries path commands, color, positive width, cap and join;
`Fill_path` carries path commands and color. Path commands are `Move_to`,
`Line_to`, `Cubic_to` and `Close`. Coordinates are logical points in the
paint element's local top-left coordinate space. Construct operations with
the `stroke_path`/`fill_path` helpers or the `Lui_paint` record types:

```ocaml
Lui_elements.column [
  Lui_elements.paint ~width:120 ~height:32
    ~ops:[
      Lui_elements.stroke_path
        ~commands:[Lui_paint.Move_to (2., 30.); Lui_paint.Cubic_to (30., 2., 90., 2., 118., 30.)]
        ~color:"accent" ~width:2. ~cap:`round ~join:`round;
    ]
    [];
]
```

The wire representation is structured typed JSON rather than an opaque
renderer-specific string: the `paint-ops` property is an array of operation
objects whose commands are tagged `move-to`, `line-to`, `cubic-to` or
`close`. Decode rejects malformed or non-finite numeric coordinates;
canonical admission also requires a non-empty color, finite positive stroke
width, and a known cap/join. Empty operation lists are valid and clear the
surface. Transforms, text painting, gradients, save/restore state and
mutable painter state are intentionally outside this v1 contract.

Web replays the operations as inline SVG paths. Apple replays them as
SwiftUI `Path` shapes. Android replays them on a Compose `Canvas`. Existing
applications are unaffected; no migration is required unless they consumed
the wire format directly, in which case they must treat object/array
property values as valid wire values rather than assuming every value is a
scalar.


### Floating surfaces in overlays (ADR 0009)

Keep the base and panel in the same child slots; move or raise the panel
by changing properties, not by rebuilding the list. `overlay_child` is
a modifier, not a wrapper. In a PPX-enabled view:

```ocaml
let desktop model_s base contents =
  let open Lui_elements in
  overlay [
    base;
    overlay_child
      ~x:(reactive (fun m -> m.panel_x) model_s)
      ~y:(reactive (fun m -> m.panel_y) model_s)
      ~layer:(reactive (fun m -> m.panel_layer) model_s)
      ~clamp_to_overlay:true
      ~motion:(reactive (fun m ->
        if m.dragging then None else Some Lui_motion.spatial_default) model_s)
      contents
  ]
```

- `x`/`y` are signed, logical pixels from the overlay **content** origin.
  Supplying either opts out of alignment and leaves the other axis at zero.
  The frame uses its natural or authored size; it does not size siblings.
  With neither axis, keep using `align` or the overlay's alignment. Existing
  popover and dropdown point anchors still use their paired window coordinates.
  Compose floating panels from ordinary overlay children; a native modal or
  popup promoted to a separate presentation retains its own placement rules.
- `layer` is a signed integer (default zero); higher layers paint and hit
  above lower ones. Ties preserve child order. `layer` overrides the child's
  legacy `z-index` when both are set. `clamp-to-overlay` (default false)
  keeps the frame inside the content area, including after a resize; if it
  cannot fit, its leading/top edge stays visible. Clamping never rewrites
  model coordinates. These hints do not position children of a row or column.
- `Lui_motion.Position` is a new channel; exhaustive matches on `channel`
  must handle it. `Frame` also covers the origin. The native host, Web,
  SwiftUI and Compose honor the declared spring or timed curve.
  Raw producers set `position-easing` (`spring`, `linear`, `standard`,
  `emphasized`), `position-duration` (milliseconds) and optional positive
  `spring-response` / `spring-damping`. Remove the declaration for direct
  manipulation; reduced motion applies targets immediately.
- On native, use a `row` or `box` with `~pointer_capture:true` and
  `~on_pointer_down`, `~on_pointer_move`, `~on_pointer_up` handlers instead
  of routing drag updates at window level. Pointer details are **logical
  window coordinates**: add the difference from the initial down to the
  initial panel origin. Hover-only descendants no longer steal down from
  an opted-in ancestor. The typed API emits `pointer-down-enabled` alongside
  `pointer-enabled`; legacy raw producers setting only the latter retain
  their fallback when no explicit down listener is hit. Captured native
  moves and release keep the original owner when the pointer leaves its
  bounds. An owned release is not also a click. A pressable button nested
  in the handle activates normally rather than starting its ancestor's drag.
  Escape sends `on_pointer_cancel`; disabling or unmounting the owner releases
  capture without delivering to a replacement.

### Motion vocabulary, spring transitions, and the tab strip (ADR 0008)

Three additions, all backward compatible:

- `Lui_motion` is the typed motion vocabulary: a `motion` record of
  animatable `channels` (`Colors`/`Opacity`/`Frame`/`Scale`), a
  `duration_ms` for timed curves, an `easing` (`Linear`/`Standard`/
  `Emphasized`) and an optional `spring` of `response`/`damping`.
  `Lui_motion.Spring` is the physics: fixed-dt substep integration plus
  an exact value-at-time evaluator. Element-level `~motion` plumbing
  through the wire schema is a follow-up; today the vocabulary backs the
  native host's transition engine and is the shared reference for
  backend implementations.
- The native backend's `split` transitions with `resize-easing` of
  `"spring"` are now physically simulated (previously a cubic-Bézier
  approximation). Response and damping default to the ADR values
  (response 0.28, damping 0.8 — the 250–300 ms class); elements may
  override them through the `spring-response`/`spring-damping` float
  properties once the schema admits them. Retargeting a resize
  mid-flight now carries the channel's velocity instead of restarting,
  so hover/drag interruptions stay smooth. Applications that preferred
  the old timed curve should use `standard` or `emphasized`.
- `Lui_tab_strip` is the first-class tab strip: an application-owned
  list of tabs with stable ids, selection, close buttons, dirty/
  activity/attention badges, inline rename, and — with `~tab_width` —
  pointer drag reordering. Its callbacks mirror the split extension's
  wire events (`tab-selected`, `tab-closed`, `tab-moved`, `tab-renamed`,
  `new-tab-requested`), so a tab strip and a split pane can host the
  same tab model:

```ocaml
Lui_tab_strip.tab_strip ~tabs:model.tabs ~selected:model.selected
  ~tab_width:160
  ~on_tab_selected:(fun id -> send (Select_tab id))
  ~on_tab_closed:(fun id -> send (Close_tab id))
  ~on_tab_moved:(fun id index -> send (Move_tab (id, index)))
  ~on_tab_renamed:(fun id title -> send (Rename_tab (id, title)))
  ~on_tab_rename_requested:(fun id -> send (Begin_rename id))
  ~on_new_tab:(fun () -> send New_tab)
  ()
```


### SDL menu trigger icon opacity

`MenuTrigger` accepts the float properties `IconOpacity`,
`HoverIconOpacity`, and `PressedIconOpacity` from 0 to 1. The experimental
SDL host applies them to the inline glyph. Press takes precedence over
hover, with the resting value as a fallback. Keyboard focus and an open
dropdown use full icon opacity. Labels, backgrounds, and dropdown
contents keep their own alpha. Omitting the properties keeps the
existing glyph opacity. Web, Apple, and Android accept these properties
and continue to use their platform appearance rules.

For example, to dim the icon of an SDL trigger at rest, set
`Lui_ui.float_property ctx trigger IconOpacity 0.4`, then add
`HoverIconOpacity` at `0.8` and `PressedIconOpacity` at `1.`.

### Menu trigger background

The experimental SDL host accepts `BackgroundValue` on `MenuTrigger`.
For example, a native host mounting the trigger can call
`Lui_ui.string_property ctx trigger BackgroundValue "transparent"`
to show the surface behind an icon-only trigger through pointer hover
and press. Omitting the property keeps the default trigger chrome.
On Web this property sets the resting background. The menu styles
continue to control the foreground and background during highlighting.

### Native background gradient endpoints

The experimental SDL renderer resolves gradient backgrounds against the
device-pixel box and moves the endpoints with the box in retained paint.
Existing view code needs no changes. For example,
`~background:"linear-gradient(0deg, #f7f7f7, #eaeaea)"` now places the
first color at the bottom and the second at the top. Code constructing
`Lui_scene.Fill` directly continues to supply absolute device-pixel
endpoints for `Linear` and `Oklab` paints.

### macOS video track orientation

`Lui_media.video_natural_size` and `Lui_media.current_frame` now include
quarter-turn and mirror transforms from the video track on macOS. Size
player surfaces from the returned frame dimensions and remove any separate
rotation for these transforms. For example, a 480 × 270 track with a
90° display rotation now returns a 270 × 480 frame.

### WebKitGTK overlay clipping on X11

On X11 servers with window shaping, `Lui_webview.layout_webview_clipped`
keeps WebKitGTK at the full viewport size and clips painting and pointer
targeting to the visible intersection. Pass the full layout rectangle as
`frame` and the visible intersection as `clip`.

```ocaml
Lui_webview.layout_webview_clipped view ~frame:embed_rect ~clip:visible_rect
```

Hide the view with `Lui_webview.set_visible view false` when the intersection
is empty. X11 servers without window shaping keep sizing the view to `clip`.

### Replay after a seek to the end

`Lui_media.video_seek video (Lui_media.video_duration video)` now displays the
last frame on macOS. The reported position stays at the duration. Call
`Lui_media.video_play video` once to replay from the beginning. Callers can
remove their explicit rewind when handling Play at the end.

### Native menu-item icons use the Web glyph size

The retained Native host now paints a `menu-item` `icon` in an 18px box,
matching Web, where the icon span carries both `.lui-menu-item-icon` and the
later `.lui-icon` rule. The label moves 2px right to keep the authored gap
after the icon, and an intrinsically sized menu row grows by 2px. Selection
checks stay 16px. No view or wire changes are required. For example,

```ocaml
menu_item ~icon:`settings ~text:"Settings" ~gap:4 ~padding_horizontal:8 []
```

now starts its label 30px from the row edge, as on Web.

### Apple glass menu icons match glass button icons

An icon-only `Menu` action in `Lui_element_combine.buttons` now uses the same
24-point icon frame as an icon-only `Press` action. Existing action
descriptors and hit areas require no changes.


### Fitting candidates in the experimental SDL renderer

`ViewThatFits` now lays out the first candidate whose natural size fits
along its orientation, with the last candidate as the fallback. The other
candidates stay mounted and are skipped for geometry, painting, pointer
events, accessibility, and keyboard traversal. If a candidate is hidden
while it contains keyboard focus, the native window tries the first
focusable item in the newly selected branch. For example, to supply two
versions of a toolbar:

```ocaml
view_that_fits ~orientation:`horizontal [wide_toolbar; compact_toolbar]
```

Use an `overlay` for simultaneously visible children.
Vertical fitting uses the height offered by the surrounding layout.
In the SDL content frame, the window height is a floor and content can
grow beyond it. Supply a local height or maximum height to switch
vertical candidates within a bounded area.

`Lui_window.Ui.set_focused` skips nodes whose visibility chain is hidden,
including inactive candidates and popovers whose anchors are unavailable.
Request focus once the target and its ancestors are visible.
To retain the visible keyboard focus cue when activation replaces a
control, pass `~kbd:(Lui_window.Ui.keyboard_input ui)` when focusing its
replacement.

Custom layout engines implementing `Lui_host.LAYOUT_ENGINE` provide
`fit_child_hidden t id`. Return whether the node is a direct, unselected
candidate from the latest layout, or return `false` if the engine has no
fitting containers. A custom window host can pass
`~fit_child_hidden:(Lui_host.fit_child_hidden host)` to
`Lui_window.Ui.set_presented_rect` and use the same predicate when creating
its accessibility tree. When selection changes, pass the affected
candidate IDs to the platform bridge's `sync ~visibility_changed`.
Hosts using `Lui_window.Assembly` can obtain these IDs by calling
`Assembly.take_fitting_visibility_changes` after repaint.

Overlay modal and press handling accepts the same visibility predicate as
`~fit_hidden`; hosts using `Lui_window.Ui` already thread it automatically.
An inactive fitting candidate that contains a dialog therefore no longer
traps pointer input or Tab traversal for the visible candidate.

### Bypassing WebView2's HTTP cache

Windows hosts that explicitly retry a failed network resource can call
`Lui_webview.bypass_http_cache view` and start the retry after its callback
reports success. The cache setting applies to the controller's top-level page
and lasts until the controller is destroyed. It does not configure
out-of-process frames. Other backends report `false` immediately.

```ocaml
Lui_webview.bypass_http_cache view (fun bypassed ->
  if bypassed then Lui_webview.eval view "document.querySelector('video').load()")
```

Hosts must dispatch Win32 messages and drain WebView2 on its owning thread.
If the host already runs a Win32 message loop, it only needs to add the
`drain` call. Otherwise use `pump` to dispatch messages before draining.
The callback runs while draining the view.

```ocaml
let webview_tick view handle_event =
  Lui_webview.pump ();
  List.iter handle_event (Lui_webview.drain view)
```

### Accessible names for dialogs

A `Dialog` now accepts `AccessibilityLabel`. Use it when the dialog content
provides a visible heading and the container needs its own accessible name.
The label does not add a title to the layout. For example, set the label on
an existing dialog node:

```ocaml
Lui_ui.string_property context dialog Lui_protocol.AccessibilityLabel title
```

Existing dialogs can keep using `TextValue` for built-in title chrome.
Emit the new property only when the host supports it.

### Checkbox decoration in the experimental native renderer

The 16-point indicator uses circular corners and a centered check icon.
Applications can continue to supply the same checked state and themed
indicator borders. For example, `checkbox ~checked:true []` draws the
icon in the theme's primary foreground without using the host text font.

### ClearType coverage in DirectWrite hosts

Windows hosts that paint text onto an opaque display surface can call
`Lui_text_dwrite.window_subpixel_order hwnd` at window initialization and
on display changes. Include the resulting coverage mode in glyph cache keys
and invalidate retained draw commands if it changes.

```ocaml
let rasterize order ~scale ~dx font glyph =
  match order with
  | Some order -> Lui_text_dwrite.rasterize_subpixel ~order ~scale ~dx font glyph
  | None -> Lui_text_dwrite.rasterize ~scale ~dx font glyph
```

For the returned bitmap, set `gsubpixel` for a four-byte bitmap from a
monochrome font and `gcolored` only for a four-byte bitmap from a color
font. Both use the color atlas. RGB coverage is stored in atlas channel
order even on BGR displays. Pass `None` for transparent exports.

### Native flex growth under size limits

With only a maximum main-axis size, a native row or column sizes to its
content up to that cap. Growable children can use any free space guaranteed
by the container's minimum size. A definite width or height still distributes
the full available space.

For example, a centered `row ~max_width:320 [label; spacer]` previously
could stretch a growable `spacer` to the cap during final layout. Use
`row ~width:320 ~max_width:320 [label; spacer]` when the row should fill
320 logical pixels. For a responsive fill, have the parent allocate a definite
width by stretching the row on its cross axis.

### Focus traversal after a control becomes disabled

When the currently focused native control remains mounted but becomes
disabled, `Lui_focus.step` continues forward or backward from that
control's document position instead of jumping to the first or last
control. No host migration is required; pass the existing origin unchanged:

```ocaml
let next =
  Lui_focus.step ~hidden:host_hidden store ~scope
    ~cur:(Lui_focus.focused focus) ~dir:1
```

Use the same host visibility predicate for the origin and destinations.
When visibility is entirely store-driven, omit `~hidden`. Custom focus
drivers should remove any workaround that rewrites `cur` or moves focus
before calling `step` for this case.

### Focus reveal under sticky headers

Native window assembly scrolls a fully covered focus target below an
opaque top-sticky header that paints over it in the same scrollport.
Custom native hosts using the default engine layout hook can opt in:

```ocaml
Ui.set_presented_rect ui
  ~frame:(Lui_host.presented_frame host)
  ~reveal_below_sticky:(Lui_host.reveal_below_sticky host)
  (Lui_host.presented_rect host)
```

The optional callback returns the proposed vertical offset unchanged by
default. The same callback can be passed to `Lui_scroll.scroll_show` by
custom focus drivers. Caret reveal continues to use the paint clip chain.
Whole-control reveal skips nested scrollports with zero range on both
axes when finding a scrollable ancestor. Those scrollports still clip,
and focus inside a presented overlay cannot scroll its background.
If stacked sticky headers fully hide a focused control, reveal looks for
a placement that fits the entire control. If only part can fit, reveal
can leave the visible portion available for interaction.

`Lui_paint.opaque_background hooks style` reports whether an explicit,
resolved background has fully opaque color stops. Resolve the style with
`Lui_paint.resolve_style` first and account for node and ancestor opacity
separately.

### Dismiss native menus on host-owned pointer presses

Custom window hosts handling a primary pointer press outside
`Lui_window.Ui.handle` can apply the same menu dismissal with the current
hit path before processing the press.

```ocaml
Lui_window.Ui.dismiss_menu_on_outside_press ui store path;
handle_host_press ()
```

Hosts that pass primary presses to `Ui.handle` already get this behavior.

### Host-owned menu visibility in native accessibility

Native layout gives icon-only menu triggers a 32 × 32 logical-pixel size.
The trigger keeps the same size when its dropdown opens. It paints the
glyph when the host supplies a decoded image through its `image_of` hook.
Views can continue to supply the icon and accessible label with
`menu_trigger ~icon ~label` without passing layout properties to the trigger.

Tab and Shift–Tab skip the contents of closed trigger-owned menus.
Opening a menu still moves focus to its first item, and Escape returns
focus to its trigger. Custom focus drivers can pass a host visibility
predicate through `Lui_focus.step ~hidden`, `Lui_focus.focusables ~hidden`,
or `Lui_focus.chain_visible ~hidden`.

Custom AppKit hosts can pass a host-hidden predicate to
`Lui_a11y.of_store`. It excludes the node and its subtree from the
semantic tree. After presentation changes, pass affected node IDs to
`Lui_ax.sync ~visibility_changed`. For a menu transition, include the
previous and current menu panels and their enclosing menu panels so
submenus keep their open ancestors exposed:

```ocaml
let hidden id = Lui_overlay.menu_hidden store ~open_menu:(Ui.open_menu ui) id in
let tree = Lui_a11y.of_store ~hidden store in
(* Attach the tree to the AppKit bridge. On each menu transition: *)
let changed = Lui_ax.sync ~visibility_changed:affected_panels bridge
```

Focus changes update the retained records. If focus moves to an unpublished
item, the next sync publishes its focus state with the rest of its subtree.
AppKit posts `AXFocusedUIElementChanged` after linking an already focused
element on its first publication, including when attaching a pre-focused
tree. When a native dropdown or context menu becomes visible, the bridge
posts `AXMenuOpened` on the linked menu before announcing item focus.
It posts `AXMenuClosed` while the removed menu can still be queried.
The same visibility sync shown above drives both notifications.
`Lui_ax.attach` also posts `AXMenuOpened` for dropdown and context menus
that are already visible in the initial tree.

AT-SPI emits its focus event after registering a newly published
focused object in the cache. For a target introduced by a pending store
patch, set focus and then publish the patch:

```ocaml
Lui_ax_linux.set_focus bridge target_id;
Lui_ax_linux.sync bridge
```

When attaching a pre-focused tree, AT-SPI includes its focus state in the
initial cache snapshot without emitting a separate focus event.

Hosts that omit these optional inputs continue to derive accessibility
visibility from store props.

### Sticky positioning in native window hosts

Sticky nodes keep their normal flow slot. The host resolves inset
constraints against the nearest scrollport and limits the offset to the
containing block. Existing `Lui_window` hosts get the translated geometry
through the window assembly. Custom hosts can supply live scroll state:

```ocaml
Lui_host.set_scroll_offsets host ~epoch:(fun () -> Ui.scroll_epoch ui)
  ~x:(Ui.scroll_offset_x ui) ~y:(Ui.scroll_offset ui);
Ui.set_presented_rect ui ~frame:(Lui_host.presented_frame host)
  ~frame_at_scroll:(Lui_host.presented_frame_at_scroll host)
  (Lui_host.presented_rect host);
let pointer_rect id = Lui_host.presented_rect host id
```

Read `Lui_host.layout_rect` for unscrolled content extents. Hosts with a
custom paint layout hook should feed `presented_rect` into that hook,
and use the same rectangles for pointer and accessibility geometry.
Set `z-index` on a sticky header that should cover neighboring rows.
To phase in sticky placement, pass `~sticky:(fun store id -> ...)` with
a stable eligibility predicate for the supported nodes. Omit it to
enable all sticky nodes. Virtual lists still decide which rows to mount
using flow geometry, so put a sticky header outside their recycled rows.
Focus reveal preserves the scroll position of a pinned control with any
visible area. Caret reveal checks each axis independently against the
paint clip. With frame projection, it can move past a sticky inset to
reveal a caret that still clips at its normal flow reveal offset.

Direct `Lui_scroll.scroll_show` callers can pass `~presented_rect` and
`~presented_frame` together to enable sticky-aware visibility checks.
If either geometry callback is omitted, reveal uses the flow rects.
Pass `~frame_at_scroll:(Lui_host.presented_frame_at_scroll host)` to
preview offsets with the default layout hook. Hosts with a custom paint
layout hook can supply a preview that uses their own paint geometry.

Both host frame queries include the viewport in `f_clip`. Promoted
popups start a new clip chain at the viewport. In a `Lui_paint.walk`,
the root and promoted popups start with `f_clip = None` instead.
Use `Lui_scene.rect_empty frame.f_clipped` to test visibility. A
presented frame can have an empty intersection on one axis and a
positive span on the other.
`Lui_paint.frame_of` accepts `?intersect` for computing the node's
clipped bounds and its children's inherited clip. Existing callers can
omit it to keep using `Lui_scene.rect_intersect`. The host frame queries
supply an intersection that preserves both axes independently.
Use `Lui_host.viewport host` for the window's device-pixel bounds, with
origin `(0, 0)`.
When scroll offsets change, continue to call `Lui_host.note_moved host id`
for each moved scroll container so retained paint also updates ordinary
descendants. Window assembly forwards these hints from `Ui.paint_hints`.

Custom AppKit hosts can call `Lui_ax.set_hit_order bridge visible_ids`
after refreshing frames. Supply the complete list of point-hit candidates
with nonempty clipped frames, in back-to-front paint order. Omitted
elements remain in semantic traversal and are excluded from point hits.
Logseq builds this list from the same clipped paint walk it uses to publish
AppKit frames. Hosts that never supply an order keep semantic point hits.
Passing an empty list leaves point hits to AppKit.

### Canceling a Linux file chooser when the host closes

`Lui_shell_linux.open_dialog` and `save_dialog` accept an optional
`~should_cancel` predicate. Existing calls can continue to omit it. Hosts
with their own event loop can pump window-system events from the predicate
and return `true` when shutdown has been requested. For example:

```ocaml
let selected = Lui_shell_linux.open_dialog ~should_cancel:close_pending ()
```

Keep close events queued for the host to handle after the chooser returns
`None`. If the predicate raises, the dialog is dismissed and the same
exception propagates to the caller.

Portal dismissal depends on GTK. Upstream GTK 3.24.39 fixed sending
`Close` to the portal request. With an older GTK build that lacks the fix,
canceling returns `None`, but the portal's window can remain open while
the host is still running. GTK 3.24 also has a pending-reply race:
canceling before the portal returns its request handle can crash in GTK
when the successful reply is dispatched. Applications that use the portal
should omit the predicate on GTK builds that lack a fix for this race.

### Private fonts for Windows text

Windows hosts can load bundled TrueType and OpenType files on Windows 10
or later. Call `Lui_text_dwrite.register_font_files` once during startup,
before resolving or shaping text, with absolute paths to the font files:

```ocaml
Lui_text_dwrite.register_font_files
  [| Filename.concat resources "Inter-Regular.ttf"
   ; Filename.concat resources "Inter-Bold.ttf" |];
let font = Lui_text_dwrite.create ~families:["Inter"] ~weight:700 ~size:16. () in
Lui_text_dwrite.shape font "Bundled text"
```

Named families resolve against the private collection first. Existing calls
keep their system font behavior when no private collection is configured,
and system fallback still covers glyphs outside the bundled fonts.

### Title and value notifications in the macOS accessibility bridge

When one element changes both title and value in the same sync, AppKit
observers receive `AXTitleChanged` before `AXValueChanged`. For example,
a toggle that replaces a cue with an answer while becoming checked sends
the title update first, followed by the checked value on the same element.
Existing controls can keep updating both properties together. Observers
that check event order should expect the title notification first.

### Focus released by the macOS accessibility bridge

When a host releases an existing LUI focus in a key window with
`Lui_ax.clear_focused bridge`, the bridge posts one
`AXFocusedUIElementChanged` on the element AppKit now reports as focused,
or on the window itself. Repeated clears while focus is absent are silent.
AppKit focus is updated before the bridge posts per-element change
notifications. After dismissing an editor, use
`Lui_ax.set_focused bridge next_id` if another LUI element takes focus, and
`Lui_ax.clear_focused bridge` if focus returns to AppKit. Hosts that
already forward these transitions keep the same calls.

### Ordinary spaces near CJK text in the Linux Pango backend

Ordinary spaces (U+0020) next to Han, Hangul, Hiragana, Katakana, or
Bopomofo text use the requested font when it has a space glyph. This
also covers the Japanese prolonged sound mark (U+30FC), and applies
to the base font and to fonts set on spans. Previously, Pango could
use the space advance of a neighboring fallback font and shift the
following glyphs.

No API change is required. Text such as `"A 中文 日本語 B"` can now
wrap at a different width. Hosts that persist measured widths or caret
positions should recompute them with the updated backend. Other space
characters, including the ideographic space (U+3000), keep their
existing behavior.

### Static text states in the Linux accessibility bridge

AT-SPI static text and headings expose the Text interface without the
Editable state. Hosts can keep exposing a press action for rendered text
that opens a separate editor. For example, an outline block can expose
`press` on its rendered text, then publish a writable editor snapshot
with `Lui_ax_linux.set_text_editor` when editing begins.

### Experimental native toast lifetime and layout

Native retained toasts dispatch `Dismiss` once after their duration in
milliseconds. The default is 5000 ms. Set `~duration:0` for a persistent
notification. Entering a toast with the pointer or focusing a descendant
pauses that card. Its full duration restarts when both have left. Outside
clicks leave toasts mounted. Escape can dismiss a focused toast when it has
no menu or modal to close first. Remove the toast in its dismissal callback.

Native window drivers can remove their toast-specific timers. After handling
input and synchronizing the store, dispatch the actions returned by
`Lui_window.Ui.tick_toasts ui store ~now_ms`. Include
`Lui_window.Ui.next_input_deadline ui` in any idle wait. Both use the driver's
monotonic millisecond clock.

SDL drivers can pass
`~pointer_in_window:(Lui_sdl3.has_mouse_focus window)` to
`tick_toasts` so stale hover state cannot pause a toast after the pointer
exits the window. This option defaults to true.

Unanchored native cards default to 360 logical px, with a smaller width when
needed to keep the viewport gutters clear. Their height is capped at the
space below the top inset or previous card. A stack reserves space for
follow-up cards before sizing longer bodies. Toasts with arbitrary children
can keep their existing content. For a status icon, scrollable body and close
control, applications can use the same layout on all backends:

```ocaml
toast ~duration:0 ~on_dismiss:dismiss
  [toast_content ~status:status_icon ~close:close_button [body]]
```

Pass `~body_action:(`After copy_button)` to keep a Copy button below the
scrolling body and always visible. Use `Before` to place the button above it.

On Web, gestures beginning in the scrollable body are reserved for scrolling.
The surrounding toast still supports swipe dismissal.

### Clipping native webviews without changing the WKWebView viewport

Hosts that previously passed a visible intersection to
`Lui_webview.layout_webview` can now pass both rectangles:

```ocaml
Lui_webview.layout_webview_clipped view ~frame:full_frame ~clip:visible_frame
```

Pass a nonempty intersection in top-left logical points and use
`Lui_webview.set_visible view false` when the intersection is empty.
On macOS the clip bounds the native container while the WKWebView retains its
full viewport and content offset. On X11 and Windows the intersection remains
the overlay placement. Wayland hosts still clip the composited frame
themselves. Existing `layout_webview` and `set_frame` calls continue to place the
whole view in the supplied rectangle.

### Destroying X11 webviews during host shutdown

Destroy each attached webview before destroying the X11 host window.
`Lui_webview.destroy` now waits for GTK's separate X11 connection to
finish destroying the child window. Use explicit teardown to ensure the
host window remains alive until the child is gone.

```ocaml
List.iter Lui_webview.destroy views;
Lui_sdl3.destroy_window window
```

### Named actions in the Linux accessibility bridge

Use `Lui_ax_linux.set_custom_actions` to publish a snapshot keyed by
semantic node ID. The bridge appends these actions to the existing AT-SPI
Action list, preserving an existing default action at index zero. If a
node has no built-in actions, its first custom action is the default. Enabled nodes
with a custom action now advertise Action, and interface changes refresh
the existing accessible object. Built-in action names take precedence.

```ocaml
Lui_ax_linux.set_custom_actions bridge
  [ id, [ { action = { name = "edit"; description = translated_edit_description };
            localized_name = translated_edit_label } ] ]
```

Handle `"edit"` in the existing `on_action_request` callback.
`GetName` returns this machine-readable ID. `GetLocalizedName` and
`GetActions` return the localized label, and `GetDescription` returns the
supplied description. Omit a node from the next snapshot to withdraw its
custom actions.

### Pressable inline text on SDL hosts

`Lui_elements.text ~on_press:(fun () -> activate ()) children` now enters
native Tab traversal and defaults to a button accessibility role. Recognized
explicit roles still take precedence. Enter and Space dispatch one press per key
hold, including when the press moves focus to a menu. Text without a press
handler remains static. A nested focusable control keeps its own pointer
activation inside pressable text. Text with `data-user-select="text"` can still
be dragged to select and copy. A selection gesture does not dispatch a press.

To expose a pressable text button's state on SDL hosts, include
`"aria-pressed", "true"` or `"aria-pressed", "false"` in its
`data_attrs`. For example:

```ocaml
text ~on_press:toggle ~data_attrs:[ "aria-pressed", "false" ] children
```

Update the attribute when the state changes. The native accessibility tree
exposes a toggle button and reflects `true`, `false`, or `mixed` in its
state. Keyboard, pointer and accessibility activation still dispatch the
text's existing Press event. Without a valid value, pressable text keeps its
button role. Explicit roles other than button keep their existing semantics.
On Windows, UI Automation clients should use `TogglePattern.Toggle` to
activate these text toggles and `ToggleState` to read their state. The
ordinary text button still exposes `InvokePattern`.

### Compositing webviews on Linux Wayland

After SDL initializes video, `Lui_webview.backend_name ()` reports
`"wpe-webkit"` for Wayland. Embedding requires the WPE WebKit, libwpe and
WPEBackend-fdo runtime libraries. Obtain the window handle with
`Lui_webview.host_of_sdl_window (Lui_sdl3.unsafe_ptr_of_window window)`
and call `Lui_webview.create ~composited:true host frame opts`.
The opt-in lets the host allocate and present an offscreen view on Wayland.
Existing overlay-only callers still get a creation error on Wayland, and
X11 and other overlay backends continue to present their own subviews.

If `Lui_webview.is_composited view` returns true, call `Lui_webview.pump ()`
and then `Lui_webview.take_rgba_frame view` in the host loop. On
`Some (w, h, pixels)`, create or update a premultiplied RGBA scene image
at the view's logical frame, clipped to the visible part of the host.
`None` leaves the last available frame unchanged. When calling
`Lui_webview.set_visible view false`, also hide the cached scene image
and remove the view from hit testing. Use
`Lui_webview.set_focus view focused` when transferring keyboard focus.
For a pointer or wheel hit, or a keyboard event targeting the focused view,
call `Lui_webview.dispatch_sdl_event view (Lui_sdl3.Event.unsafe_ptr event)`
synchronously and keep the polled event live through the call. A `true`
result means the backend accepted the event for delivery. Keep routing
pointer motion, additional button presses and button releases to the
original press target until all held buttons are released, even if the
pointer leaves the view.
Clear this ownership when the view hides or the window loses focus.
Native overlays keep their existing input ownership.

To enable IME in a composited WPE view, query
`Lui_webview.text_input_area view` after pumping WebKit while the view
owns keyboard focus. On `Some ((x, y, w, h), secure)`, set the SDL
window's input area to that logical rectangle and enable SDL text input
with the requested password mode. On `None`, release the view's
text-input claim. Forward both SDL text events through
`dispatch_sdl_event` alongside the keyboard events. While SDL text
input is active for the focused editable view, the adapter consumes
printable raw presses and releases to avoid duplicate text insertion.
Without enabling SDL text input, the raw keyboard path still works.
An Enter press while preedit is active is consumed so IME confirmation
does not submit a web form. Like WebKitGTK, a primary click confirms
the marked text in the current field before WebKit dispatches the
pointer event. The backend may stop SDL text input when it finishes or
cancels a live composition during navigation. Reapply the claim after
pumping the view if SDL is no longer active, and stop input before
switching modes.

```ocaml
let sync_webview_input window ~previous claim =
  let module Sdl = Lui_sdl3 in
  let active = Sdl.is_text_input_active window in
  let mode = Option.map snd claim in
  if active && previous <> mode then Sdl.stop_text_input window;
  Option.iter (fun ((x, y, w, h), secure) ->
    if not (Sdl.is_text_input_active window) then
      Sdl.start_text_input ~secure window;
    Sdl.set_text_input_area window (Some (Sdl.Rect.create ~x ~y ~w ~h))
      ~cursor:0) claim;
  mode
```

Keep the returned mode for the next call. If a different host control
owns SDL text input, release that claim before passing the window to
this function.

### GTK accessibility for Linux shell dialogs

Linux hosts that publish their own AT-SPI application and use GTK only for
clipboard and file dialogs can call
`Lui_shell_linux.scope_gtk_accessibility_to_dialogs ()` before the first
shell probe. The GTK adaptor registers on the AT-SPI bus when the
in-process GTK chooser maps. A chooser served by a desktop portal uses
the portal backend's accessibility support. The main application's
AT-SPI registration remains active throughout. Hosts that display other
GTK widgets should keep the default GTK bridge lifetime.

```ocaml
let init_shell ~log_warning =
  if not (Lui_shell_linux.scope_gtk_accessibility_to_dialogs ()) then
    log_warning "GTK accessibility lifetime was set by an earlier shell probe";
  Lui_shell_linux.gui_available ()
```

`gui_available ()` is the first shell probe in this example. A false
result from the opt-in leaves the already-probed GTK behavior in place.

### Linux AT-SPI text for custom editors

Publish the currently focused editor extension with
`Lui_ax_linux.set_text_editor` after attaching the bridge. The extension keeps
its object path and gains the multiline Text role and the
`org.a11y.atspi.Text` interface. An enabled, writable snapshot also gains
`org.a11y.atspi.EditableText`. Publish `None` when the editor loses focus.
Password extensions are excluded. Hosts that omit the snapshot keep their
existing interfaces and caret handler.

Hosts with a model-backed native textarea can supply the same snapshot
using the textarea's existing node ID. The node keeps its Text interface
and object path. For example, publish its current model selection as UTF-8
byte offsets and route `on_text_edit_request` to that model. A read-only
textarea exposes the selection through Text and omits EditableText.
If publishing or clearing the snapshot changes the exposed text, the bridge
emits `TextChanged` with the changed range in character offsets.

```ocaml
Lui_ax_linux.on_text_edit_request bridge (fun id ~source edit ->
    apply_to_focused_editor id ~expected_source:source edit);
Lui_ax_linux.set_text_editor bridge
  (Some (editor_id, {
    text = source; anchor; caret; editable;
    line_starts = visual_line_starts; bounds = visible_text_bounds;
  }))
```

Snapshots and edit callbacks use UTF-8 byte offsets. The wire protocol uses
Unicode character offsets for positions and ranges. `InsertText` takes a
UTF-8 byte length and accepts `-1` for the complete string. The bridge exposes
one selection. The host handles clipboard requests and returns the accepted
editor snapshot, or `None` to reject the request. Subsequent reads observe the
returned snapshot before the next tree sync.

Removing a focused accessible now emits `object:state-changed:focused`
with value false before the bridge removes the cache entry. For example,
closing an inline editor by unmounting it sends the focus-loss event
without a separate tree update to clear focus first.

The bridge publishes caret, selection, and text-change events from snapshot
differences. Range edits use the requested start offset to disambiguate the
change when the text repeats. Whole-content replacements report the changed
span. Changes to advertised interfaces refresh the existing object's cache
entry. Visual line starts and clipped glyph bounds drive line ranges,
character and range extents, and point lookup. An empty line-start list falls
back to hard breaks when no current layout is available. Bounded-range
enumeration continues to return an empty list.

Word ranges for AT-SPI Text treat Unicode whitespace, such as the
nonbreaking space in `café noir`, as a word separator. The focused editor's
legacy word-start range includes the separator up to the following word.

`Text.GetRangeExtents` now returns four D-Bus integers, as required by AT-SPI.
Direct D-Bus clients that previously expected a struct should read the four
return values.

### Host-supplied Linux AT-SPI press actions

`Lui_ax_linux.create ~pressable ()` can expose an AT-SPI `press` action
and the `Action` interface for enabled semantic nodes with host-defined
activation, such as block text that opens an editor. The default action
list is unchanged when the predicate is omitted. Include the host-defined
action in the dispatcher installed with `Lui_ax_linux.on_action_request`:

```ocaml
let bridge = Lui_ax_linux.create
    ~pressable:(fun node -> can_activate node.Lui_a11y.id) () in
Lui_ax_linux.on_action_request bridge (fun id action ->
    if action = "press" && can_activate id then activate id
    else dispatch_existing_action id action)
```

The bridge reevaluates the predicate when it serves a new node or updates
an existing node's semantic record. If eligibility changes only in host
state, call `Lui_ax_linux.update bridge affected_ids` to refresh those nodes.
When the interface list changes, the bridge emits `Cache.AddAccessible`
for the existing object path. Clients that keep their own cache should
replace the cached entry for that path.

### Linux AT-SPI component geometry

Call `Lui_ax_linux.on_component_geometry bridge ~bounds ~window_origin`
to publish current bounds. Return component rectangles in window
coordinates and query the current SDL window position with
`Result.to_option (Lui_sdl3.get_window_position window)`. Convert drawable
layout units to SDL window units before returning rectangles. An unavailable
desktop origin, including on Wayland, leaves screen positions unknown and
window-relative geometry available. Hosts without a bounds provider continue
to return empty bounds.

`GetPosition` and `GetSize` now return two separate D-Bus integers
(`ii`), as defined by AT-SPI. `GetExtents` continues to return a rectangle
struct, with screen, window or parent-relative coordinates. `Contains` tests
the published rectangle in the requested coordinate space. It returns false
if that position is unavailable and rejects unsupported coordinate types.

### The Linux accessibility bridge registers at the desktop root

`Lui_ax_linux.connect` sends the AT-SPI Socket `Embed` call to the
desktop accessible root and reads its returned reference while the
reply is still alive. Hosts continue to attach their semantic tree
and pump the bridge as before. On a desktop with an AT-SPI registry,
callers can use `Lui_ax_linux.desktop_ref bridge` after connecting to
confirm registration without an API or wire migration.

The bridge advertises fully qualified D-Bus interface names and packs
state arrays as two 32-bit bit masks in accessible and cache replies.
`Action.GetActions` lists the available actions and `Action.DoAction`
returns a boolean. Standard AT-SPI clients can discover the Action,
Component and Text interfaces directly. Code decoding raw messages can
test the Visible state with bit 30 of the first word, and should read
`DoAction`'s boolean before assuming it accepted the request.
`DoAction` returns `false` for invalid indices, disabled controls, and
actions the host declines. Use `on_action_request bridge (fun id name ->
Option.fold ~none:false ~some:dispatch (event_for id name))` if the
host's event dispatcher returns whether it handled the event. Existing
`on_action` callbacks accept each action they receive. Linux native
activation also reaches double-press-only rows and detail-only checkboxes.
By default, `DoAction` and `GrabFocus` return `false` until their
respective handlers are registered.
Native hosts can check `Ui.accepts_accessibility_input ui store id`
before handling an action, focus or value request. This applies the
modal input scope. Call `Ui.open_accessible_menu ui store id` after
that check to activate a menu trigger. To report a refused focus
request to AT-SPI, register `on_focus_request_checked` with a callback
returning `false` for blocked nodes.
Light overlays above a modal, such as a permanent popover layer or
toast, leave the modal focus scope in place.

When a native menu closes and opens a modal in the same update, dismissing
the modal restores the menu opener if it is still available. For example,
choosing Settings from a toolbar menu returns focus to the toolbar trigger
after Settings closes. The modal owns focus until dismissal.

`Text.GetStringAtOffset` now uses AT-SPI granularity values. Request
sentence with 2, line with 3, and paragraph with 4. The bridge uses hard
line breaks for line and paragraph ranges. The older `GetTextAtOffset`
continues to use the separate boundary constants.

Standard AT-SPI clients can write `Value.CurrentValue` using
`Properties.Set` with a double variant. The bridge calls the same
`on_value_request` callback as `Value.SetCurrentValue`.

The native semantic tree omits the contents of password fields from
names and values, including names derived from descendant text. Give
an input an explicit label such as `secure_field ~label:"Password" []`.
AT-SPI serves empty Text content for these fields and still exposes
their accessible name and password role.

When a host assigns autofocus before attaching the Linux bridge,
call `Lui_a11y.set_focused tree id` before `Lui_ax_linux.attach`
so the first cache snapshot includes that focus.

### Experimental SDL key events carry layout-aware keycodes

`Lui_sdl3.Event.key` now includes `keycode` and `modified_keycode` in addition
to the positional `scancode`. Use `keycode` for shortcuts whose meaning depends
on the unmodified key label in the active keyboard layout. SDL normalizes that
event keycode for some layouts: by default Latin layouts are preferred for
non-Latin letters, and French number rows prefer digits. Use
`modified_keycode` for character-like shortcuts where Shift or another modifier
changes the produced key label (for example plus/minus zoom keys). Continue
using `scancode` for physical-position shortcuts. Real SDL events fill all
three fields. Synthetic host events must now pass `~keycode` to
`push_key_event`; pass `0` when the test only exercises scancode behavior.
Key records built directly for `Event.make` must also supply both keycode
fields; use `0` for either field when the test does not exercise it.

```ocaml
match key.Lui_sdl3.Event.modified_keycode with
| code when code = Char.code '+' || code = Char.code '=' -> zoom_in ()
| code when code = Char.code '-' -> zoom_out ()
| _ -> ()
```

### Experimental native textareas can use an external editor model

Register a mounted textarea with `Lui_window.Ui.register_textarea ui store
~node controller`. The controller returns a UTF-8 text and directed selection
snapshot, receives synchronous edit and selection proposals, and can consume
key-down events before textarea defaults. The host rereads the snapshot after
every proposal, including rejected edits. The textarea still handles hit
testing, caret and selection paint, clipboard and native marked text.
The controller owns undo and redo.

```ocaml
let cancel =
  Lui_window.Ui.register_textarea ui store ~node
    { snapshot = read_editor; propose = apply_editor_proposal;
      focus_changed = report_node_focus;
      key_down = (fun key mods ~repeat ->
        match key with
        | Lui_window.Input.Space when handle_space mods ~repeat -> true
        | _ -> handle_editor_key key mods ~repeat) }
```

Returning `true` for Space also consumes its separate ASCII space commit.

Use `Ui.sync_textarea ui store ~node` after programmatic editor changes. For
example, an editor key binding can publish follow-up changes from a deferred
update callback. After layout, `Ui.reveal_textarea_caret ui store` uses the
driver's shaped caret geometry to reveal the focused controlled textarea's
caret in its nearest scrollable ancestor. Use the textarea's `label` and
`accessibility_identifier` for native semantics. Call `cancel ()` on unmount
before disposing the editor.
A store change also detaches registrations whose native leaf was removed or
recreated.

Registered textareas deliver edits and selections only through the controller.
They suppress `TextChanged`, `TextEdit` and `SelectionChanged` dispatches.
Proposals use byte offsets in UTF-8, with the replacement range relative to
`previous_text` and the selection relative to the proposed result. The
`source` field distinguishes pasted text and IME commits from ordinary edits.
The controller snapshot takes precedence over text patches while the leaf is
registered, including while unfocused. Existing textarea callbacks and the
wire schema require no migration.

Cut on a registered read-only textarea copies the selection and keeps its
text intact.

### Native grapheme tables follow current Unicode data

The native secure-field masking and editing boundary tables now use current Unicode grapheme-break data. This can change cluster boundaries for scripts or sequences that older tables misclassified; for example halfwidth `ｶﾞ` is treated as one grapheme for masking/deletion rather than two. Applications should not depend on the old per-code-point masking count.

### Native context menus restore prior focus

The experimental native interaction layer now treats `context-menu` overlays as focus-owning surfaces even when an application mounts them directly rather than under `menu-trigger`. Closing such a menu restores the previously focused control when focus has not deliberately moved elsewhere. Applications that compensated by manually refocusing after context-menu dismissal can remove that workaround; direct menu mounting does not otherwise need to change.

### Native editable selection can be projected by the host

The experimental native host now exposes `Lui_window.Ui.set_text_selection ui store ~anchor ~caret` for platform-owned text surfaces whose authoritative selection lives in an application editor model. Offsets are UTF-8 byte offsets into the native shadow text and are clamped to grapheme boundaries. The projection does not dispatch `SelectionChanged` back to the application, avoiding an echo loop; applications that already synchronize selection into the native surface require no migration. Applications that implement their own authoritative editor should call it after applying model-side transactions instead of synthesizing key input or relying on text adoption to clamp the caret. When a transaction also changes the text, first flush the new text prop and run `Assembly.store_changed`/`Ui.store_changed` so the native shadow adopts it, then project the selection; projecting before that adoption clamps against the old string.

### Textareas can observe native selection changes

`textarea` now accepts `~on_selection_change`, receiving `{ anchor; head }` as byte offsets into the UTF-8 text whenever the native editing caret or selection changes, and `~on_edit`, receiving `{ from_; to_; insert }` byte offsets plus the inserted UTF-8 text for each precise host splice. Registering these callbacks sets the new `selection-enabled` and `edit-enabled` wire properties; text inputs that only use `on_input` do not receive the extra events. The experimental native host emits selection events for keyboard, pointer, paste/IME and model-correction movement, and edit events for host insertions, deletions, replacements, paste and IME commits. Undo/redo also emits a minimal precise replacement when `edit-enabled` is set, followed by the compatibility `TextChanged`. `SelectionChanged` and `TextEdit` are admitted for the other editable text-input kinds as well, although the public constructor callbacks are currently exposed only on `textarea`; they are appended after the existing protocol events, so all existing event constructor ordinals are unchanged. Applications that do not need selection tracking or precise edits require no migration; for example, use `textarea ~on_selection_change:(fun selection -> save_selection selection.anchor selection.head) ~on_edit:(fun edit -> apply_edit edit.from_ edit.to_ edit.insert) []`. Applications that consume `on_edit` should normally not also apply `on_input` for the same edit, because the compatibility `TextChanged` event is still emitted.

### Apple textareas report native selection changes

The Apple SwiftUI backend now emits `LUIEvent.selectionChanged` for `textarea` controls whose `selection-enabled` wire property is set. Offsets are UTF-8 byte offsets into the current text. SwiftUI exposes selection endpoints without selection direction, so the Apple backend reports them in document order (`anchor <= head`); insertion carets still have equal endpoints. The platform implementation uses SwiftUI selection bindings and therefore emits events on macOS 15/iOS 18 and later; older Apple OS versions keep the existing text behavior but do not emit selection events. Other editable kinds already admit the protocol event, but no public constructor callback is added for them.

Native embedders can forward the event with the new `lui_ocaml_selection_changed(node, anchor, head)` C ABI export. The legacy Apple event callback uses event kind `23` with a JSON payload containing `anchor` and `head`. `LUIEvent` has a new `selectionChanged` case, so downstream Swift code with exhaustive switches over backend events must handle that case; applications that do not enable selection tracking require no other migration.

### Native textarea Return inserts multiline text

In the experimental native host, Return inside a `textarea` now inserts a newline unless `submit-on-enter` is set or a Ctrl/Meta modifier requests submission. Shift+Return still inserts a newline when submission is enabled. Read-only textareas remain unchanged. This corrects editing behavior without any wire or constructor migration. Applications that want the old single-line submit behavior can opt in explicitly, for example `textarea ~submit_on_enter:true ~on_submit:save []`. Direct consumers of the experimental Win32 `next_event` interface no longer receive a carriage-return character event after Return key-down; handle Return through the existing key-down event instead.

### Apple extension callbacks follow their retained event source

`LUIAppleExtensionViewContext.emit` ignores callbacks whose originating
extension has been removed or replaced, including after a snapshot reuses a
node ID. This also applies to `emit(on:…)` and to contexts derived with
`context(of:)`. Deferred context events are discarded if the source or the
selected target is replaced before delivery. Current contexts still validate
event names and payloads. There are no signature or wire changes.

For example, an async native editor callback can capture the context passed to
its view factory and call `try context.emit(name: "selection-changed")`. After
snapshot recovery, use the replacement view's context for new work and dispose
the old view's observers through the platform lifecycle.

### Android sheet hardware back is event-only

Android modal sheets no longer let Material dismiss the native sheet before
the application handles hardware Back. Back now emits the sheet's existing
`dismiss` event while the native sheet remains visible; the application model
decides whether to remove the sheet, navigate inside it, or ignore the event.
An expanded sheet with a medium detent still collapses to that detent before
a later Back emits `dismiss`. Outside presses and swipe dismissal are
unchanged. Applications already handle `sheet ~on_dismiss` by updating their
model, so no code migration is required; handlers that assumed every Back
event meant close should perform their own hierarchical back navigation before
removing the sheet.

### iOS window-backed virtual lists use measured row heights

The legacy virtual list window protocol keeps the same row and visible-range
properties. On iOS, a list using window metadata lays out the mounted rows
directly and uses measured heights or the configured item extent for offscreen
spans. This removes the second layer of height estimation inside the scroll
view. An appearance-based pagination marker fires when it intersects the
keyboard-aware visible viewport. The pinned editor retains its native view
appearance lifecycle in its overlay. Cached heights are reused at the
viewport width they were measured at.

No wire changes are required. For example, a list with rows 0–31 mounted can
still set `data-scroll-index=500` and a new `data-scroll-key`. The list aligns
the estimated position first and requests that row through visible-range
tracking, even while the row is outside the mounted window. The index must
be within the source's current logical count. An out-of-bounds request can be
applied later when a source update makes the index valid.

### Apple flow and box containers resolve their own alignment guides

Apple row, column and box containers no longer merge descendant explicit
alignment guides for ordinary or custom alignments. This avoids recursive
child placement during alignment resolution. Flow containers still forward
first and last text baselines through their non-positioned children. Box
containers use their implicit guides, including baselines. The wire API and
ordinary layout defaults are unchanged. Native integrations that previously
attached a custom `.alignmentGuide` to a descendant should attach it to the
container instead; for example, move `.alignmentGuide(.leading) { _ in 8 }`
from a row's child to the row's root view.

### Native headless frames use simulated time

The macOS native window driver's `--headless N` mode now advances application,
animation and input clocks at a simulated 60 Hz per window instead of sampling
wall-clock execution time. For example, repeated `--headless 6 --windows 2` runs
now produce identical checksums even when a window contains an animated drawer.
Animated headless checksums may change; interactive timing and wire contracts
are unchanged. No application migration is required.

### Web link URL updates preserve authored targets

Updating a link's URL preserves its authored ``~target:`self_`` or
``~target:`blank``, including reactive URL updates. Previously the Web renderer
incorrectly replaced an authored target with `_blank` when only the URL changed.
Links without an authored target retain their existing Web default of `_blank`.
No constructor or wire changes are required; internal links should continue to
use ``link ~url ~target:`self_ []``.

### Apple nested flow measurement

Apple flow containers now reuse native stack measurements for identical proposals
until SwiftUI invalidates the layout cache. This prevents repeated horizontal and
vertical stack probes from multiplying through deeply nested containers. An
unspecified dimension remains distinct from zero or infinity. Child and layout
changes invalidate measurements; absolute children remain excluded from intrinsic
flow sizing and retain their existing positioning and paint order.

No public API, wire property, default or event contract changes. Downstream code
such as `row [column [row children]]` needs no migration or depth limit; update the
Apple backend dependency without changing the view tree.

### Shared typed slot appearance

`menu_item`, dropdown surfaces and items, toolbar controls and toolbar text
accept one optional `~style:Slot_style.t` argument. Their ordinary constructors
accept the same value. The individual appearance arguments added earlier in
this PR, including their signal twins, have been removed from constructors.
Pre-existing constructor properties are unchanged.

Build appearance once with `Slot_style.make`: `font_size`, `font_weight`,
`font_family`, `font_style`, `line_height`, `letter_spacing`, `text_decoration`,
`white_space`, `text_overflow`, `overflow`, `hover_background`, `hover_foreground`,
`focus_within_background`, `focus_within_border`, `focus_shadow`, `shadow`,
`collision_padding`, `cursor`, `user_select`, `disabled_opacity`,
`pressed_opacity`, `hover_opacity` and `max_height_viewport`. Typed signal twins
are centralized in this builder only. Inside a style, current signal values win
over static values and updates retain the node. Sources are borrowed; reactive
derivations are created and owned at each mount through the PPX's style-scoping
adapter. Omitted properties, an empty style and an omitted style preserve defaults.
`Slot_style.scoped` is the PPX adapter; views should use `reactive` rather than
calling this adapter directly.

`Slot_style.merge base override` is right-biased per property, including signal
bindings: an overridden base binding is not installed. A style may only contain
properties admitted by its target's existing wire kind. Reactive projections
are deferred per property, so merging does not evaluate a replaced projection.
The PPX passes the property's wire identifier to `Slot_style.scoped`; its
callback must produce exactly that one property's binding.
Unsupported properties are rejected before any style bindings are installed;
for example, collision
padding belongs on a dropdown surface, not a toolbar button.

```ocaml
let menu =
  let surface_style = Slot_style.make ~shadow:"0 4px 6px black"
    ~collision_padding:5. ~font_size:"14px" ~line_height:"20px" ~overflow:`auto () in
  menu_trigger ~text:"Actions" ~label:"Actions"
    (dropdown_menu ~style:surface_style
       [dropdown_menu_item ~text:"Open" []])

let actions selected = toolbar ~label:"Actions"
  [toolbar_button ~text:"Copy"
     ~style:(Slot_style.make ~font_size:"12px" ~line_height:"16px"
       ~hover_foreground:(reactive (fun active ->
         if active then "primary" else "foreground") selected) ()) []]
```

Restricted slot capabilities are unchanged: ordinary views cannot become toolbar
or dropdown slots through post-mount decorators. Use the typed constructors and
their existing reactive/scoped adapters instead. JSON adapters and view-contract
metadata keep the same flat static appearance keys, including ordinary and
toolbar buttons with text or icons. These keys are decoded through the shared
style builder. No wire properties, admission rules, defaults or events changed.
Web and SDL/native draw these existing appearance
channels; Apple and Android retain native control/menu styling where their
renderers do not consume them, as described below for menu items.

Move ordinary-view post-mount styling into a typed style rather than erasing
or casting its restricted capability:

```ocaml
dropdown_menu
  [ dropdown_menu_item ~text:"Open"
      ~style:(Slot_style.make ~font_size:"0.875rem"
        ~line_height:"1.42857" ~hover_background:"muted"
        ~focus_shadow:"inset 0 0 0 2px blue" ()) [] ]
```

These are wire-level properties, not a promise of identical native menu
styling on every renderer:

- Web applies the typography and interaction properties to menu-item DOM
  nodes through its text styles and appearance channels.
- SDL/native applies them through its common text and appearance renderer
  (`platform/native/lui_paint`), independently of OS-native menus.
- Apple SwiftUI native menus keep platform menu-label typography.
  `LUINativeMenuActions.itemLabel(for:)` builds a native `Label`/`Text` without applying
  the item's typography or hover/focus overrides.
- Android Material menu rows keep their native typography and state chrome.
  `LuiMenuItem` derives text style from Material/style classes rather than
  the item's typography properties, and neither it nor `luiChrome` consumes
  the hover/focus overrides.

The new menu-label typography and interaction overrides are currently drawn
by Web and SDL/native only. Apple and Android still receive the properties;
applications must not rely on them changing native menu labels there.

Web's default menu highlight honors each authored appearance channel
independently. A foreground-only hover override preserves the default
highlight background; a focus-background-only override wins on keyboard
focus without requiring a hover background. An authored focus background
keeps the item's normal foreground unless an
active foreground channel overrides it, rather than assuming an inverted
highlight background:

```ocaml
dropdown_menu_item ~text:"Open" ~style:(Slot_style.make ~hover_foreground:"red" ()) []
dropdown_menu_item ~text:"Save" ~style:(Slot_style.make ~focus_within_background:"muted" ()) []
```

### Apple row intrinsic text priority

Non-growing `text`, `heading`, and `paragraph` children in Apple rows now
retain intrinsic width ahead of growing siblings, without requiring
`single-line`. For example, `row [button ~grow:1.0 ~text:"Tab" [];
text ~value:"✓" []]` keeps its trailing glyph visible. No wire or caller
changes are required. Flexible containers keep their existing priority;
growing text still shares the growing-child priority. Explicit `single-line`
priority is unchanged. Android and web layout are unchanged.

### Foreground accent ink compatibility

`primary` and `accent` in a foreground slot retain their accent ink color;
they are not remapped to `primary-foreground` or `accent-foreground`. This
restores pre-ADR-0007 heading and icon contrast, including Android light
themes where `onPrimary` is white. Theme overrides for `primary` and `accent`
continue to select that ink on native backends. Explicit `*-foreground` values remain available
for content painted on a corresponding filled control.

Container and surface tokens such as `surface`, `card`, `secondary` and
`muted` still resolve to their ink counterparts in foreground slots. For
example, keep `text ~foreground:"primary" ~value:"General" []` for an
accent-colored heading, and use `~background:"primary"` with
`~foreground:"primary-foreground"` for text on a primary fill. Background
and border resolution is unchanged on all backends.

Web separates accent ink from its neutral accent fill: `foreground:"accent"`
uses `--lui-accent-ink` (`#1d4ed8` in light mode, `#93c5fd` in dark mode,
including system dark mode). These defaults meet 4.5:1 contrast against
background, secondary and accent fills. The fill tokens are unchanged;
`foreground:"primary"` still uses primary ink. Web themes can customize
`--lui-accent-ink` on their `[data-kb-theme]` scope independently of
`--lui-accent`. For example, use `--lui-accent-ink: #1d4ed8` for blue text
while keeping a pale neutral accent fill.

### Dynamic platform tweak attachment order

Anchorless dynamic segments now reconcile child edges from descendants to
ancestors. A platform tweak's child is attached before the tweak is inserted
into its parent, including on `if_` visibility changes. This preserves the
host's exactly-one-child validation for nested tweaks and avoids rejected
batches on Apple and Web. No application API changes are required; use the
same `if_ ~test` around a tweaked subtree on initial mount and later toggles.

### Phase 4 review: explicit sections in form sheets

`Ui.form_sheet` now supplies an inset-grouped list as its content container,
so `Ui.form_section` nodes have an admitted list parent. Apple navigation forms
consume these explicit sections, render their header/footer slot content, and
keep one native row per supplied control. Existing heading-based raw
`Lui_element_combine.form_sheet` content remains supported unchanged.

Outside a form sheet, place `Ui.form_section` inside an `Elements.list`, not
directly inside a column. Gallery's Card example uses this admitted list parent.

An authored list with appearance, scroll-completion, or visible-range callbacks
keeps its own renderer rather than being flattened into the native form. Apple
uses `appear-enabled`, `pointer-enabled` (also enabled by the scroll callbacks),
and `track-visible-range` to preserve that lifecycle and event delivery.

### Phase 4 review: role-independent Apple text truncation

Apple now applies the single-line limit to `heading`, `paragraph` and `label`
when `~truncate:true` is supplied without `~role`. Their existing default
typography and heading accessibility behavior are preserved.

### Phase 4 review: row content in form sections and data lists

`Ui.form_section` and `Ui.data_list` isolate supplied content inside a flow
container within each native row. Passing an existing `list_item` or
`settings_row` no longer creates a direct nested list-item pair, which Apple
interprets as a collapsed disclosure. Existing row callbacks remain on the
supplied row; no toggle handler or migration is required.

## ADR 0007 Phase 4: tokens, semantic text and additive composites

`Lui.Ui` keeps **all** existing low-level context/node exports, with the same
types and meanings. It adds semantic composites; it does not replace `Ui.text`,
`Ui.row`, `Ui.column`, `Ui.toolbar`, `Ui.card` or `Ui.panel`.
`Lui.Raw = Lui_ui` is the long-term home for low-level helpers. New application
views should use `Lui.Elements` primitives and `Lui.Ui` composites.
No new composite name collides with an existing low-level export: the semantic
toolbar is `nav_bar`/`action_toolbar`, and stacks are `hstack`/`vstack`.
Existing `Lui_element_combine` entry points remain unchanged.

### Typed tokens

`Lui.Tokens` (also `Lui.Ui.Tokens` and `Lui.Elements.Tokens`) exports:
- `color`: background, surface, surface_raised, card, foreground,
  muted_foreground, primary, secondary, accent, muted, destructive, warning,
  success, info, border, input, ring, glass, bar, transparent, hex of int,
  token of string;
- `space`: none, xs, sm, md, lg, xl, page, px of int;
- `radius`: none, sm, md, lg, xl, full, px of int;
- `text_role`: display, title, headline, subheadline, body, caption, footnote, code.

These are closed polymorphic variants. Semantic colors and roles encode to the
Phase 2 canonical vocabulary (`surface_raised` becomes `"surface-raised"`).
`color_value` retains custom nonblank `token` strings; blank tokens become
transparent. Hex values are clamped to unsigned 32-bit and emitted as RGB/RGBA
hex strings. `space_value` resolves none/xs/sm/md/lg/xl/page to
0/4/8/12/16/24/16 logical units; `radius_value` resolves
none/sm/md/lg/xl/full to 0/4/6/8/12/9999. Explicit `px` escapes clamp at zero.
These numeric authoring recipes do not change the backend-native Phase 2 theme
lookup tables (whose platform metrics can differ).

Existing numeric/string primitives are source-compatible. Convert at their
boundary rather than reintroducing literals:
```ocaml
let open Lui.Elements in
column ~padding:(Lui.Tokens.space_value `page)
  ~background:(Lui.Tokens.color_value `surface)
  ~corner_radius:(Lui.Tokens.radius_value `lg) [text ~role:`body ~value:"Hello" []]
```

### Container defaults

Card and panel now have **host/wire-kind defaults**, including nodes built
through raw helpers or JSON: vertical, stretching flow, gap md (12), card
padding lg (16), panel padding md (12). Explicit gap/padding/axis props still
override defaults, including zero. Apple/Android card padding changes from
24 to 16; Web card padding changes from 24 to 16. Panel gains padding.
Use stack/overlay for intentional overlap, not card/panel.

`Ui.hstack ?key ?accessibility_identifier ?gap:space ?padding:space
?cross ?main children` emits a Row with center cross-axis, sm gap and min-width
zero. `Ui.vstack` has the same arguments, emits a Column with stretch
cross-axis, md gap and min-height zero. These are constructor recipes, not new
wire kinds. Their Web direct children also get min-width/min-height zero.

Read-only mobile audit: searched every
`/home/ubuntu/repos/mobile/shared/src/logseq/view*.ml` for card/panel constructor,
raw helper, qualified and aliased uses. **No card or panel nodes are constructed,
so no mobile call site's appearance changes due to these defaults.**
The card-named surfaces are actually columns and retain their explicit styling:
- `view_flashcards.ml:57`: flashcard question column;
- `view_settings.ml:575,606`: general settings columns;
- `view_query.ml:971`: gallery card column, explicit gap 10/padding 16,
  secondary background, border 1/radius 12.
`view.ml:17` only registers the "card" theme token; it is not a container.
No mobile files were edited. This is a source audit, not a mobile visual check.

Repository Gallery's Card example now demonstrates direct vertical children;
its implicit card padding changes to 16. Explicitly padded examples keep their
padding. Multi-child surfaces now flow instead of overlapping across all hosts.
The Phone Card baselines include these defaults, the headline role, and the
semantic-form example; their existing pixel budgets are unchanged.

### Typography and truncation

`text`, `heading`, `paragraph`, `label` (and the toolbar text lift) add
`?role:Lui.Tokens.text_role` and `?truncate:bool`.
Role adds a canonical typography class while preserving caller classes.
Explicit font properties remain overrides. Roles do not replace italic/oblique
`font_style`. Truncation, when true, emits nowrap, ellipsis, hidden overflow,
line-clamp 1 and min-width 0; it wins over conflicting explicit overflow/clamp
properties. False/omitted leaves existing behavior unchanged. No new wire
properties are introduced.
These are OCaml authoring conveniences; JSON/EDN continues to use the canonical
style-class and overflow properties rather than new role/truncate wire fields.
```ocaml
text ~role:`caption ~truncate:true ~value:(reactive title_signal) []
```

### Composite entry points

All existing `Lui_element_combine` composites are also available from `Lui.Ui`:
composer and attachment/send helpers, sidebar and sidebar_section, toolbar_item
and action_toolbar, settings_section, empty_state, loading, confirm_dialog,
feedback_banner, buttons, navigation/menu helpers. Their existing typed callbacks,
borrowed signal ownership and native presentation recipes are retained.
`confirmation` aliases `confirm_dialog`.

New entry points (content is `Lui.Elements.t`; optional keys omitted below):
```ocaml
Ui.page ~title ?navigation ?actions content
Ui.section ?title ?footer content
Ui.form_section ?title ?footer content
Ui.form_field ~label ?help ?error control
Ui.data_list ~label ?empty content
Ui.nav_bar ~title ?leading ?trailing ()
Ui.form_sheet ~title ?on_dismiss ?cancel ?confirm ?confirm_disabled content
```
Page uses a padded vertical stack with a title or supplied navigation and optional
footer actions. Section uses semantic heading/body/footer typography. Form_section emits native
list-section header/footer slots and typed rows.
Form_field places its label above the control; error takes precedence over help.
Its optional `help_signal` and `error_signal` carry `string option` values,
override the corresponding static value, and are borrowed. Reactive validation
updates only the message, retaining the mounted control and its editing state:
```ocaml
Ui.form_field ~label:"Name" ~error:(reactive Model.name_error model_s)
  (text_field ~placeholder:"Name" [])
```
The Ui form-sheet wrapper also accepts `confirm_disabled_signal` for
`~confirm_disabled:(reactive predicate model_s)`; the existing direct
`?confirm_disabled:bool Signal.signal` parameter remains supported.
Data_list emits a native inset-grouped list with a header slot and list-item rows;
an optional empty view is used only when content is empty. Nav_bar emits an
existing Toolbar with navigation placement; leading/trailing children must have
the existing `toolbar_el` capability. Form_sheet wraps the existing sheet recipe,
including navigation-form presentation and cancellation/confirmation toolbar
metadata. The legacy `Lui_element_combine.form_sheet ~content ()` signature is
unchanged; only the newly added Ui entry point takes a final content list.

These recipes use existing kinds and admitted presentation metadata, so Apple
selects native navigation/sheet/list chrome, Android keeps native Material
controls and Web keeps existing toolbar/list/dialog semantics. Public composite
signatures expose no raw classes or platform-specific dimensions. Internal
recipe classes are implementation details. No changes to wire schema/version
or event payloads are required.


## Unreleased: Apple plain-list row backgrounds

Apple `list ~style:\`plain\` rows and list surfaces now keep the transparent
background used by SwiftUI plain lists and the Web backend instead of being
filled with the theme `surface`/`background` colors. The native scroll
background is hidden for plain lists even when no theme background is present.
Chat/transcript surfaces can therefore supply one continuous backdrop behind
the whole list. Grouped and inset list styles keep
the theme surface row treatment. Applications that depended on filled plain
rows should set an explicit background on the row content.

## Unreleased: Child capabilities and anchorless segments (ADR 0007 Phase 3c)

`keyed_input_group_actions` is removed: an input group admits at most one
actions container. Keep `input_group_actions` as the single `~actions` value
and put keyed content inside it instead:

```ocaml
input_group
  ~actions:(input_group_actions
    [keyed ~source:actions ~key:action_id ~cmp:String.compare ~mount:action_button])
  (textarea [])
```

`if_input_group_actions` still permits an absent or single container;
`reactive_input_group_actions` switches a single container in place.

Experimental EDN `:if` and `:platform` branches use the generated ordinary-view
compatibility rules when unifying their results. For example,
`[:if true [:dropdown-menu] [:column]]` is accepted in an ordinary view slot,
just like explicitly lifting the dropdown with `dropdown_menu_view` in OCaml.
Restricted slots still check every branch against their own child capability.

Restricted parents now take abstract slot elements, not arbitrary `t` children:

| Parent | Child type | Builders |
| --- | --- | --- |
| `toolbar` | `toolbar_el` | `toolbar_button`, `toolbar_icon_button`, and a `toolbar_` builder for every admitted control, text, spacer, divider and menu |
| `dropdown_menu`, `menu`, `submenu` | `dropdown_menu_item_el` | `dropdown_menu_item`, `dropdown_menu_trigger`, `dropdown_menu_submenu`, `dropdown_menu_divider`, `dropdown_menu_separator` |
| `context_menu` | `context_menu_item_el` | `context_menu_item`, `context_menu_separator` |
| `list_section` | `list_section_item_el` | `list_section_item` |
| `tree` | `tree_el` | `tree_row`, `tree_column`, `tree_panel`, `tree_card`, `tree_box`, `tree_list_item`, `tree_virtual_list` |
| `menu_trigger` | one mandatory `dropdown_menu_el` | `dropdown_menu` (not a list) |

`reactive_dropdown_menu` can replace a trigger's single dropdown. There is no
`if_dropdown_menu` or `keyed_dropdown_menu`: those could violate its mandatory
single-child cardinality. Conditionally render or key the enclosing trigger
instead, using its parent's slot adapter.

Ordinary leaf constructors remain available with their existing signatures.
Slot builders keep their ordinary constructor's properties and children, except
`context_menu_item`: it requires `~on_press`, ends in `()`, and has no children.
Its only metadata is text, icon, foreground, variant, selected/checked,
disabled (encoded as enabled), accessibility identifier, and press enablement.
Their existing signal twins are supported. Submenus, arbitrary styling and raw
event callbacks cannot be passed to a context-menu item.

```ocaml
toolbar ~label:"Actions"
  [toolbar_button ~text:"Save" ~on_press:save []];
menu_trigger ~text:"More"
  (dropdown_menu [dropdown_menu_item ~text:"Open" ~on_press:open_document []]);
context_menu [context_menu_item ~text:"Delete" ~on_press:delete ()]
```

Use `keyed_toolbar`, `if_toolbar`, `reactive_toolbar`, and their corresponding
`*_dropdown_menu_item`, `*_context_menu_item`, `*_list_section_item` and `*_tree`
adapters to retain a slot's capability across dynamic branches. Matching
`if_*`, `reactive_*` and `scoped_*` adapters are also available for the existing
restricted slots. `reactive_dropdown_menu` preserves the single menu capability;
there is deliberately no keyed/conditional menu adapter that could violate
`menu_trigger`'s cardinality. Use `dropdown_menu_view` to display a dropdown menu
as an ordinary overlay child. Composite menu actions now take typed dropdown
entries too.

```ocaml
toolbar ~label:"Actions"
  [keyed_toolbar ~source:items ~key:Fun.id ~cmp:Int.compare
     ~mount:(fun item ->
       if_toolbar ~test:visible
         (toolbar_button ~text:(reactive string_of_int item) []))]
```

Nested dynamic branches now mount directly against the existing parent, without
an intervening `Box display=contents`. Each branch owns a range, including empty
and multi-node ranges; toggles and keyed reorders preserve surrounding static
siblings. Root-level dynamics still need a transparent box when no parent exists.
Error boundaries retain their recovery anchor and checkpoint behavior. Code or
tests inspecting wire trees must no longer expect nested dynamic anchor nodes.
No wire operation or host protocol encoding has changed.
The experimental EDN renderer keeps its existing wire constructor names and
checks their child kinds against the same generated slot capabilities.

## Unreleased: Typed event callbacks (ADR 0007 Phase 3b)

Element callbacks now receive their payload rather than a raw protocol event.
Wire events and their constructor order are unchanged. The handwritten element
interface is checked against schema-owned callback contracts; payload decoders
and record/variant definitions are generated from those contracts and protocol
field types.

| Callback family | Argument |
| --- | --- |
| Press, long/double press, submit, dismiss, appear, load, pointer enter/leave, ordinary change | `unit` |
| Input, picked | `string` (picked retains the host's encoded batch; use `Lui_picked_files.decode`) |
| Toggle, focus-within | `bool` |
| Slider change, value-changed, split resize | `float` |
| Press-detail, pointer down/up/move/cancel, context-menu | `pointer_detail` |
| Toggle-detail | `{ checked : bool; modifiers : int }` |
| Navigate | `Previous | Next | Key of navigation_key` |
| Navigation-key | `{ key : string; shift : bool }` |
| Scroll-completed | `{ token : int; outcome : string }` |
| Visible-range | `Range of { first : int; last : int } | Edges of { at_start : bool; at_end : bool }` |

The records and variants are exported by `Lui_elements`. Range and edge records
have named types `range` and `scroll_edges`. Radio's `on_toggle` press fallback
receives `true`, the checked value of a selected radio.

```ocaml
(* Before *)
text_field ~on_input:(function
  | Lui_protocol.TextChanged (_, value) -> save value
  | _ -> ()) []
(* After *)
text_field ~on_input:save []
button ~text:"Save" ~on_press:(fun () -> save draft) []
checkbox ~on_toggle:(fun checked -> set_checked checked) []
slider ~label:"Volume" ~value:0.5 ~on_change:set_volume []
button ~text:"Inspect"
  ~on_press_detail:(fun detail -> inspect detail.x detail.y detail.modifiers) []
text_field ~on_navigate:(function
  | Previous -> previous ()
  | Next -> next ()
  | Key { key; shift } -> navigate key shift) []
```

`press send action` now returns `unit -> unit`; `on_input send wrap` returns
`string -> unit`. Existing uses of these helpers need no call-site change.
Composite and AI component callbacks use the same payloads, including unit
callbacks for attach/send/remove/confirm/cancel and string callbacks for picked.
Suggestion-list selection receives the selected item and `unit`.

Use `on_press_detail` instead of matching pointer details inside `on_press`.
Where full protocol events, press modifiers, virtual-window/retention metadata,
or extension events are needed, `Lui_elements.on_event` and `Lui_ui.on_event`
remain raw escape hatches:

```ocaml
fun context parent ->
  let node = button ~text:"Inspect" ~on_press:(fun () -> ()) [] context parent in
  Lui_elements.on_event context node Lui_elements.is_press (function
    | Lui_protocol.PressModifiers (_, modifiers) -> inspect_modifiers modifiers
    | _ -> ());
  node
```

Non-finite numeric values and pointer coordinates are malformed typed payloads:
the runtime logs `LUI event: malformed ... payload; skipping handler` on stderr
and skips the typed callback without raising. Unrelated events do not call the
handler. Exceptions raised by application callbacks retain existing error-boundary
semantics.

## Unreleased: Text buttons and accessible icon buttons

`button` now requires `~text:string`. Its `button_size` is closed to
`` `default | `sm | `lg ``; other controls retain their existing sizes.
`?text_signal` remains supported and overrides the initial text. Reactive
text keeps the existing authored syntax:

```ocaml
button ~text:"Save" ~on_press:save []
button ~text:(reactive caption) ~on_press:save []
```

Replace icon-only calls with `icon_button ~icon ~label`; both arguments are
mandatory, and `label` is the accessible name, not visible text:

```ocaml
(* Before *)
button ~icon:`plus ~label:"Add attachment" ~size:`icon children
(* After: keep the same children list, including menus/custom content. *)
icon_button ~icon:`plus ~label:"Add attachment" ~size:`icon children
```

`icon_button` accepts the same styling, variant, disabled state, callbacks,
icon signal, tooltip and shortcut options as `button`, but no text/text signal.
Its `control_size` also includes `` `icon ``. Both constructors keep the
existing defaults and emit the same `Button` wire kind; no wrapper or new
backend kind is introduced. Composite glass actions choose the appropriate
constructor based on whether visible text is present. The transparent file
preview hit target now has meaningful transparent text rather than no text.

JSON keeps `"kind":"button"`: with `text` it uses the text constructor;
without `text` it requires both `icon` and `label` and uses `icon_button`.
Host accessible-name validation remains: mandatory OCaml strings can still
be empty, and a reactive text signal can become empty. Missing arguments are
compile-time errors, but empty accessible names still need runtime validation.

## Unreleased: Resilient JSON positioning and sizing conflicts

Conflicting JSON inputs now normalize deterministically and log diagnostics on
stderr through the same path as runtime boundary/duplicate-key diagnostics:

- A valid `anchor` side wins over `x`/`y` point positioning.
- `anchor-target` wins over `anchor-rect` (the losing rectangle is not parsed).
- Without an anchor side, orphan anchor sources are ignored; a complete point
  wins, otherwise Cover is used. An incomplete point also falls back to Cover.
- Split `first-width` wins over fractional `value`.

For example, `{"kind":"split","value":0.25,"first-width":246}` emits only
`first-pane-width=246` and logs the discarded fraction. Conflicts no longer
raise. Invalid winning rectangle data still follows the existing validation.

## Unreleased: Closed vocabularies and exclusive modes (ADR 0007 Phase 3a, step 3)

The typed element API replaces the following open strings/integers with closed
polymorphic variants. Existing valid wire values are unchanged:

| Parameter | Type and values |
| --- | --- |
| heading level | `heading_level`: `` `h1 `` through `` `h6 `` (still encoded as integers 1–6) |
| toolbar placement | `toolbar_placement`: `` `automatic `bottom `navigation `principal `primary_action `secondary_action `status `confirmation_action `cancellation_action `destructive_action `top_bar_leading `top_bar_trailing `` |
| sheet sizing | `sheet_sizing`: `` `form `fitted `page `` |
| font_style | `` `normal `italic `oblique `` |
| white_space | `` `normal `nowrap `pre_wrap `pre_line `` |
| text_overflow | `` `clip `ellipsis `` |
| overflow | `` `visible `hidden `auto `` |

Signal twins use the same types. Underscores still encode as hyphens, e.g.
`` `pre_wrap `` becomes `"pre-wrap"`. Replace `~level:2` with ``~level:`h2``,
`~sizing:"form"` with ``~sizing:`form``, and `~white_space:"pre-wrap"` with
``~white_space:`pre_wrap``.

The shared `element_tag` type is replaced by exact per-kind `as_` types:
`phrasing_tag` on text (Span, Em, Strong, B, I, U, S, Del, Mark, Small, Code,
Kbd, Sub, Sup, Pre); `heading_tag` on heading (H1–H6); `paragraph_tag` on
paragraph (P, Span, Div, Pre); `label_tag` on label (Label, Span, Div);
`list_container_tag` on column (Div, Ul, Ol); and `row_tag` on row (Div, Li).
Tag names remain polymorphic variants, so valid literal calls are unchanged.
Annotations using `element_tag` must adopt the appropriate family type.

### Popover positioning

Replace `at`/`at_signal`, `anchor`, `anchor_target`, `anchor_rect`,
`anchor_alignment`, `anchor_offset`, and `anchor_alignment_offset` with one
`target` (or reactive `target` / low-level `target_signal`):

```ocaml
popover ~target:(At (10., 20.)) []
popover ~target:(Anchor {
  side = `below; source = Target "filter-trigger";
  align = `start; offset = 8.; align_offset = 0.
}) []
popover ~target:(reactive (fun (x, y) -> At (x, y)) position) []
```

`Cover` is the unchanged no-anchor default. `Anchor.source` is `Parent`,
`Target identifier`, or `Rect {x; y; width; height}`. A rectangle keeps the
existing space-separated float encoding. Choose the alignment and offsets
explicitly in an Anchor record. Mode/source changes remove stale properties,
including when switching back to Cover. Native demos previously specified an
invalid point-plus-anchor combination; they now use the intended below-parent
anchor. `dropdown_menu` and tooltip positioning APIs are unchanged.

### Split sizing and motion

Replace `value`/`value_signal` and `first_width`/`first_width_signal` with
`sizing`/`sizing_signal`. Use `Fraction value` or `First_width pixels`:

```ocaml
split ~sizing:(First_width 246.) (column []) (column [])
split ~sizing:(reactive (fun value -> Fraction value) fraction)
  ~motion:{duration_ms = 180; easing = `standard; origin = None}
  (column []) (column [])
```

Omitting sizing now emits **Fraction 0.5**, including on Apple, which requires
exactly one sizing mode. Reactive mode changes remove only the opposite sizing
property; publishing an unchanged sizing value emits no patches. `motion` groups the former `resize_duration`, `resize_easing`, and
`resize_origin`. Omitted motion retains instant resizing (duration 0, implicit
standard easing, no origin). Positive duration emits the chosen easing and
optional origin. Non-positive duration means instant resizing: duration is
clamped to zero and easing/origin are omitted to keep the batch valid.

Language-neutral view contracts retain flattened wire fields for positioning,
sizing, and motion. The JSON renderer translates its existing flat inputs to
the new sum types and normalizes conflicting modes/sources as described above. Newly closed JSON enum inputs reject unknown values.

## Unreleased: Mandatory element values (ADR 0007 Phase 3a, step 2)

The following constructor labels are now required:

| Constructor | Required labels |
| --- | --- |
| icon | name |
| slider | label, value |
| progress | value |
| sheet, accordion | title (renamed from text) |
| toolbar, radio_group, tree, bottom_tabs | label |
| stepper | active |
| step | text |
| timeline_item | title |
| bottom_tab | title, on_press |

Supply a meaningful accessible label/title rather than an empty placeholder.
For `sheet` and `accordion`, rename `text`/`text_signal` to `title`/`title_signal`.
Their wire property remains `text`; other constructors' text parameters are
unchanged. `form_sheet` already takes `title` and needs no caller change.

Existing signal twins remain optional. The required static value initializes
the property; a supplied signal wins on mount and subsequent publications.
For example:

```ocaml
slider ~label:"Volume" ~value:0.5 []
sheet ~title:"Settings" [text ~value:"Preferences" []]
accordion ~title:"Details" [text ~value:"More information" []]

(* Both required initial value and signal binding are supplied by the PPX. *)
slider ~label:"Volume" ~value:(reactive volume) []
progress ~value:(reactive (fun completed total -> completed /. total)
                   completed total) []
```

For mandatory reactive labels, `lui_ppx` evaluates the signal expression once,
reads its current value with `Signal.sample`, and supplies both `~x` and
`~x_signal`. Mapped signals retain their existing mount-owned lifetime. The
mandatory labels live in `schema/components.json`; generated PPX metadata and
the interface contract test consume that declaration. Optional reactive labels
still lower to the signal argument alone.

The JSON-view renderer also requires these data values (sheet/accordion titles
continue to use the wire key `text`). A bottom-tab JSON node requires an `id`
to route its required press callback. Missing required JSON data now raises
`Invalid_argument` naming the missing constructor parameter instead of mounting
an incomplete node. Data-only typed view contracts mark required properties too.

## Unreleased: Admission-safe element parameters (ADR 0007 Phase 3a, step 1)

`Lui_elements` constructors now expose only properties and events admitted by
`Lui_protocol` for their node kind. Unsupported optional parameters are removed,
including their `_signal` twins wherever present. `key` remains reload metadata;
`toggle_button`/`menu_item` keep `checked` (an alias for `selected`), and `radio`
keeps `selected` (an alias for `checked`). Required values, vocabulary types,
event payload types, and child types are unchanged in this step.

The following sets abbreviate the removed property parameters:

```text
A = gap, main, cross, columns
P = padding, padding_horizontal, padding_vertical
M = margin, margin_horizontal, margin_vertical,
    margin_top, margin_right, margin_bottom, margin_left
D = width, height, min_width, max_width, min_height, max_height
B = background, foreground, border_color, border_width, corner_radius
F = container_relative_frame, container_relative_frame_inset
U = A + grow + P + M + D + B + F + style_class + data_attrs
```

`+` combines sets; `-` excludes names. Every listed name also removes its signal
twin if the old constructor exposed one.

| Constructor family | Removed properties |
| --- | --- |
| row, column, panel, card, box, button, radio, checkbox, popover | columns |
| stack, overlay, view_that_fits, bubble, text, heading, paragraph, label, toggle_button, toggle, slider, number_stepper, textarea, switch_, spinner, icon, table_cell, resizable, status_bar, file_image | A |
| edge_inset, scroll, select, combobox, dropdown_menu, split | main, cross, columns |
| alert | A + text_alignment |
| radio_group, progress, divider, separator, spacer, image, media_surface, table | A + foreground |
| text_field, secure_field, input, search_field | A + submit_on_enter |
| list, virtual_list, tabs, button_group, toggle_group, breadcrumb, pagination | columns, foreground |
| bottom_tabs | A + P + M + B + F |
| bottom_tab, stepper, step, timeline_item, file_picker | U |
| context_menu | U + disabled |
| menu_item | columns, role, tree_level, expanded |
| list_item, link | gap, columns |
| avatar | A + grow + P + M |
| timeline | U - gap - grow |
| input_group | U - grow - width - height - min_width |
| input_group_actions | U - gap |
| accordion | U - height - style_class |
| table_row | main, cross, columns, foreground |
| tree | main, cross, columns, foreground, role, tree_level, expanded |
| dialog | main, cross, grow, columns + F |
| drawer, sheet | A + grow + B + F + min_width, max_width, min_height, max_height |
| tooltip | U - F |
| toast | A + grow + B + D + F |
| toolbar | main, cross, grow, columns, padding_horizontal, padding_vertical + M + foreground, border_color + (D - height) + F |
| kbd | A + M + F |

No property parameters were removed from grid, menu_trigger, menu, submenu,
list_section, swipe_actions, swipe_action, or file_preview.

| Constructor | Removed event parameters |
| --- | --- |
| toggle_button | on_press |
| select | on_input, on_submit |
| dropdown_menu | on_press, on_input, on_submit |
| menu_item | on_input, on_submit, on_dismiss |
| list_item | on_input |
| tree | on_press, on_change, on_toggle, on_press_detail, on_pointer_down, on_pointer_up, on_context_menu |

Move layout/styling to a container that admits it, and wire callbacks on the
interactive children rather than the owning collection. For example:

```ocaml
(* Before: gap is not a Text property. *)
text ~gap:8 ~value:"Status" []

(* After: keep spacing on an admitted layout container. *)
row ~gap:8 [text ~value:"Status" []]
```

`context_menu` keeps its platform menu surface and item styling; it no longer
accepts arbitrary surface decorations. The Windows demo drops its rejected
background/border/radius/padding arguments, retaining menu items and their
foreground colors and using the host's standard menu decoration. Do not put a
generic box inside a context menu: its child-kind contract still applies.

`apply_universal` is now internal, not a public low-level styling escape hatch.
Use admitted constructor parameters (or an admitted enclosing container), not
`Lui_elements.apply_universal`. The JSON-view renderer's constructor calls are
updated alongside the signatures, so it also stops forwarding unsupported arguments.
The schema tooling test parses those signatures, including `separator`, `menu`,
and `submenu`, and checks them against generated canonical admission data.

## Unreleased: Canonical design-token and typography parity

Web `headline` text now uses the canonical typography rule's `1.4` line-height
instead of inheriting `1.5`. Explicit per-node font sizes still take precedence.
This slightly tightens the headline and moves following content upward; the
Phone BottomTabs Gallery baselines include this intentional change. Applications
that need fixed line spacing can supply an explicit `line_height` metric.

`schema/components.json` now inventories the cross-backend vocabulary under
`designTokens`. Colors use existing hyphenated wire spellings (the ADR's
`surface_raised` and `muted_foreground` identifiers correspond to
`surface-raised` and `muted-foreground`):

| Category | Canonical names |
| --- | --- |
| Colors | background, surface, surface-raised, card, foreground, muted-foreground, primary, secondary, accent, muted, destructive, warning, success, info, border, input, ring, glass, bar, transparent |
| Spacing | none, xs, sm, md, lg, xl, page |
| Radius | none, sm, md, lg, xl, full |
| Text roles | display, title, headline, subheadline, body, caption, footnote, code |
| Text modifiers | semibold, single-line |

Existing colors, custom colors, theme overrides, and legacy aliases such as
`title2` and `mono` remain available. Newly admitted colors reuse existing
platform surfaces and accents rather than introducing a new palette.
Foreground slots resolve container tokens (excluding the accent ink names
`primary` and `accent`) through their corresponding ink
token: for example `~foreground:"secondary"` uses `secondary-foreground`, not
the pale secondary background. Explicit `*-foreground` theme overrides win.
Apple keeps its adaptive secondary style only when the corresponding
`secondary-foreground` or `muted-foreground` theme override is absent.
Background and border slots retain existing values; literal colors are not
remapped. Applications intentionally using a container fill as text ink can
continue to supply its literal color instead.

Use `text ~style_class:"headline semibold single-line" ~value:title []` for
semantic type and one-line ellipsis. `.caption` and the other named roles now
work on all four renderers; `.code` selects the platform monospace family.
Explicit typography properties continue to override role defaults. Native
class changes invalidate text measurement as well as painting. Apple uses
Dynamic Type roles; Android retains Material typography rather than adopting
Apple point sizes.

Named metric lookup tables are available in each backend, with Web CSS
variables `--lui-space-*` and `--lui-radius-*`. These are platform defaults, not
new string-valued wire properties: shared constructors still accept numeric
geometry. Typed `space`/`radius` arguments remain a later ADR phase.

| Backend | Spacing none/xs/sm/md/lg/xl/page | Radius none/sm/md/lg/xl/full |
| --- | --- | --- |
| Web | 0/4/8/12/16/24/24 px | 0/4/6/8/12/9999 px (relative to existing `--lui-radius`) |
| Apple | 0/4/8/12/16/24/16 pt | 0/6/8/12/16/9999 pt |
| Android | 0/4/8/16/24/32/16 dp | 0/4/8/12/16/9999 dp |
| Native | 0/4/8/12/16/24/16 logical px | 0/4/6/8/12/9999 logical px |

`tooling/test/design-token-parity.test.mjs` parses the actual backend tables,
including both Native palettes, foreground-slot counterparts, metric scales,
and consumed typography roles. Missing canonical names fail the existing Node
tooling test command; platform-specific extra tokens remain valid.

## Unreleased: Subtree error boundaries

`Lui_elements.error_boundary ~fallback child` isolates exceptions raised while
mounting a child or running its owned reactive view updates. For example:

```ocaml
error_boundary
  ~fallback:(fun diagnostic -> text ~value:diagnostic.message [])
  (reactive (fun model -> render model) model_s)
```

The diagnostic contains `exception_`, `message`, `state_path`, and `phase`
(`Mount` or `Update`). A stderr diagnostic is logged once. The failed content's
runtime writes are undone, its scope is disposed, and its prior children are
replaced by the fallback. Runtime mutations use an application-scoped undo
journal: each boundary takes a constant-size savepoint on mount and at the first
protected callback in a publication wave. Later callbacks share that savepoint.
A failure discards all uncommitted runtime writes since it, including opaque
writes made through runtime helpers outside the subtree. Runtime state from
before the savepoint is preserved.

A successful fallback commits its recovery entries. An outer or interleaved
sibling rollback never resurrects that boundary's disposed content or undoes
its committed writes. Independent properties, children and handlers retain
their own undo history; a committed recovery wins when it writes the same property.
Recovery entries belong to their boundary anchor. If an enclosing mount rolls
back creation of that anchor, the nested recovery is discarded with it; only
the enclosing fallback remains. Replacing an existing ancestor's failed subtree
can also unmount a nested fallback normally. A fallback that itself fails does
not commit its partial recovery.
Runtime identifiers remain monotonic across boundary rollbacks.

If the flush has queued operations when rollback occurs, its entire pending
delta is discarded and Phase 1 authoritative resync is scheduled. After
recovery settles, the host receives detaches for its previously accepted roots,
followed by a complete snapshot of the surviving runtime tree. This preserves
earlier pending state and committed sibling recoveries without replaying stale
indices, unlinking descendants before subtree removal, or attaching incomplete
tweaks. Successful publications remain incremental.
Before resync, surviving and restored size properties are normalized even if
their original operations were discarded (for example, width 10 with
min-width 100 is stored and sent as width 100).

Text, toggle and numeric echo markers have independent undo entries; unrelated
recovery styling cannot commit the echo marker of a discarded value.

Savepoints reset before the next mutation round. The shared journal is compacted
at flush end, including rejected batches and exceptions, so boundaries retain
no full-tree snapshots. External side effects and signal state changes are not
transactional.

Fallbacks **latch**: later publications do not retry the failed child. Remount
the boundary (for example through an enclosing reactive switch) to retry with
fresh subscriptions. A fallback is outside its own boundary, so a failing
fallback reaches the nearest enclosing boundary, or propagates to the caller
when none exists. An inner boundary handles errors before its enclosing one.

The construct uses existing boxes with `display=contents` as a stable outer
anchor and a disposable content anchor; no wire kind or host changes are
required. As with other transparent anchors, use it where a box is an admissible child, not in
restricted slots such as direct menu-item lists. It protects owned reactive
subtree switches, collections, conditionals, and PPX-owned property projections.
Retained keyed and virtual rows inherit the enclosing boundary's protection,
including later row-property projections after a successful reconciliation.
Element-owned signal encoders also run inside that protection: publishing an
unsupported reactive `data_attrs` name mounts the fallback instead of raising
from signal stabilization. Empty and valid attribute lists behave as before.
External signal producers, event/timer callbacks, disposal callbacks, backend
rejections, and explicit reentrant flushes are not error-boundary transactions.
Outside a boundary, exceptions retain their existing propagation behavior.
OCaml eagerly evaluates constructor arguments: exceptions raised before a
child's mount closure runs must be deferred with `scoped` or `reactive` to be
inside the boundary.

Low-level `Lui_ui.ui_context` records now include an inherited `ui_protect`
callback. Prefer the context constructors; custom record literals must supply
`ui_protect = (fun action -> action ())` outside a boundary. PPX-generated
mount-owned projections use the scope-owning `Lui_ui.map`/`map2` helpers to
route update failures to this callback. Runtime property binding helpers accept
an optional `~protect` callback; existing callers retain exception propagation.

## Unreleased: Shared Android admission and native web-only hints

Android main/cross alignment and modal-surface kind sets are now generated
from the canonical OCaml admission export by `generate_component_schema.mjs`.
Grid, checkbox, and radio accept main/cross alignment; drawer follows the
same modal property restrictions as dialog and sheet.

Android renderer dispatch remains independent of admission: drawers still use
the existing navigation-drawer renderer, while dialogs and sheets use their
dedicated modal renderer. For example, a shared drawer retains its main content
and selected-state-controlled drawer panel after schema admission updates.

The shared component schema now marks `shrink` and `focus-within-enabled`
(the wire property behind `on_focus_within`) as web-only. SwiftUIHost and
KotlinHost ignore their writes/removals instead of rejecting them, including
direct native host batches. For example, a shared `row ~shrink:0.` view can
mount on native hosts without a platform guard; native layout defaults remain
unchanged and no focus-within callback is generated there. Web behavior and
GenericHost's existing strict admission remain unchanged. There were no other
web-only property annotations in the schema; future annotations feed these
same generated host filters. No wire names or formats changed.

## Unreleased: Numeric clamping and Apple bottom-tabs resilience

The OCaml runtime emit path and Web, Apple, and Android retained stores now
clamp negative `width`, `height`, `min-width`, `max-width`, `min-height`,
`max-height`, `gap`, `padding` (including directional and axis variants),
`border-width`, `corner-radius`, `tooltip-delay`, `duration`, and
`resize-duration` to zero. Margins and signed offsets are unchanged. Values
of the wrong wire type and properties unsupported by a node kind still reject.

Pixel size constraints resolve after the batch's property writes:
`effective_max = max(min_size, max_size)` and
`effective_fixed = clamp(fixed, min_size, effective_max)`. An absent minimum
means zero and an absent maximum remains unbounded; absent dimensions and
`"auto"` stay absent/automatic. For example, `width=10, min-width=100,
max-width=50` now stores and renders `width=100, min-width=100, max-width=100`
instead of rejecting. Later writes resolve against these canonical stored
values, not a hidden copy of the original conflicting values. Pure protocol
validators still validate canonical values; low-level integrations can call
`Lui_protocol.normalize_property_value` and `normalize_size_properties` before
validating. `size_properties` names the affected pixel-size properties.

Web replays only retained pixel-size properties after normalization. Absent
pixel dimensions do not clear viewport-derived CSS: for example, setting
`min-height=10` preserves an existing `width-viewport=0.5` as `50dvw`.
Explicit pixel-size removals still clear their corresponding CSS dimension.

`opacity`, `hover-opacity`, `pressed-opacity`, `disabled-opacity`, and
`label-opacity` clamp to `[0,1]`. Non-finite values for these opacity properties
fall back to the neutral opacity default `1` and emit a stderr diagnostic naming
the property, reason, and fallback. For example, a reactive computation returning
`nan` for opacity now emits `1.0`, not invalid JSON. The low-level wire encoder
continues to reject non-finite floats; applications bypassing the runtime must
normalize before encoding. Other float properties retain their existing rules.

Apple `bottom_tabs` no longer rejects a dynamic child count outside `2...5`;
it logs a diagnostic and renders the supplied destinations using the existing
tab renderer. Required accessible labels and valid `bottom_tab` children remain
enforced. For example, publishing a temporary empty destination list is accepted
while loading; restoring two or more destinations requires no remount workaround.
There are no schema or wire-format changes, and valid existing values behave
as before.

## Unreleased: OCaml runtime resilience

Children-position `reactive` now compares physically identical values first,
then attempts structural equality. If structural equality raises
`Invalid_argument` (for example on a record containing a closure), the value
is treated as changed. Explicit `~equal` comparators keep their existing
semantics. For example, `reactive (fun model -> pane model) model_s` can now
receive fresh closure-bearing records repeatedly; use
`reactive ~equal:(fun a b -> a.id = b.id) pane model_s` when identity alone
should retain the branch.
The comparator is also available as `Lui_elements.default_subtree_equal` for
low-level `Lui_dynamic.switch` integrations; replace an unguarded `(=)` argument
with this function to use the same closure-safe policy.

`keyed` and `virtual_rows` business keys now use occurrence order to distinguish
duplicates instead of rejecting the publication. The first occurrence retains
the original identity; later occurrences retain identity by `(key, occurrence)`
across publications. For example, `[a; a; b]` reordered to `[a; b; a]` moves
the second `a` row without remounting it. Unique keys behave as before and
remain recommended: inserting a duplicate before another duplicate changes
which item owns each occurrence's local state. Diagnostics on stderr identify
the polymorphic key by `key_hash`, the parent node, and the duplicate occurrence
(starting at 1). Arbitrary polymorphic keys have no public text printer.
Virtual rows' separate semantic `scroll_key` uniqueness and nonempty shared
viewport key requirements remain enforced; use unique semantic keys for shared
viewports even if business keys repeat.

After `apply_batch` returns `false`, the rejected delta is no longer requeued.
The rejection is still reported as `Invalid_argument "backend rejected patch
batch"`. On the next flush, even without new pending operations, the runtime
sends an authoritative `resync_batch` snapshot of the latest retained state
under the next host generation. Later successful turns resume incremental
delivery. For example, catch a rejected flush, restore/reset the host through
its existing resync mechanism when using an explicit bridge snapshot. For a
synchronous backend returning `false`, simply flush again: recovery now prefixes
the snapshot with `DetachSubtree` for every root acknowledged by that backend,
including roots removed from the runtime in the rejected delta. This clears
the old mirror before recreating live nodes without a new host-reset callback.
Explicit bridge snapshots remain create/set/insert-only: Apple's
`applySnapshot` and Android's replacement-store path still perform their own
reset. The Web backend reports apply errors as exceptions rather than `false`;
this rejection policy does not change its DOM error recovery. Exceptions from `apply_batch` retain the existing
uncertain-commit semantics. There is no wire-format change.

## Unreleased: SDL popup presentation

Experimental macOS/Linux SDL hosts may now present menu, popover and tooltip
nodes in child windows. Applications keep their existing retained nodes and event
handlers; for example, a context menu's normal item handler and Escape dismissal
still apply. A host embedding `Lui_host` can opt in via
`Lui_host.set_popup_presenter host (Some (present, finish))`; return `false`
from `present` to draw that overlay in the parent as before, or pass `None`
to keep all overlays in-window. SDL lifecycle messages for a child do not resize
or close its parent.

SDL adapters that translate child coordinates can use
`Lui_sdl3.Event.map_pointer (fun x y -> (x +. left, y +. top)) event`;
keyboard, scroll and lifecycle events are not transformed.

## Unreleased: macOS native frame pacing

The experimental Metal host requests frames from the window's display link on
macOS 14 and newer. Layout is refreshed while the window is being resized;
applications continue to use their existing resize handlers. Older systems or
unavailable display links keep the timer-based scheduler. Hosts with their own
loop can arm the cadence with `Lui_metal.request_frame_tick renderer` after
`Lui_metal.set_frame_rate renderer fps`.

## Unreleased: SDL3 native host text input

Native SDL host code should replace `Lui_sdl3.set_text_input_rect window rect`
with `Lui_sdl3.set_text_input_area window rect ~cursor:0` for the old
positioning, or pass the horizontal caret offset in window pixels relative
to the area's left edge. `start_text_input window` still starts ordinary
single-line input; use `start_text_input ~multiline:true window` for a text
area or `~secure:true` for a password field. No wire changes are required.
Native drivers can query a focused field with `Lui_window.Assembly.ime_surrounding`.
For example, pass the returned `selection` to `ime_range_rect` to locate
it in device pixels, or call `ime_replace assembly selection replacement`
and apply its actions as for `Assembly.handle`. Ranges use UTF-8 byte
offsets in the current committed text, not UTF-16 indices or preedit
offsets. Secure fields do not expose committed text to these requests.

For a character position inside an active preedit, use
`Lui_window.Assembly.ime_marked_caret_rect asm marked byte_offset`, not
`ime_range_rect`. Pass the native marked string and an offset in that
string; query `ime_range_rect` only for committed text.

Input preferences are optional: for example, use
`Lui_sdl3.start_text_input ~autocorrect:false ~capitalization:Lui_sdl3.None_ window`
for an identifier field. Omitting the options keeps the SDL defaults.
Send native-window work from another domain with
`Lui_sdl3.run_on_main_thread (fun () -> Lui_sdl3.show_window window)`
after SDL initialization; posted work is asynchronous off the UI thread.
Use `Lui_sdl3.native_handle window` to query the backend instead of using
SDL2 WM-info calls; for example, match `Some (Lui_sdl3.Wayland_surface ptr)`
for a Wayland-only integration and leave other drivers unchanged.

The experimental Win32 driver now handles IMM32 reconversion and document
feed requests for normal editable fields. A confirmed reconversion replaces
the requested committed range, instead of inserting the result at the
current caret. Existing text-change handlers, including those for normal
IME composition, do not need to change.

## Unreleased: Web top-level MenuTrigger activation

On Web, a top-level `MenuTrigger` that owns a `DropdownMenu` opens on activation
instead of hover or focus. Pointer clicks and native Enter/Space button
activation toggle the layer-managed open state; moving the pointer away does
not close the root menu. `aria-expanded` follows opening, click toggles, and
close paths. Menu triggers inside menu or picker popup contexts retain their
hover/focus submenu and pointer-corridor behavior. Outside click, Escape,
menu-action dismissal, and focus restoration remain supported. The runtime
toggle does not add a second `Press` event. For runtime-owned menus, `on_dismiss`
is an optional notification; the runtime closes the menu even when it is
omitted or does not update application state. Ordinary button-controlled menus
and picker behavior are unchanged. There is no protocol or schema change, and
other backends are unchanged.

For example, a convenience `menu` owns its trigger and dropdown:

```ocaml
menu ~text:"More"
  [ menu_item ~text:"Refresh" ~on_press:(fun _ -> refresh ()) [] ]
```

## Experimental native transparent popup frames

Native retained popup transitions now omit all paint operations at zero animated
opacity, including modal backdrops. This prevents a fully painted blank shell
from flashing before the first visible fade frame on native renderers.

The existing low-level scene opacity defaults and nonzero transition behavior
are preserved. No application migration is required; existing declarations work:

```ocaml
dialog ~transition:"opacity 200ms ease-out, transform 200ms ease-out" [content]
```

## Experimental native hover includes ancestor controls

Native hover styling now remains active on a control while the pointer covers
its icon, label or another descendant, matching Web `:hover`. Entering and
leaving invalidate affected ancestor paint; moving between children of the
same control preserves the parent's cached background. Pointer enter/leave
payloads and event admission do not change.

Keep hover styling on the owning control, for example
`Lui_ui.string_property context button HoverBackground "accent"`. Remove child-specific hover
workarounds if they were added to preserve the parent background. Web and
maintained mobile backends retain their existing behavior.

## Experimental native hosts use SDL3

The experimental native host replaces `tsdl` and `tsdl-ttf` with the pinned
`logseq/ocaml-sdl3` fork. Backend selection and maintained mobile/web defaults
are unchanged. SDL2 pointers must never be passed to SDL3 functions, including
`Lui_webview.host_of_sdl_window` and `Lui_metal.init_window`.

- Link `lui.sdl3`, and use `module Sdl = Lui_sdl3`. `Lui_blit.create` now accepts
  `Lui_sdl3.window`; distinct window/renderer/cursor types reject mismatched
  resource calls during compilation.
- Use `Window.high_pixel_density` instead of `Window.allow_highdpi`. Windows
  are shown by default; remove `Window.shown`. Display identifiers are stable
  nonzero IDs, rather than zero-based indices. Refresh rates retain fractions.
- Text input and IME rectangles require the owning window:
  `Sdl.start_text_input window`, `Sdl.stop_text_input window`, and
  `Sdl.set_text_input_rect window (Some rect)`. One window no longer changes
  another window's text-input state.
- Events expose typed, owned snapshots. Replace raw union fields with
  `match (Sdl.Event.value event).kind with Key_down key -> ... | ...`.
  Mouse coordinates and wheel deltas remain floats; timestamps are
  `timestamp_ns : int64`. Compute age using `get_ticks_ns`, not milliseconds.
  Drop/text payloads are copied before the next dequeue; remove SDL2 drop
  payload frees. Pixel-size/scale changes refresh backing density separately
  from logical resize events.
- Build test events with `Event.make` and `Event.of_event`. Push supported
  native events through `push_key_event`, `push_quit_event`, and
  `push_expose_event`; no mutable event-union setters are exposed.
- Texture upload pitch is always bytes, including Int32 Bigarrays. Replace
  `Sdl.update_texture texture None pixels width` with a byte pitch of
  `width * 4` for 32-bit pixels. Renderer creation takes `~software:true` or
  `~vsync:true`, instead of SDL2 renderer flags.
- The SDL gamepad backend enumerates stable SDL3 joystick IDs. Virtual-device,
  GUID and mapping helpers take those IDs, which must not be reused as list
  indices. Linux audio uses SDL3 AudioStreams; macOS AVFoundation and Windows
  XInput retain their platform implementations.
- The spike demo uses SDL3 debug text and `--no-text`; it no longer needs
  SDL_ttf or accepts `--no-ttf`.

```ocaml
module Sdl = Lui_sdl3

let on_event event =
  match (Sdl.Event.value event).kind with
  | Key_down {scancode; keymod; repeat} -> handle_key scancode keymod repeat
  | Mouse_motion {x; y; _} -> handle_pointer x y
  | Text_input text -> insert_text text
  | _ -> ()
```

Application packages must include the SDL3 runtime and its non-system
shared-library dependencies. The binding searches the application's bundled
runtime before system loader paths. Logseq's macOS builder embeds SDL3 in
`Contents/Frameworks`, rejects SDL2 and unbundled absolute dependencies, and
signs the resulting bundle. End users do not install SDL3.

## Experimental self-drawn OCaml native backend

The self-drawn backend under `platform/native` is available again as
**experimental**. The restored `lui.host`, `lui.store`, `lui.layout`, `lui.paint`,
`lui.scene`, window, text, raster and GPU libraries use the current shared LUI
protocol. Existing Apple/iOS, Android, Web and WebView desktop defaults do not
change. The portable `lui.plugin` and `lui.plugin_fetch` implementations stay
under `platform/services`; the restored renderer does not provide duplicate
service registries.

Applications opt in by linking the native renderer libraries and constructing
their own window driver. No application is migrated automatically. Native
development requires SDL3 and the OCaml dependencies declared in
`dune-project` and both opam manifests. The `sdl3` binding is pinned to the
Logseq fork. Portable services and the direct Win32 host do not require an SDL
runtime; macOS and Linux native drivers bundle or install SDL3.
Platform-specific runtime qualification must run on the actual target, including
when a different target compiles stubs.

```ocaml
let status : [ `Experimental ] = Lui_host.stability
```

Restored example and scaffold views use `reactive` and `lui.ppx`; direct `dyn`
calls are not a supported application form. The native JSON scenario recorder
also handles the current `FocusWithinChanged` and `VirtualRetention` event
constructors instead of leaving those constructors unmatched.

The Darwin test gate recognizes both Unicode and current Apple SF Symbol
completion markers. It still requires one nonempty successful terminal summary
and independently observed zero exit statuses for SwiftPM and its test helper.
Missing, conflicting and unrecognized terminal summaries remain failures.

## On-demand Web application icons

The Web renderer constructors (`create`, `create_with_extensions`, and their
simulator variants) accept optional `~resolve_app_icon:(string -> Lui_web_types.web_app_icon option)`.
It receives a bare `app:` name when a mounted icon needs an asset.
Return `Icon_url url` or `Icon_svg descriptor`. The typed descriptor contains
`svg_view_box`, `svg_filled` and `svg_shapes`. Shape tags (`Svg_path`, `Svg_rect`,
`Svg_circle`, etc.) and attributes (`Svg_d`, `Svg_fill`, etc.) use closed
constructors, excluding active elements and event/resource attributes.
Dynamic paint values reject resource references. Shapes mount directly in
the owning document and leave with their node, avoiding both cached SVG image
documents and per-icon XML document parsing. Explicit
`app_icons` entries retain precedence; `None` retains the missing-icon fallback.
Omitting the resolver preserves existing behavior. There is no wire change.
Resolver results are not retained by the renderer, so scrolling through a
catalog does not create an unbounded application registry.

Applications can replace an eagerly expanded SVG registry with:

```ocaml
Lui_web.create ~resolve_app_icon:(fun name ->
  Option.map (fun descriptor -> Lui_web_types.Icon_svg descriptor)
    (catalog_lookup name)) root
```

Only look up and decode the requested icon inside the callback. Static
overrides can remain in `~app_icons`; native renderers are unchanged.

## Desktop WebAssembly capability

The standalone builder also accepts repeated `--ocaml-package <findlib-name>`
arguments for explicitly installed application dependencies. Existing builds
keep the same package set. Invalid package names fail before compilation;
this option does not install dependencies.

Desktop build configuration adds optional `"web": {"wasm": true}`. The default
is false. Enabling it adds only `'wasm-unsafe-eval'` to the local script CSP so
applications can instantiate bundled WebAssembly, including SQLite. JavaScript
eval and inline scripts remain disabled. The builder rejects non-boolean values
and unknown `web` options. `.wasm` assets now use `application/wasm` so streaming
instantiation receives the correct MIME type. Existing configurations need no
changes; applications using WASM must opt in and rebuild the host executable.
The internal macOS scheme-window FFI tuple now includes the host-generated CSP;
custom native probes must append that string argument.

## OCaml Web desktop host and optional Melange desktop services

The new opt-in `platform/desktop` host runs a prebuilt Melange frontend in a
system WebView. Existing browser, Apple/macOS/iOS and Android APIs remain
compatible. No Dune stanza, shared LUI wire schema or mobile package changes.
The native shell and update engine run in OCaml.

`lui.web.dom` adds `Lui_web_desktop.available : unit -> bool` and
`Lui_web_desktop.check_for_updates : unit -> bool Js.Promise.t`. Ordinary
browsers report `false` and resolve checks to `false`. In the desktop host,
a check opens/reuses the Web update window and resolves `true`. Existing
applications need no changes; add a settings/menu action as follows:

```ocaml
let check_updates () = ignore (Lui_web_desktop.check_for_updates ())
```

The shell also handles Command/Ctrl+Shift+U. The update window uses an on-demand
OCaml helper process, created only when requested. Repeated requests reuse its
live instance. Closing the window or choosing Remind Me Later exits that helper
and its WebKit session; reopening starts a fresh helper. The main process closes
the updater helper before shutdown or installation, releasing executable locks.
On Windows this uses process termination (`Sys.sigkill`), since native OCaml
does not support `Sys.sigterm`; application command APIs are unchanged.
The Windows installation helper also leaves the application's working directory
before replacing its tree, avoiding a directory lock inherited from shortcuts.
Windows replacement and rollback retry transient file-lock errors for up to ten
seconds while WebView2 children release their files. A headless cleanup child
waits for the installation helper to exit, then removes only its token-named
directory under the application's storage. The internal `--lui-cleanup` mode
does not register application commands or open a WebView; application APIs and
configuration are unchanged.
Windows Authenticode packaging uses DigiCert's documented HTTP RFC3161 endpoint
because SignTool rejects an HTTPS timestamp URL. The timestamp token remains
cryptographically verified; update feeds and downloads still require HTTPS.
Its native bridge exposes built-in update actions and explicitly registered
application commands; it exposes no native reflection.
On macOS the host loads packaged assets at `lui://localhost`, with no HTTP
listener. `WKURLSchemeHandler` serves assets and a main-frame/origin-checked
script-message bridge handles desktop commands. The update helper owns its
update state and uses the same scheme. Linux/Windows retain their loopback
transport until native scheme adapters are qualified.
The host reserves `__lui/*` and `__lui-desktop.css`, injects the
bridge before `</head>`, serves assets with MIME types and a local-only CSP,
and requires same-origin JSON POSTs for update mutations on loopback transports. Frontends must use
relative, production-bundled assets and external scripts. The Gallery detects
this host, displays a desktop two-column layout with a Check for Updates
action, and omits its mobile simulator controls. Its browser mode is unchanged.
Desktop scrollbars use the host's thin stylesheet; mobile/browser defaults
remain unchanged. Unicode DOM literals must use Melange `{js|…|js}` strings.

The shell's JSON build config requires stable `identifier` and `slug`, a
semantic `version`, and a positive monotonically increasing integer `build`.
Window defaults are 1100×760. The sample config explicitly selects 1180×820
and disables updates by omitting `updates`. Enabling updates requires an
HTTPS feed URL and a 32-byte Ed25519 public key encoded as lowercase hex.
These values are embedded in the native binary. Upgrading an existing browser
app requires bundling its output and running `tooling/desktop.py build` as
documented in the [host guide](../platform/desktop/README.md).

Update contract version 1 signs exact JSON payload bytes prefixed with
`lui desktop update v1\n`. The signed payload binds app ID, platform,
build, version, plain-text notes and full/delta artifact descriptors
(`url`, `size`, `sha256`). Builds at or below the running build are ignored;
wrong app/platform and invalid signatures are errors. Package format 1 uses
`LUIUPD1\n`, a big-endian 32-bit JSON index length, the index, and sequential
file payloads. Each file has a relative path, length, SHA-256, mode 0644/0755,
and either a payload offset or `null` to copy the same installed path.
Files absent from the new index are removed by whole-tree reconstruction.
No application-internal symlink is supported. Limits are 2 GB per artifact
and reconstructed tree, 8 MB/100,000 files per index and 1 MB per feed.

Configured builds check after 10 seconds and every 24 hours while the main
page remains open. Package-managed installations and builds without a feed
never check automatically. Skip persists a build; a manual check bypasses
that skip. Remind Me Later closes the window. Download/install and restart
require explicit user actions. A delta failure retries the authenticated full
package. Installation replaces the complete app after exit, retains user data,
and requires the replacement page to acknowledge its expected build within
30 seconds before removing the previous tree; failed startup rolls back.
Keep the public key stable; key rotation and binary-level patches are not
part of format 1. Generate update files only after final OS signing and
notarization, then publish artifacts before the feed. The tooling does not
upload or publish anything. Production qualification and cross-platform
installed-upgrade checks remain required; see the host guide.

### Typed native application commands

`Lui_command` adds portable `('request, 'response) t` descriptors with abstract,
validated `Name.t` and `Codec.t` constructors. Share a descriptor module between
native OCaml and Melange. `Name.of_string` accepts lowercase dot-separated
identifier segments up to 128 characters and reserves `lui.*`. Built-in codecs
cover unit, UTF-8 string, boolean and canonical signed 32-bit decimal integers;
`Codec.make` supports application-specific validated encodings.

```ocaml
(* Shared app_commands.ml *)
let echo =
  let name = Result.get_ok (Lui_command.Name.of_string "app.echo") in
  Lui_command.v ~name ~request:Lui_command.Codec.string
    ~response:Lui_command.Codec.string

(* Native desktop_app.ml *)
let commands () =
  [Lui_desktop_commands.handle App_commands.echo (fun text -> Ok text)]

(* Melange frontend *)
let echo text = Lui_web_desktop.invoke App_commands.echo text
```

`Lui_desktop.run_with_commands ~commands` initializes bindings only in the main
application. Existing `run` remains compatible and registers none. The standalone
builder adds ordered, repeatable `--ocaml-source` modules and a `--commands`
module exporting `commands : unit -> Lui_desktop_commands.binding list`.
Duplicate names fail startup. Handler and client types must match the descriptor;
wrong response/request types and raw string descriptors are compiler errors.

`invoke` resolves `('response, Lui_command.error) result Js.Promise.t`. Browser
calls return `Unavailable`. Dynamic unknown commands, decode failures, overload,
handler failures and malformed responses remain validated at the boundary.
Errors carry `code` and `message`; codes are `unavailable`, `unknown_command`,
`invalid_arguments`, `command_failed`, `internal_error`, `busy`, `closed`,
`timed_out` and `invalid_response`. Unexpected native exceptions are redacted.

The command wire envelope carries the registered name and codec-encoded UTF-8
payload string. Replies contain either `{"result":"encoded string"}` or
`{"error":{"code":"...","message":"..."}}`. Custom encodings and name stability
are application contracts; version them when incompatible. Built-in updater
actions retain their previous wire behavior. Only the main frame at
`lui://localhost` can invoke on macOS; the loopback transport requires its launch
capability. Updater helpers do not initialize application bindings.

Handlers run on bounded OCaml worker threads (default 16 in flight; explicit
registry limits must be 1–256), with 1 MiB encoded request/response limits.
They must marshal UI work to the native UI thread themselves. The WebKit bridge
allows 256 pending requests and a five-minute timeout. Page close/navigation
rejects pending calls and discards stale replies; already running handlers are
not cancelled. Applications must manage their own cancellation and side effects.
No migration is required for applications using only the existing update API.
## macOS sparse-list animated scroll convergence

Animated sparse virtual-list scroll requests now share one 250 ms animation
deadline across viewport updates and variable-row measurements. Corrections
after that deadline apply immediately, so repeated retargeting cannot keep
restarting the animation before the destination row is reached. A new scroll
token starts a new animation deadline.

The `scroll-animated` default, wire properties and completion outcomes remain
compatible. `succeeded` still requires stable native row geometry and visible
alignment. Applications need no source changes: for example, an existing
`virtual_list ~scroll_target:"row-99999" ~scroll_token:1 rows` now settles even
when measured row heights differ from `item_extent`; keep waiting for its
`ScrollCompleted` event rather than a fixed delay.

## Unreleased: macOS sparse rows use independent hosting graphs

macOS sparse virtual rows now retain an independent SwiftUI hosting graph per
mounted row. Measured row heights propagate back to the outer layout, including
growth and shrinkage after mounting. Existing row identities, retention leases,
focus, composition and shared-scroll ownership remain authoritative. iOS keeps
its existing row host.

Anchored macOS popovers and hosted dropdowns now present through `NSPopover`,
including anchors inside independent row hosts. Native content-size changes
resize the popup; current retained declarations still own admission and dismissal.
No wire fields, public signatures or event names change. Applications keep their
existing anchor properties and Dismiss handlers. Custom SwiftUI extensions must
not depend on preference values crossing an independent hosting-controller
boundary; pass required state explicitly through their extension context.

## Unreleased: Apple scroll padding moves with the document

Padding on a `scroll` node now belongs to its scrolling document. The native
viewport and scrollbar occupy the whole container, and content fills the native
cross-axis proposal without adding the scrollbar width to the container.
For example, a 320-point-high scroll with 32-point vertical padding keeps a
320-point viewport and adds 64 points to its document height. Remove any
application-level compensating outer padding when adopting this behavior.

On macOS, hover-opacity tracking is now a hit-transparent native tracking view
mounted only when hover opacity is declared. Empty layout and overlay containers
no longer acquire an interaction surface from unconditional SwiftUI hover
handlers. Late tracking activation samples the current stationary pointer;
retired trackers cannot deliver pending samples. No application migration is
required for ordinary buttons, overlays or hover-opacity properties.

## Unreleased: Apple hosted menus keep retained declaration admission

Apple anchored dropdowns presented by the stack/panel/card menu host no longer
reopen when an interactively dismissed retained menu receives another revision.
On macOS, a declaration first encountered, rebound to a different host, or
attached to a new native host while a mouse button is held stays suppressed
after release. Already admitted menus keep working during a hold. Native close
and hosted Escape consume only the current model/host/attachment/mode lease and
emit the existing Dismiss once; programmatic teardown does not emit another.
Deferred delivery rechecks the consumed lease before calling the application,
so a replacement model that reuses the numeric node ID cannot receive that close.
Destructive host/menu removal retires this authority as soon as its patch is
accepted, including same-ID recreation while observable commits coalesce.
An old close arriving before the quiet-timer flush, or queued across that patch,
is discarded; unrelated unguarded events keep their existing delivery behavior.

To reopen, retire the mounted dropdown declaration, commit its removal, then
create a fresh declaration from a later independent activation after release.
For example, on_dismiss sets the selector's open signal false and lets the
conditional dropdown removal commit; the next ordinary activation sets it true.
Changing a label/revision, or a false-to-true toggle coalesced before removal is
observed, no longer reopens the same declaration. iOS uses the same dismissal
lifetime with physical-held=false; popover/dialog migration revokes the old
close lease while preserving an admitted declaration.

No public API, wire field, event name, anchor coordinate or selected-value
handler changes. This covers the existing anchored menu host only, not all
dropdown factories: row/column inline dropdowns, native Menu/submenus,
comboboxes and tooltips keep their own presenters. A new declaration first
delivered after release has no causal input receipt and is not classified as a
stale drag by this guard.

## Unreleased: Apple sparse scroll completion observes native placement

Apple sparse lists now keep requested/planning offsets separate from native
observations. An accepted scroll write or a mounted, measured target alone no
longer emits `ScrollCompleted(..., "succeeded")`. Completion rechecks the current
token, source generation, semantic target/index/row, owner and native connection,
offset, clamp and target rect after its asynchronous boundary. Changed evidence
discards that queued success and reevaluates a still-current request; unavailable
native geometry remains pending until fresh evidence or existing cancellation /
missing-target handling. Both shared-owner and standalone sparse lists use this
gate. Existing shared-owner writes continue ignoring `scroll-animated`.

No API signatures, wire fields, event names/outcomes, anchor meanings or token
deduplication rules change. Continue matching the current token and application
intent: for example, a consumer awaiting token 7 must ignore completion for token
6, and must still perform its own current-intent and exact-control checks after
token 7 completes. Scroll success proves the scroll stage only; it does not
register an editor, claim focus/IME readiness, acknowledge retention or release
an opaque Core receipt. There is no new timeout or wire-version migration.

## Unreleased: Apple reactive fragments do not create layout boxes

An unmodified `box` whose only property is `display: contents` now forwards its
children into an Apple layout container's flow. Empty reactive/keyed fragments occupy
no gap or sizing slot, and populated fragments preserve their children's order,
grow factors and absolute positioning. The retained wire tree and node IDs do
not change, and virtual-list sources retain their semantic row identities.
Fragments with surface or input properties keep their existing
native container behavior.

For example, a row containing `[a; empty_fragment; b]` with gap 4 now has one
4-point gap; a fragment containing `[b; c]` lays out as `[a; b; c]`. Applications
that require a real box must use an ordinary `box` without `display: contents`.
There are no API signatures or wire-version changes.

## Unreleased: Apple anchored popover declaration ownership

Native anchored popover dismissals now remain suppressed for the lifetime of
the retained popover model, including commits where its anchor is temporarily
unreachable. Geometry-only updates no longer cause a current dismissal callback
to be rejected. A stale callback still cannot dismiss a replacement model or
anchor identity. Primitive binding feedback remains close-only.

On macOS, a new or rebound anchored candidate encountered while a physical
mouse button is held is rejected for that declaration's lifetime. Releasing the
button or repainting does not replay it. Retry by removing the rejected popover
declaration, committing its retirement, and constructing a fresh declaration
from a neutral explicit user action. An already admitted presentation keeps
working during a hold, including geometry updates. iOS admission is unchanged.

There are no public Swift/OCaml signatures, wire fields, or schema changes.
This does not add a timed outside-close grace or infer a dismissal reason from
the unit Dismiss event. Applications own any target-specific re-show delay.

## Unreleased: Flat Apple virtual list retention (opt-in v1)

Applications may explicitly select
`~virtual_capabilities:[Lui_virtual.Shared_viewport_retention_v1]` on
`Lui_app` constructors, `Lui_runtime.create` / `create_with_extensions`, or
`Lui_multi_window.create`. The default remains `[]`.
Only `SwiftUIHost` supports `shared-viewport-retention-v1`; selecting it on an
unsupported host or binding an owner/source without selecting it raises
`Invalid_argument`. Standalone `virtual_rows` remains available without the
capability and keeps its default configuration. The existing `VirtualWindow`
ABI is unchanged.

Apple sparse window delivery now checks source/viewport intersection before
overscan, including standalone lists. A nonempty source outside the viewport
can therefore emit an empty half-open maintenance window (`first = last`),
with independent pins. Inclusive public visible ranges can be `(0,-1)` or
`(count,count-1)`. Preserve these empty intervals instead of fabricating a
visible row or inferring missing-target/release completion.

Direct consumers of emitted Melange JavaScript must account for the new optional
argument: `App.create(undefined, undefined, backend, model, reducer, view)` passes
the defaults for `virtual_rows` and `virtual_capabilities`, respectively. OCaml
callers keep named optional arguments.

`Lui_virtual` adds opaque `owner`, `source`, `retention`, and `receipt` handles,
`binding = {node : int; lease : int}`, `create_owner`, `dispose_owner`,
`root_source`, `binding`, `retain`, `ticket`, `receipt`,
`receipt_status`, `request_release`, `cancel_retention`, and `supports`.
`shared_viewport_version` is `1`. Create handles in application state before
mounting. Bind an owner with `Lui_elements.scroll ~virtual_owner` and a source
with `Lui_elements.virtual_list ~viewport`; direct `Lui_dynamic.virtual_rows`
callers also pass `~viewport:source`. Use stable semantic `scroll_key` values in
the source's `virtual_rows`. Binding/receipt signals are borrowed:
do not dispose them from consuming views. Unmount invalidates the binding
lease; explicitly dispose the owner when its application state ends.

Each owner has at most one flat root source. Owners cannot nest. Independent
scrolling documents may have independent owners. A participating source/owner
cannot be nested under another virtual list, and its rows cannot contain virtual lists or
owners. Ordinary non-virtual layout/editor children remain supported. Journals
and page view use the same flat contract: the application projects the expanded
tree into ordered rows carrying depth/section data rather than recursively
creating virtual child lists. Supply the complete projected row sequence,
including off-window rows, with unique stable semantic keys. Application loading
and expansion must put a hidden target in that projection; the SDK does not
expand branches or retain semantic ancestors.

```ocaml
let owner = Lui_virtual.create_owner () in
let outline = Lui_virtual.root_source owner ~key:"selected-root" in
let retained = Lui_virtual.retain outline ~key:target_key in
let native_ticket = Lui_virtual.ticket retained in
(* Build one scroll ~virtual_owner:owner and virtual_list ~viewport:outline;
   supply its flat projected rows with stable semantic scroll_key values.
   Pass native_ticket to the native registration/focus integration. *)
ignore native_ticket;
match Signal.sample (Lui_virtual.receipt retained) with
| Some proof when Lui_virtual.receipt_status proof = Lui_virtual.Focused ->
    ignore (Lui_virtual.request_release retained proof)
| _ -> ()
```

Retaining a flat row keeps its semantic key before cold mount, through viewport
feedback, reorder, and row render replacement. A release request retains that
key until a matching native `Released` receipt is
validated. `request_release` returns `Error Stale_receipt`, `Owner_retired`, or
`Unsupported` when its proof/lifetime/binding is invalid. Cancellation explicitly
abandons the logical obligation. Source generations and owner leases invalidate
older receipts; completion of a scroll command alone is never physical proof.
Once a bound source publishes its complete projected-key index, a missing target
publishes `Missing_target` through `receipt`; an unbound or not yet
published cold source continues waiting. Known owner/source/row changes publish
`Stale` and clear a pending release. These SDK refusal statuses do not invent a
native proof and do not release or cancel the ticket. For example, an application
can observe `Missing_target` and call `cancel_retention` when it abandons that
reveal. Cancelling an offscreen ticket removes its exclusive rows immediately,
without waiting for another window event; other tickets and native pins survive.
Source-generated receipt changes publish after reconciliation commits. An
observer may synchronously cancel a missing or stale target without reverting
the source generation; failed candidate mounts publish no intermediate refusal.
Existing scroll targets still cancel only with a fresh empty control token;
reusing the same token with an empty target does not cancel pending work.

The typed schema appends `virtual-viewport-epoch`, `virtual-owner-node`,
`virtual-owner-epoch`, `virtual-row-keys`,
`virtual-retentions`, and `virtual-retention-releases` after existing properties.
Owner/source leases are positive integers. Row keys are a unique string vector
of nonempty semantic keys parallel to mounted children/virtual indices.
Retention records are `{ticket,key}`, releases are `{ticket,receipt}` with
the exact original opaque receipt string. Multiple sources per owner, nested
virtual lists/owners on the participating path, cross-owner binding, malformed
records, and nonpositive epochs are rejected atomically.
These are canonical typed properties, not data attributes.

The flat source reuses its declared owner's existing vertical native scroll
view. Local content position is `ownerOffset - sourceOrigin`; there are no
child-source paths, nested virtual windows, or multilevel anchor arbitration.
The first version fails closed for intervening
scroll containers, scaled/rotated transforms, detached geometry, and stale row
placement. Offscreen sources do not create overscan requests for unrelated
rows. Ordinary sidebar/Journal/Views roots need no changes unless opted in.
The owner anchors its actual native leading visible flat row across layout
changes, choosing a crossing row or the next visible row after a gap. Source
measurements and generation reconfiguration do not independently scroll the
owner. Apply one correction for that row's physical displacement after native
layout. Explicit scroll targets and native scrolling establish a new anchor;
standalone sources retain their existing local compensation behavior.
Reading anchors follow the same semantic key and retained native row model
across source generations; physical receipts remain generation-bound. Selection
uses the one flat source and checks native clipping/hidden/alpha eligibility.
Public `setScrollTop` and `scrollIntoView` establish a new anchor even when the
accepted intent leaves the native offset unchanged.
Shared owner corrections and source scroll targets use that owner's bound native
scroller directly; optional host scroll-query probes are not a prerequisite.

Native controls/extensions must call
`LUIAppleBackend.registerVirtualNativeView(nodeID:view:)` for their exact retained
node and unregister the returned `LUIVirtualNativeRegistration` when that view
lifetime ends. Registering the same view for the same retained model is
idempotent; rebinding it to another model invalidates its previous registration.
After layout, call `acknowledgeVirtualRetention(ownerNode:ticket:view:requirements:)` using
`LUIVirtualHandoffRequirements` (`.attached`, `.visible`, `.focus`). Attachment
is always required. The backend verifies the live registration/model identity,
current owner/source/row incarnations, actual row anchors, geometry, window,
visibility, and requested native focus. A successful call emits a compact opaque
v1 receipt with status `pinned` or `focused` and exactly one source-row proof.
Release rechecks the same physical
proof and emits current-generation pin feedback before `released`; stale proof
leaves the cold obligation intact. The latest successfully emitted receipt per
live owner epoch/ticket remains recognizable after native unregister, proof-cache
eviction, or physical owner detachment. Releasing those exact bytes emits `stale`
once per unchanged request, including when proof becomes invalid during pin
feedback. Unknown or altered receipt bytes cannot authorize a release. A fresh
acknowledgement is required to retry successfully; re-register a retired view first.
`.visible` additionally requires a presented window and a nontransparent native
view hierarchy; an ordered-out or transparent window/control may still satisfy
`.attached` alone. Built-in SwiftUI controls are not implicitly
registered by semantic key: downstream native integration owns their exact view
lifetime and must not infer it from a midpoint hit test.

`LUIEvent.virtualRetention(owner:ticket:receipt:)` and OCaml
`VirtualRetention of int * int * string` are appended; OCaml's constructor is
after `ExtensionEvent` so previous runtime tags remain stable. Apple's legacy
C callback appends kind `21`, node argument `0`, and JSON
`{"owner":integer,"ticket":integer,"receipt":string}` preserving full integers.
Kind `20` remains unchanged. External legacy callback consumers must decode kind
21; typed hosts forward the receipt unchanged to the ABI below.

The generic native ABI appends:

```c
int32_t lui_ocaml_virtual_retention_utf8(
    int64_t owner, int64_t ticket, const char *receipt, int32_t length);
int32_t lui_ocaml_virtual_viewport_version(void);
```

The receipt function rejects IDs `<= 0` or `> Max_long`, a NULL receipt even
when length is zero, and negative length before acquiring the runtime lock.
A non-NULL zero-length payload reaches the strict SDK decoder. Copying uses the
exact byte length, including embedded NUL; the callback named
`lui_<prefix>_virtual_retention_utf8` receives three GC-rooted OCaml arguments
(owner, ticket, bytes) with existing batch/exception semantics. `VirtualRetention`
does not replace `VirtualWindow` feedback. The viewport probe returns `1` on
Apple and `0` elsewhere; `lui_ocaml_virtual_rows_version` is unchanged.

Before downstream enablement, pair the OCaml and Swift SDK revision and verify
`Lui_virtual.shared_viewport_version`,
`LUIAppleBackend.sharedVirtualViewportVersion`, and the C capability probe are
all `1`. Update OCaml, Swift package, and Swift resolution pins together.
Transport-only builds may forward the new event while leaving capability
selection empty. SDK policy/unit/compilation checks do not establish physical
Logseq scrolling, visibility, focus, or IME acceptance on macOS/iOS.

### Migration from the earlier e42a6e6a proposal

The unreleased feature has been narrowed to flat lists. Remove `child_source`
calls and project expanded descendants into the single root source instead.
A second distinct `root_source` key for one owner is rejected; reuse its stable
root handle. `VirtualSourcePath` / `virtual-source-path`, retention `path`,
ancestor proof chains, and nested anchor/window arbitration have been removed.
Applications must not encode the old metadata or create a virtual list/owner
inside a participating row. Use the typed SDK DSL/publication APIs.

The exported helpers `Lui_virtual.Internal.source_path` and
`Lui_virtual_json.path` are also removed. Neither has a flat replacement;
downstream code must stop constructing or parsing semantic source paths.

| Earlier e42 contract | Flat migration |
| --- | --- |
| `Lui_virtual.child_source` and recursive virtual child lists | Project journals/page-view descendants into one root row sequence. Depth, section and expansion are application data. |
| Multiple root keys for one owner | Use one stable root key. Repeating that key returns the same source handle; a distinct second key is rejected. |
| `VirtualSourcePath`, generated `virtualSourcePath` cases and `virtual-source-path` | Remove property construction, switch arms and manual wire emission. Do not send an empty path as a substitute; rebuild paired generated consumers. |
| Retentions `{ticket,path,key}` | Publish `{ticket,key}` through the typed SDK. Release records remain `{ticket,receipt}`. |
| Native receipt `rows` containing an ancestor-to-target proof chain | The paired SDK emits exactly one source-row proof and rejects multiple rows. Forward the opaque receipt unchanged; do not edit or truncate its JSON. |
| Ancestor cold pins, deepest-descendant anchors, nested windows and parent/child measurement compensation | Retain the target flat row and use one owner window/leading-row anchor. The application loads and expands the domain tree before publishing the target row; it must not add a second compensation or ancestor proof chain. |

`root_source`, capability/version names, native registration/acknowledgement,
`VirtualRetention`, the UTF-8 C ABI, B1 callbacks, and release metadata signatures
are unchanged. Existing owner/ticket/opaque-byte B3 forwarding needs no new
parser or callback adaptation. Capability and receipt versions remain `1` for
this unreleased feature; rebuild OCaml and Swift from the same selected SHA.
No compatibility alias or fallback for the removed nested API is provided.

## Unreleased: Apple CSS variable color references

Apple color props now resolve `var(--name, fallback)` and `hsl(var(--name))`
through semantic theme colors and the existing built-in color names. For example,
`background: hsl(var(--border))` now paints the built-in border color instead of
remaining unstyled when no custom border token is registered. A theme's `--border`
entry takes precedence over its `border` entry, then the built-in `border` color.
Previously registered whole-expression colors retain highest precedence.

Fallbacks resolve recursively, including nested `var()` and `hsl(var())` values.
For example, `var(--missing, var(--border, #ff0000))` uses the border color before
the literal red fallback. `var(--lui-border)` resolves a registered `--lui-border`
or `lui-border` theme entry; it does not invent a default for that custom name.
Unknown references without a resolvable fallback and malformed expressions still
return no color. Literal HSL values remain unsupported; only the variable wrapper
is unwrapped. The wire format and public APIs are unchanged. Hosts need no opt-in,
but should expect these previously unstyled color props to become visible.

## Unreleased: Apple native dialogs during synchronized teardown

Apple native alert and confirmation-dialog bindings now return false while
the modal store synchronously clears its active item during synchronization.
The binding keeps its observed item dependency, then skips rich-content and
presentation-style evaluation during that clear. A retiring rich dialog is
therefore not asserted as a native alert by a re-entrant getter in that window.

For example, a Core batch that removes a rich dialog's children and detaches
the dialog remains one atomic batch. Hosts need no split batches, forced
refreshes or presentation workaround. Outside the synchronous clear, live
dialog classification and normal alert presentation remain dynamic. Existing
deferred modal replacement, binding setters and semantic event APIs are
unchanged; this does not add identity checks for late setters or reused IDs.
No public API, wire field, default or downstream opt-in changes.

## Unreleased: Apple transparent container presses

Rows, columns and boxes with `press-enabled` now retain their native semantic
tap region at exact `opacity: 0`, including when no `hover-opacity` is present.
Opacity affects paint; it does not disable the container's press action. For
example, changing only `opacity` from `1` to `0` preserves one semantic press
per native click at the same visual-box location without a geometry update.

The container gesture is attached after visual opacity and clipping, before
outer margin, on both plain and decorated surfaces. Its region includes the
surface padding while outer margin remains outside. Existing native disabled
behavior and child controls continue to govern activation. Native controls keep
their own actions; a container gesture is not added to other widget kinds.

The event and frame-table APIs are unchanged. Downstream hosts need no raw
pointer forwarding, synthetic press, opacity epsilon or cached-rectangle repair.

## Unreleased: Apple surface hover opacity

Apple surfaces now render typed `hover-opacity` while an enabled node is under
the native pointer. Hover opacity replaces the explicit `opacity` value rather
than multiplying it; when the pointer leaves, the base opacity returns (default
`1`). For example, `opacity: 0` with `hover-opacity: 1` is invisible until hovered.
Touch input without hover continues to use base opacity. Existing native
disabled emphasis remains a separate factor.

Plain and decorated surfaces both support this behavior. Adding, changing or
removing `hover-opacity` preserves the native content, draft and focus identity;
it does not switch the plain/decorated rendering path. The hover tracker uses
the laid-out visual box before outer margin, independently of paint opacity.
Hover does not synthesize semantic presses or alter the frame-reporting API.
Inline attributed Text runs remain part of their containing native text surface.

The wire property and its finite `[0, 1]` range are unchanged. Downstream hosts
need no protocol migration or pointer-event workaround.

## Unreleased: Apple overlapping frame producers

Transient SwiftUI view overlap can activate multiple frame reporters for the
same retained model. When the most recently registered reporter disappears,
the SDK now resumes the newest remaining live, active reporter that still
represents that current model. Geometry comes only from that reporter's own
matching sample. A reporter without a sample can resume registration and wait
for its next geometry callback; released or unrepresented reporters cannot
restore historical rectangles. Destructive model removal clears all registrations.

For example, if A publishes a frame, B temporarily supersedes A, and B then
disappears while A remains active, the next snapshot can contain A's latest
sample without requiring A's unchanged geometry to fire again. If A has been
released or the model was dropped, its old frame is not restored. Native inline
producers without a SwiftUI reporter retain their single-owner cleanup behavior.

`onFramesReport` and `emitFramesSnapshot()` retain their `[Int: CGRect]` API,
batched delivery and reported-geometry semantics. Downstream hosts continue
replacing their cached frame table on each report; no wire migration, layout
barrier, coordinate adjustment or host-side recovery is required.

## Unreleased: Apple frame snapshots retire dropped owners

Destructive `detach-subtree` and `drop-node` commits now revoke each removed
node's frame before clearing native query registrations, including inline Text
runs that have no separate SwiftUI view. Delayed geometry and disappearance
callbacks belong to their original model and mounted producer; they cannot
restore a dropped frame or overwrite or erase a replacement owner's frame.
A replacement model can publish at the same coordinates without waiting for a
later rectangle change, including when geometry precedes its mount callback.

`onFramesReport` and `emitFramesSnapshot()` keep their `[Int: CGRect]` API and
batched frame-table behavior. For example, after detaching a Text subtree,
the next snapshot omits its inline run IDs even before native teardown; if an
ID is recreated, its frame comes from the replacement layout. Downstream hosts
can continue replacing their cached table with each report. No wire change or
host-side coordinate workaround is required. A snapshot remains a table of
reported geometry, not a synchronous layout barrier for newly created nodes.

## Unreleased: Apple atomic subtree recreation

An accepted batch that destructively detaches a subtree and recreates its IDs
now publishes fresh retained models and child links from the final tree.
Previously, the accepted nodes could remain absent from the native view model.
For example, `detach-subtree(2)`, `create-node(2, search-field)` and reinserting
2 in one batch produces a new usable search node; old focus requests and drafts
do not belong to the replacement. This also applies across coalesced batches.
No wire-format change or client-side split into extra generations is needed.

## Unreleased: Apple minimum row height preserves tall content

A non-growing Row with default/stretch cross alignment and no explicit height
keeps its intrinsic height through the outer minimum-height surface. For
example, a `min-height: 24` row containing 261pt of stacked content stays 261pt
under parent compression instead of collapsing to 24pt around overflowing
children. Growing, explicitly sized and absolutely positioned rows keep their
existing sizing behavior.

## Unreleased: Apple native search focus capability

Hoisted iOS search fields now consume host focus requests once and report
keyboard ownership through SwiftUI's public search-focus binding on iOS 18+.
A request also refocuses an already active search interface after another input
takes focus. Hoisted search fields now honor the existing autofocus property.

iOS 17 search UI remains supported. Host `requestFocus` returns `false` for
`search-field` on iOS 17, and search-field ownership is not reported there:
search-interface activation alone does not identify keyboard focus. Downstream
hosts must check the returned Bool rather than treating acceptance as completed
native focus. Other text-input focus capabilities are unchanged.

## Unreleased: Apple inline newline boundary geometry

An inline text run ending with a newline keeps the downstream insertion line
in `lineRanges`, expressed as a zero-length range at the run's UTF-16 length.
This applies both at the document end and before a following text run. Hit
testing that line returns the run's end offset, consistently with `caretRect`.

## Unreleased: Apple grouped controls host anchored popovers

Named popover targets inside a button group now mount the same presentation
host and frame reporting as standalone nodes. For example, a Popover with
`anchor-target: "group-action"` can target that button's accessibility identifier
inside a `button-group`; group keyboard navigation keeps its existing behavior.

An anchored submenu child is presentation content, not menu label content. A
menu-item with its own text and only a positioned Popover child now keeps its
text label. Hidden children likewise do not replace the fallback label.

`available-height` bounds a native Popover's scrollable viewport. Overflowing
controls remain reachable by scrolling; short content keeps its ideal height.
The content stays mounted when its height crosses that limit, preserving drafts
and native control identity. Adding or removing the property also retains the
same native scroll and input controls. For example, updating a cap from 220 to
700, removing it, then restoring 220 does not clear an unbound input draft.
Native scrolling still clamps its offset when the viewport grows past the
content. Omit the property for an unconstrained ideal size.

## Unreleased: Apple sibling paint order and transparent inline wrappers

Row, Column and Box now place flow and absolute children in one sibling paint
scope. Their integer `z-index` values order complete child surfaces; equal values
retain wire child order. Absolute children still contribute no intrinsic extent,
gap or grow weight. For example, a Text with `z-index: 1` paints above an opaque
absolute selection layer with an omitted (zero) z-index. No client mutation or
selection transparency change is needed. Stack children also honor `z-index`.

Inside Text, `display: contents` wrappers now contribute their Text descendants
to the same committed TextKit document, recursively inheriting typography and
foreground. A label containing `text [box ~display:"contents" [text "Nov"]]`
therefore renders "Nov" instead of an empty label. The wrapper creates no native
box or reported frame; leaf Text nodes retain their ranges and geometry.
This inline behavior does not flatten wrappers in Row/Column flow layouts.

## Unreleased: `display: none` leaves flow layout on Apple

`display: none` children are now removed from the parent's flow
enumeration entirely — no frame slot, no `gap`/`space-between` spacing,
no `grow` absorption, and no `main: center|end` spacer suppression on
`row`, `column`, `box`, `stack` and the horizontal group kinds. Auxiliary
slots (menus, tooltips) and extension children are unchanged. Hidden
nodes still report no frames. Clients already treating `display: none`
as "not rendered" only lose the previously stray spacing; no migration
required.

## Unreleased: Apple macOS native split divider replaces the overlay handle

On macOS, native `split` columns (`NavigationSplitView`) now use the system
divider: held-pointer drags resize the sidebar natively and emit the existing
split value-change event, matching the iOS behavior. The detail-leading
overlay divider handle is removed, including its arrow-key and
`accessibilityAdjustableAction` stepping; keyboard and assistive
adjustments now go through the system control.

Model-driven `fraction` changes still resize the column programmatically:
the backend applies the requested width once per push through the
NSSplitView's public position API and tracks the rendered width locally.
Programmatic applies do not emit a `value-change` event — pushes were
never echoed back before. The divider keeps its flexible bounds
throughout, so drags are never locked.

Native resize events use the backing `NSSplitView` arranged pane width,
observed through its public resize notification. A child with `max-width`
no longer stops `value-change` events as the divider moves beyond that
child's width. Model-driven width applications remain silent.

Collapse and reopen through window chrome behave as before, including the
hairline-fraction value change reported on collapse and the rendered-width
report on reopen.

## Unreleased: macOS `requestFocus` accepts `button` and `menu-item`

`LUIAppleBackend.requestFocus(nodeID:)` previously accepted only text
inputs. On macOS it now also accepts `button` and `menu-item` nodes,
using the same contract: latest request wins, the pending request is
consumed once by the retained node it was issued for (including nodes
still awaiting mount), and `focusedNodeID` reports whichever control —
text input or generic — currently owns focus. Items rendered into real
`NSMenu`s (e.g. menu-bar menus) cannot take programmatic focus and never
consume a request. iOS behavior is unchanged: `requestFocus` still accepts
text inputs only there.

A focused macOS `menu-item` view now activates its existing `press` action on
Return, including an item focused through `requestFocus(nodeID:)`. Disabled or
replaced retained nodes do not activate. Real `NSMenu` items keep native handling.

## Unreleased: Apple parent-anchored submenus and hidden subtrees

A Popover with `anchor` but no `anchor-target` or explicit rectangle now attaches
to its retained parent. For example, a menu item's Popover child with
`anchor: "right"` opens beside that item in a native presentation; its child
buttons receive their own press events instead of becoming inactive label
content inside the parent button. Existing explicit targets and rectangles keep
their behavior. Presentation sides select SwiftUI's attachment edge: `right`
uses its trailing edge, and `below` uses its bottom edge. Popovers without
positioning props retain inline rendering.

On macOS, native popup arrows now target the trigger's cross-axis center.
AppKit controls body placement and screen-edge collision handling; its public
popover API cannot independently align the body and arrow. `start`/`end` no
longer pre-shift the attachment by the content size, which displaced the arrow
from its trigger. For example, `anchor: "below", anchor-alignment: "end"`
keeps its arrow over the trigger; it does not promise a trailing-aligned body
for an interior trigger. `stretch` still sets the minimum trigger width and
`anchor-alignment-offset` still shifts the actual attachment by the requested
points. iOS retains its content-extent alignment behavior.

`display: "none"` now omits a node's native subtree from rendering, layout and
frame reporting while keeping its retained identity and properties. Restoring
the display property mounts the subtree from those properties. Hidden ancestors
also suppress descendant popovers. For example, a hidden drag-instruction Box
remains available in the retained tree without painting its text over a table.

## Unreleased: Apple semantic color variable fallbacks

Color props now resolve nested `var(--name, fallback)` references against the
inherited `luiSemanticColors` dictionary. Registering either `--ls-primary-text-color`
or `var(--ls-primary-text-color)` satisfies the fallback in
`var(--ls-caret-color, var(--ls-primary-text-color))`; hosts do not need to add
each complete expression to the dictionary. Exact expression overrides retain
precedence, followed by the named variable and then its fallback. Fallbacks may
use existing semantic names or supported hex colors. A missing variable without
a usable fallback remains unresolved, preserving the property's existing default.

## Unreleased: Apple absolute children in flow containers

Box, Row and Column children with `position: absolute` are now excluded from normal
flow sizing, grow detection and gap distribution. Their typed edge insets use
the sized parent surface as the containing block, including opposing-inset
stretching. Adding or removing an overlay preserves the normal children's
control identities. For example, ``column [text "Draft"; column ~position:`absolute
~inset:0. [caret]]`` keeps the text's intrinsic height instead of stacking the
caret overlay below it. Backgrounds, rounded clipping and committed text
rendering remain unchanged.

A Box's positioned resize handle also stays outside normal flow. For example,
a 32-point header button and a 32-point absolute handle share the header surface
instead of creating a 64-point stack that can clip the header text.

An omitted Row/Column `gap` now means zero, matching the canonical flow default.
Applications relying on SwiftUI's previous implicit spacing should set an
explicit value, for example `column ~gap:8 children`.

Wire `opacity` applies to the complete node surface, including its background,
border and absolute children. An opacity-zero caret keeps its geometry but
does not paint its background; applications should continue emitting their
normal opacity updates for blinking.

## Unreleased: Apple retained popover presentation and menu child content

Apple popovers with `anchor-target`, `anchor-rect`, or `at` now use native
popover presentation. For example, ``~anchor_target:"pages-more" ~anchor:`below
~anchor_alignment:`end_`` attaches to the retained node whose
`accessibility-identifier` is `pages-more`; it no longer occupies an inline
layout slot. Named targets can mount later and can be standard or extension
nodes. Explicit rectangles and `at` use window coordinates. Native attachment
edges, alignment offsets and spacing follow the existing anchor properties;
on macOS the arrow remains at the trigger center and AppKit determines body
placement as described above. The platform performs screen collision handling.
Popovers without positioning properties retain their inline behavior.

Native dismissal emits the existing `dismiss` event for the popover, so
applications should handle `~on_dismiss` by removing its retained subtree.
Updates to a dismissed retained identity do not reopen it. Removing and
recreating it presents a new identity, including when the numeric ID is reused;
late native callbacks cannot dismiss that replacement. Programmatic removal
does not synthesize another dismissal event.

Menu items render their retained child content when supplied (including rows
with Text and icons). Items without children use their own text, then their
accessible name. Existing menu-item press events keep the menu item's ID.

## Unreleased: Apple input focus, native sidebar synchronization and safe resync

Apple hosts can call `backend.requestFocus(nodeID:) -> Bool` for standard
`text-field`, `secure-field`, `input`, `search-field` and `textarea` controls.
True means the request was accepted, including before the control mounts;
false means the node is unknown, disabled or not one of those controls.
The latest request wins and is consumed once through the existing SwiftUI
focus binding. Requests belong to the retained node identity: dropping and
recreating the same numeric ID never transfers an old request. For example:

```swift
guard backend.requestFocus(nodeID: inputID) else {
    throw HostError.invalidFocusTarget(inputID)
}
// When routing a later key event, identify the focused standard text input.
let targetID = backend.focusedNodeID
```

`focusedNodeID` is read-only and reports the focused standard text input, or
nil when none is focused. Extension controls keep their host-owned focus
registries. Existing autofocus, draft composition and wire events are
unchanged; hosts do not need to rewrite retained properties to repeat a focus
request. Replacing a retained input identity remounts its control, so a reused
numeric ID cannot carry the previous node's native draft or focus binding.
Focus requests materialize pending coalesced model commits before classifying
the target; a newly accepted retained input is focusable before its view mounts.

On macOS, a native sidebar nested directly in a manual split now reconciles
retained fraction changes with the parent's target pane proposal, including
during animation. Closing an outer right pane no longer caches a sidebar
width calculated from the previous, narrower parent. Ordinary window-only
resizing still preserves the native sidebar's width in points.

`applySnapshot(json:)` validates the replacement against a fresh retained tree
before clearing or publishing anything. A rejected snapshot throws and leaves
the existing tree, pending commits, generation and mounted identities intact;
the same generation can be retried with a valid authoritative snapshot.
Accepted snapshots keep their existing replacement semantics. Incremental
`apply` failure generation handling is unchanged.

Apple menu items now accept a nonempty `accessibility-label` without an own
`text` property, matching canonical admission. Native menu titles fall back
to their accessible content label when own text is absent. Existing text and
named-child forms remain supported; unnamed menu items still fail validation.
Committed TextKit foreground colors are resolved in the actual SwiftUI
environment before conversion to native colors, preserving semantic colors
across light and dark appearance.

## Unreleased: Apple typography variables, inline text and absolute stack children

Apple hosts can supply their current theme snapshot with the additive
`View.luiStyleVariables([String: String])` modifier or the matching
`EnvironmentValues.luiStyleVariables` key. For example:

```swift
LUISwiftUIRoot(backend: backend, rootID: rootID)
    .luiStyleVariables(["--ls-page-title-size": "36px", "--ls-page-text-size": "16px"])
```

The existing `font-size`, `font-family` and `line-height` properties now resolve
`var(...)` chains and nested fallbacks against this environment. For example,
`font-size: var(--ls-page-title-size, 32px)` uses the supplied 36-point title
size, or 32 points when the variable is missing. Custom property names are
case-sensitive. Missing or cyclic references use the referring fallback;
otherwise that typography facet leaves the inherited value unchanged. Literal
typography keeps its existing parsing and inheritance. Supported length units
are unchanged; this does not add CSS calculations or a stylesheet engine.
Updating the environment re-resolves references, including in committed
TextKit rendering. Raw retained properties stay unchanged, and the variable
environment is carried into sheet and custom-dialog presentation.

Nested `text` children now draw as inline runs in a shared native TextKit
layout instead of disappearing when the parent has no own `text` value. Each
run inherits typography and can override it with its own typed properties.
Wrapping and insertion positions come from the same layout that draws the
whole line. `textGeometry(nodeID:)` also works for those child runs and zero-width
U+200B pads: returned ranges and offsets are local to that child's UTF-16 text,
and its frame encloses its laid-out fragments in window-content coordinates.
Frame reporting includes these inline descendants. Snapshots still expire on
patches, layout changes, scrolling and unmounting; queried leaf text keeps its
existing API and presentation. For example, hosts can query each child of
`text [text "Hello"; text "\u{200B}"]` without inventing caret metrics or
turning inline runs into separate horizontal stacks.

The inline renderer handles Text descendants, including Text inside transparent
`display: contents` wrappers. Place icons and controls in sibling layout
containers; other non-Text inline children remain unsupported.

Apple `stack`, `panel` and `card` children with `position: absolute` now honor
their numeric `inset`, `inset-top`, `inset-right`, `inset-bottom` and `inset-left`
properties. For example, a 32-by-32 help button with `inset-right: 32` and
`inset-bottom: 45` stays that distance from its containing stack's right and
bottom edges as it resizes. Left/right remain physical edges in RTL layouts.
Opposing insets stretch an automatic dimension; explicit width/height keep
their existing constraints. Positioned children do not contribute to intrinsic
stack size; finite parent proposals define the containing block. Stacks without
absolute children keep their existing layout. Other positioning modes retain
their existing fallback behavior; hosts do not need to rewrite this wire data.

## Unreleased: Apple growing layout, collapsed splits and custom dialogs

Growing children in Apple rows now receive remaining width before flexible
containers with `grow: 0` (including the default when grow is absent). Empty
rows, slot boxes and closed columns no longer divide the main content width.
For example, `row [scroll ~grow:1. content; column [spacer ()]]` gives the scroll
the available width rather than half of it. Nested growing title content also
fills the space beside empty action/tag rows. Intrinsic single-line content
keeps its higher priority, growing siblings keep equal priority, and existing
explicit sizes and maximum widths still constrain layout. Hosts can keep their
typed grow and max-width properties; no extra host widths are needed.
Scroll content now takes its cross-axis minimum from the current viewport
proposal, so shrinking a window also shrinks a vertical scroll's content width
(or a horizontal scroll's content height) instead of retaining the old minimum.

Apple now admits `dialog` nodes without a `text` property, matching the canonical
OCaml protocol. A dialog may supply its heading and body through its retained
children. Previously, Apple rejected these batches with
`invalidBatch("modal surface requires text")` before the custom content could
mount. Existing native alert/action-sheet dialogs and titled sheets keep their
presentation and dismissal behavior; `sheet` still requires a nonempty `text`
property under the canonical contract.

For example, `dialog [column [heading "Create graph"; input (); button "Create"]]`
may omit the dialog's own title. Apple presents the existing custom SwiftUI
surface for this subtree, preserving its retained root and modal ownership.
Hosts do not need to inject a title into the wire batch or replace the modal
renderer.

Apple manual splits now omit the divider, focus target and resize interactions
when either pane has zero rendered width or `resize-handle-width` is zero.
For example, a right dock using `value: 1.0` and `gap: 0` no longer leaves a
focusable vertical line after the trailing pane closes. Expanded panes keep the
existing resize and accessibility behavior; reopening a dock uses the model's
existing split width/value update.

## Unreleased: desktop backend removal (breaking)

The native Go desktop backend, its Go module, host commands, capabilities,
generated contract manifest, exporters, build/test scripts and CI workflow have
been removed. There is no compatibility backend or alias.

Downstream hosts must use `platform/apple` for macOS/iOS SwiftUI,
`platform/android` for Android, or `platform/web` for Web/Melange.
Logseq keeps Electron for Windows/Linux desktop builds; LUI does not provide a
native Windows/Linux desktop backend.

The removed OCaml host constructor is no longer part of `host_kind` in
`Lui_protocol` or `Lui_elements`. Remove its match arms and select
`SwiftUIHost`, `KotlinHost` or `WebHost` for the actual host. Native host code
`5` is retired: it resolves to `GenericHost` and grants no bounded-row
capability. Rebuild downstream OCaml code; serialized OCaml values containing
the removed constructor are not compatible. Maintained host codes remain
`1` (Web), `2`/`258` (SwiftUI) and `4`/`260` (Kotlin).

For example, migrate a macOS host profile to:

```ocaml
let backend = {
  Lui_protocol.backend_profile =
    Lui_protocol.profile Lui_protocol.MacOS Lui_protocol.SwiftUIHost;
  apply_batch;
}
```

Build the Apple backend through the root Swift package:

```sh
swift build
# Shared OCaml gallery library for the maintained Apple host:
opam exec --switch=5.5.2 -- dune build examples/components/native/liblui_components.dylib
LUI_COMPONENTS_NATIVE_LINK_INPUTS="$PWD/_build/default/examples/components/native/liblui_components.dylib" \
  swift build --package-path examples/components/ios-swiftui --product LUIComponentsApp
```

Keep `platform/bridge`, `platform/services`, existing reducers and views, and
the mobile build tooling. Maintained host wire contracts, schemas and extension
fingerprints are unchanged. See the responsive layout entry above for
subsequent changes to native `shrink` support. Run
`make generate-component-schema` to regenerate the remaining shared, Apple and
Android schema artifacts; no desktop Go contract is generated.

## Unreleased: Apple desktop host resources, committed text and schema admission

`LUIAppleBackend` adds these main-actor APIs on macOS 14 and iOS 17:

```swift
func registerIcon(name: String, svg: Data) throws
func unregisterIcon(name: String)
func naturalImageSize(nodeID: Int) -> CGSize?
func textGeometry(nodeID: Int) -> LUICommittedTextGeometry?
func isCurrent(_ geometry: LUICommittedTextGeometry) -> Bool
func setScrollTop(nodeID: Int, top: CGFloat) -> Bool
func scrollIntoView(nodeID: Int) -> Bool
func scrollMetrics(nodeID: Int) -> (offset: CGFloat, contentSize: CGSize, viewportSize: CGSize)?
```

Register a complete SVG under a canonical `app:slug` name, for example
`try backend.registerIcon(name: "app:graph", svg: Data(contentsOf: iconURL))`.
Registration replaces the previous icon and invalidates mounted uses; a failed
validation leaves the previous registration intact. Unregistering an unknown
name is harmless. SVG data must describe a finite positive intrinsic size and
fit within 1 MiB. Both Swift packages pin SwiftDraw 0.24.0. Existing initial
icon sources and the public `LUIAppleIconSource` enum are unchanged.

`naturalImageSize` returns decoded source pixel dimensions before layout
scaling, thumbnail downsampling or source cropping, or nil until decoding
completes. It supports image, avatar and file-image nodes. Registered images
keep precedence over URL images. Changing the source or reusing a node ID
cannot return an earlier source's dimensions.

`LUICommittedTextGeometry` contains `nodeID: Int`, `generation: Int64`,
`incarnation: UInt64`, `text: String`, `frame: CGRect`, and
`lineRanges: [NSRange]`. The frame uses window-content, top-left-origin logical
points. `caretRect(atUTF16Offset:)`, `selectionRects(in:)` and `offset(at:)`
use text-local logical points and UTF-16 offsets. Display text, headings,
paragraphs and labels opt into native TextKit drawing when first queried, then
expose that same committed layout. Existing hosts that do not use this API keep
their original SwiftUI Text rendering on iPhone, iPad and Mac; editable controls
retain their existing native editing behavior.
Uncommitted, hidden and unmounted text returns nil. Retained snapshots remain
immutable; `isCurrent` rejects stale generations, source/layout changes,
scrolling, unmounting and node reincarnation.
Zero-width U+200B empty-block pads commit TextKit's actual line/caret metrics
during native layout even when drawing is culled; `caretRect(atUTF16Offset: 0)`
remains available without a synthetic font box.

Enable existing frame reports to retry pending resource/geometry queries:

```swift
backend.frameReportingEnabled = true
backend.onFramesReport = { [weak backend] _ in
    guard let backend, let geometry = backend.textGeometry(nodeID: blockID),
          backend.isCurrent(geometry) else { return }
    let caret = geometry.caretRect(atUTF16Offset: utf16Offset)
    // Add geometry.frame.origin to translate caret into window coordinates.
    _ = caret
}
```

Hosts storing UTF-8 byte offsets must translate them through their source run
spans before calling these native UTF-16 APIs. Search-match previews expose the
displayed excerpt as `geometry.text`.

The scroll controls bind to mounted native views without replacing the
ScrollView, its delegates or gestures. `setScrollTop` accepts a retained `scroll`
node and clamps a top-origin logical-point offset to its content range.
`scrollIntoView` reveals any mounted standard node in its nearest enclosing
native scroll viewport; it also returns true when already visible. For a
`scroll` node itself, this reveals its viewport in an enclosing scroll.
The methods return false for an unavailable target/viewport; missing IDs,
non-scroll `setScrollTop` targets and nonfinite offsets are flagged by false.
No exceptions or deferred commands are produced. `scrollMetrics` returns nil
for missing, non-scroll and unmounted nodes. Sizes are logical points; UIKit's
adjusted insets are excluded from the viewport and normalized out of offset.
Probes mount lazily on the first call, so even an already displayed node may
initially return false/nil. Retry using `onFramesReport`, guard pending requests
against node incarnation, and discard requests when their node is replaced.

```swift
backend.onFramesReport = { [weak backend] _ in
    guard let backend, let metrics = backend.scrollMetrics(nodeID: scrollID) else { return }
    if hasPendingScroll && backend.setScrollTop(nodeID: scrollID, top: requestedTop) {
        hasPendingScroll = false
    }
    updateScrollHeight(metrics.contentSize.height)
}
```

Vertical retained ScrollView content now fills at least its viewport width;
horizontal content fills at least the viewport height. Content can still exceed
that minimum. This fixes centered, growing columns collapsing to intrinsic text
width and applies consistently on macOS and iOS without changing scrolling axes.

Apple property admission now uses a matrix evaluated from canonical
`Lui_protocol.property_supported` and checked against the schema, instead of
limiting admission to rendered features. Schema-valid but unimplemented visual
hints are retained and may be ignored by rendering; they do not reject an
otherwise valid batch. Malformed values and graph invariants still fail
atomically. This admits, among others, button gap, icon opacity, shrink,
focus-within-enabled, zero-width resize handles and viewport anchor rectangles.
After changing canonical admission, run
`python3 tooling/generate_apple_admission.py --export`, followed by
`node tooling/generate_component_schema.mjs`; `--check` detects stale exports.

Split accepts exactly one sizing mode: `value` is a fraction, while
`first-pane-width` is an absolute logical-point width (including zero).
For example, replace a rejected `first-pane-width: 246` batch directly without
adding a synthetic `value`; do not send both properties. Absolute width stays
fixed as its container resizes, honors pane minimum widths, and emits
`value-changed` in logical points. Fractional mode emits fractions. Resize
origin uses the selected mode's units. The macOS fractional path without custom
handle properties continues to use `NavigationSplitView`; custom handles and
absolute sizing use the existing manual split path.

## Unreleased: native navigation sheet action foregrounds

Apple navigation sheet toolbar actions honor the button's existing `foreground`
property. For example, set `button ~style_class:"confirmation-action"
~foreground:"foreground" ~text:"Done" []` to use the current semantic foreground
for the title. The native toolbar placement, styling and disabled behavior stay
in effect. With no resolvable explicit foreground, the system default remains.
No wire-format or handler changes are required.

## Unreleased: shared iOS input surface

Standalone iOS text, secure, search, and combo box inputs use a padded field
with a semantic fill and a visible focus outline. Grouped text controls, native
form rows, multiline editors, and other backends keep their existing rendering.
The wire schema, edit events, and focus behavior are unchanged.

The fill resolves `input`, `surface`, then `muted` before the system fallback.
The focus outline resolves `input-focus`, then `primary` before the system
accent. Native SwiftUI extensions can use the same surface without changing
their own keyboard or submission configuration:

```swift
TextField("Email address", text: $email)
    .keyboardType(.emailAddress)
    .focused($focused)
    .luiInputSurface(isFocused: focused)
```

## Unreleased: one lui-agent protocol on every host

Scripts and coding agents can now drive a running app the same way on
Apple, Android and Web. The shared OCaml runtime answers every request, so
each host only carries strings.

A request is one flat JSON object with an `op`. The reply is one JSON object
with `ok`:

```json
{"op":"press","selector":"prop:accessibility-identifier=save"}
{"ok":true,"op":"press","node":42}
```

The protocol has these parts:

- **Ops.** `hello`, `tree`, `dump`, `find`, `prop`, `press`, `long-press`,
  `double-press`, `submit`, `dismiss`, `appear`, `change`, `type`, `toggle`,
  `value`, `key` and `ext`. Protocol version 2 adds `clock`, `journal`,
  `why`, `evidence`, `checkpoint` and `replay`. `hello` reports `protocol`
  (`"lui-agent"`), `version`, `host`, `generation` and `ops`.
- **Selectors.** They use the Drive scenario grammar: `id:N`, `kind:name`,
  `ext:identifier`, `text:needle`, `prop:name=value` and `prop:name=prefix*`,
  joined with `&`. A bare number is an id and a bare word is a text needle.
- **Gestures.** `press`, `long-press` and `double-press` go to the nearest
  ancestor that handles them. Every other action requires the selected node
  itself to handle the event.
- **Rejected requests.** A malformed request, unknown op, missing node or
  unsupported event gets `{"ok":false,"error":...}` and changes nothing.
- **Refused requests.** If an application handler raises, the call is refused
  in phase `agent`, the same way a refused native event is. Hosts answer
  `{"ok":false,"refused":true,"error":...,"diagnostic":{...}}`.
- **Patches.** An action's patch batches reach the host's normal patch path
  before the reply.
- **Clock.** An action may arm or cancel application-clock timers, so every
  native host re-reads the clock's next delay after each agent request, as it
  does after an event. Version-2 `clock` requests can query, pause, resume,
  advance or settle that deterministic clock.
- **Session evidence.** Version-2 `journal` and `why` expose accepted input
  and clock steps in order, with generation and retained-node provenance.
  `evidence` reports runtime flush diagnostics and explicitly keeps visual
  presentation unknown until a host acknowledgement contract exists.
- **Checkpoints and replay.** Version-2 `checkpoint` stores canonical tree
  evidence and deterministic clock time. `replay` constructs a fresh shadow
  reducer application only when that application opted in with
  `Lui_app.create_replayable`, advances the shadow clock to each journaled
  step's recorded clock time and to the checkpoint clock time, replays the
  journal, and reports whether checkpoint and final trees match. It never
  rewinds or mutates the live application. Individual host ticks outside the
  journal can still make replay diverge.

The new APIs, by layer:

- **OCaml.** `Lui_agent.handle`, `Lui_agent.app_target` and `Lui_agent.target`.
  `Lui_native_bridge.agent bridge request` answers through a started bridge,
  and `register` adds `<prefix>_agent` (for example `lui_kotlin_agent`).
- **C ABI.** Two new exports:

  ```c
  int32_t lui_ocaml_agent_utf8(const char *request, int32_t length,
                               void (*reply)(const char *json));
  int32_t lui_ocaml_agent(const char *request, void (*reply)(const char *json));
  ```

  Both return `1` when answered, including `{"ok":false}` replies. They return
  `0` when refused; in that case read `lui_ocaml_last_error` and resync as
  after any refused call. The batches go to the patch callback given to
  `lui_ocaml_start`, then `reply` receives the reply object.
- **Android.**
  - `LuiBridge.agent(request): String` blocks until the OCaml thread answers
    and queues the batches for the sink.
  - The JNI library exports `nativeAgent`.
  - `LuiAgentServer.start(port, answer)` serves the same line protocol on loopback. `answer` defaults to `LuiBridge.agent`.
  - The Components app starts it only in debug builds launched with
    `--ei lui-agent-port PORT`. The debug manifest adds `INTERNET`.
    Reach it with `adb forward tcp:PORT tcp:PORT`.

  ```kotlin
  val server = LuiAgentServer.start(port = 49380)  // after LuiBridge.start
  ```

- **Apple.**
  - `LUINativeAgent(library:recovery:)` (or `init(agent:recovery:)` with an
    `@_silgen_name` closure) answers requests and recovers refusals.
  - `LUIAgentServer.startFromEnvironment(answer:)` serves loopback TCP on the
    main queue when `LUI_AGENT_LISTEN` is set.
  - `LUINativeRefusalRecovery.recover(_:)` is `check(_:)` returning the
    failure.
  - The Todos, Split, Markdown, Components and Navigation hosts start the
    server in DEBUG builds. On the simulator, pass
    `SIMCTL_CHILD_LUI_AGENT_LISTEN=127.0.0.1:PORT` to `simctl launch`.

  ```swift
  let agent = LUINativeAgent(library: handle, recovery: recovery)
  agentServer = try LUIAgentServer.startFromEnvironment { agent.answer($0) }
  ```

- **Web.**
  - `Lui_web_agent.install target` sets `window.__luiAgent`.
  - When the page URL carries `?lui-agent=ws://127.0.0.1:PORT` (or
    `ws://localhost:PORT`), it dials that socket and answers each text frame.
    Other hosts are ignored.
  - A raising handler is answered as a refusal rather than thrown.
  - The Components and Chat pages install it.

  ```ocaml
  Lui_web_agent.install (Lui_agent.app_target ~host:"web" app)
  ```

### Refusing to drive a stale build

`tooling/lui_agent.mjs` is the client for every host. It accepts
`--tcp HOST:PORT` or `--ws-listen PORT`, and runs Drive-vocabulary script lines
(`press`, `type`, `toggle`, `expect`, `wait`, `expect-prop`, `dump`, …).
Protocol-v2 hosts also accept `clock`, `journal`, `why`, `evidence`,
`checkpoint` and `replay` script lines. The client speaks to version-1 and
version-2 hosts; the new lines naturally fail on a version-1 host. It reports
every failing line.

The build scripts now write `<artifact>.lui-build.json`. It holds the
artifact digest and the sha256 of every input file. The scripts that write it
are:

- the Android and iOS Components builds;
- the Navigation simulator build;
- the macOS `build-app.sh` scripts;
- `build_web_release.mjs`.

`--artifact PATH` refuses to drive a build whose receipt is missing, or whose
artifact or inputs changed. It names the command that rebuilds it and exits
with code `3`. `--unchecked` skips the check. `node tooling/lui_build_receipt.mjs
check --artifact PATH` runs the check alone.

```sh
OPAMSWITCH=5.5.2 bash examples/todos/macos-appkit/build-app.sh
LUI_AGENT_LISTEN=127.0.0.1:49380 examples/todos/macos-appkit/.build/debug/LUITodos.app/Contents/MacOS/LUITodos &
node tooling/lui_agent.mjs --tcp 127.0.0.1:49380 --artifact examples/todos/macos-appkit/.build/debug/LUITodos.app \
  'hello' 'tree'
```

### Compatibility

Every server is opt-in and listens on loopback only, so apps that do not set
`LUI_AGENT_LISTEN`, pass the Android extra or call `install` behave as before.

The wire format, events and existing exports are unchanged. Hosts that load
the library with `dlopen` resolve `lui_ocaml_agent_utf8` optionally; a
`LUINativeAgent` without it answers every request with an error.

## Unreleased: wire batches skip unknown nested fields

`Lui_wire.decode_batch` still rejects malformed tokens, unknown operations,
unknown node kinds, and unknown properties. Extra object fields — on the
batch or on an operation — are now ignored when their names are not part of
the operation schema, including nested objects, arrays, and null. Previously
only extra scalars were skipped, so a newer encoder's object field failed
the OCaml decoder.

Canonical encoder bytes are unchanged. Required fields stay scalars:
`"value": {"nested": true}` is still rejected. Duplicate keys are unchanged
(the first operation field wins; the last `generation` wins). Hosts should not
emit duplicate keys; the shared fixtures use unique keys.

```ocaml
let batch =
  Lui_wire.decode_batch
    {|{"schemaVersion":1,"meta":{"nested":[1]},"generation":1,"ops":[{"op":"drop-node","id":1,"trace":{"ok":true}}]}|}
(* generation = 1, ops = [DropNode 1] *)
```

## Unreleased: controllable application clock

Views schedule time-based work with `Lui_ui.after context ms action` and
`Lui_ui.every context ms action`. Both return a `Lui_clock.timer`, run on the
application's `Lui_clock.t` (`Lui_app.clock app`) and are cancelled when the
owning view scope is disposed; `Lui_clock.cancel` stops one earlier. Actions run
on the runtime thread like event handlers, so they may `send` directly:

```ocaml
let upload_button send : t =
  scoped (fun context ->
    let timer = ref None in
    button ~text:"Simulate upload"
      ~on_press:(fun _ ->
        Option.iter Lui_clock.cancel !timer;
        timer := Some (Lui_ui.every context 300. (fun () ->
          ignore (send Advance))))
      [])
```

Replace host-side `setTimeout`/`DispatchQueue`/`Handler` loops that only feed
actions back into the model with these timers: they become deterministic under
Drive and tests. Existing apps need no changes; a clock without timers costs
nothing and never wakes a host.

Time is in milliseconds (float). Host time only moves forward; the first
`Lui_clock.tick` anchors the clock without firing anything. `Lui_clock.pause`
makes host ticks no-ops, `Lui_clock.advance clock ms` moves simulated time and
fires due timers even while paused, and `Lui_clock.settle` fires every pending
timer (raising after 10,000 firings to stop runaway `every` loops).
`Lui_clock.settle_with_step` additionally runs a caller-supplied step after
each deadline. Time cannot
move from inside a timer action (`Invalid_argument`).

Host contract, implemented by every maintained host in this release:

- Native C ABI: new exports `lui_ocaml_clock_tick(double now_ms)`,
  `lui_ocaml_clock_advance(double ms)`, `lui_ocaml_clock_set_paused(int32_t)`
  and `double lui_ocaml_clock_next_delay(void)` (negative when nothing is due,
  paused or not started). After every call into the runtime the host reads
  `next_delay`, arms one wakeup and calls `clock_tick` with monotonic
  milliseconds when it fires. Bridges built with `Lui_native_bridge.register`
  get the OCaml side automatically.
- Android: `LuiBridge` reschedules a `Handler.postAtTime` wakeup on the
  `lui-ocaml` thread after every dispatch, ticking with
  `SystemClock.uptimeMillis()`. New JNI exports `nativeClockTick`,
  `nativeClockAdvance`, `nativeClockSetPaused`, `nativeClockNextDelay` and
  public `LuiBridge.advanceClock(ms)` / `LuiBridge.setClockPaused(paused)`.
  Custom JNI libraries must compile the updated `lui_jni_bridge.c`.
- Apple: new `LUIRuntimeClock` in `LUIAppleBackend`. Create it with
  `LUIRuntimeClock(library: handle)` for `dlopen` hosts or
  `LUIRuntimeClock(tick:nextDelay:)` with `@_silgen_name` functions, call
  `reschedule()` after starting the runtime and after every runtime call
  (typically `defer { clock.reschedule() }` at the top of `backend.onEvent`),
  and `cancel()` before `lui_ocaml_stop`:

  ```swift
  let clock = LUIRuntimeClock(library: handle)
  backend.onEvent = { event in
      defer { clock.reschedule() }
      // existing dispatch
  }
  ```

- Web/Melange: call `Lui_web.drive_clock app` once after `Lui_app.start`. It
  ticks from `performance.now()` with one armed timeout and flushes after each
  tick, using the new `Lui_clock.set_wakeup` hook.
- A timer action that raises is a refused call with phase `clock`: every
  native host routes tick results through its existing refusal recovery
  (diagnostic plus resync), exactly as for a refused event.
- In-process apps (tests, custom hosts) call `Lui_app.tick_clock app ~now` or
  `Lui_app.advance_clock app ms`, then `Lui_app.flush`, or register a
  `Lui_clock.set_wakeup` callback.

Drive scenarios gain `clock pause`, `clock resume`, `clock advance <duration>`
(`250`, `250ms`, `1.5s`) and `clock settle`. In-process sessions support all
four; FFI targets support all but `settle` and report the missing exports for
libraries built before this release; live websocket targets report the
command as unsupported.

## Unreleased: native bridge reports refused calls

When OCaml raises while a native bridge boots, dispatches an event, resyncs or
disposes, the C entry still returns `0` and delivers no batch. The bridge now
also records a diagnostic, and the new export returns it:

```c
int32_t lui_ocaml_last_error(void (*receiver)(const char *json));
```

It hands `receiver` one JSON object, clears it, and returns `1`; it returns `0`
when no diagnostic is pending. A later accepted call also clears it.

```json
{"bridge":"Todos","phase":"dispatch","node":42,
 "message":"invalid property value ...","recovery":"resync"}
```

`phase` is `boot`, `dispatch`, `resync` or `dispose`; `node` is present for a
dispatch. Batches recorded before the exception are discarded, so the host
mirror is stale: report the message, then call `lui_ocaml_resync` and apply its
snapshot rather than keep rendering what mounted before the throw. The bridge
still prints the exception to stderr.

The wire format, existing exports and return codes are unchanged. A host that
does not adopt the export keeps its old behavior. Resolve the symbol
optionally to stay compatible with older libraries. A `0` without a pending
diagnostic is argument validation in C, which records no patches and needs no
resync. OCaml callers can read the same record with
`Lui_native_bridge.last_failure` and `take_failure`. Bridges registered with
`Lui_native_bridge.register` gain `<prefix>_last_error` automatically, so
`lui_kotlin_last_error` exists for JNI.

Every maintained host now consumes it:

- **Android**: `LuiBridge` logs the failure, requests a snapshot through the
  existing resync path and notifies the optional `LuiBridge.failureListener` on
  the main thread with a `LuiRuntimeFailure`. A failed `start` reports its
  diagnostic the same way. The JNI library exports `nativeLastError()`.

  ```kotlin
  LuiBridge.failureListener = LuiBridge.FailureListener { failure ->
      showError("${failure.phase} failed: ${failure.message}")
  }
  ```

- **Apple**: `LUIAppleBackend.applySnapshot(json:)` replaces the retained tree
  with a `lui_ocaml_resync` batch. `apply(json:)` drops that batch as stale
  because it reuses the current generation. `LUINativeRefusalRecovery` wraps the
  two exports for hosts that load the C ABI themselves, and the Todos, Split,
  Markdown, Components and Navigation hosts use it. Hosts that resync outside
  this helper must use `applySnapshot` as well.

  ```swift
  let recovery = LUINativeRefusalRecovery(library: handle)  // or closures over @_silgen_name exports
  recovery.check(pressFunction(Int64(node)))

  func apply(json: String) throws {
      if recovery.isReceivingSnapshot {
          try backend.applySnapshot(json: json)
      } else {
          try backend.apply(json: json)
      }
  }
  ```

- **Drive**: the FFI driver fails the scenario line with the diagnostic, for
  example `target refused dispatch at node #1: …`, and rebuilds its model from
  a resync snapshot. `Drive.Model.clear` empties a model before a snapshot.

- **Web/Melange** runs OCaml in-process and has no C boundary. Exceptions
  still surface as uncaught JavaScript errors and no patches are dropped, so
  nothing changes there.

## Independent flex shrink

`row`, `column` and `box` accept `?shrink:float`. The typed `ShrinkValue`
property uses wire name `shrink` and accepts only finite, nonnegative floats.
Only these three standard kinds admit it. Web maps it to CSS `flex-shrink`.
With ADR 0015, the generic, SwiftUI and Kotlin profiles also accept explicit
shrink values. Earlier hosts may ignore or reject the property.
Extensions/raw markup do not gain a shrink property or escape hatch.

Omitting or removing shrink preserves/restores the existing default factor 1.
Setting or removing it does not change `grow` or flex basis. Existing callers
need no changes. New callers must use a host supporting this property and a
LUI version that knows the new wire name; older hosts reject that opt-in.

For a bounded, clipped single-line strip, opt in on each direct pill container:

```ocaml
row ~flex_wrap:`nowrap
  [row ~shrink:0. [text ~value:"First" []];
   row ~shrink:0. [text ~value:"Second" []]]
```

Use the existing typed overflow property on the strip for clipping. Shrink on
the strip itself does not disable shrinking its children. Remove unnecessary
child `grow` props to keep intrinsic sizing; do not substitute `grow:0` for
`shrink:0`.

## Unreleased: opt-in container focus-within observation (Web)

`row`, `column` and `box` accept `?on_focus_within:(bool -> unit)` on
Web/Melange. Installing the callback enables the new boolean
`focus-within-enabled` property and receives `FocusWithinChanged (node, within)`.
Without the callback/property, observation is off and existing views are unchanged.
The callback does not make the container focusable or change keyboard traversal.

After mount/enable settles, the observer publishes one current snapshot, then
only distinct transitions. True means focus is on the container or inside its
rendered subtree. Moving between descendants does not emit an exit/reentry pair.
Web coalesces local `focusin`/`focusout` checks at the microtask boundary, also
checking after retained child removal. Web does not treat a popup/portal outside
the subtree as inside merely because it is attached to a trigger.
Window activation is not a second condition
on retained focus membership; this is not an application-activation callback.

Web can observe focus within transparent boxes through their retained DOM subtree.

Disabled/inert ancestors normalize membership to false, including a terminal
false for a previously focused subtree. Re-enabling observes current membership
again. The last value is recorded before dispatch, so reducer patches do not
cause repeated feedback. Same-node reconciliation retains the observation;
opt-out or node retirement discards it. A new incarnation receives a fresh
snapshot. Unmount cancels delayed checks without dispatching to a dead node.

SwiftUI, Kotlin and Generic host profiles explicitly reject this property,
including explicit false; Apple and Android raw-wire hosts reject it too.
Cross-platform applications must omit the callback on those paths, not expect
silent no-event support. No Apple/Android focus framework or focusable group is
introduced. Their existing focus behavior and appearance properties are unchanged.
Rebuild the shared OCaml application and Web host together for the added
event constructor and native `lui_ocaml_focus_within_changed` bool callback.
Older native libraries remain usable without this opt-in; attempting to deliver
the new event to a library without its callback fails explicitly.

For example, replace per-control focus handlers with one row-owned signal:

```ocaml
row ~on_focus_within:(fun within -> Signal.set toolbar_focused within)
  [comment_body; reactions; toolbar]
```

Combine that signal with the existing hover state to drive typed toolbar opacity.
No new focus-within opacity property or data migration is needed.

## Unreleased: Android editable Combobox menu focus

Android suggestion menus anchored beside a `combobox` retain keyboard focus in
the input while the menu is open, so edits continue to emit text changes and
filter the shared model-owned options. The native Material popup no longer
takes input focus from an editable anchor, and the anchor stays mounted when
its menu appears or disappears. Other dropdown and context menus keep their
existing focus and dismissal behavior.

Existing `stack [combobox ...; dropdown_menu ...]` integrations need no API or
wire changes; keep the query and filtered options in the shared model rather
than manually refocusing or remounting the input after each edit. Apple and Web
behavior is unchanged.

## Unreleased: Android growing content and Gallery navigation

Android columns apply `grow` only when their vertical extent is bounded.
Inside a vertical scroll viewport, growing children retain their authored
height or intrinsic content height instead of collapsing and overlapping
following controls. Bounded columns still distribute remaining height;
applications do not need to remove `grow` from scroll-contained textareas.
Android dialogs also render the existing `description` property above their
retained body. Neither correction changes the wire format or event ABI.

Android columns (`column`, `box`, `table`, `card`, `panel`, list sections and
sheet bodies) now measure without subcomposition. The decision to distribute
remaining height among `grow` children is made at measure time, so the same
column can be measured intrinsically by its parent, including inside a row with
`cross = stretch`, whether or not any child grows. Children also keep their
composition, focus and editor state when a sibling's `grow` changes between 0
and a positive value. In a bounded column, growing children share the remaining height;
in an unbounded measurement, they keep their natural height. An intrinsic height
query reports enough height for every growing child's weighted share to fit its
content, matching Compose `Column` weights.

No application changes are required. For example, this layout previously threw
an intrinsic-measurement exception on Android and now renders with both columns
matching the tallest cell:

```ocaml
row ~cross:`stretch
  [ column ~grow:1. [ text ~value:"Natural column" [] ]
  ; column ~grow:1. [ text ~grow:1. ~value:"Growing child" [] ]
  ; text ~height:96 ~value:"Tall cell" [] ]
```

The native Android component Gallery now derives a Material navigation drawer
from the retained page roots and renders one selected page at a time. Shared
OCaml model state remains authoritative across page switches; navigation is
host-only and introduces no public LUI component. Its mobile E2E runner uses
the checked-in `platform/android/gradlew` wrapper.

## Unreleased: preserve Apple and Android backends

Apple/iOS and Android remain maintained backends alongside macOS SwiftUI and
Web/Melange. Their backend sources, packages, example hosts, mobile tooling,
Drive probes and CI jobs are restored after their unintended removal.

Downstream applications such as `logseq/mobile` and `logseq/logseq_journal`
must keep their native backend dependencies:

- SwiftPM consumers retain the `LUIAppleBackend` or `LUIAppleBackendStatic`
  product from the root package or `platform/apple` package. For example,
  Journal can continue using `JOURNAL_LUI_PACKAGE_PATH=../lui/platform/apple`.
- Android consumers retain the `platform/android/lui` Gradle module and its
  JNI bridge. The optional `platform/android/drive` instrumentation module
  remains debug-only.
- Schema generation emits `LUIWireSchema.swift` and `LuiWireSchema.kt` as
  well as the shared OCaml/PPX artifacts. Regenerate all of them from the
  current schema, including the modal transition declarations below.
- Mobile build/test scripts, Maestro flows, Apple/Android CI and
  `make test-apple` remain supported. See the
  [component gallery guide](../examples/components/README.md) for commands.

Restoration does not rename public APIs, change host defaults or event
semantics, or change wire batches and capability negotiation. Keep existing
SwiftUI/Kotlin host integrations. The separate desktop migration still relocates
the shared C bridge to `platform/bridge`
as described below; it does not restore the retired SDL renderer.

## Unreleased: modal surface transitions

`dialog`, `drawer`, and `sheet` now accept `~transition:string`, like
`popover`. The wire `Transition` property is admitted on these modal kinds;
`Root` and `Tooltip` remain excluded, and transition values retain the same
validated CSS shorthand grammar.

Pass the transition to the surface constructor rather than a post-mount
property bind or a child container:

```ocaml
dialog ~transition:"opacity 200ms ease-out, transform 200ms ease-out"
  [text ~value:"Content" []]
```

Web applies this declaration to the real retained modal surface, preserving
its opening/closing animation, focus restoration, and exit-paint lifecycle.
Omitted transitions keep the existing host defaults.

## Unreleased: retired SDL renderer and portable host services

The former
`platform/native` OCaml/SDL renderer, its executables, packaging tools,
renderer-specific plugins and native test jobs are removed, not deprecated.
There are no compatibility aliases or fallback renderer. Web/Melange and
the Apple/Android hosts remain supported; mobile backend retirement is not
part of this desktop migration.

The shared `lui_ocaml_*` C ABI moved byte-for-byte to
`platform/bridge/lui_ocaml_bridge.c` and
`platform/bridge/lui_caml_dispatch.h`. Symbols, event dispatch, ownership,
capability negotiation and wire batches are unchanged. Update source/header
dependencies and include paths in downstream build rules; keep application
bridge callbacks and `examples/*/native` libraries. These directories contain
shared OCaml applications, not the removed renderer. The GC runner is now
`opam exec -- sh platform/bridge/stress/run.sh`.

Exactly two former native libraries remain, under `platform/services`:

| Public library | Module | Dependencies and runtime |
| --- | --- | --- |
| `lui.plugin` | `Lui_plugin` | OCaml standard library (`Mutex`); unchanged registry API |
| `lui.plugin_fetch` | `Lui_plugin_fetch` | `yojson` and `lui_plugin`; runtime libcurl on macOS/Linux and libdl on Linux |

Their public names and modules are unchanged; no SDL or renderer dependency
is required. Fetch keeps its existing unsupported-platform error outside
macOS/Linux; this move does not add Windows HTTP transport.

Every other public library formerly supplied by `platform/native` is removed:

- Renderer/layout/resources: `lui.backend`, `lui.blit`, `lui.d3d11`,
  `lui.flex`, `lui.gl`, `lui.gpu`, `lui.host`, `lui.image`, `lui.layout`,
  `lui.media`, `lui.metal`, `lui.paint`, `lui.retained`, `lui.raster`,
  `lui.resource`, `lui.resource_loaders`, `lui.scene`, `lui.spatial`,
  `lui.store`, `lui.svg`, `lui.text`, `lui.text_dwrite`, `lui.text_pango`,
  `lui.theme`, `lui.vulkan`.
- Input/platform services: `lui.a11y`, `lui.ax`, `lui.ax_linux`,
  `lui.ax_windows`, `lui.gamepad`, `lui.ime`, `lui.input`, `lui.resilience`,
  `lui.shell`, `lui.shell_linux`, `lui.shell_windows`, `lui.updater`,
  `lui.webapp`, `lui.webview`, `lui.window`, `lui.window_linux`,
  `lui.window_windows`.
- Tools/plugins: `lui.cli`, `lui.e2e`, `lui.e2e_json`, `lui.ed25519`,
  `lui.pkg`, `lui.pkg_linux`, `lui.pkg_webapp`, `lui.pkg_windows`,
  `lui.plugin_gamepad`, `lui.plugin_glass`, `lui.plugin_sqlite`,
  `lui.plugin_terminal`, `lui.plugin_updater_ui`, `lui.plugin_websocket`,
  `lui.plugin_webview`, and the `lui_pkg` executable.

The shared `lui` runtime/element API remains. Keep reducers, signals and views
in OCaml and embed the shared application library with `platform/apple` on
macOS/iOS, `platform/android` on Android, or `platform/web` for Web output.
Replace renderer-specific Dune libraries with `lui` and only the portable
services actually used. Replace custom
`../../../platform/native/lui_ocaml_bridge.c` and adjacent header dependencies
with `../../../platform/bridge/...` at the same relative depth.

The old `examples/components/webview-shell` depended on removed `lui.webapp`
and `lui.webview` and is deleted; use the Apple Components host or the existing
Web build described in [the Component gallery guide](../examples/components/README.md).

Historical entries below describing the removed renderer record previous
releases; they do not promise those APIs remain available. Build and schema
checks do not establish visual parity or native interaction acceptance.

## Unreleased: Native Windows Fetch transport

`Lui_plugin_fetch.available ()` can now return true on Windows. The same
`lui.plugin_fetch` library and `plugin:fetch` request and response fields are
used on every supported desktop platform. Windows uses the system WinHTTP
trust and proxy configuration, with no additional DLL to ship.

Windows supports HTTP and HTTPS. For example, existing callers can continue
to use `Lui_plugin_fetch.perform (Lui_plugin_fetch.request image_url)` for
remote images. Windows follow mode rechecks the URL policy on each redirect,
blocks HTTPS-to-HTTP downgrades, and drops explicit credentials when the
redirect changes origin. Windows rejects credentials embedded in HTTP or
HTTPS URLs. Supply credentials in an explicit `Authorization` header instead.
The fetch timeout covers the full request, including redirect hops and response
body reads. Setting `timeout_ms` to zero disables this deadline. Use the
application's local-file loader for file URLs on Windows.

## Unreleased: Apple minimum scroll viewport reference

Apple hosts may set the optional `EnvironmentValues.luiMinimumScrollViewport`
to a scene-global `CGRect` measured outside navigation keyboard avoidance and
editor safe-area insets. Windowed `virtual-list` first-section minimum heights
use the reference's bottom edge minus the scroll view's top edge, rather than
the already-reduced local viewport. Actual scrolling and visible-range tracking
are unchanged. With the default `nil`, existing local viewport measurement is
preserved; no wire-format change is required.

For example, measure a `NavigationStack` background using
`GeometryReader` with `.ignoresSafeArea(.all, edges: .bottom)`, then pass
`.environment(\.luiMinimumScrollViewport, measuredFrame)` to the stack.
The background reports `proxy.frame(in: .global)` without changing keyboard
avoidance on the interactive content. Update the frame on geometry changes so
rotation and split-view resizing still change the minimum height normally.

## Unreleased: Apple virtual-list first-section height retention

The legacy windowed `virtual-list` keeps `data-first-section-count` and
`data-first-section-inset` as a minimum viewport height for its first section.
The remaining space now belongs to the last real row instead of a synthetic
lazy-list slot. Scrolling, pinned editing and scroll requests therefore retain
the same logical row positions while row measurements survive recycling.
Content taller than the minimum still grows normally; it is never clipped.

No wire or application changes are required. For example, a source with
`data-first-section-count=2` and `data-first-section-inset=136` still reserves
at least the unobscured viewport height minus 136 points for its first two
rows. `data-scroll-index=2` continues to address the third logical row, without
an application-supplied padding offset. Sparse virtual-list sources are unchanged.

## Unreleased: Native dialog transitions keep a fixed zoom origin

Retained enter/exit motion no longer re-reads a surface's resolved rect
each frame while a track is running. The zoom anchor stays where the
transition started, so dialogs whose layout is still settling no longer
drift or shake during the fade/zoom. No view or wire changes are required.

## Unreleased: Android Drive sample safe drawing insets

The optional `:drive-sample` Activity now explicitly enables edge-to-edge and
wraps `backend.Content()` in `Box(Modifier.safeDrawingPadding())`. Controls
respect current system-bar, display-cutout and IME insets instead of relying on
fixed content padding. This changes only the sample's host layout; renderer
defaults, native protocol v1, measured-coordinate conversion and strict
occlusion checks are unchanged.

Applications that copied the sample should call `enableEdgeToEdge()` and
apply Compose safe-drawing insets at their content boundary, or use their
existing screen-specific inset handling. Do not compensate by shifting Drive
coordinates or allowing input through SystemUI windows. See
[`platform/android/drive/README.md`](../platform/android/drive/README.md).

## Unreleased: DEBUG iOS read-only Drive probe

DEBUG iOS builds add `LUIAppleBackend.debugDriveSnapshot()` and
`LUIDriveSnapshotProbe.startIfEnabled(backend:window:environment:)`. These APIs
are absent in Release and on other platforms. Retain the probe after the
single foreground key window is ready, and call `stop()` during host teardown.
Wrap host references in `#if DEBUG`:

```swift
#if DEBUG
driveProbe = try LUIDriveSnapshotProbe.startIfEnabled(
    backend: backend, window: window
)
#endif
```

No listener opens unless `LUI_DRIVE_PROBE=1` is explicitly supplied. The probe
temporarily enables frame collection and restores its settings without
replacing existing callbacks. It binds only IPv4 loopback (default port 49378)
and accepts versioned read-only snapshot requests; it has no Drive action or
semantic event endpoint. This is debug access for trusted local processes,
not authentication against other local applications.

Native input belongs to the separate Drive XCTest UI-testing target, never
the app binary. Selector actions require explicit stable native accessibility
identifiers and do not fall back to labels, coordinates or semantic events.
Frame coordinates are window-local logical points, not screenshot pixels.
Existing production event behavior and transport contracts do not change.
See [`platform/apple/DriveProbe.md`](../platform/apple/DriveProbe.md) for a
complete host hookup, protocol and lifecycle example. Apple-SDK compilation
and Simulator/device input verification are separate integration gates.

## Unreleased: Optional Android native Drive host

Android renderer defaults and existing semantic integrations are unchanged.
`LuiBackend.inspect()` is a new opt-in, UI-thread-only read-only inspection
API. Close its `LuiInspection` handle to remove inspection semantics and
layout observers. Snapshots copy retained nodes and carry host-local
incarnation guards; native targeting requires attached, visible geometry.

For an API 30+ debuggable test variant, add
`debugImplementation(project(":drive"))`, register
`DriveTarget.attach(activity, backend)` after `setContent` behind an explicit
debug intent flag, and close the handle in `onDestroy`. Declare
`dev.lui.drive.DriveInstrumentation` only in the debug manifest. Keep the
optional library, INTERNET permission, runner and test IME out of release
artifacts. The sample supplies separate debug/release hooks.

```sh
# The debug app must already be installed; this clears its Activity task.
adb forward tcp:49377 tcp:49377
adb shell am instrument -w -e drive true \
  -e activity your.debug.package/.MainActivity \
  your.debug.package/dev.lui.drive.DriveInstrumentation
# In another terminal, with a Drive version supporting loopback TCP:
drive --tcp 127.0.0.1:49377 --input native scenario.drive
# After the run:
adb forward --remove tcp:49377
```

Native protocol v1 is unchanged: initial hello, full frames, then ops establish
readiness; fresh ops and full frames precede each correlated result. Wire
coordinates/deltas are content-viewport dp, converted to screen pixels at OS
MotionEvent/KeyEvent injection. No action falls back to LUI semantic events.

Text replacement uses a real InputConnection and requires deliberately
selecting the test-device IME; `type` is not advertised otherwise. The host
never enables/selects an IME itself. Preserve and restore the original IME,
or use the explicit `--test-device` sample launcher. Missing selection or
geometry, stale incarnations, disabled/hidden targets, detectable native
occlusion and unsupported input fail explicitly. Offscreen targets need
native scrolling; there is no selector auto-scroll.

Settling is bounded model/layout/draw/accessibility quiet, not application or
network idle, or proof of every render-thread animation. Accessibility cannot
prove the behavior of arbitrary invisible custom touch interceptors;
unmeasured modals/extensions and system UI need separate instrumentation.
Already running input cannot be rolled back. Compile/protocol/lint checks
are not device-input evidence. See
[`platform/android/drive/README.md`](../platform/android/drive/README.md)
for complete integration, input and cleanup limits.

## Unreleased: Native icon prop paints above state backgrounds

On the retained Native host, an `icon` prop on `menu-item` and
`number-stepper` now paints with the node's content — after its
`background`, `hover-background`, and `pressed-background` fills —
instead of in the default chrome layer underneath them. A hovered or
pressed control keeps its glyph visible; previously any declared state
background covered the icon. No view or wire changes are required.


## Unreleased: Native menu keyboard navigation

The retained Native window host opens a focused menu trigger with Return or
Space. Menu keyboard traversal includes enabled submenu triggers. Right,
Return, or Space opens the highlighted submenu. Left or Escape closes that
submenu and returns focus to its trigger. Menu typeahead clears its prefix
after 500 milliseconds of inactivity.

For example, a menu with a regular item followed by
`submenu ~text:"Type" entries` now reaches Type with Down and opens it with
Right. Hosts should keep forwarding native keyboard events and advancing the
existing window clock. This uses the existing menu constructors and wire
events.


## Unreleased: Web submenu placement through layout wrappers

Web dropdowns owned by a `menu-trigger` or `menu-item` now find their semantic
menu container through layout wrappers before choosing a default side. A
`context-menu`, non-picker `dropdown-menu`, or ``popover ~role:`menu`` qualifies.
For example, the following opens the submenu at logical inline-end (right in
LTR, left in RTL), rather than below its trigger over the following row:

```ocaml
popover ~role:`menu [column [submenu ~text:"Property type" entries]]
```

Top-level `menu` and `submenu` calls without a semantic menu ancestor retain
their below-trigger default. Listbox dropdowns and popovers without typed
``role:`menu`` stop the lookup; a DOM `role` data attribute is not a substitute.
Applications that use popovers as menu containers should pass the existing
typed ``~role:`menu`` only on those containers, not on ordinary dialogs.

Explicit `anchor` values, viewport collision handling, pointer corridors, hover
and keyboard behavior are unchanged. No constructor, wire, schema or native-host changes are required.

## Unreleased: Web nested-layer Escape ownership

Web layers now route Escape from their content through the shared topmost-layer
dispatcher before application document shortcuts run, even when those shortcuts
were registered before the layer opened. With a popover inside a dialog, the
first Escape dismisses only the popover; the next dismisses the dialog. This also
works when focus remains on the popover trigger inside the dialog. Target-local
handlers still run first, and `defaultPrevented` and composition guards remain
unchanged. Consumed Escape does not reach document shortcuts.

Applications should keep `dialog ~on_dismiss:close_dialog` and
`popover ~on_dismiss:close_popover` as the owners of dismissal rather than closing
both in a document Escape shortcut. No constructor, wire, native-host or other
keyboard behavior changes are required.

## Unreleased: Apple closed drawer visibility

An overlay drawer's retained panel is hidden once closed. On iOS the panel uses
a retained hosting controller inside a plain UIKit container. Closing sets the
container's `accessibilityElementsHidden`, then detaches the hosted view from the
window when the animation completes. Reopening attaches the same hosted view.
The hosting controller and its SwiftUI content remain retained throughout;
hidden hosting views can otherwise leave virtual accessibility proxies in the
window despite SwiftUI and UIKit visibility flags.
The panel remains mounted after its first reveal, preserving scroll position,
native state and the inherited SwiftUI environment when reopened. Pinned
split-view drawers, wire props and drawer events are unchanged; no application
migration is required.

## Unreleased: Android button labels in horizontal scrolls

Android icon/label buttons measure their natural content width before allocating
space to the label. Both leading and trailing icon groups therefore retain their
text in horizontal scroll containers instead of reducing a weighted label to zero
width. Explicitly constrained buttons still reserve icon space and ellipsize long
labels; no application workaround or new props are required. Other hosts and
press events are unchanged.

## Unreleased: Android list and menu content padding

Android `list-item` and `menu-item` apply authored padding inside their native
Material controls, replacing native padding on each specified edge rather than
adding a second outer inset. Unspecified edges retain Material defaults. An
authored fixed height removes unspecified native vertical padding so compact
nested controls do not consume the label's entire height.

Compact selection rows can keep their existing geometry:

```ocaml
list_item ~height:44 ~padding_vertical:0 [
  menu_item ~height:44 ~padding_vertical:0 ~text:"Choice" ~selected:true []
]
```

Remove explicit padding or height to use the corresponding Material defaults.
Native selection, press events, disabled states and other hosts are unchanged;
no wire or schema migration is required.

This guide records changes applications must consider when updating LUI.
Keep it alongside the implementation: every public constructor, wire contract,
default, event or compatibility change must receive an entry before release.
Changes below are unreleased work following PR #271.

## Unreleased: Android button content alignment

Android buttons center their label or icon/label group using the native Material
control. Custom child content now honors child `grow`; descendant text inherits
the button's `text-alignment` (center by default) unless it declares its own.
Icon/label pairs reserve space for either leading or trailing icons and ellipsize
long labels within the remaining width. Other hosts and press events are unchanged.

`text-alignment` no longer implicitly expands a label or its button to the full
available width. Adjacent aligned buttons therefore keep their natural widths.
Use explicit sizing when expansion is intended:

```ocaml
button ~grow:1.0 ~text_alignment:`center ~text:"Continue" []
button ~grow:1.0 [text ~grow:1.0 ~value:"Continue" []]
```

An explicit child `text_alignment` still takes precedence. No wire/schema
migration is required.

## Unreleased: Compile-time element nesting diagnostics

With `lui.ppx` enabled, statically resolved illegal element nesting now fails
during compilation with a `LUI nesting:` diagnostic, the parent/child kinds and
the offending source location. Admission rules are generated from the existing
runtime protocol; valid constructors, node IDs, events and wire batches do not
change. Applications without the PPX retain the existing runtime checks.

For example, replace `context_menu [button ~text:"Copy" []]` with
`context_menu [menu_item ~text:"Copy" []]`. A `tree` needs row containers, so
replace `tree [text ~value:"Item" []]` with
`tree [row [text ~value:"Item" []]]`. Menu/toolbar restrictions also apply through
statically resolved local values, nonrecursive helpers, `List.map`/`concat_map`,
list concatenation, conditional/match/exception branches and structural wrappers.
`separator`, `menu` and `submenu` use their actual underlying node contracts.

Correlated branches over immutable booleans or `Lui_ui.host context` retain their
relationship, including aliases, negation and boolean matches. For example,
`let child = if android then dropdown_menu [] else context_menu [] in
if android then menu_trigger [child] else button [child]` remains valid.
Separate effectful condition calls are not assumed to return the same value.

Structural `reactive`, `if_` and `keyed` callbacks mount without an anchor; when
one returns another structural primitive, the runtime creates a transparent Box.
The checker accounts for that Box rather than treating every dynamic wrapper as
transparent. For example, avoid nesting `if_` inside `reactive` under a
`context_menu`: choose the `menu_item` branch directly instead. `virtual_rows`
requires a direct `virtual_list` parent and must be its sole child; use
`virtual_list [virtual_rows ~source ~key ~cmp ~mount ()]`, not a sibling row or a
structural wrapper around `virtual_rows`.

This is a bounded source-level check, not a replacement for the type checker or
runtime validation. Unknown external functions/modules, recursive results,
runtime signals and expressions beyond the analysis budget can still require
runtime checks. Lexically shadowed constructor/module names are not assumed to
be LUI nodes. No type casts or protocol migration are required.

## Unreleased: Android text wrapping and overflow

Android text, labels and paragraphs now honor the existing `white-space` and
`text-overflow` properties. For example, `text ~white_space:"nowrap"
~text_overflow:"ellipsis" ~value:"Long title" []` stays on one ellipsized line
inside a constrained row. `pre` disables soft wrapping while preserving explicit
line breaks; omitted properties retain wrapping and clipping. Existing
`line-clamp` limits remain supported. No wire/schema migration is required;
other hosts are unchanged.

## Unreleased: Android sheets expand for text input

Android sheets that support the medium detent now expand when the software
keyboard is visible, keeping form fields and actions above the IME. Hiding the
keyboard leaves the sheet expanded; dismissal and explicit height constraints
are unchanged. Existing `sheet ~detents:"medium,large" [...]` forms need no
application workaround or wire/API migration. Apple and other hosts are unchanged.

## Unreleased: Web component defaults and interruptible Accordion motion

Web buttons without `size` now use the same height and padding as `size:default`.
On the iOS simulator profile, small buttons retain a smaller label while icon
buttons have a square 44px target. Separators without `orientation` now render
horizontally; vertical separators stretch across their row and have a one-em
minimum height when their parent has no definite height. Explicit typed sizes
and spacing remain supported; set `~min_height:0` when intentionally requesting
a shorter vertical separator. For example, `button ~text:"Save" []`
no longer needs ``~size:`default``, and `separator []` no longer needs
``~orientation:`horizontal`` to be visible. Remove padding or separator-height
workarounds added only to compensate for the missing defaults.

Web dialogs now separate their title and body, use the theme border color and
respect the simulated device width rather than the desktop browser width.
Explicit dialog heights remain supported and scroll when content does not fit;
omit `~height` for content-sized forms, as in `dialog ~width:380 ~padding:24 [...]`.
The gallery's rename form now follows this content-sized pattern. Simulated
keyboard space is still reserved while a field has focus, but is labelled as a
noninteractive placeholder instead of displaying striped keyboard chrome.
Use the host keyboard for text entry; this is not a software keyboard or IME.

Accordion expansion and collapse now transition from the current rendered
height, including when reversed mid-animation. Completion callbacks from an
older transition cannot hide or resize a newer one. The retained panel and
children, controlled `selected`/`on_toggle` behavior, linked accessibility
semantics and reduced-motion behavior are unchanged. Panel padding now belongs
to an internal `.lui-accordion-body` wrapper, allowing the animated panel to reach
zero height without a final padding jump. Applications styling that internal
panel's padding should move it to their content or the body wrapper. No OCaml
constructor, event payload or wire-schema migration is required.

## Unreleased: Apple drawer SDK compatibility

The Apple drawer builds with the existing Xcode 26 / Swift 6.2 toolchain again.
Its iOS 27.1 vertical-bar scene reader is compiled only when the SDK supplies
SwiftUI 8.1 or later, excluding Mac Catalyst, whose SDK lacks these iOS-only APIs.
The existing runtime iOS 27.1 availability check still applies. Older SDK builds
and Mac Catalyst retain the standard drawer presentation, even when run on a
newer OS; builds using a supported SDK retain the vertical-bar-aware presentation.

No constructor, wire schema, event or application source migration is required.
For example, an existing `drawer ~selected:is_open main sidebar` is unchanged;
rebuild its Apple host with the iOS 27.1 SDK or later to enable vertical-bar
adaptation on supported devices.

## Unreleased: Apple native button styles on OS 26

On iOS/iPadOS 26 and macOS 26, independent `button` and `toggle_button`
controls use the system's Liquid Glass button styles: absent/default, outline
and secondary variants use `.glass` (secondary keeps its secondary tint), while
primary and destructive use `.glassProminent` (destructive keeps its red tint).
Prominent labels retain readable white foreground ink when the application
sets an inherited foreground style. Standalone icon-only default buttons also
use `.glass`, rather than the former borderless style. The native styles supply
the glass material and interaction; applications should remove custom action
backgrounds, corner radii and padding that would cover the system treatment.

Ghost/content buttons remain borderless. Tab triggers keep their tab styling;
the default whole-row Form action remains automatic, and default icon-only
controls in native List rows remain borderless. Hoisted toolbar children retain
the system toolbar style, while cells inside an existing glass capsule remain unadorned
instead of drawing a second glass surface. Button actions, disabled/focus state,
selection tint and declared hit-target dimensions are unchanged. Earlier Apple
OS releases retain their existing bordered/borderless/automatic mapping. This
is a host presentation change only: there is no OCaml constructor, wire schema
or fingerprint migration. For example, existing
``button ~variant:`primary ~text:"Save" ~on_press:save []`` needs no source
change; remove any separately supplied background to see native prominent glass.

## Unreleased: Apple wrapping rows

Apple now honors the existing `row` property `flex-wrap: "wrap"`. Previously it
was decoded but rows always used a single HStack. No constructor, wire schema or
extension fingerprint changes. Rebuild the Apple host to enable the behavior;
existing ``row ~flex_wrap:`wrap ~gap:16 children`` needs no source migration.
Absent/`nowrap` retains the existing HStack path. This change is row-only: it
does not implement wrapping for `box` or `column`.

A finite width proposal (including zero) bounds each line; nil/infinite width
uses one natural-width line. Children are measured before breaking lines, and
an oversized child is remeasured with the bounded proposal. An explicitly fixed
child that cannot shrink occupies its own line and may overflow that line; it
does not widen the reported bounded row. Empty rows have zero size. `gap` is the
minimum space between items and between lines; no gap precedes the first item or
follows the last line.

`main` start/center/end/space_between applies independently to each line, with
logical horizontal placement mirrored in RTL. `cross` start/center/end/stretch
uses that line's maximum measured height. Positive `grow` shares remaining line
width proportionally after intrinsic bases and gaps; a `spacer` has a zero basis
and grow at least one. Growing children are remeasured at their allocated width
before line heights are finalized. Unbounded proposals do not allocate infinite
grow space. There is no geometry-to-state feedback or application-specific grid.

## Unreleased: Android pointer event capability checks

Android now checks the existing shared node-kind contract before emitting
`PointerDown` or `PointerUp`. The `pointer-enabled` property is also set by
ordinary input, submit, toggle and hover subscriptions; it does not grant every
pointer event to every node kind. Text fields and other unsupported kinds no
longer emit a rejected down/up pair before their native interaction. Supported
pointer kinds and the existing `role="treeitem"` opt-in continue to receive
down/up events when `pointer-enabled` is true. Disabled nodes remain inactive.

For example, an existing `text_field ~on_input:handle_input []` requires no
application change: native editing still emits `TextChanged`, without synthetic
down/up events. Existing `row ~on_pointer_down:handle_down
~on_pointer_up:handle_up []` handlers keep their shared event contract. Context
menu position observation remains independent of down/up capability, so an
attached context menu still observes its long-press location on a text control.

Pointer input restarts when the down/up capability changes. `PointerUp` is sent
only after the observed gesture releases, not from coroutine cancellation during
recomposition or removal. The shared receiver's strict unsupported-event checks,
wire schema, handler subscriptions and other platforms are unchanged. Rebuild
the Android host with this renderer; no source or wire migration is required.

## Unreleased: Web scoped theme mode

The Melange DOM backend now consumes the existing `theme-mode` property instead
of rejecting it during DOM application. `light` and `dark` select the default
Web palette and native control color scheme for the node's subtree; `system`
follows `prefers-color-scheme`, even inside a forced light or dark ancestor.
Nested modes override outer modes, including an explicit `light` mode under a
host `.dark` class. Removing the property restores the nearest enclosing mode
or the existing host appearance when no enclosing mode is present. Unthemed
hosts keep their existing default appearance.

For example, keep sending
`{"op":"set-prop","id":1,"property":"theme-mode","value":"dark"}`
to switch a mounted root to dark mode, or use `"light"` / `"system"` for the
other modes. Send
`{"op":"remove-prop","id":1,"property":"theme-mode"}`
to stop overriding its inherited mode. No wire, schema or application API
migration is required. Rebuild and deploy the Web stylesheet together with the
Melange backend; updating only the DOM code does not provide the scoped palette.

Open sheets and other portals follow their retained logical ancestry across
mode updates, property removal and reparenting, rather than the portal's physical
DOM parent. An explicitly themed portal keeps its own mode, and a detached
portal retains its last mode while exiting. Theme mode only selects palette
tokens: it does not rewrite explicit foregrounds, author colors, disabled states
or responsive styles. Custom token tables (`theme`) are a separate contract and
remain outside this Web receiver change.

## Unreleased: Android inherited foreground and scoped appearance

Android now applies a container's `foreground` to uncolored plain text in its
subtree, with the nearest explicit container color winning. An explicit text
leaf `foreground` still wins; an absent, empty, or whitespace-only value
inherits rather than resolving to transparent. Use `foreground: "transparent"`
or `"#00000000"` when transparency is intentional. Node colors resolve after
the node's own `theme` tokens and effective appearance, so a foreground token
on the same node uses the newly supplied palette. Removing a container's
`foreground` restores the nearest ancestor's color without remounting.

For example, set `{"op":"set-prop","id":2,"property":"foreground","value":"#EAE4DA"}`
on a Night tools column to color uncolored descendant text, and use
`{"op":"remove-prop","id":2,"property":"foreground"}` to resume inheritance.
Applications that relied on uncolored child text ignoring a container's
foreground should set a color explicitly on those leaves. This does not apply
the inherited color to every `TextStyle` or override Material buttons' native
enabled, disabled, selected, focus, and accessibility behavior.

Android `theme-mode: "dark"` and `"light"` now switch the scoped Material 3
color scheme as well as adaptive semantic tokens. `"system"` restores the
host's effective appearance, even under an explicitly dark/light parent;
removing `theme-mode` inherits the nearest parent again. Scoped schemes retain
the host's custom `LuiTheme(light = ..., darkScheme = ...)` palettes rather than
replacing them with defaults. For example, set a child node to `"system"` to
use the host palette inside a dark subtree, then remove that property to return
to the parent's dark palette. Applications that relied on an explicit `system`
silently inheriting the parent should remove that property instead. Material
controls and sheet chrome now follow the effective scoped scheme; their native
state colors remain owned by Material. No shared schema, wire format, or event
contract changes are required.

## Unreleased: Android text line clamps

Android now accepts the existing positive-integer `line-clamp` property on
`text`, `heading`, `paragraph` and `label`, matching the shared OCaml contract,
and passes it to those Compose text nodes as `maxLines`. Previously the Android
validator rejected this property, including in authoritative snapshots, and the
renderer had no line-limit consumer. This is not a numeric normalization change.

For example, keep sending
`{"op":"set-prop","id":2,"property":"line-clamp","value":1}`
to limit a text node to one line. Sending
`{"op":"remove-prop","id":2,"property":"line-clamp"}`
restores its original unlimited-line default. Nodes without the property keep
their previous behavior; button labels, text controls and other text consumers
are unchanged. No shared schema, wire, event or application rewrite is required.

## Unreleased: Android single-line text placeholders

Android placeholders now follow their control's line policy: `text-field`,
`secure-field`, `input`, `search-field` and `combobox` keep placeholders on one
line and ellipsize overflow. `textarea` placeholders continue to wrap. Previously
a narrow or zero-width field could wrap its placeholder character by character,
inflating a single-line control and its containing row to hundreds of dp even
though the editable text itself was single-line.

The wire format, default control height and `grow` behavior are unchanged. For
example, keep sending `{"op":"set-prop","id":2,"property":"placeholder","value":"Search this book…"}`;
no fixed height or placeholder rewrite is necessary. Applications must still
provide usable width or responsive toolbar alternatives: this correction does
not make a field usable when other row children consume all available width.

## Unreleased: Apple normalizes all floating wire properties

Apple now normalizes integral JSON numbers to its floating retained value for
every shared `FloatValue` property, not just the previously covered subset.
JSONDecoder can decode `2.0` or `2e0` as an integer; previously, for example,
`{"op":"set-prop","id":4,"property":"letter-spacing","value":2.0}`
rejected the entire batch even though the OCaml producer emitted a valid float.

Existing normalization remains for `item-extent`, `grow`, `anchor-offset`,
`anchor-alignment-offset`, `source-x`, `source-y`, `source-width`, `source-height`,
`value`, `min`, `max`, and `step`.
Newly covered properties are `first-pane-width`, `resize-origin`,
`resize-handle-offset`, `opacity`, `label-opacity`, `letter-spacing`, `inset`,
`inset-top`, `inset-right`, `inset-bottom`, `inset-left`, `hover-opacity`,
`pressed-opacity`, `disabled-opacity`, `width-viewport`, `height-viewport`,
`min-width-viewport`, `max-width-viewport`, `min-height-viewport`,
`max-height-viewport`, `popup-x`, `popup-y`, `available-height`, and
`collision-padding`.

No application migration or JSON rewriting is needed: continue emitting numeric
values, including integral floats such as `letter-spacing: 2.0` or `opacity: 1.0`.
Fractional numbers keep their existing behavior. Boolean and string values are
not converted; integer-only properties are unchanged. Property/kind admission,
finite-value checks, numeric bounds, and atomic batch rollback are unchanged.
The OCaml protocol and generic native ABI are unchanged.

## Unreleased: Android accepts wrapping preserved text

Android's retained text-flow validator now accepts `white-space: "pre-wrap"`,
matching the existing shared OCaml and Apple vocabulary for this mode. Previously
a valid batch such as `{"op":"set-prop","id":2,"property":"white-space","value":"pre-wrap"}`
was rejected atomically, including authoritative snapshots, even though Compose
`Text` already preserves the supplied text and wraps by default.

No application wire rewrite is required: keep sending `pre-wrap` for canonical
text whose whitespace must be retained. This only corrects validation; it does
not add CSS whitespace processing or change rendering of `normal`/`nowrap`.
Android still rejects `pre-line`, `pre`, unknown strings and non-string values.

## Unreleased: Linux native clipboard ownership result

`Lui_shell_linux.clipboard_write : string -> bool` keeps its signature but
now returns the synchronous `gtk_clipboard_set_with_data` ownership result.
Previously `true` only meant a GTK clipboard object existed after calling
the void `gtk_clipboard_set_text` function. It was not an ownership ACK.
There is no new checked/compatibility API or wire change. Existing
platform-selected `Shell.clipboard_write` callers keep compiling; callers
that ignore the result still do not receive a guarantee.

On Linux, `false` means missing clipboard support, ownership refusal,
allocation failure, or rejected text: invalid UTF-8, embedded NUL, or
`INT_MAX` bytes or more. The maximum accepted length is `INT_MAX - 1` bytes.
Rejected text is not silently truncated. Empty text is valid. The
implementation copies the entire accepted UTF-8 string before
acquisition, advertises GTK's text targets, serves requests through that
owned copy, and frees it on ownership loss/clear/replacement. Failed
acquisition frees the new copy immediately without first clearing the
clipboard. The result is not inferred from a readback, change counter,
transport enqueue, or SDL return value.

Replace an unchecked destructive continuation:

```ocaml
ignore (Shell.clipboard_write selected_text);
delete_selected_text ()
```

with an ownership-gated continuation using the existing platform-selected
Shell module:

```ocaml
if Shell.clipboard_write selected_text then
  delete_selected_text ()
else
  report_clipboard_write_failure ()
```

If the application forwards this result asynchronously, its success
continuation must additionally revalidate the original editor/selection
owner before deleting; an ownership result does not authorize a stale edit.
Keep failure handling explicit and never acknowledge an unhandled request.

Call the Linux Shell on the GTK UI thread and continue running `Shell.pump`
there while owning the selection, including when no frame needs repainting.
The existing pump iterates GLib's default main context and serves the data
and clear callbacks; no extra loop, thread, or event API is introduced.
`true` does not promise external paste success, indefinite ownership, or
clipboard-manager persistence after exit. Successful acquisition retains
the old `gtk_clipboard_set_text` helper's `gtk_clipboard_set_can_store`
hint; that void capability hint is not a persistence ACK. No explicit
store/manager handoff is added. macOS retains its existing
`NSPasteboard.setString` BOOL result; other backends and their input limits
are unchanged and are not newly qualified by this Linux change.

## Unreleased: shared component API

### Apple drawer swipes can interrupt transitions

Compact Apple drawers now accept a reverse swipe while an opening or closing
animation is in progress. Previously, those swipes were discarded until the
transition completed. The new drag owns the interaction lock, so completion
callbacks and delayed model acknowledgements from the previous transition cannot
unlock descendant controls during it. Vertical gestures and outward swipes keep
their existing rejection rules.

No wire or application code migration is required. Continue acknowledging each
`ToggleChanged` event through the drawer's controlled `selected` property. For
example, after an opening gesture emits `checked=true`, publishing `selected=true`
while the user has begun closing acknowledges that opening gesture without
restarting its animation or cancelling the closing drag.

### Owned pointer gestures on Row and Box

`row` and `box` now accept `?pointer_capture:bool`, `?on_pointer_down`,
`?on_pointer_move`, `?on_pointer_up` and `?on_pointer_cancel`. Capture defaults
to false. The new wire property is `pointer-capture`; the new events are
`PointerMove (node, detail)` and `PointerCancel (node, detail)`. Both use the
existing `pointer_detail` payload and client-space coordinates. Its modifier
mask is unchanged: Ctrl=1, Shift=2, Meta=4, secondary pointer button=8.

With capture enabled, an admitted primary down owns movement and completion
outside the handle. `PointerUp` means successful release; Escape, host blur,
capture loss, pointer cancellation, disablement and removal cancel instead.
A captured gesture does not activate Press, PressDetail or a context menu.
Handle cancellation by discarding the preview, never by committing it:

```ocaml
box ~pointer_capture:true
  ~on_pointer_down:begin_preview
  ~on_pointer_move:update_preview
  ~on_pointer_up:commit_preview
  ~on_pointer_cancel:discard_preview []
```

Applications should also discard owned preview state when their view unmounts;
a removed node cannot receive subsequent application events. Existing nodes
without capture retain their pointer/press behavior and do not subscribe to
movement or cancellation. The feature is implemented on Web; adding
the shared vocabulary does not qualify other native hosts for captured gestures.

The Web DOM setter now accepts `pointer-capture` and clears its capability marker
on removal. The retained property continues to control gesture ownership;
changing or removing it resynchronizes the existing pointer listeners and cancels
any active preview. Native DOM capture still begins only on an admitted trusted
primary down, not when the property is applied. Existing typed handles, including
the example above, require no migration or application fallback.

Row and Box also admit `NavigationKey` when `?on_navigation_key` is provided:
arrows, Home/End, PageUp/PageDown, Enter, Space and Escape, preserving Shift.
No handler means no navigation subscription. Keyboard focus still belongs to
the application's normal typed focus/role configuration.

### Row and Box navigation focus ownership

On Web, Row/Box navigation callbacks only receive keys owned by that focused
container, never keys from a descendant checkbox or editor. Web stops
propagation after an admitted navigation event. Disabled and inert ancestors
block navigation. Other controls retain their existing navigation behavior;
no handler still means no subscription. Applications can replace a container's
raw keydown bridge with `row ~on_navigation_key:handle_row_key ...` without
intercepting keys typed inside child controls. Web containers retain the
application's normal focus configuration, such as `~data_attrs:["tabindex", "0"]`.

Native OCaml makes navigation-enabled Row/Box containers focusable for pointer
and Tab focus. Only the actually focused node receives navigation; child
checkboxes and editors keep their default keys. Disabled/inert ancestors,
hidden containers, modal scope and IME composition block container navigation.
Ctrl/Meta/Alt combinations remain outside this navigation subscription; Shift
is preserved. Existing button navigation and Enter/Space activation are unchanged.

### Checkbox mixed state and modifier-aware proposals

Checkbox gains `?indeterminate:bool` and its reactive binding, defaulting to
false. The wire property is `indeterminate`. This is presentation and
accessibility state; it never changes accepted `checked`. Activating a mixed
checkbox proposes true. The next model update decides whether to retain or
clear the mixed state.

`?on_toggle_detail` opts in to `ToggleChangedDetail (node, checked, modifiers)`
through `toggle-detail-enabled`. Its independent physical-key modifier mask is
Ctrl=1, Shift=2, Meta=4, Alt=8; it must not be interpreted as the legacy
PressModifiers/pointer mask, whose bit 8 denotes a secondary pointer button.
The existing `?on_toggle`, bool `checked`, and `ToggleChanged` event are
unchanged. If both handlers are installed each receives one proposal; do not
apply the same state transition twice. With no detail handler no detail event
is emitted.

The Web DOM setter now accepts `toggle-detail-enabled` and clears its capability
marker on removal. This fixes a render failure for typed `~on_toggle_detail`
subscriptions; existing consumers require no migration or event fallback.

Mixed rendering and accessibility state are currently implemented only on Web.
Web also implements mixed-to-true proposals and
`ToggleChangedDetail` events.
Apple and Android recognize the shared property vocabulary and perform typed
admission; this does not qualify them for these behaviors.

The Native OCaml window input path now supports mixed-to-true proposals and
opt-in `ToggleChangedDetail` for primary clicks and focused Enter/Space
activation, including the physical Ctrl/Shift/Meta/Alt mask above. It does not
mutate accepted `checked` or `indeterminate`; a model echo decides the state.
Disabled/inert ancestors suppress checkbox activation. Legacy bool-event
admission is preserved, and without `toggle-detail-enabled=true` no detail event
is emitted. This qualifies only the window pointer/keyboard input contract,
not native mixed painting, accessibility state or accessibility-action producers.
Native consumers can use the typed `~on_toggle_detail` example below without
an application-level event fallback; handlers that also subscribe to `~on_toggle`
must still avoid applying the proposal twice.

```ocaml
checkbox ~checked:all_selected ~indeterminate:some_selected
  ~on_toggle_detail:(function
    | ToggleChangedDetail (_, checked, modifiers) ->
        select_rows ~range:(modifiers land 2 <> 0) checked
    | _ -> ()) []
```

### Pending-aware application model reads

`Lui_app.model app` now returns the latest reduced model even before a pending
signal update is published. This applies to regular, extension-enabled and
reloadable application constructors. Reading the model does not flush the
scheduler, run view updates or emit patches; view signals keep their existing
batched publication semantics.

An async context fence can capture `(Lui_app.model app).context_revision` before
starting a request and read it again before accepting the response. The revision
must be incremented by the reducer for every context publication, including an
A-to-B-to-A sequence in one flush. A published view signal cannot replace this
fresh read because intermediate updates may be coalesced. Existing callers that
read after `Lui_app.flush` require no changes; callers that intentionally need a
published view snapshot must read their borrowed model signal instead.

### Bounded row generation for virtual lists

`virtual_list` continues to accept literal children and `keyed` sources. Those
forms retain every LUI row even when the host virtualizes its views. Applications
with large collections can opt into `virtual_rows` as the sole direct child:

```ocaml
(* Before: every item owns a mounted LUI row. *)
virtual_list ~height:400 [
  keyed ~source:rows ~key:(fun row -> row.id) ~cmp:Int.compare ~mount:row_view
]

(* After: the host requests a window of rows. *)
virtual_list ~height:400 ~overscan:5 ~item_extent:32. [
  virtual_rows ~source:rows ~key:(fun row -> row.id) ~cmp:Int.compare
    ~scroll_key:(fun row -> Printf.sprintf "row-%d" row.id)
    ~mount:row_view ()
]
```

The business data source and its key index remain complete. On Web,
SwiftUI and Kotlin hosts that advertise window feedback,
only requested rows, overscan and active interaction pins own mounted scopes,
signals, handlers and host controls. Overlapping windows preserve row identity;
eviction disposes the row and a later visit creates a fresh incarnation.
Store persistent editor values, selection and other row state in application
data and bind them as controlled values. Late events cannot target a replacement
incarnation. Source reorders preserve still-existing mounted keys until the host
acknowledges the new source generation.

The source signal is borrowed. A `reactive` derivation passed as `~source` is
created and disposed per mount by the PPX, following the same ownership rule as
`keyed`. Rebuild the PPX together with LUI. `scroll_key` is optional unless a
lazy parent uses a nonempty `scroll_target`; it resolves targets without mounting
intermediate rows. Duplicate item keys or scroll keys are errors.

Updated SwiftUI and Kotlin hosts implement the same bounded source contract.
Literal children and the older application-managed window conventions retain
their existing behavior. An individual row may still own a large descendant
subtree, and host geometry caches may scale with source size.
Virtual rows require positive logical geometry: a zero-height or empty root
keeps a positive estimate or a host minimum of one pixel. This avoids
repeatedly expanding the mounted window when blank rows collapse during layout;
positive compact rows retain their measured heights.

SwiftUI and Kotlin retain their semantic platform profiles, including native
extension selection. Their native startup handshake uses these codes:

| Host | Legacy code | Bounded-row code |
| --- | --- | --- |
| SwiftUI | 2 | 258 |
| Kotlin | 4 | 260 |

The new C export `lui_ocaml_virtual_rows_version()` returns 1 and is safe to
probe before starting the runtime. Updated Swift loaders select code 258 only
when this optional export is available. The Android JNI bridge exposes the
corresponding optional version probe before selecting code 260. Older libraries
and older host clients keep codes 2/4 and receive the complete eager collection.
Rebuild the OCaml application, native bridge and updated host together to enable
bounded rows. An unrelated or unknown host code does not enable this capability.

`Lui_app.create`, `create_with_extensions`, `create_reloadable` and
`create_reloadable_with_extensions`, and both `Lui_runtime.create` constructors,
accept an optional `~virtual_rows:bool` override. The default is true for Web,
SwiftUI and Kotlin profiles and false for Generic. The override is fixed
before mounting the view and persists through reload without changing the host
profile. Custom native initializers must pass the negotiated capability:

```ocaml
let host_profile = Lui_native_bridge.profile platform_code host_code in
Lui_app.create
  ~virtual_rows:(Lui_native_bridge.virtual_rows_supported host_code)
  (Lui_native_bridge.backend bridge host_profile)
  initial_model reducer view
```

A custom Generic host may explicitly opt in after implementing the complete
window protocol. Passing false preserves eager behavior on any semantic host.
Code constructing a runtime record directly must account for its new immutable
`runtime_virtual_rows` capability; prefer the runtime constructors.

Custom Swift event switches and Kotlin sealed-event handlers must forward the
new `virtualWindow` / `VirtualWindow` maintenance event to the native window
entry point, independently of application visible-range subscriptions.
Apple's legacy C event callback appends kind 20 with legacy node argument 0;
its JSON object carries authoritative integer `node`, `generation`, `first`,
`last` and `pins` fields so IDs are never narrowed to the callback's Int32 node.
The typed Swift event and the native OCaml window ABI retain full native integer
precision. Existing ordinary callback kinds remain unchanged.

Sparse wire producers set `virtual-total-count`, `virtual-generation` and
`virtual-indices` together on the existing `virtual-list` node. The indices are
a canonical JSON integer vector parallel to committed children, strictly
increasing and within the logical count. Optional `virtual-scroll-index` is -1
for a missing target or a valid logical index. Invalid final metadata rejects
the entire batch. Internal `VirtualWindow` feedback uses a half-open interval
and direct row node IDs for pins. Public `VisibleRange` keeps its inclusive
range convention. The new event precedes `ExtensionEvent`; native consumers of
raw OCaml variant tags must rebuild for its shifted extension-event tag.

### Native host compatibility

Updated Apple hosts accept the existing `navigate-enabled` flag on buttons and
the canonical text-entry kinds. Updated Kotlin hosts accept the existing
`navigation` and `navigation-heading` list-item roles, with native selected-item
and heading accessibility semantics. These properties already come from LUI
constructors and the shared Gallery; applications need no source changes.
Custom native validators must preserve the canonical finite kind and role sets
when accepting sparse virtual-list metadata.

Kotlin ordinary lists use intrinsic column layout when their parent provides
unbounded vertical space, preserving the outer scroll owner. Finite viewports
retain native lazy-list scrolling and row targets. Applications can keep an
ordinary list inside `scroll` without adding an artificial fixed height.
Authored compact list-item heights preserve readable text by removing native
vertical content padding while retaining horizontal insets and native input.
Sparse Kotlin collections expose the supported native forward/backward scroll
actions on their viewport even when interactive rows cover its content.

The Apple C bridge now closes its ARC-owned window safely during reset.
The existing reset entry point and application lifecycle API are unchanged.

### Large-batch encoder memory

The shared OCaml encoder processes large batches without retaining
per-operation JSON copies. Wire bytes, integer precision and application APIs
are unchanged. Rebuild application libraries to include the encoder improvement.

### Nested toolbar focus ownership

On Web, a toolbar owns one keyboard Tab stop across its nested button and toggle
groups. Group refreshes no longer create additional stops after model updates;
arrow navigation continues through the complete toolbar sequence. Standalone
groups retain their own roving focus behavior. Applications need no source change.

### Toast keyboard dismissal

On Web, Escape now dismisses the open toast containing keyboard focus. Escape outside a toast, during IME composition, or after another handler
consumes the event leaves notifications open. Applications should handle the
existing dismiss event by removing that toast from their model. Independent
notifications retain their own lifetimes.

The Gallery now demonstrates one notification per activation and disables its
trigger while open. Its four-second duration is demo configuration; component
defaults are unchanged.

### Virtual-list configuration becomes typed

The OCaml constructor keeps its existing optional arguments:

```ocaml
virtual_list ~overscan:0 ~item_extent:32. rows
```

Previously these arguments generated `data-overscan` and `data-item-extent`
attributes inside `data-attrs`. They now generate the `overscan` integer and
`item-extent` float properties. `overscan` must be nonnegative; zero disables
extra rows. `item-extent` must be positive and finite and estimates unmeasured
rows; actual row measurements remain authoritative.

Applications using the constructor need no source change. Custom hosts and
wire consumers must recognize the two new properties. Legacy semantic
attributes remain readable during migration. Explicit typed properties take
precedence; removing a typed property restores the legacy attribute or host
default. Removing both restores the host default.

Prefer constructor arguments over hand-written semantic attributes:

```ocaml
(* Before *)
virtual_list ~data_attrs:[ "data-overscan", "3" ] rows

(* Preferred *)
virtual_list ~overscan:3 rows
```

### Read-only editing is distinct from disabled editing

`text_field`, `secure_field`, `input`, `search_field`, `textarea` and `combobox`
gain `?read_only:bool` and reactive `?read_only_signal` bindings. The default is
false. Read-only controls preserve focus, selection, copying and navigation;
they reject user edits and do not emit text-change proposals. Application model
updates can still replace their displayed value. `disabled` continues to block
interaction.

Secure fields retain their password-copy restrictions in read-only mode.

```ocaml
text_field ~text:"Reference value" ~read_only:true []
textarea ~text:(reactive Model.notes model)
  ~read_only:(reactive Model.locked model) []
```

JSON views use `"read-only": true`; custom hosts must decode the `read-only`
boolean property. Removing it restores editable behavior. Applications that
used `disabled` solely to prevent edits may switch to `read_only` when users
should retain selection and copying.

The experimental self-drawn native backend now enforces the same contract:
`Lui_text_input.accepts_edits` gates insert, delete, paste, cut-deletion, undo
and IME commit/composition, while focus, selection, copy and caret navigation
remain available. Typed virtual-list `overscan` and `item-extent` are read by
`Lui_layout` with precedence over legacy `data-overscan` / `data-item-extent`.

### Native bridge registrar is a polymorphic record

`Lui_native_bridge.register` takes `~register_named` as
`{ register_named : 'a. string -> 'a -> unit }` instead of a bare function.
Wrap `Callback.register` (or a test stub) in that record:

```ocaml
Lui_native_bridge.register
  ~register_named:{ register_named = Callback.register }
  "lui_ocaml" bridge
```

### Tabs, lifecycle and scroll results

Ordinary `tabs` keep their application-owned content. Arrow keys activate the
new focused tab, respecting orientation and disabled items. `bottom_tabs`
renders the selected retained tab's page. Applications must keep `selected`
under model control.

Scroll completion outcomes are `succeeded`, `cancelled` and `missing-target`.
Visible ranges use inclusive `first`/`last` indices and `0`/`-1` for an empty
viewport. Request tokens and appearance events are scoped to a node incarnation;
reusing an ID after removal does not revive old queued callbacks. Scroll request
tokens preserve exact OCaml integers, including neighboring values above 2^53;
each distinct token starts a new request.

### Complete native event payloads

The shared native C ABI includes length-carrying `lui_ocaml_*_utf8` pointer
exports for `target_class` without truncation. Existing C-string pointer
exports remain available. Custom native bridge loaders using these exports
must link the matching rebuilt application library.

## PR #271: removed line-break component

The `br` component, OCaml constructor and standard wire kind were removed.
Replace separate-line content with a `column`, or use a newline inside one text
value when it belongs to the same text run. Do not register a custom standard
`br` renderer: it does not restore a removed protocol kind. Raw HTML extensions
keep their independent HTML element rules.

## Upgrade checks for application maintainers

1. Update generated wire schemas and custom host decoders together with LUI.
2. Replace uses of `br` and invalid retained child shapes.
3. Prefer typed virtual-list arguments; test any legacy attribute overrides.
4. Review disabled editors that should allow copying.
5. Exercise model rejection/normalization, keyboard navigation, resource
   replacement and stale async callbacks on each host the application ships.

The Web/Melange backend remains available for browser hosts.

## Apple virtual-list viewport changes

Apple virtual lists now recompute row visibility when the viewport height changes,
even when the row's frame stays unchanged. Initial layout and keyboard/viewport
transitions no longer leave visible top rows outside the emitted `VisibleRange`.
The event shape and virtual-window metadata are unchanged; applications need no
API migration. Applications with bounded windows should verify initial page load
and keyboard transitions without scrolling to repair the visible window.

## Apple search input traits

Apple `search-field` controls disable automatic capitalization and spelling
correction so a literal query is not silently changed by the keyboard. Inline
controls use the Search return key; navigation/list-hosted native search retains
its existing search submission. Ordinary `text-field` and `textarea` behavior is
unchanged. No schema, event, query normalization or matching semantics change.

Applications should use `Lui_elements.search_field ~on_submit:run_search []` for
search rather than `text_field`. Keep `on_input` bound to the shared query and
`on_submit` to the search action. Do not set `submit_on_enter` on either
single-line kind; that property belongs only to `textarea`.

## Web virtual-list resize measurements

Web virtual lists process TanStack ResizeObserver measurements in an animation
frame rather than synchronously inside the observer callback. Rendering a
measured row can resize an intrinsically sized list; deferring that render avoids
ResizeObserver delivery loops when switching views or changing row dimensions.
Initial layout, wire properties and event payloads are unchanged. Resize-driven
visible ranges and virtual windows can arrive on the next animation frame.

Applications should continue to use `virtual_list ~item_extent:320. rows` and
respond to `on_visible_range` rather than expecting the DOM range to change
synchronously with a browser resize notification. No API or schema migration is
required; other hosts are unchanged.

## Primary pointer capture retains non-primary events

Web Row/Box `pointer-capture` no longer filters out non-primary
`PointerDown`/`PointerUp`. The LUI handler does not start or end its primary drag
state for those buttons.

Applications can keep `~pointer_capture:true` for primary dragging and handle
`PointerUp (_, detail)` with `detail.button = 1` for middle-click actions. Do not
assume that a captured control filters out non-primary releases. No property,
event payload or primary drag/cancellation API changes are required.

## Apple minimum-height columns retain intrinsic content height

An Apple `column` with `min-height`, no positive `grow`, no fixed or maximum
height, and no absolute positioning now retains its content's ideal height.
Previously its minimum-height surface could compress under a parent stack while
centering taller children outside that surface, including above a scroll
document's origin. Fixed, maximum-height, growing and absolute columns retain
their existing sizing behavior.

Applications can keep `column ~min_height:60 children`: the 60-point empty
surface remains, and taller content determines the surface height. Use an
explicit height or maximum height when a bounded surface is intended. No API,
schema, event or imperative-scroll behavior changes are required.

## Native anchored tooltip visibility and ink

Native SDL hosts now treat anchored `tooltip` nodes as host-owned overlays
like the web backend: they remain hidden at rest, open after the trigger's
`tooltip-delay` while hovered (or immediately within the warm handoff window),
close shortly after pointer leave, and close on press/Escape/store removal.
`tooltip-delay` remains a property of the tooltip node itself. Unanchored
static tooltip elements still paint inline. Applications that previously
relied on anchored tooltip nodes being permanently visible in the retained
tree must drive visibility through pointer/focus interaction instead; there
is no wire-contract change.

```ocaml
(* The trigger owns the tooltip structurally; the tooltip owns its delay. *)
button ~label:"Settings"
  [ tooltip ~anchor:`above ~tooltip_delay:500 ~text:"Set query" [] ]
```

Native `tooltip` chrome now paints the node's own text with inverse-surface
foreground, matching the web backend. Previously only the bubble background
painted unless the application nested a text child.

The Windows host loop now ticks the shared UI timer clock as macOS/Linux
already did. Besides tooltip deadlines, this also allows existing Windows
scrollbar auto-hide and menu-typeahead expiry deadlines to fire.

## Native store tooltip iteration

`Lui_store.iter_tooltips` is an additive native-store helper for input hit
paths that need to inspect retained tooltip nodes without walking the full
tree. Existing tree traversal and child-access APIs are unchanged.

```ocaml
(* Before: walk every retained node and filter tooltip kinds. *)
Lui_store.iter_preorder store (fun id ->
  if Lui_store.kind store id = "tooltip" then visit_tooltip id);

(* After: visit only the incrementally tracked tooltip nodes. *)
Lui_store.iter_tooltips store visit_tooltip;
```

Unlike `iter_preorder`, `iter_tooltips` does not promise sibling or tree order;
callbacks must treat the visit sequence as unordered.

## Linux webview JavaScript evaluation

Linux `Lui_webview.eval` and `call_async` now use WebKitGTK's
`webkit_web_view_evaluate_javascript` entry point when it is available
(WebKitGTK 2.40 and later). The legacy `webkit_web_view_run_javascript`
entry remains only as a runtime fallback for older WebKitGTK 4.0
installations. Script-message callbacks are connected before the `lui_wv`
handler is registered, matching WebKitGTK's recommended ordering.

This also fixes the generated `call_async` wrapper's error path, whose
missing closing quote made the whole injected script a JavaScript syntax
error before either the success or error path could execute. The OCaml API,
event tags, result encoding and supported runtime libraries are unchanged;
no application migration is required.

## Native portal submenu focus restoration

Native SDL menu navigation now remembers the parent menu and anchor target of
an anchored submenu popover when that submenu opens. This matters for reactive
submenus mounted through the popup portal: when the submenu is removed, the
retained tree no longer contains enough ancestry to infer the parent menu.
Closing such a submenu now restores keyboard highlight to the anchoring menu
row instead of resetting to the parent menu's first row.

The behavior requires the submenu popover to use an explicit `anchor-target`
identifier. Structurally nested trigger-owned menus are unchanged, and no
wire-contract or application migration is required.

## Native fixed inset containing block

Native `position: fixed` elements with explicit `inset`/`inset-*` edges now resolve those edges against the viewport even when their retained parent is a collapsed overlay wrapper. This matches the web containing-block contract and makes bottom/right-pinned shell surfaces visible. Applications that need parent-relative placement should use `position: absolute`; `absolute` keeps the existing parent-containing-block behavior.

The conversion only affects axes with authored inset edges. Anchor-driven popup placement is unchanged when the popup itself does not carry fixed insets.

## macOS host-provided accessibility press actions

`Lui_ax.attach` accepts an optional `~pressable` predicate. An enabled
element selected by the host exposes `AXPress` with its existing role.
The predicate runs when a descriptor is published, so any extra host
metadata it reads must be stable for the element's mounted lifetime.

```ocaml
let bridge = Lui_ax.attach ~frame_of
    ~pressable:(fun node -> node.Lui_a11y.role = Static_text
                           && can_activate_document_text node.id)
    a11y view

let handle_action (id, action) =
  match action with
  | Lui_ax.Press when can_activate_document_text id -> activate_document_text id
  | _ -> handle_existing_action (id, action)
```

Consume the action from `Lui_ax.drain_actions` and recheck eligibility at
dispatch time. Hosts that omit the predicate keep the role-derived actions.

## macOS named secondary accessibility actions

Use `Lui_ax.set_custom_actions` to give an enabled node one additional action
with a localized name. Pass the current list of node IDs and names whenever
eligibility changes. VoiceOver lists these actions alongside the existing
actions. Registrations for newly mounted store nodes take effect when the
bridge synchronizes them. Hosts that do not publish custom actions retain
their prior behavior.

```ocaml
Lui_ax.set_custom_actions bridge
  (List.map (fun id -> id, localized_edit_name) editable_link_ids)

let handle_action (id, action) =
  match action with
  | Lui_ax.Custom_action when can_edit_link_block id -> edit_link_block id
  | Lui_ax.Custom_action -> ()
  | _ -> handle_existing_action (id, action)
```

## Windows host-provided accessibility press actions

`Lui_ax_windows.attach` accepts the same optional `~pressable` predicate as
`Lui_ax.attach`. Enabled matches expose UI Automation Invoke with their
existing control type. Consume `Lui_ax_windows.Press` from `drain_actions`
and recheck eligibility before dispatching. The predicate is evaluated when
the provider descriptor is published. Hosts that omit it keep the role-derived
patterns and actions.

```ocaml
let bridge = Lui_ax_windows.attach ~frame_of
    ~pressable:(fun node -> node.Lui_a11y.role = Static_text
                           && can_activate_document_text node.id)
    a11y hwnd
```

Hosts with a custom editor can publish its active extension node as a UIA
Edit control with ValuePattern. Provide its current text and editability,
use the visible editor bounds in `frame_of`, and publish the editor before
reporting its focus. Handle `Lui_ax_windows.Set_value` for the active node
through your editor's normal input path. Clear the projection when the
editor loses focus.

While a control exposes ValuePattern, changes to its effective read-only
status raise `ValuePattern.IsReadOnlyProperty` notifications. A retained
ValuePattern reports the element as unavailable once the projection clears.

### Windows custom editor TextPattern

`Lui_ax_windows.text_editor` now requires `anchor` and `caret` in UTF-8 byte
offsets. Set `anchor = caret` when there is no selection. Call
`set_text_editor` with the current editor content and selection. Supply visual
`line_starts` and clipped `bounds` in client pixels when layout is current.
For each bounds tuple, pass the source offsets at the visual left and right
edges in that order, then the rectangle.
`RangeFromPoint` uses the containing rectangle or the nearest rectangle
when the point is outside the text, then uses its nearest visual edge.
With no layout, navigation uses the text's hard line breaks and range geometry
is unavailable.

The active projection exposes TextPattern and TextPattern2 alongside
ValuePattern. A range tracks its endpoints across selection and layout changes.
Clients reacquire ranges after a text edit, and retained ranges report an
unavailable element after projection withdrawal. Text changes and selection
changes emit the corresponding UIA text events. Text ranges expose the same
effective read-only state as ValuePattern, which continues to emit its read-only
property event for changes on the active projection. During a read-only interval
the projected editor exposes the caret through TextPattern2 and reports no
supported text selection. Changes in selection support also emit a UIA
selection-changed event.
ScrollItem continues to reveal the editor element. Range-specific
`ScrollIntoView` is currently unsupported.

After mounting a new editor node, synchronize the bridge before reporting its
focus. The editor snapshot may be set before synchronization.

```ocaml
Lui_ax_windows.set_text_editor ~line_starts ~bounds bridge
  (Some (editor_id, { text; anchor; caret; editable }));
ignore (Lui_ax_windows.sync bridge);
Lui_ax_windows.set_focused bridge editor_id
```

Handle `Set_text_selection { source; location; length }` while draining actions.
Apply it only to the active editor when `source` still matches and the editor
accepts selection changes. Convert the UTF-16 endpoints `location` and
`location + length` to UTF-8 boundaries before updating the selection.

### Windows named secondary accessibility actions

Use `Lui_ax_windows.set_custom_actions bridge [(node_id, label)]` to publish
a secondary command on an enabled node with a semantic parent. Each command
appears as a separate Button immediately after the original node in the UIA
tree. It supports the standard Invoke pattern. The button is nonvisual and
has no pointer hit target or keyboard focus. The original element keeps its
own patterns, so a hyperlink's Invoke still opens the link.

The specification replaces the previous one. Call it with an empty list
when the commands are unavailable. Withdrawing a button discards its pending
invocations. Handle `Custom_action` from
`drain_actions` using the original node id and recheck whether the command
still applies. Existing hosts that do not publish secondary commands can
ignore the new action.

```ocaml
Lui_ax_windows.set_custom_actions bridge [(link_id, edit_label)];
Lui_ax_windows.drain_actions bridge
|> List.iter (function
  | id, Lui_ax_windows.Custom_action when can_edit id -> edit id
  | id, Lui_ax_windows.Press -> activate id
  | _ -> ())
```


## ADR 0008: capability-indexed Slot_style

`Slot_style.t` is now phantom-capability indexed. Builders are split by admitted
property families, and constructors take the matching capability bucket:

| Builder | Capability | Properties |
| --- | --- | --- |
| `Slot_style.make` | `base` | overflow, hover/focus/shadow/cursor/opacity/viewport |
| `Slot_style.typography` | `[> \`typography]` | font_*, line_height, letter_spacing, text_decoration, user_select |
| `Slot_style.text_flow` | `[> \`text_flow]` | white_space, text_overflow |
| `Slot_style.collision` | `[> \`collision]` | collision_padding |

Combine with `Slot_style.merge`. Constructor `?style` parameters are exact:

- `text` / `button` / `menu_item` / … → `Slot_style.text_caps`
- `checkbox` / `text_field` / `select` / … → `Slot_style.typography_caps`
- `switch_` / `radio_group` / `button_group` / … → `Slot_style.base`
- `dropdown_menu` / `popover` / `menu` / `submenu` → `Slot_style.surface_caps`

Passing a rejected property is now a compile-time type error (for example
`button ~style:(Slot_style.collision ~collision_padding:5. ()) []`).

```ocaml
(* Before *)
let style = Slot_style.make ~font_size:"14px" ~collision_padding:8. () in
dropdown_menu ~style [dropdown_menu_item ~style []]

(* After *)
let surface =
  Slot_style.merge
    (Slot_style.make ~shadow:"0 4px 6px black" ())
    (Slot_style.merge
       (Slot_style.typography ~font_size:"14px" ())
       (Slot_style.collision ~collision_padding:8. ()))
in
let item =
  Slot_style.merge
    (Slot_style.make ())
    (Slot_style.merge
       (Slot_style.typography ~font_size:"14px" ())
       (Slot_style.text_flow ~white_space:`nowrap ()))
in
dropdown_menu ~style:surface [dropdown_menu_item ~style:item []]
```

`text` / `heading` / `paragraph` / `label` apply `Slot_style` before
`~truncate` recipes, so `~truncate:true` cannot be overridden by
`~style:(Slot_style.text_flow ~white_space:\`normal ())`.

## ADR 0008: polymorphic `'kind el` and uniform dynamic combinators

Restricted slot types are now transparent aliases of a covariant phantom
`'kind el`. Base constructors return polymorphic upper bounds such as
`[< \`general | \`toolbar_item ] el`. Uniform `if_`, `keyed`, `scoped`, and
`dyn`/`reactive` work inside restricted parents without per-slot adapters:

```ocaml
(* Before *)
toolbar ~label:"Actions"
  [ toolbar_button ~text:"A" []
  ; if_toolbar ~test:flag (toolbar_button ~text:"B" [])
  ; keyed_toolbar ~source:items ~key:Fun.id ~cmp:compare
      ~mount:(fun s -> toolbar_button ~text:(reactive s) []) ]

(* After *)
toolbar ~label:"Actions"
  [ button ~text:"A" []
  ; if_ ~test:flag (button ~text:"B" [])
  ; keyed ~source:items ~key:Fun.id ~cmp:compare
      ~mount:(fun s -> button ~text:(reactive s) []) ]
```

Legacy `toolbar_*` / `dropdown_menu_*` / `if_*` / `keyed_*` / `reactive_*` /
`scoped_*` aliases remain available. `menu_trigger` still rejects `if_` /
`keyed` because its single child is mandatory. Use `Lui_elements.custom` and
`Lui_elements.mount` for host-owned element functions — `el` is abstract.

## ADR 0008: dropdown_menu target grouping

`dropdown_menu` no longer takes flat `?at` / `?anchor` / `?anchor_alignment` /
`?anchor_offset`. Use `?target` / `?target_signal` with `dropdown_target`:

```ocaml
(* Before *)
dropdown_menu ~at:(48., 96.) entries
dropdown_menu ~anchor:`below ~anchor_alignment:`start entries

(* After *)
dropdown_menu ~target:(Menu_at (48., 96.)) entries
dropdown_menu
  ~target:(Menu_anchor { side = `below; align = `start; offset = 0. })
  entries
```

`popover` already used `popover_target`; both surfaces now emit only the wire
properties of the active mode and remove only stale mode properties on
transitions. Same-mode updates emit zero `RemoveProp`.

## ADR 0008: Lui.Ui Tier-1 contract

`Lui.Ui` no longer includes `Lui_ui`. Raw `int`-returning builders live under
`Lui.Raw` / `Lui_ui`. `Ui.form_section` and `Ui.data_list` accept
`list_section_item_el list`; wrap general views with `Ui.form_row` /
`Ui.data_row` (or pass `list_item` / `if_` / `keyed` / `reactive` directly):

```ocaml
(* Before *)
Ui.form_section ~title:"Identity"
  [ Ui.form_field ~label:"Name" (text_field [])
  ; toggle ~text:"Enabled" [] ]

(* After *)
Ui.form_section ~title:"Identity"
  [ Ui.form_row (Ui.form_field ~label:"Name" (text_field []))
  ; Ui.form_row (toggle ~text:"Enabled" [])
  ; if_ ~test:flag (Ui.form_row (text_field [])) ]

(* Before *)
Ui.form_sheet ~title:"Edit" ~confirm_disabled:(Signal.value disabled) content

(* After — static bool and signal twins *)
Ui.form_sheet ~title:"Edit" ~confirm_disabled:true content
Ui.form_sheet ~title:"Edit" ~confirm_disabled_signal:(Signal.value disabled) content
```

`Ui.hstack` / `Ui.vstack` / `Ui.page` / `Ui.section` accept typed token
parameters (`?background:color`, `?gap:space`, `?padding:space`, …) and resolve
`Tokens.space` with `Tokens.space_value_for (Lui_ui.platform context)`
(desktop/web denser than iOS/Android touch metrics).

## ADR 0008: protocol numeric normalization and JSON enum decoding

`Lui_protocol.normalize_property_value` clamps `CollisionPadding`,
`FirstPaneWidth`, `AvailableHeight`, `GrowValue`, and `ShrinkValue` to
`>= 0` (non-finite floats fall back to `0.` with a diagnostic), and clamps
`TreeLevel` to `>= 1`. Web retained-property tests that previously expected
throws for invalid `collision-padding` must assert clamping to `0.` instead.

`Lui_json_view` enum decoders return `None` with a structured diagnostic for
unknown values; they no longer raise `Invalid_argument`.

## ADR 0008: split sizing_signal default

Mounting `split ~sizing_signal` no longer emits a spurious default
`ProgressValue 0.5` before the signal's first value. Mode transitions remove
only properties belonging to the previous sizing mode.

## Native store: structural patch validation

`Lui_store.apply_batch` validates a batch against a structural shadow before
mutating the live tree. Cyclic `InsertChild`/`MoveChild`, `RemoveChild` that
names the wrong parent, and structural ops on missing nodes raise
`Invalid_argument` with op index and a `describe_op` prefix (`patch op N (...):
...`). The store is unchanged so `Lui_host.apply_batch` can return `false` and
the runtime can resync, matching Web and Android. Property ops on missing
nodes are still ignored. `InsertChild`/`MoveChild` whose parent is not a node
(including the gallery sentinel `parent=-1`) stay a no-op so the child remains
a root, matching `apply_op`. `apply_op` stays lenient except that inserting a
node under itself or an ancestor raises to keep `iter_preorder` acyclic.

```ocaml
(* Before: InsertChild (2, 1) after InsertChild (1, 2) closed a cycle and
   hung iter_preorder; RemoveChild (2, 3) while parent(3)=1 duplicated 3 in
   the root set. *)
Lui_store.apply_batch store { generation; ops = [ InsertChild (2, 1, 0) ] }

(* After: the batch raises and the tree is unchanged. Hosts treat the
   failure as a rejected batch:
     Lui_host.apply_batch host batch  (* false *)
*)
```

## Native hosts tick the application clock

SDL/native window loops (macOS, Linux, Windows) call
`Lui_app.tick_clock ~now` every iteration and fold `Lui_clock.next_delay`
into the event-wait timeout via `Lui_window.fold_wait_ms`. `Lui_ui.after`
and `Lui_ui.every` therefore fire on native windows, matching Apple,
Android and Web.

Toast `duration` is applied by the native UI layer: `Ui.store_changed`
schedules a `Dismiss` at `now + duration` and `Ui.next_input_deadline`
wakes the host for it. Demo drivers no longer keep a private
`toast_since` clock.

Native window loops also call `Lui_host.tick ~now` every iteration
(seconds, matching the host animation clock). That starts
`resize-duration` split transitions and advances retained popup motion;
`Lui_host.wants_repaint` already requests frames while those animations
run.

## Native resource executor and Vulkan frame resize

`Lui_resource.create` now defaults to a bounded worker pool instead of
one `Domain.spawn` per load. `request`/`reload` mark the entry `Failed`
when the executor raises (for example past the domain cap) instead of
leaving it stuck `Loading`. Hosts call `drain_all` every frame and may
install `set_completion_wake` (SDL hosts use
`Lui_sdl3.run_on_main_thread`) so completions wake an idle wait.

`Lui_vulkan.resize` recreates only the offscreen frame image and
framebuffer. Window swapchain presentation remains a follow-up: Linux
still reads the frame back and uploads damaged rows through
`Lui_blit`.

Terminal `pump` retries short PTY writes; `flush_pending` is the
testable helper. Incoming chunks enqueue in O(1). `Terminal_pty.close`
is idempotent.

## Discard an idle native layout mirror

An idle native host can call `Lui_layout.discard_mirror layout` before a
heap collection. The host can keep presenting and hit-testing the resolved
layout until its next `Lui_layout.sync` rebuilds the flex tree. Existing
layout integrations continue to use the same synchronization contract.

## Native vector paint scene coverage

The experimental native SDL scene IR gains a `Vector` op. Paint elements
flatten their typed cubic paths in the paint pass and scan-convert fills and
stroked outlines to pixel-row coverage spans. `Lui_raster` blends those spans
directly; `Lui_gpu` compiles each span to the existing solid rectangle
instance format, so GL, Metal, Direct3D 11 and Vulkan consume the same coverage
geometry without a backend-specific curve approximation. This is additive for
applications: the `paint-ops` wire contract is unchanged, but native embedders
that pattern-match exhaustively on `Lui_scene.op` must handle `Vector`.


## Element frame reporting events

Elements can now opt into layout measurement feedback with the `frame-enabled`
wire property. Typed constructors expose it as `?on_frame`; registering the
callback sets `frame-enabled=true` automatically. When the element's laid-out
frame first becomes available, and whenever it later changes, hosts dispatch
`FrameChanged (node, x, y, width, height)`. `Lui_event_payloads.on_frame`
decodes the event as `{ x; y; width; height }` and rejects non-finite values.

Coordinates use the host's logical units (CSS px on web, points on Apple,
dp on Android, logical px in native hosts). `x`/`y` are relative to the
element's parent frame; `width`/`height` are the element border-box size. The
initial layout reports once even when the initial frame is zero-sized. Web uses
a `ResizeObserver` plus a post-batch measurement pass: size changes are
observer-driven, while parent-relative position changes caused by LUI patches
are measured after the batch. Android uses `onGloballyPositioned`, native hosts
scan frames after layout, and Apple reuses its ownership-fenced SwiftUI frame
reporter. Removed or disabled `frame-enabled` properties stop future reports;
there is no removal event.

```ocaml
(* New API *)
column
  ~on_frame:(fun frame ->
   Printf.printf "child at %.1f,%.1f sized %.1fx%.1f\n"
      frame.x frame.y frame.width frame.height)
  [ child ]
```

Existing applications are source-compatible. Applications that pattern-match
exhaustively on `Lui_protocol.event` must handle `FrameChanged`; embedders
using raw wire patches may set `frame-enabled` explicitly but should prefer
the typed callback.


## Native color transitions

The native host now honors the `transition` prop for color channels:
segments naming `background`/`background-color`, `color`/`foreground` or
`border-color` (e.g. `transition:"background-color 150ms ease-out"`)
interpolate matching `SetProp` changes over the declared duration with
the timed easing curve instead of snapping. No wire-contract change —
the prop already existed and validation is unchanged; hosts that do not
declare color segments see no behavior difference. Completion restores
the original target string so `var()` references stay theme-live;
unresolvable endpoints snap. Spatial and resize channels are unchanged.


### GPU batch instances are arrays

`Lui_gpu.batch.instances` is now an `instance array` rather than an
`instance list`, paired with `instance_count`. The array is backing storage
whose first `instance_count` entries are the live instances in draw order;
entries past that count are unused. This removes per-frame list construction,
reversal and exact-copy conversion in the scene compiler. Renderers that only
consume `pack.spans` and the packed instance buffer do not need changes.

Consumers that enumerate instances directly should iterate indices below
`instance_count` (or use `Array.sub`/`Array.to_list` in tests where the extra
allocation is irrelevant). `Lui_gpu.instance` clip fields are mutable so
the compiler can stamp freshly created instances without copying them;
consumers must treat returned instances as renderer-owned values and must not
mutate them.

## FLIP layout animation through the `layout` transition segment (native)

When an element's `transition` wire property includes a `layout` segment
(for example `"layout 150ms ease-out"`), native hosts opt the element into
FLIP layout animation: after a layout pass moves the element without resizing
it, the host paints it at its previous position and decays the offset over the
declared duration instead of snapping. Retargeting continues from the live
visual position, and the final frame always repaints so no offset can freeze
on screen. Hit-testing follows the painted position. Reduced-motion disables
the animation. Width or height changes never animate — they apply immediately.

The opt-in segment is deliberately `layout`, not `transform`. Shared view
code declares `transform` transitions for web CSS effects (hover zooms,
popover scaling), and on web a transform transition can never animate a
layout move — so treating it as the opt-in flooded FLIP with elements that
only meant their web transform effect (editor blocks sliding on
indent/outdent, popovers, sidebar rows). `layout` is not a real CSS
property, so browsers harmlessly ignore the segment while native hosts
read it as the explicit layout-move opt-in. Declare it only on elements
whose layout moves should slide (tab strips, reorderable lists).

```ocaml
row ~transition:"background-color 150ms ease-out, layout 150ms ease-out" []
```

## SVG percentage root dimensions

`Lui_svg.intrinsic_size` now returns `None` for percentage root dimensions:
a percentage has no absolute px intrinsic size. `Lui_svg.rasterize` resolves
percentage root dimensions against the requested output viewport instead of
the previous 1 px fallback, so standalone SVG source such as
`<svg width="100%" height="100%">` keeps percentage-positioned artwork in the
correct coordinate space. When no `viewBox` is present, the resolved root
viewport also clips the artwork; content outside explicit or percentage root
bounds no longer spills into the rest of the requested output bitmap.
Applications that inspect SVGs through `intrinsic_size` should use `view_box`
or their normal default dimensions when it returns `None`; no source migration
is otherwise required.

## Apple pointer hover delivery

Pointer-enabled Apple nodes now install macOS hover tracking even when they do
not define `hover-opacity`. Moving the pointer across the node calls the same
`performPointerEnter` / `performPointerLeave` backend operations exposed for
tests, so `on_pointer_enter` and `on_pointer_leave` callbacks receive events on
macOS apps. No source migration is required: applications that already register
pointer callbacks now receive the expected events, and applications without
pointer callbacks do not install additional tracking views.

## AI composer bottom safe-area inset

`Lui_ai.view` now pins its composer through a bottom `edge-inset` instead of
placing the transcript and composer as ordinary siblings in the outer column.
The transcript remains the first edge-inset child and the composer the pinned
second child, so mobile backends can reserve the composer's real height in the
scrollable content while allowing the composer to own bottom safe-area chrome.
No source migration is required for callers that use `Lui_ai.view`; snapshots
or host code that assume the transcript and composer are direct outer-column
siblings must follow the new `edge-inset` wrapper.

On Android, `edge-inset` now reserves the pinned region's measured extent in
the primary child instead of overlaying it. On iOS 26 and later, vertical edge
insets use `safeAreaBar` with a soft scroll edge effect instead of a plain
`safeAreaInset`; older iOS versions and macOS retain `safeAreaInset`. The web
backend allows the edge-inset container itself to shrink within bounded flex
parents so the first child remains the bounded scroll region. Bottom-pinned
toolbars and composers no longer cover the end of scrollable content.
Applications that relied on the previous overlay effect on Android should use
`overlay` explicitly.

## Apple drawer full-screen safe-area ownership

On iOS, a full-screen `drawer` now reads the host window's top safe-area inset
when `ignoresSafeArea` makes the drawer's own `GeometryReader` insets zero, and
applies that inset before giving the main and panel content infinite height.
Top chrome inside LUI drawer content is no longer clipped by the Dynamic Island
or status bar. The bottom inset remains owned by drawer content (for example a
bottom `edge-inset` composer), so applications that already reserve their own
bottom chrome do not need a source migration.

`drawer` now accepts an optional `~footer` element. On iOS drawer layouts
the footer is overlaid across the bottom of the drawer outside the sidebar
panel, fades with the panel, respects the host window's bottom safe-area inset,
and is interactive only while the drawer is presented. Existing drawers without
`~footer` are unchanged; applications that need drawer-level chrome (for
example a creation button or inline creation form) can supply it there instead
of mixing it into the scrollable sidebar list.

`drawer` recognizes the opt-in `drawer-stationary` style class on Apple
compact layouts. The class keeps the main content stationary, blurs it under
the sliding panel, dims it with a leading-to-trailing surface gradient, blurs
the panel during opening, and removes the default pushed/rounded-content
chrome for applications whose native design uses an overlay drawer. In this
mode the main content is not padded for the top safe area and does not gain
the overlay drawer's default ultra-thin material; full-screen native
navigation or app chrome owns that region instead. Horizontal drags use the
stationary panel's shorter travel distance with bounded overshoot and a
0.29-second interpolating spring. Optional drawer footers are trailing chrome
across the full drawer width. Drawers without the class keep the existing
presentation.

## Apple focus-within events

`row`, `column` and `box` `~on_focus_within` handlers are now delivered by
the Apple backend when focus enters or leaves a descendant native text
control, including an editable combobox. `focus-within-enabled` is no longer
Web-only. Handlers receive
distinct container transitions: moving between descendants does not produce
an exit/re-entry pair, and removing the focused control produces the final
exit. Applications that previously approximated composer or form focus with
pointer events should move that state to `~on_focus_within`; Web behavior is
unchanged.

## Apple sheet drag indicators

Apple sheets recognize the opt-in `drag-indicator` style class and present the
platform drag indicator for those sheets. Sheets without the class keep the
previous automatic indicator behavior, so no source migration is required;
applications whose design calls for a visible grabber can add the class to the
sheet's `style_class` tokens.

## Apple list-item selection backgrounds

On Apple platforms, a selected `list_item` with an explicit `background` now
uses that background instead of the default accent-colored selection fill.
Unselected rows are unchanged, and rows without an explicit background keep the
platform-style accent selection. Applications that need custom selected-row
chrome can drive `background` from the same selected signal used for
`selected`; no other source migration is required.

## Apple composer text fields

`textarea` nodes with the existing `composer-input` style class now use a plain
Apple text field on every Apple platform. This removes the default rounded
macOS field chrome that conflicted with the composer-owned glass surface;
applications should continue drawing composer backgrounds on the enclosing
node. Other text areas keep the platform default style.

macOS 26 edge-inset nodes now use the same `safeAreaBar` and soft scroll-edge
treatment as iOS 26 when pinned to the top or bottom. Earlier macOS versions
continue to use plain safe-area insets.

## Apple pill surfaces

On Apple platforms, a surface whose `corner_radius` is at least half of its
explicit height now uses capsule geometry for solid backgrounds, borders and
clipping as well as Liquid Glass. In particular, equal-width and equal-height
icon controls with half-height radii render as true circles instead of
continuous rounded rectangles. Applications already using pill radii get the
corrected geometry without a source migration.

## Apple AppKit window toolbars

On macOS, hoisted `toolbar` nodes with explicit placements are now installed
in the containing AppKit `NSWindow` toolbar when the backend is embedded
through `NSHostingView`. Leading placements are grouped before trailing
actions, and interactive toolbar children dispatch through the same backend
press/toggle paths as in-tree controls. Applications that previously embedded
`toolbar` only for SwiftUI-hosted windows now receive window chrome in plain
AppKit hosts without source changes; apps that added a host-specific
`NSToolbar` fallback should remove that duplicate integration.

## Apple dialogs nested in sheets

On Apple platforms, a `dialog` mounted inside a presented `sheet` now remains
nested in that sheet instead of replacing the parent sheet in the single modal
presentation slot. The parent sheet stays visible while the dialog is presented,
and dismissing the dialog returns to the sheet. Dialogs mounted outside sheets
keep the existing root-level presentation behavior; applications do not need a
source migration, but any workaround that moved confirmation dialogs outside a
sheet solely to keep the sheet visible can be removed.

## Apple scroll edge events

Apple `list` surfaces with `track-visible-range` now emit the existing
`ScrollEdges` event alongside `VisibleRange` on iOS 18 and macOS 15 or later.
`at_start` and `at_end` describe geometric scroll edges, so a tall partially
visible row does not count as reaching an edge before the content origin or
end is reached. Transcripts can use the rising `at_start` edge to load older
history. Hosts
embedding `LUIAppleBackend` directly and switching exhaustively over
`LUIEvent` must handle the new `.scrollEdges` case. Applications using the
OCaml runtime bridge already have the `lui_ocaml_scroll_edges` receiver and
only need to forward the event.

## Initial Apple scroll edge suppression for bottom-anchored lists

Apple bottom-anchored `list` surfaces do not forward measurable top-edge
geometry until the list has reached its bottom edge once. This prevents the
transient zero-offset/startup layout sequence from triggering transcript
history loading before the bottom anchor is restored; subsequent user- or
scroll-request-driven edge updates are forwarded normally. Geometry measured
before the scroll content and container have nonzero sizes is ignored.
Applications do not need a source migration.

## Apple bottom-anchored list scrolling

Apple `list` surfaces with `scroll-anchor="bottom"` now use a scrolling
`LazyVStack` chat surface with a permanent zero-height trailing anchor instead
of relying on SwiftUI `List` row instantiation for bottom scrolls. Bottom
scroll requests converge even when the target row has just been appended and
is not yet instantiated. Non-bottom Apple lists continue to use native `List`.
Applications need no source migration, but bottom-anchored lists no longer
inherit native `List` row container behavior; row content should already own
its chat bubble layout, as transcript rows do.

Apple geometric scroll edges are now measured from `ScrollGeometry.visibleRect`
in content coordinates rather than derived from `contentOffset` and
`contentInsets`. Automatic platform insets previously made the bottom edge
unreachable on macOS `ScrollView` surfaces and could leave transcript pin state
stale. Event names and payload semantics are unchanged; applications need no
source migration.

## Transcript history scroll anchors

`list` and `virtual_list` now accept optional typed
`?scroll_anchor_signal` values alongside the existing static
`?scroll_anchor`. The wire property is unchanged; applications that do not
use the new signal keep the previous behavior.

AI transcripts now preserve the reading position across history prepending:
after `on_reach_top` fires, if older rows are inserted before the visible
rows while the viewport remains near the top, the transcript issues a
top-anchored scroll back to the row that was first visible when loading
started. Applications that previously accepted the visual jump caused by
prepending do not need a source migration; custom transcript implementations
can use `scroll_anchor_signal` for the same behavior.

`on_reach_top` now also fires when the first transcript row becomes visible
after the user has left the bottom-follow state, rather than waiting for the
exact geometric top edge. This starts history paging shortly before the edge
on platforms that report visible row ranges. Initial visible-range reports are
still suppressed while the transcript is bottom-pinned, so opening a bottom-
anchored transcript does not recursively load history. Applications that
implement `on_reach_top` should keep the callback idempotent; they do not need
a source migration.

Ordinary Apple `list` surfaces now report `VisibleRange` with the documented
inclusive `first`/`last` indices and `(0, -1)` for an empty viewport, matching
Apple `virtual_list`, Android and web. This corrects the previous ordinary-list
off-by-one/empty encoding; applications that added a host-specific workaround
for ordinary Apple lists should remove it. No OCaml source migration is needed.

## Stationary Apple drawer motion and nested navigation

Apple overlay drawers with the existing `drawer-stationary` style class now
follow the stationary interaction contract more closely: compact panels can use
up to 80% of the container width, panel opacity is tied directly to the visible
fraction, over-opening rubber-bands the panel instead of clamping it at its
final width, and Reduce Motion/Reduce Transparency use the platform-accessible
motion and overlay forms. While a stationary drawer is open, horizontal pans in
either direction may control it, matching the rubber-band close/overshoot
interaction. Horizontal pans that begin in a horizontally scrollable view are
rejected both while opening and while the stationary drawer is open, preserving
the scroller's own interaction. A pan that interrupts an in-progress stationary
transition now continues from the currently visible fraction instead of
jumping back to the transition's target state.

Stationary drawer pans are also rejected when the touch begins inside a nested
`UINavigationController` stack with more than one view controller, so a pushed
native detail screen keeps ownership of edge/drag interactions. Non-stationary
drawers keep their existing width, opacity, direction and navigation behavior.
Applications using `drawer-stationary` do not need a source migration, but any
application-specific workaround that suppressed drawer gestures for pushed
navigation destinations can be removed.

## Sheet interactive dismissal control

`sheet` now accepts optional `?interactive_dismiss_disabled` and
`?interactive_dismiss_disabled_signal` Boolean values. When true, users cannot
dismiss the sheet interactively: Apple sheets apply SwiftUI's
`interactiveDismissDisabled`, Android sheets cannot settle into the hidden
state through sheet gestures or final back dismissal, and web sheets ignore
backdrop, Escape and swipe dismissal while retaining programmatic removal.
The wire property is `interactive-dismiss-disabled` and is admitted only on
`sheet`. Applications that do not use the new argument keep the previous
interactive dismissal behavior; applications that previously prevented close
only in reducer logic can keep that logic as the authoritative state guard and
use this property to suppress the native gesture itself.

## Native input recording and replay

Native tests can use `Lui_input.Input_tape` to record immutable frames and
replay them against a fresh host. Existing `Lui_window.Input` constructors
still work. They now share their types with `Lui_input`, so you can pass a
recorded event directly to `Lui_window.Ui.handle`.

```ocaml
module Tape = Lui_input.Input_tape

let trace =
  Tape.empty
  |> Tape.record ~at_ms:0. (Lui_input.Move (10., 10.))
  |> Tape.record ~at_ms:0. (Lui_input.Wheel (0.5, -1.))
  |> Tape.record ~at_ms:16.25 (Lui_input.Resize (800, 600))
  |> Tape.wait ~ms:900.
  |> Tape.encode

let replay host ui dispatch =
  Tape.replay (Tape.decode trace) ~frame:(fun ~now_ms inputs ->
    Lui_host.tick host ~now:(now_ms /. 1000.);
    Lui_window.Ui.tick_scrollbars ui ~now_ms;
    List.iter dispatch inputs;
    ignore (Lui_host.repaint host);
    Lui_window.Ui.frame_done ui)
```

Supply your driver's dispatch function to apply actions such as
`Resize_host`. Timestamps start at zero in milliseconds. Equal timestamps
preserve input order within a frame. Each `wait` starts a new frame, even
at zero duration. You can record inputs at that time or leave the frame
empty. Replay visits only recorded frames and never sleeps.

Use `encode` and `decode` to persist versioned compact JSON. Invalid
timestamps, negative waits, clock overflow, positive waits too small to
advance the clock, and unsupported trace versions raise `Invalid_argument`.

## Allocation-free direct-child predicates

`Lui_store.exists_child` walks direct child links with short-circuiting and
without materializing a temporary child list. Use it for read-only frame-hot
predicates that previously wrapped `child_ids` in `List.exists` or
`List.for_all`. The callback must not mutate store structure while the walk is
active; use the copying `children`/`child_ids` accessors when mutation or
retention is required.

```ocaml
(* Before *)
List.exists needs_attention (Lui_store.child_ids store parent)

(* After *)
Lui_store.exists_child store parent needs_attention
```

## Linux asynchronous file dialogs

`Lui_shell_linux.open_dialog_async` presents the same native file/directory
picker without blocking the caller's event loop. It returns `true` when the
picker was shown and invokes its callback from a later `pump` with `Some paths`
on confirmation or `None` on cancellation. It returns `false` when no GUI
session can present the picker, leaving the callback unregistered so callers
can keep the existing synchronous fallback:

```ocaml
let open_paths complete =
  if not (Lui_shell_linux.open_dialog_async complete) then
    complete (Lui_shell_linux.open_dialog ())
```

Existing synchronous `open_dialog` and `save_dialog` callers do not need a
source migration. Applications that dispatch shell events must continue to
call `pump` on their UI/event thread; asynchronous picker callbacks run there.
Completed picker results survive saturation of the ordinary event queue.
If a handler raises, the pump dispatches the rest of the batch before
reraising the first exception. A caller catching that exception should
continue with the next pump and avoid replaying the batch.

## SDL wheel input

Hosts that normalize precise input can request macOS system momentum with
`Lui_sdl3.request_scroll_momentum ()` before `Lui_sdl3.init`. Other hosts
retain SDL's default behavior. Set
`SDL_MAC_SCROLL_MOMENTUM=0` before startup to opt out. Scripted
`Input.Wheel` events still use 44 logical points per unit.

For native scrolling keep one `Lui_scroll.Wheel.create ()` per window.
Pass SDL Cocoa deltas to `Wheel.feed motion ~now ~reduced_motion ~precise
~dx ~dy ~mods` with monotonic seconds and the source event's
`hasPreciseScrollingDeltas`, not an integer test. Dispatch the returned
pair as `Input.Wheel_mods`. While `Wheel.active motion`, dispatch each
`Wheel.advance motion ~now` result once per frame without feeding it back.
Call `Wheel.cancel motion` on focus or target changes. Precise points
pass through 1:1; discrete lines travel 40 points over 150 ms unless
motion is reduced. Use `Wheel.points dy` for custom viewport offsets.

## Container press and context-menu events

`Row`, `Column`, `Box`, and `Card` now uniformly admit `Press`,
`PressDetail`, `PointerDown`, `PointerUp`, and `ContextMenuPress` (adding
`Card` to press/pointer admission and all four container kinds to
`context_menu_host_kind`). `Lui_elements.row`, `column`, `box`, and `card`
(and their `tree_*` slot aliases) expose `?on_press`, `?on_press_detail`,
and `?on_context_menu` consistently.

A new boolean wire capability property `context-menu-enabled`
(`Lui_protocol.ContextMenuEnabled`) separates explicit context-menu
handlers from shared `pointer-enabled` listeners (hover, press, and
pointer-down):

- `Lui_elements` `~on_context_menu` sets both `context-menu-enabled` and
  `pointer-enabled`.
- Raw wire producers that previously set only `pointer-enabled` to receive
  `ContextMenuPress` (including `role="treeitem"` rows) must now also set
  `context-menu-enabled: true` on context-menu host nodes (explicit
  `pointer-enabled: false` still opts out on both Native and Web).
- Hover-only and press-only descendants no longer swallow right-clicks
  meant for an enclosing `~on_context_menu` container.
- On Web, `contextmenu` calls `preventDefault()` and `stopPropagation()`
  only when an enabled, admitted `context-menu-enabled` host handles the
  event (or pointer capture is active), preserving the default browser
  context menu elsewhere and matching native deepest-target dispatch.
- Press-enabled containers (`~on_press`) do not swallow clicks or
  `Enter`/`Space` keys targeting nested interactive controls (buttons,
  checkboxes, switches, inputs, links, or nested pressable containers),
  while Web click details continue to bubble for delegated inspection.
- On Web and native desktop, Enter and Space on a focused pressable
  container deliver `PressDetail` before `Press` when pointer events are
  enabled. Keyboard activation uses zero coordinates. Bind the same action
  to one callback to avoid running it twice.
- Native pointer release goes to the node selected on pointer down.
  The typed API marks an up-only listener with `pointer-down-enabled` so
  hover-only descendants leave that sequence to its owner.
- Declared menus and callbacks can coexist. A declared menu alone does
  not request a callback. iOS long presses and Android accessibility
  actions report zero coordinates. Use a host-provided menu for native
  positioning on these platforms.

```ocaml
Lui_elements.card
  ~on_press:(fun () -> open_card id)
  ~on_context_menu:(fun detail -> open_menu ~x:detail.x ~y:detail.y id)
  [ Lui_elements.row ~on_pointer_enter:mark_hovered
      [ Lui_elements.text ~value:title [] ]
  ; Lui_elements.checkbox ~checked ~on_toggle:toggle_done []
  ; Lui_elements.button ~text:"Edit" ~on_press:edit_card []
  ]
```
