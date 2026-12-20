# platform/native/latency — end-to-end latency benchmark (P0-4)

A headless benchmark that times one action through the *whole* frame
pipeline — not just layout or paint in isolation:

```
action dispatch
  -> Signal.stabilize        (reducer + view recompute -> queued ops)
  -> patch batch generated   (Lui_runtime.flush -> backend.apply_batch)
  -> backend applied         (Lui_store.apply_batch)
  -> layout done             (Lui_layout.sync)
  -> scene ready             (Lui_paint.paint -> Lui_scene ops)
  -> present submitted       (Lui_raster.Renderer.render + damage upload)
  -> frame presented         (swap; immediate headless, no vsync)
```

## Method

- One `Harness.t` per scenario owns a `Lui_host` (store + scene), a
  `Lui_layout` flex mirror, a `Lui_raster.Renderer`, and a standing
  "screen" framebuffer the damage upload blits into.
- App-driven scenarios run a real `Lui_app` (scheduler + runtime +
  reducer + `Lui_elements` view) against the harness `backend`, which
  stamps the batch at `apply_batch` entry and exit — "patch generated"
  and "backend applied" split inside one flush without touching the
  runtime.
- `Signal.stabilize` is driven explicitly before `Lui_app.flush` so
  the signal/render pass is timed separately from batch assembly;
  flush's internal stabilize then observes a settled graph — the same
  work split a driver sees when it flushes after dispatch.
- Present is the window driver's CPU rung: `Renderer.render` produces
  damaged rects, each rect's rows are copied into the standing
  framebuffer (what `Lui_blit.update_region` does into the SDL
  texture), and the swap returns immediately (no vsync headless).
- All timestamps are taken by the harness around public calls — no
  production instrumentation exists, so there is nothing to disable
  and zero overhead when the bench is not running.
- Virtual-scroll frames use the production ownership feeds: viewport
  offsets are composed like the window driver, paint receives the mounted
  child slice, and measured-extent drift is applied back to the host-side
  scroll offset. Without those feeds the harness measures a synthetic
  fallback path, not production scrolling.
- Determinism: stub text measure (8 px/byte, 16 px line), frame
  1280x800 @ scale 1, `~workers:1` raster, `Gc.full_major` before each
  scenario.

## Metrics

| metric | span |
|---|---|
| `action_to_patch` | action handed over -> batch in the backend's hands (signal stabilize + assemble) |
| `patch_to_layout` | batch generated -> layout done (store apply + flex sync) |
| `layout_to_scene` | layout done -> scene ops emitted (paint) |
| `scene_to_present` | scene ready -> raster + damage upload submitted |
| `dirty_to_present` | action -> frame presented (the number a user feels) |
| `signal_stabilize` | sub-span: action -> graph settled (reducer + view) |
| `patch_apply` | sub-span: batch -> store committed |
| `patch ops` | ops in the flushed batch (0 = no batch) |
| `layout syncs` | layout mirror syncs caused by the frame (0 = memo hit) |
| `mounted rows` | largest virtual child slice paint enumerated |
| `engine overhead` | `dirty_to_present` minus `scene_to_present`: engine work above the retained-presentation oracle |
| `hitch ms/s` | time beyond a 16.7 ms frame budget, normalized to one second of 60 Hz frames |
| `over budget` | percentage of frames exceeding 16.7 ms |

## Scenarios

| scenario | what it stresses |
|---|---|
| `typing` | `TextChanged` per keystroke -> draft model -> field + summary patch |
| `toggle` | `ToggleChanged` -> checked prop patch |
| `hover` | `PointerEnter`/`PointerLeave` -> hovered model -> background patch + host-side hovered state |
| `blocks-10k-text` | one block's text edit inside a 10k `keyed` list |
| `blocks-10k-insert` | one row inserted mid-list inside the same 10k list |
| `vlist-100k-scroll` | constant-velocity wheel-equivalent scroll frame over a wire-mounted 100k virtual list (host-side offsets — no patch, the production model) |
| `vlist-100k-flick` | accelerated flick over the same 100k virtual list; displacement grows quadratically per frame |
| `collapse-expand` | 200-row subtree mount/unmount through `if_` |
| `ime-compose` | composition-cadence `TextChanged` updates (marked text reaches the app through the same event today) |

