# ADR 0012: Agent session evidence and replay checkpoints

Status: proposed

Date: 2026-12-16

## Context

`Lui_agent` can already query the retained tree and dispatch host-like input
through one protocol. `Lui_clock` is already deterministic: time moves only
through host ticks or explicit advances. The runtime also records flush
diagnostics and has transactional checkpoints used by hot reload.

The missing layer is session evidence. An agent can press a button, but the
protocol does not preserve which input produced which generation, which nodes a
batch touched, whether the host accepted the batch, or how to rewind and replay
an agent-driven investigation. A screenshot or text dump alone cannot explain
why the current tree exists.

Exact's useful lesson is not merely that agents can inspect UI; it is that a
session can be reproduced and its claims checked. LUI can adopt that discipline
without copying Exact's scene system.

## Decision

### 1. The agent owns a deterministic session clock control

Protocol version 2 adds a `clock` operation. A target that has an application
clock exposes `now`, `paused`, `pending`, and `nextDelay`, and accepts
`pause`, `resume`, `advance`, and `settle` actions. Clock actions are explicit
driver inputs and are journaled.

Host ticks remain the production clock source. Pausing is the admission door
for scripted time travel: while paused, host ticks cannot race the agent.

### 2. Accepted inputs form an append-only journal

The agent records accepted mutating driver inputs in order: input operations
and clock operations. Each entry carries a sequence number, operation, selector
or clock action, target node where applicable, generations and clock times
before and after, timers fired, and the retained-node ids touched by the flush.

Rejected requests are not journal entries. They already change nothing and
return an error.

The journal is evidence, not a replacement for application logging. Actions
sent outside the agent, external side effects, and host-initiated navigation
are outside its scope.

### 3. `why` answers provenance from the journal

A `why` request resolves a selector and returns the node's current kind,
properties, parent chain, and the newest journal entries whose flushed patches
touched that node. This answers “which accepted inputs plausibly produced this
state?” without pretending that structure alone proves causality.

### 4. `evidence` reports applied-versus-accepted truthfully

An `evidence` request exposes runtime flush diagnostics: the latest batch's
status, generation and operation count separately from the latest flush
attempt, plus mounted node counts, handler counts, dynamic segment counts, and
signal stabilization counts. Query-only flushes therefore cannot erase the
evidence of the batch they merely observe.

`Applied` means the backend accepted the batch through `apply_batch`. It does
not mean pixels were presented. Visual presentation remains host-owned and
unknown until a host supplies a presentation acknowledgement.

### 5. Checkpoints mark evidence; replay uses a shadow application

An agent `checkpoint` captures the current generation, journal length,
deterministic clock time and canonical retained-tree evidence. It is a
checkpoint for verification, not a live time-machine mutation.

A `replay` creates an independent shadow copy of the reducer application
against an in-memory accepting backend, re-dispatches the journaled input and
clock steps before the checkpoint, and compares the shadow tree with the
checkpoint evidence. It then re-dispatches the steps after the checkpoint and
compares the final shadow tree with the live tree captured before replay. Before
each journaled step, the shadow advances its deterministic clock to that step's
recorded `clockBefore`; before the checkpoint comparison it advances to the
checkpoint clock time. It flushes resulting timer effects, so host time that
passed between steps can be reconstructed when timer behavior is deterministic.
Individual host ticks are not journaled; tick-boundary-sensitive behavior can
still diverge. The reply reports both comparisons.

Replay is explicit opt-in. The application must be created with
`Lui_app.create_replayable`, certifying that its initial model, reducer and
view closure do not mutate or depend on external mutable state, hidden process
state, wall-clock time, or host navigation. Without that certification no
shadow exists: replaying such a closure could replace live shared references
with shadow references and corrupt the live application.

Replay does not mutate the live application. This is deliberate: local
`Signal` scopes own dynamic segments and effect cleanup, while hosts own
already-presented native state. Rewinding those owners inside a live session
would violate the ownership rules from ADR 0010. A fresh shadow is the only
honest first implementation.

Certification does not make replay omniscient. Actions sent outside the
agent, individual host clock ticks outside the journal, host-initiated
navigation, host-owned live control state, hidden local
`Signal` state that does not reach the retained tree, and nondeterminism
inside a mistakenly certified reducer or view can still make replay diverge;
that divergence is evidence, not a protocol violation. Reloadable applications
do not expose a shadow copy in this first slice.

## Consequences

Positive:

- agent investigations can be reproduced instead of reconstructed from memory;
- generated patches can be attributed to accepted inputs;
- clock-driven behavior can be tested without racing host ticks;
- applied generation evidence is explicit and honestly scoped;
- replay verification does not mutate or corrupt the live application.

Negative / cost:

- each shadow replay constructs a separate application and re-runs its inputs;
- applications must make an explicit purity certification before replay is
  available;
- host visual presentation still requires a separate acknowledgement contract.

## Migration

Existing agent clients can continue using version-1 operations. Clients that
need deterministic time, provenance, evidence, checkpoints, or replay
must check the `hello` protocol version and operation list first.
