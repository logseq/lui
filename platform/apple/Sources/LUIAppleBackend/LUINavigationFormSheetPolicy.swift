import SwiftUI

enum LUINavigationFormActionPlacement: Equatable {
    case cancellation
    case confirmation
}

enum LUINavigationFormSheetPolicy {
    static func isNavigationForm(_ styleClass: String?) -> Bool {
        hasStyle("navigation-form", in: styleClass)
    }

    static func isNavigationScroll(_ styleClass: String?) -> Bool {
        hasStyle("navigation-scroll", in: styleClass)
    }

    static func isNavigationList(_ styleClass: String?) -> Bool {
        hasStyle("navigation-list", in: styleClass)
    }

    static func isNavigationContent(_ styleClass: String?) -> Bool {
        hasStyle("navigation-content", in: styleClass)
    }

    static func isForm(_ styleClass: String?) -> Bool {
        hasStyle("form", in: styleClass)
    }

    static func usesInlineTitle(_ styleClass: String?) -> Bool {
        hasStyle("navigation-inline-title", in: styleClass)
    }

    static func usesNavigationBackIcon(_ styleClass: String?) -> Bool {
        hasStyle("navigation-back-action", in: styleClass)
    }

    static let macNavigationBackCapsuleSize: CGFloat = 33.88
    static let macNavigationBackLeadingOffset: CGFloat = -3.08

    static func actionPlacement(
        _ styleClass: String?
    ) -> LUINavigationFormActionPlacement? {
        if hasStyle("cancellation-action", in: styleClass) {
            return .cancellation
        }
        if hasStyle("confirmation-action", in: styleClass) {
            return .confirmation
        }
        return nil
    }

    private static func hasStyle(_ target: String, in styleClass: String?) -> Bool {
        guard let styleClass else { return false }
        return styleClass.split(separator: " ").contains { String($0) == target }
    }
}

enum LUINavigationFormRowPolicy {
    static func usesAutomaticButtonStyle(
        isNativeFormRow: Bool,
        variant: String
    ) -> Bool {
        isNativeFormRow && (variant.isEmpty || variant == "default")
    }

    static func usesBorderlessButtonStyle(
        isNativeListRow: Bool,
        variant: String
    ) -> Bool {
        isNativeListRow && variant == "ghost"
    }
}

struct LUINavigationFormTitleStyle: ViewModifier {
    let styleClass: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if LUINavigationFormSheetPolicy.usesInlineTitle(styleClass) {
            content.navigationBarTitleDisplayMode(.inline)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct LUINavigationFormActionView: View {
    let model: LUINodeModel
    let backend: LUIAppleBackend
    var usesCapsule = false
    @Environment(\.luiSemanticColors) private var semanticColors

    var body: some View {
        let _ = model.revision
        actionButton
    }

    @ViewBuilder
    private var actionButton: some View {
        styledActionButton
            .disabled(!model.isEnabled)
            #if os(macOS)
            .foregroundStyle(model.isEnabled ? .primary : .secondary)
            #endif
            .accessibilityIdentifier(actionAccessibilityIdentifier)
            .accessibilityLabel(Text(verbatim: actionAccessibilityLabel))
            .modifier(LUIOptionalAccessibilityHintModifier(hint: model.accessibilityHint(in: backend)))
    }

    @ViewBuilder
    private var styledActionButton: some View {
        #if os(macOS)
        if usesCapsule {
            rawActionButton.buttonStyle(.plain)
        } else {
            rawActionButton
        }
        #else
        rawActionButton
        #endif
    }

    private var rawActionButton: some View {
        Button(action: performPress) {
            decoratedActionLabel
        }
    }

    @ViewBuilder
    private var decoratedActionLabel: some View {
        #if os(macOS)
        if usesCapsule {
            capsuleActionLabel
        } else {
            styledActionLabel
        }
        #else
        styledActionLabel
        #endif
    }

    #if os(macOS)
    @ViewBuilder
    private var capsuleActionLabel: some View {
        let label = styledActionLabel
            .padding(.horizontal, 9.33)
            .padding(.vertical, 5.86)
        if LUINavigationFormSheetPolicy.usesNavigationBackIcon(
            model.derived.styleClass
        ) {
            capsuledActionLabel(
                label.frame(
                    width: LUINavigationFormSheetPolicy.macNavigationBackCapsuleSize,
                    height: LUINavigationFormSheetPolicy.macNavigationBackCapsuleSize
                )
            )
        } else {
            capsuledActionLabel(label)
        }
    }

    @ViewBuilder
    private func capsuledActionLabel<Content: View>(_ content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .background(capsuleBackdrop, in: Capsule())
                .modifier(LUIToolbarMenuCapsule(enabled: true))
                .contentShape(Capsule())
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .contentShape(Capsule())
        }
    }

    private var capsuleBackdrop: Color {
        guard LUINavigationFormSheetPolicy.usesNavigationBackIcon(model.derived.styleClass) else {
            return .clear
        }
        return semanticColors["surface"] ?? .clear
    }
    #endif

    @ViewBuilder
    private var styledActionLabel: some View {
        if let foreground = LUIThemeColorResolver.color(
            model.property(.foreground)?.stringValue,
            semanticColors: semanticColors
        ) {
            actionLabel.foregroundStyle(foreground.opacity(model.isEnabled ? 1 : 0.5))
        } else {
            actionLabel
        }
    }

    private var actionAccessibilityIdentifier: String {
        model.property(.accessibilityIdentifier)?.stringValue ?? ""
    }

    private var actionAccessibilityLabel: String {
        model.property(.accessibilityLabel)?.stringValue ?? model.text
    }

    @ViewBuilder
    private var actionLabel: some View {
        if LUINavigationFormSheetPolicy.usesNavigationBackIcon(
            model.derived.styleClass
        ) {
            Image(systemName: "chevron.backward")
                .font(.system(size: 16, weight: .bold))
                .accessibilityHidden(true)
        } else {
            Text(verbatim: model.text)
                .accessibilityHidden(true)
        }
    }

    private func performPress() {
        guard model.isEnabled else { return }
        try? backend.performPress(node: model.id)
    }
}
