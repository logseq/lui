# ADR 0010: Runtime turn laws, ownership, and the completion door

Status: proposed

Date: 2026-12-16

## Context

LUI's retained runtime already has the machinery that correct incremental UI
requires: rollback journals, boundary savepoints, generation-checked virtual
rows, value-echo suppression, subscription reconciliation, and handler lifetime
checks. The failure mode that remains is organizational rather than local:
facts are spread across many mutable runtime tables, and each correct behavior
is protected by a different regression test without a written ownership rule
that future changes can apply.

Exact's useful lesson is not its implementation language. It is the discipline
that every fact has one owner, every commit follows explicit turn laws, every
asynchronous completion carries its identity, and a critical test is trusted
only after a seeded defect has been seen to violate it.

LUI already fixed several instances of this defect class: rollback that did not
restore lifecycle state, replacement subscriptions that remained untracked,
queued handlers firing after owner retirement, and stale virtual generations
mutating a newer window. Those fixes are necessary but insufficient unless the
invariant is named once and future implementations are tested against it.

## Decision

### 1. Runtime ownership is written down as data-independent law

`docs/runtime-invariants.md` is the canonical inventory of runtime ownership
and turn laws. Each law has a stable identifier, an owner, the projections that
may read it, its revision/generation rule, rollback behavior, stale-input
behavior, and the test that protects it.

The first laws are:

- **RT-1 Quiet turn.** A flush with no semantic change emits no batch and does
  not advance a visible generation.
- **RT-2 Atomic commit.** A failed publication or constructor leaves no partial
  runtime writes and sends no partial host operations.
- **RT-3 Owner lifetime.** Handlers, derived signals, virtual receipts,
  subscriptions, aliases, and dynamic segments die with their owner exactly
  once.
- **RT-4 Stale incarnation.** A retired node, generation, receipt, or state
  incarnation cannot mutate its replacement.
- **RT-5 Ordered identity.** Ordered asynchronous completions are admitted in
  issue order for one owner and class; duplicates, stale generations, wrong
  sessions, and post-cancellation deliveries are refused.
- **RT-6 Checkpoint consistency.** A rollback restores all tables that make up
  one logical fact, not only the visible tree.

### 2. One completion door admits asynchronous work

`Lui_capability` defines a small typed capability and admission door for
asynchronous work that crosses back into a LUI application:

- the door mints every capability;
- a capability carries session, generation, owner, class, ordering, sequence,
  and ticket identity;
- one `deliver` operation checks identity before a completion may touch
  application state;
- suspension and generation advance invalidate outstanding work;
- owner retirement and cancellation make later delivery impossible;
- ordered capabilities are sequence-checked per owner and class; discarded
  ordered work is skipped without admission so invalidation cannot permanently
  stall later ordered completions.

The module is deliberately independent of any one service. Native modules,
resources, timers, plugin operations, and future host callbacks can share one
admission rule instead of growing separate stale-token checks.

### 3. Tests must prove sensitivity

A turn-law test is incomplete unless a controlled defect makes it fail. The
first seeded proof uses the existing boundary savepoint machinery: deleting the
rollback journal entries must make the rollback-consistency law fail. Seeded
mutations are test-local mutations of runtime state or test-only harness knobs;
production code does not gain seeded branches.

### 4. Scope of the first implementation

This ADR lands the ownership inventory, the completion-door module, and the
first sensitivity proof. It does not yet rewire every existing subsystem to use
`Lui_capability`; migrations must happen one boundary at a time with behavior
tests. It also does not add process-wide registries or threading. LUI remains a
single-threaded runtime per application.

## Consequences

Positive:

- Future runtime refactors have a stable checklist instead of rediscovering
  ownership bugs one at a time.
- asynchronous code can share one stale/cancelled/out-of-order admission rule;
- seeded sensitivity tests make vacuous or ineffective invariant tests visible;
- the design is compatible with LUI's existing single-threaded scheduler.

Negative / cost:

- subsystems that adopt the door must explicitly mint, store, cancel, and
  retire capabilities;
- the inventory must be updated with the runtime code it governs;
- direct test access to runtime internals remains limited to sensitivity
  proofs and must not become a public API.

## Migration

No existing application behavior changes. `Lui_capability` is additive. When a
service adopts it, completions that previously relied on ad-hoc generation or
session checks must mint capabilities before starting work and deliver them
through the door.
