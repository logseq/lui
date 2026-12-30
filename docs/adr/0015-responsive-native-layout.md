# ADR 0015: Responsive layout in native containers

## Status

Accepted

[ADR 0016](0016-plugin-defined-layout.md) extends this model with opt-in
placement algorithms for individual containers.

## Context

The plugin marketplace chooses a column count from the window width. Opening a
sidebar can change the space available to the cards without resizing the window.
A form needs a label track shared by every row. A dashboard needs cards spanning
tracks. A toolbar needs predictable compression and wrapping.

Today Grid accepts a column count. Apple uses LazyVGrid, Android uses FlowRow,
Web uses CSS Grid, and the OCaml native renderer adjusts flex bases. Ordinary
stacks use different growth policies. The host already knows the constraints,
text metrics, focus, and scroll position of each container.

## Decision

Keep measurement and layout in the existing renderers. Add typed layout inputs
to retained nodes. Resolve local queries inside each container and ancestor
rules in the shared runtime. Both paths preserve child identity and application
state. All lengths use logical host units. Local queries measure the content
box after padding and border. Gaps separate tracks and lines, including
across a span.

### Grid

Use one column policy at a time. A column template wins over the legacy count.
Adaptive columns take a positive minimum width. In a bounded width W, use
max(1, floor((W + gap) / (minimum + gap))) equal tracks. Empty slots in the
last line keep their width. An unbounded width uses one column. A grid
without an explicit count or template falls back to one track per child.
Responsive grids cap automatically calculated and legacy counts at
1,000,000 to bound allocation.

Explicit columns and rows consist of fixed lengths, intrinsic auto tracks,
and positive fractional weights. Reserve gaps and fixed tracks first. Auto
tracks take content contributions and fractions split remaining space by weight.
When an axis is indefinite use content sizes for flexible tracks. Measure rows
at the resulting column widths. Implicit rows are auto. Use sparse row-major
placement in source order. Skip occupied cells, clamp column spans to the grid,
and allow row spans to extend into implicit rows. Preserve legacy grids when
no advanced inputs are present. In particular the legacy OCaml count-only
path still rejects a column span larger than its declared column count.

### Flex

Preserve ordinary stack behavior for existing unconstrained content. An explicit
flex layout on a row or column requests proportional sizing even with grow alone.
Also honor explicit child basis or shrink and wrapping. The basis defaults to
the authored main size or intrinsic size. Zero is a definite basis. Break lines
before distributing space. Grow divides surplus by weight. Shrink divides the
deficit by weight times basis, with a default weight of one. Freeze items at
their minimum or maximum and redistribute the remainder. Zero weight keeps the
basis. Apply alignment within each line and preserve logical order.

### Local container queries

A row or column can switch direction. A grid can switch column count.
Rules specify inclusive minimum width and height. Zero disables that axis.
Only externally constrained dimensions can select a positive threshold.
The last matching rule wins. With no match use the authored layout. A matching
grid rule overrides its column template without changing row sizing or spans.
Changing the host's available space must re-evaluate the rules even if the
viewport and the retained properties did not change.

### Responsive properties on descendants

Use `container ~name:"pane"` to mark the element that owns the available
space. Use `responsive` on a descendant to apply a list of conditional
changes. Both decorators preserve the original node and its child type.
The JSON equivalents are `"container-name": "pane"` and a `responsive`
array. A rule selects the closest marked ancestor, or the closest ancestor
with the specified name. It never measures its own target. An unmatched name
or a source awaiting its first frame contributes no overrides.

Each rule contains a nonempty `set` object and any combination of
`min-width`, `max-width`, `min-height`, `max-height`, `min-ratio`,
`max-ratio` and `container`. Bounds are inclusive and combined with AND.
Dimensions are logical units in the reported frame, including padding and
border. Ratios are finite positive numbers computed as width divided by
height. A zero height fails any ratio condition. A missing bound is open.
Use the same minimum and maximum for an exact match. Limit each target to
1024 rules. Inverted ranges and invalid property values are errors.

