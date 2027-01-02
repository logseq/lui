#if os(iOS)
import SwiftUI
import UIKit
@testable import LUIAppleBackend

private struct RetainedVirtualRowProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.accessibilityIdentifier = "virtual-row-lifetime-probe"
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor
enum LUIVirtualListReentryRuntimeCheck {
    static func main() async throws {
        let registry = LUIAppleExtensionRegistry()
        try registry.register(LUIAppleExtension(identifier: "virtual-row-probe", fingerprint: "v1") { _ in
            AnyView(RetainedVirtualRowProbe())
        })
        let backend = try LUIAppleBackend(extensionRegistry: registry)
        let metadata = ["data-virtual-count": "10000", "data-virtual-start": "0",
                        "data-virtual-length": "0", "data-item-extent": "32"]
            .map { "\($0.key)\u{1f}\($0.value)" }.joined(separator: "\u{1e}")
        let operations: [[String: Any]] = [
            ["op": "create-node", "id": 1, "kind": "virtual-list"],
            ["op": "create-node", "id": 2, "kind": "list"],
            ["op": "set-prop", "id": 2, "property": "data-attrs", "value": metadata],
            ["op": "set-prop", "id": 2, "property": "track-visible-range", "value": true],
            ["op": "insert-child", "parent": 1, "child": 2, "index": 0],
            ["op": "create-node", "id": 3, "kind": "box"],
            ["op": "set-prop", "id": 3, "property": "height", "value": 20],
            ["op": "set-prop", "id": 3, "property": "appear-enabled", "value": true],
            ["op": "insert-child", "parent": 1, "child": 3, "index": 1],
            ["op": "create-node", "id": 4, "kind": "box"],
            ["op": "set-prop", "id": 4, "property": "height", "value": 400],
            ["op": "insert-child", "parent": 1, "child": 4, "index": 2],
        ]
        let json = try JSONSerialization.data(withJSONObject: ["generation": 1, "ops": operations])
        try backend.apply(json: String(decoding: json, as: UTF8.self))
        var ranges: [(Int, Int)] = []
        var markerAppearances = 0
        var targetFrame: CGRect?
        backend.frameReportingEnabled = true
        backend.onFramesReport = { targetFrame = $0[5] }
        backend.onEvent = { event in
            if case let .visibleRange(node, first, last) = event, node == 2 {
                ranges.append((first, last))
            } else if case .appear(node: 3) = event {
                markerAppearances += 1
            }
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: VStack(spacing: 0) {
            TextField("Keyboard fixture", text: .constant("")).frame(height: 32)
            LUISwiftUIRoot(backend: backend, rootID: 1)
        })
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        func wait(_ message: String, until condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw NSError(domain: "LUIVirtualListReentry", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        try await wait("The initial virtual rows must report their visible range") { ranges.last?.0 == 0 }
        let scroll = views(window).compactMap { $0 as? UIScrollView }.first { $0.contentSize.height > 100_000 }!
        let scrollMetadata = metadata + "\u{1e}data-scroll-key\u{1f}remote\u{1e}data-scroll-index\u{1f}500"
        let request: [String: Any] = ["generation": 2, "ops": [
            ["op": "set-prop", "id": 2, "property": "data-attrs", "value": scrollMetadata]
        ]]
        try backend.apply(json: String(decoding: JSONSerialization.data(withJSONObject: request), as: UTF8.self))
        try await wait("A request for an unmounted row scrolls and requests its window") {
            guard let range = ranges.last else { return false }
            return scroll.contentOffset.y > 15_900 && range.0 <= 500 && range.1 >= 500
        }
        let mountedMetadata = scrollMetadata.replacingOccurrences(of: "data-virtual-start\u{1f}0",
            with: "data-virtual-start\u{1f}500").replacingOccurrences(of: "data-virtual-length\u{1f}0",
            with: "data-virtual-length\u{1f}1")
        let mounted: [String: Any] = ["generation": 3, "ops": [
            ["op": "create-node", "id": 5, "kind": "box"],
            ["op": "set-prop", "id": 5, "property": "height", "value": 72],
            ["op": "create-extension", "id": 6, "identifier": "virtual-row-probe", "fingerprint": "v1"],
            ["op": "insert-child", "parent": 5, "child": 6, "index": 0],
            ["op": "insert-child", "parent": 2, "child": 5, "index": 0],
            ["op": "set-prop", "id": 2, "property": "data-attrs", "value": mountedMetadata],
        ]]
        try backend.apply(json: String(decoding: JSONSerialization.data(withJSONObject: mounted), as: UTF8.self))
        try await wait("The hydrated destination stays onscreen") {
            guard let targetFrame else { return false }
            return targetFrame.height >= 72 && targetFrame.intersects(scroll.convert(scroll.bounds, to: window))
        }
        func rowProbe() -> UIView? {
            views(window).first { $0.accessibilityIdentifier == "virtual-row-lifetime-probe" }
        }
        try await wait("The destination row must mount its UIKit subtree") { rowProbe() != nil }
        let existingProbe = rowProbe()
        let initialY = targetFrame!.minY
        let expandedMetadata = mountedMetadata.replacingOccurrences(of: "data-virtual-length\u{1f}1",
            with: "data-virtual-length\u{1f}2")
        let insertion: [String: Any] = ["generation": 4, "ops": [
            ["op": "create-node", "id": 7, "kind": "box"],
            ["op": "set-prop", "id": 7, "property": "height", "value": 32],
            ["op": "insert-child", "parent": 2, "child": 7, "index": 0],
            ["op": "set-prop", "id": 2, "property": "data-attrs", "value": expandedMetadata],
        ]]
        try backend.apply(json: String(decoding: JSONSerialization.data(withJSONObject: insertion), as: UTF8.self))
        try await wait("Inserting above a mounted row moves it without recreating its UIKit subtree") {
            (targetFrame?.minY ?? 0) > initialY + 25 && rowProbe() === existingProbe
        }
        let removal: [String: Any] = ["generation": 5, "ops": [
            ["op": "remove-child", "parent": 2, "child": 7],
            ["op": "set-prop", "id": 2, "property": "data-attrs", "value": mountedMetadata],
        ]]
        try backend.apply(json: String(decoding: JSONSerialization.data(withJSONObject: removal), as: UTF8.self))
        try await wait("Removing the preceding row restores the same mounted row") {
            abs((targetFrame?.minY ?? 0) - initialY) < 1 && rowProbe() === existingProbe
        }
        let bottomOfRows = scroll.contentSize.height - 420
        let markerAtEdge = bottomOfRows - scroll.bounds.height + scroll.adjustedContentInset.bottom
        scroll.setContentOffset(CGPoint(x: 0, y: markerAtEdge - 8), animated: false)
        try await Task.sleep(for: .milliseconds(250))
        guard markerAppearances == 0 else {
            throw NSError(domain: "LUIVirtualListReentry", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The pagination marker fired below the visible edge"])
        }
        scroll.setContentOffset(CGPoint(x: 0, y: markerAtEdge + 8), animated: false)
        try await wait("The pagination marker fires inside the viewport") { markerAppearances == 1 }
        for _ in 0..<2 {
            scroll.setContentOffset(CGPoint(x: 0, y: bottomOfRows - 150), animated: false)
            try await wait("Distant placeholder rows must request their visible window") { (ranges.last?.1 ?? 0) >= 9990 }
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
            try await wait("Reused lazy rows must report visibility again on return") { ranges.last?.0 == 0 }
        }
        guard let field = views(window).compactMap({ $0 as? UITextField }).first else {
            throw NSError(domain: "LUIVirtualListReentry", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing keyboard fixture field"])
        }
        let visibleBottom = { scroll.bounds.height - scroll.adjustedContentInset.bottom }
        let unoccludedBottom = visibleBottom()
        let priorAppearances = markerAppearances
        // The inset changes throughout the keyboard animation. Measure the
        // eight-point marker crossing only once UIKit finishes presenting it.
        var keyboardShown = false
        let observer = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { keyboardShown = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        field.becomeFirstResponder()
        try await wait("The software keyboard reduces the visible viewport") {
            keyboardShown && unoccludedBottom - visibleBottom() > 80
        }
        scroll.setContentOffset(CGPoint(x: 0, y: bottomOfRows - unoccludedBottom + 20), animated: false)
        try await Task.sleep(for: .milliseconds(250))
        guard markerAppearances == priorAppearances else {
            throw NSError(domain: "LUIVirtualListReentry", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The pagination marker fired behind the keyboard"])
        }
        scroll.setContentOffset(CGPoint(x: 0, y: bottomOfRows - visibleBottom() + 8), animated: false)
        try await wait("The pagination marker fires when scrolled above the keyboard") {
            markerAppearances == priorAppearances + 1
        }
        field.resignFirstResponder()
        print("PASS: distant targets, mounted row identity, keyboard pagination, and repeated viewport reentry")
    }
}
#endif