## Running it

```sh
opam exec -- dune build
_build/default/platform/native/latency/main.exe          # full sizes
_build/default/platform/native/latency/main.exe --small  # bounded sizes, ~1 s
opam exec -- dune runtest platform/native/latency        # alcotest bounds
```

`main.exe` prints the markdown table below
(`| scenario | metric | value | unit |`).

## Measured numbers (baseline)

Machine: Linux x86_64, OCaml 5.5.0, dune dev profile, this change's
worktree. Treat exact timings as machine-dependent evidence; the structural
rows are the portable contract.

| scenario | metric | value | unit |
|---|---|---|---|
| typing | mount e2e | 0.836 | ms |
| typing | action_to_patch p50 | 0.003 | ms |
| typing | action_to_patch p95 | 0.003 | ms |
| typing | patch_to_layout p50 | 0.015 | ms |
| typing | patch_to_layout p95 | 0.016 | ms |
| typing | layout_to_scene p50 | 0.007 | ms |
| typing | layout_to_scene p95 | 0.007 | ms |
| typing | scene_to_present p50 | 0.001 | ms |
| typing | scene_to_present p95 | 0.001 | ms |
| typing | dirty_to_present p50 | 0.025 | ms |
| typing | dirty_to_present p95 | 0.026 | ms |
| typing | signal_stabilize p50 | 0.002 | ms |
| typing | patch_apply p50 | 0.001 | ms |
| typing | patch ops p50 | 1.00 | ops |
| typing | layout syncs p50 | 1.00 | syncs |
| typing | mounted rows p50 | 0.00 | rows |
| typing | engine overhead p50 | 0.024 | ms |
| typing | engine overhead p95 | 0.026 | ms |
| typing | hitch ms/s | 0.00 | ms/s |
| typing | over budget | 0.00 | % |
| typing | iters | 60 | frames |
| toggle | mount e2e | 0.882 | ms |
| toggle | action_to_patch p50 | 0.002 | ms |
| toggle | action_to_patch p95 | 0.003 | ms |
| toggle | patch_to_layout p50 | 0.016 | ms |
| toggle | patch_to_layout p95 | 0.017 | ms |
| toggle | layout_to_scene p50 | 0.007 | ms |
| toggle | layout_to_scene p95 | 0.008 | ms |
| toggle | scene_to_present p50 | 0.001 | ms |
| toggle | scene_to_present p95 | 0.001 | ms |
| toggle | dirty_to_present p50 | 0.026 | ms |
| toggle | dirty_to_present p95 | 0.027 | ms |
| toggle | signal_stabilize p50 | 0.002 | ms |
| toggle | patch_apply p50 | 0.001 | ms |
| toggle | patch ops p50 | 2.00 | ops |
| toggle | layout syncs p50 | 1.00 | syncs |
| toggle | mounted rows p50 | 0.00 | rows |
| toggle | engine overhead p50 | 0.025 | ms |
| toggle | engine overhead p95 | 0.026 | ms |
| toggle | hitch ms/s | 0.00 | ms/s |
| toggle | over budget | 0.00 | % |
| toggle | iters | 60 | frames |
| hover | mount e2e | 1.020 | ms |
| hover | action_to_patch p50 | 0.001 | ms |
| hover | action_to_patch p95 | 0.002 | ms |
| hover | patch_to_layout p50 | 0.001 | ms |
| hover | patch_to_layout p95 | 0.002 | ms |
| hover | layout_to_scene p50 | 0.004 | ms |
| hover | layout_to_scene p95 | 0.005 | ms |
| hover | scene_to_present p50 | 0.009 | ms |
| hover | scene_to_present p95 | 0.010 | ms |
| hover | dirty_to_present p50 | 0.016 | ms |
| hover | dirty_to_present p95 | 0.017 | ms |
| hover | signal_stabilize p50 | 0.001 | ms |
| hover | patch_apply p50 | 0.001 | ms |
| hover | patch ops p50 | 1.00 | ops |
| hover | layout syncs p50 | 0.00 | syncs |
| hover | mounted rows p50 | 0.00 | rows |
| hover | engine overhead p50 | 0.007 | ms |
| hover | engine overhead p95 | 0.008 | ms |
| hover | hitch ms/s | 0.00 | ms/s |
| hover | over budget | 0.00 | % |
| hover | iters | 60 | frames |
| blocks-10k-text | mount e2e | 589.912 | ms |
| blocks-10k-text | action_to_patch p50 | 3.089 | ms |
| blocks-10k-text | action_to_patch p95 | 4.201 | ms |
| blocks-10k-text | patch_to_layout p50 | 32.120 | ms |
| blocks-10k-text | patch_to_layout p95 | 39.141 | ms |
| blocks-10k-text | layout_to_scene p50 | 32.987 | ms |
| blocks-10k-text | layout_to_scene p95 | 36.659 | ms |
| blocks-10k-text | scene_to_present p50 | 0.012 | ms |
| blocks-10k-text | scene_to_present p95 | 0.016 | ms |
| blocks-10k-text | dirty_to_present p50 | 69.524 | ms |
| blocks-10k-text | dirty_to_present p95 | 75.787 | ms |
| blocks-10k-text | signal_stabilize p50 | 3.085 | ms |
| blocks-10k-text | patch_apply p50 | 9.120 | ms |
| blocks-10k-text | patch ops p50 | 1.00 | ops |
| blocks-10k-text | layout syncs p50 | 1.00 | syncs |
| blocks-10k-text | mounted rows p50 | 0.00 | rows |
| blocks-10k-text | engine overhead p50 | 69.511 | ms |
| blocks-10k-text | engine overhead p95 | 75.773 | ms |
| blocks-10k-text | hitch ms/s | 3101.26 | ms/s |
| blocks-10k-text | over budget | 100.00 | % |
| blocks-10k-text | iters | 30 | frames |
| blocks-10k-insert | action_to_patch p50 | 15.024 | ms |
| blocks-10k-insert | action_to_patch p95 | 19.455 | ms |
| blocks-10k-insert | patch_to_layout p50 | 38.561 | ms |
| blocks-10k-insert | patch_to_layout p95 | 50.548 | ms |
| blocks-10k-insert | layout_to_scene p50 | 32.625 | ms |
| blocks-10k-insert | layout_to_scene p95 | 35.230 | ms |
| blocks-10k-insert | scene_to_present p50 | 0.718 | ms |
| blocks-10k-insert | scene_to_present p95 | 0.759 | ms |
| blocks-10k-insert | dirty_to_present p50 | 87.182 | ms |
| blocks-10k-insert | dirty_to_present p95 | 102.702 | ms |
| blocks-10k-insert | signal_stabilize p50 | 14.998 | ms |
| blocks-10k-insert | patch_apply p50 | 8.609 | ms |
| blocks-10k-insert | patch ops p50 | 6.00 | ops |
| blocks-10k-insert | layout syncs p50 | 1.00 | syncs |
| blocks-10k-insert | mounted rows p50 | 0.00 | rows |
| blocks-10k-insert | engine overhead p50 | 86.434 | ms |
| blocks-10k-insert | engine overhead p95 | 101.967 | ms |
| blocks-10k-insert | hitch ms/s | 4344.30 | ms/s |
| blocks-10k-insert | over budget | 100.00 | % |
| blocks-10k-insert | iters | 30 | frames |
| vlist-100k-scroll | mount patch apply | 352.346 | ms |
| vlist-100k-scroll | action_to_patch p50 | 0.000 | ms |
| vlist-100k-scroll | action_to_patch p95 | 0.000 | ms |
| vlist-100k-scroll | patch_to_layout p50 | 0.055 | ms |
| vlist-100k-scroll | patch_to_layout p95 | 0.069 | ms |
| vlist-100k-scroll | layout_to_scene p50 | 0.109 | ms |
| vlist-100k-scroll | layout_to_scene p95 | 0.149 | ms |
| vlist-100k-scroll | scene_to_present p50 | 0.546 | ms |
| vlist-100k-scroll | scene_to_present p95 | 0.637 | ms |
| vlist-100k-scroll | dirty_to_present p50 | 0.712 | ms |
| vlist-100k-scroll | dirty_to_present p95 | 0.806 | ms |
| vlist-100k-scroll | signal_stabilize p50 | 0.000 | ms |
| vlist-100k-scroll | patch_apply p50 | 0.000 | ms |
| vlist-100k-scroll | patch ops p50 | 0.00 | ops |
| vlist-100k-scroll | layout syncs p50 | 0.00 | syncs |
| vlist-100k-scroll | mounted rows p50 | 38.00 | rows |
| vlist-100k-scroll | engine overhead p50 | 0.163 | ms |
| vlist-100k-scroll | engine overhead p95 | 0.219 | ms |
| vlist-100k-scroll | hitch ms/s | 0.00 | ms/s |
| vlist-100k-scroll | over budget | 0.00 | % |
| vlist-100k-scroll | iters | 30 | frames |
| vlist-100k-flick | mount patch apply | 355.322 | ms |
| vlist-100k-flick | action_to_patch p50 | 0.000 | ms |
| vlist-100k-flick | action_to_patch p95 | 0.000 | ms |
| vlist-100k-flick | patch_to_layout p50 | 0.087 | ms |
| vlist-100k-flick | patch_to_layout p95 | 0.129 | ms |
| vlist-100k-flick | layout_to_scene p50 | 0.108 | ms |
| vlist-100k-flick | layout_to_scene p95 | 0.188 | ms |
| vlist-100k-flick | scene_to_present p50 | 0.545 | ms |
| vlist-100k-flick | scene_to_present p95 | 0.583 | ms |
| vlist-100k-flick | dirty_to_present p50 | 0.758 | ms |
| vlist-100k-flick | dirty_to_present p95 | 0.847 | ms |
| vlist-100k-flick | signal_stabilize p50 | 0.000 | ms |
| vlist-100k-flick | patch_apply p50 | 0.000 | ms |
| vlist-100k-flick | patch ops p50 | 0.00 | ops |
| vlist-100k-flick | layout syncs p50 | 0.00 | syncs |
| vlist-100k-flick | mounted rows p50 | 38.00 | rows |
| vlist-100k-flick | engine overhead p50 | 0.204 | ms |
| vlist-100k-flick | engine overhead p95 | 0.302 | ms |
| vlist-100k-flick | hitch ms/s | 0.00 | ms/s |
| vlist-100k-flick | over budget | 0.00 | % |
| vlist-100k-flick | iters | 30 | frames |
| mount-apply-100k-in-process | patch apply p50 | 293.098 | ms |
| mount-apply-100k-in-process | patch apply p95 | 309.962 | ms |
| mount-apply-100k-in-process | patch apply mean | 292.847 | ms |
| mount-apply-100k-in-process | patch ops | 500003 | ops |
| mount-apply-100k-wire | patch apply p50 | 857.721 | ms |
| mount-apply-100k-wire | patch apply p95 | 887.998 | ms |
| mount-apply-100k-wire | patch apply mean | 864.430 | ms |
| mount-apply-100k-wire | patch ops | 500003 | ops |
| collapse-expand | mount e2e | 8.286 | ms |
| collapse-expand | action_to_patch p50 | 1.451 | ms |
| collapse-expand | action_to_patch p95 | 1.668 | ms |
| collapse-expand | patch_to_layout p50 | 3.155 | ms |
| collapse-expand | patch_to_layout p95 | 4.366 | ms |
| collapse-expand | layout_to_scene p50 | 0.581 | ms |
| collapse-expand | layout_to_scene p95 | 0.652 | ms |
| collapse-expand | scene_to_present p50 | 0.005 | ms |
| collapse-expand | scene_to_present p95 | 0.006 | ms |
| collapse-expand | dirty_to_present p50 | 5.155 | ms |
| collapse-expand | dirty_to_present p95 | 6.709 | ms |
| collapse-expand | signal_stabilize p50 | 1.295 | ms |
| collapse-expand | patch_apply p50 | 0.358 | ms |
| collapse-expand | patch ops p50 | 1404.00 | ops |
| collapse-expand | layout syncs p50 | 1.00 | syncs |
| collapse-expand | mounted rows p50 | 0.00 | rows |
| collapse-expand | engine overhead p50 | 5.150 | ms |
| collapse-expand | engine overhead p95 | 6.704 | ms |
| collapse-expand | hitch ms/s | 0.00 | ms/s |
| collapse-expand | over budget | 0.00 | % |
| collapse-expand | iters | 40 | frames |
| ime-compose | mount e2e | 3.359 | ms |
| ime-compose | action_to_patch p50 | 0.005 | ms |
| ime-compose | action_to_patch p95 | 0.007 | ms |
| ime-compose | patch_to_layout p50 | 0.029 | ms |
| ime-compose | patch_to_layout p95 | 0.036 | ms |
| ime-compose | layout_to_scene p50 | 0.010 | ms |
| ime-compose | layout_to_scene p95 | 0.012 | ms |
| ime-compose | scene_to_present p50 | 0.001 | ms |
| ime-compose | scene_to_present p95 | 0.002 | ms |
| ime-compose | dirty_to_present p50 | 0.045 | ms |
| ime-compose | dirty_to_present p95 | 0.051 | ms |
| ime-compose | signal_stabilize p50 | 0.004 | ms |
| ime-compose | patch_apply p50 | 0.003 | ms |
| ime-compose | patch ops p50 | 2.00 | ops |
| ime-compose | layout syncs p50 | 1.00 | syncs |
| ime-compose | mounted rows p50 | 0.00 | rows |
| ime-compose | engine overhead p50 | 0.045 | ms |
| ime-compose | engine overhead p95 | 0.051 | ms |
| ime-compose | hitch ms/s | 0.00 | ms/s |
| ime-compose | over budget | 0.00 | % |
| ime-compose | iters | 60 | frames |

