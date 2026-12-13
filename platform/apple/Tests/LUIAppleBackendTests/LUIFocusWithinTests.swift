import Foundation
import SwiftUI
import Testing
@testable import LUIAppleBackend

@MainActor
@Test("Apple controls emit focus-within events for enabled ancestors")
func focusWithinAncestorEvents() throws {
    let backend = LUIAppleBackend()
    try backend.apply(json: """
    {"generation":1,"ops":[
      {"op":"create-node","id":1,"kind":"column"},
      {"op":"set-prop","id":1,"property":"focus-within-enabled","value":true},
      {"op":"create-node","id":2,"kind":"row"},
      {"op":"create-node","id":3,"kind":"textarea"},
      {"op":"insert-child","parent":1,"child":2,"index":0},
      {"op":"insert-child","parent":2,"child":3,"index":0}
    ]}
    """)
    guard let input = backend.model(id: 3) else {
        Issue.record("missing textarea model")
        return
    }
    var events: [LUIEvent] = []
    backend.onEvent = { events.append($0) }
    let mount = UUID()
    backend.controlFocusChanged(model: input, mount: mount, focused: true)
    backend.controlFocusChanged(model: input, mount: mount, focused: false)
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}

@MainActor
@Test("Apple focus-within traversal crosses extension child boundaries")
func focusWithinCrossesExtensionBoundary() throws {
    let registry = LUIAppleExtensionRegistry()
    try registry.register(LUIAppleExtension(identifier: "layout-probe", fingerprint: "layout-probe-v1", acceptsStandardChildren: true) { _ in
        AnyView(EmptyView())
    })
    let backend = try LUIAppleBackend(extensionRegistry: registry)
    try backend.apply(json: """
    {"generation":1,"ops":[
      {"op":"create-node","id":1,"kind":"column"},
      {"op":"set-prop","id":1,"property":"focus-within-enabled","value":true},
      {"op":"create-extension","id":2,"identifier":"layout-probe","fingerprint":"layout-probe-v1"},
      {"op":"create-node","id":3,"kind":"textarea"},
      {"op":"insert-child","parent":1,"child":2,"index":0},
      {"op":"insert-child","parent":2,"child":3,"index":0}
    ]}
    """)
    guard let input = backend.model(id: 3) else {
        Issue.record("missing textarea model")
        return
    }
    var events: [LUIEvent] = []
    backend.onEvent = { events.append($0) }
    let mount = UUID()
    backend.controlFocusChanged(model: input, mount: mount, focused: true)
    backend.controlFocusChanged(model: input, mount: mount, focused: false)
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}
