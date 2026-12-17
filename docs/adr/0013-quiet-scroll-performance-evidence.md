# ADR 0013: Quiet scroll performance evidence

## Status

Accepted

## Context

Exact's scrolling design separates three facts that are easy to conflate:

1. the platform owns the live scroll offset;
2. the engine owns only the window that must be materialized;
3. presentation and frame pacing are host facts that must be measured rather
   than assumed.

LUI already implements important parts of this model in the native backend:
scroll offsets are host-side, layout sync is memoized across scroll frames,
and virtual lists materialize a bounded window through viewport and mounted
child feeds. The end-to-end latency harness did not feed those production
inputs, so its virtual-scroll measurement painted an unrealistic worst case
and could not honestly prove quiet scrolling. The older perf harness already
had the correct feed but lacked frame-budget and flick-oriented evidence.

We need measurement discipline before further optimization. Rewriting row
identity, rebinding, pacing, or host presentation contracts without a faithful
baseline would repeat Exact's mistake surface without its verification
culture.

## Decision

### 1. Quiet scrolling is a testable ownership contract

A scroll-only frame in the native backend must satisfy these rules:

- no runtime patch batch is generated;
- no layout mirror rebuild is caused merely by offset movement;
- paint enumerates the virtual list's mounted window rather than every
  logical row;
- row materialization stays proportional to viewport plus overscan, not data
  size.

A virtual window change is not a violation: it is the engine's bounded work
for rows entering the viewport. Unbounded traversal or a semantic patch for a
pure offset move is a violation.

### 2. Benchmarks must mirror production ownership

The end-to-end latency harness must compose virtual viewports the same way
the real window driver does, pass mounted-child slices to paint, and apply
measured-extent drift corrections. A benchmark that omits those inputs is
evidence about a synthetic fallback path, not about production scrolling.

### 3. Measure accelerated flicks against a frame budget

Virtual-scroll evidence must include both constant-velocity scrolling and an
accelerated flick profile. In addition to stage p50/p95 timings, report:

- `engine overhead`: `dirty_to_present` minus `scene_to_present`, the work
  above the headless retained-presentation oracle;
- `hitch ms/s`: time beyond a 16.7 ms frame budget normalized to one second
  of 60 Hz frames;
- `over budget`: percentage of frames exceeding 16.7 ms.

The retained-presentation oracle is not a SwiftUI or Compose baseline. It is
only the cost of rasterizing and uploading the already-built headless scene.
It prevents us from confusing engine work with presentation work.

### 4. Do not fake presentation acknowledgement

The headless harness can measure CPU present submission and immediate swap
completion. It cannot measure display vsync, SwiftUI/Compose composition, or
platform scroll completion. Those remain host-owned unknowns until each host
supplies a real presentation acknowledgement and a handwritten native-list
baseline. This ADR deliberately does not introduce a cross-platform
presentation API before that evidence exists.

## Consequences

Positive:

- quiet scrolling becomes an explicit regression-tested ownership law;
- latency measurements reflect the production virtual-window path;
- accelerated flick performance is comparable across changes through stable
  frame-budget metrics;
- engine overhead is separated from presentation cost without claiming host
  presentation facts.

Negative / cost:

- the oracle is a lower bound, not a substitute for handwritten SwiftUI or
  Compose baselines;
- frame metrics remain machine-dependent, so regression tests must use
  structural bounds and generous ceilings rather than exact timings;
- the benchmark does not yet measure platform compositor latency or real
  placeholder visibility.

## Migration

No public API, wire contract, default, or event behavior changes. Existing
applications and hosts need no migration.
