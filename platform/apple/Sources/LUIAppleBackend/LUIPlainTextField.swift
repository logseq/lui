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
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }
}

struct LUIPlainTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var focus: Bool
    let isEnabled: Bool
    let isReadOnly: Bool
    let onSubmit: () -> Void

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        let textBinding: Binding<String>
        let focusBinding: Binding<Bool>
        let onSubmit: () -> Void
        var mouseMonitor: Any?
        var isEditing = false
        var lastFocusValue = false

        init(text: Binding<String>, focus: Binding<Bool>, onSubmit: @escaping () -> Void) {
            textBinding = text
            focusBinding = focus
            self.onSubmit = onSubmit
        }

        func installMouseMonitor(for field: NSTextField) {
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak field] event in
                guard let field, field.isEnabled, field.isEditable,
                      event.window === field.window else { return event }
                let local = field.convert(event.locationInWindow, from: nil)
                guard field.bounds.contains(local) else { return event }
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
            focusBinding.wrappedValue = true
        }

        func controlTextDidEndEditing(_: Notification) {
            isEditing = false
            focusBinding.wrappedValue = false
        }

        @objc func submit() {
            onSubmit()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focus: $focus, onSubmit: onSubmit)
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
        if !context.coordinator.isEditing, field.stringValue != text {
            field.stringValue = text
        }
        field.isEditable = !isReadOnly
        field.isEnabled = isEnabled
        if context.coordinator.lastFocusValue != focus {
            context.coordinator.lastFocusValue = focus
            updateFocus(field)
        }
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

    private func updateFocus(_ field: NSTextField) {
        DispatchQueue.main.async {
            guard let window = field.window else { return }
            let editor = field.currentEditor()
            let hasFocus = window.firstResponder === field
                || (editor != nil && window.firstResponder === editor)
            if focus, !hasFocus {
                window.makeFirstResponder(field)
            } else if !focus, hasFocus {
                window.makeFirstResponder(nil)
            }
        }
    }
}
#endif
