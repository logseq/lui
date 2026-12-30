# ADR 0016: Plugin-defined layout with host measurement

## Status

Accepted for incremental implementation. This extends
[ADR 0015](0015-responsive-native-layout.md). The first integration targets
the retained OCaml renderer. The experiments below are separate from the
shipping backend and SDK support.

## Context

A plugin should be able to implement a tag cloud, a waterfall, a timetable
or a card dashboard without adding that algorithm to every LUI backend.
The host already owns text shaping, control identity, accessibility, focus,
scrolling and painting. Moving the entire tree to a shared CSS engine would
still require native measurement and invalidation for those controls.

A first prototype asked for widths, measured heights and returned origins.
It supported waterfalls but could not wrap tags by their natural widths or
stretch shorter cards to the height of their row.

## Decision

Keep ordinary flex, grid, container queries and virtual lists on their
existing paths. Opt one bounded container into an algorithm supplied by its
host. A plugin decides the geometry of its direct children. The host measures
and places real controls, preserving their source order and identities.
The shared OCaml layer validates the plan. Logseq owns plugin registration,
permissions, execution budgets and the QuickJS adapter. LUI has no JavaScript
runtime dependency. Canvas, GPU commands and custom drawing are separate APIs.

### One plan

Use logical units relative to the top left of the content box. The available
width is finite and positive. Array indices refer to the same visible,
in-flow children throughout a plan. The two calls are batched by container.

1. Obtain optional preferred widths. Query an intrinsic child for its
   natural width. A constrained child needs only its height at a given
   width. A fixed child supplies both dimensions. A child with a known
   aspect ratio derives its height from the allocated width. Do not probe
   opaque controls for unsupported intrinsic measurements.
2. Call `widths` once with the available width and the preferred widths.
   Absence is distinct from a measured zero. Validate every allocated width
   before querying any height.
3. Obtain the height at each allocated width. Use the platform's intrinsic
   queries or known dimensions. Compose reserves its single formal
   `measure` for the final constraints. SwiftUI proposals require a child
   that accepts its allocation.
4. Call `layout` once with the measured sizes. Return a content height and
   one rectangle per child. Keep the allocated width. Allow intrinsic and
   constrained children to stretch vertically. Preserve fixed and ratio
   dimensions. The host owns any outer height constraint and clipping.
   Overlap is intentional for some layouts. Keep ordinary paint and hit order.

An empty container has zero content height and skips callbacks. Limit a
custom plan to 512 children. Reject missing or extra results, non-finite
numbers, negative origins, non-positive allocated widths, negative heights,
out-of-bounds rectangles and allocations smaller than measured content.
Validate all frames before placing any child. If the plan fails, use the
host's ordinary container layout. Preserve the authored children and report
a diagnostic. Do not serialize callbacks or expose arbitrary host layout
queries over the wire.

### Ownership and invalidation

Bind the provider to the host layout instance. Never use a process-global
registry keyed by node id. Resolve child capabilities against the current
produced order, including conditional children. Invalidate when the provider
or its captured data changes. Keep the existing measurement cache and
scroll fast path. Further caching must account for child identity, content
and font revisions, device scale, container constraints and algorithm
version. Reuse widths after edits only when their independence from content
is known. A measurement pass can occur more than once in a frame.

Plugin callbacks must be pure, non-reentrant and bounded. Budget the entire
window as well as each invocation. A 5 ms QuickJS projection limit alone
does not enforce a frame budget. Keep user code outside the live native
layout stack unless the host guarantees ownership and interruption.
Discard stale asynchronous replies. The initial in-process host API is for
trusted callbacks. A plugin transport and scheduler require separate work.

## Evidence

Isolated macOS experiments used Apple M6, macOS 27.2, a SwiftUI hosting
view and CoreText with LUI scene/Metal. A separate Android API 36 ARM64
emulator used Compose in a debug APK at density 2. Measurements start at
a size change and end at a software bitmap or a synchronized Metal target.
They exclude initial view creation, plugin startup, PNG encoding, compositor
presentation and vsync. They are neither screen FPS nor device rankings.

