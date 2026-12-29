#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import LUIAppleBackend

@MainActor
@Suite("Shared retained container geometry")
struct LUIContainerParityTests {
    @Test func resizeWithoutPatches() throws {
        let backend = LUIAppleBackend()
        try backend.apply(json: """
        {"generation":1,"ops":[
          {"op":"create-node","id":1,"kind":"grid"},
          {"op":"set-prop","id":1,"property":"grid-template-columns","value":"adaptive(100)"},
          {"op":"set-prop","id":1,"property":"container-query","value":"240:0:3"},
          {"op":"create-node","id":2,"kind":"box"},
          {"op":"set-prop","id":2,"property":"height","value":20},
          {"op":"insert-child","parent":1,"child":2,"index":0}
        ]}
        """)
        let child = try #require(backend.model(id: 2))
        var frames: [Int: CGRect] = [:]
        backend.onFramesReport = { frames = $0 }
        backend.frameReportingEnabled = true
        let host = NSHostingView(rootView: LUIAnyNodeView(nodeID: 1, backend: backend)
            .fixedSize(horizontal: false, vertical: true))
        host.sizingOptions = []
        for (width, expected) in [(199, 199), (200, 100), (240, 80), (220, 110), (199, 199)] {
            host.frame = NSRect(x: 0, y: 0, width: width, height: 120)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            backend.emitFramesSnapshot()
            let frame = try #require(frames[2])
            #expect(abs(frame.width - CGFloat(expected)) < 1)
            #expect(backend.model(id: 2) === child)
        }
    }

    @Test func environmentFollowsHostInsteadOfFixedRoot() throws {
        let backend = LUIAppleBackend()
        try backend.apply(json: """
        {"generation":1,"ops":[
          {"op":"create-node","id":1,"kind":"column"},
          {"op":"set-prop","id":1,"property":"width","value":180},
          {"op":"set-prop","id":1,"property":"environment-enabled","value":true}
        ]}
        """)
        var events: [LUIEvent] = []
        backend.onEvent = { events.append($0) }
        let host = NSHostingView(rootView: LUISwiftUIRoot(backend: backend, rootID: 1)
            .environment(\.colorScheme, .dark))
        host.sizingOptions = []
        for width in [767, 768] {
            host.frame = NSRect(x: 0, y: 0, width: width, height: 120)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            #expect(events.contains(.environmentChanged(node: 1, width: Double(width), dark: true)))
        }
    }

    @Test func rejectsInvalidLayoutInputs() {
        #expect(LUIWireValue.string("100%").matches(.width, on: .box))
        #expect(!LUIWireValue.string("100%").matches(.height, on: .box))
        #expect(!LUIWireValue.string("adaptive(0)").matches(.gridTemplateColumns, on: .grid))
        #expect(!LUIWireValue.string("1fr  2fr").matches(.gridTemplateRows, on: .grid))
        #expect(!LUIWireValue.string("0:0:row").matches(.containerQuery, on: .grid))
        #expect(!LUIWireValue.string("0:0:2").matches(.containerQuery, on: .row))
        #expect(!LUIWireValue.int(1025).matches(.gridRowSpan, on: .box))
        #expect(!LUIWireValue.int(-1).matches(.flexBasis, on: .box))
    }

    @Test func mountedFrames() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let url = directory.appendingPathComponent("../../../../test/fixtures/layout/containers.json")
        let data = try Data(contentsOf: url)
        let cases = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        for fixture in cases {
            let name = try #require(fixture["name"] as? String)
            let kind = try #require(fixture["kind"] as? String)
            let props = try #require(fixture["props"] as? [String: Any])
            let items = try #require(fixture["items"] as? [[String: Any]])
            let expected = try #require(fixture["frames"] as? [[Double]])
            var ops: [[String: Any]] = []
            func add(_ id: Int, _ kind: String, _ values: [String: Any]) {
                ops.append(["op": "create-node", "id": id, "kind": kind])
                for (key, value) in values {
                    ops.append(["op": "set-prop", "id": id, "property": key, "value": value])
                }
                if id > 1 {
                    ops.append(["op": "insert-child", "parent": 1, "child": id, "index": id - 2])
                }
            }
            add(1, kind, props)
            for (index, item) in items.enumerated() { add(index + 2, "box", item) }
            let backend = LUIAppleBackend()
            let batch = try JSONSerialization.data(withJSONObject: ["generation": 1, "ops": ops])
            try backend.apply(json: String(decoding: batch, as: UTF8.self))
            var frames: [Int: CGRect] = [:]
            backend.onFramesReport = { frames = $0 }
            backend.frameReportingEnabled = true
            let host = NSHostingView(rootView: LUIAnyNodeView(nodeID: 1, backend: backend)
                .fixedSize(horizontal: false, vertical: true))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            backend.emitFramesSnapshot()
            let parent = try #require(frames[1], "Missing parent in \(name)")
            for (index, target) in expected.enumerated() {
                let frame = try #require(frames[index + 2], "Missing item in \(name)")
                let actual = [frame.minX - parent.minX, frame.minY - parent.minY, frame.width, frame.height]
                #expect(zip(actual, target).allSatisfy { abs(Double($0) - $1) <= 1 },
                        "\(name), item \(index): expected \(target), got \(actual)")
            }
            withExtendedLifetime(host) {}
        }
    }
}
#endif
