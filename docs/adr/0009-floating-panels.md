# ADR 0009: Floating panels — positioned overlay surfaces

Status: proposed

Date: 2026-12-04

## Context

ADR 0008 gave LUI a motion vocabulary and first-class tabs and split
panels. One spatial primitive remains missing: the **floating panel** — a
surface that detaches from the tiled layout and floats above it, freely
positioned, optionally minimizable and dockable back. Terminal and IDE
class applications use these for tool panes, palette-like inspectors, and
detached editors; any LUI application building a windowed workspace needs
them.

What the framework has today:

1. **`overlay` z-stacks children, but positioning is alignment-only.** An
   overlay child can be centered or edge-aligned via `alignment` and
   nudged with margins. There is no position vocabulary: an application
   cannot say "this child lives at (x, y) with size (w, h)" and update
   that continuously as the user drags. Margin-as-position is an
   undocumented abuse of layout spacing: it interacts with alignment in
   backend-specific ways, cannot express negative or animated positions
   cleanly, and is invisible to the backend as a *position* — so no
   backend can animate it or enforce viewport clamping.

2. **No z-order or layering control.** Overlay children paint in list
   order. Raising a panel on focus means reordering the child list —
   which destroys element identity across patches unless keys are
   juggled, and keys were designed for list diffing, not layering.

3. **No panel chrome interaction vocabulary.** Floating panels share a
   interaction grammar everywhere they exist: drag-by-titlebar to move,
   drag edges/corners to resize, minimize to a docked affordance, restore,
   dock back into the tiled layout. Every application currently
   re-derives hit-testing for eight resize edges, drag capture, and
   position clamping in its own coordinate math.

4. **Motion cannot target position.** ADR 0008's channels cover colors,
   opacity, and layout ratios. A floating panel gliding to a minimized
   corner capsule and back is exactly the kind of spatial continuity the
   motion system exists for, but position is not a channel because
   position is not a property.

## Decision

### 1. `position` property on overlay children

A new optional property pair `x`/`y` (logical pixels, overlay-content
coordinate space) admitted on direct children of `overlay`. When present,
the child is exempted from the overlay's alignment layout and positioned
absolutely at that origin at its natural or explicitly-sized extent.
Absent, current behavior is unchanged — this is purely additive.

Updating `x`/`y` across patches is a first-class, cheap operation: it
must not relayout siblings, and backends should treat it as a positional
invalidation only.

### 2. Position joins the motion vocabulary

`x`/`y` are animatable through the ADR 0008 motion channels. Applications
animate minimize/restore, dock/undock, and edge-snapping by changing
target positions; backends spring or ease toward them using the declared
motion. Direct manipulation (user dragging) bypasses animation by writing
positions without a motion declaration, the same rule ADR 0008
establishes for split ratios.

### 3. `layer` z-order property

An integer `layer` property on overlay children, default 0. Paint and
hit-test order sort by `(layer, child-index)` — stable, so raising a
panel is a property change, never a list reorder, and element identity is
preserved.

### 4. Panel chrome is application-authored, gesture primitives are framework

The framework deliberately does NOT grow a `floating-panel` widget with
built-in titlebars and buttons — chrome design is application territory.
What the framework provides:

- **`on_pointer_down/move/up` capture semantics that are reliable for
  nested interactive content** (see the correctness note below), since
  move/resize drag interactions are always implemented over nested child
  content.
- Viewport clamping hints: optional `clamp_to_overlay` boolean — backends
  constrain the positioned frame to the overlay bounds during drag and at
  layout time, so panels cannot be lost offscreen by window resizes.

### 5. Correctness note: hit dispatch through positioned content

Work on the first consumer of this ADR surfaced that nested hit dispatch
in the native backend is unreliable for interactive handlers under
fully-tiled row/column chains: the detail-target walk can select an
ancestor or sibling of the element that visually received the click.
Applications currently compensate with window-level hit routing. That is
a workaround, not a contract — this ADR requires the native backend's hit
testing to be exact for absolutely positioned children, including
coordinate-space correctness under negative offsets and overlapping
layers (topmost layer wins), with regression scenes in the native test
suite. Applications must be able to rely on element-level handlers inside
floating panels; window-level routing remains an optimization, never a
necessity.

## Consequences

- Applications can build floating panes, detachable tools, corner
  capsules, and drag-out-of-grid interactions without coordinate hacks.
- The protocol addition is additive-only: `x`/`y`, `layer`,
  `clamp_to_overlay` — no existing property changes meaning.
- Backends that cannot hit-test precisely yet must still accept the
  properties (positions apply visually); the hit-testing requirement is
  native-backend-specific and lands with its regression tests.
- FLIP measurement (ADR 0008) and positioned children compose: a panel
  docking back into a tiled layout can FLIP from its floating frame into
  the split tree geometry.

## Alternatives considered

- **Margin-as-position (status quo hack).** Rejected: invisible to
  backends as position, un-animatable, interacts with alignment, and
  produces hit-test coordinates no backend can reason about.
- **A full `floating-panel` widget with built-in chrome.** Rejected for
  the framework layer: chrome is design territory and varies per
  application; the framework's job is position, layering, and reliable
  gesture primitives. A widget may later be built in the component layer
  on top of these primitives.
- **Separate native windows per floating panel.** Rejected as the primary
  model: composition, animation, focus, and docking all become
  window-manager negotiations. In-window overlays preserve the visual
  continuity that makes the interaction feel physical. (Nothing prevents
  an application from *also* offering tear-off windows later.)
