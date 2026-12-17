# LUI runtime invariants and ownership

This document is the canonical inventory introduced by
[ADR 0010](adr/0010-runtime-turn-laws-and-completion-door.md). It is written
for runtime changes: before editing a table, event path, rollback path, or
async boundary, identify the law that owns the fact being changed.

Evidence language is deliberate:

- **tested** means an automated test exercises the stated behavior;
- **seeded** means a controlled defect has been observed to make the test
  fail;
- **partial** means an important host or subsystem is not yet covered;
- **unknown** means no honest evidence exists.

## Ownership matrix

| Fact | Owner | Allowed projections | Lifetime / revision rule |
| --- | --- | --- | --- |
| retained node kind and parent/child shape | `Lui_runtime` | backends receive patch operations; agent reads the retained tree | node ids are per runtime; dropping a node retires its owner state |
| standard properties | `Lui_runtime` | backend wire, agent property reads, host echo matching | one property map per node; writes are journaled before commit |
| extension properties | extension schema + `Lui_runtime` | backend wire and agent reads | schema validation is atomic with the owning patch batch |
| event handlers | owning UI scope | runtime dispatch only | disposal removes the handler; queued callbacks re-check owner liveness |
| dynamic segment membership | dynamic owner scope | runtime validation and reconciliation | a segment owns exactly its mounted child range |
| virtual source data | application/model | compact key/index metadata in runtime | may scale with business data size |
| mounted virtual rows | virtual dynamic segment | host window metadata and row patch operations | must scale with viewport, overscan, and pins |
| platform live input value | host while live | runtime echo/observation state | observations carry the current control value and are ignored when stale/duplicated |
| virtual window | host measurement + owning virtual segment | row reconciliation only | current generation wins; stale generations cannot mutate the window |
| application model | application reducer | views read through signals | reducer publishes atomically through the scheduler |
| pending host patch | `Lui_runtime` | backend `apply_batch` | flush either applies one batch or keeps authoritative recovery semantics |
| asynchronous completion identity | minting subsystem + `Lui_capability` door | the one delivery call named by the subsystem | cancellation, retirement, suspension, or generation advance invalidates it |
| deterministic application time | `Lui_clock` owned by the runtime/application | host wakeup delay and agent clock control | time moves only through host ticks or explicit advances; pausing excludes host ticks |
| agent input journal | one `Lui_agent` target/session | `journal` and `why` replies | accepted mutating inputs append in sequence; rejected requests cannot write |
| replay shadow state | independent certified reducer application | replay comparison receipt | shadow state cannot write to the live application or host |

## Turn laws

### RT-1 Quiet turn

A flush with no semantic change emits no batch and advances no externally
visible generation.

Evidence: tested by runtime and keyed/virtual-row regression coverage.
Seeded proof: pending.

### RT-2 Atomic commit

A failed publication, constructor, or virtual sparse-window commit leaves no
partial runtime writes and sends no partial host operations.

Evidence: tested by boundary rollback tests in `test/test_audit.ml`.
Seeded proof: pending.

### RT-3 Owner lifetime

Handlers, derived signals, virtual receipts, subscriptions, aliases, and
dynamic segments die with their owner exactly once. Queued callbacks re-check
owner liveness before running user code.

Evidence: tested by owner-lifetime regression tests in `test/test_audit.ml`
and `test/test_lui.ml`. Seeded proof: pending.

### RT-4 Stale incarnation

A retired node, generation, receipt, or state incarnation cannot mutate its
replacement.

Evidence: tested for virtual generations, retention receipts, subscriptions,
and queued events. Seeded proof: pending.

### RT-5 Ordered asynchronous identity

Asynchronous completions enter through one door. The door refuses wrong
sessions, stale generations, cancelled or retired owners, wrong classes,
duplicate tickets, and out-of-order ordered completions. Discarded ordered
work never applies its effect and cannot create a permanent sequence gap for
later work.

Evidence: tested by `Lui_capability` unit coverage. Seeded proof: not
applicable; the door itself is the mechanism under test.

### RT-6 Checkpoint consistency

A rollback restores all tables that make up one logical fact: nodes, children,
properties, handlers, dynamic segments, virtual ownership, aliases, echo state,
and pending operations.

Evidence: tested by boundary savepoint coverage in `test/test_audit.ml`.
Seeded proof: tested; deleting journal entries before rollback must make the
law fail.


### RT-7 Agent session evidence ownership

An agent target owns its input journal. Accepted input and clock steps append
in order; queries and rejected requests do not write. Replay must run against
an independent shadow application, never by rewinding live runtime, signal, or
host ownership.

Evidence: tested by agent session evidence/replay coverage in
`test/test_lui.ml`. Seeded proof: pending.

## Rules for future changes

1. Do not add a second writer for a fact already listed here.
2. A projection may be cached only when it names the revision/generation it
   was derived from and cannot write back.
3. Temporary platform ownership must say when ownership starts, when it ends,
   what an observation carries, and what happens to an application write made
   meanwhile.
4. A new asynchronous boundary must use `Lui_capability` or document why it
   cannot.
5. A new invariant test should include a sensitivity proof when a targeted
   defect can be represented without production-only branches.
