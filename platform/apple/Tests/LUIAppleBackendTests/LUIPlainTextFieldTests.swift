#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import LUIAppleBackend

@MainActor
@Suite("Plain native form input", .serialized)
struct LUIPlainTextFieldTests {
    @Test("native focus is reported and authoritative clear reaches an active edit")
    func focusAndClear() async throws {
        _ = NSApplication.shared
        let backend = LUIAppleBackend()
        backend.coalescesCommits = true
        try backend.apply(json: """
        {"generation":1,"ops":[
          {"op":"create-node","id":1,"kind":"list"},
          {"op":"set-prop","id":1,"property":"style","value":"inset-grouped"},
          {"op":"create-node","id":2,"kind":"list-section"},
          {"op":"set-prop","id":2,"property":"key","value":"section"},
          {"op":"create-node","id":3,"kind":"list-item"},
          {"op":"set-prop","id":3,"property":"key","value":"row"},
          {"op":"create-node","id":4,"kind":"input"},
          {"op":"set-prop","id":4,"property":"text","value":"alpha"},
          {"op":"insert-child","parent":1,"child":2,"index":0},
          {"op":"insert-child","parent":2,"child":3,"index":0},
          {"op":"insert-child","parent":3,"child":4,"index":0}
        ]}
        """)
        let host = NSHostingView(rootView: LUISwiftUIRoot(backend: backend, rootID: 1))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: 0, width: 480, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        func settle() async throws {
            for _ in 0..<25 {
                host.layoutSubtreeIfNeeded()
                window.display()
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        func textField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField { return field }
            for child in view.subviews {
                if let found = textField(in: child) { return found }
            }
            return nil
        }
        try await settle()
        let field = try #require(textField(in: host))
        #expect(window.makeFirstResponder(field))
        try await settle()
        #expect(backend.focusedNodeID == 4)
        let editor = try #require(window.firstResponder as? NSTextView)
        let end = NSRange(location: editor.string.count, length: 0)
        editor.insertText("x", replacementRange: end)
        try await settle()
        #expect(field.stringValue == "alphax")
        try backend.apply(json: """
        {"generation":2,"ops":[
          {"op":"set-prop","id":4,"property":"text","value":""}
        ]}
        """)
        try await settle()
        #expect(field.stringValue == "")
    }
}
#endif
