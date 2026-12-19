# LUI

Updating an existing application? See the [API migration guide](docs/api-migrations.md)
for constructor, wire-contract and behavior changes.

LUI is a retained, cross-platform UI runtime written in OCaml and powered by
[`ocaml-signal`](https://github.com/logseq/ocaml-signal). Application code,
state, diffing, and patch generation stay in OCaml; each backend applies those
patches to real UI objects:

- **Web desktop (experimental)**: an [OCaml desktop host](platform/desktop/README.md)
  runs the Melange frontend in the system WebView, with OS packaging and signed
  full/file-delta update tooling. Initial macOS startup and DMG checks passed;
  production delivery qualification remains pending under
  [ADR 0005](docs/adr/0005-ocaml-web-desktop-host.md).
- **Apple**: one SwiftUI backend shared by iOS and macOS (`platform/apple`,
  `LUIAppleBackend` Swift package).
- **Web**: a Melange companion library (`platform/web/melange`) plus the
  shared stylesheet and icon set (`platform/web/src`).
- **Android**: a Kotlin/Jetpack Compose backend (`platform/android`,
  package `dev.lui`) applying patches to native Android UI.
- **Self-drawn native (experimental)**: the opt-in [OCaml native backend](platform/native/README.md)
  owns layout, text, painting and input, with CPU and platform GPU renderers.
  It does not replace the maintained Apple, Android, Web or desktop host paths.

macOS desktop uses the Apple SwiftUI backend. Logseq keeps Electron for
Windows/Linux desktop builds. Apple/iOS and Android remain maintained:
downstream applications including
[`logseq/mobile`](https://github.com/logseq/mobile) and
[`logseq/logseq_journal`](https://github.com/logseq/logseq_journal) rely on
the native packages and bridge contracts. Desktop renderer migrations must
preserve these integrations.

Apple uses one JSON object per atomic `patch_batch` at its
native host boundary; `Lui_wire` encodes the protocol directly. The Web
backend runs in the same process as the OCaml application and applies typed
patches to DOM nodes — no JSON bridge, no JavaScript UI framework.
Apple and Android hosts share the `lui_ocaml_*` C ABI in
`platform/bridge/lui_ocaml_bridge.c`; each host applies wire batches
incrementally. The self-drawn native backend can consume typed patch batches
in the application's OCaml process.
The SDL-based OCaml renderer is available again as an experimental backend;
see the [API migration guide](docs/api-migrations.md).

## Layout

```
src/                  the lui library (protocol, runtime, elements, app)
examples/todos/       headless todo demo (pure OCaml + ocaml-signal)
examples/gallery/     headless component-gallery demo
platform/apple/       SwiftUI backend (SwiftPM package + tests)
platform/web/         Melange DOM library, stylesheet, icons
platform/desktop/     OCaml system-WebView shell, update engine and Web update window
platform/android/     Kotlin Android backend (Gradle, dev.lui package)
platform/bridge/      shared lui_ocaml_* C ABI and GC stress runner
platform/services/    portable lui.plugin and lui.plugin_fetch libraries
platform/native/      experimental self-drawn OCaml renderer, hosts and tests
schema/               canonical component schema (components.json)
tooling/              schema code generator and tests
test/                 alcotest suite
```

## The element DSL

`Lui_elements` exposes one constructor per node kind — `row`, `column`,
`button`, `text_field`, `dialog`, `bottom_tabs`, … — each with the shape
`?props -> children:t list -> t`: optional props first, a positional children
list last (which is also what erases the optional args, so no extra `()` is
needed):

```ocaml
open Lui_elements

let view context model_source send : t =
  column ~gap:14 ~padding:24
    [ text_field
        ~text:(reactive (fun m -> m.draft) model_source)
        ~label:"New todo"
        ~on_input:(on_input send Model.ChangeDraft)
        []
    ; button ~text:"Add" ~on_press:(press send Model.AddTodo) []
    ; text ~value:(reactive summary_label model_source) []
    ]
```

A view returns an element `t`; `Lui_app` mounts it against the root context.
`press send action` wraps a bool `send` into the `event -> unit` handler the
`~on_press`/`~on_submit` props take, and `on_input` unwraps `TextChanged`
events the same way.

Signals (`ocaml-signal`) drive props through `reactive`; enable
`(preprocess (pps lui_ppx))` in the view's Dune stanza. A prop-position
`reactive` updates the existing node in place. Use children-position
`reactive` only when a signal changes the subtree's structure, `if_ ~test`
for conditional mounting, and `keyed ~source ~key ~cmp ~mount` for
identity-keyed child collections. Static branching remains ordinary OCaml.
Do not call the internal `dyn` expansion target directly.

Theming is scoped per subtree: `themed ~tokens ~mode el` wraps any element
with a JSON token table (`["primary", "#7c3aed"]` overrides the semantic
`primary` slot) and an optional `` `system`/`` `light`/`` `dark`` mode —
`~tokens:(reactive tokens_s)`/`~mode:(reactive mode_s)` hot-switch either in place. Backends
resolve semantic color names through the merged token table first, then the
platform default theme, so an app gets platform-native styling unless it
opts into overrides (`Lui_app.set_theme`/`set_theme_mode` patch the mounted
root directly). See the Theming section of
`docs/agent-guide/001-production-components.md`.

## Examples

Run native macOS examples with the Apple SwiftUI backend:

```sh
OPAMSWITCH=5.5.2 bash examples/todos/macos-appkit/build-app.sh
open examples/todos/macos-appkit/.build/debug/LUITodos.app
```

For the macOS/iOS Components host and Android/Web builds, see the
[Component gallery guide](examples/components/README.md).
The `examples/*/native` directories build shared OCaml application libraries
for hosts; they are not the removed renderer.

Both demos mount a real `Lui_app` against a printing backend, so running them
shows the generated patch batches:

```sh
eval $(opam env)
dune exec examples/todos/main.exe
dune exec examples/gallery/main.exe
```

`examples/todos` is the classic reducer + keyed-list app. `examples/gallery`
exercises ~10 sections of the component schema (layout, text, controls,
fields, pickers, lists, overlays, navigation) mirroring the original gallery.

## Build and test

### Pinned OCaml toolchain

CI and maintained build recipes use one coordinated toolchain for LUI:

- OCaml 5.5.2
- opam CLI 2.6.1
- Dune 3.24.2
- Melange 7.0.1-55 (used by the Web/Melange targets; `dune-project` and `lui.opam` keep their consumer floors)

LUI does not use `js_of_ocaml` in its build, so it is not installed or pinned for this repository. `dune-build-info` and `dune-configurator` are not direct LUI build requirements.

Do not upgrade any of these tools independently. Any version change needs explicit coordinated approval and must update `.github/actions/setup-lui-ocaml/action.yml`, CI cache keys and checks, `tooling/mobile/` bootstrap defaults, documentation, and platform build recipes together, then rerun the dependency install, `dune build`, and test suites. Check the active tools after installing dependencies:

```sh
test "$(opam --color=never --version)" = "2.6.1"
test "$(opam exec --color=never -- ocamlc -version)" = "5.5.2"
test "$(opam exec --color=never -- dune --version)" = "3.24.2"
opam exec --color=never -- melc --version   # must report Melange 7.0.1-55
```

```sh
# the (private) ocaml-signal pin lives in lui.opam.locked (pin-depends);
# --locked makes opam resolve it without a manual `opam pin`
opam install . --deps-only --with-test --locked
# Pin the actual build tools independently of the package consumer floors.
opam install -y dune.3.24.2 melange.7.0.1-55

dune build @all  # all OCaml application, bridge and portable service targets
make test        # schema contract tests + dune @runtest
make test-ocaml  # alcotest suite only
make test-apple  # SwiftUI backend tests (macOS)
```

Per-platform backend builds and test recipes are documented under each
`platform/` directory (the Gradle wrapper under `platform/android` for
Android).

Apple test acceptance on macOS requires both a normal Swift Testing helper
exit of 0 and this invocation's nonempty terminal successful Testing summary.
`make test-apple` enforces this; a bare `swift test` exit code is insufficient.
For a filtered run or the nested package, use the same gate:

```sh
python3 tooling/test/run_apple_tests.py --no-parallel --filter LUISparseVirtualNativeTests
python3 tooling/test/run_apple_tests.py --package-path platform/apple --no-parallel
```

Arguments, environment and current package selection pass through to SwiftPM.
The initial gate supports one normal helper/run and rejects missing child
status, no tests, XCTest-only/list-only runs and unsupported summary formats.
It does not change native runtime behavior. See the [Apple testing guide](platform/apple/README.md).

### Native Drive testing

[Drive](https://github.com/logseq/drive) keeps fast semantic/headless tests
separate from native input. Android has an optional, explicitly launched
[instrumentation host](platform/android/drive/README.md) for API 30+ debug
variants. It injects OS MotionEvent/KeyEvent input and uses a deliberately
selected test IME for Unicode/empty text replacement; it never emits LUI
semantic events as a fallback.

With the host running and an explicit `adb forward`, use a Drive version
that supports `drive --tcp 127.0.0.1:49377 --input native scenario.drive`.
The host, IME, permission and runner must remain outside release artifacts.
Its compile/protocol/lint checks do not establish real-device input behavior;
see the host guide for setup, cleanup, geometry and settling limits.

For iOS, a DEBUG-only, opt-in [read-only snapshot probe](platform/apple/DriveProbe.md)
connects to Drive's separate XCTest UI-testing runner. The probe does not inject
input. Apple compile checks cover the backend/probe and standalone runner;
Simulator/device input remains unverified. Build/install the integrating DEBUG
app and exercise its UI-testing target before relying on native interaction.

## Component schema

`schema/components.json` is the single source of truth for node kinds,
properties, events, and wire names. Regenerate the derived artifacts after
editing it:

```sh
make generate-component-schema
```

It emits the shared OCaml protocol/wire and PPX nesting artifacts,
`platform/apple/Sources/LUIAppleBackend/LUIWireSchema.swift`, and
`platform/android/lui/src/main/kotlin/dev/lui/LuiWireSchema.kt`.
CI runs `--check`, so generated files must be committed.
