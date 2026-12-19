#if os(macOS)
import AppKit
import SwiftUI

/// Native form rows expose a plain text input across the row's allocated
/// width. SwiftUI's plain macOS text field keeps the click target at the
/// intrinsic text run inside that frame, so form rows use a borderless AppKit
/// field whose native editing behavior covers the full control width.
private final class LUIPlainTextNativeField: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        isEnabled && isEditable
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, isEditable, let superview else { return super.hitTest(point) }
        let local = convert(point, from: superview)
        return visibleRect.contains(local) ? self : nil
    }
}

struct LUIPlainTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let authoritativeRevision: Int
    let isEnabled: Bool
    let isReadOnly: Bool
    let onSubmit: () -> Void

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        let textBinding: Binding<String>
        let onSubmit: () -> Void
        var mouseMonitor: Any?
        var isEditing = false
        var appliedRevision: Int

        init(text: Binding<String>, authoritativeRevision: Int, onSubmit: @escaping () -> Void) {
            textBinding = text
            appliedRevision = authoritativeRevision
            self.onSubmit = onSubmit
        }

        func installMouseMonitor(for field: NSTextField) {
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak field] event in
                guard let field, field.isEnabled, field.isEditable,
                      event.window === field.window else { return event }
                let local = field.convert(event.locationInWindow, from: nil)
                guard field.visibleRect.contains(local) else { return event }
                // Native list rows can route clicks to row hit handling
                // before the field or its editor sees them. Forward mouse
                // tracking back to the native control so caret placement,
                // end-of-text clicks and drag selection keep AppKit behavior.
                if let editor = field.currentEditor() as? NSTextView {
                    editor.mouseDown(with: event)
                } else {
                    field.mouseDown(with: event)
                }
                return nil
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            textBinding.wrappedValue = field.stringValue
        }

        func controlTextDidBeginEditing(_: Notification) {
            isEditing = true
        }

        func controlTextDidEndEditing(_: Notification) {
            isEditing = false
        }

        @objc func submit() {
            onSubmit()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, authoritativeRevision: authoritativeRevision, onSubmit: onSubmit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = LUIPlainTextNativeField()
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit)
        field.placeholderString = placeholder
        field.stringValue = text
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.isEditable = !isReadOnly
        field.isSelectable = true
        field.isEnabled = isEnabled
        field.maximumNumberOfLines = 1
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.installMouseMonitor(for: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.placeholderString = placeholder
        if context.coordinator.appliedRevision < authoritativeRevision {
            context.coordinator.appliedRevision = authoritativeRevision
            if field.stringValue != text {
                field.stringValue = text
            }
        } else if !context.coordinator.isEditing, field.stringValue != text {
            field.stringValue = text
        }
        field.isEditable = !isReadOnly
        field.isEnabled = isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context _: Context) -> CGSize? {
        let intrinsic = nsView.intrinsicContentSize
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? intrinsic.width
        return CGSize(width: width, height: intrinsic.height)
    }

    static func dismantleNSView(_ nsView: NSTextField, coordinator: Coordinator) {
        if let monitor = coordinator.mouseMonitor {
            NSEvent.removeMonitor(monitor)
            coordinator.mouseMonitor = nil
        }
        guard let window = nsView.window else { return }
        if let editor = nsView.currentEditor(), window.firstResponder === editor {
            window.makeFirstResponder(nil)
        }
    }
}
#endif