### Choosing where to compute placement

A waterfall benchmark used the same geometry in OCaml and a QuickJS
callback. Each cell is P95 in ms over 180 samples after warmup.

| Renderer | Items | OCaml | QuickJS |
| --- | ---: | ---: | ---: |
| SwiftUI | 128 | 5.45 | 5.73 |
| SwiftUI | 512 | 10.51 | 10.76 |
| CoreText + Metal | 128 | 3.69 | 3.61 |
| CoreText + Metal | 512 | 10.37 | 10.12 |

For 512 items on Metal, reusing positions on scroll changed P95 from
10.93 to 1.98 ms. Remeasuring one edited title and recomputing placement
changed it from 9.83 to 1.62 ms. Sixty pixel comparisons per interaction
matched full recomputation. Measuring the first 48 items matched the full
first viewport over 20 widths in this dataset. Arbitrary algorithms may
depend on later items, so the host cannot assume that prefix is sufficient.
One early run under load rejected a projection for an unknown reason.
The subsequent 5,040 recorded samples included no rejections. Invalid
widths and coordinates were tested separately.

### Testing the extended protocol

The same three JavaScript algorithms ran on each host. The macOS harness
used Logseq's broker and QuickJS via OCaml. Android used QuickJS directly
through JNI. Each combination of 24 or 120 children, three algorithms and
three hosts used 10 warmup iterations and 60 samples across 10 widths
from 320 to 520 logical units. The table shows P95 ms at 120 children
(40 three-cell rows for the table).

| Renderer | Wrapping tags | Content-sized table | Equal-height cards |
| --- | ---: | ---: | ---: |
| SwiftUI | 2.78 | 2.49 | 2.64 |
| CoreText + Metal | 3.28 | 2.91 | 2.88 |
| Compose emulator | 14.32 | 15.15 | 19.38 |

Both JS calls including conversions together cost 0.062–0.136 ms at P95
across these groups. Android card height queries alone cost 4.25 ms at
P95. Check release builds on real devices before setting budgets. The
extended experiment had no native-only algorithm control.

Geometry and bitmap checks covered wrapping, shared columns, card
backgrounds and footer alignment. At 320 logical units the 24-cell table
was 436 units high on SwiftUI, 400 on Compose and 420 on Metal. Test the
same layout rules while allowing different font metrics.

On Compose, a second formal measure of the same child and intrinsic queries
on both SubcomposeLayout and LazyColumn raised exceptions. A LazyColumn
with 1,000 entries inside a 180 × 118 dp viewport passed 60 resize checks
with the unchanged tag algorithm. See
[Compose intrinsic measurements](https://developer.android.com/develop/ui/compose/layouts/intrinsic-measurements).
An explicit viewport lets the list manage its own virtualization.

### First retained integration

The first implementation binds a trusted provider to an existing column
on one `Lui_layout.t`. The host selects a column by its store ID. No class
parser or new style property is required.

Tests in `platform/native/lui_layout/test/lui_layout_test.ml` exercise
actual child frames, scaling, conditional visibility, reordering,
content edits, provider removal and invalid output. A separate local driver
compiled the Logseq broker against the active LUI checkout and used CoreText
to measure 24 padded text nodes. All 720 retained rectangles matched the
three QuickJS algorithms across ten widths. The production plugin lifecycle
remains untested. The timings above belong to the isolated prototypes.

## Consequences and rollout

Start with a typed planner and a retained native host adapter. Check that
scaling, padding, content updates, reordering, plugin removal and invalid
plans produce correct frames. Before exposing a general SDK, integrate the
runtime budget and lifecycle, exercise SwiftUI, Compose and Web adapters,
and verify editing, accessibility and nested scroll behavior on devices.
Keep unsupported hosts on the authored layout. No new node kind, wire
property or event is implied by this decision.

Defer unlimited measurement rounds, a new global Toffee tree, automatic
virtualization of arbitrary algorithms, and full CSS intrinsic sizing.
Baseline alignment, nested cross-container constraints and asynchronous
measurement of opaque widgets were outside the experiments.
