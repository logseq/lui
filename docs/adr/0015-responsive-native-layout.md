# ADR 0015: Responsive layout in native containers

## Status

Accepted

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

### Tailwind utilities

The optional `Lui_tailwind` parser follows the [nsh utility model](https://nsh.dev/docs/tailwind)
and [Tailwind container scale](https://tailwindcss.com/docs/responsive-design#container-queries).
`tw` and JSON `class` lower into the same responsive changes and property
validation as the typed API. Hosts keep receiving ordinary property patches
and child moves. `style-class` remains an independent host hook. The parser
caches short compiled tokens in a bounded table. It never generates CSS.

Use `w-full` to fill the available parent content width. The protocol accepts
the exact string `"100%"` for width. Each backend resolves the size during
layout, including a grid item's allocated track span. Existing min/max
constraints and flex sizing still apply. No frame listener is needed.

Viewport variants use the hosting window or presentation width in logical
units. Follow the [Tailwind viewport scale](https://tailwindcss.com/docs/responsive-design)
with `sm:` at 640, `md:` at 768, `lg:` at 1024, `xl:` at 1280 and `2xl:` at
1536. Support `min-md:`, `max-md:`, `min-[720px]:` and `max-[60rem]:`. As
with containers, a minimum includes equality and a maximum excludes it.
`md:max-lg:` selects the half-open interval from 768 to 1024.

`dark:` uses the nearest `theme-mode` on the target or its ancestors.
`light` and `dark` force that appearance. `system` uses the host appearance
even inside a forced scope. Web uses `prefers-color-scheme`, SwiftUI reads
the presentation's color scheme, Compose reads the host palette and the
self-drawn desktop renderer uses its dark palette. A root subscribes once
while any descendant or the root uses a viewport or dark variant. Before
its first report, viewport tests fail and system appearance defaults to
light. An explicit mode is effective immediately.

Combine these conditions independently. `dark:md:@md/pane:bg-black` needs
dark appearance, a window at least 768 wide and a named pane with at least
448 content units. Window variants outrank plain utilities, container
variants outrank window variants, and dark ranks highest. Native interaction
variants still map to state-specific properties.

Use `@container` to measure the nearest marked ancestor, or `@container/pane`
and `@md/pane:gap-4` to select a named ancestor. `@container-size` also
marks both axes. A class query subtracts the effective LUI padding and
twice the border width from the reported frame, clamping at zero. Ancestor
rules resolve first, so changing padding can change the query result even
with a constant frame. External CSS insets are invisible to the runtime.

| Prefix | Content width in logical units |
| --- | --- |
| `@3xs`, `@2xs`, `@xs` | 256, 288, 320 |
| `@sm`, `@md`, `@lg`, `@xl` | 384, 448, 512, 576 |
| `@2xl`, `@3xl`, `@4xl` | 672, 768, 896 |
| `@5xl`, `@6xl`, `@7xl` | 1024, 1152, 1280 |

Minimums are inclusive. `@md` and `@min-md` are equivalent. `@max-md`
matches strictly below 448, including 447.5. `@[480px]` and `@max-[30rem]`
accept custom lengths. Chain prefixes for an intersection on one source,
as in `@sm/pane:@max-lg/pane:gap-4`. LUI also supports height and aspect
ratio bounds, for example `@min-h-[200px]:@max-ratio-[3/2]:p-2`. Ratios use
width divided by height and require positive height. Empty ranges and
different explicit names in a single chain are errors.

| Family | Supported forms and examples |
| --- | --- |
| Spacing and sizing | `p-4`, `mx-2`, `-mt-1`, all x/y and physical edges, `gap-1.5`, `size-8`, `w-auto`, `h-px`, `min-w-0`, `max-w-lg`, `h-[2rem]` |
| Flow | `flex` on a row or column, `flex-row`, `flex-col`, `flex-wrap`, `flex-nowrap`, `flex-1`, `flex-none`, `grow`, `shrink-0`, `basis-12`, `justify-start/center/end/between`, `items-start/center/end/stretch` |
| Visibility and order | `hidden`, `block` to restore visibility, `order-first`, `order-last`, `order-none`, `-order-2` |
| Grid | `grid` on a grid node, `grid-cols-3`, `grid-rows-2`, `grid-cols-[auto_2fr_120px]`, `grid-cols-[adaptive(180)]`, `col-span-2`, `row-span-3` |
| Text | `text-xs` through `text-9xl`, `text-lg/6`, `text-[15px]`, `leading-tight`, `font-semibold`, `italic`, `underline`, `text-center`, `truncate`, `text-ellipsis`, `whitespace-nowrap` |
| Appearance | `bg-blue-500/50`, `text-muted-foreground`, `border`, `border-[#abc]`, `rounded-lg`, `shadow-md`, `opacity-75`, `overflow-hidden` |
| Interaction | `hover:` background, text color, border color, shadow and opacity. `active:` background, shadow and opacity. `focus:` shadow. `focus-within:` background and border color. `disabled:` opacity. Each can follow a container query. |

Spacing uses four logical units per step. One `rem` is 16 units. Lengths
round to the nearest integer, with halves rounded up. The Web lockfile pins
the Tailwind palette. Run `node tooling/generate_tailwind_colors.mjs` after
changing it and use `--check` to confirm the generated sRGB table. Theme
tokens stay symbolic. Numeric color alpha applies to opaque hex and palette
colors. Shadows are single-layer approximations. Native interaction feedback
depends on the host's support for the corresponding state properties.

Append enabled `classList` entries in input order. Sort maximum variants
widest first and minimum variants narrowest first. Compare chained variants
by strongest condition first. More specific chains win ties, then later
utilities win. An explicit flex direction takes precedence over the default
direction of `flex`. A later spacing shorthand replaces the earlier edges
it covers. Apply ordinary utilities, authored element properties, matching
typed or JSON `responsive` rules, then important utilities. A resize restores
the current underlying values and does not remount the target.

The parser accepts up to 1024 active tokens and 65536 bytes per class list,
with up to 12 prefixes per token. The combined rule limit per target remains
1024. Unsupported tokens fail together. Invalid targets fail at mount.
Use the appropriate LUI element kind, as utilities cannot convert a box to
a grid or extend host property support. Other percentage widths, selector
syntax, arbitrary CSS and custom theme configuration are outside this subset.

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
