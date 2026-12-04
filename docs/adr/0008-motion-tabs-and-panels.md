# ADR 0008: Cross-platform motion, first-class tabs, and animated split panels

Status: proposed

Date: 2026-12-04

## Context

LUI applications increasingly need spatial, continuous interfaces: tabbed
surfaces whose items reorder under the pointer, split panels that appear,
close, and redistribute, and floating palettes that present and dismiss.
Today the framework's motion story does not serve these surfaces:

1. **Transitions are web-only.** `~transition` accepts a CSS shorthand
   string (`src/lui_protocol.ml`). On Apple, Android, and the self-drawn
   native backend, state changes apply instantly — hover fades, focus
   emphasis, and appearing panels snap in a single frame. Applications
   cannot express motion once and have it honored everywhere.

2. **Split resize motion exists but covers only one gesture.** The `split`
   element accepts `~motion:{duration_ms; easing; origin}` mapping to
   `ResizeDuration`/`ResizeEasing`/`ResizeOrigin`. This animates the drag
   end-state at most; it does not cover *structural* change: a pane opening
   inside a tree, a pane closing, zoom entering or leaving, or a
   redistribution of sibling ratios. Those snap today.

3. **Tabs exist only inside the split extension.** `lui_split.ml` defines
   bonsplit-style `split-view/branch/pane/tab` extension components whose
   native rendering and gesture-time visuals belong to each backend. There
   is no standalone, first-class tab strip element an application can place
   where it wants (a window title bar, a palette header), with defined
   behavior for overflow, drag-reorder, inline rename, close affordances,
   and activity badges — so every application re-derives that behavior, and
   backend event vocabulary for it is not portable.

4. **Reorder and layout-change animation have no vocabulary.** When items
   move — a tab dragged across siblings, a pane inserted between two
   others — continuity requires measuring before/after geometry and
   animating the delta (the FLIP technique). The protocol has no way to
   mark an element's geometry as animatable across patches, so backends
   cannot provide this even where the platform supports it natively.

The result: applications that care about refined interaction either accept
instant snaps on native or drop to per-platform tricks, and the wire
contract ossifies around "motion is CSS".

## Decision

### 1. A typed, declarative motion vocabulary in the protocol

Introduce motion as structured property values instead of CSS strings:

- **Easing curves**: `linear`, `standard` (ease-out), `emphasized`
  (accelerate-then-settle), `spring` with `response`/`damping` parameters.
  Spring is the preferred default for spatial movement; timed curves remain
  for color and opacity.
- **Animatable channels**, explicit per element: `colors` (background,
  foreground, border), `opacity`, `frame` (position and size), `scale`.
- **Duration** in milliseconds for timed curves, plus per-channel opt-in.

New universal element parameter `~motion` accepts a small record:

```
motion = {
  channels : channel list;        (* what may animate *)
  duration_ms : int;              (* timed curves *)
  easing : easing;                (* standard | emphasized | linear *)
  spring : { response : float; damping : float } option;
}
```

Every host applies it: web lowers it to CSS transitions; Apple lowers it to
SwiftUI/AppKit animation; Android to Compose animate*AsState; the self-drawn
native backend interpolates in its render loop. `~transition` stays as a
web-only escape hatch, documented as such, and is not the portable path.

State changes that occur while an animation is in flight must be retargeted
smoothly (new target, current value as start) rather than restarted or
cancelled — interruption is the common case under hover and drag.

### 2. Layout-change animation for split panels

Extend the `split` element and the `lui_split` extension vocabulary so that
structural changes animate with the same quality as drag resize:

- When a child is inserted, removed, or its grow basis changes outside a
  drag, backends animate frame changes of all affected children with the
  element's motion spec (spring by default, 250–300 ms class).
- `split_view`'s existing `animation` boolean is refined into the motion
  record; backends that ignore it must still apply correct end-state
  geometry.
- Redistribution operations (equalize ratios, zoom enter/leave) are
  layout changes like any other and animate identically — no special
  casing in applications.

Applications own the tree as data; backends own gesture-time visuals, as
before. What changes is that patch-driven structural change is no longer
exempt from motion.

### 3. A first-class tab strip element

Add `tab_strip`/`tab` to the standard catalog, independent of split panes,
so applications can place tabs in title bars or custom chrome:

- **Model**: application-owned list of stable string ids, selected id,
  per-tab title/icon/dirty/activity/attention badges, closable flag.
- **Overflow**: tabs shrink to a minimum width, then the strip clips;
  label text fades out at the trailing edge rather than ellipsizing.
- **Reorder**: pointer drag moves a tab live; siblings slide aside with
  layout animation; drop commits `tab-moved` with the final index.
  Dragging out of the strip is cancellable without side effects.
- **Rename**: double-click (or explicit event) enters inline edit;
  commit/cancel semantics are application-owned.
- **Events**: `tab-selected`, `tab-closed`, `tab-moved`, `tab-renamed`,
  `new-tab-requested` — same names the split extension already uses, so a
  tab strip and a split pane are interchangeable hosts for the same tab
  model.

`split_pane` tab bars may be implemented in terms of `tab_strip`; the
extension keeps its native rendering latitude but the event vocabulary
aligns.

### 4. FLIP measurement as a backend obligation

For elements marked with `frame` in their motion channels, a backend that
applies a patch changing layout must measure affected elements' geometry
before and after, and animate the delta. Backends that cannot measure
synchronously (web) use platform facilities (ResizeObserver-free
double-rAF measurement is acceptable) and must still converge within one
frame of settling. This obligation is documented in the host-authoring
guide; conformance is tested in each host's example suite.

### 5. Frame budget guidance

Motion must never cost the interaction it decorates. Guidance added to the
documentation: color/opacity animations may run continuously; layout
animation runs only during structural change; indicators that would redraw
every frame indefinitely (pulsing dots) must use discrete low-frequency
updates (≤ 2 Hz) or be static. Example apps gain a frame-time overlay to
keep this honest.

## Consequences

- **Wire contract**: new structured motion property; `tab_strip` schema
  with its events; split extension `animation` property generalized.
  Recorded in `docs/api-migrations.md` with migration examples: CSS
  `~transition` strings keep working on web only.
- **Backends**: each host implements interpolation for the channels it
  supports and documents gaps; the self-drawn native backend needs a render
  loop capable of per-frame interpolation, which it already requires for
  scrolling.
- **Applications** write motion once; nothing per-platform.
- **Cost**: none for applications that do not opt in — elements without
  `~motion` behave exactly as today.
- **Explicitly out of scope**: physics beyond spring response/damping,
  gesture-driven interactive transitions (drag-to-dismiss with velocity
  transfer), and shared-element transitions across containers. These are
  natural follow-ups once the vocabulary exists.