| Purpose | JSON keys in `set` | OCaml changes |
| --- | --- | --- |
| Flow and spacing | `direction`, `gap`, `padding`, `main`, `cross`, `flex-wrap` | `Direction`, `Gap`, `Padding`, `Main`, `Cross`, `Wrap` |
| Visibility and sibling order | `show`, `order` | `Show`, `Order` |
| Dimensions | `width`, `height`, `flex-basis` | `Width`, `Height`, `Basis` |
| Grid | `columns`, `grid-template-columns`, `grid-template-rows`, `grid-column-span`, `grid-row-span` | `Columns`, `Template`, `Rows`, `Column_span`, `Row_span` |
| Typography | `font-size`, `line-height` | `Font_size`, `Line_height` |
| Appearance | `foreground`, `background`, `border-color`, `border-width`, `corner-radius`, `shadow` | `Foreground`, `Background`, `Border_color`, `Border_width`, `Radius`, `Shadow` |

Apply matching rules in source order. The last assignment to each property
wins. A fixed count masks the original column template. A new template
replaces that policy. Both take priority over the grid's local query while
active. `Show false` sets display to none. `Show true` clears an authored
display override. Existing kind and property admission still applies. For
a control without display support, set visibility on its surrounding row,
column or box. Sort direct children of rows, columns, boxes and grids by
ascending order with a default of zero and ties in source order. The host
receives child moves. Its reading and focus order can change accordingly.

Keep the existing local query for direction and column count when possible.
An ancestor query can affect an arbitrary descendant, including text outside
the layout algorithm. The shared runtime subscribes to frame reports only
on explicitly marked sources. It resolves rules before sending a patch batch
and emits ordinary property changes and moves. This works across the host
bridges without encoding a second rule language in each backend. The initial
frame can show the authored layout. A resize can require one additional
flush. The application model stays unchanged.

Size the source independently of its descendants on each queried axis.
For example, use a split pane's allocated width. An intrinsic width that
shrinks when a label disappears can cause repeated threshold crossings.
Keep authored properties and logical child order in the runtime so a signal
update under a mask is restored when the rule stops matching. Disposing a
scope releases its registrations.

### Wire format

Append properties to preserve existing property indices. Use these spellings.

| OCaml property | Wire name | Value |
| --- | --- | --- |
| WidthValue | width | Existing nonnegative integer or `auto`, plus `100%` |
| EnvironmentEnabled | environment-enabled | Boolean root subscription managed by the runtime |
| GridTemplateColumns | grid-template-columns | Space-separated tracks or `adaptive(240)` |
| GridTemplateRows | grid-template-rows | Space-separated tracks |
| GridRowSpan | grid-row-span | Positive integer up to 1024 |
| GridColumnSpan | grid-column-span | Existing positive integer |
| FlexBasis | flex-basis | Nonnegative integer |
| FlexLayout | flex-layout | Boolean on row and column |
| ShrinkValue | shrink | Existing nonnegative finite float on row, column, box, now on native hosts too |
| ContainerQuery | container-query | Comma-separated rules such as `480:0:row,800:480:column` or `640:0:2,960:0:3` |

Track tokens are `auto`, `0px`, `120px`, or `2fr` with unsigned decimal
integer magnitudes. Use 1 through 1024 template tracks or query rules.
Fractions and adaptive minima are positive. Lengths, weights in track tokens,
and thresholds are at most 1000000. Query counts are 1 through 1024.
Disallow extra whitespace, signs, and leading zeros. Removing an input restores
the previous fallback. Send new properties only to updated hosts.

## Alternatives and consequences

A shared Toffee tree would centralize placement but would require cross-runtime
measurement and invalidation for native editors, virtual rows, and text.
Window breakpoints already fail for independently resized panes. Sending frame
events back to application state would add a second layout pass and could
oscillate. Keeping local measurement requires equivalent geometry tests across
renderers. The additional flush for ancestor rules is opt-in. The existing local
query path still runs entirely within the host layout pass.

## Verification

Use `test/fixtures/layout/containers.json` to compare mounted child frames
on SwiftUI, Compose, the browser and the retained OCaml renderer. Allow a
logical unit of rounding tolerance on pixel-aligned hosts.

Exercise adjacent widths at an adaptive threshold, a partial final row, mixed
auto, fixed, and fractional tracks, intersecting spans, minimums during shrink,
wrapping and zero basis, and switching both ways in a fixed viewport. Check
invalid inputs, property removal, inherited defaults, and retained child state.

For ancestor rules, resize the pane from 479 to 480 logical units and back
without changing the viewport. Verify the editor keeps its draft and DOM
identity, the label reappears, and ordering returns to source order. Check
the same rule through typed and JSON views. Update an authored property
while masked and verify the new value becomes visible when the match ends.
