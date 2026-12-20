# ADR 0011: Semantic host contract

Status: proposed

Date: 2026-12-16

## Context

`schema/components.json` is already LUI's source of truth for node kinds,
properties, events, and wire names. It is not yet the source of truth for the
semantic facts hosts must expose: accessibility role, keyboard focusability,
text-input ownership, scroll-container ownership, whether a control needs an
accessible name, and whether a node is layout-only.

Those facts are currently rediscovered by each backend. The native backend has
a strong platform-neutral accessibility model, but SwiftUI, Compose, DOM, and
the experimental native renderer do not derive their obligations from one
table. That makes semantic differences look like host implementation details
when they are actually contract differences.

Exact's useful lesson is that geometry, hit testing, accessibility, and input
bindings should advance as one semantic revision, and host behavior should be
verified from outside the process. LUI does not need Exact's scene rewrite to
adopt the underlying rule: put semantic facts in the canonical schema, generate
host-readable tables, and make conformance measurable.

## Decision

### 1. Every node kind carries semantic metadata

Each `nodeKinds` entry in `schema/components.json` gains a required
`semantics` object:

```json
{
  "role": "button",
  "interactive": true,
  "focusable": true,
  "textInput": false,
  "scrollContainer": false,
  "requiresAccessibleName": true,
  "layoutOnly": false
}
```

The metadata is platform-neutral and intrinsic to the node kind. It does not
decide whether a host realizes a control with a native control, a painted
control, or a composition of views; it states the semantic contract whichever
realization must satisfy. Instance event handlers and explicit accessibility
properties can strengthen that intrinsic contract: for example, a layout-only
`row` with a press handler is an interactive instance even though the `row`
kind has no intrinsic interaction semantics. A host may flatten or omit a
layout-only node only after checking that the instance carries no semantic
behavior, or after promoting that behavior to a surviving node.

### 2. The schema validator owns consistency

The generator rejects unknown roles, missing boolean fields, extra semantic
fields, and contradictory combinations such as a layout-only interactive node
or a text input that is not focusable. Editing generated output remains
forbidden; the table is the only source.

### 3. Generated host tables expose the contract

The schema generator emits semantic role and node-semantics tables for:

- OCaml (`Lui_wire_schema.node_semantics`);
- Swift (`LUINodeKind.semantics`);
- Kotlin (`LuiNodeKind.semantics`).

This is additive. Hosts are not forced to change realization behavior in this
ADR, but new conformance tests and fixes must read these tables instead of
hand-writing a second semantic classification.

### 4. Host conformance is evidence, not aspiration

This ADR's first implementation establishes the contract and generated tables.
It does not claim completed platform conformance. A host conformance suite is
meaningful only when it reads externally visible behavior or a shared host
surface such as the agent protocol. That suite belongs to the follow-up
implementation slices, host by host.

The first honest receipts are therefore:

| Claim | Evidence | Scope |
| --- | --- | --- |
| every node kind has semantic metadata | checked by schema validation | all 88 current standard kinds |
| generated OCaml/Swift/Kotlin tables derive from one table | checked by generator freshness | schema build |
| host accessibility/focus/input parity | unknown | not claimed by this ADR |

## Consequences

Positive:

- accessibility and input semantics have one canonical definition;
- layout-only nodes have explicit intrinsic semantics, so semantic tooling can
  flatten or ignore an instance after checking that it carries no behavior;
- agent and conformance tooling can inspect the same contract hosts use;
- future schema additions cannot omit semantic classification.

Negative / cost:

- every new node kind must classify semantic behavior before it can ship;
- role names are platform-neutral approximations and must not be treated as a
  complete ARIA/UIAccessibility/Android API replacement;
- hosts still need realization-specific work and verification.

## Migration

Existing applications need no migration. Backend and tooling authors may read
`node_semantics` for new work. Existing host behavior is unchanged.
