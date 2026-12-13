import Foundation
import SwiftUI
import Testing
@testable import LUIAppleBackend


@MainActor
private func settleFocusWithinEvents() async {
    for _ in 0 ..< 4 {
        await Task.yield()
    }
}

@MainActor
@Test("Apple controls emit focus-within events for enabled ancestors")
func focusWithinAncestorEvents() async throws {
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
    await settleFocusWithinEvents()
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}

@MainActor
@Test("Apple focus-within traversal crosses extension child boundaries")
func focusWithinCrossesExtensionBoundary() async throws {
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
    await settleFocusWithinEvents()
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}


@MainActor
@Test("Apple focus-within stays entered while focus moves inside one container")
func focusWithinContainerSurvivesFieldTransfer() async throws {
    let backend = LUIAppleBackend()
    try backend.apply(json: """
    {"generation":1,"ops":[
      {"op":"create-node","id":1,"kind":"column"},
      {"op":"set-prop","id":1,"property":"focus-within-enabled","value":true},
      {"op":"create-node","id":2,"kind":"textarea"},
      {"op":"create-node","id":3,"kind":"textarea"},
      {"op":"insert-child","parent":1,"child":2,"index":0},
      {"op":"insert-child","parent":1,"child":3,"index":1}
    ]}
    """)
    guard let first = backend.model(id: 2), let second = backend.model(id: 3) else {
        Issue.record("missing textarea models")
        return
    }
    var events: [LUIEvent] = []
    backend.onEvent = { events.append($0) }
    let firstMount = UUID()
    let secondMount = UUID()
    backend.controlFocusChanged(model: first, mount: firstMount, focused: true)
    backend.controlFocusChanged(model: first, mount: firstMount, focused: false)
    backend.controlFocusChanged(model: second, mount: secondMount, focused: true)
    await settleFocusWithinEvents()
    #expect(events == [.focusWithinChanged(node: 1, within: true)])
    backend.controlFocusChanged(model: second, mount: secondMount, focused: false)
    await settleFocusWithinEvents()
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}

@MainActor
@Test("Removing a focused Apple control exits focus-within ancestors")
func focusWithinExitsWhenFocusedControlIsRemoved() throws {
    let backend = LUIAppleBackend()
    try backend.apply(json: """
    {"generation":1,"ops":[
      {"op":"create-node","id":1,"kind":"column"},
      {"op":"set-prop","id":1,"property":"focus-within-enabled","value":true},
      {"op":"create-node","id":2,"kind":"textarea"},
      {"op":"insert-child","parent":1,"child":2,"index":0}
    ]}
    """)
    guard let input = backend.model(id: 2) else {
        Issue.record("missing textarea model")
        return
    }
    var events: [LUIEvent] = []
    backend.onEvent = { events.append($0) }
    backend.controlFocusChanged(model: input, mount: UUID(), focused: true)
    try backend.apply(json: """
    {"generation":2,"ops":[
      {"op":"remove-child","parent":1,"child":2},
      {"op":"detach-subtree","id":2}
    ]}
    """)
    #expect(events == [
        .focusWithinChanged(node: 1, within: true),
        .focusWithinChanged(node: 1, within: false),
    ])
}

@MainActor
@Test("Apple comboboxes participate in focus-within ownership")
func focusWithinIncludesComboboxes() throws {
    let backend = LUIAppleBackend()
    try backend.apply(json: """
    {"generation":1,"ops":[
      {"op":"create-node","id":1,"kind":"column"},
      {"op":"set-prop","id":1,"property":"focus-within-enabled","value":true},
      {"op":"create-node","id":2,"kind":"combobox"},
      {"op":"set-prop","id":2,"property":"placeholder","value":"Choose"},
      {"op":"insert-child","parent":1,"child":2,"index":0}
    ]}
    """)
    guard let input = backend.model(id: 2) else {
        Issue.record("missing combobox model")
        return
    }
    var events: [LUIEvent] = []
    backend.onEvent = { events.append($0) }
    backend.controlFocusChanged(model: input, mount: UUID(), focused: true)
    #expect(events == [.focusWithinChanged(node: 1, within: true)])
}