## Where the latency goes

The per-stage split separates engine work from the retained-presentation
oracle; the baseline is recorded here so each milestone can show its delta
end to end.

- **Virtual scrolling is quiet in the production-shaped path.** Both
  constant scrolling and accelerated flicks emit zero patch ops and zero
  layout mirror syncs, paint enumerates about 38 mounted rows rather than
  100k logical rows, and p50 `dirty_to_present` stays below 1 ms in this
  headless oracle. `engine overhead` is ~0.16-0.20 ms; frame-budget hitches
  are zero in this run.
- **A single block edit in a 10k tree still misses a 60 Hz budget**
  (~70 ms p50). The cost is split across signal stabilization, layout sync
  and paint rather than patch creation: the patch itself remains one op.
- **Small-tree interactions are already frame-cheap**: typing, toggle,
  hover, and IME composition all land far below 1 ms in this run.
  collapse-expand remounts 200 rows (1.4k ops) in ~5 ms.
- **The oracle is not a host presentation receipt.** It measures CPU raster
  and immediate headless swap completion, not SwiftUI/Compose composition,
  display vsync, or a handwritten native-list baseline.

## Regression bounds

`dune runtest platform/native/latency` runs the same scenarios at
reduced sizes (`--small`: 24 tiny-tree frames, 2k blocks, 10k vlist,
80 collapse kids; ~1 s) and asserts:

- structural: every scenario emits the full metric set; action-driven
  scenarios emit real patches (>=1 op); a single text edit stays a
  small patch (<=8 ops); constant-scroll and accelerated-flick frames emit
  no patch, cause no layout mirror sync, and enumerate a bounded mounted-row
  slice; frame stamps are monotone action -> presented.
- absolute ceilings, ~3x the small-suite values measured on the
  reference machine: tiny-tree dirty_to_present p50 < 1 ms, 2k
  edit/insert < 75 ms, 10k scroll < 75 ms, collapse < 30 ms (skipped
  on shared CI runners, whose wall clocks bounce).
