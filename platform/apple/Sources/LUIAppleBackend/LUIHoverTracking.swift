#if os(macOS)
import AppKit
import SwiftUI

/// Track hover without adding an interaction surface above sibling views.
struct LUIHoverTracking: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Coordinator {
        var changed: (Bool) -> Void = { _ in }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LUIHoverTrackingView {
        context.coordinator.changed = changed
        let view = LUIHoverTrackingView()
        view.configure { inside in
            context.coordinator.changed(inside)
        }
        return view
    }
    func updateNSView(_ view: LUIHoverTrackingView, context: Context) {
        context.coordinator.changed = changed
    }
    static func dismantleNSView(_ view: LUIHoverTrackingView, coordinator: Coordinator) { view.invalidate() }
}

final class LUIHoverTrackingView: NSView {
    private var changed: ((Bool) -> Void)?
    private var area: NSTrackingArea?
    private var sampled: Bool?
    private var scheduled = false

    func configure(_ changed: @escaping (Bool) -> Void) {
        self.changed = changed
        if let sampled {
            if sampled { changed(true) }
        } else {
            scheduleSample()
        }
    }
    func invalidate() {
        changed = nil
        if let area { removeTrackingArea(area) }
        area = nil
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scheduleSample() }
    override func layout() { super.layout(); scheduleSample() }
    override func updateTrackingAreas() {
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
            owner: self, userInfo: nil)
        area = next
        addTrackingArea(next)
        super.updateTrackingAreas()
        scheduleSample()
    }
    override func mouseEntered(with event: NSEvent) { deliver(true) }
    override func mouseExited(with event: NSEvent) { deliver(false) }

    private func deliver(_ inside: Bool) {
        guard changed != nil else { return }
        if let previous = sampled {
            guard previous != inside else { return }
            sampled = inside
            changed?(inside)
        } else {
            sampled = inside
            if inside { changed?(true) }
        }
    }
    private func scheduleSample() {
        guard !scheduled else { return }
        scheduled = true
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduled = false
                guard self.changed != nil else { return }
                guard let window = self.window, window.isVisible, !self.isHiddenOrHasHiddenAncestor else {
                    self.deliver(false)
                    return
                }
                let point = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                self.deliver(self.bounds.contains(point) && self.visibleRect.contains(point))
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
#endif
